#!/bin/sh
# Call arguments bind tighter than operators: `str.at text, i add 1` adds one
# to the byte. These places meant the index and gave wrong results.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-"$ROOT/bin/zinc"}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-index-precedence.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

# Version requirements compare every digit of a component.
mkdir -p "$scratch/dep/src" "$scratch/app/src"
printf 'pub fn one [] int [ = 1 ]\n' > "$scratch/dep/src/lib.zn"
printf "use 'dep' as dep\nfn main [] int [ = dep.one [] ]\n" > "$scratch/app/src/main.zn"
requirement() {
    printf '[package]\nname = "dep"\nversion = "%s"\nentry = "src/lib.zn"\nkind = "library"\n' "$1" > "$scratch/dep/zinc.toml"
    printf '[package]\nname = "app"\nversion = "0.1.0"\nentry = "src/main.zn"\n[dependencies]\ndep = { path = "../dep", version = "%s" }\n' "$2" > "$scratch/app/zinc.toml"
    status=0
    "$ZINC" check "$scratch/app" > "$scratch/log" 2>&1 || status=$?
    if [ "$status" -ne "$3" ]; then
        echo "version $1 with requirement $2: exit $status, expected $3" >&2
        exit 1
    fi
}
requirement 1.15.0 '^1.15.0' 0
requirement 1.15.0 '^1.12.0' 0
requirement 1.12.0 '^1.15.0' 1
requirement 2.0.31 '^2.0.38' 1
requirement 2.0.38 '^2.0.31' 0

# zinc-net encodes uploads itself. Compare it with the system tool.
awk '/^fn base64_digit /{print} /^fn base64_bytes /{copy=1} copy{print} copy && /^\]/{exit}' \
    "$ROOT/packages/zinc-net/src/lib.zn" > "$scratch/base64.zn"
cat >> "$scratch/base64.zn" <<'ZINC'

fn main [int argc, ptr str argv] int [
    str encoded = base64_bytes [fs.read_bytes argv[1]]
    io.print '[encoded]'
    = 0
]
ZINC
"$ZINC" "$scratch/base64.zn" -o "$scratch/base64"
for size in 1 2 3 4 5 191 192 193 1000; do
    awk -v n="$size" 'BEGIN { for (i = 0; i < n; i++) printf "%c", 33 + (i * 37 + 11) % 90 }' > "$scratch/data"
    expected=$(python3 -c 'import base64, sys; print(base64.b64encode(open(sys.argv[1], "rb").read()).decode())' "$scratch/data")
    test "$("$scratch/base64" "$scratch/data")" = "$expected"
done

# Diagnostics repeat tabs under the source line, so the marker lines up.
printf 'fn main [] int [\n\tint x = missing\n\t= x\n]\n' > "$scratch/tabs.zn"
if "$ZINC" "$scratch/tabs.zn" -o "$scratch/tabs" > "$scratch/log" 2>&1; then exit 1; fi
grep -Fx "$(printf '    \t        ^~~~~~~')" "$scratch/log" > /dev/null

echo 'Index precedence regressions: passed'
