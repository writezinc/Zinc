#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC="$ROOT/bin/zinc"
TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/zinc-bundled.XXXXXX")
trap 'rm -rf "$TEMP_ROOT"' EXIT INT TERM

APP="$TEMP_ROOT/app"
"$ZINC" init "$APP" app >/dev/null
# zinc-net depends on zinc-json by path: both must resolve to one package.
for name in zinc-math zinc-net zinc-json; do
    "$ZINC" add "$name" "$APP" >/dev/null
done
grep -F 'zinc-math = { path = "zinc:zinc-math", version = "^0.1.0" }' "$APP/zinc.toml" >/dev/null
cat > "$APP/src/main.zn" <<'EOF'
use 'zinc-math' as math
use 'zinc-json' as json

fn main [] int [
    str name = json.quote 'ok'
    io.print name
    io.print int.str [math.floor_int 3.7]
    = 0
]
EOF
"$ZINC" install "$APP" >/dev/null
grep -F 'path = "zinc:zinc-math"' "$APP/zinc.lock" >/dev/null
"$ZINC" build "$APP" --locked >/dev/null
test "$("$APP/build/app")" = '"ok"
3'
"$ZINC" tree "$APP" | grep -F 'zinc-math 0.1.0' >/dev/null

if "$ZINC" add no-such-package "$APP" >"$TEMP_ROOT/missing.log" 2>&1; then
    echo 'adding an unknown bundled package succeeded' >&2
    exit 1
fi
grep -F 'no bundled package named no-such-package' "$TEMP_ROOT/missing.log" >/dev/null

sed -i 's|zinc:zinc-math|zinc:../zinc-math|' "$APP/zinc.toml"
if "$ZINC" check "$APP" >"$TEMP_ROOT/escape.log" 2>&1; then
    echo 'a zinc: path outside packages/ was accepted' >&2
    exit 1
fi
grep -F 'invalid git tag or zinc: path' "$TEMP_ROOT/escape.log" >/dev/null

echo 'bundled packages: passed'
