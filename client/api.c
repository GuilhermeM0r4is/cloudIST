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
#include "constants.h"
#include "../common/ipc_utils.h"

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

void print_vm(char * vm_id, char * vm_type_id, int client_id, size_t server_id, char vm_state) {

    // in protocol but not in display examples, so we have to set is as void
    (void) client_id;
    printf("VM ID : %s | VM Type: %s | Server ID: %zu | State: %s\n",
                vm_id,
                vm_type_id,
                server_id,
                convert_vm_state_to_string((VMState) vm_state));
}
}

/**
 * Closes active session file descriptors and removes both client FIFOs.
 * @return 0 if all cleanup steps succeeded, 1 if any failed.
 */
static int cleanup_session_pipes(void) {

    // bitwise comparator to assure if anything fails we return 1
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

    // assures that the FIFO opening went right and the file descriptor has the given value
    int server_fd = open(server_pipe_path, O_WRONLY);
    if (server_fd == -1) {
        return 1;
    }

    // we can define this buffer as {0} since we only need it here
    char req_buf[CONNECT_REQ_SIZE] = {0};
    size_t offset = 0;
    char op = (char)CONNECT;
    pid_t client_pid = getpid();

    // gathers all fields into the req_buffer, advancing the offset as we fill it
    pack_field(req_buf, &offset, &op, sizeof(char), sizeof(char));
    pack_field(req_buf, &offset, req_fifo_path, strlen(req_fifo_path), MAX_PIPE_PATH_LENGTH);
    pack_field(req_buf, &offset, resp_fifo_path, strlen(resp_fifo_path), MAX_PIPE_PATH_LENGTH);
    pack_field(req_buf, &offset, &client_id, sizeof(unsigned int), sizeof(unsigned int));
    pack_field(req_buf, &offset, &client_pid, sizeof(pid_t), sizeof(pid_t));

    // takes the buffer with all the information and tries to write all with less syscalls as possible
    int status = (write_all(server_fd, req_buf, sizeof(req_buf)) == 1) ? 0 : 1;
    close(server_fd);
    return status;
}

int cloudIst_connect(char const* req_pipe_path, char const* resp_pipe_path,
                    char const* server_pipe_path, unsigned int client_id) {

    if (!req_pipe_path || !resp_pipe_path || !server_pipe_path) {
        return 1;
    }

    if (strlen(req_pipe_path) >= MAX_PIPE_PATH_LENGTH ||
        strlen(resp_pipe_path) >= MAX_PIPE_PATH_LENGTH) {
        fprintf(stderr, "FIFO path too long.\n");
        return 1;
    }

    // takes the path into the static global variable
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

    /* reads all info from the server request previously sent to have the values of
       the different components afterwards */
    char resp_buf[CONNECT_RESP_SIZE];
    if (read_all(resp_fd, resp_buf, sizeof(resp_buf)) != 1 || resp_buf[0] != 0) {
        cleanup_session_pipes();
        return 1;
    }

    size_t num_servers, ram, disk;
    double cpus;
    // Copies from the buffer into the variable
    memcpy(&num_servers, resp_buf + 1, sizeof(size_t));
    memcpy(&ram,         resp_buf + 1 + sizeof(size_t), sizeof(size_t));
    memcpy(&disk,        resp_buf + 1 + 2 * sizeof(size_t), sizeof(size_t));
    memcpy(&cpus,        resp_buf + 1 + 3 * sizeof(size_t), sizeof(double));

    //Print server's specifications to stdout
    pretty_print_cloud_specs(num_servers, ram, disk, cpus);
    return 0;
}

int cloudIst_disconnect(void) {
    if (req_fd == -1) {
        return 1;
    }
    char op = (char)DISCONNECT;

    // gets the result of the write the disconnect into the fd
    if (write_all(req_fd, &op, sizeof(char)) != 1) {
        cleanup_session_pipes();
        return 1;
    }
    if (cleanup_session_pipes() == 1) {
        return 1;
    }
    return 0;
}

/**
 * Sends a serialized request buffer to the server and reads a 1-byte status reply.
 * @param req_buf Pointer to the serialized request buffer.
 * @param req_len Total byte length of the request buffer.
 * @return 0 if the server replied with success (0), 1 on IPC or server error.
 */
static int send_request_get_status(const void *req_buf, size_t req_len) {
    if (req_fd == -1 || resp_fd == -1) {
        return 1;
    }
    if (write_all(req_fd, req_buf, req_len) != 1) {
        return 1;
    }

    // creates a one byte value that allows read to work
    char result = 1;
    if (read_all(resp_fd, &result, sizeof(char)) != 1) {
        return 1;
    }
    // if read_all() fully worked, then result is now none
    return (result == 0) ? 0 : 1;
}

int cloudIst_define(VMType vm_type) {
    if (strlen(vm_type.id) >= MAX_STRING_SIZE || strlen(vm_type.input_folder) >= MAX_PATH_SIZE
        || strlen(vm_type.exec_path) >= MAX_PATH_SIZE) {
        return 1;
    }

    char op = (char)DEFINE;
    char req_buf[DEFINE_REQ_SIZE] = {0};
    size_t offset = 0;

    // pack_field(): copies a field into a serialized buffer and advances the byte offset.
    pack_field(req_buf, &offset, &op, sizeof(char), sizeof(char));  //opcode
    pack_field(req_buf, &offset, vm_type.id, strlen(vm_type.id), MAX_STRING_SIZE);
    pack_field(req_buf, &offset, vm_type.input_folder, strlen(vm_type.input_folder), MAX_PATH_SIZE);
    pack_field(req_buf, &offset, vm_type.exec_path, strlen(vm_type.exec_path), MAX_PATH_SIZE);
    pack_field(req_buf, &offset, &vm_type.required.ram, sizeof(size_t), sizeof(size_t));
    pack_field(req_buf, &offset, &vm_type.required.disk, sizeof(size_t), sizeof(size_t));
    pack_field(req_buf, &offset, &vm_type.required.cpu, sizeof(double), sizeof(double));

    return send_request_get_status(req_buf, sizeof(req_buf));
}

int cloudIst_reserve(Reservation reservation) {
    if (reservation.items_count == 0 || reservation.items_count > MAX_RESERVATIONS_ITEMS
        || strlen(reservation.id) >= MAX_STRING_SIZE) {
        return 1;
    }

    // value to allow allocation, and to be sent to request function
    size_t total_len = RESERVE_HDR_SIZE + (reservation.items_count * RESERVE_ITEM_SIZE);
    char *req_buf = calloc(1, total_len);
    if (!req_buf) {     // assures the allocation worked
        return 1;
    }

    char op = (char)RESERVE;
    size_t offset = 0;

    pack_field(req_buf, &offset, &op, sizeof(char), sizeof(char));
    pack_field(req_buf, &offset, reservation.id, strlen(reservation.id), MAX_STRING_SIZE);
    pack_field(req_buf, &offset, &reservation.timeout, sizeof(unsigned int), sizeof(unsigned int));
    pack_field(req_buf, &offset, &reservation.items_count, sizeof(size_t), sizeof(size_t));

    // for each item, we have to add into the buffer the vm type, amounts and server id
    for (size_t i = 0; i < reservation.items_count; i++) {

        pack_field(req_buf, &offset, reservation.items[i].vm_type_id,
                    strlen(reservation.items[i].vm_type_id), MAX_STRING_SIZE);
        pack_field(req_buf, &offset, &reservation.items[i].amount, sizeof(size_t), sizeof(size_t));
        pack_field(req_buf, &offset, &reservation.items[i].server_id, sizeof(size_t), sizeof(size_t));
    }

    /* the reason as to why here we save the result as a variable instead of returning it is
       because we have to free() the memory after the calloc() call up there */
    int ret = send_request_get_status(req_buf, total_len);
    free(req_buf);
    return ret;
}

int cloudIst_run(char *reservation_id) {
    if (!reservation_id || strlen(reservation_id) >= MAX_STRING_SIZE) {
        return 1;
    }

    char op = (char)EXE;
    char req_buf[RUN_REQ_SIZE] = {0};
    size_t offset = 0;

    pack_field(req_buf, &offset, &op, sizeof(char), sizeof(char));  //opcode
    pack_field(req_buf, &offset, reservation_id, strlen(reservation_id), MAX_STRING_SIZE);

    return send_request_get_status(req_buf, sizeof(req_buf));
}

/**
 * Unpacks and prints each VM record from a serialized response buffer.
 * @param list_buf Buffer containing num_vms consecutive VM entries.
 * @param num_vms Number of VM entries in list_buf.
 */
static void print_vm_list(const char *list_buf, size_t num_vms) {
    size_t offset = 0;

    // a small loop to go over all vms to print each one of them
    for (size_t i = 0; i < num_vms; i++) {

        // defines all variables to use for the memcopy of each vm
        char vm_id[MAX_VM_ID_STRING] = {0};
        char vm_type_id[MAX_STRING_SIZE] = {0};
        int client_id = 0;
        size_t server_id = 0;
        char vm_state = 0;

        memcpy(vm_id, list_buf + offset, MAX_VM_ID_STRING);
        offset += MAX_VM_ID_STRING;
        memcpy(vm_type_id, list_buf + offset, MAX_STRING_SIZE);
        offset += MAX_STRING_SIZE;
        memcpy(&client_id, list_buf + offset, sizeof(int));
        offset += sizeof(int);
        memcpy(&server_id, list_buf + offset, sizeof(size_t));
        offset += sizeof(size_t);
        memcpy(&vm_state, list_buf + offset, sizeof(char));
        offset += sizeof(char);

        print_vm(vm_id, vm_type_id, client_id, server_id, vm_state);
    }
}

int cloudIst_list_vms() {
    // sends only the list request to server
    char op = (char)LIST;
    if (send_request_get_status(&op, sizeof(char)) != 0) {
        return 1;
    }

    // reads the response to get the ammount of vms from the server
    size_t num_vms = 0;
    if (read_all(resp_fd, &num_vms, sizeof(size_t)) != 1) {
        return 1;
    }
    if (num_vms == 0) {     // there's no need to list any vms
        return 0;
    }

    /* buffer with all the allocation size * quantity of the vms to read
       afterwards trying to use the least ammount of syscalls */
    char *list_buf = malloc(num_vms * LIST_ITEM_SIZE);
    if (!list_buf) {
        return 1;
    }

    if (read_all(resp_fd, list_buf, num_vms * LIST_ITEM_SIZE) != 1) {
        free(list_buf);
        return 1;
    }

    // uses the auxiliar function to print all vms, and frees the malloc
    print_vm_list(list_buf, num_vms);
    free(list_buf);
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
            }
            else {
                printf("show list\n");    // <- do we have to delete this?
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
