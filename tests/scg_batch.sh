#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-batch.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/app.zn" <<'ZINC'
fn f0 [int x] int [ = f1 x ]
fn f1 [int x] int [ = f2 x ]
fn middle [int x] int [ float wide = x as float = f3 [wide as int] ]
fn f2 [int x] int [ = middle x ]
fn f3 [int x] int [ = x add 2 ]
fn main [] int [ = f0 40 ]
ZINC
mkdir "$scratch/objects"
ZINC_SCG_SPLIT_DIR="$scratch/objects" "$ZINCC" "$scratch/app.zn" "$scratch/module.ll"
test "$(wc -l < "$scratch/objects/objects.list")" -eq 4
python3 - "$ROOT" "$scratch/objects" "$CLANG" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, str(Path(sys.argv[1]) / 'tools'))
from scg_build import batch_native_objects
work = Path(sys.argv[2])
objects = [work / name for name in (work / 'objects.list').read_text().splitlines()]
batches = batch_native_objects(objects, work, sys.argv[3], 2)
assert [p.name for p in batches] == ['batch-0.o', 'batch-1.o']
batches = batch_native_objects(objects, work, sys.argv[3], 3)
assert [p.name for p in batches] == ['batch-0.o', '3.o']
PY
readelf -h "$scratch/objects/batch-0.o" | grep -q 'Type:.*REL'
readelf -sW "$scratch/objects/batch-0.o" | grep -q 'GLOBAL.* f0$'
readelf -sW "$scratch/objects/batch-0.o" | grep -q 'GLOBAL.* f1$'
readelf -rW "$scratch/objects/batch-0.o" | grep -q 'middle'
python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --clang "$CLANG" --batch-objects 2 -o "$scratch/app"
status=0
"$scratch/app" || status=$?
test "$status" -eq 42
if python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --batch-objects 1 -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'invalid batch size was accepted' >&2
    exit 1
fi
grep -F 'batch size must be between 2 and 512' "$scratch/error" >/dev/null

# Compiler-produced multi-symbol objects include calls within one batch, across
# batches, and in both directions across the LLVM/native boundary.
mkdir "$scratch/native-batches"
ZINC_SCG_BATCH_SIZE=2 ZINC_SCG_SPLIT_DIR="$scratch/native-batches" "$ZINCC" "$scratch/app.zn" "$scratch/batch-module.ll"
test "$(wc -l < "$scratch/native-batches/objects.list")" -eq 2
readelf -sW "$scratch/native-batches/0.o" | grep -q 'GLOBAL.* f0$'
readelf -sW "$scratch/native-batches/0.o" | grep -q 'GLOBAL.* f1$'
readelf -rW "$scratch/native-batches/0.o" | grep -q 'R_X86_64_PLT32.*f1'
readelf -rW "$scratch/native-batches/0.o" | grep -q 'R_X86_64_PLT32.*f2'
readelf -rW "$scratch/native-batches/1.o" | grep -q 'R_X86_64_PLT32.*middle'
python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --clang "$CLANG" --native-batch 2 -o "$scratch/native-batched-app"
status=0
"$scratch/native-batched-app" || status=$?
test "$status" -eq 42

# A partial batch is published, and invalid environment/options fail safely.
python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --clang "$CLANG" --native-batch 3 -o "$scratch/native-batched-partial"
status=0
"$scratch/native-batched-partial" || status=$?
test "$status" -eq 42
if python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --native-batch 65 -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'invalid native batch size was accepted' >&2
    exit 1
fi
grep -F 'native batch size must be between 2 and 64' "$scratch/error" >/dev/null
if python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --native-batch 2 --batch-objects 2 -o "$scratch/invalid" > "$scratch/error" 2>&1; then
    printf '%s\n' 'two batch modes were accepted together' >&2
    exit 1
fi
grep -F 'choose either native batching or relocatable linker batching' "$scratch/error" >/dev/null

# Six register arguments and System V stack alignment through batched code.
cat > "$scratch/abi.zn" <<'ZINC'
extern fn callback [int a, int b, int c, int d, int e, int f] int
fn six [int a, int b, int c, int d, int e, int f] int [ = callback a, b, c, d, e, f ]
fn pass [int x] int [ = x ]
fn main [] int [ = pass [six 1, 2, 3, 4, 5, 27] ]
ZINC
mkdir "$scratch/abi"
ZINC_SCG_BATCH_SIZE=64 ZINC_SCG_SPLIT_DIR="$scratch/abi" "$ZINCC" "$scratch/abi.zn" "$scratch/abi.ll"
test "$(wc -l < "$scratch/abi/objects.list")" -eq 1
readelf -rW "$scratch/abi/0.o" | grep -q 'R_X86_64_PLT32.*callback'
cat > "$scratch/callback.S" <<'ASM'
.text
.globl callback
.type callback,@function
callback:
    mov %rsp, %rax
    and $15, %eax
    cmp $8, %eax
    jne .Lbad
    lea (%rdi,%rsi), %eax
    add %edx, %eax
    add %ecx, %eax
    add %r8d, %eax
    add %r9d, %eax
    ret
.Lbad:
    mov $99, %eax
    ret
.section .note.GNU-stack,"",@progbits
ASM
"$CLANG" -Wno-override-module -Wl,--fatal-warnings "$scratch/abi.ll" "$scratch/abi/0.o" "$scratch/callback.S" \
    "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" "$ROOT/runtime/zinc_fs.ll" \
    "$ROOT/runtime/zinc_fs_posix.ll" "$ROOT/runtime/zinc_path.ll" "$ROOT/runtime/zinc_process_posix.ll" -lm -o "$scratch/abi-app"
status=0
"$scratch/abi-app" || status=$?
test "$status" -eq 42

# Linker failure during batching must leave a previous executable intact.
printf '%s\n' preserved > "$scratch/existing"
if python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --clang /bin/false --batch-objects 2 -o "$scratch/existing" > "$scratch/error" 2>&1; then
    printf '%s\n' 'failed batch unexpectedly succeeded' >&2
    exit 1
fi
grep -Fx preserved "$scratch/existing" >/dev/null
if python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --clang /bin/false --native-batch 2 -o "$scratch/existing" > "$scratch/error" 2>&1; then
    printf '%s\n' 'failed final link after native batching unexpectedly succeeded' >&2
    exit 1
fi
grep -Fx preserved "$scratch/existing" >/dev/null

# Native-only modules retain their direct path, even when batching is enabled.
printf '%s\n' 'fn main [] int [ = 42 ]' > "$scratch/direct.zn"
python3 "$ROOT/tools/scg_build.py" "$scratch/direct.zn" --zincc "$ZINCC" --clang /bin/false --batch-objects 2 -o "$scratch/direct"
status=0
"$scratch/direct" || status=$?
test "$status" -eq 42
python3 "$ROOT/tools/scg_build.py" "$scratch/direct.zn" --zincc "$ZINCC" --clang /bin/false --native-batch 2 -o "$scratch/direct-native-batch"
status=0
"$scratch/direct-native-batch" || status=$?
test "$status" -eq 42
printf '%s\n' 'SCG bounded object batching and failure handling: passed'
