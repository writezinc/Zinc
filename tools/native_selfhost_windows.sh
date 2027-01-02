#!/bin/sh
# Cross-bootstrap Windows PE from Linux, then use only the generated PE tools.
set -eu
cd "$(dirname "$0")/.."
seed=${ZINC_NATIVE_SEED:-build/zincc}
if [ ! -x "$seed" ] || ! command -v wine >/dev/null; then
    echo 'A current Zinc compiler with PE support and Wine are required.' >&2
    exit 2
fi
mkdir -p build
work=$(mktemp -d build/windows-native.XXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM
unset ZINC_NATIVE_HOST ZINC_ROOT ZINC_BACKEND ZINC_SCG_DEFER ZINC_SCG_OBJECT ZINC_SCG_SPLIT_DIR ZINC_SCG_BATCH_SIZE
export WINEDEBUG=${WINEDEBUG:--all} CLANG=/bin/false ZINC_CC=/bin/false ZINC_LD=/bin/false
while IFS= read -r file || [ -n "$file" ]; do
    case "$file" in ''|'#'*) continue ;; esac
    cat "$file"
    printf '\n'
done <compiler/sources.list >"$work/compiler.zn"
echo 'Building Windows stage 1 with the Linux seed'
"$seed" --native-windows "$work/compiler.zn" "$work/stage1.exe"
echo 'Building Windows stage 2 under Wine'
wine "$work/stage1.exe" --native-windows "$work/compiler.zn" "$work/stage2.exe"
echo 'Building Windows stage 3 under Wine'
wine "$work/stage2.exe" --native-windows "$work/compiler.zn" "$work/stage3.exe"
cmp "$work/stage2.exe" "$work/stage3.exe"
echo 'Windows stages 2 and 3 are identical. Building the native driver.'
mkdir "$work/build" "$work/runtime"
cp runtime/windows.zn "$work/runtime/"
cp tests/windows/native_surfaces.zn "$work/check.zn"
mv "$work/stage3.exe" "$work/build/zincc-native.exe"
wine "$work/build/zincc-native.exe" --native-windows tools/zinc_driver.zn "$work/build/zinc-driver-native.exe"
(
    cd "$work"
    export ZINC_NATIVE_HOST=1
    wine build/zinc-driver-native.exe check.zn --backend native-windows -o 'runtime check.exe'
    wine 'runtime check.exe' 'directory with spaces'
)
mv "$work/build/zincc-native.exe" build/zincc-native.exe
mv "$work/build/zinc-driver-native.exe" build/zinc-driver-native.exe
echo 'Verified build/zincc-native.exe and build/zinc-driver-native.exe'
