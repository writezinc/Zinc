/* Glue for the Zinc WebAssembly backend. zincc appends compiled Zinc functions to the
   module built from this file plus zinc_wasi.c, so everything a Zinc program calls is
   exported here under a stable name. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wasi/api.h>

#define ZINC_EXPORT(name) __attribute__((export_name(name), used))

ZINC_EXPORT("zinc.malloc") void *zinc_wasm_malloc(int32_t size) { return malloc(size > 0 ? (size_t)size : 1); }
/* sys.alloc / sys.realloc: null for a nonpositive count or a size that overflows, and a
   rejected reallocation leaves the old buffer alone. */
static int zinc_items_size(int32_t count, int32_t stride, size_t *size) {
    if (count <= 0 || stride < 0) return 0;
    uint64_t total = (uint64_t)count * (uint64_t)stride;
    if (total > INT32_MAX) return 0;
    *size = total ? (size_t)total : 1;
    return 1;
}
/* From zinc_wasi.c: free and realloc that know about temp blocks. */
void zinc_free(void *pointer);
void *zinc_realloc(void *pointer, uint64_t size);

ZINC_EXPORT("zinc.alloc_items") void *zinc_wasm_alloc_items(int32_t count, int32_t stride) {
    size_t size;
    return zinc_items_size(count, stride, &size) ? malloc(size) : NULL;
}
ZINC_EXPORT("zinc.realloc_items") void *zinc_wasm_realloc_items(void *p, int32_t count, int32_t stride) {
    size_t size;
    return zinc_items_size(count, stride, &size) ? zinc_realloc(p, size) : NULL;
}
/* Called when a frame does not fit on the shadow stack; continuing would overwrite the heap. */
ZINC_EXPORT("zinc.stack_overflow") _Noreturn void zinc_wasm_stack_overflow(void) {
    static const char message[] = "zinc: stack overflow\n";
    fflush(stdout);
    __wasi_ciovec_t text = {(const uint8_t *)message, sizeof message - 1};
    __wasi_size_t written;
    (void)!__wasi_fd_write(2, &text, 1, &written);
    __builtin_trap();
}
/* The string being freed may belong to a temp block. */
ZINC_EXPORT("zinc.free") void zinc_wasm_free(void *p) { zinc_free(p); }
ZINC_EXPORT("zinc.puts") int32_t zinc_wasm_puts(const char *s) { return puts(s ? s : ""); }
ZINC_EXPORT("process.env") char *zinc_wasm_env(const char *name) { return name ? getenv(name) : NULL; }
/* For programs with functions the host calls after main: show each printed line at once,
   and only end the program when main fails. */
ZINC_EXPORT("zinc.keep_alive") void zinc_wasm_keep_alive(void) { setvbuf(stdout, NULL, _IOLBF, 0); }
ZINC_EXPORT("zinc.main_done") void zinc_wasm_main_done(int32_t code) {
    if (code != 0) exit(code);
    fflush(stdout);
}
ZINC_EXPORT("zinc.exit") void zinc_wasm_exit(int32_t code) { exit(code); }

/* argv for `fn main [int argc, ptr str argv]`. */
static char **zinc_argv_cache;
ZINC_EXPORT("zinc.argc") int32_t zinc_wasm_argc(void) {
    size_t argc = 0, size = 0;
    if (__wasi_args_sizes_get(&argc, &size) != 0 || argc > 65535) return 0;
    if (!zinc_argv_cache) {
        zinc_argv_cache = calloc(argc + 1, sizeof(char *));
        char *buffer = malloc(size ? size : 1);
        if (!zinc_argv_cache || !buffer || __wasi_args_get((uint8_t **)zinc_argv_cache, (uint8_t *)buffer) != 0) return 0;
    }
    return (int32_t)argc;
}
ZINC_EXPORT("zinc.argv") char **zinc_wasm_argv(void) { zinc_wasm_argc(); return zinc_argv_cache; }


/* path.* — a C port of runtime/zinc_path.ll (lexical only; '/' and '\\' are separators). */
static int zinc_path_sep(char c) { return c == '/' || c == '\\'; }
static char *zinc_path_dup(const char *s, size_t start, size_t n) {
    char *out = malloc(n + 1);
    if (!out) return NULL;
    memcpy(out, s + start, n);
    out[n] = 0;
    return out;
}
ZINC_EXPORT("path.join") char *zinc_path_join(const char *a, const char *b) {
    if (!a) return b ? zinc_path_dup(b, 0, strlen(b)) : zinc_path_dup("", 0, 0);
    if (!b) return zinc_path_dup(a, 0, strlen(a));
    size_t na = strlen(a), nb = strlen(b);
    if (na == 0) return zinc_path_dup(b, 0, nb);
    if (nb == 0) return zinc_path_dup(a, 0, na);
    int asep = zinc_path_sep(a[na - 1]), bsep = zinc_path_sep(b[0]);
    size_t skip = asep && bsep ? 1 : 0, slash = !asep && !bsep ? 1 : 0;
    size_t total = na + slash + nb - skip;
    char *out = malloc(total + 1);
    if (!out) return NULL;
    memcpy(out, a, na);
    if (slash) out[na] = '/';
    memcpy(out + na + slash, b + skip, nb - skip);
    out[total] = 0;
    return out;
}
ZINC_EXPORT("path.basename") char *zinc_path_basename(const char *s) {
    if (!s) return zinc_path_dup("", 0, 0);
    size_t end = strlen(s);
    while (end > 0 && zinc_path_sep(s[end - 1])) end--;
    if (end == 0) return zinc_path_dup(s, 0, strlen(s) ? 1 : 0);
    size_t i = end;
    while (i > 0 && !zinc_path_sep(s[i - 1])) i--;
    return zinc_path_dup(s, i, end - i);
}
ZINC_EXPORT("path.dirname") char *zinc_path_dirname(const char *s) {
    if (!s) return zinc_path_dup("", 0, 0);
    size_t end = strlen(s);
    while (end > 0 && zinc_path_sep(s[end - 1])) end--;
    if (end == 0) return zinc_path_dup("", 0, 0);
    size_t i = end;
    while (i > 0 && !zinc_path_sep(s[i - 1])) i--;
    if (i == 0) return zinc_path_dup("", 0, 0);
    size_t at = i - 1;
    return zinc_path_dup(s, 0, at == 0 ? 1 : at);
}
ZINC_EXPORT("path.ext") char *zinc_path_ext(const char *s) {
    char *base = zinc_path_basename(s);
    if (!base) return NULL;
    size_t n = strlen(base), i = n;
    while (i > 0 && base[i - 1] != '.') i--;
    char *out = i > 1 ? zinc_path_dup(base, i - 1, n - (i - 1)) : zinc_path_dup("", 0, 0);
    free(base);
    return out;
}
ZINC_EXPORT("path.normalize") char *zinc_path_normalize(const char *s) {
    if (!s) return zinc_path_dup("", 0, 0);
    size_t n = strlen(s), j = 0;
    char *out = malloc(n + 1);
    if (!out) return NULL;
    int prev = 0;
    for (size_t i = 0; i < n; i++) {
        int sep = zinc_path_sep(s[i]);
        if (sep && prev) continue;
        out[j++] = sep ? '/' : s[i];
        prev = sep;
    }
    out[j] = 0;
    return out;
}

/* fs.cwd / fs.chdir work inside the WASI sandbox; processes do not exist there, so
   process.* report failure the same way the POSIX runtime does when spawning fails. */
#include <unistd.h>
ZINC_EXPORT("fs.cwd") char *zinc_fs_cwd(void) {
    char *buffer = malloc(4096);
    if (!buffer) return NULL;
    if (!getcwd(buffer, 4096)) { free(buffer); return NULL; }
    return buffer;
}
ZINC_EXPORT("fs.chdir") int32_t zinc_fs_chdir(const char *path) { return path && chdir(path) == 0; }
ZINC_EXPORT("process.pid") int32_t zinc_process_pid(void) { return 1; }
ZINC_EXPORT("process.spawn") int32_t zinc_process_spawn(const char *program, const char *args) { (void)program; (void)args; return -1; }
ZINC_EXPORT("process.wait") int32_t zinc_process_wait(int32_t pid) { (void)pid; return -1; }
ZINC_EXPORT("process.exec") int32_t zinc_process_exec(const char *program, const char *args) { (void)program; (void)args; return -1; }

/* wasi-libc has no mkstemp. */
#include <errno.h>
#include <fcntl.h>
int mkstemp(char *path) {
    static const char letters[] = "abcdefghijklmnopqrstuvwxyz0123456789";
    size_t n = path ? strlen(path) : 0;
    if (n < 6 || memcmp(path + n - 6, "XXXXXX", 6) != 0) { errno = EINVAL; return -1; }
    for (int attempt = 0; attempt < 100; attempt++) {
        unsigned char random[6];
        if (getentropy(random, sizeof random) != 0) break;
        for (int i = 0; i < 6; i++) path[n - 6 + i] = letters[random[i] % (sizeof letters - 1)];
        int fd = open(path, O_RDWR | O_CREAT | O_EXCL, 0600);
        if (fd >= 0 || errno != EEXIST) return fd;
    }
    return -1;
}
