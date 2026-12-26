#include "native.h"

int bu_open_path(const char *path, int mode, bu_fd *out) {
#ifdef _WIN32
  int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
  if (!count) return (int)GetLastError();
  WCHAR *wide = malloc((size_t)count * sizeof(WCHAR));
  if (!wide) return ERROR_OUTOFMEMORY;
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, count)) {
    int error = (int)GetLastError();
    free(wide);
    return error;
  }
  DWORD access = (mode & BU_READ) ? GENERIC_READ : 0;
  if (mode & BU_WRITE) access |= (mode & BU_APPEND) ? FILE_APPEND_DATA : GENERIC_WRITE;
  DWORD creation = (mode & BU_EXCLUSIVE) ? CREATE_NEW
                   : (mode & BU_TRUNCATE)
                       ? ((mode & BU_CREATE) ? CREATE_ALWAYS : TRUNCATE_EXISTING)
                   : (mode & BU_CREATE) ? OPEN_ALWAYS
                                        : OPEN_EXISTING;
  *out =
      CreateFileW(wide, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                  NULL, creation, FILE_ATTRIBUTE_NORMAL, NULL);
  int error = *out == BU_INVALID ? (int)GetLastError() : 0;
  free(wide);
  return error;
#else
  int flags = (mode & BU_WRITE) ? ((mode & BU_READ) ? O_RDWR : O_WRONLY) : O_RDONLY;
  if (mode & BU_APPEND) flags |= O_APPEND;
  if (mode & BU_CREATE) flags |= O_CREAT;
  if (mode & BU_EXCLUSIVE) flags |= O_CREAT | O_EXCL;
  if (mode & BU_TRUNCATE) flags |= O_TRUNC;
  *out = open(path, flags | O_CLOEXEC, 0666);
  return *out < 0 ? errno : 0;
#endif
}

MOONBIT_FFI_EXPORT bu_handle *bu_file_open(moonbit_bytes_t path, int32_t mode,
                                           int32_t *status) {
  bu_fd fd = BU_INVALID;
  int error = bu_open_path((const char *)path, mode, &fd);
  return bu_wrap(fd, BU_FILE, error, status);
}

MOONBIT_FFI_EXPORT int64_t bu_seek(bu_handle *h, int64_t delta, int32_t origin) {
  if (!bu_acquire(h)) return -(int64_t)BU_CLOSED;
#ifdef _WIN32
  LARGE_INTEGER amount, result;
  amount.QuadPart = delta;
  int64_t pos = SetFilePointerEx(h->fd, amount, &result, (DWORD)origin)
                    ? result.QuadPart
                    : -(int64_t)GetLastError();
#else
  int whence = origin == 0 ? SEEK_SET : origin == 1 ? SEEK_CUR : SEEK_END;
  int64_t pos = (int64_t)lseek(h->fd, (off_t)delta, whence);
  if (pos < 0) pos = -errno;
#endif
  bu_release(h);
  return pos;
}

MOONBIT_FFI_EXPORT int32_t bu_sync(bu_handle *h, int32_t data_only) {
  if (!bu_acquire(h)) return BU_CLOSED;
#ifdef _WIN32
  (void)data_only;
  int error = FlushFileBuffers(h->fd) ? 0 : (int)GetLastError();
#else
#ifdef __APPLE__
  (void)data_only;
  int result = fsync(h->fd);
#else
  int result = data_only ? fdatasync(h->fd) : fsync(h->fd);
#endif
  int error = result == 0 ? 0 : errno;
#endif
  bu_release(h);
  return error;
}
