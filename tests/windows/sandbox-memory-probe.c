#include <windows.h>
#include <stdio.h>
int main(void) {
    SIZE_T size = (SIZE_T)512 * 1024 * 1024;
    void *memory = VirtualAlloc(NULL, size, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (memory) {
        puts("FAIL: allocation exceeded the test job limit");
        VirtualFree(memory, 0, MEM_RELEASE);
        return 1;
    }
    puts("Job memory limit enforced");
    return 0;
}
