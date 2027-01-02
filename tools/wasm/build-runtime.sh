#!/bin/sh
# Build the prebuilt runtime module the Zinc wasm backend appends programs to.
# Needs a WASI SDK once at build time; users of zincc never need clang.
set -eu
SDK="${WASI_SDK_PATH:-}"; [ -n "$SDK" ] || SDK=build/toolchains/wasi-sdk-34.0-x86_64-linux
OUT="${1:-build/zinc-runtime.wasm}"
EXPORTS=""
for name in zinc_read_line zinc_read_text zinc_write_text zinc_str_len zinc_str_at zinc_str_slice \
    zinc_str_concat zinc_str_eq zinc_str_starts zinc_str_trim zinc_str_chr zinc_int_str zinc_float_str \
    zinc_bytes_alloc zinc_bytes_from_str zinc_bytes_to_str zinc_bytes_len zinc_bytes_at zinc_bytes_set \
    zinc_bytes_slice zinc_bytes_concat zinc_bytes_eq zinc_bytes_ptr zinc_bytes_free \
    zinc_temp_begin zinc_temp_end zinc_temp_keep zinc_temp_keep_many \
    fs.read_bytes fs.write_bytes fs.copy fs.exists fs.remove fs.rename fs.mkdir fs.rmdir fs.list; do
  EXPORTS="$EXPORTS -Wl,--export=$name"
done
# C library functions that `extern fn` can call without a host import. Programs only keep
# the ones they use. Leave out functions with variadic arguments, float (f32) values or
# structs, whose layout differs between wasm32 and 64-bit hosts.
for name in sqrt cbrt hypot pow exp exp2 expm1 log log2 log10 log1p sin cos tan asin acos atan atan2 \
    sinh cosh tanh floor ceil trunc round rint fabs fmod fmin fmax copysign \
    abs labs atoi atol atof rand srand toupper tolower isalpha isdigit isalnum isspace isupper islower ispunct \
    malloc calloc realloc free memcpy memmove memset memcmp memchr \
    strlen strcmp strncmp strcpy strncpy strcat strncat strchr strrchr strstr strdup strspn strcspn \
    puts putchar getchar fopen fclose fread fwrite fflush fgetc fputc fgets fputs fseek ftell feof ferror rewind \
    remove rename unlink rmdir mkdir access close read write lseek mkstemp \
    getenv exit abort time; do
  EXPORTS="$EXPORTS -Wl,--export=$name"
done
# The math tables stay separate segments, so zincc can leave out the ones a program does
# not read. wl_unused_table in compiler/src/backend/wasm/link.zn lists their readers.
LIBC=$("$SDK/bin/clang" --target=wasm32-wasip1 -print-file-name=libc.a)
for table in "__exp_data: exp exp2 pow" "__pow_log_data: pow" "__log_data: log" "__log2_data: log2"; do
  symbol=${table%%:*}
  readers=$("$SDK/bin/llvm-nm" -A "$LIBC" 2>/dev/null | sed -n "s/.*:\([a-z0-9_]*\)\.[^:]*:.* U $symbol\$/ \1/p" | sort | tr -d '\n')
  [ "$readers" = "${table#*:}" ] || { echo "$symbol is read by$readers; update wl_unused_table and this list" >&2; exit 1; }
  EXPORTS="$EXPORTS -Wl,--export=$symbol"
done
"$SDK/bin/clang" --target=wasm32-wasip1 -O2 -mexec-model=reactor -Wl,--gc-sections -Wl,--max-memory=67108864 -Wl,--strip-all -Wl,--no-merge-data-segments $EXPORTS \
  runtime/zinc_wasi.c runtime/zinc_wasm_glue.c -o "$OUT"
echo "$OUT: $(wc -c < "$OUT") bytes"
