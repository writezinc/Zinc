#!/bin/sh
# Tests of selective borrow checking. tests/borrow/ok_*.zn must be accepted by
# strict mode; each bad_*.zn must be rejected with the message on its first line.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT="$ROOT/build/borrow-check"
rm -rf "$ROOT/build/borrow-check"
mkdir -p "$OUT"
cd "$ROOT"
unset ZINC_SBC ZINC_SBC_FULL ZINC_SBC_STATS

fail() {
    echo "borrow check: $1" >&2
    [ -f "$OUT/log" ] && cat "$OUT/log" >&2
    exit 1
}

for source_file in tests/borrow/ok_*.zn; do
    name=$(basename "$source_file" .zn)
    build/zincc "$source_file" "$OUT/$name.off.ll" >"$OUT/log" 2>&1 || fail "$name does not compile"
    ZINC_SBC=strict build/zincc "$source_file" "$OUT/$name.strict.ll" >"$OUT/log" 2>&1 || fail "$name was rejected"
    cmp -s "$OUT/$name.off.ll" "$OUT/$name.strict.ll" || fail "$name: strict mode changed the code"
    ZINC_SBC=strict bin/zinc "$source_file" -o "$OUT/$name" >"$OUT/log" 2>&1 || fail "$name does not build"
    "$OUT/$name" >"$OUT/log" 2>&1 </dev/null || fail "$name does not run"
done

for source_file in tests/borrow/bad_*.zn; do
    name=$(basename "$source_file" .zn)
    expected=$(sed -n '1s/^# expect: //p' "$source_file")
    [ -n "$expected" ] || fail "$name has no expected message"
    if ZINC_SBC=strict build/zincc "$source_file" "$OUT/$name.ll" >"$OUT/log" 2>&1; then
        fail "$name was accepted"
    fi
    grep -F "$expected" "$OUT/log" >/dev/null || fail "$name: expected: $expected"
    # Following every function must say the same as following the releasing ones.
    ZINC_SBC=strict ZINC_SBC_FULL=1 build/zincc "$source_file" "$OUT/$name.ll" >"$OUT/full" 2>&1 && fail "$name was accepted in full"
    cmp -s "$OUT/log" "$OUT/full" || fail "$name: selective and full diagnostics differ"
done

# Warn mode reports the same things and still builds.
ZINC_SBC=warn build/zincc tests/borrow/bad_use_after_free.zn "$OUT/warn.ll" >"$OUT/log" 2>&1 || fail 'warn mode stopped the build'
grep -F 'warning: ' "$OUT/log" >/dev/null || fail 'warn mode said nothing'
# Without ZINC_SBC nothing is said.
build/zincc tests/borrow/bad_use_after_free.zn "$OUT/none.ll" >"$OUT/log" 2>&1 || fail 'the check is not off by default'
[ ! -s "$OUT/log" ] || fail 'the check is not off by default'
# A misspelled mode must not pass for no check.
if ZINC_SBC=stict build/zincc tests/borrow/ok_straight.zn "$OUT/typo.ll" >"$OUT/log" 2>&1; then
    fail 'a misspelled mode was accepted'
fi
# Editors see the diagnostics too.
ZINC_SBC=strict build/zincc --check-json tests/borrow/bad_use_after_free.zn >"$OUT/log" 2>&1 || true
grep -F 'sbc: ' "$OUT/log" >/dev/null || fail '--check-json has no borrow diagnostic'
# A package built without the check must not be reused by a strict build.
mkdir -p "$OUT/package/src"
printf '[package]\nname = "borrowed"\nversion = "0.1.0"\nentry = "src/main.zn"\n' >"$OUT/package/zinc.toml"
cp tests/borrow/bad_use_after_free.zn "$OUT/package/src/main.zn"
bin/zinc build "$OUT/package" -o "$OUT/package.bin" >"$OUT/log" 2>&1 || fail 'the package does not build'
if ZINC_SBC=strict bin/zinc build "$OUT/package" -o "$OUT/package.bin" >"$OUT/log" 2>&1; then
    fail 'a strict package build reused the unchecked one'
fi


# The mode can also come from --borrow and from zinc.toml. The flag wins over
# ZINC_SBC, which wins over the manifest.
for option in '' --release --quick -O0; do
    # shellcheck disable=SC2086
    if bin/zinc tests/borrow/bad_use_after_free.zn $option --borrow strict -o "$OUT/flag" >"$OUT/log" 2>&1; then
        fail "--borrow strict $option accepted a use after free"
    fi
    grep -F 'sbc: ' "$OUT/log" >/dev/null || fail "--borrow strict $option has no diagnostic"
done
printf '\n[build]\nborrow = "strict"\n' >>"$OUT/package/zinc.toml"
if bin/zinc build "$OUT/package" -o "$OUT/package.bin" >"$OUT/log" 2>&1; then
    fail 'zinc.toml did not turn the check on'
fi
ZINC_SBC=off bin/zinc build "$OUT/package" -o "$OUT/package.bin" >"$OUT/log" 2>&1 || fail 'ZINC_SBC=off did not win over zinc.toml'
bin/zinc build "$OUT/package" --borrow off -o "$OUT/package.bin" >"$OUT/log" 2>&1 || fail '--borrow off did not win over zinc.toml'
if build/zincc --borrow=stict tests/borrow/ok_straight.zn "$OUT/typo.ll" >"$OUT/log" 2>&1; then
    fail 'a misspelled --borrow mode was accepted'
fi

# The examples that call C stay accepted.
for main in examples/black-hole/src/main.zn examples/doom/src/main.zn \
    examples/meadow/src/main.zn examples/ztop/src/main.zn examples/web/breakout.zn; do
    ZINC_SBC=strict build/zincc "$main" "$OUT/example.ll" >"$OUT/log" 2>&1 || fail "$main was rejected"
done

echo "Selective borrow checking: passed"
