#!/bin/sh
set -eu

stage=$(basename "$0")
printf '%s -> %s\n' "$stage" "$2" >> "$BOOTSTRAP_TRACE"
test -s "$1"
if [ "${BOOTSTRAP_TEST_MODE:-}" = hold-seed ] && [ "$stage" = seed ]; then
    : > build/seed-held
    attempts=0
    while [ ! -f build/release-seed ]; do
        attempts=$((attempts + 1))
        if [ "$attempts" -ge 200 ]; then
            echo 'fake seed timed out waiting for test release' >&2
            exit 46
        fi
        sleep 0.05
    done
fi
if [ "${BOOTSTRAP_TEST_MODE:-}" = seed-failure ] && [ "$stage" = seed ]; then
    exit 42
fi
if [ "${BOOTSTRAP_TEST_MODE:-}" = driver-emit-failure ] && [ "$2" = build/zinc-driver.ll ]; then
    exit 43
fi

if [ "$stage" = seed ]; then
    printf 'legacy-seed-ir\n' > "$2"
elif [ "${BOOTSTRAP_TEST_MODE:-}" = diverge-stage3 ] && [ "$stage" = zincc-stage2 ]; then
    printf 'divergent-stage3-ir\n' > "$2"
elif [ "${BOOTSTRAP_TEST_MODE:-}" = diverge-stage4 ] && [ "$2" = build/zincc-stage4.ll ]; then
    printf 'divergent-stage4-ir\n' > "$2"
else
    printf 'current-stable-ir\n' > "$2"
fi
