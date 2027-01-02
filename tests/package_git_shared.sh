#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-$ROOT/bin/zinc}
CASE_ROOT=$(mktemp -d /tmp/zinc-shared-git.XXXXXX)
# Keep failed fixtures available for diagnosis; no user directories are removed.
for name in shared-leaf shared-left shared-right app; do
    mkdir -p "$CASE_ROOT/$name/src"
    cat >"$CASE_ROOT/$name/zinc.toml" <<EOF
[package]
name = "$name"
version = "0.1.0"
entry = "src/main.zn"
EOF
done
cat >"$CASE_ROOT/shared-leaf/src/main.zn" <<'EOF'
pub struct Value [
    pub int number
]
pub fn make [] Value [ = Value [42] ]
pub fn read [Value value] int [ = value.number ]
EOF
for name in shared-left shared-right; do
    cat >>"$CASE_ROOT/$name/zinc.toml" <<EOF
[dependencies]
shared-leaf = { git = "file://$CASE_ROOT/shared-leaf", tag = "v0.1.0", version = "^0.1.0" }
EOF
    cat >"$CASE_ROOT/$name/src/main.zn" <<'EOF'
use 'shared-leaf' as leaf
pub fn make [] leaf.Value [ = leaf.make [] ]
pub fn read [leaf.Value value] int [ = leaf.read value ]
EOF
done
for name in shared-leaf shared-left shared-right; do
    git -C "$CASE_ROOT/$name" init -q
    git -C "$CASE_ROOT/$name" add src zinc.toml
    git -C "$CASE_ROOT/$name" -c user.name=Test -c user.email=test@example.invalid commit -qm fixture
    git -C "$CASE_ROOT/$name" tag v0.1.0
done
cat >>"$CASE_ROOT/app/zinc.toml" <<EOF
[dependencies]
shared-left = { git = "file://$CASE_ROOT/shared-left", tag = "v0.1.0", version = "^0.1.0" }
shared-right = { git = "file://$CASE_ROOT/shared-right", tag = "v0.1.0", version = "^0.1.0" }
shared-leaf = { git = "file://$CASE_ROOT/shared-leaf", tag = "v0.1.0", version = "^0.1.0" }
EOF
cat >"$CASE_ROOT/app/src/main.zn" <<'EOF'
use 'shared-left' as left
use 'shared-right' as right
use 'shared-leaf' as leaf
fn main [] int [
    leaf.Value value = left.make []
    if [right.read value ne 42] [ = 1 ]
    = 0
]
EOF
"$ZINC" install "$CASE_ROOT/app"
"$ZINC" check "$CASE_ROOT/app" --locked
"$ZINC" install "$CASE_ROOT/app" --locked --offline
"$ZINC" build "$CASE_ROOT/app" --locked --offline -o "$CASE_ROOT/app-bin"
"$CASE_ROOT/app-bin"
test "$(find "$CASE_ROOT/app/.zinc/packages" -name .git -type d | wc -l)" -eq 3
test "$(grep -c '^name = "shared-leaf"' "$CASE_ROOT/app/zinc.lock")" -eq 1
# This is the second incoming leaf edge, already seen through shared-left.
cp "$CASE_ROOT/app/.zinc/packages/shared-right-0.1.0/zinc.toml" "$CASE_ROOT/original.toml"
sed 's/version = "\^0.1.0"/version = "^0.2.0"/' \
    "$CASE_ROOT/app/.zinc/packages/shared-right-0.1.0/zinc.toml" >"$CASE_ROOT/incompatible.toml"
cp "$CASE_ROOT/incompatible.toml" "$CASE_ROOT/app/.zinc/packages/shared-right-0.1.0/zinc.toml"
if "$ZINC" check "$CASE_ROOT/app" >"$CASE_ROOT/conflict.log" 2>&1; then
    echo 'shared dependency skipped an incompatible incoming constraint' >&2
    exit 1
fi
grep -F 'requires ^0.2.0' "$CASE_ROOT/conflict.log" >/dev/null
sed 's@/shared-leaf"@/other-source"@' "$CASE_ROOT/original.toml" >"$CASE_ROOT/different-source.toml"
cp "$CASE_ROOT/different-source.toml" "$CASE_ROOT/app/.zinc/packages/shared-right-0.1.0/zinc.toml"
if "$ZINC" check "$CASE_ROOT/app" >"$CASE_ROOT/source-conflict.log" 2>&1; then
    echo 'shared dependency accepted a different incoming Git source' >&2
    exit 1
fi
grep -F 'source marker does not match shared-leaf' "$CASE_ROOT/source-conflict.log" >/dev/null
echo "Shared Git diamond, nominal identity, lock/offline build and per-edge constraints/source checks: passed ($CASE_ROOT)"
