#include <stdint.h>

#ifndef MOONBIT_FFI_EXPORT
#define MOONBIT_FFI_EXPORT
#endif

#include <errno.h>

#if defined(_WIN32)
#include <winsock2.h>
#include <windows.h>
typedef HANDLE async_fd;
#else
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
typedef int32_t async_fd;
#endif

/* These two portable categories are absent from core/async's OsError.Kind. */
MOONBIT_FFI_EXPORT int32_t bufferutils_async_retry_kind(int32_t code) {
#if defined(_WIN32)
  if (code == WSAEINTR) return 1;
  if (code == WSAEWOULDBLOCK) return 2;
#else
  if (code == EINTR) return 1;
  if (code == EAGAIN || code == EWOULDBLOCK) return 2;
#endif
  return 0;
}

/* Check and truncate the same open file, even if a path is renamed.
 * -1 denotes identical files. Other failures return the OS error code. */
MOONBIT_FFI_EXPORT int32_t bufferutils_prepare_copy(async_fd src, async_fd dst) {
#if defined(_WIN32)
  BY_HANDLE_FILE_INFORMATION a, b;
  if (!GetFileInformationByHandle(src, &a) || !GetFileInformationByHandle(dst, &b))
    return (int32_t)GetLastError();
  if (a.dwVolumeSerialNumber == b.dwVolumeSerialNumber &&
      a.nFileIndexHigh == b.nFileIndexHigh && a.nFileIndexLow == b.nFileIndexLow)
    return -1;
  LARGE_INTEGER zero = {0};
  if (!SetFilePointerEx(dst, zero, NULL, FILE_BEGIN) || !SetEndOfFile(dst))
    return (int32_t)GetLastError();
#else
  struct stat a, b;
  if (fstat(src, &a) || fstat(dst, &b)) return errno;
  if (a.st_dev == b.st_dev && a.st_ino == b.st_ino) return -1;
  if (ftruncate(dst, 0)) return errno;
#endif
  return 0;
}

MOONBIT_FFI_EXPORT int32_t bufferutils_async_tcp_shutdown(async_fd fd,
                                                           int32_t how) {
#if defined(_WIN32)
  int native_how = how == 0 ? SD_RECEIVE : (how == 1 ? SD_SEND : SD_BOTH);
  int result = shutdown((SOCKET)(uintptr_t)fd, native_how);
  if (result == 0 || WSAGetLastError() == WSAENOTCONN) return 0;
  return (int32_t)WSAGetLastError();
#else
  int native_how = how == 0 ? SHUT_RD : (how == 1 ? SHUT_WR : SHUT_RDWR);
  int result = shutdown((int)fd, native_how);
  if (result == 0 || errno == ENOTCONN) return 0;
  return errno == 0 ? EIO : errno;
#endif
}
