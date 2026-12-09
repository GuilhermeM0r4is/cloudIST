#ifndef SESSION__H
#define SESSION__H
 
#include "datacenter.h"
#include "session_buffer.h"
 
typedef struct {
  DataCenter *dc;
  unsigned int client_id;
  pid_t client_pid;                    // pid sent by the client in the connect (target of SIGUSR1)
  ClientSession link;                  // entry in dc->sessions while the session is active
  int req_fd;
  int resp_fd;
  int has_reservation;                 // only 1 reservation per session
  char reservation_id[MAX_STRING_SIZE];
} Session;
 
/**
 * Handle a session with a client. Opens the FIFOs, responds to the connect request, and processes
 * the requests (define, reserve, run, list) until disconnect or the client disappears (EOF on
 * the request FIFO). At the end, it frees the session state: cancels the reservation
 * if it's not in execution, without touching the VMs in execution or the defined VM types.
 *
 * @param dc Data Center shared by all sessions.
 * @param req Requests (names of the FIFOs and client ID).
 */
void session_run(DataCenter *dc, const SessionRequest *req);
 
#endif // SESSION__H
 