/* Test-only injection: fail one selected rename without changing permissions. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int rename(const char *from, const char *to) {
    static int injected;
    static int (*real_rename)(const char *, const char *);
    const char *selected = getenv("BOOTSTRAP_FAIL_RENAME_FROM");
    if (!injected && selected && strcmp(from, selected) == 0) {
        injected = 1;
        fprintf(stderr, "bootstrap fault: rename %s -> %s\n", from, to);
        errno = EACCES;
        return -1;
    }
    if (!real_rename)
        real_rename = dlsym(RTLD_NEXT, "rename");
    return real_rename(from, to);
}
