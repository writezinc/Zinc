#!/usr/bin/env python3
"""Measure Zinc package cache misses, hits and source-change rebuilds."""
import argparse
import html
import json
import math
import os
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile

from adapters.compiler import ROOT
from generators.scalar import source
from runner import measure, positive


def save(output, samples, complete, metadata):
    payload = {'complete': complete, 'environment': metadata, 'samples': samples}
    temporary = output / 'incremental.json.tmp'
    temporary.write_text(json.dumps(payload, indent=2) + '\n')
    os.replace(temporary, output / 'incremental.json')
    lines = ['<!doctype html><meta charset="utf-8"><title>Zinc incremental benchmark</title>',
             '<style>body{font:15px system-ui;margin:2rem}td,th{padding:.5rem;border:1px solid #ccc}table{border-collapse:collapse}</style>',
             '<h1>Zinc package cache benchmark</h1>',
             '<p>Fresh package outputs with warm OS caches. Source-change rebuild appends a comment. RSS is not aggregate process-tree memory.</p>']
    if not complete:
        lines.append('<p><strong>Incomplete run; partial results.</strong></p>')
    lines.append('<table><tr><th>Backend</th><th>Phase</th><th>Samples</th><th>Median ms</th><th>p95 ms</th><th>Median RSS KiB</th><th>Median CPU ms</th></tr>')
    for backend in ('llvm', 'scg'):
        for phase in ('fresh', 'cache_hit', 'source_change'):
            values = [row for row in samples if row['backend'] == backend and row['phase'] == phase and row['status'] == 'ok']
            if not values:
                continue
            wall = sorted(row['wall_ms'] for row in values)
            cells = [backend, phase, len(values), f'{statistics.median(wall):.2f}', f'{wall[math.ceil(.95 * len(wall))-1]:.2f}',
                     f'{statistics.median(row["peak_rss_kib"] for row in values):.0f}', f'{statistics.median(row["cpu_ms"] for row in values):.2f}']
            lines.append('<tr>' + ''.join(f'<td>{html.escape(str(cell))}</td>' for cell in cells) + '</tr>')
    lines.extend(['</table><h2>Failures</h2><pre>', html.escape(json.dumps([x for x in samples if x['status'] != 'ok'], indent=2)), '</pre>'])
    (output / 'incremental.html').write_text('\n'.join(lines), encoding='utf-8')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runs', type=positive, default=20)
    parser.add_argument('--functions', type=int, default=100)
    parser.add_argument('--timeout', type=float, default=300)
    parser.add_argument('--backends', nargs='+', choices=('llvm', 'scg'), default=['llvm', 'scg'])
    parser.add_argument('--output', type=Path, default=ROOT / 'benchmarks/results')
    args = parser.parse_args()
    if args.functions < 0 or not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error('functions must be nonnegative and timeout must be finite and positive')
    if platform.system() != 'Linux' or not hasattr(os, 'wait4'):
        parser.error('Linux with wait4 is required')
    if not (ROOT / 'build/zincc').is_file() or not (ROOT / 'build/zinc-driver').is_file():
        parser.error('an already built Zinc compiler and driver are required')
    args.output.mkdir(parents=True, exist_ok=True)
    metadata = {'platform': platform.platform(), 'compiler': str(ROOT / 'build/zincc'),
                'functions': args.functions, 'cache': 'fresh output, then hit, then comment-only source change; OS caches not cleared'}
    rows = []
    save(args.output, rows, False, metadata)
    env = os.environ.copy()
    for key in ('ZINC_SCG_TRACE', 'ZINC_SCG_DEFER', 'ZINC_SCG_OBJECT', 'ZINC_SCG_SPLIT_DIR', 'ZINC_SCG_BATCH_SIZE'):
        env.pop(key, None)
    env['ZINC_BACKEND'] = 'llvm'
    with tempfile.TemporaryDirectory(prefix='zinc-incremental-') as directory:
        root = Path(directory)
        for trial in range(args.runs):
            for backend in args.backends[trial % len(args.backends):] + args.backends[:trial % len(args.backends)]:
                project = root / f'{backend}-{trial}'
                (project / 'src').mkdir(parents=True)
                (project / 'zinc.toml').write_text('[package]\nname = "bench-app"\nversion = "0.1.0"\nentry = "src/main.zn"\n')
                entry = project / 'src/main.zn'
                entry.write_text(source('zinc', args.functions))
                binary = project / 'program'
                command = [str(ROOT / 'bin/zinc'), 'build', str(project), '--offline', '-o', str(binary)]
                if backend == 'scg':
                    command.extend(['--backend', 'scg'])
                for phase in ('fresh', 'cache_hit', 'source_change'):
                    row = {'backend': backend, 'trial': trial, 'phase': phase, 'status': 'ok'}
                    try:
                        if phase == 'source_change':
                            with entry.open('a') as file:
                                file.write('\n# source change for cache invalidation\n')
                        result = measure(command, env, args.timeout, capture_stdout=True)
                        cache_hit = 'build cache hit for ' in result.pop('stdout')
                        if cache_hit != (phase == 'cache_hit'):
                            raise RuntimeError(f'unexpected cache result in {phase}: hit={cache_hit}')
                        row.update(result, cache_hit=cache_hit, executable_bytes=binary.stat().st_size)
                        program = subprocess.run([str(binary)], capture_output=True, timeout=args.timeout)
                        if program.returncode != 42 or program.stdout:
                            raise RuntimeError(f'behavior mismatch: exit={program.returncode}, stdout={program.stdout!r}')
                    except (OSError, subprocess.TimeoutExpired, RuntimeError) as error:
                        row.update(status='failed', error=str(error))
                    rows.append(row)
                    save(args.output, rows, False, metadata)
                    print(f'{backend} trial={trial} {phase}: {row["status"]}', flush=True)
                    if row['status'] != 'ok':
                        break
    save(args.output, rows, True, metadata)


if __name__ == '__main__':
    main()
