#!/bin/sh
# The driver compiles the LLVM runtime once and reuses it, release builds
# through clang let the optimizer inline the runtime, and small release builds
# go through GCC. Work in a copy of the tree so that runtime sources can be
# changed.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
mkdir "$OUT/tree" "$OUT/tree/build"
cp -R "$ROOT/bin" "$ROOT/runtime" "$OUT/tree/"
cp "$ROOT/build/zinc-driver" "$ROOT/build/zincc" "$OUT/tree/build/"
printf "fn main [] int [\n    io.print 'cached'\n    = 0\n]\n" >"$OUT/app.zn"

count() {
    find "$OUT/tree/build/runtime-cache" -name "$1" | wc -l | tr -d ' '
}
objects() {
    count 'rt-*'
}
modules() {
    count 'inline-*.bc'
}
build() {
    "$OUT/tree/bin/zinc" "$OUT/app.zn" "$@" -o "$OUT/app"
    [ "$("$OUT/app")" = cached ]
    [ "$(find "$OUT" -maxdepth 1 -name '*.zn-tmp*' | wc -l)" -eq 0 ]
}

# Until the GCC section below, release builds are the ones through clang.
export ZINC_RELEASE_BACKEND=clang
build
[ "$(objects)" -eq 6 ]
build
[ "$(objects)" -eq 6 ]
[ "$(modules)" -eq 0 ]
# A release build also offers the string and bytes runtime for inlining.
build -O3
build -O3
[ "$(objects)" -eq 12 ]
[ "$(modules)" -eq 2 ]
# A changed runtime file must never be used in its old form.
printf '\n; changed\n' >>"$OUT/tree/runtime/zinc_runtime.ll"
build
[ "$(objects)" -eq 13 ]
build -O3
[ "$(objects)" -eq 14 ]
[ "$(modules)" -eq 3 ]
# Code tuned for this CPU is kept apart from the portable objects, where the
# CPU can be told from others.
build --native
if [ -r /proc/cpuinfo ]; then [ "$(objects)" -eq 20 ]; else [ "$(objects)" -eq 14 ]; fi
kept=$(objects)
build --native
[ "$(objects)" -eq "$kept" ]
# The offered runtime holds no machine code, so --native shares it.
build --release --native
[ "$(modules)" -eq 3 ]
if [ -r /proc/cpuinfo ]; then [ "$(objects)" -eq 26 ]; fi
kept=$(objects)
# The linker command is saved, and one that stops working is asked for again.
[ "$(count 'link-*')" -ge 1 ]
for saved in "$OUT"/tree/build/runtime-cache/link-*; do
    printf '/nonexistent\n@inputs@\n@output@\n' >"$saved"
done
build -O3
build -O3
[ "$(cat "$OUT"/tree/build/runtime-cache/link-* | grep -c nonexistent)" -eq 0 ]
# Objects given with --link-arg may call the runtime, so it is optimized at link
# time instead.
build --release --link-arg -lm
[ "$(objects)" -eq $((kept + 6)) ]
# A clang that can neither offer the runtime nor optimize at link time still makes release
# builds.
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in -flto | -mlink-builtin-bitcode) exit 1 ;; esac; done\nexec %s "$@"\n' \
    "$(command -v "${CLANG:-clang}")" >"$OUT/older-clang"
chmod +x "$OUT/older-clang"
CLANG="$OUT/older-clang" build --release
[ "$(count 'merge-*.no')" -eq 1 ]
[ "$(count 'lto-*.no')" -eq 1 ]
# Without a usable cache the sources are compiled with the program.
rm -rf "$OUT/tree/build/runtime-cache"
: >"$OUT/tree/build/runtime-cache"
build
build --release

# A small release program is built by GCC where `gcc` is GCC, with the same
# runtime objects, gathered into a library.
unset ZINC_RELEASE_BACKEND
real_gcc=
if command -v gcc >/dev/null 2>&1 && ! gcc -dM -E -x c /dev/null | grep -q __clang__; then
    real_gcc=$(command -v gcc)
fi
rm -rf "$OUT/tree/build/runtime-cache"
if [ -n "$real_gcc" ] && [ -z "${CLANG:-}" ]; then
    build --release
    [ "$(count 'gcc-*.yes')" -eq 1 ]
    [ "$(objects)" -eq 6 ]
    [ "$(count 'lib-*.a')" -eq 1 ]
    [ "$(modules)" -eq 0 ]
    # A gcc that fails on the program: clang builds it, and says so.
    mkdir "$OUT/broken" "$OUT/other"
    printf '#!/bin/sh\nfor a in "$@"; do case "$a" in *.zn-tmp.c) exit 1 ;; esac; done\nexec %s "$@"\n' \
        "$real_gcc" >"$OUT/broken/gcc"
    chmod +x "$OUT/broken/gcc"
    PATH="$OUT/broken:$PATH" "$OUT/tree/bin/zinc" "$OUT/app.zn" --release -o "$OUT/app" >"$OUT/build.log"
    grep -q 'gcc could not build' "$OUT/build.log"
    [ "$("$OUT/app")" = cached ]
    [ "$(modules)" -eq 2 ]
    # A `gcc` that is really clang is not used at all.
    printf '#!/bin/sh\nexec %s "$@"\n' "$(command -v clang)" >"$OUT/other/gcc"
    chmod +x "$OUT/other/gcc"
    PATH="$OUT/other:$PATH" build --release
    [ "$(count 'gcc-*.no')" -eq 1 ]
    # A large program goes through clang, which optimizes it in less time.
    rm -rf "$OUT/tree/build/runtime-cache"
    {
        i=0
        while [ "$i" -lt 500 ]; do
            printf 'fn step_%s [int value] int [\n    = value add 1\n]\n' "$i"
            i=$((i + 1))
        done
        printf "fn main [] int [\n    io.print int.str step_0 1\n    = 0\n]\n"
    } >"$OUT/large.zn"
    [ "$(wc -c <"$OUT/large.zn")" -gt 24000 ]
    "$OUT/tree/bin/zinc" "$OUT/large.zn" --release -o "$OUT/large"
    [ "$("$OUT/large")" = 2 ]
    [ "$(modules)" -eq 2 ]
    [ "$(count 'lib-*.a')" -eq 0 ]
    [ "$(find "$OUT" -maxdepth 1 -name '*.zn-tmp*' | wc -l)" -eq 0 ]
fi

# The runtime behaves the same when it is inlined into the program, and the
# program the same when GCC builds it.
for name in temp_blocks auto_temp int_str unreachable_statements core_values memory_copies literal_strings; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/$name.zn" -o "$OUT/plain"
    "$OUT/plain" >"$OUT/plain.out"
    for backend in clang gcc; do
        ZINC_RELEASE_BACKEND=$backend "$ROOT/bin/zinc" "$ROOT/tests/core/$name.zn" --release -o "$OUT/release"
        "$OUT/release" >"$OUT/release.out"
        cmp "$OUT/plain.out" "$OUT/release.out"
    done
done

# A large module is compiled in parts. Any number of parts gives the same
# program, and C linked with it can still call into it.
for parts in 0 1 3 8; do
    ZINC_PARTS=$parts ZINC_RELEASE_BACKEND=clang "$ROOT/bin/zinc" "$ROOT/tests/core/split_parts.zn" --release -o "$OUT/release"
    "$OUT/release" >"$OUT/release.out"
    [ "$parts" -ne 0 ] || cp "$OUT/release.out" "$OUT/whole.out"
    cmp "$OUT/whole.out" "$OUT/release.out"
done
printf 'int doubled(int x);\nint from_c(int x) { return doubled(x) + 1; }\n' >"$OUT/callback.c"
"${CLANG:-clang}" -c "$OUT/callback.c" -o "$OUT/callback.o"
printf "extern fn from_c [int x] int\nfn doubled [int x] int [ = x mul 2 ]\nfn main [] int [\n    io.print int.str from_c 20\n    = 0\n]\n" >"$OUT/callback.zn"
ZINC_PARTS=3 "$ROOT/bin/zinc" "$OUT/callback.zn" --link-arg "$OUT/callback.o" -o "$OUT/release"
[ "$("$OUT/release")" = 41 ]
[ "$(find "$OUT" -maxdepth 1 -name '*.zn-tmp*' | wc -l)" -eq 0 ]

# --quick gives the same behaviour as a normal build, whole or in parts, and
# without opt and llc.
for name in temp_blocks auto_temp int_str unreachable_statements core_values memory_copies literal_strings split_parts; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/$name.zn" -o "$OUT/plain"
    "$OUT/plain" >"$OUT/plain.out"
    for parts in 0 3; do
        ZINC_PARTS=$parts "$ROOT/bin/zinc" "$ROOT/tests/core/$name.zn" --quick -o "$OUT/release"
        "$OUT/release" >"$OUT/release.out"
        cmp "$OUT/plain.out" "$OUT/release.out"
    done
done
ZINC_PARTS=3 "$ROOT/bin/zinc" "$OUT/callback.zn" --quick --link-arg "$OUT/callback.o" -o "$OUT/release"
[ "$("$OUT/release")" = 41 ]
printf '#!/bin/sh\ncase "$1" in -print-prog-name=*) echo /nonexistent/tool; exit 0 ;; esac\nexec %s "$@"\n' "${CLANG:-clang}" >"$OUT/clang-alone"
chmod +x "$OUT/clang-alone"
CLANG="$OUT/clang-alone" "$ROOT/bin/zinc" "$OUT/callback.zn" --quick --link-arg "$OUT/callback.o" -o "$OUT/release"
[ "$("$OUT/release")" = 41 ]
if "$ROOT/bin/zinc" "$OUT/callback.zn" --quick --backend native -o "$OUT/release" >/dev/null; then
    echo 'zinc accepted --quick together with --backend' >&2
    exit 1
fi
[ "$(find "$OUT" -maxdepth 1 -name '*.zn-tmp*' | wc -l)" -eq 0 ]
echo 'Runtime object cache and release builds: passed'
