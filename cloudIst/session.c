#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
 
#include "../common/filesystem.h"
#include "datacenter_utils.h"
#include "../client/api.h"
#include "session.h"
#include "constants.h"
 
// Handlers for each operation code. Return -1 on error, 0 on success
static char to_result(int rc) {
  return rc == 0 ? RESULT_OK : RESULT_ERROR;
}
 
static int send_result(Session *s, char result) {
  return write_all(s->resp_fd, &result, sizeof(result)) == 1 ? 0 : -1;
}
 
// Garantees that the id/name received ends with '\0'
static void terminate(char *buf, size_t size) {
  buf[size - 1] = '\0';
}
 
// Copies a string to a fixed-size buffer, ensuring null-termination
// If the source string is longer than the destination buffer, it will be truncated
static void put_string(char *dst, size_t size, const char *src) {
  size_t len = strnlen(src, size);
  memcpy(dst, src, len);
}
 
/* ------------------------------------------------------------------ */
 
/**
 * Send a connection response to the client.
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int send_connect_response(Session *s) {
  DataCenter *dc = s->dc;
  char msg[sizeof(char) + 3 * sizeof(size_t) + sizeof(double)];
  size_t off = 0;
 
  char result = 0;
  size_t num_servers = dc->num_servers;
  size_t ram = dc->servers[0].total.ram;
  size_t disk = dc->servers[0].total.disk;
  double cpu = dc->servers[0].total.cpu;
 
  memcpy(msg + off, &result, sizeof(result));           off += sizeof(result);
  memcpy(msg + off, &num_servers, sizeof(num_servers)); off += sizeof(num_servers);
  memcpy(msg + off, &ram, sizeof(ram));                 off += sizeof(ram);
  memcpy(msg + off, &disk, sizeof(disk));               off += sizeof(disk);
  memcpy(msg + off, &cpu, sizeof(cpu));                 off += sizeof(cpu);
 
  return write_all(s->resp_fd, msg, off) == 1 ? 0 : -1;
}
 
/**
 * Handle a define request from the client.
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_define(Session *s) {
  VMType type;
  size_t ram;
  size_t disk;
  double cpu;
 
  memset(&type, 0, sizeof(type));
 
  if (read_all(s->req_fd, type.id, sizeof(type.id)) != 1 ||
      read_all(s->req_fd, type.input_folder, sizeof(type.input_folder)) != 1 ||
      read_all(s->req_fd, type.exec_path, sizeof(type.exec_path)) != 1 ||
      read_all(s->req_fd, &ram, sizeof(ram)) != 1 ||
      read_all(s->req_fd, &disk, sizeof(disk)) != 1 ||
      read_all(s->req_fd, &cpu, sizeof(cpu)) != 1)
    return -1;
 
  terminate(type.id, sizeof(type.id));
  terminate(type.input_folder, sizeof(type.input_folder));
  terminate(type.exec_path, sizeof(type.exec_path));
  type.required.ram = ram;
  type.required.disk = disk;
  type.required.cpu = cpu;
 
  // The VM type is defined in the data center, and the result is sent back to the client
  return send_result(s, to_result(datacenter_define_VM(s->dc, &type)));
}
 
/**
 * Handle a reserve request from the client.
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_reserve(Session *s) {
  Reservation res;
  size_t items_count;
 
  memset(&res, 0, sizeof(res));
 
  if (read_all(s->req_fd, res.id, sizeof(res.id)) != 1 ||
      read_all(s->req_fd, &res.timeout, sizeof(res.timeout)) != 1 ||
      read_all(s->req_fd, &items_count, sizeof(items_count)) != 1)
    return -1;
 
  terminate(res.id, sizeof(res.id));
 
  // If the number of items exceeds the maximum allowed, return an error
  if (items_count > MAX_RESERVATIONS_ITEMS)
    return -1;
 
  for (size_t i = 0; i < items_count; i++) {
    ReservationItem *item = &res.items[i];
 
    if (read_all(s->req_fd, item->vm_type_id, sizeof(item->vm_type_id)) != 1 ||
        read_all(s->req_fd, &item->amount, sizeof(item->amount)) != 1 ||
        read_all(s->req_fd, &item->server_id, sizeof(item->server_id)) != 1)
      return -1;
 
    terminate(item->vm_type_id, sizeof(item->vm_type_id));
  }
  res.items_count = items_count;
 
  // Reservations are per session, so if the session already has a reservation, return an error
  if (items_count == 0 || s->has_reservation)
    return send_result(s, RESULT_ERROR);
 
  int rc = datacenter_reserve(s->dc, &res, s->client_id);
 
  if (rc == 0) {
    s->has_reservation = 1;
    memcpy(s->reservation_id, res.id, sizeof(s->reservation_id));
  }
 
  return send_result(s, to_result(rc));
}
 
/**
 * Handle a run request from the client.
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_run(Session *s) {
  char id[MAX_STRING_SIZE];
 
  if (read_all(s->req_fd, id, sizeof(id)) != 1)
    return -1;
 
  terminate(id, sizeof(id));
 
  // A client can only run a reservation if it has one and the id matches the reservation id
  if (!s->has_reservation ||
      strncmp(id, s->reservation_id, MAX_STRING_SIZE) != 0)
    return send_result(s, RESULT_ERROR);
 
  return send_result(s, to_result(datacenter_execute(s->dc, id)));
}
 
/**
 * Handle a list request from the client.
 * @param s Session pointer.
 * @return 0 on success, -1 on error.
 */
static int handle_list(Session *s) {
  DataCenter *dc = s->dc;
 
  // The lock is held while preparing the list of VMs to ensure consistency
  pthread_mutex_lock(&dc->lock);
 
  size_t num_vms = 0;
  for (size_t i = 0; i < dc->num_servers; i++)
    num_vms += dc->servers[i].num_hosted_vms;
 
  size_t size = sizeof(char) + sizeof(size_t) + num_vms * LIST_ENTRY_SIZE;
  char *msg = calloc(1, size);
 
  if (msg == NULL) {
    pthread_mutex_unlock(&dc->lock);
    return send_result(s, RESULT_ERROR);
  }
 
  size_t off = 0;
  msg[off] = RESULT_OK;                                 off += sizeof(char);
  memcpy(msg + off, &num_vms, sizeof(num_vms));         off += sizeof(num_vms);
 
  for (size_t i = 0; i < dc->num_servers; i++) {
    Server *server = &dc->servers[i];
 
    for (size_t j = 0; j < server->num_hosted_vms; j++) {
      VM *vm = server->hosted_vms[j];
      int client_id = vm->client_id;
      size_t server_id = server->id;
      char state = (char) vm->state;
 
      put_string(msg + off, MAX_VM_ID_STRING, vm->id);
      off += MAX_VM_ID_STRING;
      put_string(msg + off, MAX_STRING_SIZE, vm->type->id);
      off += MAX_STRING_SIZE;
      memcpy(msg + off, &client_id, sizeof(client_id)); off += sizeof(client_id);
      memcpy(msg + off, &server_id, sizeof(server_id)); off += sizeof(server_id);
      memcpy(msg + off, &state, sizeof(state));         off += sizeof(state);
    }
  }
 
  pthread_mutex_unlock(&dc->lock);
 
  int rc = write_all(s->resp_fd, msg, off) == 1 ? 0 : -1;
  free(msg);
  return rc;
}
 
/* ------------------------------------------------------------------ */
 
void session_run(DataCenter *dc, const SessionRequest *req) {
  Session s;
  memset(&s, 0, sizeof(s));
  s.dc = dc;
  s.client_id = req->client_id;
  s.client_pid = req->client_pid;
 
  // Mirrored order of the client (req first, resp afterwards), else there is
  // a deadlock: open() of a FIFO blocks until the other side opens it.
  // O_CLOEXEC: the VMs are initialized with fork+exec ; without this
  // the child would inherit the file descriptors and the FIFO would never close
  s.req_fd = open(req->req_pipe_path, O_RDONLY | O_CLOEXEC);
  if (s.req_fd == -1) {
    perror("Failed to open client request pipe");
    return;
  }
 
  s.resp_fd = open(req->resp_pipe_path, O_WRONLY | O_CLOEXEC);
  if (s.resp_fd == -1) {
    perror("Failed to open client response pipe");
    close(s.req_fd);
    return;
  }
 
  // From now on the client has an active session: it can be notified (SIGUSR1)
  // if its reservation exceeds the timeout.
  s.link.client_id = s.client_id;
  s.link.pid = s.client_pid;
  datacenter_register_session(dc, &s.link);
 
  if (send_connect_response(&s) == 0) {
    int rc = 0;
 
    while (rc == 0) {
      char op;
 
      // EOF/error: the client disappeared (ex.: kill -9). Treated as a disconnect
      if (read_all(s.req_fd, &op, sizeof(op)) != 1)
        break;
 
      switch (op) {
        case DEFINE:     rc = handle_define(&s);  break;
        case RESERVE:    rc = handle_reserve(&s); break;
        case EXE:        rc = handle_run(&s);     break;
        case LIST:       rc = handle_list(&s);    break;
        case DISCONNECT: rc = -1;                 break;
        default:            rc = -1;                 break;
      }
    }
  }
 
  // End of session (disconnect, EOF or error). The reservation is only canceled if it's not
  // in execution; the VMs in execution continue and the VM types remain.
  if (s.has_reservation)
    reservation_cancel_pending(dc, s.reservation_id, s.client_id);
 
  // The client is gone: no one to notify anymore.
  datacenter_unregister_session(dc, &s.link);
 
  close(s.req_fd);
  close(s.resp_fd);
}
 