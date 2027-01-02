#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BUILD=${BUILD:-"$ROOT/build/native-backend"}
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}

mkdir -p "$BUILD"
PROBE_LL="$BUILD/native-elf-probe.ll"
PROBE="$BUILD/native-elf-probe"
OUTPUT="$BUILD/return-42"
COMPILER_OUTPUT="$BUILD/compiler-return-42"
ADD_OUTPUT="$BUILD/compiler-local-add"
SUB_MUL_OUTPUT="$BUILD/compiler-local-sub-mul"
CONTROL_FLOW_OUTPUT="$BUILD/compiler-control-flow"
FUNCTION_CALL_OUTPUT="$BUILD/compiler-function-call"
LARGE_MODULE_OUTPUT="$BUILD/compiler-large-module"
POINTER_CALL_OUTPUT="$BUILD/compiler-pointer-call"
RECURSION_OUTPUT="$BUILD/compiler-recursion"
ALLOC_FREE_OUTPUT="$BUILD/compiler-alloc-free"
POINTER_MEMORY_OUTPUT="$BUILD/compiler-pointer-memory"
STRING_LITERAL_OUTPUT="$BUILD/compiler-string-literal"
GLOBAL_INT_OUTPUT="$BUILD/compiler-global-int"
GLOBAL_POINTER_OUTPUT="$BUILD/compiler-global-pointer"

"$ZINCC" "$ROOT/tools/native_elf_probe.zn" "$PROBE_LL"
"$CLANG" -Wno-override-module -O2 \
    "$PROBE_LL" \
    "$ROOT/runtime/zinc_runtime.ll" \
    "$ROOT/runtime/zinc_bytes.ll" \
    "$ROOT/runtime/zinc_fs.ll" \
    "$ROOT/runtime/zinc_fs_posix.ll" \
    "$ROOT/runtime/zinc_path.ll" \
    "$ROOT/runtime/zinc_process_posix.ll" \
    -o "$PROBE"

"$PROBE" "$OUTPUT"
chmod +x "$OUTPUT"

if "$OUTPUT"; then
    echo 'native ELF return-42 probe unexpectedly exited successfully' >&2
    exit 1
else
    status=$?
fi

if [ "$status" -ne 42 ]; then
    echo "native ELF return-42 probe exited $status, expected 42" >&2
    exit 1
fi

readelf -h "$OUTPUT" | grep -q 'Class:.*ELF64'
readelf -h "$OUTPUT" | grep -q 'Machine:.*Advanced Micro Devices X86-64'
readelf -l "$OUTPUT" | grep -q 'LOAD'

ZINC_BACKEND=native "$ZINCC" "$ROOT/tests/core/native_return_42.zn" "$COMPILER_OUTPUT"
if "$COMPILER_OUTPUT"; then
    echo 'native compiler return-42 program unexpectedly exited successfully' >&2
    exit 1
else
    status=$?
fi
if [ "$status" -ne 42 ]; then
    echo "native compiler return-42 program exited $status, expected 42" >&2
    exit 1
fi

for fixture in \
    "$ROOT/tests/core/native_local_add.zn:$ADD_OUTPUT" \
    "$ROOT/tests/core/native_local_sub_mul.zn:$SUB_MUL_OUTPUT" \
    "$ROOT/tests/core/native_control_flow.zn:$CONTROL_FLOW_OUTPUT" \
    "$ROOT/tests/core/native_function_call.zn:$FUNCTION_CALL_OUTPUT" \
    "$ROOT/tests/core/native_large_module.zn:$LARGE_MODULE_OUTPUT" \
    "$ROOT/tests/core/native_pointer_call.zn:$POINTER_CALL_OUTPUT" \
    "$ROOT/tests/core/native_recursion.zn:$RECURSION_OUTPUT" \
    "$ROOT/tests/core/native_alloc_free.zn:$ALLOC_FREE_OUTPUT" \
    "$ROOT/tests/core/native_pointer_memory.zn:$POINTER_MEMORY_OUTPUT" \
    "$ROOT/tests/core/native_string_literal.zn:$STRING_LITERAL_OUTPUT" \
    "$ROOT/tests/core/native_global_int.zn:$GLOBAL_INT_OUTPUT" \
    "$ROOT/tests/core/native_global_pointer.zn:$GLOBAL_POINTER_OUTPUT" \
    "$ROOT/tests/core/native_string_runtime.zn:$BUILD/compiler-string-runtime" \
    "$ROOT/tests/core/native_string_slice.zn:$BUILD/compiler-string-slice" \
    "$ROOT/tests/core/native_string_dynamic_slice.zn:$BUILD/compiler-string-dynamic-slice" \
    "$ROOT/tests/core/native_bytes_basic.zn:$BUILD/compiler-bytes-basic" \
    "$ROOT/tests/core/native_bytes_conversion.zn:$BUILD/compiler-bytes-conversion" \
    "$ROOT/tests/core/native_fs_write_bytes.zn:$BUILD/compiler-fs-write-bytes" \
    "$ROOT/tests/core/native_string_concat.zn:$BUILD/compiler-string-concat"
do
    source_file=${fixture%%:*}
    executable=${fixture#*:}
    ZINC_BACKEND=native "$ZINCC" "$source_file" "$executable"
    if [ "$source_file" = "$ROOT/tests/core/native_fs_write_bytes.zn" ]; then
        mkdir -p "$ROOT/build/native-backend/native-fs-empty-dir"
        status=0
        (cd "$ROOT" && "$executable") || status=$?
    elif "$executable"; then
        status=0
    else
        status=$?
    fi
    if [ "$status" -eq 0 ]; then
        echo "native arithmetic program unexpectedly exited successfully: $source_file" >&2
        exit 1
    fi
    if [ "$status" -ne 42 ]; then
        echo "native arithmetic program exited $status, expected 42: $source_file" >&2
        exit 1
    fi
done

fs_bytes_output=$(od -An -t u1 "$ROOT/build/native-backend/native-fs-bytes.bin" | tr -s ' ' | sed 's/^ //; s/ $//')
if [ "$fs_bytes_output" != '65 0 66 255' ]; then
    echo 'native fs.write_bytes output did not match the binary fixture' >&2
    exit 1
fi
if [ "$(wc -c < "$ROOT/build/native-backend/native-fs-empty.bin")" -ne 0 ]; then
    echo 'native fs.write_bytes did not create an empty file for zero-length bytes' >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_fs_write_bytes.zn" "$BUILD/fs-write-bytes.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/fs-write-bytes.ll" \
    "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" \
    "$ROOT/runtime/zinc_fs.ll" -o "$BUILD/fs-write-bytes-llvm"
status=0
mkdir -p "$ROOT/build/native-backend/native-fs-empty-dir"
(cd "$ROOT" && "$BUILD/fs-write-bytes-llvm") || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM fs.write_bytes exited $status, expected 42" >&2
    exit 1
fi
fs_bytes_output=$(od -An -t u1 "$ROOT/build/native-backend/native-fs-bytes.bin" | tr -s ' ' | sed 's/^ //; s/ $//')
if [ "$fs_bytes_output" != '65 0 66 255' ]; then
    echo 'LLVM fs.write_bytes output did not match the binary fixture' >&2
    exit 1
fi
if [ "$(wc -c < "$ROOT/build/native-backend/native-fs-empty.bin")" -ne 0 ]; then
    echo 'LLVM fs.write_bytes did not create an empty file for zero-length bytes' >&2
    exit 1
fi

ZINC_BACKEND=native "$ZINCC" "$ROOT/tests/core/native_print.zn" "$BUILD/compiler-native-print"
status=0
native_print_output=$("$BUILD/compiler-native-print") || status=$?
if [ "$status" -ne 42 ] || [ "$native_print_output" != 'native output' ]; then
    echo "native print exited $status with output '$native_print_output', expected 42 and 'native output'" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_string_runtime.zn" "$BUILD/string-runtime.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/string-runtime.ll" \
    "$ROOT/runtime/zinc_runtime.ll" -o "$BUILD/string-runtime-llvm"
status=0
"$BUILD/string-runtime-llvm" || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM string runtime exited $status, expected 42" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_string_slice.zn" "$BUILD/string-slice.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/string-slice.ll" \
    "$ROOT/runtime/zinc_runtime.ll" -o "$BUILD/string-slice-llvm"
status=0
"$BUILD/string-slice-llvm" || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM string slice exited $status, expected 42" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_string_dynamic_slice.zn" "$BUILD/string-dynamic-slice.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/string-dynamic-slice.ll" \
    "$ROOT/runtime/zinc_runtime.ll" -o "$BUILD/string-dynamic-slice-llvm"
status=0
"$BUILD/string-dynamic-slice-llvm" || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM dynamic string slice exited $status, expected 42" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_string_concat.zn" "$BUILD/string-concat.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/string-concat.ll" \
    "$ROOT/runtime/zinc_runtime.ll" -o "$BUILD/string-concat-llvm"
status=0
"$BUILD/string-concat-llvm" || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM string concat exited $status, expected 42" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_bytes_basic.zn" "$BUILD/bytes-basic.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/bytes-basic.ll" \
    "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" \
    -o "$BUILD/bytes-basic-llvm"
status=0
"$BUILD/bytes-basic-llvm" || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM basic bytes runtime exited $status, expected 42" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_bytes_conversion.zn" "$BUILD/bytes-conversion.ll"
"$CLANG" -Wno-override-module -O2 "$BUILD/bytes-conversion.ll" \
    "$ROOT/runtime/zinc_runtime.ll" "$ROOT/runtime/zinc_bytes.ll" \
    -o "$BUILD/bytes-conversion-llvm"
status=0
"$BUILD/bytes-conversion-llvm" || status=$?
if [ "$status" -ne 42 ]; then
    echo "LLVM bytes conversions/equality exited $status, expected 42" >&2
    exit 1
fi

"$ZINCC" "$ROOT/tests/core/native_alloc_failure.zn" "$BUILD/alloc-failure.ll"
# Keep malloc observable: LLVM -O2 can remove this malloc/free pair and fold
# the failure check, which would no longer exercise the process memory limit.
"$CLANG" -Wno-override-module -O0 "$BUILD/alloc-failure.ll" -o "$BUILD/alloc-failure-llvm"
ZINC_BACKEND=native "$ZINCC" "$ROOT/tests/core/native_alloc_failure.zn" "$BUILD/alloc-failure-native"
for executable in "$BUILD/alloc-failure-native" "$BUILD/alloc-failure-llvm"; do
    status=0
    (ulimit -v 65536; "$executable") || status=$?
    if [ "$status" -ne 42 ]; then
        echo "allocation failure handling exited $status, expected 42: $executable" >&2
        exit 1
    fi
done

printf '%s\n' 'Native x86-64 ELF, memory and string compiler paths: passed'
