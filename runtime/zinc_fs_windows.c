/* Windows implementation of the directory operations in zinc_fs_posix.ll. */
#include <direct.h>
#include <io.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

int32_t zinc_fs_mkdir(const char *path) __asm__("fs.mkdir");
int32_t zinc_fs_rmdir(const char *path) __asm__("fs.rmdir");
int32_t zinc_fs_chdir(const char *path) __asm__("fs.chdir");
char *zinc_fs_cwd(void) __asm__("fs.cwd");
char *zinc_fs_list(const char *path) __asm__("fs.list");
int32_t zinc_fs_exists(const char *path) __asm__("fs.exists");
int32_t zinc_fs_rename(const char *from, const char *to) __asm__("fs.rename");

int32_t zinc_fs_mkdir(const char *path) { return path && _mkdir(path) == 0; }
int32_t zinc_fs_rmdir(const char *path) { return path && _rmdir(path) == 0; }
int32_t zinc_fs_chdir(const char *path) { return path && _chdir(path) == 0; }
char *zinc_fs_cwd(void) { return _getcwd(NULL, 0); }
int32_t zinc_fs_exists(const char *path) { return path && GetFileAttributesA(path) != INVALID_FILE_ATTRIBUTES; }
int32_t zinc_fs_rename(const char *from, const char *to) {
    return from && to && MoveFileExA(from, to, MOVEFILE_REPLACE_EXISTING) != 0;
}

char *zinc_fs_list(const char *path) {
    if (!path) return NULL;
    size_t n = strlen(path);
    if (n > SIZE_MAX - 3) return NULL;
    char *pattern = malloc(n + 3);
    if (!pattern) return NULL;
    memcpy(pattern, path, n);
    if (n && path[n - 1] != '/' && path[n - 1] != '\\') pattern[n++] = '\\';
    pattern[n++] = '*';
    pattern[n] = '\0';
    struct _finddata_t entry;
    intptr_t handle = _findfirst(pattern, &entry);
    free(pattern);
    if (handle == -1) return NULL;
    char *result = malloc(1);
    if (!result) { _findclose(handle); return NULL; }
    result[0] = '\0';
    size_t used = 0;
    do {
        if (!strcmp(entry.name, ".") || !strcmp(entry.name, "..")) continue;
        size_t len = strlen(entry.name);
        if (len > SIZE_MAX - used - 2) { free(result); _findclose(handle); return NULL; }
        char *next = realloc(result, used + len + 2);
        if (!next) { free(result); _findclose(handle); return NULL; }
        result = next;
        memcpy(result + used, entry.name, len);
        used += len;
        result[used++] = '\n';
        result[used] = '\0';
    } while (_findnext(handle, &entry) == 0);
    _findclose(handle);
    return result;
}
