#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
mkdir -p build
TEST_ROOT=$(mktemp -d "$ROOT/build/network-test.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT HUP INT TERM
"${CLANG:-clang}" -std=c11 -Wall -Wextra -Werror -shared -fPIC runtime/zinc_net.c -lcurl -lcrypto -lm -pthread -o "$TEST_ROOT/native.so"
bin/zinc tests/core/net_marker_literal.zn -o "$TEST_ROOT/plain"
ldd "$TEST_ROOT/plain" > "$TEST_ROOT/plain.libs"
if grep -q 'libcurl' "$TEST_ROOT/plain.libs"; then
    echo 'A literal networking marker must not link libcurl' >&2
    exit 1
fi
ldd "$ROOT/build/zincc" > "$TEST_ROOT/compiler.libs"
if grep -q 'libcurl' "$TEST_ROOT/compiler.libs"; then
    echo 'The compiler itself must remain independent of libcurl' >&2
    exit 1
fi
python3 tests/net_transport.py "$TEST_ROOT/native.so" "$TEST_ROOT"
