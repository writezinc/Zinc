#!/bin/sh
set -eu

# zinc run refuses to start a program without its sandbox. Say so before the long part.
if [ ! -e /usr/bin/bwrap ] && [ ! -e /bin/bwrap ]; then
    echo 'package checks need Bubblewrap: install the bubblewrap package (bwrap)' >&2
    exit 2
fi

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINC=${ZINC:-$ROOT/bin/zinc}

"$ZINC" check "$ROOT/tests/packages/valid"

if "$ZINC" check "$ROOT/tests/packages/cycle-a"; then
    echo 'zinc check accepted a cyclic local dependency graph' >&2
    exit 1
fi

if "$ZINC" check "$ROOT/tests/packages/duplicate-roots"; then
    echo 'zinc check accepted conflicting roots for the same package name' >&2
    exit 1
fi

if "$ZINC" check "$ROOT/tests/packages/missing-dependency"; then
    echo 'zinc check accepted a missing local dependency' >&2
    exit 1
fi

if "$ZINC" check "$ROOT/tests/packages/name-mismatch"; then
    echo 'zinc check accepted a dependency name mismatch' >&2
    exit 1
fi

if "$ZINC" check "$ROOT/tests/packages/version-mismatch"; then
    echo 'zinc check accepted a local dependency outside its version requirement' >&2
    exit 1
fi

echo 'package manifest checks: passed'

TEMP_ROOT=$(mktemp -d "$ROOT/build/zinc-init-test.XXXXXX")
cleanup() {
    if [ -n "${NETWORK_SERVER_PID:-}" ]; then
        kill "$NETWORK_SERVER_PID" 2>/dev/null || true
        wait "$NETWORK_SERVER_PID" 2>/dev/null || true
    fi
    rm -rf "$TEMP_ROOT"
}
trap cleanup EXIT HUP INT TERM

"$ZINC" help >"$TEMP_ROOT/help-command.log"
"$ZINC" --help >"$TEMP_ROOT/help-flag.log"
cmp "$TEMP_ROOT/help-command.log" "$TEMP_ROOT/help-flag.log"
grep -F 'zinc install' "$TEMP_ROOT/help-command.log" >/dev/null
"$ZINC" version >"$TEMP_ROOT/version-command.log"
"$ZINC" --version >"$TEMP_ROOT/version-flag.log"
cmp "$TEMP_ROOT/version-command.log" "$TEMP_ROOT/version-flag.log"
grep -F 'Zinc 0.1.0-alpha' "$TEMP_ROOT/version-command.log" >/dev/null

GIT_GUARD_DIR="$TEMP_ROOT/offline-path"
GIT_SENTINEL="$TEMP_ROOT/offline-git-invoked"
mkdir "$GIT_GUARD_DIR"
printf '#!/bin/sh\nprintf "Git invoked: %%s\\n" "$*" >> "$ZINC_TEST_GIT_SENTINEL"\nexit 99\n' > "$GIT_GUARD_DIR/git"
chmod +x "$GIT_GUARD_DIR/git"
offline_zinc() {
    PATH="$GIT_GUARD_DIR:$PATH" ZINC_TEST_GIT_SENTINEL="$GIT_SENTINEL" "$ZINC" "$@"
}
assert_no_offline_git() {
    if [ -e "$GIT_SENTINEL" ]; then
        echo 'an offline package command invoked Git' >&2
        cat "$GIT_SENTINEL" >&2
        exit 1
    fi
}
reject_package_args() {
    if "$ZINC" "$@" >"$TEMP_ROOT/invalid-package-args.log" 2>&1; then
        echo "package command accepted invalid arguments: $*" >&2
        exit 1
    else
        ARG_STATUS=$?
    fi
    if [ "$ARG_STATUS" -ne 2 ]; then
        echo "invalid package arguments returned $ARG_STATUS instead of usage status 2: $*" >&2
        cat "$TEMP_ROOT/invalid-package-args.log" >&2
        exit 1
    fi
    grep -F 'usage: zinc' "$TEMP_ROOT/invalid-package-args.log" >/dev/null
}
for PACKAGE_COMMAND in check install build run; do
    reject_package_args "$PACKAGE_COMMAND" --unknown
    reject_package_args "$PACKAGE_COMMAND" "$ROOT/tests/packages/valid" --unknown
    reject_package_args "$PACKAGE_COMMAND" --locked --locked
    reject_package_args "$PACKAGE_COMMAND" --offline --offline
    reject_package_args "$PACKAGE_COMMAND" "$ROOT/tests/packages/valid" "$ROOT/tests/packages/valid"
done
reject_package_args build -o
reject_package_args build -o --locked
reject_package_args build -o "$TEMP_ROOT/unused-a" -o "$TEMP_ROOT/unused-b"
reject_package_args run --timeout
reject_package_args run --timeout 1 --timeout 2
for PACKAGE_COMMAND in build run; do
    reject_package_args "$PACKAGE_COMMAND" -O0 -O3
    reject_package_args "$PACKAGE_COMMAND" -O2 -O2
    reject_package_args "$PACKAGE_COMMAND" --release -O3
    reject_package_args "$PACKAGE_COMMAND" -O3 --release
    reject_package_args "$PACKAGE_COMMAND" --release --release
    reject_package_args "$PACKAGE_COMMAND" --native --native
    reject_package_args "$PACKAGE_COMMAND" -O4
done
reject_package_args check --release
reject_package_args install --native
reject_package_args build --backend llvm
reject_package_args run --backend wasm
reject_package_args build --backend scg --backend scg
reject_package_args check --backend scg
reject_package_args build --backend scg --scg-batch-size 1
reject_package_args build --backend scg --scg-batch-size 65
reject_package_args build --backend scg --scg-batch-size invalid
reject_package_args build --scg-batch-size 2
reject_package_args build --backend scg --scg-batch-size 2 --scg-batch-size 3
reject_package_args check --scg-batch-size 2
echo 'package command argument validation: passed'

SCG_APP="$TEMP_ROOT/scg-app"
SCG_EXE="$TEMP_ROOT/scg-package-bin"
SCG_REAL_CLANG=$(command -v "${CLANG:-clang}")
"$ZINC" init "$SCG_APP" scg-app
printf 'fn main [] int [\n    = 42\n]\n' > "$SCG_APP/src/main.zn"
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" -o "$SCG_EXE" > "$TEMP_ROOT/scg-llvm.log"
if CLANG=/bin/false "$ZINC" build "$SCG_APP" --backend scg -o "$SCG_EXE" > "$TEMP_ROOT/scg-native.log"; then
    :
else
    cat "$TEMP_ROOT/scg-native.log" >&2
    exit 1
fi
if grep -F 'build cache hit' "$TEMP_ROOT/scg-native.log" >/dev/null; then
    echo 'SCG package build reused the LLVM cache entry' >&2
    exit 1
fi
status=0
"$SCG_EXE" || status=$?
test "$status" -eq 42
CLANG=/bin/false "$ZINC" build "$SCG_APP" --backend scg -o "$SCG_EXE" > "$TEMP_ROOT/scg-native-repeat.log"
grep -F 'build cache hit' "$TEMP_ROOT/scg-native-repeat.log" >/dev/null
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" -o "$SCG_EXE" > "$TEMP_ROOT/scg-llvm-repeat.log"
if grep -F 'build cache hit' "$TEMP_ROOT/scg-llvm-repeat.log" >/dev/null; then
    echo 'LLVM package build reused the SCG cache entry' >&2
    exit 1
fi
status=0
"$SCG_EXE" || status=$?
test "$status" -eq 42
status=0
CLANG=/bin/false "$ZINC" run "$SCG_APP" --backend scg --timeout 10 > "$TEMP_ROOT/scg-run.log" || status=$?
if [ "$status" -ne 42 ]; then
    cat "$TEMP_ROOT/scg-run.log" >&2
    exit 1
fi
echo 'package SCG backend selection and cache separation: passed'

status=0
CLANG=/bin/false "$ZINC" run "$SCG_APP" --backend native --timeout 10 > "$TEMP_ROOT/native-run.log" || status=$?
test "$status" -eq 42
if grep -F 'build cache hit' "$TEMP_ROOT/native-run.log" >/dev/null; then
    echo 'Native package run reused the SCG executable' >&2
    exit 1
fi
echo 'package native run and SCG cache separation: passed'

cat > "$SCG_APP/src/main.zn" <<'ZINC'
fn first [int x] int [ = second x ]
fn second [int x] int [ = third x ]
fn third [int x] int [ = x add 2 ]
fn main [] int [ float wide = 40 as float = first [wide as int] ]
ZINC
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" --backend scg --scg-batch-size 2 -o "$SCG_EXE" > "$TEMP_ROOT/scg-batch-first.log"
status=0
"$SCG_EXE" || status=$?
test "$status" -eq 42
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" --backend scg --scg-batch-size 2 -o "$SCG_EXE" > "$TEMP_ROOT/scg-batch-repeat.log"
grep -F 'build cache hit' "$TEMP_ROOT/scg-batch-repeat.log" >/dev/null
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" --backend scg --scg-batch-size 3 -o "$SCG_EXE" > "$TEMP_ROOT/scg-batch-change.log"
if grep -F 'build cache hit' "$TEMP_ROOT/scg-batch-change.log" >/dev/null; then
    echo 'changed SCG batch size reused previous cache entry' >&2
    exit 1
fi
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" --backend scg --scg-batch-size 3 -o "$SCG_EXE" > "$TEMP_ROOT/scg-batch-change-repeat.log"
grep -F 'build cache hit' "$TEMP_ROOT/scg-batch-change-repeat.log" >/dev/null
ZINC_BACKEND=llvm CLANG="$SCG_REAL_CLANG" "$ZINC" build "$SCG_APP" --backend scg -o "$SCG_EXE" > "$TEMP_ROOT/scg-batch-disabled.log"
if grep -F 'build cache hit' "$TEMP_ROOT/scg-batch-disabled.log" >/dev/null; then
    echo 'disabling SCG batching reused previous cache entry' >&2
    exit 1
fi
cp "$SCG_EXE" "$TEMP_ROOT/scg-batch-previous"
if CLANG=/bin/false "$ZINC" build "$SCG_APP" --backend scg --scg-batch-size 2 -o "$SCG_EXE" > "$TEMP_ROOT/scg-batch-failure.log" 2>&1; then
    echo 'failed batched package link unexpectedly succeeded' >&2
    exit 1
fi
cmp "$SCG_EXE" "$TEMP_ROOT/scg-batch-previous"
echo 'package SCG batching, cache separation and failed link: passed'

SCG_DEP_EXE="$TEMP_ROOT/scg-dependency-bin"
"$ZINC" build "$ROOT/tests/packages/build-app" --offline --backend scg -o "$SCG_DEP_EXE" > "$TEMP_ROOT/scg-dependency.log"
"$SCG_DEP_EXE"
"$ZINC" build "$ROOT/tests/packages/build-app" --offline --backend scg -o "$SCG_DEP_EXE" > "$TEMP_ROOT/scg-dependency-repeat.log"
grep -F 'build cache hit' "$TEMP_ROOT/scg-dependency-repeat.log" >/dev/null
echo 'package SCG local and transitive modules: passed'

SCG_GRAPH="$TEMP_ROOT/scg-graph"
mkdir "$SCG_GRAPH"
cp -R "$ROOT/tests/packages/build-app" "$SCG_GRAPH/build-app"
cp -R "$ROOT/tests/packages/build-math" "$SCG_GRAPH/build-math"
cp -R "$ROOT/tests/packages/build-leaf" "$SCG_GRAPH/build-leaf"
SCG_GRAPH_EXE="$TEMP_ROOT/scg-graph-bin"
"$ZINC" build "$SCG_GRAPH/build-app" --offline --backend scg -o "$SCG_GRAPH_EXE" > "$TEMP_ROOT/scg-graph-first.log"
printf '\n# cache invalidation fixture\n' >> "$SCG_GRAPH/build-math/src/main.zn"
"$ZINC" build "$SCG_GRAPH/build-app" --offline --backend scg -o "$SCG_GRAPH_EXE" > "$TEMP_ROOT/scg-graph-changed.log"
if grep -F 'build cache hit' "$TEMP_ROOT/scg-graph-changed.log" >/dev/null; then
    echo 'SCG package build ignored a changed transitive module' >&2
    exit 1
fi
"$SCG_GRAPH_EXE"
echo 'package SCG transitive source cache invalidation: passed'

PROFILE_APP="$TEMP_ROOT/profile-app"
PROFILE_INVALID_APP="$TEMP_ROOT/profile-invalid-app"
PROFILE_EXE="$TEMP_ROOT/profile-bin"
PROFILE_CLANG="$TEMP_ROOT/profile-clang"
PROFILE_CLANG_LOG="$TEMP_ROOT/profile-clang.log"
PROFILE_REAL_CLANG=$(command -v "${CLANG:-clang}")
"$ZINC" init "$PROFILE_APP" profile-app
"$ZINC" init "$PROFILE_INVALID_APP" profile-invalid-app
printf "use io\nfn main [] int [\n    int answer = 6 mul 7\n    io.print 'profile result: [answer]'\n    = 0\n]\n" > "$PROFILE_APP/src/main.zn"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "$ZINC_PROFILE_CLANG_LOG"\nexec "$ZINC_PROFILE_REAL_CLANG" "$@"\n' > "$PROFILE_CLANG"
chmod +x "$PROFILE_CLANG"
profile_zinc() {
    ZINC_BACKEND=llvm CLANG="$PROFILE_CLANG" ZINC_PROFILE_CLANG_LOG="$PROFILE_CLANG_LOG" \
        ZINC_PROFILE_REAL_CLANG="$PROFILE_REAL_CLANG" "$ZINC" "$@"
}
profile_build() {
    profile_zinc build "$PROFILE_APP" -o "$PROFILE_EXE" "$@"
}
profile_build >"$TEMP_ROOT/profile-default.log"
grep -Fx -- '-O2' "$PROFILE_CLANG_LOG" >/dev/null
"$PROFILE_EXE" > "$TEMP_ROOT/profile-expected-output"
grep -Fx 'profile result: 42' "$TEMP_ROOT/profile-expected-output" >/dev/null
rm "$PROFILE_CLANG_LOG"
profile_build -O2 >"$TEMP_ROOT/profile-default-explicit.log"
grep -F 'build cache hit' "$TEMP_ROOT/profile-default-explicit.log" >/dev/null
test ! -e "$PROFILE_CLANG_LOG"
for PROFILE_OPT in -O0 -O1 -O2 -O3; do
    profile_build "$PROFILE_OPT" >"$TEMP_ROOT/profile-build.log"
    grep -Fx -- "$PROFILE_OPT" "$PROFILE_CLANG_LOG" >/dev/null
    test "$(grep -c '^-O[0-3]$' "$PROFILE_CLANG_LOG")" -eq 1
    if grep -Fx -- '-march=native' "$PROFILE_CLANG_LOG" >/dev/null; then
        echo 'a generic package profile forwarded -march=native' >&2
        exit 1
    fi
    if grep -F 'build cache hit' "$TEMP_ROOT/profile-build.log" >/dev/null; then
        echo 'a changed optimization profile reused the previous executable' >&2
        exit 1
    fi
    "$PROFILE_EXE" > "$TEMP_ROOT/profile-output"
    cmp "$TEMP_ROOT/profile-expected-output" "$TEMP_ROOT/profile-output"
    rm "$PROFILE_CLANG_LOG"
    profile_build "$PROFILE_OPT" >"$TEMP_ROOT/profile-repeat.log"
    grep -F 'build cache hit' "$TEMP_ROOT/profile-repeat.log" >/dev/null
    test ! -e "$PROFILE_CLANG_LOG"
done
profile_build --release >"$TEMP_ROOT/profile-release-alias.log"
grep -F 'build cache hit' "$TEMP_ROOT/profile-release-alias.log" >/dev/null
test ! -e "$PROFILE_CLANG_LOG"
profile_build --release --native >"$TEMP_ROOT/profile-native.log"
grep -Fx -- '-O3' "$PROFILE_CLANG_LOG" >/dev/null
grep -Fx -- '-march=native' "$PROFILE_CLANG_LOG" >/dev/null
"$PROFILE_EXE" > "$TEMP_ROOT/profile-output"
cmp "$TEMP_ROOT/profile-expected-output" "$TEMP_ROOT/profile-output"
rm "$PROFILE_CLANG_LOG"
profile_build --native -O3 >"$TEMP_ROOT/profile-native-repeat.log"
grep -F 'build cache hit' "$TEMP_ROOT/profile-native-repeat.log" >/dev/null
test ! -e "$PROFILE_CLANG_LOG"
profile_build -O3 >"$TEMP_ROOT/profile-generic-again.log"
if grep -F 'build cache hit' "$TEMP_ROOT/profile-generic-again.log" >/dev/null || \
        grep -Fx -- '-march=native' "$PROFILE_CLANG_LOG" >/dev/null; then
    echo 'changing back to a generic CPU profile reused native CPU settings' >&2
    exit 1
fi
rm "$PROFILE_CLANG_LOG"
"$ZINC" install --offline "$PROFILE_APP"
profile_zinc run --release "$PROFILE_APP" --native --offline --locked --timeout 10 >"$TEMP_ROOT/profile-run.log"
grep -Fx -- '-O3' "$PROFILE_CLANG_LOG" >/dev/null
grep -Fx -- '-march=native' "$PROFILE_CLANG_LOG" >/dev/null
grep -Fx 'profile result: 42' "$TEMP_ROOT/profile-run.log" >/dev/null
rm "$PROFILE_CLANG_LOG"
profile_zinc run --offline --native -O3 "$PROFILE_APP" --locked --timeout 10 >"$TEMP_ROOT/profile-run-repeat.log"
grep -F 'build cache hit' "$TEMP_ROOT/profile-run-repeat.log" >/dev/null
grep -Fx 'profile result: 42' "$TEMP_ROOT/profile-run-repeat.log" >/dev/null
test ! -e "$PROFILE_CLANG_LOG"
for PACKAGE_COMMAND in build run; do
    reject_package_args "$PACKAGE_COMMAND" --locked "$PROFILE_INVALID_APP" -O0 --release
    reject_package_args "$PACKAGE_COMMAND" "$PROFILE_INVALID_APP" --native --native --locked
done
if [ -e "$PROFILE_INVALID_APP/build" ] || [ -e "$PROFILE_INVALID_APP/.zinc" ] || [ -e "$PROFILE_INVALID_APP/zinc.lock" ]; then
    echo 'invalid package profile arguments wrote project outputs' >&2
    exit 1
fi
echo 'package optimization profiles, flag forwarding and cache settings: passed'

PACKAGE_FAULT_LIBRARY="$TEMP_ROOT/package-fail-rename.so"
"$PROFILE_REAL_CLANG" -shared -fPIC "$ROOT/tests/bootstrap/fail_rename.c" -ldl -o "$PACKAGE_FAULT_LIBRARY"
for PACKAGE_PUBLICATION_STAGE in executable depfile cache; do
    case "$PACKAGE_PUBLICATION_STAGE" in
        executable) PACKAGE_FAIL_FROM="$PROFILE_EXE.zn-tmp"; PACKAGE_PROFILE=-O0 ;;
        depfile) PACKAGE_FAIL_FROM="$PROFILE_EXE.zn-deps.tmp"; PACKAGE_PROFILE=-O1 ;;
        cache) PACKAGE_FAIL_FROM="$PROFILE_EXE.zn-cache.tmp"; PACKAGE_PROFILE=-O2 ;;
    esac
    cp "$PROFILE_EXE" "$TEMP_ROOT/package-exe.before"
    if [ "$PACKAGE_PUBLICATION_STAGE" = executable ]; then
        chmod 000 "$PROFILE_EXE.zn-cache"
    fi
    if LD_PRELOAD="$PACKAGE_FAULT_LIBRARY" BOOTSTRAP_FAIL_RENAME_FROM="$PACKAGE_FAIL_FROM" \
            profile_build "$PACKAGE_PROFILE" >"$TEMP_ROOT/package-publish-failure.log" 2>&1; then
        echo "package build accepted a failed $PACKAGE_PUBLICATION_STAGE publication" >&2
        exit 1
    fi
    grep -F "bootstrap fault: rename $PACKAGE_FAIL_FROM ->" "$TEMP_ROOT/package-publish-failure.log" >/dev/null
    test ! -e "$PROFILE_EXE.zn-cache"
    test ! -e "$PROFILE_EXE.zn-cache.tmp"
    test ! -e "$PROFILE_EXE.zn-deps.tmp"
    test ! -e "$PROFILE_EXE.zn-tmp"
    if [ "$PACKAGE_PUBLICATION_STAGE" != cache ]; then
        cmp "$PROFILE_EXE" "$TEMP_ROOT/package-exe.before"
    fi
    rm "$PROFILE_CLANG_LOG"
    profile_build "$PACKAGE_PROFILE" >"$TEMP_ROOT/package-publish-recovery.log"
    if grep -F 'build cache hit' "$TEMP_ROOT/package-publish-recovery.log" >/dev/null; then
        echo "package build reused stale cache metadata after a failed $PACKAGE_PUBLICATION_STAGE publication" >&2
        exit 1
    fi
    grep -Fx -- "$PACKAGE_PROFILE" "$PROFILE_CLANG_LOG" >/dev/null
    "$PROFILE_EXE" > "$TEMP_ROOT/profile-output"
    cmp "$TEMP_ROOT/profile-expected-output" "$TEMP_ROOT/profile-output"
    rm "$PROFILE_CLANG_LOG"
    profile_build "$PACKAGE_PROFILE" >"$TEMP_ROOT/package-publish-recovered-hit.log"
    grep -F 'build cache hit' "$TEMP_ROOT/package-publish-recovered-hit.log" >/dev/null
    test ! -e "$PROFILE_CLANG_LOG"
done
cp "$PROFILE_EXE.zn-cache" "$TEMP_ROOT/package-cache.before"
cp "$PROFILE_EXE" "$TEMP_ROOT/package-exe.before"
rm "$PROFILE_EXE.zn-cache"
mkdir "$PROFILE_EXE.zn-cache"
printf 'preserve blocking cache directory\n' > "$PROFILE_EXE.zn-cache/sentinel"
if profile_build -O3 >"$TEMP_ROOT/package-cache-invalidation-failure.log" 2>&1; then
    echo 'package build continued after its previous cache marker could not be invalidated' >&2
    exit 1
fi
grep -F 'could not invalidate previous package build cache metadata' "$TEMP_ROOT/package-cache-invalidation-failure.log" >/dev/null
cmp "$PROFILE_EXE" "$TEMP_ROOT/package-exe.before"
test "$(cat "$PROFILE_EXE.zn-cache/sentinel")" = 'preserve blocking cache directory'
test ! -e "$PROFILE_EXE.zn-cache.tmp"
test ! -e "$PROFILE_EXE.zn-deps.tmp"
test ! -e "$PROFILE_EXE.zn-tmp"
rm "$PROFILE_EXE.zn-cache/sentinel" "$PROFILE_CLANG_LOG"
rmdir "$PROFILE_EXE.zn-cache"
cp "$TEMP_ROOT/package-cache.before" "$PROFILE_EXE.zn-cache"
profile_build -O2 >"$TEMP_ROOT/package-cache-invalidation-preserved.log"
grep -F 'build cache hit' "$TEMP_ROOT/package-cache-invalidation-preserved.log" >/dev/null
test ! -e "$PROFILE_CLANG_LOG"
echo 'package executable/dependency/cache publication failure recovery: passed'

cp -R "$ROOT/tests/packages/build-app" "$ROOT/tests/packages/build-math" "$ROOT/tests/packages/build-leaf" "$TEMP_ROOT"
BUILD_APP="$TEMP_ROOT/build-app"
PACKAGE_EXE="$TEMP_ROOT/custom-bin"
rm -f "$PACKAGE_EXE"
"$ZINC" build "$BUILD_APP" -o "$PACKAGE_EXE"
"$PACKAGE_EXE"
"$ZINC" build "$BUILD_APP" -o "$PACKAGE_EXE" >"$TEMP_ROOT/cache-hit.log"
grep -F 'build cache hit' "$TEMP_ROOT/cache-hit.log" >/dev/null
printf '\n# cache invalidation fixture\n' >> "$TEMP_ROOT/build-leaf/src/main.zn"
"$ZINC" build "$BUILD_APP" -o "$PACKAGE_EXE" >"$TEMP_ROOT/cache-invalidation.log"
if grep -F 'build cache hit' "$TEMP_ROOT/cache-invalidation.log" >/dev/null; then
    echo 'zinc build reused a stale executable after a transitive source change' >&2
    exit 1
fi
"$PACKAGE_EXE"
"$ZINC" build "$BUILD_APP"
"$ZINC" clean "$BUILD_APP"
if [ -e "$BUILD_APP/build/build-app" ] || [ -e "$BUILD_APP/build/build-app.zn-deps" ] || [ -e "$BUILD_APP/build/build-app.zn-cache" ]; then
    echo 'zinc clean left generated package build files behind' >&2
    exit 1
fi
if [ ! -e "$PACKAGE_EXE" ] || [ ! -e "$BUILD_APP/src/main.zn" ] || [ ! -e "$BUILD_APP/zinc.toml" ]; then
    echo 'zinc clean removed files outside its generated package output' >&2
    exit 1
fi
"$ZINC" run "$BUILD_APP"
echo 'package-name imports with transitive local dependencies: passed'

check_private_package_api() {
    API_KIND=$1
    EXPECTED_DIAGNOSTIC=$2
    cp "$ROOT/tests/packages/private_api_$API_KIND.zn" "$BUILD_APP/src/main.zn"
    if "$ZINC" build "$BUILD_APP" >"$TEMP_ROOT/private-api-$API_KIND.log" 2>&1; then
        echo "package import exposed a private $API_KIND" >&2
        exit 1
    fi
    grep -F "$EXPECTED_DIAGNOSTIC" "$TEMP_ROOT/private-api-$API_KIND.log" >/dev/null
}
check_private_package_api function 'unknown function in module: math.private_scale'
check_private_package_api global 'unknown function in module: math.private_origin'
check_private_package_api type 'unknown type in module: math.PrivatePoint'
echo 'package API visibility boundaries: passed'

SANDBOX_APP="$TEMP_ROOT/sandbox-app"
SANDBOX_SENTINEL="$TEMP_ROOT/outside-sandbox-marker"
mkdir -p "$SANDBOX_APP/src"
sed "s|__SANDBOX_SENTINEL__|$SANDBOX_SENTINEL|g" \
    "$ROOT/tests/packages/sandbox-app/src/main.zn" > "$SANDBOX_APP/src/main.zn"
cp "$ROOT/tests/packages/sandbox-app/zinc.toml" "$SANDBOX_APP/zinc.toml"
ZINC_SANDBOX_TEST_SECRET=host-secret "$ZINC" run "$SANDBOX_APP"
if [ -e "$SANDBOX_SENTINEL" ]; then
    echo 'zinc run allowed a program to write outside its sandbox' >&2
    exit 1
fi
echo 'package run filesystem sandbox: passed'

TIMEOUT_APP="$TEMP_ROOT/timeout-app"
cp -R "$ROOT/tests/packages/timeout-app" "$TIMEOUT_APP"
if "$ZINC" run "$TIMEOUT_APP" --timeout 1 >"$TEMP_ROOT/run-timeout.log" 2>&1; then
    echo 'zinc run did not stop the app at its configured timeout' >&2
    exit 1
else
    RUN_TIMEOUT_STATUS=$?
fi
if [ "$RUN_TIMEOUT_STATUS" -ne 124 ]; then
    echo "zinc run timeout returned $RUN_TIMEOUT_STATUS instead of 124" >&2
    cat "$TEMP_ROOT/run-timeout.log" >&2
    exit 1
fi
if "$ZINC" run "$TIMEOUT_APP" --timeout 0 >"$TEMP_ROOT/run-invalid-timeout.log" 2>&1; then
    echo 'zinc run accepted a zero-second timeout' >&2
    exit 1
fi
echo 'package run timeout: passed'

if command -v python3 >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
    NETWORK_PORT_FILE="$TEMP_ROOT/network-port"
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1], flush=True); s.listen(1); c, _ = s.accept(); c.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 2\r\n\r\nok"); c.close(); s.close()' >"$NETWORK_PORT_FILE" &
    NETWORK_SERVER_PID=$!
    NETWORK_WAIT=0
    while [ ! -s "$NETWORK_PORT_FILE" ] && [ "$NETWORK_WAIT" -lt 50 ]; do
        sleep 0.1
        NETWORK_WAIT=$((NETWORK_WAIT + 1))
    done
    if [ ! -s "$NETWORK_PORT_FILE" ]; then
        echo 'could not start local network-isolation fixture' >&2
        kill "$NETWORK_SERVER_PID" 2>/dev/null || true
        exit 1
    fi
    NETWORK_PORT=$(sed -n '1p' "$NETWORK_PORT_FILE")
    NETWORK_APP="$TEMP_ROOT/network-app"
    mkdir -p "$NETWORK_APP/src"
    sed "s/__NETWORK_PORT__/$NETWORK_PORT/g" \
        "$ROOT/tests/packages/network-app/src/main.zn" > "$NETWORK_APP/src/main.zn"
    cp "$ROOT/tests/packages/network-app/zinc.toml" "$NETWORK_APP/zinc.toml"
    if ! "$ZINC" run "$NETWORK_APP"; then
        kill "$NETWORK_SERVER_PID" 2>/dev/null || true
        wait "$NETWORK_SERVER_PID" 2>/dev/null || true
        echo 'zinc run did not block access to the host network' >&2
        exit 1
    fi
    kill "$NETWORK_SERVER_PID" 2>/dev/null || true
    wait "$NETWORK_SERVER_PID" 2>/dev/null || true
    echo 'package run network sandbox: passed'
else
    echo 'package run network sandbox: skipped (python3 and curl are required)'
fi

cp -R "$ROOT/tests/packages/valid" "$ROOT/tests/packages/dependency" "$ROOT/tests/packages/leaf" "$TEMP_ROOT"
(cd "$TEMP_ROOT/valid" && "$ZINC" install)
"$ZINC" tree "$TEMP_ROOT/valid" >"$TEMP_ROOT/dependency-tree.log"
grep -F 'valid-app 0.1.0' "$TEMP_ROOT/dependency-tree.log" >/dev/null
grep -F 'math 0.2.0 (^0.2.0) [path ../dependency]' "$TEMP_ROOT/dependency-tree.log" >/dev/null
grep -F 'leaf 0.1.0 [path ../leaf]' "$TEMP_ROOT/dependency-tree.log" >/dev/null
LOCK="$TEMP_ROOT/valid/zinc.lock"
grep -F 'name = "math"' "$LOCK" >/dev/null
grep -F 'name = "leaf"' "$LOCK" >/dev/null
grep -F 'path = "../dependency"' "$LOCK" >/dev/null
grep -F 'requirement = "^0.2.0"' "$LOCK" >/dev/null
cp "$LOCK" "$TEMP_ROOT/lock.before"
"$ZINC" install "$TEMP_ROOT/valid"
cmp "$LOCK" "$TEMP_ROOT/lock.before"
"$ZINC" install --locked "$TEMP_ROOT/valid"
"$ZINC" check --locked "$TEMP_ROOT/valid"
"$ZINC" build "$TEMP_ROOT/valid" --locked -o "$TEMP_ROOT/locked-build-bin"
"$TEMP_ROOT/locked-build-bin"
"$ZINC" run "$TEMP_ROOT/valid" --locked
offline_zinc install "$TEMP_ROOT/valid" --offline
offline_zinc install --locked "$TEMP_ROOT/valid" --offline
offline_zinc check "$TEMP_ROOT/valid" --offline --locked
offline_zinc build --offline "$TEMP_ROOT/valid" --locked -o "$TEMP_ROOT/offline-local-bin"
"$TEMP_ROOT/offline-local-bin"
offline_zinc run --locked --offline "$TEMP_ROOT/valid" --timeout 10
cmp "$LOCK" "$TEMP_ROOT/lock.before"
assert_no_offline_git
cp "$TEMP_ROOT/valid/zinc.toml" "$TEMP_ROOT/valid/zinc.toml.before-locked-mismatch"
sed -i 's/version = "\^0.2.0"/version = "~0.2.0"/' "$TEMP_ROOT/valid/zinc.toml"
if "$ZINC" install --locked "$TEMP_ROOT/valid" >"$TEMP_ROOT/locked-mismatch.log" 2>&1; then
    echo 'zinc install --locked accepted a manifest/lockfile mismatch' >&2
    exit 1
fi
grep -F 'zinc.lock does not match' "$TEMP_ROOT/locked-mismatch.log" >/dev/null
cmp "$LOCK" "$TEMP_ROOT/lock.before"
if "$ZINC" check --locked "$TEMP_ROOT/valid" >"$TEMP_ROOT/locked-check-mismatch.log" 2>&1; then
    echo 'zinc check --locked accepted a manifest/lockfile mismatch' >&2
    exit 1
fi
grep -F 'zinc.lock does not match' "$TEMP_ROOT/locked-check-mismatch.log" >/dev/null
if "$ZINC" build "$TEMP_ROOT/valid" --locked -o "$TEMP_ROOT/should-not-build" >"$TEMP_ROOT/locked-build-mismatch.log" 2>&1; then
    echo 'zinc build --locked accepted a manifest/lockfile mismatch' >&2
    exit 1
fi
grep -F 'zinc.lock does not match' "$TEMP_ROOT/locked-build-mismatch.log" >/dev/null
if "$ZINC" run "$TEMP_ROOT/valid" --locked >"$TEMP_ROOT/locked-run-mismatch.log" 2>&1; then
    echo 'zinc run --locked accepted a manifest/lockfile mismatch' >&2
    exit 1
fi
grep -F 'zinc.lock does not match' "$TEMP_ROOT/locked-run-mismatch.log" >/dev/null
for PACKAGE_COMMAND in install build run; do
    if offline_zinc "$PACKAGE_COMMAND" --offline "$TEMP_ROOT/valid" --locked >"$TEMP_ROOT/offline-local-mismatch-$PACKAGE_COMMAND.log" 2>&1; then
        echo "zinc $PACKAGE_COMMAND --offline --locked accepted a changed manifest" >&2
        exit 1
    fi
    grep -F 'zinc.lock does not match' "$TEMP_ROOT/offline-local-mismatch-$PACKAGE_COMMAND.log" >/dev/null
    cmp "$LOCK" "$TEMP_ROOT/lock.before"
done
assert_no_offline_git
if [ -e "$TEMP_ROOT/should-not-build" ]; then
    echo 'zinc build --locked emitted an executable after a lock mismatch' >&2
    exit 1
fi
cp "$TEMP_ROOT/valid/zinc.toml.before-locked-mismatch" "$TEMP_ROOT/valid/zinc.toml"

cp -R "$ROOT/tests/packages/cycle-a" "$ROOT/tests/packages/cycle-b" "$TEMP_ROOT"
if "$ZINC" install "$TEMP_ROOT/cycle-a"; then
    echo 'zinc install wrote a lockfile for a cyclic graph' >&2
    exit 1
fi
if [ -e "$TEMP_ROOT/cycle-a/zinc.lock" ]; then
    echo 'zinc install wrote a lockfile after validation failed' >&2
    exit 1
fi

"$ZINC" init "$TEMP_ROOT/new-app" new-app
grep -F '/build/' "$TEMP_ROOT/new-app/.gitignore" >/dev/null
grep -F '/.zinc/' "$TEMP_ROOT/new-app/.gitignore" >/dev/null
"$ZINC" check "$TEMP_ROOT/new-app"
if "$ZINC" install --locked "$TEMP_ROOT/new-app" >"$TEMP_ROOT/missing-lock.log" 2>&1; then
    echo 'zinc install --locked accepted a project without a lockfile' >&2
    exit 1
fi
grep -F 'zinc.lock is required' "$TEMP_ROOT/missing-lock.log" >/dev/null
for PACKAGE_COMMAND in install build run; do
    if offline_zinc "$PACKAGE_COMMAND" "$TEMP_ROOT/new-app" --locked --offline >"$TEMP_ROOT/offline-missing-lock-$PACKAGE_COMMAND.log" 2>&1; then
        echo "zinc $PACKAGE_COMMAND --offline --locked accepted a missing lockfile" >&2
        exit 1
    fi
    grep -F 'zinc.lock is required' "$TEMP_ROOT/offline-missing-lock-$PACKAGE_COMMAND.log" >/dev/null
done
if [ -e "$TEMP_ROOT/new-app/zinc.lock" ] || [ -e "$TEMP_ROOT/new-app/build/new-app" ]; then
    echo 'an offline locked command wrote project outputs after a missing lockfile' >&2
    exit 1
fi
assert_no_offline_git

"$ZINC" add math --path ../dependency "$TEMP_ROOT/new-app"
"$ZINC" check "$TEMP_ROOT/new-app"
grep -F 'math = { path = "../dependency", version = "^0.2.0" }' "$TEMP_ROOT/new-app/zinc.toml" >/dev/null
cp "$TEMP_ROOT/new-app/zinc.toml" "$TEMP_ROOT/new-app/zinc.toml.before-duplicate"
if "$ZINC" add math --path ../dependency "$TEMP_ROOT/new-app"; then
    echo 'zinc add accepted a duplicate dependency' >&2
    exit 1
fi
cmp "$TEMP_ROOT/new-app/zinc.toml" "$TEMP_ROOT/new-app/zinc.toml.before-duplicate"
"$ZINC" remove math "$TEMP_ROOT/new-app"
if grep -F 'math = ' "$TEMP_ROOT/new-app/zinc.toml" >/dev/null; then
    echo 'zinc remove left the dependency in zinc.toml' >&2
    exit 1
fi
"$ZINC" check "$TEMP_ROOT/new-app"
cp "$TEMP_ROOT/new-app/zinc.toml" "$TEMP_ROOT/new-app/zinc.toml.before-missing-remove"
if "$ZINC" remove math "$TEMP_ROOT/new-app"; then
    echo 'zinc remove accepted a missing dependency' >&2
    exit 1
fi
cmp "$TEMP_ROOT/new-app/zinc.toml" "$TEMP_ROOT/new-app/zinc.toml.before-missing-remove"

if "$ZINC" init "$TEMP_ROOT/new-app" new-app; then
    echo 'zinc init overwrote an existing project' >&2
    exit 1
fi

mkdir "$TEMP_ROOT/default-name"
(cd "$TEMP_ROOT/default-name" && "$ZINC" init && "$ZINC" check)
mkdir "$TEMP_ROOT/preserved-ignore"
printf 'local-only.txt\n' > "$TEMP_ROOT/preserved-ignore/.gitignore"
"$ZINC" init "$TEMP_ROOT/preserved-ignore" preserved-ignore
test "$(cat "$TEMP_ROOT/preserved-ignore/.gitignore")" = 'local-only.txt'

LIB_DIR="$TEMP_ROOT/answer-lib"
"$ZINC" init --lib "$LIB_DIR" answer-lib
grep -F 'entry = "src/lib.zn"' "$LIB_DIR/zinc.toml" >/dev/null
grep -F 'kind = "library"' "$LIB_DIR/zinc.toml" >/dev/null
"$ZINC" check "$LIB_DIR"
if "$ZINC" build "$LIB_DIR" >"$TEMP_ROOT/build-library.log" 2>&1; then
    echo 'zinc build accepted a library package as an executable' >&2
    exit 1
fi
grep -F 'cannot build a library package directly' "$TEMP_ROOT/build-library.log" >/dev/null

LIBRARY_APP="$TEMP_ROOT/library-app"
"$ZINC" init "$LIBRARY_APP" library-app
printf "use 'answer-lib' as answer_lib\nfn main [] int [\n    if [answer_lib.answer [] ne 42] [ = 1 ]\n    = 0\n]\n" > "$LIBRARY_APP/src/main.zn"
"$ZINC" add answer-lib --path ../answer-lib "$LIBRARY_APP"
"$ZINC" build "$LIBRARY_APP" -o "$TEMP_ROOT/library-app-bin"
"$TEMP_ROOT/library-app-bin"

echo 'package init checks: passed'

GIT_HELPER_SOURCE="$TEMP_ROOT/git-helper-source"
mkdir -p "$GIT_HELPER_SOURCE"
cp -R "$ROOT/tests/packages/git-helper/." "$GIT_HELPER_SOURCE/"
git -C "$GIT_HELPER_SOURCE" init -q
git -C "$GIT_HELPER_SOURCE" config user.name 'Zinc package tests'
git -C "$GIT_HELPER_SOURCE" config user.email 'zinc-tests@example.invalid'
git -C "$GIT_HELPER_SOURCE" add zinc.toml src/main.zn
printf '*.zn filter=zinc-test\n' > "$GIT_HELPER_SOURCE/.gitattributes"
git -C "$GIT_HELPER_SOURCE" add .gitattributes
git -C "$GIT_HELPER_SOURCE" commit -qm 'fixture release'
git -C "$GIT_HELPER_SOURCE" tag v0.4.0

GIT_APP="$TEMP_ROOT/git-app"
cp -R "$ROOT/tests/packages/git-app" "$GIT_APP"
GIT_HELPER_URL="file://$GIT_HELPER_SOURCE"
GIT_ADD_APP="$TEMP_ROOT/git-add-app"
"$ZINC" init "$GIT_ADD_APP" git-add-app
"$ZINC" add git-helper --git "$GIT_HELPER_URL" --tag v0.4.0 "$GIT_ADD_APP"
grep -F 'git-helper = { git = "file://' "$GIT_ADD_APP/zinc.toml" >/dev/null
grep -F 'tag = "v0.4.0", version = "^0.4.0"' "$GIT_ADD_APP/zinc.toml" >/dev/null
"$ZINC" install "$GIT_ADD_APP"
"$ZINC" check "$GIT_ADD_APP"
cp "$GIT_ADD_APP/zinc.toml" "$GIT_ADD_APP/zinc.toml.before-duplicate"
if "$ZINC" add git-helper --git "$GIT_HELPER_URL" --tag v0.4.0 "$GIT_ADD_APP"; then
    echo 'zinc add accepted a duplicate Git dependency' >&2
    exit 1
fi
cmp "$GIT_ADD_APP/zinc.toml" "$GIT_ADD_APP/zinc.toml.before-duplicate"
"$ZINC" remove git-helper "$GIT_ADD_APP"
if grep -F 'git-helper = ' "$GIT_ADD_APP/zinc.toml" >/dev/null; then
    echo 'zinc remove left the Git dependency in zinc.toml' >&2
    exit 1
fi
"$ZINC" check "$GIT_ADD_APP"
BAD_GIT_APP="$TEMP_ROOT/bad-git-url-app"
cp -R "$ROOT/tests/packages/git-app" "$BAD_GIT_APP"
sed 's|__GIT_HELPER_URL__|ext::unexpected-command|' \
    "$ROOT/tests/packages/git-app/zinc.toml" > "$BAD_GIT_APP/zinc.toml"
if "$ZINC" install "$BAD_GIT_APP" >"$TEMP_ROOT/bad-git-url.log" 2>&1; then
    echo 'zinc install accepted a custom Git remote-helper URL' >&2
    exit 1
fi
grep -F 'unsupported Git URL' "$TEMP_ROOT/bad-git-url.log" >/dev/null
sed "s|__GIT_HELPER_URL__|$GIT_HELPER_URL|g" \
    "$ROOT/tests/packages/git-app/zinc.toml" > "$GIT_APP/zinc.toml"
if "$ZINC" check "$GIT_APP"; then
    echo 'zinc check accepted a git dependency before install' >&2
    exit 1
fi
GIT_HOOKS="$TEMP_ROOT/git-hooks"
GIT_HOOK_MARKER="$TEMP_ROOT/git-hook-ran"
GIT_FILTER_MARKER="$TEMP_ROOT/git-filter-ran"
mkdir -p "$GIT_HOOKS"
printf '#!/bin/sh\nprintf ran > "$ZINC_TEST_GIT_HOOK_MARKER"\n' > "$GIT_HOOKS/post-checkout"
chmod +x "$GIT_HOOKS/post-checkout"
printf '[core]\nhooksPath = %s\n[filter "zinc-test"]\nsmudge = printf ran > %s\nrequired = true\n' \
    "$GIT_HOOKS" "$GIT_FILTER_MARKER" > "$TEMP_ROOT/gitconfig"
GIT_CONFIG_GLOBAL="$TEMP_ROOT/gitconfig" \
    ZINC_TEST_GIT_HOOK_MARKER="$GIT_HOOK_MARKER" \
    "$ZINC" install "$GIT_APP"
if [ -e "$GIT_HOOK_MARKER" ]; then
    echo 'zinc install executed a user-configured Git checkout hook' >&2
    exit 1
fi
if [ -e "$GIT_FILTER_MARKER" ]; then
    echo 'zinc install executed a user-configured Git smudge filter' >&2
    exit 1
fi
echo 'Git dependency checkout hooks and filters: blocked'
grep -F 'git = "' "$GIT_APP/zinc.lock" >/dev/null
grep -F 'tag = "v0.4.0"' "$GIT_APP/zinc.lock" >/dev/null
grep -E 'revision = "[0-9a-f]{40}"' "$GIT_APP/zinc.lock" >/dev/null
LOCKED_REVISION=$(sed -n 's/^revision = "\([0-9a-f]*\)"$/\1/p' "$GIT_APP/zinc.lock")
cp "$GIT_APP/zinc.lock" "$TEMP_ROOT/git-app.lock"
sed 's/^revision = .*/revision = "--upload-pack=unexpected"/' \
    "$GIT_APP/zinc.lock" > "$TEMP_ROOT/git-app.bad-lock"
cp "$TEMP_ROOT/git-app.bad-lock" "$GIT_APP/zinc.lock"
if "$ZINC" install "$GIT_APP" >"$TEMP_ROOT/git-app.bad-lock.log" 2>&1; then
    echo 'zinc install accepted a non-hex Git revision from zinc.lock' >&2
    exit 1
fi
grep -F 'lockfile has an invalid Git revision' "$TEMP_ROOT/git-app.bad-lock.log" >/dev/null
cp "$TEMP_ROOT/git-app.lock" "$GIT_APP/zinc.lock"
sed -i 's/= 42/= 43/' "$GIT_HELPER_SOURCE/src/main.zn"
git -C "$GIT_HELPER_SOURCE" add src/main.zn
git -C "$GIT_HELPER_SOURCE" commit -qm 'move fixture tag'
git -C "$GIT_HELPER_SOURCE" tag -f v0.4.0 >/dev/null
rm -rf "$GIT_APP/.zinc"
"$ZINC" install "$GIT_APP"
REINSTALLED_REVISION=$(sed -n 's/^revision = "\([0-9a-f]*\)"$/\1/p' "$GIT_APP/zinc.lock")
if [ "$LOCKED_REVISION" != "$REINSTALLED_REVISION" ]; then
    echo 'zinc install did not preserve the locked Git commit after a tag moved' >&2
    exit 1
fi
GIT_APP_EXE="$TEMP_ROOT/git-app-bin"
"$ZINC" build "$GIT_APP" -o "$GIT_APP_EXE"
"$GIT_APP_EXE"
echo 'tagged Git package install/build: passed'

cp "$GIT_APP/zinc.lock" "$TEMP_ROOT/offline-git.lock"
GIT_CACHED_PACKAGE="$GIT_APP/.zinc/packages/git-helper-0.4.0"
cp "$GIT_CACHED_PACKAGE.zinc-source" "$TEMP_ROOT/offline-git.source"
offline_zinc install --offline "$GIT_APP"
offline_zinc install "$GIT_APP" --offline --locked
offline_zinc check --offline --locked "$GIT_APP"
offline_zinc build "$GIT_APP" --offline -o "$TEMP_ROOT/offline-git-unlocked-bin"
"$TEMP_ROOT/offline-git-unlocked-bin"
offline_zinc build --locked "$GIT_APP" --offline -o "$TEMP_ROOT/offline-git-bin"
"$TEMP_ROOT/offline-git-bin"
offline_zinc run --offline "$GIT_APP" --locked --timeout 10
cmp "$GIT_APP/zinc.lock" "$TEMP_ROOT/offline-git.lock"
cmp "$GIT_CACHED_PACKAGE.zinc-source" "$TEMP_ROOT/offline-git.source"
assert_no_offline_git

cp "$GIT_CACHED_PACKAGE/zinc.toml" "$TEMP_ROOT/offline-git-manifest"
sed -i 's/version = "0.4.0"/version = "0.4.1"/' "$GIT_CACHED_PACKAGE/zinc.toml"
for PACKAGE_COMMAND in install build run; do
    if offline_zinc "$PACKAGE_COMMAND" --locked "$GIT_APP" --offline >"$TEMP_ROOT/offline-git-changed-$PACKAGE_COMMAND.log" 2>&1; then
        echo "zinc $PACKAGE_COMMAND --offline --locked accepted a changed cached dependency" >&2
        exit 1
    fi
    grep -F 'zinc.lock does not match' "$TEMP_ROOT/offline-git-changed-$PACKAGE_COMMAND.log" >/dev/null
    cmp "$GIT_APP/zinc.lock" "$TEMP_ROOT/offline-git.lock"
done
cp "$TEMP_ROOT/offline-git-manifest" "$GIT_CACHED_PACKAGE/zinc.toml"
assert_no_offline_git

mv "$GIT_APP/.zinc" "$GIT_APP/.zinc-saved"
if offline_zinc install --offline "$GIT_APP" >"$TEMP_ROOT/offline-git-missing.log" 2>&1; then
    echo 'zinc install --offline accepted a missing cached Git dependency' >&2
    exit 1
fi
grep -F 'is not installed' "$TEMP_ROOT/offline-git-missing.log" >/dev/null
for PACKAGE_COMMAND in install check build run; do
    if offline_zinc "$PACKAGE_COMMAND" "$GIT_APP" --offline --locked >"$TEMP_ROOT/offline-git-missing-$PACKAGE_COMMAND.log" 2>&1; then
        echo "zinc $PACKAGE_COMMAND --offline --locked accepted a missing cached dependency" >&2
        exit 1
    fi
    grep -F 'is not installed' "$TEMP_ROOT/offline-git-missing-$PACKAGE_COMMAND.log" >/dev/null
    cmp "$GIT_APP/zinc.lock" "$TEMP_ROOT/offline-git.lock"
done
if [ -e "$GIT_APP/.zinc" ]; then
    echo 'an offline package command recreated the missing cache' >&2
    exit 1
fi
mv "$GIT_APP/.zinc-saved" "$GIT_APP/.zinc"
assert_no_offline_git
echo 'offline local and Git dependency install/check/build/run: passed'
