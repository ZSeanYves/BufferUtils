#ifdef _WIN32
#include <winsock2.h>
#include <windows.h>
#else
#include <errno.h>
#endif
#include <moonbit.h>

/* Keep OS-specific constants here. Return a small stable code, independent
   of the compiler's enum representation. */
MOONBIT_FFI_EXPORT int32_t bu_error_class(int32_t e) {
#ifdef _WIN32
  switch (e) {
  case ERROR_FILE_NOT_FOUND:
  case ERROR_PATH_NOT_FOUND:
    return 1;
  case ERROR_FILE_EXISTS:
  case ERROR_ALREADY_EXISTS:
    return 2;
  case ERROR_ACCESS_DENIED:
  case ERROR_SHARING_VIOLATION:
  case WSAEACCES:
    return 3;
  case ERROR_INVALID_NAME:
  case ERROR_INVALID_PARAMETER:
  case WSAEINVAL:
    return 4;
  case ERROR_INVALID_HANDLE:
  case WSAENOTSOCK:
    return 5;
  case ERROR_OPERATION_ABORTED:
  case WSAEINTR:
    return 6;
  case WSAEWOULDBLOCK:
    return 7;
  case ERROR_TIMEOUT:
  case ERROR_SEM_TIMEOUT:
  case WSAETIMEDOUT:
    return 8;
  case WSAECONNREFUSED:
    return 9;
  case WSAECONNRESET:
  case WSAECONNABORTED:
    return 10;
  case ERROR_BROKEN_PIPE:
  case WSAESHUTDOWN:
    return 11;
  case WSAENOTCONN:
    return 12;
  case WSAEADDRINUSE:
    return 13;
  case WSAEADDRNOTAVAIL:
  case WSAHOST_NOT_FOUND:
    return 14;
  case ERROR_DISK_FULL:
  case ERROR_HANDLE_DISK_FULL:
    return 15;
  case ERROR_NOT_ENOUGH_MEMORY:
  case ERROR_OUTOFMEMORY:
  case WSAENOBUFS:
    return 16;
  case ERROR_NOT_SUPPORTED:
  case WSAEOPNOTSUPP:
    return 17;
  case ERROR_NEGATIVE_SEEK:
    return 4;
  case ERROR_SEEK:
    return 18;
  }
#else
  if (e == EWOULDBLOCK) return 7;
  switch (e) {
  case ENOENT:
  case ENOTDIR:
    return 1;
  case EEXIST:
    return 2;
  case EACCES:
  case EPERM:
    return 3;
  case EINVAL:
  case ENAMETOOLONG:
  case EISDIR:
  case EOVERFLOW:
    return 4;
  case EBADF:
    return 5;
  case EINTR:
    return 6;
  case EAGAIN:
    return 7;
  case ETIMEDOUT:
    return 8;
  case ECONNREFUSED:
    return 9;
  case ECONNRESET:
  case ECONNABORTED:
    return 10;
  case EPIPE:
    return 11;
  case ENOTCONN:
    return 12;
  case EADDRINUSE:
    return 13;
  case EADDRNOTAVAIL:
    return 14;
  case ENOSPC:
  case EDQUOT:
    return 15;
  case ENOMEM:
  case ENOBUFS:
    return 16;
  case ENOTSUP:
  case ENOSYS:
    return 17;
  case ESPIPE:
    return 18;
  }
#endif
  return 0;
}
