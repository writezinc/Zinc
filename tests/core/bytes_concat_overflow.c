#include <stdint.h>
#include <stdlib.h>

extern void *zinc_bytes_concat(const void *left, const void *right);

int main(void) {
    /* Only the length headers are needed: rejection must precede any copy. */
    uint64_t left = INT32_MAX;
    uint64_t right = 1;
    void *result = zinc_bytes_concat(&left, &right);
    if (!result) return 0;
    free(result);
    return 1;
}
