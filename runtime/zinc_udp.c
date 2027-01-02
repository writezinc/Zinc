/* IPv4 datagrams for link 'zinc_udp'. The handle owns one nonblocking socket
 * and, on Windows, one Winsock startup reference. */
#define _POSIX_C_SOURCE 200809L
#include <stdlib.h>
#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
typedef SOCKET socket_t;
#else
#include <arpa/inet.h>
#include <fcntl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
typedef int socket_t;
#endif

_Static_assert(sizeof(struct sockaddr_in) == 16, "IPv4 address ABI");

int zinc_udp_close(socket_t *handle) {
    if (!handle) return -1;
#ifdef _WIN32
    int rc = closesocket(*handle);
    WSACleanup();
#else
    int rc = close(*handle);
#endif
    free(handle);
    return rc;
}

socket_t *zinc_udp_open(void) {
    socket_t *handle = malloc(sizeof *handle);
    if (!handle) return NULL;
#ifdef _WIN32
    WSADATA data;
    if (WSAStartup(MAKEWORD(2, 2), &data)) {
        free(handle);
        return NULL;
    }
    *handle = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    u_long enabled = 1;
    if (*handle != INVALID_SOCKET && !ioctlsocket(*handle, FIONBIO, &enabled))
        return handle;
    if (*handle != INVALID_SOCKET) closesocket(*handle);
    WSACleanup();
#else
    *handle = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (*handle >= 0) {
        int flags = fcntl(*handle, F_GETFL);
        if (flags >= 0 && !fcntl(*handle, F_SETFL, flags | O_NONBLOCK))
            return handle;
        close(*handle);
    }
#endif
    free(handle);
    return NULL;
}

int zinc_udp_ipv4(const char *ip, void *address) {
    if (!ip || !address) return -1;
    return inet_pton(AF_INET, ip, address);
}

int zinc_udp_bind(socket_t *handle, const struct sockaddr_in *address) {
    if (!handle || !address) return -1;
    return bind(*handle, (const struct sockaddr *)address, sizeof *address);
}

int zinc_udp_broadcast(socket_t *handle) {
    if (!handle) return -1;
    int enabled = 1;
    return setsockopt(*handle, SOL_SOCKET, SO_BROADCAST, (const char *)&enabled, sizeof enabled);
}

int zinc_udp_send(socket_t *handle, const void *data, int size, const struct sockaddr_in *address) {
    if (!handle || !data || !address || size < 0) return -1;
    return (int)sendto(*handle, data, size, 0, (const struct sockaddr *)address, sizeof *address);
}

int zinc_udp_receive(socket_t *handle, void *data, int size, struct sockaddr_in *address) {
    if (!handle || !data || !address || size < 0) return -1;
    socklen_t length = sizeof *address;
    return (int)recvfrom(*handle, data, size, 0, (struct sockaddr *)address, &length);
}

int zinc_udp_seconds(void) {
#ifdef _WIN32
    return (int)(GetTickCount64() / 1000);
#else
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now)) return -1;
    return (int)now.tv_sec;
#endif
}

int zinc_udp_wait(int ms) {
    if (ms < 0) return -1;
#ifdef _WIN32
    Sleep(ms);
    return 0;
#else
    struct timespec delay = {ms / 1000, (ms % 1000) * 1000000L};
    return nanosleep(&delay, NULL);
#endif
}
