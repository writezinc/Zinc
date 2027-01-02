#!/usr/bin/env python3
"""Run reproducible compiler microbenchmarks without rebuilding the compiler."""
import argparse
import json
import math
import os
from pathlib import Path
import platform
import shutil
import signal
import subprocess
import sys
import tempfile
import time

from adapters.compiler import LANGUAGES, ROOT, available, commands
from generators.scalar import source


def stop_group(pid):
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def positive(value):
    n = int(value)
    if n < 1:
        raise argparse.ArgumentTypeError('must be positive')
    return n


def measure(command, env, timeout, capture_stdout=False):
    start = time.perf_counter_ns()
    with tempfile.TemporaryFile() as errors, tempfile.TemporaryFile() as output:
        process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=output if capture_stdout else subprocess.DEVNULL,
                                   stderr=errors, start_new_session=True)
        reaped = False
        try:
            while True:
                pid, status, usage = os.wait4(process.pid, os.WNOHANG)
                if pid:
                    reaped = True
                    break
                if (time.perf_counter_ns() - start) / 1e9 > timeout:
                    raise subprocess.TimeoutExpired(command, timeout)
                time.sleep(.005)
        finally:
            stop_group(process.pid)
            if not reaped:
                os.wait4(process.pid, 0)
        process.returncode = os.waitstatus_to_exitcode(status)
        elapsed = (time.perf_counter_ns() - start) / 1e6
        if process.returncode:
            errors.seek(0)
            raise RuntimeError(errors.read().decode(errors='replace')[-2000:])
        if capture_stdout:
            output.seek(0)
            stdout = output.read().decode(errors='replace')
    result = {'wall_ms': elapsed, 'peak_rss_kib': usage.ru_maxrss, 'cpu_ms': (usage.ru_utime + usage.ru_stime) * 1000}
    if capture_stdout:
        result['stdout'] = stdout
    return result


def save_results(output, environment, rows, complete):
    data = {'environment': environment, 'complete': complete, 'samples': rows}
    temporary = output / 'raw.json.tmp'
    temporary.write_text(json.dumps(data, indent=2) + '\n')
    os.replace(temporary, output / 'raw.json')
    from report import write_report
    write_report(output / 'raw.json', output / 'report.html')


def inspect_scg(compiler, src, work, timeout, count, native_batch=0):
    """Inspect one separate compilation so tracing is outside measured trials."""
    with tempfile.TemporaryDirectory(prefix='scg-inspect-', dir=work) as directory:
        path = Path(directory)
        env = os.environ.copy()
        for key in ('ZINC_SCG_OBJECT', 'ZINC_SCG_DEFER', 'ZINC_SCG_BATCH_SIZE'):
            env.pop(key, None)
        env.update(ZINC_BACKEND='llvm', ZINC_SCG_TRACE='1', ZINC_SCG_SPLIT_DIR=str(path))
        if native_batch:
            env['ZINC_SCG_BATCH_SIZE'] = str(native_batch)
        result = subprocess.run([str(compiler), str(src), str(path / 'module.ll')], cwd=ROOT,
                                env=env, capture_output=True, text=True, timeout=timeout)
        if result.returncode:
            raise RuntimeError('SCG inspection failed: ' + (result.stderr + result.stdout)[-2000:])
        records = {}
        for line in result.stdout.splitlines():
            if line.startswith('SCG preflight '):
                name, separator, classification = line[len('SCG preflight '):].partition(': ')
                if separator and name.startswith('f') and name[1:].isdigit():
                    records[name] = classification
        if len(records) != count or any(value not in ('native-candidate', 'not-classified-native') for value in records.values()):
            raise RuntimeError(f'SCG inspection expected {count} generated functions; saw {len(records)}')
        eligible = sum(value == 'native-candidate' for value in records.values())
        direct = (path / 'mode').exists()
        if direct:
            if (path / 'mode').read_text() != 'native\n' or not (path / 'native-executable').is_file():
                raise RuntimeError('invalid SCG native mode marker')
            objects = 0
        else:
            objects = len((path / 'objects.list').read_text().splitlines())
            expected = (eligible + native_batch - 1) // native_batch if native_batch else eligible
            if objects != expected:
                raise RuntimeError(f'SCG object count {objects} differs from expected {expected}')
        return {'generated_functions': count, 'native_candidates': eligible,
                'llvm_owned_generated': 0 if direct else count - eligible,
                'actual_eligibility_percent': 100 * eligible / count if count else None,
                'mode': 'native-only' if direct else 'mixed-or-llvm', 'native_objects': objects,
                'main_owner': 'native' if direct else 'llvm', 'native_batch_size': native_batch}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--modes', nargs='+', choices=tuple(LANGUAGES), default=list(LANGUAGES))
    p.add_argument('--functions', nargs='+', type=int, default=[100, 1000, 10000])
    p.add_argument('--eligibility', nargs='+', type=int, default=[0, 10, 25, 50, 75, 90, 100])
    p.add_argument('--profiles', nargs='+', choices=['default', 'optimized'], default=['default', 'optimized'])
    p.add_argument('--runs', type=positive, default=20)
    p.add_argument('--warmups', type=int, default=1)
    p.add_argument('--timeout', type=float, default=300)
    p.add_argument('--scg-native-batch', type=int, default=0, help='SCG compiler batch size, 2–64; zero disables')
    p.add_argument('--compiler', type=Path, default=ROOT / 'build/zincc')
    p.add_argument('--output', type=Path, default=ROOT / 'benchmarks/results')
    args = p.parse_args()
    if any(n < 0 for n in args.functions) or any(n < 0 or n > 100 for n in args.eligibility) or args.warmups < 0 or not math.isfinite(args.timeout) or args.timeout <= 0 or args.scg_native_batch != 0 and not 2 <= args.scg_native_batch <= 64:
        p.error('invalid workload, eligibility, warmups or timeout')
    if not hasattr(os, 'wait4') or platform.system() != 'Linux':
        p.error('Linux with wait4 is required')
    compiler = args.compiler.resolve()
    args.output.mkdir(parents=True, exist_ok=True)
    versions = {}
    for mode in args.modes:
        executable = str(compiler) if mode.startswith('zinc-') else shutil.which(mode)
        if executable and available(mode, compiler):
            if mode.startswith('zinc-'):
                versions[mode] = str(compiler)
            else:
                result = subprocess.run([executable, '--version' if mode != 'go' else 'version'], capture_output=True, text=True)
                versions[mode] = (result.stdout or result.stderr).splitlines()[0:1]
    environment = {'platform': platform.platform(), 'machine': platform.machine(), 'cpu_count': os.cpu_count(), 'compilers': versions,
                   'workload': 'scalar-call-chain-v2',
                   'scg_native_batch_size': args.scg_native_batch,
                   'notes': 'Warm process/page caches; fresh output each build. RSS is maximum of individual measured processes, not concurrent tree memory. SCG compile_link includes linker.'}
    (args.output / 'environment.json').write_text(json.dumps(environment, indent=2) + '\n')
    rows = []
    save_results(args.output, environment, rows, False)
    with tempfile.TemporaryDirectory(prefix='zinc-compiler-bench-') as tmp:
        work = Path(tmp)
        jobs = []
        for count in args.functions:
            for mode in args.modes:
                if mode not in versions:
                    rows.append({'mode': mode, 'functions': count, 'status': 'unavailable'})
                    continue
                percentages = args.eligibility if mode == 'zinc-scg' and count else [100]
                for percentage in percentages:
                    for profile in args.profiles:
                        ext = {'zinc': 'zn', 'c': 'c', 'rust': 'rs', 'go': 'go'}[LANGUAGES[mode]]
                        src = work / f'fixture-{len(jobs)}.{ext}'
                        src.write_text(source(LANGUAGES[mode], count, percentage))
                        job = {'mode': mode, 'functions': count, 'eligibility_requested': percentage,
                               'profile': profile, 'source': src, 'failed': False}
                        if mode == 'zinc-scg':
                            try:
                                job['scg_ownership'] = inspect_scg(compiler, src, work, args.timeout, count, args.scg_native_batch)
                            except (OSError, subprocess.TimeoutExpired, RuntimeError) as error:
                                job['failed'] = True
                                rows.append({'mode': mode, 'functions': count, 'eligibility_requested': percentage,
                                             'profile': profile, 'status': 'inspection_failed', 'error': str(error)})
                        jobs.append(job)
                        save_results(args.output, environment, rows, False)
        # Rotate the starting job per trial to reduce ordering bias.
        for trial in range(-args.warmups, args.runs):
            offset = (trial + args.warmups) % len(jobs) if jobs else 0
            for job in jobs[offset:] + jobs[:offset]:
                if job['failed']:
                    continue
                mode, count = job['mode'], job['functions']
                percentage, profile = job['eligibility_requested'], job['profile']
                output = work / 'program'
                output.unlink(missing_ok=True)
                row = {'mode': mode, 'functions': count, 'eligibility_requested': percentage,
                       'profile': profile, 'trial': trial, 'status': 'ok', 'phases': {}}
                if 'scg_ownership' in job:
                    row['scg_ownership'] = job['scg_ownership']
                try:
                    for command, env, phase in commands(mode, job['source'], output, profile, compiler, args.scg_native_batch):
                        row['phases'][phase] = measure(command, env, args.timeout)
                    row['executable_bytes'] = output.stat().st_size
                    start = time.perf_counter_ns()
                    result = subprocess.run([str(output)], capture_output=True, timeout=args.timeout)
                    row['runtime_ms'] = (time.perf_counter_ns() - start) / 1e6
                    if result.returncode != 42 or result.stdout:
                        raise RuntimeError(f'behavior mismatch: exit={result.returncode} stdout={result.stdout!r}')
                except (OSError, subprocess.TimeoutExpired, RuntimeError) as error:
                    row['status'], row['error'] = 'failed', str(error)
                    job['failed'] = True
                if trial >= 0 or row['status'] != 'ok':
                    rows.append(row)
                    save_results(args.output, environment, rows, False)
                print(f"{mode} n={count} eligibility={percentage} {profile} trial={trial}: {row['status']}", flush=True)
    save_results(args.output, environment, rows, True)
    # Missing optional compilers are reported separately; an attempted workload
    # that fails must make automation fail even though its report is complete.
    if any(row['status'] in ('failed', 'inspection_failed') for row in rows):
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
