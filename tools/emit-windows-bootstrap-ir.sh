#!/bin/sh
# Run on Linux to create transition IR from the repository's trusted seed.
set -eu

if [ "$#" -ne 1 ]; then
    echo 'usage: sh tools/emit-windows-bootstrap-ir.sh OUTPUT.ll' >&2
    exit 2
fi
case "$1" in
    /*) output=$1 ;;
    *) output="$PWD/$1" ;;
esac
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
seed="$root/bootstrap/seed/zinc-linux-x86_64"
expected=ab0a887581b3cb6788ddb88c01ec4e570b3e8dd326d801a450f6a39c08510ac4
actual=$(sha256sum "$seed")
actual=${actual%% *}
if [ "$actual" != "$expected" ]; then
    echo 'Linux seed hash differs from bootstrap/seed/TRANSITION.md; inspect provenance before continuing.' >&2
    exit 1
fi
mkdir -p "$root/build"
if ! mkdir "$root/build/.bootstrap-lock" 2>/dev/null; then
    echo 'Cannot acquire build/.bootstrap-lock; inspect any active or interrupted build.' >&2
    exit 1
fi
scratch=''
cleanup() {
    if [ -n "$scratch" ]; then rm -rf -- "$scratch"; fi
    rmdir "$root/build/.bootstrap-lock"
}
trap cleanup EXIT HUP INT TERM
scratch=$(mktemp -d "$root/build/windows-ir.XXXXXXXX")
source="$scratch/zincc.zn"
: > "$source"
while IFS= read -r line || [ -n "$line" ]; do
    line=$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    case "$line" in ''|'#'*) continue ;; esac
    cat "$root/$line" >> "$source"
    printf '\n' >> "$source"
done < "$root/compiler/sources.list"
(cd "$root" && "$seed" "$source" "$scratch/zincc.ll")
if [ ! -s "$scratch/zincc.ll" ]; then
    echo 'Seed did not produce compiler IR.' >&2
    exit 1
fi
if ! (set -C; cat "$scratch/zincc.ll" > "$output"); then
    echo 'Could not create output; existing files are not overwritten.' >&2
    exit 1
fi
sha256sum "$seed" "$source" "$output"
