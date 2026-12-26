#include "native.h"
#ifndef _WIN32
#include <sys/mman.h>
#endif

/* One immutable external owner per file, regardless of the number of
   independently closable MoonBit views. An empty file needs no OS mapping. */
typedef struct {
  const uint8_t *data;
  int32_t length;
} bu_region;

static void drop_mapping(void *object) {
  bu_region *region = object;
  if (!region->data) return;
#ifdef _WIN32
  UnmapViewOfFile(region->data);
#else
  munmap((void *)region->data, (size_t)region->length);
#endif
}

static int map_file(bu_fd fd, bu_region *region) {
#ifdef _WIN32
  LARGE_INTEGER size;
  if (GetFileType(fd) != FILE_TYPE_DISK) return BU_INVALID_ARG;
  if (!GetFileSizeEx(fd, &size)) return (int)GetLastError();
  if (size.QuadPart < 0 || size.QuadPart > INT32_MAX) return BU_INVALID_ARG;
  if (!size.QuadPart) return 0;
  region->length = (int32_t)size.QuadPart;
  HANDLE map = CreateFileMappingW(fd, NULL, PAGE_READONLY, 0, 0, NULL);
  if (!map) return (int)GetLastError();
  region->data = MapViewOfFile(map, FILE_MAP_READ, 0, 0, region->length);
  int error = region->data ? 0 : (int)GetLastError();
  CloseHandle(map);
  return error;
#else
  struct stat st;
  if (fstat(fd, &st) < 0) return errno;
  if (!S_ISREG(st.st_mode) || st.st_size < 0 || st.st_size > INT32_MAX)
    return BU_INVALID_ARG;
  if (!st.st_size) return 0;
  void *data = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
  if (data == MAP_FAILED) return errno;
  region->data = data;
  region->length = (int32_t)st.st_size;
  return 0;
#endif
}

MOONBIT_FFI_EXPORT bu_region *bu_map_open(moonbit_bytes_t path, int32_t *length) {
  bu_region *region = moonbit_make_external_object(drop_mapping, sizeof *region);
  region->data = NULL;
  region->length = 0;
  bu_fd fd;
#ifdef _WIN32
  int error = bu_open_path((const char *)path, BU_READ, &fd);
#else
  /* Do not block opening a FIFO before the regular-file check. */
  fd = open((const char *)path, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
  int error = fd < 0 ? errno : 0;
#endif
  if (!error) {
    error = map_file(fd, region);
#ifdef _WIN32
    CloseHandle(fd);
#else
    close(fd);
#endif
  }
  *length = error ? -error : region->length;
  return region;
}

/* Only checked view-relative ranges arrive here. Do not even evaluate
   pointer arithmetic on the null base of an empty mapping. */
MOONBIT_FFI_EXPORT uint8_t bu_map_at(bu_region *r, int32_t index) {
  return r->data[index];
}

MOONBIT_FFI_EXPORT int32_t bu_map_find(bu_region *r, int32_t start, int32_t length,
                                       uint8_t value) {
  if (!length) return -1;
  const uint8_t *base = r->data + start;
  const uint8_t *p = memchr(base, value, (size_t)length);
  return p ? (int32_t)(p - base) : -1;
}

MOONBIT_FFI_EXPORT void bu_map_copy(bu_region *r, int32_t start, moonbit_bytes_t dst,
                                    int32_t offset, int32_t n) {
  if (n) memcpy(dst + offset, r->data + start, (size_t)n);
}

MOONBIT_FFI_EXPORT int32_t bu_map_write(bu_handle *h, bu_region *r, int32_t start,
                                        int32_t n) {
  return bu_send_bytes(h, n ? r->data + start : NULL, n);
}
