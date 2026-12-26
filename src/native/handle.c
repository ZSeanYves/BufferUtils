#include "native.h"

#ifdef _WIN32
#define BU_LOCK(h) EnterCriticalSection(&(h)->lock)
#define BU_UNLOCK(h) LeaveCriticalSection(&(h)->lock)
#else
#define BU_LOCK(h) pthread_mutex_lock(&(h)->lock)
#define BU_UNLOCK(h) pthread_mutex_unlock(&(h)->lock)
#endif

static int close_descriptor(bu_handle *h) {
#ifdef _WIN32
  if (h->kind == BU_FILE) return CloseHandle(h->fd) ? 0 : (int)GetLastError();
  return closesocket(BU_SOCKET(h->fd)) == 0 ? 0 : WSAGetLastError();
#else
  /* Retrying close on EINTR can close a descriptor already reused by the OS. */
  return close(h->fd) == 0 ? 0 : errno;
#endif
}

/* Do not hold the lock during blocking I/O. The last in-flight operation
   releases the descriptor if close has already detached it. */
int bu_acquire(bu_handle *h) {
  BU_LOCK(h);
  int ok = !h->closed;
  if (ok) h->active++;
  BU_UNLOCK(h);
  return ok;
}

void bu_release(bu_handle *h) {
  BU_LOCK(h);
  int last = --h->active == 0 && h->closed;
  BU_UNLOCK(h);
  if (last) close_descriptor(h);
}

MOONBIT_FFI_EXPORT int32_t bu_is_closed(bu_handle *h) {
  BU_LOCK(h);
  int closed = h->closed;
  BU_UNLOCK(h);
  return closed;
}

MOONBIT_FFI_EXPORT int32_t bu_close(bu_handle *h) {
  BU_LOCK(h);
  int closing = !h->closed;
  h->closed = 1;
  int deferred = h->active != 0;
  if (closing && deferred && h->kind == BU_STREAM) shutdown(BU_SOCKET(h->fd), 2);
  BU_UNLOCK(h);
  return closing && !deferred ? close_descriptor(h) : 0;
}

static void drop_handle(void *object) {
  bu_handle *h = object;
  if (h->fd == BU_INVALID) return;
  bu_close(h);
#ifdef _WIN32
  DeleteCriticalSection(&h->lock);
#else
  pthread_mutex_destroy(&h->lock);
#endif
}

bu_handle *bu_wrap(bu_fd fd, enum bu_kind kind, int32_t error, int32_t *status) {
  bu_handle *h = moonbit_make_external_object(drop_handle, sizeof *h);
  h->fd = fd;
  h->kind = kind;
  h->closed = 0;
  h->active = 0;
  if (error == 0) {
#ifdef _WIN32
    InitializeCriticalSection(&h->lock);
#else
    error = pthread_mutex_init(&h->lock, NULL);
    if (error != 0) close_descriptor(h);
#endif
  }
  if (error != 0) h->fd = BU_INVALID;
  *status = error;
  return h;
}
