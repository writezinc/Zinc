#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-$ROOT/bin/zinc}
DEMO=$ROOT/examples/packages/cli-demo
BIN=$DEMO/build/cli-demo

"$ZINC" install "$DEMO" >/dev/null
"$ZINC" build "$DEMO" -O0 >/dev/null

expect() {
    expected=$1
    shift
    actual=$("$BIN" "$@" | head -n 1) || true
    if [ "$actual" != "$expected" ]; then
        echo "cli-demo $*: expected '$expected', got '$actual'" >&2
        exit 1
    fi
}

expect 'usage: greet [options] <name>' --help
expect 'hello, Zinc!!!' Zinc --loud
expect 'hello, -dash' --times=1 -- -dash
expect 'extra: b' a -t 0 b
expect 'error: missing argument: name'
expect 'error: unknown option: --bogus' x --bogus
expect 'error: missing value for -t' x -t
expect 'error: option given more than once: -l' x -l -l
expect 'error: flag does not take a value: --loud' x --loud=yes
expect 'error: combined short flags are not supported: -lt' x -lt

if "$BIN" >/dev/null; then
    echo 'cli-demo accepted a missing positional' >&2
    exit 1
fi

[ "$("$BIN" Zinc -t 3 | wc -l)" -eq 3 ]

echo 'zinc-cli package checks: passed'
