#!/usr/bin/env python3
"""Compare end-to-end LLVM and experimental SCG build costs."""
import argparse
import json
import os
from pathlib import Path
import platform
import resource
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

from scg_build import build as build_scg

ROOT = Path(__file__).resolve().parent.parent
RUNTIMES = [
    ROOT / "runtime" / name
    for name in (
        "zinc_runtime.ll", "zinc_bytes.ll", "zinc_fs.ll", "zinc_fs_posix.ll",
        "zinc_path.ll", "zinc_process_posix.ll",
    )
]


def make_source(function_count, mixed):
    lines = []
    if mixed:
        lines.extend((
            "fn llvm_middle [int value] int [",
            "    float wide = value as float",
            "    int narrowed = wide as int",
            "    = leaf narrowed",
            "]",
        ))
    entry = "bridge [f0 38]" if mixed else "f0 40"
    lines.append(f"fn main [] int [ = {entry} ]")
    for index in range(function_count):
        target = f"f{index + 1}" if index + 1 < function_count else "leaf"
        lines.append(f"fn f{index} [int value] int [ = {target} value ]")
    lines.append("fn leaf [int value] int [ = value add 2 ]")
    if mixed:
        lines.append("fn bridge [int value] int [ = llvm_middle value ]")
    return "\n".join(lines) + "\n"


def build(mode, source, output, zincc, clang):
    if mode.startswith("scg-"):
        build_scg(source, output, zincc, clang)
        return

    env = os.environ.copy()
    for key in ("ZINC_SCG_OBJECT", "ZINC_SCG_SPLIT_DIR", "ZINC_SCG_DEFER", "ZINC_SCG_TRACE", "ZINC_SCG_BATCH_SIZE"):
        env.pop(key, None)
    env["ZINC_BACKEND"] = "llvm"
    module = output.with_suffix(".ll")
    subprocess.run([zincc, str(source), str(module)], cwd=ROOT, env=env,
                   check=True, stdout=subprocess.DEVNULL)
    subprocess.run([
        clang, "-Wno-override-module", "-O2", str(module),
        *(str(runtime) for runtime in RUNTIMES), "-lm", "-o", str(output),
    ], cwd=ROOT, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def measure(mode, source, output, zincc, clang):
    read_fd, write_fd = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.close(read_fd)
        started = time.perf_counter_ns()
        try:
            build(mode, source, output, zincc, clang)
            usage = resource.getrusage(resource.RUSAGE_CHILDREN)
            result = {
                "ok": True,
                "wall_ms": (time.perf_counter_ns() - started) / 1_000_000,
                "peak_child_rss_kib": usage.ru_maxrss,
            }
        except Exception as error:
            result = {"ok": False, "error": str(error)}
        os.write(write_fd, json.dumps(result).encode())
        os.close(write_fd)
        os._exit(0 if result["ok"] else 1)

    os.close(write_fd)
    chunks = []
    while True:
        chunk = os.read(read_fd, 4096)
        if not chunk:
            break
        chunks.append(chunk)
    os.close(read_fd)
    _, status = os.waitpid(pid, 0)
    result = json.loads(b"".join(chunks))
    if status or not result["ok"]:
        raise RuntimeError(f"{mode} build failed: {result.get('error', 'unknown error')}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zincc", default=str(ROOT / "bin/zincc"))
    parser.add_argument("--clang", default=os.environ.get("CLANG", "clang"))
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--functions", type=int, default=32)
    args = parser.parse_args()
    if sys.platform != "linux" or platform.machine() not in ("x86_64", "amd64"):
        parser.error("SCG benchmarks require Linux x86-64")
    if args.runs < 1 or args.functions < 2:
        parser.error("--runs must be positive and --functions must be at least 2")
    if not Path(args.zincc).is_file():
        parser.error(f"compiler not found: {args.zincc}")
    zincc = str(Path(args.zincc).resolve())
    clang = shutil.which(args.clang)
    if not clang:
        parser.error(f"Clang not found: {args.clang}")

    with tempfile.TemporaryDirectory(prefix="zinc-scg-bench-") as temporary:
        work = Path(temporary)
        cases = {
            "llvm-native-workload": ("llvm", make_source(args.functions, False)),
            "scg-native-only": ("scg-native", make_source(args.functions, False)),
            "llvm-mixed-workload": ("llvm", make_source(args.functions, True)),
            "scg-mixed": ("scg-mixed", make_source(args.functions, True)),
        }
        print("mode,median_wall_ms,median_peak_child_rss_kib,runs")
        for label, (mode, text) in cases.items():
            source = work / f"{label}.zn"
            source.write_text(text, encoding="utf-8")
            samples = []
            for index in range(args.runs):
                output = work / f"{label}-{index}"
                samples.append(measure(mode, source, output, zincc, clang))
                completed = subprocess.run([output], check=False)
                if completed.returncode != 42:
                    raise RuntimeError(f"{label} executable returned {completed.returncode}, expected 42")
            wall = statistics.median(sample["wall_ms"] for sample in samples)
            rss = statistics.median(sample["peak_child_rss_kib"] for sample in samples)
            print(f"{label},{wall:.2f},{rss:.0f},{args.runs}")


if __name__ == "__main__":
    main()
