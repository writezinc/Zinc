// An independent C caller checks the runtime's public data layout.
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

typedef struct {
  size_t size;
  unsigned char data[];
} Bytes;
extern void *zn_alloc(int, int, void *);
extern char *zn_int_str(int);
extern char *zn_float_str(double);
extern int zn_str_eq(const char *, const char *);
extern int zn_str_starts(const char *, const char *);
extern char *zn_str_trim(const char *);
extern char *zn_str_slice(const char *, int, int);
extern char *zn_path_normalize(const char *);
extern char *zn_path_join(const char *, const char *);
extern char *zn_path_ext(const char *);
extern Bytes *zn_bytes_alloc(int);
extern int zn_bytes_set(Bytes *, int, int);
extern int zn_bytes_at(Bytes *, int);
extern int zn_bytes_free(Bytes *);
extern Bytes *zn_bytes_slice(Bytes *, int, int);
extern Bytes *zn_bytes_concat(Bytes *, Bytes *);
extern char *zn_bytes_to_str(Bytes *);
extern Bytes *zn_fs_read_bytes(const char *);
extern char *zn_fs_read_text(const char *);
extern int zn_fs_write_bytes(const char *, Bytes *);
extern int zn_fs_write_text(const char *, const char *);
extern int zn_fs_copy(const char *, const char *);
extern char *zn_fs_list(const char *);
extern char *zn_fs_cwd(void);
extern int zn_process_spawn(const char *, const char *);
extern int zn_process_wait(int);
extern int zn_process_exec(const char *, const char *);
extern char *zn_io_read_line(void);

static void check(char *actual, const char *expected) {
  assert(actual && !strcmp(actual, expected));
  free(actual);
}

static void check_files(void) {
  char cwd[4096];
  assert(getcwd(cwd, sizeof cwd));
  check(zn_fs_cwd(), cwd);
  assert(!zn_fs_read_text(NULL) && !zn_fs_read_bytes("missing"));
  assert(!zn_fs_write_text(NULL, "") && !zn_fs_write_text("data", NULL));
  assert(zn_fs_write_text("data", "first"));
  assert(!zn_fs_copy("missing", "data"));
  check(zn_fs_read_text("data"), "first");
  assert(zn_fs_write_text("data", ""));
  check(zn_fs_read_text("data"), "");
  Bytes *empty = zn_fs_read_bytes("data");
  assert(empty && empty->size == 0);
  zn_bytes_free(empty);
  Bytes *binary = zn_bytes_alloc(65539);
  assert(binary);
  for (size_t i = 0; i < binary->size; ++i) binary->data[i] = (unsigned char)i;
  assert(zn_fs_write_bytes("data", binary) && zn_fs_copy("data", "data"));
  Bytes *copy = zn_fs_read_bytes("data");
  assert(copy && copy->size == binary->size);
  assert(!memcmp(binary->data, copy->data, copy->size));
  zn_bytes_free(copy);
  zn_bytes_free(binary);
  assert(!zn_fs_list("data") && !zn_fs_list("missing"));
  if (!access("/dev/full", W_OK)) assert(!zn_fs_write_text("/dev/full", "x"));

  // Narrowing this sparse file's size to 32 bits would report 3 bytes.
  assert(!truncate("data", (off_t)4294967299LL));
  assert(!zn_fs_read_text("data") && !zn_fs_read_bytes("data"));
  assert(!unlink("data"));

  assert(!mkdir("dir", 0700));
  check(zn_fs_list("dir"), "");
  // Exercise multiple getdents64 batches and repeated output buffer growth.
  enum { count = 1100 };
  char path[64];
  int seen[count] = {0};
  for (int i = 0; i < count; ++i) {
    snprintf(path, sizeof path, "dir/test file-%04d", i);
    assert(zn_fs_write_text(path, ""));
  }
  char *listing = zn_fs_list("dir");
  assert(listing && strlen(listing) == count * strlen("test file-0000\n"));
  for (char *line = listing; *line;) {
    int i;
    assert(sscanf(line, "test file-%d", &i) == 1);
    assert(i >= 0 && i < count && !seen[i]++);
    snprintf(path, sizeof path, "dir/test file-%04d", i);
    assert(!unlink(path));
    char *end = strchr(line, '\n');
    assert(end);
    line = end + 1;
  }
  free(listing);
  assert(!rmdir("dir"));
}

static void check_process(void) {
  assert(zn_process_wait(-1) == -1 && zn_process_wait(0) == -1);
  assert(zn_process_spawn("", "") == -1);
  int pid = zn_process_spawn("/bin/sh", "-c\nexit 37");
  assert(pid > 0 && zn_process_wait(pid) == 37);
  assert(zn_process_wait(pid) == -1);
  assert(zn_process_exec("./does-not-exist", "") == 127);
  assert(zn_process_exec("/bin/sh", "-c\nkill -TERM $$") == 143);
}

static volatile sig_atomic_t writer;

static void finish_line(int sig) {
  (void)sig;
  if (write(writer, "nd\nlast", 7) != 7) _exit(1);
  close(writer);
}

static void check_interrupted_input(void) {
  // Interrupt a blocking read without SA_RESTART. The bytes read before
  // EINTR must survive the retry and the unterminated last line must survive EOF.
  int fds[2];
  assert(!pipe(fds));
  assert(dup2(fds[0], STDIN_FILENO) == STDIN_FILENO);
  if (fds[0] != STDIN_FILENO) close(fds[0]);
  writer = fds[1];
  assert(write(writer, "seco", 4) == 4);
  struct sigaction action = {.sa_handler = finish_line};
  sigemptyset(&action.sa_mask);
  assert(!sigaction(SIGALRM, &action, NULL));
  struct itimerval timer = {.it_value = {.tv_usec = 50000}};
  assert(!setitimer(ITIMER_REAL, &timer, NULL));
  check(zn_io_read_line(), "second");
  check(zn_io_read_line(), "last");
  assert(!zn_io_read_line());
  close(STDIN_FILENO);
}

int main(void) {
  char scratch[] = "/tmp/zn-abi.XXXXXX";
  assert(mkdtemp(scratch) && !chdir(scratch));
  check_files();
  check_process();
  check_interrupted_input();
  assert(!chdir("/") && !rmdir(scratch));
  int *p = zn_alloc(1, sizeof(int), NULL);
  assert(p && !*p);
  *p = 42;
  assert(!zn_alloc(-1, sizeof(int), p));
  p = zn_alloc(100, sizeof(int), p);
  assert(p && *p == 42);
  free(p);
  int values[] = {INT_MIN, -1000000000, -10, -1, 0, 1, 10, INT_MAX};
  for (size_t i = 0; i < sizeof values / sizeof *values; i++) {
    char expected[16];
    snprintf(expected, sizeof expected, "%d", values[i]);
    check(zn_int_str(values[i]), expected);
  }
  check(zn_float_str(42.5), "42.5");
  check(zn_float_str(-0.0), "-0");
  check(zn_float_str(1.0 / 0.0), "inf");
  assert(zn_str_eq(NULL, NULL) && !zn_str_eq(NULL, ""));
  assert(zn_str_eq("", "") && zn_str_eq("abc", "abc"));
  assert(!zn_str_eq("abc", "abd") && !zn_str_eq("ab", "abc"));
  assert(zn_str_starts("abc", "") && zn_str_starts("abc", "ab"));
  assert(!zn_str_starts(NULL, "") && !zn_str_starts("ab", "abc"));
  check(zn_str_trim(NULL), "");
  check(zn_str_trim(" \t\na\rb \n"), "a\rb");
  check(zn_str_slice("abc", INT_MIN, INT_MAX), "abc");
  check(zn_str_slice("abc", 2, 1), "");
  check(zn_path_normalize("a\\\\b///c/"), "a/b/c/");
  check(zn_path_join("a/", "/b"), "a/b");
  check(zn_path_ext("/tmp/.config"), "");
  check(zn_path_ext("a.b.c/"), ".c");
  Bytes *b = zn_bytes_alloc(256);
  assert(b && b->size == 256);
  for (int i = 0; i < 256; i++) {
    assert(!b->data[i] && zn_bytes_set(b, i, i + 256));
    assert(b->data[i] == i && zn_bytes_at(b, i) == i);
  }
  assert(!zn_bytes_set(b, -1, 1) && !zn_bytes_set(b, 256, 1));
  Bytes *copy = zn_bytes_slice(b, -1, INT_MAX);
  char *text = zn_bytes_to_str(copy);
  assert(text && !memcmp(text, b->data, 256) && text[256] == 0);
  free(text);
  // Length overflow must be rejected before touching either payload.
  Bytes large = {INT_MAX};
  assert(!zn_bytes_concat(&large, b));
  assert(zn_bytes_free(b) && zn_bytes_free(copy) && !zn_bytes_free(NULL));
}
