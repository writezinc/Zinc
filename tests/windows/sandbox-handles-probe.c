#include <windows.h>
#include <stdio.h>
int main(void) {
    HANDLE handles[300];
    unsigned count = 0;
    for (; count < 300; ++count) {
        handles[count] = CreateFileA("allowed.txt", GENERIC_READ,
                                     FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
        if (handles[count] == INVALID_HANDLE_VALUE) break;
    }
    printf("Opened %u simultaneous file handles\n", count);
    for (unsigned i = 0; i < count; ++i) CloseHandle(handles[i]);
    return count > 256 ? 1 : 0;
}
