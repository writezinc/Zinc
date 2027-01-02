/* Windows process implementation. Arguments are newline separated, as on POSIX. */
#include <process.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

int32_t zinc_process_pid(void) __asm__("process.pid");
int32_t zinc_process_spawn(const char *, const char *) __asm__("process.spawn");
int32_t zinc_process_wait(int32_t) __asm__("process.wait");
int32_t zinc_process_exec(const char *, const char *) __asm__("process.exec");

/* Zinc's process IDs are 32-bit, while Windows process handles are pointer sized. */
struct child { intptr_t handle; int32_t id; struct child *next; };
static struct child *children;
static int32_t next_id = 1;

int32_t zinc_process_pid(void) { return (int32_t)_getpid(); }

/* Quote one argument according to the Windows C runtime command-line rules. */
static char *quote_arg(const char *s, size_t len) {
    int quote = len == 0;
    for (size_t i = 0; i < len; ++i) {
        if (s[i] == ' ' || s[i] == '\t' || s[i] == '"') { quote = 1; break; }
    }
    if (!quote) {
        if (len == SIZE_MAX) return NULL;
        char *plain = malloc(len + 1);
        if (!plain) return NULL;
        memcpy(plain, s, len);
        plain[len] = 0;
        return plain;
    }
    if (len > (SIZE_MAX - 3) / 2) return NULL;
    char *out = malloc(len * 2 + 3), *p = out;
    if (!out) return NULL;
    *p++ = '"';
    size_t slashes = 0;
    for (size_t i = 0; i < len; ++i) {
        if (s[i] == '\\') { ++slashes; continue; }
        if (s[i] == '"') { for (size_t j = 0; j < slashes + 1; ++j) *p++ = '\\'; }
        for (size_t j = 0; j < slashes; ++j) *p++ = '\\';
        slashes = 0;
        *p++ = s[i];
    }
    for (size_t j = 0; j < slashes * 2; ++j) *p++ = '\\';
    *p++ = '"'; *p = 0;
    return out;
}

int32_t zinc_process_spawn(const char *program, const char *args) {
    if (!program || !*program) return -1;
    if (!args) args = "";
    size_t count = 1;
    for (const char *p = args; *p; ++p) if (*p == '\n') ++count;
    if (count > SIZE_MAX / sizeof(char *) - 2) return -1;
    char **argv = calloc(count + 2, sizeof(*argv));
    struct child *child = malloc(sizeof(*child));
    if (!argv || !child) { free(argv); free(child); return -1; }
    size_t n = 0;
    argv[n++] = quote_arg(program, strlen(program));
    const char *p = args;
    while (*p) {
        const char *end = strchr(p, '\n');
        if (!end) end = p + strlen(p);
        if (end != p) argv[n++] = quote_arg(p, (size_t)(end - p));
        p = *end ? end + 1 : end;
    }
    int valid = 1;
    for (size_t i = 0; i < n; ++i) if (!argv[i]) valid = 0;
    intptr_t handle = valid ? _spawnvp(_P_NOWAIT, program, (const char *const *)argv) : -1;
    for (size_t i = 0; i < n; ++i) free(argv[i]);
    free(argv);
    if (handle == -1) { free(child); return -1; }
    /* Avoid signed overflow and reusing a live token. */
    for (;;) {
        int32_t candidate = next_id;
        next_id = next_id == INT32_MAX ? 1 : next_id + 1;
        struct child *it = children;
        while (it && it->id != candidate) it = it->next;
        if (!it) { child->id = candidate; break; }
    }
    child->handle = handle; child->next = children; children = child;
    return child->id;
}

int32_t zinc_process_wait(int32_t id) {
    struct child **link = &children;
    while (*link && (*link)->id != id) link = &(*link)->next;
    if (!*link) return -1;
    struct child *child = *link;
    *link = child->next;
    int status = 0;
    intptr_t result = _cwait(&status, child->handle, 0);
    free(child);
    return result == -1 ? -1 : status;
}

int32_t zinc_process_exec(const char *program, const char *args) {
    int32_t id = zinc_process_spawn(program, args);
    return id < 0 ? -1 : zinc_process_wait(id);
}
