#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-native-call.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

cat > "$scratch/source.zn" <<'ZINC'
extern fn callback [int a, int b, int c, int d, int e, int f] int
extern fn other [int value] int
fn bridge [int a, int b, int c, int d, int e, int f] int [
    = callback a, b, c, d, e, f
]
fn twice [int a] int [
    int one = callback a, 2, 3, 4, 5, 6
    = callback one, 2, 3, 4, 5, 6
]
fn chain [int a] int [
    int one = callback a, 2, 3, 4, 5, 6
    = other one
]
fn recursive [int a] int [ = recursive a ]
fn main [] int [ = 0 ]
ZINC
ZINC_SCG_OBJECT=bridge "$ZINCC" "$scratch/source.zn" "$scratch/bridge.o"
ZINC_SCG_OBJECT=twice "$ZINCC" "$scratch/source.zn" "$scratch/twice.o"
ZINC_SCG_OBJECT=chain "$ZINCC" "$scratch/source.zn" "$scratch/chain.o"
readelf -rW "$scratch/bridge.o" | grep -q 'R_X86_64_PLT32.*callback.*- 4'
test "$(readelf -rW "$scratch/twice.o" | grep -c 'R_X86_64_PLT32.*callback')" -eq 2
test "$(readelf -sW "$scratch/twice.o" | grep -c 'GLOBAL.*UND.*callback')" -eq 1
test "$(readelf -rW "$scratch/chain.o" | grep -c 'R_X86_64_PLT32')" -eq 2
readelf -rW "$scratch/chain.o" | grep -q 'R_X86_64_PLT32.*other.*- 4'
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
    mov $999, %eax
    ret
.section .note.GNU-stack,"",@progbits
ASM
cat > "$scratch/caller.c" <<'C'
int bridge(int, int, int, int, int, int);
int twice(int);
int chain(int);
int other(int value) { return value * 2; }
int main(void) {
    if (bridge(1, 2, 3, 4, 5, 6) != 21) return 1;
    if (bridge(100, -1, -2, -3, -4, -5) != 85) return 2;
    if (twice(1) != 41) return 3;
    if (chain(1) != 42) return 4;
    return 0;
}
C
"$CLANG" -Wl,--fatal-warnings "$scratch/caller.c" "$scratch/callback.S" "$scratch/bridge.o" "$scratch/twice.o" "$scratch/chain.o" -o "$scratch/native-app"
"$scratch/native-app"

# LLVM owns the callee in a second link, while the native bridge calls it.
cat > "$scratch/callback.ll" <<'LLVM'
define i32 @callback(i32 %a, i32 %b, i32 %c, i32 %d, i32 %e, i32 %f) {
  %ab = add i32 %a, %b
  %abc = add i32 %ab, %c
  %abcd = add i32 %abc, %d
  %abcde = add i32 %abcd, %e
  %sum = add i32 %abcde, %f
  ret i32 %sum
}
LLVM
"$CLANG" -Wno-override-module -Wl,--fatal-warnings "$scratch/caller.c" "$scratch/callback.ll" "$scratch/bridge.o" "$scratch/twice.o" "$scratch/chain.o" -o "$scratch/llvm-app"
"$scratch/llvm-app"
printf '%s\n' preserved > "$scratch/output"
status=0
ZINC_SCG_OBJECT=recursive "$ZINCC" "$scratch/source.zn" "$scratch/output" > "$scratch/error" 2>&1 || status=$?
test "$status" -eq 1
grep -F 'outside the supported native subset' "$scratch/error" >/dev/null
grep -Fx preserved "$scratch/output" >/dev/null
printf '%s\n' 'SCG native calls, relocations, six arguments and stack alignment: passed'
