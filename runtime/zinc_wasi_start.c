#include <stdlib.h>
#include <wasi/api.h>

#ifdef ZINC_WASI_MAIN_ARGV
/* Avoid Clang's special WASI rewriting of a C function named main. Zinc IR
   exports the literal symbol main for both entry signatures. */
extern int zinc_program_main(int argc, char **argv) __asm__("main");
#else
extern int zinc_program_main(void) __asm__("main");
#endif

__attribute__((noreturn)) void _start(void) {
#ifdef ZINC_WASI_MAIN_ARGV
    size_t argc = 0, size = 0;
    if (__wasi_args_sizes_get(&argc, &size) != 0 || argc > 65535) exit(70);
    char **argv = calloc(argc + 1, sizeof(*argv));
    char *buffer = malloc(size ? size : 1);
    if (!argv || !buffer || __wasi_args_get((uint8_t **)argv, (uint8_t *)buffer) != 0) exit(70);
    int status = zinc_program_main((int)argc, argv);
    free(buffer);
    free(argv);
    exit(status);
#else
    exit(zinc_program_main());
#endif
}
