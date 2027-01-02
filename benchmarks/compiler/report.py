#!/usr/bin/env python3
"""Render measured samples to a portable HTML report."""
import argparse
from collections import defaultdict
import html
import json
import math
from pathlib import Path
import statistics


def write_report(raw, output):
    data = json.loads(Path(raw).read_text())
    groups = defaultdict(list)
    failures = []
    for row in data['samples']:
        if row['status'] != 'ok':
            failures.append(row)
            continue
        key = (row['mode'], row['functions'], row['eligibility_requested'], row['profile'])
        groups[key].append(row)
    lines = ['<!doctype html><meta charset="utf-8"><title>Compiler benchmark</title>',
             '<style>body{font:15px system-ui;margin:2rem}table{border-collapse:collapse}td,th{padding:.5rem;border:1px solid #ccc;text-align:right}td:first-child{text-align:left}pre{white-space:pre-wrap}</style>',
             '<h1>Compiler benchmark</h1><p>Elapsed time includes compilation and linking. RSS is the maximum individual process peak, not total process-tree memory. SCG ownership is inspected in a separate compilation outside measured trials.</p>',
             '<table><tr><th>Mode</th><th>Functions</th><th>Requested %</th><th>Profile</th><th>Samples</th><th>Median ms</th><th>p95 ms</th><th>Median peak KiB</th><th>Median CPU ms</th><th>Bytes</th><th>Runtime ms</th><th>Actual eligible %</th><th>SCG route</th><th>Native objects</th></tr>']
    if not data.get('complete', False):
        lines.insert(3, '<p><strong>Incomplete run: these are partial results.</strong></p>')
    elif any(row['status'] in ('failed', 'inspection_failed') for row in failures):
        lines.insert(3, '<p><strong>Completed with failures: results are incomplete.</strong></p>')
    for key, samples in sorted(groups.items()):
        wall = sorted(sum(p['wall_ms'] for p in row['phases'].values()) for row in samples)
        rss = [max(p['peak_rss_kib'] for p in row['phases'].values()) for row in samples]
        cpu = [sum(p['cpu_ms'] for p in row['phases'].values()) for row in samples]
        ownership = samples[0].get('scg_ownership', {})
        actual = ownership.get('actual_eligibility_percent')
        values = [*key, len(samples), f'{statistics.median(wall):.2f}', f'{wall[math.ceil(.95 * len(wall))-1]:.2f}', f'{statistics.median(rss):.0f}', f'{statistics.median(cpu):.0f}', f'{statistics.median(r["executable_bytes"] for r in samples):.0f}', f'{statistics.median(r["runtime_ms"] for r in samples):.2f}', f'{actual:.1f}' if actual is not None else '—', ownership.get('mode', '—'), ownership.get('native_objects', '—')]
        lines.append('<tr>' + ''.join(f'<td>{html.escape(str(v))}</td>' for v in values) + '</tr>')
    lines += ['</table><h2>Unavailable or failed</h2><pre>', html.escape(json.dumps(failures, indent=2)), '</pre><h2>Environment</h2><pre>', html.escape(json.dumps(data['environment'], indent=2)), '</pre>']
    Path(output).write_text('\n'.join(lines), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('raw', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    write_report(args.raw, args.output)
