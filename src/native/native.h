#ifndef BUFFERUTILS_NATIVE_H
#define BUFFERUTILS_NATIVE_H

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#ifdef _MSC_VER
/* A blocking-only consumer need not link the Core async runtime. */
#pragma comment(lib, "Ws2_32.lib")
#endif
typedef HANDLE bu_fd;
typedef SOCKET bu_socket;
typedef CRITICAL_SECTION bu_mutex;
typedef int bu_socklen;
typedef int bu_io_size;
#define BU_INVALID INVALID_HANDLE_VALUE
#define BU_CLOSED ERROR_INVALID_HANDLE
#define BU_INVALID_ARG ERROR_INVALID_PARAMETER
#define BU_NET_ERROR() WSAGetLastError()
#define BU_SOCKET(fd) ((SOCKET)(uintptr_t)(fd))
#define BU_FD(s) ((HANDLE)(uintptr_t)(s))
#define BU_SOCKET_CLOSE(s) closesocket(s)
#else
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <netdb.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <unistd.h>
typedef int bu_fd;
typedef int bu_socket;
typedef pthread_mutex_t bu_mutex;
typedef socklen_t bu_socklen;
typedef size_t bu_io_size;
#define BU_INVALID (-1)
#define BU_CLOSED EBADF
#define BU_INVALID_ARG EINVAL
#define BU_NET_ERROR() errno
#define BU_SOCKET(fd) (fd)
#define BU_FD(s) (s)
#define BU_SOCKET_CLOSE(s) close(s)
#endif
#include <moonbit.h>

enum bu_kind { BU_FILE, BU_STREAM, BU_LISTENER };

/* fd and kind are immutable once published. Never retain a MoonBit pointer. */
typedef struct {
  bu_fd fd;
  enum bu_kind kind;
  bu_mutex lock;
  unsigned active;
  int closed;
} bu_handle;

/* Constructors return an external object even on failure. The caller must
   check status[0] before use. Transfers and positions report -OS_error,
   operations with no payload return a positive OS error, or zero. */
bu_handle *bu_wrap(bu_fd fd, enum bu_kind kind, int32_t error, int32_t *status);
int bu_acquire(bu_handle *h);
void bu_release(bu_handle *h);

enum bu_mode {
  BU_READ = 1,
  BU_WRITE = 2,
  BU_APPEND = 4,
  BU_CREATE = 8,
  BU_TRUNCATE = 16,
  BU_EXCLUSIVE = 32
};
int bu_open_path(const char *path, int mode, bu_fd *out);
int32_t bu_send_bytes(bu_handle *h, const uint8_t *data, int32_t n);
#endif
