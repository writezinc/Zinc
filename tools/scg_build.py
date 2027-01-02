#!/usr/bin/env python3
"""Experimental Linux x86-64 mixed-backend build for a Zinc source file."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
RUNTIMES = [
    ROOT / "runtime" / name
    for name in (
        "zinc_runtime.ll", "zinc_bytes.ll", "zinc_fs.ll", "zinc_fs_posix.ll",
        "zinc_path.ll", "zinc_process_posix.ll",
    )
]


def runtime_object(clang):
    """Compile the LLVM runtime once per toolchain and runtime version."""
    program = shutil.which(clang) or clang
    key = hashlib.sha256()
    try:
        info = os.stat(program)
        key.update(f"{os.path.realpath(program)}|{info.st_size}|{info.st_mtime_ns}".encode())
        for path in RUNTIMES:
            key.update(path.read_bytes())
        cached = ROOT / "build" / f"scg-runtime-{key.hexdigest()[:16]}.o"
        if cached.is_file():
            return [cached]
        with tempfile.TemporaryDirectory(prefix=".scg-runtime-", dir=cached.parent) as temporary:
            work = Path(temporary)
            objects = []
            for path in RUNTIMES:
                objects.append(work / f"{path.stem}.o")
                subprocess.run([clang, "-Wno-override-module", "-O2", "-c", str(path),
                                "-o", str(objects[-1])], check=True)
            merged = work / "runtime.o"
            subprocess.run([clang, "-r", "-nostdlib", *map(str, objects), "-o", str(merged)], check=True)
            os.replace(merged, cached)
        return [cached]
    except OSError:
        # A read-only checkout still builds, without the cache.
        return RUNTIMES


def build(source, output, zincc, clang, optimization="-O2", depfile=None, batch_objects=0, native_batch=0):
    if sys.platform != "linux" or platform.machine() not in ("x86_64", "amd64"):
        raise ValueError("the SCG prototype supports Linux x86-64 only")
    source = Path(source).absolute()
    output = Path(output).absolute()
    if depfile is not None:
        depfile = Path(depfile).absolute()
    if not output.parent.is_dir():
        raise ValueError("the output directory must already exist")
    if batch_objects != 0 and not 2 <= batch_objects <= 512:
        raise ValueError("batch size must be between 2 and 512, or zero to disable")
    if native_batch != 0 and not 2 <= native_batch <= 64:
        raise ValueError("native batch size must be between 2 and 64, or zero to disable")
    if native_batch and batch_objects:
        raise ValueError("choose either native batching or relocatable linker batching")
    with tempfile.TemporaryDirectory(prefix=".zinc-scg-", dir=output.parent) as temporary:
        work = Path(temporary)
        env = os.environ.copy()
        for key in ("ZINC_SCG_OBJECT", "ZINC_SCG_DEFER", "ZINC_SCG_BATCH_SIZE",
                    "ZINC_SCG_SPLIT_DIR", "ZINC_SCG_MODULE_DIR", "ZINC_SCG_PREFER_NATIVE"):
            env.pop(key, None)
        env["ZINC_BACKEND"] = "llvm"
        env["ZINC_ROOT"] = str(ROOT)
        # The batch options measure the older one-object-per-function layout.
        if native_batch or batch_objects:
            env["ZINC_SCG_SPLIT_DIR"] = str(work)
        else:
            env["ZINC_SCG_MODULE_DIR"] = str(work)
            if optimization == "-O0":
                env["ZINC_SCG_PREFER_NATIVE"] = "1"
        if native_batch:
            env["ZINC_SCG_BATCH_SIZE"] = str(native_batch)
        llvm = work / "module.ll"
        compile_args = [zincc, str(source), str(llvm)]
        if depfile is not None:
            compile_args.append(str(depfile))
        subprocess.run(compile_args, env=env, check=True)
        mode = work / "mode"
        if mode.exists():
            if mode.read_text(encoding="utf-8") != "native\n":
                raise ValueError("invalid SCG mode marker")
            binary = work / "native-executable"
            if not binary.is_file():
                raise ValueError("SCG direct executable is missing")
            os.replace(binary, output)
            return
        names = (work / "objects.list").read_text(encoding="utf-8").splitlines()
        if any(not re.fullmatch(r"(?:0|[1-9][0-9]*)\.o", name) for name in names) or len(set(names)) != len(names):
            raise ValueError("invalid SCG object manifest")
        objects = [work / name for name in names]
        if any(not obj.is_file() for obj in objects):
            raise ValueError("SCG object manifest references a missing object")
        if batch_objects:
            objects = batch_native_objects(objects, work, clang, batch_objects)
        network_runtime = uses_network_runtime(llvm)
        network_args = []
        if network_runtime:
            network_args = [str(ROOT / "runtime/zinc_net.c"), "-lcurl", "-lcrypto", "-pthread"]
        link_args = []
        marker = "; zinc-link: "
        for line in llvm.read_text(encoding="utf-8").splitlines():
            if line.startswith(marker):
                library = line[len(marker):]
                if library and library != "c" and library not in {arg[2:] for arg in link_args}:
                    link_args.append(f"-l{library}")
        if "-lzinc_udp" in link_args:
            link_args[link_args.index("-lzinc_udp")] = str(ROOT / "runtime/zinc_udp.c")
        binary = work / "program"
        subprocess.run([clang, "-Wno-override-module", optimization, str(llvm),
                        *(str(obj) for obj in objects), *(str(path) for path in runtime_object(clang)),
                        *network_args,
                        *link_args, "-no-pie", "-lm", "-o", str(binary)], check=True)
        os.replace(binary, output)


def batch_native_objects(objects, work, clang, batch_size):
    """Merge groups of already-generated objects without recompiling code."""
    merged = []
    for start in range(0, len(objects), batch_size):
        group = objects[start:start + batch_size]
        if len(group) == 1:
            merged.append(group[0])
            continue
        target = work / f'batch-{start // batch_size}.o'
        subprocess.run([clang, '-r', '-nostdlib', *(str(obj) for obj in group),
                        '-o', str(target)], check=True)
        if not target.is_file():
            raise ValueError('SCG object batch output is missing')
        merged.append(target)
    return merged


def uses_network_runtime(module):
    marker = "call ptr @zinc_net_call("
    for line in module.read_text(encoding="utf-8").splitlines():
        instruction = line.lstrip()
        if instruction.startswith("%") and marker in instruction:
            return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--zincc", default=str(ROOT / "bin/zincc"))
    parser.add_argument("--clang", default=os.environ.get("CLANG", "clang"))
    parser.add_argument("--opt", choices=("-O0", "-O1", "-O2", "-O3"), default="-O2")
    parser.add_argument("--depfile", type=Path)
    parser.add_argument("--batch-objects", type=int, default=0, metavar="N",
                        help="experimentally merge groups of 2–512 native objects before final linking")
    parser.add_argument("--native-batch", type=int, default=0, metavar="N",
                        help="experimentally emit up to 64 native functions per object")
    args = parser.parse_args()
    build(args.source, args.output, args.zincc, args.clang, args.opt, args.depfile, args.batch_objects, args.native_batch)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        print(f"SCG build failed: {exc}", file=sys.stderr)
        sys.exit(1)
