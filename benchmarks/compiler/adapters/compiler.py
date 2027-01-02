"""Compiler command definitions. Zinc LLVM and SCG include their link steps."""
import os
from pathlib import Path
import shutil
import sys

ROOT = Path(__file__).resolve().parents[3]
RUNTIMES = [ROOT / 'runtime' / name for name in ('zinc_runtime.ll', 'zinc_bytes.ll', 'zinc_fs.ll', 'zinc_fs_posix.ll', 'zinc_path.ll', 'zinc_process_posix.ll')]
LANGUAGES = {'zinc-native': 'zinc', 'zinc-llvm': 'zinc', 'zinc-scg': 'zinc', 'gcc': 'c', 'clang': 'c', 'tcc': 'c', 'rustc': 'rust', 'go': 'go'}


def available(mode, compiler):
    if mode.startswith('zinc-'):
        return compiler.is_file() and os.access(compiler, os.X_OK) and (mode == 'zinc-native' or shutil.which('clang'))
    return shutil.which(mode)


def commands(mode, src, output, profile, compiler, scg_native_batch=0):
    env = os.environ.copy()
    for key in ('ZINC_SCG_TRACE', 'ZINC_SCG_DEFER', 'ZINC_SCG_OBJECT', 'ZINC_SCG_SPLIT_DIR', 'ZINC_SCG_BATCH_SIZE'):
        env.pop(key, None)
    opt = '-O0' if profile == 'default' else '-O2'
    if mode == 'zinc-native':
        env['ZINC_BACKEND'] = 'native'
        return [([str(compiler), str(src), str(output)], env, 'compile')]
    if mode == 'zinc-scg':
        return [([sys.executable, str(ROOT / 'tools/scg_build.py'), str(src), '--zincc', str(compiler), '--opt='+opt, '--native-batch', str(scg_native_batch), '-o', str(output)], env, 'compile_link')]
    if mode == 'zinc-llvm':
        env['ZINC_BACKEND'] = 'llvm'
        module = output.with_suffix('.ll')
        return [([str(compiler), str(src), str(module)], env, 'compile'), (['clang', '-Wno-override-module', opt, str(module), *(str(p) for p in RUNTIMES), '-lm', '-o', str(output)], env, 'link')]
    if mode in ('gcc', 'clang', 'tcc'):
        flags = [] if mode == 'tcc' else [opt]
        return [([mode, *flags, str(src), '-o', str(output)], env, 'compile_link')]
    if mode == 'rustc':
        return [(['rustc', '-C', 'opt-level='+('0' if profile == 'default' else '2'), str(src), '-o', str(output)], env, 'compile_link')]
    flags = ['-gcflags=all=-N -l'] if profile == 'default' else []
    return [(['go', 'build', *flags, '-o', str(output), str(src)], env, 'compile_link')]
