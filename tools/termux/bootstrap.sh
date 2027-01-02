#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT"
if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    printf 'Usage: sh tools/termux/bootstrap.sh /path/to/termux-bootstrap.tar.gz\n' >&2
    exit 2
fi
for command in clang make sha256sum tar; do
    if ! command -v "$command" >/dev/null 2>&1; then
        printf 'Missing %s. Install the Termux clang, make and coreutils packages.\n' "$command" >&2
        exit 1
    fi
done
mkdir -p build
STAGING=$(mktemp -d "$ROOT/build/termux-bootstrap.XXXXXX")
trap 'rm -rf "$STAGING"' EXIT HUP INT TERM
tar -xzf "$1" -C "$STAGING"
sha256sum -c "$STAGING/sources.sha256"
# Compile the exported LLVM IR against this device's own libc and libraries.
clang -Wno-override-module -O2 "$STAGING/zincc.ll" \
    runtime/zinc_runtime.ll runtime/zinc_bytes.ll runtime/zinc_fs.ll \
    runtime/zinc_fs_posix.ll runtime/zinc_path.ll runtime/zinc_process_posix.ll \
    -o "$STAGING/seed"
clang -Wno-override-module -O2 "$STAGING/zinc-build.ll" \
    runtime/zinc_runtime.ll runtime/zinc_bytes.ll runtime/zinc_fs.ll \
    runtime/zinc_fs_posix.ll runtime/zinc_path.ll runtime/zinc_process_posix.ll \
    -o build/zinc-build
# Android has no /bin/sh. Let Termux fix the two repository entry scripts.
if [ "$(uname -o 2>/dev/null || true)" = Android ]; then
    if ! command -v termux-fix-shebang >/dev/null 2>&1; then
        printf 'termux-fix-shebang is required for the Zinc command wrappers.\n' >&2
        exit 1
    fi
    termux-fix-shebang bin/zinc bin/zincc
fi
# Always run the normal linked stage2 == stage3 == stage4 verification.
ZINC_SEED="$STAGING/seed" CLANG=clang build/zinc-build
chmod +x bin/zinc bin/zincc build/zincc build/zinc-driver build/zinc-build
printf '%s\n' 'Self-hosted compiler verified on this device.'
