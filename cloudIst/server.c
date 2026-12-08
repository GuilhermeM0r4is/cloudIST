#include "server.h"
 
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
 
#include "../common/filesystem.h"
#include "../client/api.h"
#include "session.h"
#include "session_buffer.h"
 
typedef struct {
  DataCenter *dc;
  SessionBuffer *buf;
} WorkerArgs;
 
/* ------------------------------------------------------------------ */
/* Worker Thread                                                      */
/* ------------------------------------------------------------------ */
 
/**
 * Worker thread arguments.
 * @param dc Data Center shared by all sessions.
 * @param buf Session buffer shared by all sessions.
 */
static void *worker_thread(void *arg) {
  WorkerArgs *w = (WorkerArgs *) arg;
  SessionRequest req;
 
  while (sb_get(w->buf, &req) == 0) {
    session_run(w->dc, &req);
    sb_session_done(w->buf);    // FREES req slots, host thread can advance!
  }
 
  return NULL;
}
 
/* ------------------------------------------------------------------ */
/* Host Thread                                                        */
/* ------------------------------------------------------------------ */
 
/**
 * Opens the registration FIFO.
 * @param path Path to the FIFO.
 * @param dummy_fd File descriptor for the FIFO.
 * @return 0 on success, -1 on failure.
 */
static int open_register_fifo(const char *path, int *dummy_fd) {
  int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd == -1)
    return -1;
 
  *dummy_fd = open(path, O_WRONLY | O_CLOEXEC);
  if (*dummy_fd == -1) {
    close(fd);
    return -1;
  }
 
  int flags = fcntl(fd, F_GETFL);
  if (flags == -1 || fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == -1) {
    close(fd);
    close(*dummy_fd);
    return -1;
  }
 
  return fd;
}
 
/**
 * Reads a connect request from the given file descriptor and fills the SessionRequest structure.
 *   (OP_CODE | char[40] req_pipe | char[40] resp_pipe | unsigned int client_id | pid_t client_pid)
 * @param fd File descriptor to read from.
 * @param req Pointer to the SessionRequest structure to fill.
 * @return 0 on success, 1 if the request is not a connect request, -1 on error.
 */
static int read_connect_request(int fd, SessionRequest *req) {
  char op;
  if (read_all(fd, &op, sizeof(op)) != 1)
    return -1;
 
  if (op != CONNECT)
    return 1;
 
  if (read_all(fd, req->req_pipe_path, sizeof(req->req_pipe_path)) != 1 ||
      read_all(fd, req->resp_pipe_path, sizeof(req->resp_pipe_path)) != 1 ||
      read_all(fd, &req->client_id, sizeof(req->client_id)) != 1 ||
      read_all(fd, &req->client_pid, sizeof(req->client_pid)) != 1)
    return -1;
 
  // Garantees that the strings are null-terminated
  req->req_pipe_path[sizeof(req->req_pipe_path) - 1] = '\0';
  req->resp_pipe_path[sizeof(req->resp_pipe_path) - 1] = '\0';
  return 0;
}
 
/**
 * Runs the host loop, accepting connections and dispatching them to worker threads.
 * @param register_fd File descriptor for the registration FIFO.
 * @param buf Session buffer shared by all sessions.
 */
static void host_loop(int register_fd, SessionBuffer *buf) {
  while (1) {
    SessionRequest req;
    int r = read_connect_request(register_fd, &req);
 
    if (r < 0)
      break;                    // error in reading from the FIFO
    if (r > 0)
      continue;
 
    // Blocks here if the buffer is full, waiting for a worker to finish and free a slot
    // TODO: (Step 1.1: substitute for session_run(dc, &req) to allow only one client at a time on the host itself.)
    if (sb_put(buf, &req) != 0)
      break;                    // buffer closed, server is shutting down
  }
}
 
/* ------------------------------------------------------------------ */
 
int server_serve(DataCenter *dc, size_t max_clients, const char *register_fifo_path) {
  // Write to a closed pipe would send SIGPIPE, which would kill the entire server,
  // with this, we ignore SIGPIPE and handle the error in the write() call instead
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = SIG_IGN;
  sigaction(SIGPIPE, &sa, NULL);
 
  SessionBuffer buf;
  if (sb_init(&buf, max_clients) != 0) {
    fprintf(stderr, "Failed to initialize session buffer.\n");
    return 1;
  }
 
  // Remove FIFO if it already exists, but ignore the error if it doesn't exist (ENOENT)
  if (unlink(register_fifo_path) == -1 && errno != ENOENT) {
    perror("Failed to remove stale register FIFO");
    sb_destroy(&buf);
    return 1;
  }
 
  if (mkfifo(register_fifo_path, 0666) == -1) {
    perror("Failed to create register FIFO");
    sb_destroy(&buf);
    return 1;
  }
 
  int dummy_fd = -1;
  int register_fd = open_register_fifo(register_fifo_path, &dummy_fd);
  if (register_fd == -1) {
    perror("Failed to open register FIFO");
    unlink(register_fifo_path);
    sb_destroy(&buf);
    return 1;
  }
 
  pthread_t *workers = calloc(max_clients, sizeof(pthread_t));
  WorkerArgs args = { .dc = dc, .buf = &buf };
  size_t started = 0;
 
  if (workers == NULL) {
    fprintf(stderr, "Failed to allocate worker threads.\n");
  } else {
    for (; started < max_clients; started++) {
      if (pthread_create(&workers[started], NULL, worker_thread, &args) != 0) {
        fprintf(stderr, "Failed to create worker thread.\n");
        break;
      }
    }
  }
 
  // Only enter the host loop if we successfully started all worker threads,
  // if we failed to start all worker threads, we will clean up and exit
  if (started == max_clients)
    host_loop(register_fd, &buf);
 
  // Got here by mistake, or by a signal, or by an error in the host loop
  sb_close(&buf);
  for (size_t i = 0; i < started; i++)
    pthread_join(workers[i], NULL);
 
  free(workers);
  close(register_fd);
  close(dummy_fd);
  unlink(register_fifo_path);
  sb_destroy(&buf);
  return 1;
}
 