#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BUILD=${BUILD:-"$ROOT/build/native-llvm-differential"}
ZINCC=${ZINCC:-"$ROOT/bin/zincc"}
CLANG=${CLANG:-clang}

mkdir -p "$BUILD"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/zinc-differential.XXXXXX")
trap 'rm -rf "$scratch"' EXIT HUP INT TERM
{
    printf 'Zinc\n\n'
    awk 'BEGIN { for (i = 0; i < 4095; i++) printf "a" }'
    printf 'Z\nlast'
} > "$scratch/input"
export ZINC_NATIVE_SAMPLE=one=two ZINC_NATIVE_SAMPLE_EMPTY=''
unset ZINC_NATIVE_SAMPLE_MISSING

passed=0
for name in \
    native_return_42 \
    native_local_add \
    native_local_sub_mul \
    native_control_flow \
    logic_order \
    native_function_call \
    native_large_module \
    native_pointer_call \
    native_recursion \
    native_pointer_memory \
    native_string_literal \
    native_global_int \
    native_global_pointer \
    native_string_runtime \
    native_string_slice \
    native_string_dynamic_slice \
    native_string_scan \
    native_mem2reg_calls \
    native_string_concat \
    native_bytes_basic \
    native_bytes_conversion \
    native_print \
    native_values \
    native_numeric_text \
    native_register_chain \
    native_payload_inference \
    native_enum_generic \
    native_match_alternatives \
    negative_else_if \
    native_immediates \
    native_process_io \
    bytes_alias_reassign \
    bytes_if_join_live \
    core_values \
    module_same_struct_names \
    module_entry_names \
    module_qualified_global_field \
    memory_copies \
    memory_realloc \
    loop_stack \
    print_expression \
    allocation_size \
    selfhost_arrays \
    selfhost_memory \
    selfhost_structs \
    selfhost_operators
do
    source="$ROOT/tests/core/$name.zn"
    expected=0
    set --
    case "$name" in
        selfhost_*) source="$ROOT/tests/$name.zn" ;;
        allocation_size) source="$ROOT/tests/core/llvm/$name.zn" ;;
        native_process_io) expected=42; set -- "$scratch/files" 'two words' ;;
        native_*) expected=42 ;;
    esac
    native_bin="$BUILD/$name-native"
    llvm_ir="$BUILD/$name.ll"
    llvm_bin="$BUILD/$name-llvm"
    native_stdout="$BUILD/$name-native.stdout"
    llvm_stdout="$BUILD/$name-llvm.stdout"
    native_stderr="$BUILD/$name-native.stderr"
    llvm_stderr="$BUILD/$name-llvm.stderr"

    ZINC_BACKEND=${NATIVE_BACKEND:-native} "$ZINCC" "$source" "$native_bin"
    ZINC_BACKEND=llvm "$ZINCC" "$source" "$llvm_ir"
    "$CLANG" -Wno-override-module -O2 "$llvm_ir" \
        "$ROOT/runtime/zinc_runtime.ll" \
        "$ROOT/runtime/zinc_bytes.ll" \
        "$ROOT/runtime/zinc_fs.ll" \
        "$ROOT/runtime/zinc_fs_posix.ll" \
        "$ROOT/runtime/zinc_path.ll" \
        "$ROOT/runtime/zinc_process_posix.ll" \
        -o "$llvm_bin"

    set +e
    timeout 10 "$native_bin" "$@" <"$scratch/input" >"$native_stdout" 2>"$native_stderr"
    native_status=$?
    timeout 10 "$llvm_bin" "$@" <"$scratch/input" >"$llvm_stdout" 2>"$llvm_stderr"
    llvm_status=$?
    set -e

    if [ "$native_status" -ne "$expected" ] || [ "$llvm_status" -ne "$expected" ]; then
        echo "$name: native exit $native_status, LLVM exit $llvm_status, expected $expected" >&2
        exit 1
    fi
    if ! cmp -s "$native_stdout" "$llvm_stdout"; then
        echo "$name: native stdout differs from LLVM stdout" >&2
        diff -u "$llvm_stdout" "$native_stdout" >&2 || true
        exit 1
    fi
    if ! cmp -s "$native_stderr" "$llvm_stderr"; then
        echo "$name: native stderr differs from LLVM stderr" >&2
        diff -u "$llvm_stderr" "$native_stderr" >&2 || true
        exit 1
    fi
    passed=$((passed + 1))
done

echo "Native/LLVM differential checks: passed ($passed programs)"
