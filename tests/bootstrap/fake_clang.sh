#!/bin/sh
set -eu

output=''
while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then
        output=$2
        break
    fi
    shift
done
test -n "$output"
printf 'link -> %s\n' "$output" >> "$BOOTSTRAP_TRACE"
if [ "${BOOTSTRAP_TEST_MODE:-}" = stage2-link-failure ] && [ "$output" = build/zincc-stage2 ]; then
    exit 45
fi
if [ "${BOOTSTRAP_TEST_MODE:-}" = driver-link-failure ] && [ "$output" = build/zinc-driver.next ]; then
    exit 44
fi
cp "$BOOTSTRAP_COMPILER_FIXTURE" "$output"
chmod +x "$output"
