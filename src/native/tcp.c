#ifdef __linux__
#define _GNU_SOURCE
#endif
#include "native.h"
#include <stdio.h>

#ifdef _WIN32
static INIT_ONCE winsock_once = INIT_ONCE_STATIC_INIT;
static int winsock_error;
static BOOL CALLBACK init_winsock(PINIT_ONCE once, PVOID param, PVOID *context) {
  (void)once;
  (void)param;
  (void)context;
  WSADATA data;
  winsock_error = WSAStartup(MAKEWORD(2, 2), &data);
  return TRUE;
}
#endif

static int configure(bu_socket s) {
#ifdef _WIN32
  if (!SetHandleInformation(BU_FD(s), HANDLE_FLAG_INHERIT, 0))
    return (int)GetLastError();
#else
#ifndef __linux__
  if (fcntl(s, F_SETFD, FD_CLOEXEC) < 0) return errno;
#endif
#ifdef SO_NOSIGPIPE
  int on = 1;
  if (setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on) < 0) return errno;
#endif
#endif
  (void)s;
  return 0;
}

static int open_socket(const struct addrinfo *addr, int listening, bu_fd *fd) {
  int type = SOCK_STREAM;
#ifdef __linux__
  type |= SOCK_CLOEXEC;
#endif
  bu_socket s = socket(addr->ai_family, type, IPPROTO_TCP);
  if (BU_FD(s) == BU_INVALID) return BU_NET_ERROR();
  int error = configure(s);
  if (!error) {
    const struct sockaddr *ip = addr->ai_addr;
    bu_socklen len = (bu_socklen)addr->ai_addrlen;
    if (listening) {
#ifndef _WIN32
      int on = 1;
      if (setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on) < 0) error = errno;
#endif
      if (!error && (bind(s, ip, len) != 0 || listen(s, SOMAXCONN) != 0))
        error = BU_NET_ERROR();
    } else if (connect(s, ip, len) != 0) {
      error = BU_NET_ERROR();
    }
  }
  if (error)
    BU_SOCKET_CLOSE(s);
  else
    *fd = BU_FD(s);
  return error;
}

MOONBIT_FFI_EXPORT bu_handle *bu_tcp_open(moonbit_bytes_t host, int32_t port,
                                          int32_t listening, int32_t *status) {
  enum bu_kind kind = listening ? BU_LISTENER : BU_STREAM;
#ifdef _WIN32
  InitOnceExecuteOnce(&winsock_once, init_winsock, NULL, NULL);
  if (winsock_error) return bu_wrap(BU_INVALID, kind, winsock_error, status);
#endif
  char service[12];
  snprintf(service, sizeof service, "%d", port);
  struct addrinfo hints = {0}, *list = NULL;
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;
  hints.ai_protocol = IPPROTO_TCP;
  int error = getaddrinfo((const char *)host, service, &hints, &list);
  bu_fd fd = BU_INVALID;
  if (error == 0) {
    error = BU_INVALID_ARG;
    for (struct addrinfo *p = list; p; p = p->ai_next) {
      error = open_socket(p, listening, &fd);
      if (!error) break;
    }
    freeaddrinfo(list);
  }
#ifndef _WIN32
  else if (error == EAI_SYSTEM)
    error = errno;
  else if (error == EAI_AGAIN)
    error = EAGAIN;
  else if (error == EAI_MEMORY)
    error = ENOMEM;
  else
    error = EADDRNOTAVAIL;
#endif
  return bu_wrap(fd, kind, error, status);
}

MOONBIT_FFI_EXPORT bu_handle *bu_accept(bu_handle *h, int32_t *status) {
  if (!bu_acquire(h)) return bu_wrap(BU_INVALID, BU_STREAM, BU_CLOSED, status);
#ifdef __linux__
  bu_socket s = accept4(h->fd, NULL, NULL, SOCK_CLOEXEC);
#else
  bu_socket s = accept(BU_SOCKET(h->fd), NULL, NULL);
#endif
  int error = BU_FD(s) == BU_INVALID ? BU_NET_ERROR() : configure(s);
  bu_release(h);
  if (error && BU_FD(s) != BU_INVALID) BU_SOCKET_CLOSE(s);
  return bu_wrap(BU_FD(s), BU_STREAM, error, status);
}

/* One lookup gives a coherent numeric address and port. */
MOONBIT_FFI_EXPORT int32_t bu_address(bu_handle *h, int32_t peer, moonbit_bytes_t text,
                                      int32_t *info) {
  if (!bu_acquire(h)) return BU_CLOSED;
  struct sockaddr_storage storage;
  struct sockaddr *addr = (struct sockaddr *)&storage;
  bu_socklen len = sizeof storage;
  int rc = peer ? getpeername(BU_SOCKET(h->fd), addr, &len)
                : getsockname(BU_SOCKET(h->fd), addr, &len);
  int error = rc == 0 ? 0 : BU_NET_ERROR();
  bu_release(h);
  if (error) return error;
  void *ip;
  if (addr->sa_family == AF_INET) {
    struct sockaddr_in *v4 = (struct sockaddr_in *)addr;
    ip = &v4->sin_addr;
    info[0] = 4;
    info[1] = ntohs(v4->sin_port);
  } else if (addr->sa_family == AF_INET6) {
    struct sockaddr_in6 *v6 = (struct sockaddr_in6 *)addr;
    ip = &v6->sin6_addr;
    info[0] = 6;
    info[1] = ntohs(v6->sin6_port);
  } else
    return BU_INVALID_ARG;
  if (!inet_ntop(addr->sa_family, ip, (char *)text, (bu_socklen)Moonbit_array_length(text)))
    return BU_NET_ERROR();
  info[2] = (int32_t)strlen((char *)text);
  return 0;
}

MOONBIT_FFI_EXPORT int32_t bu_shutdown(bu_handle *h, int32_t how) {
  if (!bu_acquire(h)) return BU_CLOSED;
  int error = shutdown(BU_SOCKET(h->fd), how) == 0 ? 0 : BU_NET_ERROR();
  bu_release(h);
#ifdef _WIN32
  return error == WSAENOTCONN ? 0 : error;
#else
  return error == ENOTCONN ? 0 : error;
#endif
}

static int set_timeout(bu_socket s, int option, int ms) {
#ifdef _WIN32
  DWORD timeout = (DWORD)ms;
#else
  struct timeval timeout = {ms / 1000, (ms % 1000) * 1000};
#endif
  return setsockopt(s, SOL_SOCKET, option, (const char *)&timeout, sizeof timeout) == 0
             ? 0
             : BU_NET_ERROR();
}

MOONBIT_FFI_EXPORT int32_t bu_timeouts(bu_handle *h, int32_t rx, int32_t tx) {
  if (!bu_acquire(h)) return BU_CLOSED;
  int error = set_timeout(BU_SOCKET(h->fd), SO_RCVTIMEO, rx);
  if (!error) error = set_timeout(BU_SOCKET(h->fd), SO_SNDTIMEO, tx);
  bu_release(h);
  return error;
}

MOONBIT_FFI_EXPORT int32_t bu_get_timeout(bu_handle *h, int32_t writing) {
  if (!bu_acquire(h)) return -BU_CLOSED;
#ifdef _WIN32
  DWORD timeout;
#else
  struct timeval timeout;
#endif
  bu_socklen len = sizeof timeout;
  int rc = getsockopt(BU_SOCKET(h->fd), SOL_SOCKET, writing ? SO_SNDTIMEO : SO_RCVTIMEO,
                      (char *)&timeout, &len);
  int error = rc == 0 ? 0 : BU_NET_ERROR();
  bu_release(h);
  if (error) return -error;
#ifdef _WIN32
  int64_t ms = timeout;
#else
  int64_t ms = (int64_t)timeout.tv_sec * 1000 + (timeout.tv_usec + 999) / 1000;
#endif
  return ms > INT32_MAX ? INT32_MAX : (int32_t)ms;
}
