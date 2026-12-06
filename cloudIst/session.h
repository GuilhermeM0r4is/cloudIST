#ifndef SESSION__H
#define SESSION__H
 
#include "datacenter.h"
#include "session_buffer.h"

/**
 * Send a connection response to the client.
 *
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int send_connect_response(Session *s);

/**
 * Handle a define request from the client.
 *
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_define(Session *s);

/**
 * Handle a reserve request from the client.
 * 
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_reserve(Session *s);

/**
 * Handle a run request from the client.
 * 
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_run(Session *s);

/**
 * Handle a list request from the client.
 * 
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_list(Session *s);

/**
 * Handle a session with a client. Opens the FIFOs, responds to the connect request, and processes
 * the requests (define, reserve, run, list) until disconnect or the client disappears (EOF on
 * the request FIFO). At the end, it frees the session state: cancels the reservation
 * 
 * if it's not in execution, without touching the VMs in execution or the defined VM types.
 * 
 *
 * @param dc Data Center shared by all sessions.
 * @param req Requests (names of the FIFOs and client ID).
 */
void session_run(DataCenter *dc, const SessionRequest *req);
 
#endif // SESSION__H