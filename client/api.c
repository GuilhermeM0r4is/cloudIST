#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <stdlib.h>
#include <unistd.h>
#include <stdint.h>
#include <time.h>
#include <errno.h>

#include "api.h"
#include "parser.h"
#include "filesystem.h"
#include "../common/ipc_utils.h"
#include "../common/constants.h"

/* static global variables that store the values of request and response paths which are
   private only visible for this file and allow to work with the void argument functions */
static int req_fd = -1;
static int resp_fd = -1;

/* we will also have the paths as static variables, to use them alongside the program to
   implement with any unlink() call during the system */
static char req_fifo_path[MAX_PIPE_PATH_LENGTH] = {0};
static char resp_fifo_path[MAX_PIPE_PATH_LENGTH] = {0};


void pretty_print_cloud_specs(size_t num_servers, size_t ram, size_t disk, double cpus) {
    printf("╔══════════════════════════════════════════╗\n");
    printf("║         CloudIST - Connected!            ║\n");
    printf("╠══════════════════════════════════════════╣\n");
    printf("║                                          ║\n");
    printf("║  Servers       : %-24zu║\n", num_servers);
    printf("║  RAM / Server  : %-24zu║\n", ram);
    printf("║  Disk / Server : %-24zu║\n", disk);
    printf("║  CPUs / Server : %-24.2f║\n", cpus);
    printf("║                                          ║\n");
    printf("╚══════════════════════════════════════════╝\n");
    printf("\n");
}

char *convert_vm_state_to_string(VMState state) {
    switch (state) {
        case VM_STATE_RESERVED:   return "RESERVED";
        case VM_STATE_RUNNING:    return "RUNNING";
        case VM_STATE_TERMINATED: return "TERMINATED";
        default:                  return "UNKNOWN";
    }
}

void print_vm(char * vm_id, char * vm_type_id, size_t server_id, char vm_state) {
    printf("VM ID : %s | VM Type: %s | Server ID: %zu | State: %s\n",
                vm_id,
                vm_type_id,
                server_id,
                convert_vm_state_to_string((VMState) vm_state));
}

/**
 * Closes active session file descriptors and removes both client FIFOs.
 * @return 0 if all cleanup steps succeeded, 1 if any failed.
 */
static int cleanup_session_pipes(void) {
    int err = 0;
    err |= close_fd(&req_fd);
    err |= close_fd(&resp_fd);
    err |= unlink_fifo(req_fifo_path);
    err |= unlink_fifo(resp_fifo_path);
    return err;
}

/**
 * Opens the server register FIFO, sends the serialized CONNECT request, and closes it.
 * @param server_pipe_path Path to the server's register FIFO.
 * @param client_id Unique identifier of the client.
 * @return 0 on success, 1 on error.
 */
static int send_connect_request(char const *server_pipe_path, unsigned int client_id) {
    int server_fd = open(server_pipe_path, O_WRONLY);
    if (server_fd == -1) {
        return 1;
    }

    // we can define this buffer as {0} since we only need it here
    char req_buf[CONNECT_REQ_SIZE] = {0};
    size_t offset = 0;
    char op = (char)CONNECT;

    // gathers all fields into the req_buffer, advancing the offset
    pack_field(req_buf, &offset, &op, sizeof(char), sizeof(char));
    pack_field(req_buf, &offset, req_fifo_path, strlen(req_fifo_path), MAX_PIPE_PATH_LENGTH);
    pack_field(req_buf, &offset, resp_fifo_path, strlen(resp_fifo_path), MAX_PIPE_PATH_LENGTH);
    pack_field(req_buf, &offset, &client_id, sizeof(unsigned int), sizeof(unsigned int));

    int status = (write_all(server_fd, req_buf, sizeof(req_buf)) == 1) ? 0 : 1;
    close(server_fd);
    return status;
}

int cloudIst_connect(char const* req_pipe_path, char const* resp_pipe_path,
                    char const* server_pipe_path, unsigned int client_id) {

    if (!req_pipe_path || !resp_pipe_path || !server_pipe_path) {
        return 1;
    }

    snprintf(req_fifo_path, MAX_PIPE_PATH_LENGTH, "%s", req_pipe_path);
    snprintf(resp_fifo_path, MAX_PIPE_PATH_LENGTH, "%s", resp_pipe_path);

    // the unlink here just assures that all fifos are really deleted before-hand
    unlink(req_fifo_path);
    unlink(resp_fifo_path);

    // starting by making the fifos itself
    if (mkfifo(req_fifo_path, 0666) == -1 || mkfifo(resp_fifo_path, 0666) == -1) {
        cleanup_session_pipes();
        return 1;
    }
    // sends the request with CONNECT opcode, closing afterwards
    if (send_connect_request(server_pipe_path, client_id) != 0) {
        cleanup_session_pipes();
        return 1;
    }

    req_fd = open(req_fifo_path, O_WRONLY);

    // response file descriptor will be open() read value or -1 if it fails
    resp_fd = (req_fd != -1) ? open(resp_fifo_path, O_RDONLY) : -1;
    if (req_fd == -1 || resp_fd == -1) {
        cleanup_session_pipes();
        return 1;
    }

    char resp_buf[CONNECT_RESP_SIZE];
    if (read_all(resp_fd, resp_buf, sizeof(resp_buf)) != 1 || resp_buf[0] != 0) {
        cleanup_session_pipes();
        return 1;
    }

    size_t num_servers, ram, disk;
    double cpus;
    memcpy(&num_servers, resp_buf + 1, sizeof(size_t));
    memcpy(&ram,         resp_buf + 1 + sizeof(size_t), sizeof(size_t));
    memcpy(&disk,        resp_buf + 1 + 2 * sizeof(size_t), sizeof(size_t));
    memcpy(&cpus,        resp_buf + 1 + 3 * sizeof(size_t), sizeof(double));

    //Print server's specifications to stdout
    pretty_print_cloud_specs(num_servers, ram, disk, cpus);
    return 0;
}


int cloudIst_disconnect(void){
    //TODO close pipes
    printf("Implement me pls\n");
    return 0;
}

int cloudIst_define(VMType vm_type) {
    (void) vm_type;
    //TODO: send define command to the server (through the request pipe) and wait for the response (through the response pipe)
    printf("Implement me pls\n");
    return 0;
}

int cloudIst_reserve(Reservation reservation) {
    (void) reservation;
    //TODO: send reserve command to the server (through the request pipe) and wait for the response (through the response pipe)
    printf("Implement me pls\n");
    return 0;
}

int cloudIst_run(char *reservation_id) {
    (void) reservation_id;
    //TODO: send run/arranca command to the server (through the request pipe) and wait for the response (through the response pipe)
    printf("Implement me pls\n");
    return 0;
}

int cloudIst_list_vms() {
    //TODO: send List command to the server (through the request pipe) and wait for the response (through the response pipe)
    printf("Implement me pls\n");

    //TODO: dont forget to print output to stdout using the format from function print_vm()
    return 0;
}


int send_command(ParsedCommand *cmd) {

    switch (cmd->type) {
        case CMD_DEFINE:
            if (cloudIst_define(cmd->data.vmtype)) {
                fprintf(stderr, "Error defining VM type %s\n", cmd->data.vmtype.id);
            } else {
                fprintf(stdout, "Defined VM %s\n", cmd->data.vmtype.id);
            }
            break;

        case CMD_RESERVE:
            if (cloudIst_reserve(cmd->data.reservation)) {
                fprintf(stderr, "Error making reservation %s\n", cmd->data.reservation.id);
            } else {
                fprintf(stdout, "Reserved %s\n", cmd->data.reservation.id);
            }
            break;

        case CMD_EXECUTE:
            if (cloudIst_run(cmd->data.id)) {
                fprintf(stderr, "Failed to execute reservation %s.\n", cmd->data.id);
            } else {
                printf("Running reservation %s\n", cmd->data.id);
            }
            break;

        case CMD_LIST:
            if (cloudIst_list_vms()) {
                fprintf(stderr, "Failed to list VMs.\n");
            } else {
                printf("show list");
            }
            break;

        case CMD_WAIT:
            if (cmd->data.delay > 0) {
                printf("Waiting...\n");
                struct timespec delay = {
                    .tv_sec = (time_t)(cmd->data.delay / 1000U),
                    .tv_nsec = (long)(cmd->data.delay % 1000U) * 1000000L
                };
                nanosleep(&delay, NULL);
            }
            break;

        case CMD_EMPTY:
            break;

        case CMD_HELP:
            break;

        case CMD_INVALID:
            return 1;

        case EOC:
            return 1;

    }

    return 0;
}
