#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-ir-object.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/source.zn" <<'ZINC'
fn answer [] int [ = 42 ]
fn sum6 [int a, int b, int c, int d, int e, int f] int [ = a add b add c add d add e add f ]
fn combine [int a, int b] int [ = a mul 3 sub b ]
fn unsupported [float value] float [ = value ]
fn seven [int a, int b, int c, int d, int e, int f, int g] int [ = a add b add c add d add e add f add g ]
fn main [] int [ = answer [] ]
ZINC
ZINC_SCG_OBJECT=answer "$ZINCC" "$scratch/source.zn" "$scratch/native.o"
ZINC_SCG_OBJECT=sum6 "$ZINCC" "$scratch/source.zn" "$scratch/sum6.o"
ZINC_SCG_OBJECT=combine "$ZINCC" "$scratch/source.zn" "$scratch/combine.o"
readelf -h "$scratch/native.o" | grep -q 'Type:.*REL'
readelf -sW "$scratch/native.o" | grep -q 'GLOBAL.*answer'
cat > "$scratch/caller.c" <<'C'
int answer(void);
int sum6(int, int, int, int, int, int);
int combine(int, int);
int main(void) {
    for (int i = 0; i < 1000; i++) if (answer() != 42) return 1;
    if (sum6(1, 2, 3, 4, 5, 6) != 21) return 2;
    if (sum6(100, -1, -2, -3, -4, -5) != 85) return 3;
    if (combine(-7, 5) != -26 || combine(19, -4) != 61) return 4;
    return 0;
}
C
"$CLANG" -Wl,--fatal-warnings "$scratch/caller.c" "$scratch/native.o" "$scratch/sum6.o" "$scratch/combine.o" -o "$scratch/app"
"$scratch/app"
cat > "$scratch/caller.ll" <<'LLVM'
declare i32 @answer()
declare i32 @sum6(i32, i32, i32, i32, i32, i32)
define i32 @main() {
  %answer = call i32 @answer()
  %sum = call i32 @sum6(i32 10, i32 20, i32 30, i32 40, i32 50, i32 60)
  %bad_answer = icmp ne i32 %answer, 42
  %bad_sum = icmp ne i32 %sum, 210
  %bad = or i1 %bad_answer, %bad_sum
  %status = zext i1 %bad to i32
  ret i32 %status
}
LLVM
"$CLANG" -Wno-override-module -Wl,--fatal-warnings "$scratch/caller.ll" "$scratch/native.o" "$scratch/sum6.o" -o "$scratch/llvm-app"
"$scratch/llvm-app"

printf '%s\n' preserved > "$scratch/output"
for name in missing unsupported seven main; do
    status=0
    ZINC_SCG_OBJECT="$name" "$ZINCC" "$scratch/source.zn" "$scratch/output" > "$scratch/error" 2>&1 || status=$?
    if [ "$status" -ne 1 ]; then
        printf '%s\n' "unexpected native object for $name" >&2
        exit 1
    fi
    grep -F 'SCG object function' "$scratch/error" >/dev/null
    grep -Fx preserved "$scratch/output" >/dev/null
done
if ZINC_BACKEND=native ZINC_SCG_OBJECT=answer "$ZINCC" "$scratch/source.zn" "$scratch/output" > "$scratch/error" 2>&1; then
    printf '%s\n' 'incompatible backend unexpectedly accepted' >&2
    exit 1
fi
grep -Fx preserved "$scratch/output" >/dev/null
test "$(find "$scratch" -name '*.scg-*' | wc -l)" -eq 0
printf '%s\n' 'SCG native IR object links with C and LLVM callers: passed'
