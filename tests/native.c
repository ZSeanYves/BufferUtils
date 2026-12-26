/* Exercise concurrent calls to the actual POSIX bindings without starting
   an async runtime. All MoonBit object ownership stays on the main thread. */
#include "../src/native/native.h"
#include <assert.h>
#include <sched.h>
#include <stdio.h>

extern int32_t bu_close(bu_handle *);
extern int32_t bu_is_closed(bu_handle *);
extern int32_t bu_read(bu_handle *, moonbit_bytes_t, int32_t, int32_t);
extern int32_t bu_write(bu_handle *, moonbit_bytes_t, int32_t, int32_t);
extern bu_handle *bu_tcp_open(moonbit_bytes_t, int32_t, int32_t, int32_t *);
extern bu_handle *bu_accept(bu_handle *, int32_t *);
extern int32_t bu_timeouts(bu_handle *, int32_t, int32_t);
extern int32_t bu_prepare_destination(int, int);

static void hard_link_is_not_a_destination(void) {
  char path[] = "bufferutils-test.XXXXXX";
  int src = mkstemp(path);
  assert(src >= 0);
  char second[sizeof path + 5];
  snprintf(second, sizeof second, "%s.link", path);
  assert(link(path, second) == 0);
  int dst = open(second, O_WRONLY);
  assert(dst >= 0);
  assert(unlink(path) == 0 && unlink(second) == 0);
  assert(write(src, "data", 4) == 4);
  assert(bu_prepare_destination(src, dst) == -1);
  assert(lseek(src, 0, SEEK_END) == 4);
  close(src);
  close(dst);
}

static bu_handle *wrap(int fd, enum bu_kind kind) {
  int32_t status;
  bu_handle *h = bu_wrap(fd, kind, 0, &status);
  assert(status == 0);
  return h;
}

static void last_user_closes(void) {
  int fd = open("/dev/null", O_WRONLY);
  assert(fd >= 0);
  bu_handle *file = wrap(fd, BU_FILE);
  assert(bu_acquire(file));
  assert(bu_acquire(file));
  assert(bu_close(file) == 0);
  assert(bu_is_closed(file));
  uint8_t b = 0;
  assert(bu_write(file, &b, 0, 1) == -EBADF);
  bu_release(file);
  assert(fcntl(fd, F_GETFD) >= 0);
  bu_release(file);
  assert(fcntl(fd, F_GETFD) == -1 && errno == EBADF);
  /* Recycle exactly this descriptor and force the finalizer to run. */
  int other = open("/dev/null", O_RDONLY);
  assert(other >= 0);
  if (other != fd) {
    assert(dup2(other, fd) == fd);
    close(other);
  }
  assert(bu_close(file) == 0);
  moonbit_decref(file);
  assert(close(fd) == 0);
}

static void *receive(void *arg) {
  uint8_t value;
  int n = bu_read(arg, &value, 0, 1);
  assert(n == 0 || n == -EBADF);
  return NULL;
}

static void close_during_receive(void) {
  uint8_t loopback[] = "127.0.0.1";
  int32_t error;
  bu_handle *server = bu_tcp_open(loopback, 0, 1, &error);
  assert(!error);
  struct sockaddr_in local;
  socklen_t len = sizeof local;
  assert(getsockname(server->fd, (struct sockaddr *)&local, &len) == 0);
  bu_handle *peer = bu_tcp_open(loopback, ntohs(local.sin_port), 0, &error);
  assert(!error);
  bu_handle *stream = bu_accept(server, &error);
  assert(!error);
  assert(bu_timeouts(stream, 2000, 0) == 0);
  pthread_t reader;
  assert(pthread_create(&reader, NULL, receive, stream) == 0);
  /* Wait for entry into the actual read. A concurrent close must wake it. */
  for (;;) {
    pthread_mutex_lock(&stream->lock);
    unsigned active = stream->active;
    pthread_mutex_unlock(&stream->lock);
    if (active) break;
    sched_yield();
  }
  assert(bu_close(stream) == 0);
  assert(pthread_join(reader, NULL) == 0);
  assert(fcntl(stream->fd, F_GETFD) == -1 && errno == EBADF);
  moonbit_decref(server);
  moonbit_decref(peer);
  moonbit_decref(stream);
}

static void *write_until_closed(void *arg) {
  bu_handle *h = arg;
  uint8_t data[16] = {0};
  for (;;) {
    int n = bu_write(h, data, 0, sizeof data);
    if (n == -EBADF) break;
    assert(n == (int)sizeof data);
  }
  assert(bu_is_closed(h));
  assert(bu_close(h) == 0);
  return NULL;
}

static void race_writers(void) {
  int fd = open("/dev/null", O_WRONLY);
  assert(fd >= 0);
  bu_handle *file = wrap(fd, BU_FILE);
  pthread_t workers[4];
  for (int i = 0; i < 4; i++)
    assert(pthread_create(&workers[i], NULL, write_until_closed, file) == 0);
  assert(bu_close(file) == 0);
  for (int i = 0; i < 4; i++)
    assert(pthread_join(workers[i], NULL) == 0);
  assert(fcntl(fd, F_GETFD) == -1 && errno == EBADF);
  moonbit_decref(file);
}

int main(void) {
  hard_link_is_not_a_destination();
  last_user_closes();
  for (int i = 0; i < 100; i++) {
    close_during_receive();
    race_writers();
  }
  puts("Native close and descriptor reuse tests passed");
  return 0;
}
