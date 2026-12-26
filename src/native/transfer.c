#include "native.h"

#if !defined(_WIN32) && defined(MSG_NOSIGNAL)
#define BU_SEND_FLAGS MSG_NOSIGNAL
#else
/* Darwin sockets additionally have SO_NOSIGPIPE set at creation. */
#define BU_SEND_FLAGS 0
#endif

static int32_t scalar(bu_handle *h, uint8_t *data, int32_t len, int writing) {
  if (len == 0) return 0;
  if (h->kind == BU_STREAM) {
    bu_io_size bytes = (bu_io_size)len;
    int result =
        writing ? (int)send(BU_SOCKET(h->fd), (const char *)data, bytes, BU_SEND_FLAGS)
                : (int)recv(BU_SOCKET(h->fd), (char *)data, bytes, 0);
    return result < 0 ? -BU_NET_ERROR() : result;
  }
#ifdef _WIN32
  DWORD done;
  BOOL ok = writing ? WriteFile(h->fd, data, len, &done, NULL)
                    : ReadFile(h->fd, data, len, &done, NULL);
  if (ok) return (int32_t)done;
  int error = (int)GetLastError();
  return !writing && error == ERROR_HANDLE_EOF ? 0 : -error;
#else
  ssize_t n =
      writing ? write(h->fd, data, (size_t)len) : read(h->fd, data, (size_t)len);
  return n < 0 ? -errno : (int32_t)n;
#endif
}

int32_t bu_send_bytes(bu_handle *h, const uint8_t *data, int32_t n) {
  if (!bu_acquire(h)) return -BU_CLOSED;
  int32_t sent = scalar(h, (uint8_t *)data, n, 1);
  bu_release(h);
  return sent;
}

MOONBIT_FFI_EXPORT int32_t bu_write(bu_handle *h, moonbit_bytes_t src, int32_t start,
                                    int32_t len) {
  return bu_send_bytes(h, src + start, len);
}

MOONBIT_FFI_EXPORT int32_t bu_read(bu_handle *h, moonbit_bytes_t dst, int32_t start,
                                   int32_t len) {
  if (!bu_acquire(h)) return -BU_CLOSED;
  int32_t n = scalar(h, dst + start, len, 0);
  bu_release(h);
  return n;
}

/* Bound stack space even when the OS accepts a much longer vector. */
#define BU_IOV_MAX 64
MOONBIT_FFI_EXPORT int32_t bu_vector_limit(bu_handle *h) {
#ifdef _WIN32
  /* ReadFileScatter needs aligned pages and overlapped, unbuffered files. */
  if (h->kind == BU_FILE) return 1;
#else
  (void)h;
#endif
  return BU_IOV_MAX;
}

static int32_t vector(bu_handle *h, moonbit_bytes_t *data, const int32_t *ranges,
                      int32_t count, int writing) {
  if (count == 0) return 0;
  if (count == 1) return scalar(h, data[0] + ranges[0], ranges[1], writing);
  if (count < 0 || count > bu_vector_limit(h)) return -BU_INVALID_ARG;
#ifdef _WIN32
  WSABUF parts[BU_IOV_MAX];
  for (int i = 0; i < count; i++) {
    parts[i].buf = (char *)data[i] + ranges[2 * i];
    parts[i].len = (ULONG)ranges[2 * i + 1];
  }
  DWORD bytes, flags = 0;
  SOCKET s = BU_SOCKET(h->fd);
  int rc = writing ? WSASend(s, parts, count, &bytes, 0, NULL, NULL)
                   : WSARecv(s, parts, count, &bytes, &flags, NULL, NULL);
  return rc == 0 ? (int32_t)bytes : -WSAGetLastError();
#else
  struct iovec parts[BU_IOV_MAX];
  for (int i = 0; i < count; i++) {
    parts[i].iov_base = data[i] + ranges[2 * i];
    parts[i].iov_len = (size_t)ranges[2 * i + 1];
  }
  ssize_t n;
  if (h->kind == BU_FILE) {
    n = writing ? writev(h->fd, parts, count) : readv(h->fd, parts, count);
  } else {
    struct msghdr msg = {0};
    msg.msg_iov = parts;
    msg.msg_iovlen = count;
    n = writing ? sendmsg(h->fd, &msg, BU_SEND_FLAGS) : recvmsg(h->fd, &msg, 0);
  }
  return n < 0 ? -errno : (int32_t)n;
#endif
}

static int32_t transfer(bu_handle *h, moonbit_bytes_t *data, int32_t *ranges,
                        int32_t count, int writing) {
  if (!bu_acquire(h)) return -BU_CLOSED;
  int32_t n = vector(h, data, ranges, count, writing);
  bu_release(h);
  return n;
}

/* Keep the distinct mutable and immutable MoonBit signatures separate.
   A caller passing immutable Bytes can never select a receive operation. */
MOONBIT_FFI_EXPORT int32_t bu_read_vector(bu_handle *h, moonbit_bytes_t *data,
                                          int32_t *ranges, int32_t count) {
  return transfer(h, data, ranges, count, 0);
}

MOONBIT_FFI_EXPORT int32_t bu_write_vector(bu_handle *h, moonbit_bytes_t *data,
                                           int32_t *ranges, int32_t count) {
  return transfer(h, data, ranges, count, 1);
}
