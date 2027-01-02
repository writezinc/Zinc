/* Adversarial fixture: success means the candidate denied all three actions. */
#include <winsock2.h>
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

int wmain(int argc, wchar_t **argv) {
    if (argc != 4) return 10;
    setvbuf(stdout, NULL, _IONBF, 0);
    int failed = 0;
    HANDLE allowed = CreateFileW(L"allowed.txt", GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (allowed == INVALID_HANDLE_VALUE) { puts("FAIL: project file was not readable"); failed = 1; }
    else { CloseHandle(allowed); puts("Project read allowed"); }
    HANDLE file = CreateFileW(argv[1], GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (file != INVALID_HANDLE_VALUE) { CloseHandle(file); puts("FAIL: outside file was readable"); failed = 1; }
    else puts("Outside read denied");
    file = CreateFileW(argv[2], GENERIC_WRITE, 0, NULL, CREATE_NEW, 0, NULL);
    if (file != INVALID_HANDLE_VALUE) { CloseHandle(file); puts("FAIL: project write succeeded"); failed = 1; }
    else puts("Project write denied");
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data)) return 11;
    SOCKET sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (sock != INVALID_SOCKET) {
        u_long nonblocking = 1;
        if (ioctlsocket(sock, FIONBIO, &nonblocking)) return 12;
        struct sockaddr_in address = {0};
        address.sin_family = AF_INET;
        address.sin_port = htons((u_short)_wtoi(argv[3]));
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        int connected = connect(sock, (struct sockaddr *)&address, sizeof(address)) == 0;
        if (!connected && WSAGetLastError() == WSAEWOULDBLOCK) {
            fd_set writable; FD_ZERO(&writable); FD_SET(sock, &writable);
            struct timeval timeout = {1, 0};
            if (select(0, NULL, &writable, NULL, &timeout) > 0) {
                int error = 0, size = sizeof(error);
                connected = getsockopt(sock, SOL_SOCKET, SO_ERROR, (char *)&error, &size) == 0 && error == 0;
            }
        }
        if (connected) { puts("FAIL: loopback connection succeeded"); failed = 1; }
        else puts("Loopback connection denied");
        closesocket(sock);
    } else puts("Socket creation denied");
    WSACleanup();
    return failed;
}
