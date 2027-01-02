#!/usr/bin/env python3
"""Build a temporary instrumented compiler and report per-stage CPU time.

Linux libc clock() is sampled in a disposable compiler, not the release build.
The reported parse phase includes all function work; the IR values are nested
within it. Output is diagnostic and is not a substitute for a sampling profiler.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from adapters.compiler import ROOT, RUNTIMES


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise RuntimeError(f'instrumentation anchor changed: {old!r}')
    return text.replace(old, new, 1)


def instrument(text):
    text = "extern fn clock [] int\nint g_prof_validate = 0\nint g_prof_opt = 0\nint g_prof_lower = 0\n" + text
    text = replace_once(text, 'fn ir_end_function [int unused] int [\n    str raw = ir_storage_serialize 0',
                        'fn ir_end_function [int unused] int [\n    int prof_start = clock []\n    str raw = ir_storage_serialize 0')
    text = replace_once(text, '    # --check-json discards generated code, so stop after validating the',
                        '    g_prof_validate = g_prof_validate add [[clock []] sub prof_start]\n    # --check-json discards generated code, so stop after validating the')
    text = replace_once(text, '    str optimized = ir_run_optimization_pipeline raw',
                        '    prof_start = clock []\n    str optimized = ir_run_optimization_pipeline raw\n    g_prof_opt = g_prof_opt add [[clock []] sub prof_start]')
    text = replace_once(text, '    if [not g_scg_defer] [ ir_lower_optimized g_ir_function_name, g_ir_function_ret, g_ir_function_params, g_ir_function_param_count, optimized ]',
                        '    prof_start = clock []\n    if [not g_scg_defer] [ ir_lower_optimized g_ir_function_name, g_ir_function_ret, g_ir_function_params, g_ir_function_param_count, optimized ]\n    g_prof_lower = g_prof_lower add [[clock []] sub prof_start]')
    text = replace_once(text, '    scan_top source\n    if [g_fatal_error]',
                        "    int prof_scan_start = clock []\n    scan_top source\n    int prof_scan = [clock []] sub prof_scan_start\n    io.print 'PROFILE scan_us [prof_scan]'\n    if [g_fatal_error]")
    text = replace_once(text, '    ir_module_begin 0\n    reset source',
                        '    int prof_parse_start = clock []\n    ir_module_begin 0\n    reset source')
    text = replace_once(text, '    if [g_fatal_error or g_error or g_check_mode] [\n        scg_trace_close []',
                        "    int prof_parse = [clock []] sub prof_parse_start\n    io.print 'PROFILE parse_inclusive_us [prof_parse]'\n    io.print 'PROFILE ir_validate_us [g_prof_validate]'\n    io.print 'PROFILE ir_optimize_us [g_prof_opt]'\n    io.print 'PROFILE ir_lower_us [g_prof_lower]'\n    if [g_fatal_error or g_error or g_check_mode] [\n        scg_trace_close []")
    text = replace_once(text, '    = ir_module_finish 0\n]',
                        "    int prof_finish_start = clock []\n    str prof_output = ir_module_finish 0\n    int prof_finish = [clock []] sub prof_finish_start\n    io.print 'PROFILE module_finish_us [prof_finish]'\n    = prof_output\n]")
    text = replace_once(text, '    str source = load_program argv[1]',
                        "    int prof_load_start = clock []\n    str source = load_program argv[1]\n    int prof_load = [clock []] sub prof_load_start\n    io.print 'PROFILE module_load_us [prof_load]'")
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sources', nargs='+', type=Path)
    parser.add_argument('--compiler', type=Path, default=ROOT / 'build/zincc')
    parser.add_argument('--clang', default='clang')
    parser.add_argument('--timeout', type=int, default=300)
    args = parser.parse_args()
    if args.timeout < 1:
        parser.error('--timeout must be positive')
    files = [line.strip() for line in (ROOT / 'compiler/sources.list').read_text().splitlines()
             if line.strip() and not line.lstrip().startswith('#')]
    source = '\n'.join((ROOT / file).read_text() for file in files)
    with tempfile.TemporaryDirectory(prefix='zinc-profile-') as directory:
        work = Path(directory)
        combined, module, binary = work / 'compiler.zn', work / 'compiler.ll', work / 'compiler'
        combined.write_text(instrument(source))
        env = os.environ.copy()
        for key in ('ZINC_BACKEND', 'ZINC_SCG_DEFER', 'ZINC_SCG_TRACE', 'ZINC_SCG_OBJECT', 'ZINC_SCG_SPLIT_DIR', 'ZINC_SCG_BATCH_SIZE'):
            env.pop(key, None)
        subprocess.run([str(args.compiler.resolve()), str(combined), str(module)], cwd=ROOT, env=env, check=True, timeout=args.timeout)
        subprocess.run([args.clang, '-Wno-override-module', '-O2', str(module), *(str(r) for r in RUNTIMES), '-o', str(binary)], cwd=ROOT, check=True, timeout=args.timeout)
        for path in args.sources:
            print(f'=== {path} ===', flush=True)
            subprocess.run([str(binary), str(path.resolve()), str(work / 'output.ll')], cwd=ROOT, env=env, check=True, timeout=args.timeout)


if __name__ == '__main__':
    main()
