#!/bin/sh
set -eu

# Export verified, target-independent compiler IR from the current checkout.
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT"
if [ "$#" -ne 1 ]; then
    printf 'Usage: sh tools/termux/prepare.sh OUTPUT.tar.gz\n' >&2
    exit 2
fi
OUTPUT=$1
case "$OUTPUT" in /*) ;; *) OUTPUT="$PWD/$OUTPUT" ;; esac
for file in build/zincc build/zincc.verified build/.selfhost-verified build/zincc.zn; do
    if [ ! -f "$file" ]; then
        printf 'Missing %s. Run make compiler first.\n' "$file" >&2
        exit 1
    fi
done
if ! cmp -s build/zincc build/zincc.verified; then
    printf 'The compiler does not match its self-host verification record.\n' >&2
    exit 1
fi
mkdir -p build
STAGING=$(mktemp -d "$ROOT/build/termux-export.XXXXXX")
trap 'rm -rf "$STAGING"' EXIT HUP INT TERM
# The bootstrap orchestrator concatenates the manifest in this order.
while IFS= read -r file || [ -n "$file" ]; do
    case "$file" in ''|'#'*) continue ;; esac
    cat "$file" >> "$STAGING/zincc.zn"
    printf '\n' >> "$STAGING/zincc.zn"
done < compiler/sources.list
if ! cmp -s "$STAGING/zincc.zn" build/zincc.zn; then
    printf 'Compiler sources changed after verification. Run make compiler first.\n' >&2
    exit 1
fi
build/zincc "$STAGING/zincc.zn" "$STAGING/zincc.ll"
build/zincc tools/zinc_build.zn "$STAGING/zinc-build.ll"
{
    printf '%s\n' compiler/sources.list tools/zinc_build.zn tools/zinc_driver.zn
    sed '/^[[:space:]]*#/d; /^[[:space:]]*$/d' compiler/sources.list
    printf '%s\n' runtime/zinc_runtime.ll runtime/zinc_bytes.ll runtime/zinc_fs.ll runtime/zinc_fs_posix.ll runtime/zinc_path.ll runtime/zinc_process_posix.ll
} | while IFS= read -r file; do sha256sum "$file"; done > "$STAGING/sources.sha256"
rm "$STAGING/zincc.zn"
tar -C "$STAGING" -czf "$OUTPUT" zincc.ll zinc-build.ll sources.sha256
printf 'Prepared %s\n' "$OUTPUT"
