#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-scg-deep.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

# A fixed 4 KiB frame per call exceeds the normal 8 MiB stack limit.
python3 - "$scratch/app.zn" <<'PY'
import sys
from pathlib import Path
n = 2200
lines = [f'fn f{i} [int x] int [ = f{i + 1} x ]' for i in range(n - 1)]
lines += [f'fn f{n - 1} [int x] int [ = x ]', 'fn main [] int [ = f0 42 ]']
Path(sys.argv[1]).write_text('\n'.join(lines) + '\n')
PY
python3 "$ROOT/tools/scg_build.py" "$scratch/app.zn" --zincc "$ZINCC" --clang /bin/false -o "$scratch/app"
status=0
(ulimit -s 8192; "$scratch/app") || status=$?
test "$status" -eq 42
printf '%s\n' 'SCG native deep call chain with bounded stack: passed'
