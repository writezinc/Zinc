#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-$ROOT/bin/zinc}
UNIT=$ROOT/tests/packages/unit-tests
STR=$ROOT/tests/packages/str-tests
FAILING=$ROOT/tests/packages/zinc-test-failing

"$ZINC" install "$UNIT" >/dev/null
"$ZINC" build "$UNIT" -O0 >/dev/null
"$UNIT/build/unit-tests"

"$ZINC" install "$STR" >/dev/null
"$ZINC" build "$STR" -O0 >/dev/null
"$STR/build/str-tests"

# A failing suite must report each failure and exit 1.
"$ZINC" install "$FAILING" >/dev/null
"$ZINC" build "$FAILING" -O0 >/dev/null
status=0
"$FAILING/build/zinc-test-failing" > "$ROOT/build/zinc-test-failing.log" || status=$?
if [ "$status" -ne 1 ]; then
    echo "failing suite exited $status, expected 1" >&2
    exit 1
fi
cmp "$FAILING/expected.txt" "$ROOT/build/zinc-test-failing.log"

echo 'zinc-test package checks: passed'
