#include <stddef.h>
#include <stdint.h>
#include <inttypes.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <dirent.h>
#include <unistd.h>

typedef struct {
    uint64_t length;
    unsigned char data[];
} zinc_wasi_bytes;

/* Zinc LLVM allocation counts are i64 even when wasm32 size_t is i32.
   Keep that ABI explicit instead of linking incompatible libc signatures. */
void *zinc_wasi_malloc_64(uint64_t size) {
    if (size > SIZE_MAX) return NULL;
    return malloc((size_t)size);
}

void *zinc_wasi_realloc_64(void *pointer, uint64_t size) {
    if (size > SIZE_MAX) return NULL;
    return realloc(pointer, (size_t)size);
}

/* temp blocks: the wasm32 counterpart of the arena in zinc_runtime.ll.
   Strings made inside a block live in its chunks until the block ends. */
typedef struct zinc_temp_chunk {
    struct zinc_temp_chunk *older;
    size_t capacity;
    size_t used;
    char data[];
} zinc_temp_chunk;

typedef struct zinc_temp_level {
    struct zinc_temp_level *outer;
    zinc_temp_chunk *chunk;
} zinc_temp_level;

static zinc_temp_level *zinc_temp_top;
/* Blocks begun without a record because memory ran out; the innermost ones. */
static long zinc_temp_skipped;

static void *zinc_temp_bump(zinc_temp_level *level, size_t size) {
    size_t need = (size + 7) & ~(size_t)7;
    zinc_temp_chunk *chunk = level->chunk;
    if (!chunk || chunk->used + need > chunk->capacity) {
        size_t capacity = chunk ? chunk->capacity * 2 : 4096;
        if (capacity > 16777216) capacity = 16777216;
        if (capacity < need) capacity = need;
        zinc_temp_chunk *next = malloc(sizeof(*next) + capacity);
        if (!next) return NULL;
        next->older = chunk;
        next->capacity = capacity;
        next->used = 0;
        level->chunk = chunk = next;
    }
    void *result = chunk->data + chunk->used;
    chunk->used += need;
    return result;
}

static void *zinc_str_alloc(size_t size) {
    return zinc_temp_top ? zinc_temp_bump(zinc_temp_top, size) : malloc(size);
}

static char *zinc_str_adopt(char *text) {
    if (!zinc_temp_top || !text) return text;
    size_t size = strlen(text) + 1;
    char *moved = zinc_temp_bump(zinc_temp_top, size);
    if (!moved) return text;
    memcpy(moved, text, size);
    free(text);
    return moved;
}

static int zinc_temp_owns(const zinc_temp_level *level, const void *pointer) {
    for (const zinc_temp_chunk *chunk = level->chunk; chunk; chunk = chunk->older)
        if ((uintptr_t)pointer - (uintptr_t)chunk->data < chunk->used) return 1;
    return 0;
}

static int zinc_temp_holds(const void *pointer) {
    for (const zinc_temp_level *level = zinc_temp_top; level; level = level->outer)
        if (zinc_temp_owns(level, pointer)) return 1;
    return 0;
}

int32_t zinc_temp_begin(void) {
    zinc_temp_level *level = zinc_temp_skipped ? NULL : malloc(sizeof(*level));
    if (!level) {
        zinc_temp_skipped++;
        return 0;
    }
    level->outer = zinc_temp_top;
    level->chunk = NULL;
    zinc_temp_top = level;
    return 0;
}

int32_t zinc_temp_end(void) {
    if (zinc_temp_skipped) {
        zinc_temp_skipped--;
        return 0;
    }
    zinc_temp_level *level = zinc_temp_top;
    if (!level) return 0;
    for (zinc_temp_chunk *chunk = level->chunk; chunk;) {
        zinc_temp_chunk *older = chunk->older;
        free(chunk);
        chunk = older;
    }
    zinc_temp_top = level->outer;
    free(level);
    return 0;
}

/* The string is about to outlive the innermost `levels` blocks. */
char *zinc_temp_keep(char *text, int32_t levels) {
    if (!text) return text;
    zinc_temp_level *level = zinc_temp_top;
    int32_t left = levels;
    while (level && left && !zinc_temp_owns(level, text)) {
        level = level->outer;
        left--;
    }
    if (!level || !left) return text;
    zinc_temp_level *target = zinc_temp_top;
    for (int32_t i = 0; target && i < levels; i++) target = target->outer;
    size_t size = strlen(text) + 1;
    char *copy = target ? zinc_temp_bump(target, size) : malloc(size);
    if (!copy) abort();
    memcpy(copy, text, size);
    return copy;
}

/* zinc_temp_keep for one string field of every element of a long array. */
int32_t zinc_temp_keep_many(char *leaf, char *first, char *second, int32_t count, int32_t levels) {
    ptrdiff_t stride = second - first;
    for (int32_t i = 0; i < count; i++, leaf += stride) {
        char **slot = (char **)leaf;
        *slot = zinc_temp_keep(*slot, levels);
    }
    return 0;
}

void zinc_free(void *pointer) {
    if (!zinc_temp_holds(pointer)) free(pointer);
}

void *zinc_realloc(void *pointer, uint64_t size) {
    if (size > SIZE_MAX) return NULL;
    if (!zinc_temp_holds(pointer)) return realloc(pointer, (size_t)size);
    char *moved = malloc((size_t)size);
    if (!moved) return NULL;
    size_t old = strlen(pointer) + 1;
    memcpy(moved, pointer, old < size ? old : (size_t)size);
    return moved;
}

char *zinc_read_line(void) {
    size_t capacity = 128;
    size_t length = 0;
    char *line = malloc(capacity);
    if (!line) return NULL;
    int character;
    while ((character = getchar()) != EOF && character != '\n') {
        if (length + 1 >= capacity) {
            if (capacity > SIZE_MAX / 2) {
                free(line);
                return NULL;
            }
            size_t next_capacity = capacity * 2;
            char *next = realloc(line, next_capacity);
            if (!next) {
                free(line);
                return NULL;
            }
            line = next;
            capacity = next_capacity;
        }
        line[length++] = (char)character;
    }
    if (character == EOF && length == 0) {
        free(line);
        return NULL;
    }
    line[length] = '\0';
    return zinc_str_adopt(line);
}

static unsigned char *zinc_wasi_bytes_data(zinc_wasi_bytes *bytes) {
    return bytes ? bytes->data : NULL;
}

zinc_wasi_bytes *zinc_bytes_alloc(int32_t size) {
    if (size < 0) size = 0;
    zinc_wasi_bytes *bytes = malloc(sizeof(*bytes) + (size_t)size);
    if (!bytes) return NULL;
    bytes->length = (uint32_t)size;
    memset(bytes->data, 0, (size_t)size);
    return bytes;
}

zinc_wasi_bytes *zinc_bytes_from_str(const char *text) {
    if (!text) return zinc_bytes_alloc(0);
    size_t length = strlen(text);
    if (length > INT32_MAX) return NULL;
    zinc_wasi_bytes *bytes = zinc_bytes_alloc((int32_t)length);
    if (bytes) memcpy(bytes->data, text, length);
    return bytes;
}

char *zinc_bytes_to_str(zinc_wasi_bytes *bytes) {
    size_t length = bytes ? (size_t)bytes->length : 0;
    if (length > INT32_MAX) return NULL;
    char *text = zinc_str_alloc(length + 1);
    if (!text) return NULL;
    if (length) memcpy(text, bytes->data, length);
    text[length] = '\0';
    return text;
}

int32_t zinc_bytes_len(zinc_wasi_bytes *bytes) {
    return bytes ? (int32_t)bytes->length : 0;
}

int32_t zinc_bytes_at(zinc_wasi_bytes *bytes, int32_t index) {
    if (!bytes || index < 0 || (uint32_t)index >= bytes->length) return 0;
    return bytes->data[index];
}

int32_t zinc_bytes_set(zinc_wasi_bytes *bytes, int32_t index, int32_t value) {
    if (!bytes || index < 0 || (uint32_t)index >= bytes->length) return 0;
    bytes->data[index] = (uint8_t)value;
    return 1;
}

zinc_wasi_bytes *zinc_bytes_slice(zinc_wasi_bytes *bytes, int32_t start, int32_t end) {
    size_t length = bytes ? (size_t)bytes->length : 0;
    size_t first = start < 0 ? 0 : (size_t)start;
    if (first > length) first = length;
    size_t last = end < 0 || (size_t)end < first ? first : (size_t)end;
    if (last > length) last = length;
    size_t count = last - first;
    zinc_wasi_bytes *result = zinc_bytes_alloc((int32_t)count);
    if (result && count) memcpy(result->data, bytes->data + first, count);
    return result;
}

zinc_wasi_bytes *zinc_bytes_concat(zinc_wasi_bytes *left, zinc_wasi_bytes *right) {
    size_t left_len = left ? (size_t)left->length : 0;
    size_t right_len = right ? (size_t)right->length : 0;
    if (right_len > (size_t)INT32_MAX - left_len) return NULL;
    zinc_wasi_bytes *result = zinc_bytes_alloc((int32_t)(left_len + right_len));
    if (!result) return NULL;
    if (left_len) memcpy(result->data, left->data, left_len);
    if (right_len) memcpy(result->data + left_len, right->data, right_len);
    return result;
}

int32_t zinc_bytes_eq(zinc_wasi_bytes *left, zinc_wasi_bytes *right) {
    if (!left || !right) return left == right;
    return left->length == right->length &&
           memcmp(left->data, right->data, (size_t)left->length) == 0;
}

unsigned char *zinc_bytes_ptr(zinc_wasi_bytes *bytes) {
    return zinc_wasi_bytes_data(bytes);
}

int32_t zinc_bytes_free(zinc_wasi_bytes *bytes) {
    if (!bytes) return 0;
    free(bytes);
    return 1;
}

zinc_wasi_bytes *fs_read_bytes(const char *path) __asm__("fs.read_bytes");
zinc_wasi_bytes *fs_read_bytes(const char *path) {
    if (!path) return NULL;
    FILE *file = fopen(path, "rb");
    if (!file) return NULL;
    if (fseek(file, 0, SEEK_END) != 0) {
        fclose(file);
        return NULL;
    }
    long end = ftell(file);
    if (end < 0 || end > INT32_MAX || fseek(file, 0, SEEK_SET) != 0) {
        fclose(file);
        return NULL;
    }
    zinc_wasi_bytes *bytes = zinc_bytes_alloc((int32_t)end);
    if (!bytes) {
        fclose(file);
        return NULL;
    }
    size_t length = (size_t)end;
    size_t count = fread(bytes->data, 1, length, file);
    int close_status = fclose(file);
    if (count != length || close_status != 0) {
        zinc_bytes_free(bytes);
        return NULL;
    }
    return bytes;
}

int32_t fs_write_bytes(const char *path, zinc_wasi_bytes *bytes) __asm__("fs.write_bytes");
int32_t fs_write_bytes(const char *path, zinc_wasi_bytes *bytes) {
    if (!path || !bytes || bytes->length > INT32_MAX) return 0;
    FILE *file = fopen(path, "wb");
    if (!file) return 0;
    size_t length = (size_t)bytes->length;
    size_t count = fwrite(bytes->data, 1, length, file);
    int close_status = fclose(file);
    return count == length && close_status == 0;
}

int32_t zinc_wasi_fs_copy(const char *from, const char *to) __asm__("fs.copy");
int32_t zinc_wasi_fs_copy(const char *from, const char *to) {
    zinc_wasi_bytes *bytes = fs_read_bytes(from);
    if (!bytes) return 0;
    int32_t copied = fs_write_bytes(to, bytes);
    zinc_bytes_free(bytes);
    return copied;
}

char *zinc_read_text(const char *path) {
    if (!path) return NULL;
    FILE *file = fopen(path, "rb");
    if (!file) return NULL;
    if (fseek(file, 0, SEEK_END) != 0) {
        fclose(file);
        return NULL;
    }
    long end = ftell(file);
    if (end < 0 || end > INT32_MAX || fseek(file, 0, SEEK_SET) != 0) {
        fclose(file);
        return NULL;
    }
    size_t length = (size_t)end;
    char *text = malloc(length + 1);
    if (!text) {
        fclose(file);
        return NULL;
    }
    size_t count = fread(text, 1, length, file);
    int close_status = fclose(file);
    if (count != length || close_status != 0) {
        free(text);
        return NULL;
    }
    text[length] = '\0';
    return zinc_str_adopt(text);
}

int32_t zinc_write_text(const char *path, const char *text) {
    if (!path || !text) return 0;
    FILE *file = fopen(path, "wb");
    if (!file) return 0;
    size_t length = strlen(text);
    size_t count = fwrite(text, 1, length, file);
    int close_status = fclose(file);
    return count == length && close_status == 0;
}

int32_t zinc_wasi_fs_exists(const char *path) __asm__("fs.exists");
int32_t zinc_wasi_fs_exists(const char *path) {
    if (!path) return 0;
    FILE *file = fopen(path, "rb");
    if (!file) return 0;
    fclose(file);
    return 1;
}

int32_t zinc_wasi_fs_remove(const char *path) __asm__("fs.remove");
int32_t zinc_wasi_fs_remove(const char *path) {
    return path && remove(path) == 0;
}

int32_t zinc_wasi_fs_rename(const char *from, const char *to) __asm__("fs.rename");
int32_t zinc_wasi_fs_rename(const char *from, const char *to) {
    return from && to && rename(from, to) == 0;
}

int32_t zinc_wasi_fs_mkdir(const char *path) __asm__("fs.mkdir");
int32_t zinc_wasi_fs_mkdir(const char *path) {
    return path && mkdir(path, 0777) == 0;
}

int32_t zinc_wasi_fs_rmdir(const char *path) __asm__("fs.rmdir");
int32_t zinc_wasi_fs_rmdir(const char *path) {
    return path && rmdir(path) == 0;
}

char *zinc_wasi_fs_list(const char *path) __asm__("fs.list");
char *zinc_wasi_fs_list(const char *path) {
    if (!path) return NULL;
    DIR *directory = opendir(path);
    if (!directory) return NULL;
    size_t length = 0;
    char *entries = malloc(1);
    if (!entries) {
        closedir(directory);
        return NULL;
    }
    entries[0] = '\0';
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        size_t name_length = strlen(entry->d_name);
        if (name_length > SIZE_MAX - length - 2) {
            free(entries);
            closedir(directory);
            return NULL;
        }
        size_t next_length = length + name_length + 1;
        char *next = realloc(entries, next_length + 1);
        if (!next) {
            free(entries);
            closedir(directory);
            return NULL;
        }
        entries = next;
        memcpy(entries + length, entry->d_name, name_length);
        entries[length + name_length] = '\n';
        entries[next_length] = '\0';
        length = next_length;
    }
    closedir(directory);
    return zinc_str_adopt(entries);
}

/* wasm32/WASI implementations of the string helpers declared by Zinc's IR. */
int32_t zinc_str_len(const char *text) {
    return text ? (int32_t)strlen(text) : 0;
}

int32_t zinc_str_at(const char *text, int32_t index) {
    if (!text || index < 0 || strnlen(text, (size_t)index + 1) <= (size_t)index) return 0;
    return (unsigned char)text[index];
}

char *zinc_str_slice(const char *text, int32_t start, int32_t end) {
    if (!text) text = "";
    size_t length = strlen(text);
    size_t first = start < 0 ? 0 : (size_t)start;
    if (first > length) first = length;
    size_t last = end < 0 ? first : (size_t)end;
    if (last < first) last = first;
    if (last > length) last = length;
    size_t count = last - first;
    char *result = zinc_str_alloc(count + 1);
    if (!result) return NULL;
    memcpy(result, text + first, count);
    result[count] = '\0';
    return result;
}

char *zinc_str_concat(const char *left, const char *right) {
    if (!left) left = "";
    if (!right) right = "";
    size_t left_len = strlen(left);
    size_t right_len = strlen(right);
    if (right_len > SIZE_MAX - left_len - 1) return NULL;
    char *result = zinc_str_alloc(left_len + right_len + 1);
    if (!result) return NULL;
    memcpy(result, left, left_len);
    memcpy(result + left_len, right, right_len + 1);
    return result;
}

int32_t zinc_str_eq(const char *left, const char *right) {
    if (!left || !right) return left == right;
    return strcmp(left, right) == 0;
}

int32_t zinc_str_starts(const char *text, const char *prefix) {
    if (!text || !prefix) return 0;
    size_t length = strlen(prefix);
    return strncmp(text, prefix, length) == 0;
}

char *zinc_str_trim(const char *text) {
    if (!text) text = "";
    const char *first = text;
    const char *last = text + strlen(text);
    while (first < last && (*first == ' ' || *first == '\t' ||
                            *first == '\r' || *first == '\n')) first++;
    while (last > first && (last[-1] == ' ' || last[-1] == '\t' ||
                            last[-1] == '\r' || last[-1] == '\n')) last--;
    size_t length = (size_t)(last - first);
    char *result = zinc_str_alloc(length + 1);
    if (!result) return NULL;
    memcpy(result, first, length);
    result[length] = '\0';
    return result;
}

char *zinc_str_chr(int32_t code) {
    char *result = zinc_str_alloc(2);
    if (!result) return NULL;
    result[0] = (char)(uint8_t)code;
    result[1] = '\0';
    return result;
}

char *zinc_int_str(int32_t value) {
    char *result = zinc_str_alloc(12);
    if (!result) return NULL;
    /* No snprintf: it would keep all of printf in every program that prints an integer. */
    char digits[10];
    int count = 0, at = 0;
    uint32_t rest = value < 0 ? 0u - (uint32_t)value : (uint32_t)value;
    do { digits[count++] = (char)('0' + rest % 10); rest /= 10; } while (rest);
    if (value < 0) result[at++] = '-';
    while (count) result[at++] = digits[--count];
    result[at] = 0;
    return result;
}

char *zinc_float_str(double value) {
    char *result = zinc_str_alloc(64);
    if (!result) return NULL;
    snprintf(result, 64, "%g", value);
    return result;
}
