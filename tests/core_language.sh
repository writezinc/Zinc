#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT="$ROOT/build/core-language"
mkdir -p "$OUT"

run_native() {
    source_file=$1
    output_name=$2
    exe="$OUT/$output_name"
    rm -f "$exe"
    "$ROOT/bin/zinc" "$source_file" -o "$exe"
    "$exe"
}

check_compile_error() {
    source_file=$1
    name=$2
    expected=$3
    log="$OUT/$name.log"
    ir="$OUT/$name.ll"
    rm -f "$log" "$ir"

    if "$ROOT/bin/zincc" "$source_file" "$ir" >"$log" 2>&1; then
        echo "expected compiler failure for $source_file" >&2
        cat "$log" >&2
        exit 1
    fi
    if ! grep -F "$expected" "$log" >/dev/null; then
        echo "missing diagnostic '$expected' for $source_file" >&2
        cat "$log" >&2
        exit 1
    fi
    if [ -e "$ir" ]; then
        echo "compiler wrote LLVM IR for invalid source: $source_file" >&2
        exit 1
    fi
}

check_compile_error "$ROOT/tests/core/bad_generic_inference.zn" generic-inference 'no matching generic specialization: pair'
check_compile_error "$ROOT/tests/core/bad_generic_ambiguous.zn" generic-ambiguous 'ambiguous generic call'
check_compile_error "$ROOT/tests/core/bad_payload_scope.zn" payload-scope 'unknown variable or function: n'
check_compile_error "$ROOT/tests/core/bad_payload_missing.zn" payload-missing 'enum variant requires a payload'
check_compile_error "$ROOT/tests/core/bad_payload_binding.zn" payload-binding 'enum variant has no payload'
check_compile_error "$ROOT/tests/core/bad_enum_duplicate.zn" enum-duplicate 'duplicate enum member: Mode.Ready'
check_compile_error "$ROOT/tests/core/bad_enum_member.zn" enum-member 'unknown enum member: Mode.Missing'
check_compile_error "$ROOT/tests/core/bad_minus.zn" minus 'use sub to subtract, as in a sub b'
check_compile_error "$ROOT/tests/core/bad_minus_type.zn" minus-type 'a minus sign does not support str'
check_compile_error "$ROOT/tests/core/bad_generic_duplicate.zn" generic-duplicate 'duplicate specialization: int'

run_native "$ROOT/tests/core/core_values.zn" core-values
run_native "$ROOT/tests/core/int_str.zn" int-str
run_native "$ROOT/tests/core/unreachable_statements.zn" unreachable-statements
run_native "$ROOT/tests/core/temp_blocks.zn" temp-blocks
# The same program with ordinary memory and with automatic temp blocks.
(export ZINC_AUTO_TEMP=0; run_native "$ROOT/tests/core/auto_temp.zn" auto-temp-off)
run_native "$ROOT/tests/core/auto_temp.zn" auto-temp-on
ZINC_AUTO_TEMP=0 "$ROOT/bin/zincc" "$ROOT/tests/core/auto_temp.zn" "$OUT/auto-temp-off.ll" >/dev/null
"$ROOT/bin/zincc" "$ROOT/tests/core/auto_temp.zn" "$OUT/auto-temp-on.ll" >/dev/null
[ "$(grep -c 'call i32 @zinc_temp_begin' "$OUT/auto-temp-off.ll")" -eq 0 ]
[ "$(grep -c 'call i32 @zinc_temp_begin' "$OUT/auto-temp-on.ll")" -gt 5 ]

# A build through clang skips Zinc's optimizer; zincc on its own does not.
"$ROOT/bin/zincc" "$ROOT/tests/core/temp_blocks.zn" "$OUT/optimized.ll" >/dev/null
"$ROOT/bin/zincc" --for-clang "$ROOT/tests/core/temp_blocks.zn" "$OUT/for-clang.ll" >/dev/null
[ "$(grep -c ' = alloca ' "$OUT/for-clang.ll")" -gt "$(grep -c ' = alloca ' "$OUT/optimized.ll")" ]
# There, int.str may be inlined inside a loop only.
printf "fn main [] int [\n    int i = 0\n    while [i lt 3] [\n        int j = 0\n        while [j lt 2] [\n            j = j add 1\n        ]\n        io.print int.str j\n        i = i add 1\n    ]\n    io.print int.str i\n    = 0\n]\n" >"$OUT/sites.zn"
"$ROOT/bin/zincc" --for-clang "$OUT/sites.zn" "$OUT/sites.ll" >/dev/null
[ "$(grep -c '@zinc_int_str(.*) noinline' "$OUT/sites.ll")" -eq 1 ]
[ "$(grep -c 'call ptr @zinc_int_str(' "$OUT/sites.ll")" -eq 2 ]
"$ROOT/bin/zincc" "$ROOT/tests/core/warn_self_call.zn" \
    "$OUT/warn-self-call.ll" >"$OUT/warn-self-call.log"
# Both calls in fib, and nothing in the two correct functions.
[ "$(grep -c 'calls itself with the same arguments' "$OUT/warn-self-call.log")" -eq 2 ]
grep -F 'as in [n sub ...]' "$OUT/warn-self-call.log" >/dev/null
run_native "$ROOT/tests/core/negative_else_if.zn" negative-else-if
run_native "$ROOT/tests/core/struct_after_use.zn" struct-after-use
run_native "$ROOT/tests/core/module_main.zn" module-main
check_compile_error "$ROOT/tests/core/bad_string_interpolation.zn" string-interpolation 'cannot put a value of type Point in a string'
"$ROOT/bin/zinc" "$ROOT/tests/core/string_interpolation.zn" -o "$OUT/string-interpolation"
"$OUT/string-interpolation" | cmp - "$ROOT/tests/core/string_interpolation.expected"
"$ROOT/bin/zinc" "$ROOT/tests/core/string_interpolation.zn" --backend native -o "$OUT/string-interpolation-native"
"$OUT/string-interpolation-native" | cmp - "$ROOT/tests/core/string_interpolation.expected"
run_native "$ROOT/tests/core/module_import_path_forms.zn" module-import-path-forms
run_native "$ROOT/tests/core/module_same_function_names.zn" module-same-function-names
run_native "$ROOT/tests/core/module_same_struct_names.zn" module-same-struct-names
run_native "$ROOT/tests/core/module_entry_names.zn" module-entry-names
run_native "$ROOT/tests/core/module_same_struct_facade.zn" module-same-struct-facade
run_native "$ROOT/tests/core/module_bracket_comment.zn" module-bracket-comment
run_native "$ROOT/tests/core/print_expression.zn" print-expression >"$OUT/print-expression.log"
printf 'zinc\n42\n43\n1\nhi zinc\nzinc!\nliteral 42\n' | cmp - "$OUT/print-expression.log"
run_native "$ROOT/tests/core/module_same_global_names.zn" module-same-global-names
run_native "$ROOT/tests/core/module_qualified_global_field.zn" module-qualified-global-field
run_native "$ROOT/tests/core/module_public_global_unqualified.zn" module-public-global-unqualified
run_native "$ROOT/tests/core/module_public_struct_field.zn" module-public-struct-field
run_native "$ROOT/tests/core/module_selective_import.zn" module-selective-import
run_native "$ROOT/tests/core/module_selective_alias.zn" module-selective-alias
run_native "$ROOT/tests/core/module_alias_all_exports.zn" module-alias-all-exports
run_native "$ROOT/tests/core/module_public_use.zn" module-public-use
run_native "$ROOT/tests/core/module_long_words.zn" module-long-words
run_native "$ROOT/tests/core/module_public_use_renamed.zn" module-public-use-renamed
run_native "$ROOT/tests/core/module_public_use_renamed_unqualified.zn" module-public-use-renamed-unqualified
run_native "$ROOT/tests/core/module_selective_renamed.zn" module-selective-renamed
run_native "$ROOT/tests/core/module_selective_renamed_signature.zn" module-selective-renamed-signature
run_native "$ROOT/tests/core/module_selective_legacy_signature.zn" module-selective-legacy-signature
run_native "$ROOT/tests/core/module_selective_renamed_qualified.zn" module-selective-renamed-qualified
run_native "$ROOT/tests/core/module_public_use_private_function_shadow.zn" module-public-use-private-function-shadow
run_native "$ROOT/tests/core/module_public_use_private_shadow.zn" module-public-use-private-shadow
run_native "$ROOT/tests/core/module_alias_split_imports.zn" module-alias-split-imports
run_native "$ROOT/tests/core/module_public_use_renamed_chain.zn" module-public-use-renamed-chain
run_native "$ROOT/tests/core/module_public_use_unqualified.zn" module-public-use-unqualified
run_native "$ROOT/tests/core/module_legacy_struct_field.zn" module-legacy-struct-field
run_native "$ROOT/tests/core/fs_copy.zn" fs-copy

relative_exe="$OUT/module-relative-parent"
rm -f "$relative_exe"
(
    cd "$ROOT/tests/core/relative/deep"
    "$ROOT/bin/zinc" entry.zn -o "$relative_exe"
)
"$relative_exe"

# Without -o the program goes into the folder zinc is run from.
here="$OUT/default-output"
rm -rf "$here"
mkdir -p "$here"
(
    cd "$here"
    "$ROOT/bin/zinc" "$ROOT/tests/core/relative/deep/entry.zn"
    ./entry
    cp "$ROOT/tests/core/fs_copy.zn" no-extension
    if "$ROOT/bin/zinc" no-extension 2>error.log; then
        echo 'expected an error: the output is the source' >&2
        exit 1
    fi
    grep -F 'would replace its source' error.log >/dev/null
    cmp no-extension "$ROOT/tests/core/fs_copy.zn"
)

run_native "$ROOT/tests/core/memory_copies.zn" memory-copies
run_native "$ROOT/tests/core/memory_realloc.zn" memory-realloc
ZINC_BACKEND=llvm run_native "$ROOT/tests/core/llvm/allocation_size.zn" memory-allocation-size
check_compile_error \
    "$ROOT/tests/core/bad_realloc_freed.zn" \
    bad-realloc-freed \
    'cannot reallocate a freed allocation'
check_compile_error \
    "$ROOT/tests/core/bad_realloc_bytes_view.zn" \
    bad-realloc-bytes-view \
    'cannot reallocate bytes.ptr data; allocate a new bytes buffer instead'
run_native "$ROOT/tests/core/ffi/bytes_view.zn" bytes-ffi-view
check_compile_error \
    "$ROOT/tests/core/ffi/bad_freed_bytes_view.zn" \
    bad-freed-bytes-ffi-view \
    'cannot pass bytes.ptr data to an extern function after its buffer was freed'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_view_char_index.zn" \
    bad-bytes-view-char-index \
    'cannot index packed bytes.ptr data as char; use bytes.at or bytes.set'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_view_access.zn" \
    bad-bytes-view-access \
    'cannot access bytes.ptr data after its buffer was freed'
run_native "$ROOT/tests/core/bytes_alias_reassign.zn" bytes-alias-reassign
run_native "$ROOT/tests/core/bytes_if_join_live.zn" bytes-if-join-live
run_native "$ROOT/tests/core/module_names.zn" module-names
"$ROOT/bin/zincc" "$ROOT/tests/core/warn_bytes_partial_free.zn" \
    "$OUT/warn-bytes-partial-free.ll" >"$OUT/warn-bytes-partial-free.log"
grep -F 'warning: ' "$OUT/warn-bytes-partial-free.log" | grep -F 'allocation may be freed before this access'
grep -F 'warning: ' "$OUT/warn-bytes-partial-free.log" | grep -F 'allocation may already be freed on another path'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_if_join_new_alias.zn" \
    bad-bytes-if-join-new-alias \
    'cannot access allocation after free'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_if_return_access.zn" \
    bad-bytes-if-return-access \
    'cannot access allocation after free'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_else_return_free.zn" \
    bad-bytes-else-return-free \
    'allocation is freed twice without reassignment'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_if_join_access.zn" \
    bad-bytes-if-join-access \
    'cannot access allocation after free'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_if_join_free.zn" \
    bad-bytes-if-join-free \
    'allocation is freed twice without reassignment'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_alias_free.zn" \
    bad-bytes-alias-free \
    'allocation is freed twice without reassignment'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_alias_access.zn" \
    bad-bytes-alias-access \
    'cannot access allocation after free'
check_compile_error \
    "$ROOT/tests/core/bad_ptr_use_after_free.zn" \
    bad-ptr-use-after-free \
    'cannot access allocation after free'
check_compile_error \
    "$ROOT/tests/core/bad_bytes_use_after_free.zn" \
    bad-bytes-use-after-free \
    'cannot access allocation after free'
check_compile_error \
    "$ROOT/tests/core/bad_double_free_ptr.zn" \
    bad-double-free-ptr \
    'allocation is freed twice without reassignment'
check_compile_error \
    "$ROOT/tests/core/bad_double_free_bytes.zn" \
    bad-double-free-bytes \
    'allocation is freed twice without reassignment'
"${CLANG:-clang}" -Wno-override-module "$ROOT/tests/core/bytes_concat_overflow.c" \
    "$ROOT/runtime/zinc_bytes.ll" "$ROOT/runtime/zinc_runtime.ll" \
    -o "$OUT/bytes-concat-overflow"
"$OUT/bytes-concat-overflow"
check_compile_error \
    "$ROOT/tests/core/bad_free_literal.zn" \
    bad-free-literal \
    'cannot free a string literal'
check_compile_error \
    "$ROOT/tests/core/bad_free_bytes_data.zn" \
    bad-free-bytes-data \
    'cannot free bytes.ptr data; free the bytes buffer instead'

check_compile_error \
    "$ROOT/tests/core/bad_array_length.zn" \
    bad-array-length \
    'array literal length does not match its fixed array type'
check_compile_error \
    "$ROOT/tests/core/bad_array_overflow.zn" \
    bad-array-overflow \
    'too many values in array literal'
check_compile_error \
    "$ROOT/tests/core/bad_cast.zn" \
    bad-cast \
    'invalid explicit cast: str as int'
check_compile_error \
    "$ROOT/tests/core/bad_implicit_pointer_cast.zn" \
    bad-implicit-pointer-cast \
    'type mismatch: expected ptr char, got ptr int'
check_compile_error \
    "$ROOT/tests/core/bad_pointer_compare.zn" \
    bad-pointer-compare \
    'operator eq does not support ptr int and ptr char'
check_compile_error \
    "$ROOT/tests/core/bad_zero_call.zn" \
    bad-zero-call \
    'zero-argument call requires []'
check_compile_error \
    "$ROOT/tests/core/bad_recursive_struct.zn" \
    bad-recursive-struct \
    'infinite by-value struct layout involving Loop'
check_compile_error \
    "$ROOT/tests/core/bad_struct_literal.zn" \
    bad-struct-literal \
    'not enough values in struct literal'
check_compile_error \
    "$ROOT/tests/core/bad_no_effect.zn" \
    bad-no-effect \
    'this statement does nothing'
check_compile_error \
    "$ROOT/tests/core/bad_missing_return.zn" \
    bad-missing-return \
    'this function can end without returning a value'
check_compile_error \
    "$ROOT/tests/core/bad_constant_index.zn" \
    bad-constant-index \
    'index 2 is out of range for an array of 2'
check_compile_error \
    "$ROOT/tests/core/bad_unknown_type.zn" \
    bad-unknown-type \
    'unknown type: Missing'
check_compile_error \
    "$ROOT/tests/core/modules/cycle_a.zn" \
    module-cycle \
    'cycle_a.zn -> '
check_compile_error \
    "$ROOT/tests/core/module_entry_function_hidden.zn" \
    module-entry-function-hidden \
    'unknown variable or function: only_in_entry'
check_compile_error \
    "$ROOT/tests/core/module_entry_type_hidden.zn" \
    module-entry-type-hidden \
    'unknown type: OnlyInEntry'
check_compile_error \
    "$ROOT/tests/core/module_missing.zn" \
    module-missing \
    'cannot read module:'
check_compile_error \
    "$ROOT/tests/core/module_bad_alias.zn" \
    module-bad-alias \
    'unknown function in module: math.bridged_value'
check_compile_error \
    "$ROOT/tests/core/module_private_alias.zn" \
    module-private-alias \
    'unknown function in module: math.private_value'
check_compile_error \
    "$ROOT/tests/core/module_private_unqualified.zn" \
    module-private-unqualified \
    'unknown variable or function: private_value'
check_compile_error \
    "$ROOT/tests/core/module_private_type_alias.zn" \
    module-private-type-alias \
    'unknown type in module: hidden.HiddenPoint'
check_compile_error \
    "$ROOT/tests/core/module_private_global_alias.zn" \
    module-private-global-alias \
    'unknown function in module: hidden.hidden_value'
check_compile_error \
    "$ROOT/tests/core/module_private_global_unqualified.zn" \
    module-private-global-unqualified \
    'unknown variable or function: hidden_value'
check_compile_error \
    "$ROOT/tests/core/module_duplicate_exports.zn" \
    module-duplicate-exports \
    'duplicate function:'
check_compile_error \
    "$ROOT/tests/core/module_private_struct_field.zn" \
    module-private-struct-field \
    'private struct field: secret'
check_compile_error \
    "$ROOT/tests/core/module_private_struct_literal.zn" \
    module-private-struct-literal \
    'cannot construct struct with private fields:'
check_compile_error \
    "$ROOT/tests/core/module_selective_private.zn" \
    module-selective-private \
    'private imported name: hidden'
check_compile_error \
    "$ROOT/tests/core/module_selective_private_kind.zn" \
    module-selective-private-kind \
    'unknown type: Shared'
check_compile_error \
    "$ROOT/tests/core/print_expression_struct.zn" \
    print-expression-struct \
    'io.print cannot print a value of type Point'
check_compile_error \
    "$ROOT/tests/core/module_selective_unknown.zn" \
    module-selective-unknown \
    'unknown imported name: missing'
check_compile_error \
    "$ROOT/tests/core/module_selective_empty.zn" \
    module-selective-empty \
    'invalid import clause; expected optional as alias and only [name, ...]'
check_compile_error \
    "$ROOT/tests/core/module_selective_unselected.zn" \
    module-selective-unselected \
    'unknown variable or function: subtract'
check_compile_error \
    "$ROOT/tests/core/module_selective_alias_hidden.zn" \
    module-selective-alias-hidden \
    'unknown function in module: math.subtract'
check_compile_error \
    "$ROOT/tests/core/module_public_use_private.zn" \
    module-public-use-private \
    'private imported name: hidden'
check_compile_error \
    "$ROOT/tests/core/module_ambiguous_unqualified.zn" \
    module-ambiguous-unqualified \
    'ambiguous imported function: imported_value'
check_compile_error \
    "$ROOT/tests/core/module_ambiguous_global.zn" \
    module-ambiguous-global \
    'ambiguous imported global: value'
check_compile_error \
    "$ROOT/tests/core/module_public_use_duplicate.zn" \
    module-public-use-duplicate \
    'duplicate facade function export: value'
check_compile_error \
    "$ROOT/tests/core/module_public_use_duplicate_type.zn" \
    module-public-use-duplicate-type \
    'duplicate facade type export: Shape'
check_compile_error \
    "$ROOT/tests/core/module_public_use_duplicate_global.zn" \
    module-public-use-duplicate-global \
    'duplicate facade global export: setting'
check_compile_error \
    "$ROOT/tests/core/module_alias_name_collision.zn" \
    module-alias-name-collision \
    'module alias name refers to multiple imports: sum'
check_compile_error \
    "$ROOT/tests/core/module_bad_main.zn" \
    module-imported-diagnostic \
    'type mismatch: expected int, got str'

if ! grep -F 'tests/core/modules/bad_type.zn:2:' "$OUT/module-imported-diagnostic.log" >/dev/null; then
    echo 'imported diagnostic did not preserve module path + local line' >&2
    cat "$OUT/module-imported-diagnostic.log" >&2
    exit 1
fi

# Powers of ten, ushr and &, the same in a default and a release build.
expected_port="1 2500 400 -4 2147483644 15 1073741822 21 7 12 2 2"
for mode in -O2 --release; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/port_features.zn" "$mode" -o "$OUT/port-features"
    actual_port=$("$OUT/port-features" | tr '\n' ' ' | sed 's/ $//')
    if [ "$actual_port" != "$expected_port" ]; then
        echo "port_features $mode printed: $actual_port" >&2
        exit 1
    fi
done

# The standard library: lists, maps and binary data, as generic modules.
for mode in -O2 --release; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/std_library.zn" "$mode" -o "$OUT/std-library"
    (cd "$OUT" && MALLOC_CHECK_=3 MALLOC_PERTURB_=165 ./std-library >std-library.out 2>&1) && exit 1
    diff -u "$ROOT/tests/core/std_library.out" "$OUT/std-library.out"
    "$ROOT/bin/zinc" "$ROOT/tests/core/std_nested.zn" "$mode" -o "$OUT/std-nested"
    "$OUT/std-nested" >"$OUT/std-nested.out"
    diff -u "$ROOT/tests/core/std_nested.out" "$OUT/std-nested.out"
done

# Threads, locks and channels; repeated, since an order can hide a mistake.
for mode in -O2 --release; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/std_threads.zn" "$mode" -o "$OUT/std-threads"
    for round in 1 2 3 4 5; do
        MALLOC_CHECK_=3 MALLOC_PERTURB_=165 "$OUT/std-threads" >"$OUT/std-threads.out"
        diff -u "$ROOT/tests/core/std_threads.out" "$OUT/std-threads.out"
    done
done

# Each file's `as` is its own, and an ambiguous name says where it comes from.
"$ROOT/bin/zinc" "$ROOT/tests/core/module_scope.zn" -o "$OUT/module-scope"
"$OUT/module-scope" >"$OUT/module-scope.out"
diff -u "$ROOT/tests/core/module_scope.out" "$OUT/module-scope.out"
if "$ROOT/bin/zinc" "$ROOT/tests/core/module_ambiguous.zn" -o "$OUT/module-ambiguous" >"$OUT/module-ambiguous.log" 2>&1; then
    exit 1
fi
grep -q 'ambiguous imported function: update, from modules/names_a.zn and modules/names_b.zn' "$OUT/module-ambiguous.log"

# zinc -g: a debugger finds lines, names and variables.
"$ROOT/bin/zinc" "$ROOT/tests/core/debug_info.zn" -g -o "$OUT/debug-info"
"$OUT/debug-info" >"$OUT/debug-info.out"
if command -v gdb >/dev/null 2>&1; then
    gdb -batch -ex 'break debug_info.zn:17' -ex run -ex bt -ex 'print hp' -ex 'print m->name' \
        -ex 'break debug_geo$count_up' -ex continue -ex bt "$OUT/debug-info" >"$OUT/debug-info.gdb" 2>&1
    grep -q '^#1 .*main () at .*debug_info.zn:26' "$OUT/debug-info.gdb"
    grep -q '^\$1 = 20' "$OUT/debug-info.gdb"
    grep -q '"cow"' "$OUT/debug-info.gdb"
    grep -q 'debug_geo.count_up (n=1) at .*debug_geo.zn:' "$OUT/debug-info.gdb"
fi

# zinc --profile reports where the time went.
"$ROOT/bin/zinc" "$ROOT/tests/core/profile.zn" --profile -o "$OUT/profile"
"$OUT/profile" >"$OUT/profile.out" 2>"$OUT/profile.report"
grep -q 'slow$' "$OUT/profile.report"

# A C long result, and a variable named long.
for mode in -O2 --release; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/long_compat.zn" "$mode" -o "$OUT/long-compat"
    "$OUT/long-compat" >"$OUT/long-compat.out"
    diff -u "$ROOT/tests/core/long_compat.out" "$OUT/long-compat.out"
done

# Function pointers: stored, passed, returned and called.
for mode in -O2 --release; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/function_pointers.zn" "$mode" -o "$OUT/function-pointers"
    "$OUT/function-pointers" >"$OUT/function-pointers.out"
    diff -u "$ROOT/tests/core/function_pointers.out" "$OUT/function-pointers.out"
done

# long and f32. The first two numbers are what Java's Random(42) gives.
for mode in -O2 --release; do
    "$ROOT/bin/zinc" "$ROOT/tests/core/wide_numbers.zn" "$mode" -o "$OUT/wide-numbers"
    "$OUT/wide-numbers" >"$OUT/wide-numbers.out"
    diff -u "$ROOT/tests/core/wide_numbers.out" "$OUT/wide-numbers.out"
done
check_compile_error \
    "$ROOT/tests/core/bad_f32_narrowing.zn" \
    bad-f32-narrowing \
    'type mismatch: expected f32, got float'

# A debug build stops at a bad index and names the line.
"$ROOT/bin/zinc" "$ROOT/tests/core/debug_index.zn" -g -o "$OUT/debug-index"
set +e
debug_output=$("$OUT/debug-index" 2>/dev/null)
debug_status=$?
set -e
[ "$debug_status" -ne 0 ]
case $debug_output in
    *'debug_index.zn:5: array index out of range for an array of 2'*) ;;
    *) echo "unexpected debug build output: $debug_output" >&2; exit 1 ;;
esac

printf '%s\n' 'Core language completion checks: passed'
