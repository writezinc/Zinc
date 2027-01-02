#!/bin/sh
# Package a built checkout as a Linux x86-64 release.
# usage: sh tools/package-release.sh OUTPUT_DIR
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
name=zinc-linux-x86_64
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/$name"
git -C "$root" archive HEAD | tar -x -C "$work/$name"
mkdir "$work/$name/build"
cp "$root/build/zinc-driver" "$root/build/zincc" "$root/build/zinc-fmt" "$work/$name/build/"
tar -czf "$out/$name.tar.gz" -C "$work" "$name"
cd "$out"
sha256sum "$name.tar.gz" > "$name.tar.gz.sha256"
