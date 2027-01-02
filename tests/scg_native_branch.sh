#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-branch.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/branches.zn" <<'ZINC'
fn less [int a, int b] int [ if [a lt b] [ = 11 ] else [ = 27 ] ]
fn equal [int a, int b] int [ if [a eq b] [ = 11 ] else [ = 27 ] ]
fn unequal [int a, int b] int [ if [a ne b] [ = 11 ] else [ = 27 ] ]
fn less_equal [int a, int b] int [ if [a le b] [ = 11 ] else [ = 27 ] ]
fn greater [int a, int b] int [ if [a gt b] [ = 11 ] else [ = 27 ] ]
fn greater_equal [int a, int b] int [ if [a ge b] [ = 11 ] else [ = 27 ] ]
fn loop [int x] int [ while [x lt 3] [ x = x add 1 ] = x ]
fn main [] int [ = 0 ]
ZINC
for name in less equal unequal less_equal greater greater_equal; do
    ZINC_SCG_OBJECT="$name" "$ZINCC" "$scratch/branches.zn" "$scratch/$name.o"
done
cat > "$scratch/check.c" <<'C'
#include <limits.h>
int less(int, int), equal(int, int), unequal(int, int);
int less_equal(int, int), greater(int, int), greater_equal(int, int);
int main(void) {
    const int values[] = { INT_MIN, -101, -1, 0, 1, 10, 101, INT_MAX };
    for (unsigned i = 0; i < sizeof(values) / sizeof(*values); ++i) {
        for (unsigned j = 0; j < sizeof(values) / sizeof(*values); ++j) {
            int a = values[i], b = values[j];
            if (less(a,b) != (a < b ? 11 : 27)) return 1;
            if (equal(a,b) != (a == b ? 11 : 27)) return 2;
            if (unequal(a,b) != (a != b ? 11 : 27)) return 3;
            if (less_equal(a,b) != (a <= b ? 11 : 27)) return 4;
            if (greater(a,b) != (a > b ? 11 : 27)) return 5;
            if (greater_equal(a,b) != (a >= b ? 11 : 27)) return 6;
        }
    }
    return 0;
}
C
"$CLANG" -Wl,--fatal-warnings "$scratch/check.c" "$scratch/less.o" "$scratch/equal.o" \
    "$scratch/unequal.o" "$scratch/less_equal.o" "$scratch/greater.o" "$scratch/greater_equal.o" -o "$scratch/check"
"$scratch/check"
cat > "$scratch/check.ll" <<'LLVM'
declare i32 @less(i32, i32)
declare i32 @greater_equal(i32, i32)
define i32 @main() {
  %left = call i32 @less(i32 -2147483648, i32 2147483647)
  %right = call i32 @greater_equal(i32 -1, i32 -1)
  %a = icmp ne i32 %left, 11
  %b = icmp ne i32 %right, 11
  %bad = or i1 %a, %b
  %exit = zext i1 %bad to i32
  ret i32 %exit
}
LLVM
"$CLANG" -Wno-override-module -Wl,--fatal-warnings "$scratch/check.ll" "$scratch/less.o" "$scratch/greater_equal.o" -o "$scratch/check-llvm"
"$scratch/check-llvm"
printf '%s\n' preserved > "$scratch/output"
status=0
ZINC_SCG_OBJECT=loop "$ZINCC" "$scratch/branches.zn" "$scratch/output" > "$scratch/error" 2>&1 || status=$?
test "$status" -eq 1
grep -F 'outside the supported native subset' "$scratch/error" >/dev/null
grep -Fx preserved "$scratch/output" >/dev/null
printf '%s\n' 'SCG native integer branches and signed comparisons: passed'
