#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

FRONTEND="
$ROOT/compiler/src/frontend/symbols.zn
$ROOT/compiler/src/frontend/operators.zn
$ROOT/compiler/src/frontend/core_values.zn
$ROOT/compiler/src/frontend/expressions.zn
$ROOT/compiler/src/frontend/memory_arrays.zn
$ROOT/compiler/src/frontend/match_print.zn
$ROOT/compiler/src/frontend/statements.zn
$ROOT/compiler/src/frontend/scanner.zn
$ROOT/compiler/src/frontend/global_constants.zn
$ROOT/compiler/src/driver/emitter.zn
"

# Target-specific backend calls must stop at the IR boundary.
if grep -nH 'backend_' $FRONTEND; then
    echo 'frontend bypasses the Zinc IR boundary' >&2
    exit 1
fi

# Concrete LLVM syntax belongs only in compiler/src/backend/llvm/.
if grep -nHE 'getelementptr|[[:space:]]icmp[[:space:]]|[[:space:]]fcmp[[:space:]]|=[[:space:]]alloca[[:space:]]|=[[:space:]]load[[:space:]]|[[:space:]]store[[:space:]].*,[[:space:]]ptr|[[:space:]]call[[:space:]].*@|^.*declare[[:space:]]|^.*define[[:space:]]|%struct\.|@zinc_|@malloc|@realloc|@free|@puts' $FRONTEND; then
    echo 'LLVM syntax leaked into frontend/compiler semantics' >&2
    exit 1
fi

printf '%s\n' 'Backend boundary checks: passed'
