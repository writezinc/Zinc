#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT"
mkdir -p build
TMP=$(mktemp -d "$ROOT/build/termux-check.XXXXXX")
trap 'rm -rf "$TMP"' EXIT HUP INT TERM
bin/zinc examples/hello.zn -o "$TMP/hello"
"$TMP/hello"
printf '%s\n' 'Zinc builds and runs on this device.'
