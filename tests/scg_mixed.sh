#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-mixed.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/app.zn" <<'ZINC'
fn leaf [int x] int [ = x add 2 ]
fn middle [int x] int [
    float wide = x as float
    int narrowed = wide as int
    = leaf narrowed
]
fn bridge [int x] int [ = middle x ]
fn choose [int x] int [ if [x lt 5] [ = 40 ] else [ = 0 ] ]
fn main [] int [ = bridge [choose 3] ]
ZINC
mkdir "$scratch/objects"
ZINC_SCG_TRACE=1 ZINC_SCG_SPLIT_DIR="$scratch/objects" "$ZINCC" "$scratch/app.zn" "$scratch/module.ll" > "$scratch/trace"
grep -Fx 'SCG preflight leaf: native-candidate' "$scratch/trace" >/dev/null
grep -Fx 'SCG preflight bridge: native-candidate' "$scratch/trace" >/dev/null
grep -Fx 'SCG preflight choose: native-candidate' "$scratch/trace" >/dev/null
grep -Fx 'SCG preflight middle: not-classified-native' "$scratch/trace" >/dev/null
grep -q '^declare i32 @leaf(i32)' "$scratch/module.ll"
grep -q '^declare i32 @bridge(i32)' "$scratch/module.ll"
grep -q '^define i32 @middle' "$scratch/module.ll"
if grep -Eq '^define i32 @(leaf|bridge)' "$scratch/module.ll"; then
    printf '%s\n' 'native functions were also emitted by LLVM' >&2
    exit 1
fi
test "$(wc -l < "$scratch/objects/objects.list")" -eq 3
readelf -rW "$scratch/objects/1.o" | grep -q 'R_X86_64_PLT32.*middle'

# Track compiler invocations: one source compilation must create both outputs.
cat > "$scratch/zincc" <<'SH'
#!/bin/sh
printf '%s\n' invoke >> "$SCG_INVOCATIONS"
exec "$SCG_REAL_ZINCC" "$@"
SH
chmod +x "$scratch/zincc"
SCG_INVOCATIONS="$scratch/invocations" SCG_REAL_ZINCC="$ZINCC" \
    python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$scratch/zincc" -o "$scratch/app"
test "$(wc -l < "$scratch/invocations")" -eq 1
status=0
"$scratch/app" || status=$?
test "$status" -eq 42

cat > "$scratch/llvm-only.zn" <<'ZINC'
fn main [] int [ io.print 'LLVM only' = 42 ]
ZINC
mkdir "$scratch/llvm-only"
ZINC_SCG_SPLIT_DIR="$scratch/llvm-only" "$ZINCC" "$scratch/llvm-only.zn" "$scratch/llvm-only.ll"
test ! -s "$scratch/llvm-only/objects.list"
python3 "$ROOT/tools/scg_build.py" "$scratch/llvm-only.zn" --zincc "$ZINCC" -o "$scratch/llvm-only-app"
status=0
"$scratch/llvm-only-app" > "$scratch/llvm-output" || status=$?
test "$status" -eq 42
grep -Fx 'LLVM only' "$scratch/llvm-output" >/dev/null

# A self-contained main produces direct ELF without launching Clang.
cat > "$scratch/native-only.zn" <<'ZINC'
fn main [] int [ = 42 ]
ZINC
mkdir "$scratch/native-only"
ZINC_SCG_TRACE=1 ZINC_SCG_SPLIT_DIR="$scratch/native-only" "$ZINCC" "$scratch/native-only.zn" "$scratch/unused.ll" > "$scratch/native-trace"
grep -Fx 'SCG plan: native-only' "$scratch/native-trace" >/dev/null
grep -Fx native "$scratch/native-only/mode" >/dev/null
test ! -e "$scratch/unused.ll"
readelf -h "$scratch/native-only/native-executable" | grep -q 'Type:.*EXEC'
ZINC_SCG_DEFER=1 ZINC_SCG_TRACE=1 python3 "$ROOT/tools/scg_build.py" "$scratch/native-only.zn" --zincc "$ZINCC" --clang /bin/false -o "$scratch/direct-app"
status=0
"$scratch/direct-app" || status=$?
test "$status" -eq 42

# Multiple eligible functions, including forward calls and a branch, remain
# in the native executable; neither Clang nor a second compilation is needed.
cat > "$scratch/native-functions.zn" <<'ZINC'
fn main [] int [ = plus [choose 3] ]
fn plus [int value] int [ = value add 2 ]
fn choose [int value] int [ if [value lt 5] [ = 40 ] else [ = 1 ] ]
ZINC
SCG_INVOCATIONS="$scratch/native-invocations" SCG_REAL_ZINCC="$ZINCC" \
    python3 "$ROOT/tools/scg_build.py" "$scratch/native-functions.zn" --zincc "$scratch/zincc" --clang /bin/false -o "$scratch/native-functions"
test "$(wc -l < "$scratch/native-invocations")" -eq 1
status=0
"$scratch/native-functions" || status=$?
test "$status" -eq 42
if readelf -l "$scratch/native-functions" | grep -q INTERP; then
    printf '%s\n' 'native-only output unexpectedly uses a dynamic loader' >&2
    exit 1
fi

# Strings no longer need LLVM, so this builds without Clang.
python3 "$ROOT/tools/scg_build.py" "$scratch/llvm-only.zn" --zincc "$ZINCC" --clang /bin/false -o "$scratch/native-string"
status=0
"$scratch/native-string" > "$scratch/native-output" || status=$?
test "$status" -eq 42
grep -Fx 'LLVM only' "$scratch/native-output" >/dev/null

# A loop is assigned to LLVM; failed linking preserves output.
cat > "$scratch/loop.zn" <<'ZINC'
fn main [] int [
    int i = 0
    while [i lt 42] [ i = i add 1 ]
    = i
]
ZINC
printf '%s\n' preserved > "$scratch/fallback-output"
if python3 "$ROOT/tools/scg_build.py" "$scratch/loop.zn" --zincc "$ZINCC" --clang /bin/false -o "$scratch/fallback-output" > "$scratch/error" 2>&1; then
    printf '%s\n' 'LLVM-required input incorrectly took the direct path' >&2
    exit 1
fi
grep -Fx preserved "$scratch/fallback-output" >/dev/null

cat > "$scratch/extern.zn" <<'ZINC'
extern fn external [] int
fn main [] int [ = 42 ]
ZINC
# An extern program links against C libraries, so it cannot be a static ELF.
python3 "$ROOT/tools/scg_build.py" "$scratch/extern.zn" --zincc "$ZINCC" --clang /bin/false -o "$scratch/extern-app"
readelf -l "$scratch/extern-app" | grep -q INTERP
status=0
"$scratch/extern-app" || status=$?
test "$status" -eq 42
grep -Fx preserved "$scratch/fallback-output" >/dev/null
cat > "$scratch/link.zn" <<'ZINC'
link 'm'
extern fn cos [float value] float
fn main [] int [
    float result = cos 0.0
    if [result ne 1.0] [ = 1 ]
    = 42
]
ZINC
python3 "$ROOT/tools/scg_build.py" "$scratch/link.zn" --zincc "$ZINCC" -o "$scratch/link-app"
status=0
"$scratch/link-app" || status=$?
test "$status" -eq 42

# The optional native network runtime and its system libraries are linked only
# when LLVM IR contains an actual zinc_net_call instruction.
cat > "$scratch/network.zn" <<'ZINC'
fn main [] int [
    str capabilities = net.call 'capabilities', '', '', '', ''
    if [not capabilities] [ = 1 ]
    = 42
]
ZINC
python3 "$ROOT/tools/scg_build.py" "$scratch/network.zn" --zincc "$ZINCC" -o "$scratch/network-app"
status=0
"$scratch/network-app" || status=$?
test "$status" -eq 42

printf '%s\n' preserved > "$scratch/existing"
if python3 "$ROOT/tools/scg_build.py" "$scratch/loop.zn" --zincc "$ZINCC" --clang /bin/false -o "$scratch/existing" > "$scratch/error" 2>&1; then
    printf '%s\n' 'failed link unexpectedly succeeded' >&2
    exit 1
fi
grep -Fx preserved "$scratch/existing" >/dev/null
if find "$scratch" -maxdepth 1 -name '.zinc-scg-*' | grep -q .; then
    printf '%s\n' 'temporary build directory leaked' >&2
    exit 1
fi
printf '%s\n' 'SCG mixed ownership, cross-backend calls and atomic link: passed'
