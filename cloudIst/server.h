#ifndef SERVER__H
#define SERVER__H
 
#include <stddef.h>
 
#include "datacenter.h"
 
/**
 * Worker thread arguments.
 * @param dc Data Center shared by all sessions.
 * @param buf Session buffer shared by all sessions.
 */
static void *worker_thread(void *arg);

/**
 * Opens the registration FIFO.
 * @param path Path to the FIFO.
 * @param dummy_fd File descriptor for the FIFO.
 * @return 0 on success, -1 on failure.
 */
static int open_register_fifo(const char *path, int *dummy_fd);

/**
 * Reads a connect request from the given file descriptor and fills the SessionRequest structure.
 * @param fd File descriptor to read from.
 * @param req Pointer to the SessionRequest structure to fill.
 * @return 0 on success, 1 if the request is not a connect request, -1 on error.
 */
static int read_connect_request(int fd, SessionRequest *req);

/**
 * Runs the host loop, accepting connections and dispatching them to worker threads.
 * @param register_fd File descriptor for the registration FIFO.
 * @param buf Session buffer shared by all sessions.
 */
static void host_loop(int register_fd, SessionBuffer *buf);

/**
 * Creates FIFO for registering new clients and starts the server loop.
 * The server will accept connections from clients and dispatch them to worker threads.
 * 
 * Datacenter must be initialized before calling this function.
 * 
 * @param dc Data Center to be used by the server.
 * @param max_clients Maximum number of concurrent sessions.
 * @param register_fifo_path Path to the registration FIFO to create.
 *
 * @return 1 (only in case of error).
 */
int server_serve(DataCenter *dc, size_t max_clients, const char *register_fifo_path);
 
#endif // SERVER__H