"""Measure Zinc compilation without rebuilding or deleting an existing build."""

import argparse
import csv
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
LINKED = {
    "native-cc": ("zinc-core.o", "compiler"),
    "native-ld": ("zinc-native.o", "native-runtime"),
    "native-dynamic": ("libzinc-native.so", "native-shared-runtime"),
}
RUNTIMES = [ROOT / "runtime" / name for name in (
    "zinc_runtime.ll", "zinc_bytes.ll", "zinc_fs.ll", "zinc_fs_posix.ll",
    "zinc_path.ll", "zinc_process_posix.ll",
)]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def positive(value):
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def nonnegative(value):
    number = int(value)
    if number < 0:
        raise argparse.ArgumentTypeError("must be a nonnegative integer")
    return number


def timed(command, *, env, timeout, log, require_success):
    start = time.perf_counter_ns()
    try:
        process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, start_new_session=True)
    except OSError as error:
        raise RuntimeError(f"{command[0]}: {error}") from error
    timed_out = False
    try:
        stdout, stderr = process.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        stdout, stderr = process.communicate()
    except BaseException:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.communicate()
        raise
    finally:
        # A workload may exit after spawning a background child with closed
        # stdio. Keep such descendants from leaking into the next trial.
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    elapsed_ms = (time.perf_counter_ns() - start) / 1_000_000
    result = subprocess.CompletedProcess(command, process.returncode, stdout, stderr)
    log.with_suffix(".stdout").write_bytes(result.stdout)
    log.with_suffix(".stderr").write_bytes(result.stderr)
    if timed_out:
        raise RuntimeError(f"{command[0]}: timed out after {timeout} seconds (process group stopped)")
    if require_success and result.returncode:
        diagnostic = result.stderr.decode(errors="replace")[-3000:]
        raise RuntimeError(f"command failed ({result.returncode}): {command!r}\n{diagnostic}")
    return elapsed_ms, result


def generated_source(count):
    functions = [
        f"fn work{i} [int value] int [ = [value mul 17 add {i + 1}] mod 1000003 ]"
        for i in range(count)
    ]
    body = ["fn main [] int [", "    int value = 1"]
    body += [f"    value = work{i} [value]" for i in range(count)]
    body += ["    = value mod 127", "]"]
    return "\n".join(functions + body) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, action="append", help="source fixture; repeat to compare several")
    parser.add_argument("--functions", type=nonnegative, help="add a generated N-function workload (default: 128 without --source)")
    parser.add_argument("--runs", type=positive, default=5)
    parser.add_argument("--warmups", type=nonnegative, default=1)
    parser.add_argument("--backend", choices=("both", "all", "llvm", "native", *LINKED), default="both")
    parser.add_argument("--profile", choices=("baseline", "release", "native"), default="baseline")
    parser.add_argument("--build-dir", type=Path, default=ROOT / "build/bench")
    parser.add_argument("--compiler", type=Path, default=ROOT / "build/zincc")
    parser.add_argument("--clang", default=os.environ.get("CLANG", "clang"))
    parser.add_argument("--timeout", type=float, default=30, help="seconds per compiler/linker/program invocation")
    args = parser.parse_args()
    if not math.isfinite(args.timeout) or args.timeout <= 0:
        parser.error("--timeout must be a finite positive number")
    compiler = args.compiler.resolve()
    if not compiler.is_file() or not os.access(compiler, os.X_OK):
        parser.error(f"compiler is unavailable: {compiler}; run make compiler first")
    sources = [source.resolve() for source in (args.source or [ROOT / "benchmarks/compile/hello.zn"])]
    for source in sources:
        if not source.is_file():
            parser.error(f"source does not exist: {source}")
    if len(sources) != len(set(sources)):
        parser.error("each --source must name a different file")
    groups = {"both": ("llvm", "native"), "all": ("llvm", "native", *LINKED)}
    backends = groups.get(args.backend, (args.backend,))
    runtimes = list(RUNTIMES) if "llvm" in backends else []
    for backend in backends:
        if backend in LINKED:
            name, target = LINKED[backend]
            runtime = ROOT / "build" / name
            if not runtime.is_file():
                parser.error(f"missing {name} for {backend}, run make {target}")
            runtimes.append(runtime)
    clang = shutil.which(args.clang) if "llvm" in backends else None
    if "llvm" in backends and not clang:
        parser.error(f"Clang is unavailable: {args.clang}")
    if clang:
        clang = str(Path(clang).resolve())
    llvm_flags = ["-O2"] if args.profile == "baseline" else ["-O3"]
    if args.profile == "native":
        llvm_flags.append("-march=native")
    args.build_dir.mkdir(parents=True, exist_ok=True)
    output = Path(tempfile.mkdtemp(prefix="run-", dir=args.build_dir.resolve()))
    count = args.functions if args.functions is not None else (0 if args.source else 128)
    if count:
        source = output / f"generated-{count}.zn"
        source.write_text(generated_source(count), encoding="utf-8")
        sources.append(source)

    env = dict(os.environ)
    git = shutil.which("git")
    git_head = git_dirty = None
    if git:
        head = subprocess.run([git, "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True)
        status = subprocess.run([git, "status", "--porcelain"], cwd=ROOT, capture_output=True, text=True)
        git_head = head.stdout.strip() if head.returncode == 0 else None
        git_dirty = bool(status.stdout) if status.returncode == 0 else None
    metadata = {
        "compiler": str(compiler), "compiler_sha256": digest(compiler),
        "git_commit": git_head, "working_tree_dirty": git_dirty,
        "platform": platform.platform(), "profile": args.profile, "llvm_flags": llvm_flags,
        "runs": args.runs, "warmups": args.warmups,
        "timing": "wall clock, including subprocess startup; compile excludes program execution",
        "cross_backend_validation": len(backends) > 1,
        "runtime_sha256": {path.name: digest(path) for path in runtimes},
    }
    samples = []
    summaries = []
    try:
        if clang:
            _, version = timed([clang, "--version"], env=env, timeout=args.timeout,
                               log=output / "clang-version", require_success=True)
            metadata["clang"] = version.stdout.decode(errors="replace").splitlines()[0]
        for source_index, source in enumerate(sources):
            expected_behavior = None
            for iteration in range(args.warmups + args.runs):
                # Rotate the first backend across trials.
                offset = iteration % len(backends)
                order = backends[offset:] + backends[:offset]
                for backend in order:
                    label = f"{source_index}-{backend}-{iteration}"
                    binary = output / label
                    artifact = output / f"{label}.ll" if backend == "llvm" else binary
                    compile_env = dict(env, ZINC_BACKEND=backend, ZINC_ROOT=str(ROOT))
                    emission_ms, _ = timed(
                        [str(compiler), str(source), str(artifact)], env=compile_env,
                        timeout=args.timeout, log=output / f"{label}-emit", require_success=True,
                    )
                    link_ms = 0.0
                    if backend == "llvm":
                        link_ms, _ = timed(
                            [clang, "-Wno-override-module", *llvm_flags, str(artifact),
                             *map(str, RUNTIMES), "-o", str(binary)], env=env,
                            timeout=args.timeout, log=output / f"{label}-link", require_success=True,
                        )
                    runtime_ms, result = timed(
                        [str(binary)], env=env, timeout=args.timeout,
                        log=output / f"{label}-run", require_success=False,
                    )
                    if result.returncode < 0:
                        raise RuntimeError(f"{source}: {backend} program terminated by signal {-result.returncode}")
                    behavior = (result.returncode, result.stdout, result.stderr)
                    if expected_behavior is None:
                        expected_behavior = behavior
                    if behavior != expected_behavior:
                        raise RuntimeError(f"{source}: exit status/stdout/stderr differ across backends or trials")
                    if iteration >= args.warmups:
                        samples.append({
                            "source": str(source), "backend": backend,
                            "trial": iteration - args.warmups, "emission_ms": emission_ms,
                            "link_ms": link_ms, "compile_ms": emission_ms + link_ms,
                            "runtime_ms": runtime_ms, "binary_bytes": binary.stat().st_size,
                            "exit_status": result.returncode,
                        })
            for backend in backends:
                selected = [sample for sample in samples if sample["source"] == str(source) and sample["backend"] == backend]
                summary = {"source": str(source), "source_sha256": digest(source), "backend": backend}
                for field in ("emission_ms", "link_ms", "compile_ms", "runtime_ms", "binary_bytes"):
                    summary[field] = statistics.median(sample[field] for sample in selected)
                summaries.append(summary)
                print(f"{source.name:24} {backend:14} compile={summary['compile_ms']:.3f} ms "
                      f"emit={summary['emission_ms']:.3f} link={summary['link_ms']:.3f} "
                      f"run={summary['runtime_ms']:.3f} bytes={summary['binary_bytes']:g}")
    except (RuntimeError, OSError, subprocess.SubprocessError) as error:
        print(f"benchmark failed: {error}\nArtifacts: {output}", file=sys.stderr)
        return 1

    (output / "results.json").write_text(json.dumps({"metadata": metadata, "summary": summaries, "samples": samples}, indent=2) + "\n", encoding="utf-8")
    with (output / "samples.csv").open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(samples[0]))
        writer.writeheader()
        writer.writerows(samples)
    print(f"Results: {output / 'results.json'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
