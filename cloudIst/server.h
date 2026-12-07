#ifndef SERVER__H
#define SERVER__H

#include <stddef.h>

#include "datacenter.h"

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
