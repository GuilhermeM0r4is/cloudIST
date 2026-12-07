#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>

#include "parser.h"
#include "datacenter.h"
#include "server.h"
#include "../common/constants.h"

int main(int argc, char **argv) {
    if (argc != 8) {
        fprintf(stderr, "Usage: %s <servers> <ram> <disk> <cpus> <num_cores> <max_clients> <register_fifo>\n", argv[0]);
        return 1;
    }

    size_t servers;
    size_t ram;
    size_t disk;
    double cpu;
    // needs to be at least 1 client, otherwise the datacenter will not be able to run any clients
    size_t max_clients;
    size_t num_cores;

    if (parse_size_t_arg(argv[1], &servers) != 0 ||
            parse_size_t_arg(argv[2], &ram) != 0 ||
            parse_size_t_arg(argv[3], &disk) != 0 ||
            parse_double_arg(argv[4], &cpu) != 0 ||
            parse_size_t_arg(argv[5], &num_cores) != 0 ||
            parse_size_t_arg(argv[6], &max_clients) != 0 ||
            num_cores == 0 || max_clients < 1) {
        fprintf(stderr, "Invalid command line arguments.\n");
        return 1;
    }

    const char *register_fifo = argv[7];

   if (strlen(register_fifo) >= MAX_PIPE_PATH_LENGTH) {
        fprintf(stderr, "Register FIFO name is too long (max %d chars).\n", MAX_PIPE_PATH_LENGTH - 1);
        return 1;
    }

    Resources resources = {
    .ram = ram,
    .disk = disk,
    .cpu = cpu
    };

    DataCenter dc;
    if (datacenter_init(&dc)) {
        return 1;
    }

    int result = 1;

    /* datacenter_run was substituted by datacenter_setup, which configures the Data Center with the specified
       number of servers and resources. It returns 0 on success and non-zero on failure. */
    if (datacenter_setup(&dc, servers, &resources, num_cores) != 0) {
        fprintf(stderr, "Failed to configure Data Center.\n");
        goto cleanup;
    }

    // server runs until an unrecoverable error occurs. It returns 0 on success and non-zero on failure.
    result = server_serve(&dc, max_clients, register_fifo);

cleanup:
    // Stop the waiter and release Data Center resources on every exit path.
    datacenter_destroy(&dc);
    return result;
}
