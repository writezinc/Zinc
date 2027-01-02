#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-$ROOT/bin/zinc}
FIXTURES=$ROOT/tests/fmt
TEMP_ROOT=$(mktemp -d "$ROOT/build/zinc-fmt-test.XXXXXX")
trap 'rm -rf "$TEMP_ROOT"' EXIT HUP INT TERM

"$ZINC" fmt --stdout "$FIXTURES/messy.zn" > "$TEMP_ROOT/out.zn"
cmp "$TEMP_ROOT/out.zn" "$FIXTURES/messy.expected.zn"

# Formatting is idempotent and --check reports only unformatted files.
"$ZINC" fmt --check "$FIXTURES/messy.expected.zn" >/dev/null
if "$ZINC" fmt --check "$FIXTURES/messy.zn" >/dev/null; then
    echo 'zinc fmt --check accepted an unformatted file' >&2
    exit 1
fi

# Writing in place produces the expected file.
cp "$FIXTURES/messy.zn" "$TEMP_ROOT/inplace.zn"
"$ZINC" fmt "$TEMP_ROOT/inplace.zn"
cmp "$TEMP_ROOT/inplace.zn" "$FIXTURES/messy.expected.zn"

# The formatted program behaves the same as the original.
"$ZINC" "$FIXTURES/messy.zn" -o "$TEMP_ROOT/before" >/dev/null
"$ZINC" "$TEMP_ROOT/inplace.zn" -o "$TEMP_ROOT/after" >/dev/null
before=0
after=0
"$TEMP_ROOT/before" || before=$?
"$TEMP_ROOT/after" || after=$?
if [ "$before" -ne 20 ] || [ "$after" -ne 20 ]; then
    echo "formatted program changed behavior: $before vs $after" >&2
    exit 1
fi

echo 'zinc fmt checks: passed'
