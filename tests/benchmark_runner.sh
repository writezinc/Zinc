#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TEST_ROOT=$(mktemp -d "$ROOT/build/benchmark-test.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT HUP INT TERM
printf 'keep existing output\n' > "$TEST_ROOT/sentinel"
cp "$ROOT/benchmarks/compile/hello.zn" "$TEST_ROOT/source with spaces.zn"

(cd "$TEST_ROOT" && sh "$ROOT/benchmarks/compile/run.sh" \
    --source 'source with spaces.zn' --functions 4 --runs 2 --warmups 0 \
    --build-dir "$TEST_ROOT/output") > "$TEST_ROOT/run.log"
test "$(cat "$TEST_ROOT/sentinel")" = 'keep existing output'

python3 - "$ROOT" "$TEST_ROOT/output" <<'PY'
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import sys
import time

root, output = map(Path, sys.argv[1:])
reports = list(output.glob("run-*/results.json"))
assert len(reports) == 1
report = json.loads(reports[0].read_text())
assert report["metadata"]["compiler_sha256"] == hashlib.sha256((root / "build/zincc").read_bytes()).hexdigest()
assert report["metadata"]["cross_backend_validation"]
assert report["metadata"]["llvm_flags"] == ["-O2"]
assert len(report["summary"]) == 4
assert len(report["samples"]) == 8
for row in report["summary"]:
    assert row["compile_ms"] >= 0 and row["binary_bytes"] > 0
assert {sample["backend"] for sample in report["samples"]} == {"llvm", "native"}
assert (reports[0].parent / "samples.csv").is_file()
print("Benchmark repeated samples, behavior parity and output preservation: passed")

spec = importlib.util.spec_from_file_location("zinc_benchmark", root / "benchmarks/compile/run.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
pid_file = output / "child.pid"
code = "\n".join([
    "import subprocess, sys, time",
    "from pathlib import Path",
    "child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(60)'])",
    f"Path({str(pid_file)!r}).write_text(str(child.pid))",
    "print('partial output before timeout', flush=True)",
    "time.sleep(60)",
])
try:
    runner.timed([sys.executable, "-c", code], env=dict(os.environ), timeout=3,
                 log=output / "timeout", require_success=True)
    raise AssertionError("benchmark invocation did not time out")
except RuntimeError as error:
    assert "timed out" in str(error), error
assert "partial output" in (output / "timeout.stdout").read_text()
pid = int(pid_file.read_text())
status = Path(f"/proc/{pid}/stat")
# A killed process can take a moment to go away.
for _ in range(50):
    try:
        state = status.read_text().split(")", 1)[1].strip().split()[0]
    except (FileNotFoundError, ProcessLookupError):
        state = None
    if state in (None, "Z", "X"):
        break
    time.sleep(0.1)
assert state in (None, "Z", "X"), "timed-out child is still running"
print("Benchmark timeout stops subprocess descendants and saves partial output: passed")
PY

# Exercise integrated linking from outside the checkout. Only LLVM needs
# the runner's separate Clang phase. Use the installed Clang as a C driver.
(cd "$TEST_ROOT" && ZINC_CC="${CLANG:-clang}" sh "$ROOT/benchmarks/compile/run.sh" \
    --backend native-cc --clang /bin/false --source 'source with spaces.zn' \
    --runs 1 --warmups 0 --build-dir "$TEST_ROOT/linked") > "$TEST_ROOT/linked.log"
python3 - "$ROOT" "$TEST_ROOT/linked" <<'PY'
import hashlib
import json
from pathlib import Path
import sys
root, output = map(Path, sys.argv[1:])
report = json.loads(next(output.glob("run-*/results.json")).read_text())
assert not report["metadata"]["cross_backend_validation"]
assert report["metadata"]["runtime_sha256"] == {
    "zinc-core.o": hashlib.sha256((root / "build/zinc-core.o").read_bytes()).hexdigest()
}
sample, = report["samples"]
assert sample["backend"] == "native-cc" and sample["link_ms"] == 0
assert sample["exit_status"] == 0
print("Linked benchmark records the Zinc object and integrated link time: passed")
PY

if sh "$ROOT/benchmarks/compile/run.sh" --runs 0 --build-dir "$TEST_ROOT/invalid" > "$TEST_ROOT/invalid.log" 2>&1; then
    echo 'benchmark accepted zero measured trials' >&2
    exit 1
fi
test ! -e "$TEST_ROOT/invalid"
if sh "$ROOT/benchmarks/compile/run.sh" --timeout nan > "$TEST_ROOT/nan.log" 2>&1; then
    echo 'benchmark accepted a non-finite timeout' >&2
    exit 1
fi

# An attempted scalar workload failure must be visible to both CI and readers.
if python3 "$ROOT/benchmarks/compiler/runner.py" --compiler /bin/false \
    --modes zinc-native zinc-scg --functions 2 --eligibility 50 \
    --profiles default --runs 1 --warmups 0 --output "$TEST_ROOT/scalar-failure" \
    > "$TEST_ROOT/scalar-failure.log" 2>&1; then
    echo 'scalar benchmark accepted failed workloads' >&2
    exit 1
fi
python3 - "$TEST_ROOT/scalar-failure" <<'PY'
import json
from pathlib import Path
import sys
output = Path(sys.argv[1])
data = json.loads((output / 'raw.json').read_text())
assert data['complete']
assert {row['status'] for row in data['samples']} == {'failed', 'inspection_failed'}
assert 'Completed with failures' in (output / 'report.html').read_text()
print('Scalar benchmark failed workloads produce a report and nonzero exit: passed')
PY
