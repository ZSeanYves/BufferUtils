#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <winsock2.h>
#include <windows.h>
typedef HANDLE bu_fd;
#else
#include <errno.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
typedef int bu_fd;
#endif
#include <moonbit.h>

/* Compare open handles before changing the destination. No second pathname
   lookup is allowed between the identity check and truncation. */
MOONBIT_FFI_EXPORT int32_t bu_prepare_destination(bu_fd input, bu_fd output) {
#ifdef _WIN32
  BY_HANDLE_FILE_INFORMATION src, dst;
  if (!GetFileInformationByHandle(input, &src) ||
      !GetFileInformationByHandle(output, &dst))
    return (int32_t)GetLastError();
  if (src.dwVolumeSerialNumber == dst.dwVolumeSerialNumber &&
      src.nFileIndexHigh == dst.nFileIndexHigh &&
      src.nFileIndexLow == dst.nFileIndexLow)
    return -1;
  FILE_END_OF_FILE_INFO empty = {0};
  if (!SetFileInformationByHandle(output, FileEndOfFileInfo, &empty, sizeof empty))
    return (int32_t)GetLastError();
#else
  struct stat in, out;
  if (fstat(input, &in) < 0 || fstat(output, &out) < 0) return errno;
  if ((in.st_dev == out.st_dev && in.st_ino == out.st_ino) || !S_ISREG(in.st_mode) ||
      !S_ISREG(out.st_mode))
    return -1;
  if (ftruncate(output, 0) < 0) return errno;
#endif
  return 0;
}

MOONBIT_FFI_EXPORT int32_t bu_end_output(bu_fd fd) {
#ifdef _WIN32
  if (shutdown((SOCKET)(uintptr_t)fd, SD_SEND) == 0) return 0;
  int e = WSAGetLastError();
  return e == WSAENOTCONN ? 0 : e;
#else
  if (shutdown(fd, SHUT_WR) == 0 || errno == ENOTCONN) return 0;
  return errno;
#endif
}
