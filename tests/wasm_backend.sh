#!/bin/sh
# Differential test for the Zinc WebAssembly backend: every program the LLVM backend accepts
# is also compiled with ZINC_BACKEND=wasm (no LLVM), run under Node's WASI, and must print the
# same output and exit with the same code. Each program is built twice: with structured
# control flow and with the dispatcher that irreducible graphs fall back to.
# Programs run in parallel; set JOBS to change how many.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
OUT=build/wasm-backend
RUNTIME=${ZINC_WASM_RUNTIME:-build/zinc-runtime.wasm}
# Programs that spawn processes cannot run inside WASI; they are compiled but not compared.
# rve_grapheme calls Pango, which only exists as a native library.
NO_RUN='native_surfaces rve_grapheme'
# Not compiled at all: wasm has no long, f32 or function pointers yet, and debug_index reads past
# an array on purpose, which only a debug build defines.
NOT_BUILT='std_threads module_ambiguous module_scope std_library std_nested profile wide_numbers long_compat function_pointers debug_index'
PACKAGE_PROJECT="$OUT/packages-example"

# Check one program. Prints any failure and leaves its result in $OUT/NAME.result.
check() {
  f=$1; name=$(basename "$f" .zn); source="$f"
  case " $NOT_BUILT " in *" $name "*) echo skipped > "$OUT/$name.result"; return 0;; esac
  if [ "$f" = examples/web/packages.zn ]; then source="$PACKAGE_PROJECT/main.zn"; fi
  if ! ZINC_BACKEND=llvm bin/zinc "$source" -o "$OUT/$name.native" >"$OUT/$name.llvm.log" 2>&1; then
    if [ "$f" = examples/web/packages.zn ]; then
      echo "FAIL LLVM compile $f"; cat "$OUT/$name.llvm.log"; return 1
    fi
    echo skipped > "$OUT/$name.result"; return 0
  fi
  for mode in structured dispatch; do
    if ! ZINC_BACKEND=wasm ZINC_WASM_CFG=$mode ZINC_WASM_RUNTIME="$RUNTIME" bin/zincc "$source" "$OUT/$name.$mode.wasm" > "$OUT/$name.log" 2>&1; then
      echo "FAIL compile $f ($mode)"; sed -n 1,3p "$OUT/$name.log"; return 1
    fi
  done
  case " $NO_RUN " in *" $name "*) echo compile_only > "$OUT/$name.result"; return 0;; esac
  printf '12 + 8\nexit\n' | timeout 10 "$OUT/$name.native" > "$OUT/$name.expected" 2>/dev/null; want=$?
  # Clang removes this unused 8 GiB allocation; wasm32 has to report that it failed.
  if [ "$name" = native_alloc_failure ]; then want=42; fi
  for mode in structured dispatch; do
    printf '12 + 8\nexit\n' | timeout 10 node --no-warnings "$OUT/run.mjs" "$OUT/$name.$mode.wasm" > "$OUT/$name.actual" 2>"$OUT/$name.err"; got=$?
    if [ "$want" != "$got" ] || ! cmp -s "$OUT/$name.expected" "$OUT/$name.actual"; then
      echo "FAIL run $f ($mode, exit $want vs $got)"; diff "$OUT/$name.expected" "$OUT/$name.actual" | head -5; return 1
    fi
  done
  echo pass > "$OUT/$name.result"
}
if [ "${1:-}" = --check ]; then check "$2" || echo fail > "$OUT/$(basename "$2" .zn).result"; exit 0; fi

mkdir -p "$OUT"
[ -f "$RUNTIME" ] || { echo "missing $RUNTIME; run make wasm-runtime"; exit 2; }
cat > "$OUT/run.mjs" <<'JS'
import { readFileSync } from 'node:fs';
import { WASI } from 'node:wasi';
const wasi = new WASI({ version: 'preview1', args: process.argv.slice(2), env: { PATH: '/usr/bin' }, returnOnExit: true,
  preopens: { '.': process.cwd(), '/tmp': '/tmp' } });
const instance = await WebAssembly.instantiate(await WebAssembly.compile(readFileSync(process.argv[2])),
  { wasi_snapshot_preview1: wasi.wasiImport });
process.exitCode = wasi.start(instance);
JS
# The browser supplies this example's dependency manifest and bundled packages.
# Recreate that project context for both command-line compilers.
mkdir -p "$PACKAGE_PROJECT" || exit 2
cp examples/web/packages.zn "$PACKAGE_PROJECT/main.zn" || exit 2
cat > "$PACKAGE_PROJECT/zinc.toml" <<'TOML' || exit 2
[package]
name = "packages-example"
version = "0.1.0"
entry = "main.zn"

[dependencies]
zinc-str = { path = "../../../packages/zinc-str" }
zinc-json = { path = "../../../packages/zinc-json" }
TOML
rm -f "$OUT"/*.result
grep -lE '^(pub )?fn main' tests/core/*.zn tests/*.zn examples/web/*.zn examples/*.zn tests/wasm/backend_*.zn | sort -u |
  xargs -P "${JOBS:-$(getconf _NPROCESSORS_ONLN)}" -n 1 sh tests/wasm_backend.sh --check
count() { cat "$OUT"/*.result | grep -c "^$1\$"; }
fail=$(count fail)
# Running out of shadow stack has to trap with a message, not overwrite the heap.
if ZINC_BACKEND=wasm ZINC_WASM_RUNTIME="$RUNTIME" bin/zincc tests/wasm/stack_overflow.zn "$OUT/stack_overflow.wasm" &&
   ! node --no-warnings "$OUT/run.mjs" "$OUT/stack_overflow.wasm" > "$OUT/stack_overflow.actual" 2> "$OUT/stack_overflow.err" &&
   [ "$(cat "$OUT/stack_overflow.actual")" = 'depth 100' ] && grep -q '^zinc: stack overflow$' "$OUT/stack_overflow.err"; then :; else
  echo 'FAIL shadow stack overflow is not reported'; fail=$((fail+1))
fi
# Calls between the program and JavaScript, in both directions.
if ZINC_BACKEND=wasm ZINC_WASM_RUNTIME="$RUNTIME" bin/zincc tests/wasm/exports.zn "$OUT/exports.wasm" &&
   node --no-warnings tests/wasm_host.mjs "$OUT/exports.wasm"; then :; else
  echo 'FAIL host functions and exports'; fail=$((fail+1))
fi
echo "Wasm backend differential: $(count pass) runtime matches, $(count compile_only) compile-only, $fail failed, $(count skipped) skipped"
[ "$fail" = 0 ]
