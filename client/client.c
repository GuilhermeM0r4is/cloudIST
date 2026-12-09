#include "parser.h"
#include "api.h"
#include "constants.h"

#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>
#include <signal.h>

static volatile sig_atomic_t sigusr1_received = 0;

/**
 * Sets the atomic flag indicating that the server terminated a reservation
 * due to a timeout, allowing the main loop to clean up and disconnect safely.
 * @param sig A signal SIGUSR1 to turn as received.
 */
static void handle_sigusr1(int sig) {
    (void)sig;
    sigusr1_received = 1;
}

/**
 * Configures signal handling for the client process.
 * Registers an async-signal-safe handler for SIGUSR1 without SA_RESTART
 * so blocking syscalls abort with EINTR on reservation timeout, and ignores SIGPIPE.
 * @return 0 on success, -1 on failure.
 */
static int setup_signals(void) {

    // configuration form to send to kernel so it knows how to act to each signal given to it
    struct sigaction sa;
    // assures the memory residuo from the stack is cleared before usage
    memset(&sa, 0, sizeof(sa));

    /* we're telling it that when SIGUSR1 arrives, we should interrupt the current execution function
       and go to the given one which is handle_sigusr1 that we created */
    sa.sa_handler = handle_sigusr1;

    /* this assures using a mask for the signal that when the handle is working, we can temporarily stop any
       other extra signal that we might receive in the meantime, the sigemptyset initializes it as all empty,
       since this mask can change its logic from each operating system, we have to use the auxiliar function
       and not set it as 0 manually ourselves */
    sigemptyset(&sa.sa_mask);

    sa.sa_flags = 0;    // the flags define the kernel behaviours, assuring SA_RESTART is off

    // sigaction sends the created information directly to the kernel
    if (sigaction(SIGUSR1, &sa, NULL) == -1) {
        perror("Failed to register SIGUSR1 handler");
        return -1;
    }

    if (signal(SIGPIPE, SIG_IGN) == SIG_ERR) {
        perror("Failed to ignore SIGPIPE");
        return -1;
    }

    return 0;
}

void run_commands(int);

int main(int argc, char **argv){
    if (argc != 5 && argc != 6) {
        fprintf(stderr, "Usage: %s <client_id> <request_pipe_path> <response_pipe_path> <register_pipe_path> [.conf_file]\n", argv[0]);
        return 1;
    }

    //stdin by default
    int input_fd = STDIN_FILENO;
    unsigned int client_id;
    const char *req_pipe_path = argv[2];
    const char *resp_pipe_path = argv[3];
    const char *register_pipe_path = argv[4];

    if (argc == 6) {
        const char* dot = strrchr(argv[5], '.');
        if (dot == NULL || dot == argv[5] || strlen(dot) != 5 || strcmp(dot, ".conf") ||
            strlen(argv[5]) > MAX_PATH_SIZE) {
            fprintf(stderr, "The provided .conf file path is not valid. Path: %s\n", argv[5]);
            return 1;
        }

        input_fd = open(argv[5], O_RDONLY);
        if (input_fd == -1) {
            fprintf(stderr, "Failed to open input file. Path: %s\n", argv[5]);
            return 1;
        }
    }

    size_t parsed_long;
    if(parse_size_t_arg(argv[1], &parsed_long)) {
        fprintf(stderr, "client_id must be a number. Got: %s instead.\n", argv[1]);
        return 1;
    }
    client_id = (unsigned int) parsed_long;

    if (setup_signals() != 0) {
        if (input_fd != STDIN_FILENO)
            close(input_fd);
        return 1;
    }

    if (cloudIst_connect(req_pipe_path, resp_pipe_path, register_pipe_path, client_id)) {
        return 1;
    }

    run_commands(input_fd);

    int ret = 0;

    if (cloudIst_disconnect() != 0)
        ret = 1;

    if (sigusr1_received) {
        fprintf(stderr, "Reservation timeout exceeded. Disconnecting from server.\n");
        ret = 1;
    }

    if (close(input_fd) == -1) {
        perror("Error closing input file");
        return 1;
    }

    return ret;
}

void run_commands(int fd) {

    if (fd == STDIN_FILENO) {
        printf("Enter \"H\" to check available commands!\n\n");
        fflush(stdout);
    }

    while (1) {

        // if any timeout ocurrer
        if (sigusr1_received)
            break;

        if (fd == STDIN_FILENO) {
            printf("> ");
            fflush(stdout);
        }

        ParsedCommand cmd = {0};
        parse_cmd(fd, &cmd);

        if (sigusr1_received)
            break;

        if (cmd.type == EOC)
            break;

        if (cmd.type == CMD_INVALID)
            continue;

        if (send_command(&cmd)) {
           //EOC and CMD_INVALID should not be passed to send_command
           break;
        }
    }
}
