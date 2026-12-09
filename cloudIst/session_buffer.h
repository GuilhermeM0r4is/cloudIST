#ifndef SESSION_BUFFER__H
#define SESSION_BUFFER__H
 
#include <pthread.h>
#include <stddef.h>
#include <sys/types.h>
 
#include "../common/constants.h"
 
/**
 * Request for starting a session, already extracted from the OP_CONNECT message read from the
 * registration FIFO. It is the item that circulates in the producer-consumer buffer.
 */
typedef struct {
  char req_pipe_path[MAX_PIPE_PATH_LENGTH];
  char resp_pipe_path[MAX_PIPE_PATH_LENGTH];
  unsigned int client_id;
  pid_t client_pid;               // pid of the client, target of SIGUSR1 (Exercise 2)
} SessionRequest;
 
/**
 * Buffer circular produtor-consumidor.
 *
 * - capacity == max_clients.
 * - 'count'  = requests waiting for a worker.
 * - 'active' = requests waiting + sessions in progress. The producer (host
 *   task) blocks while active == capacity, which is exactly the
 *   "already has <max_clients> active sessions, should block" from the statement.
 *   Since active >= count, the buffer never overflows.
 */
typedef struct {
  SessionRequest *slots;
  size_t capacity;
  size_t head;                    // next position to read
  size_t tail;                    // next position to write
  size_t count;
  size_t active;
  int closed;
 
  pthread_mutex_t lock;
  pthread_cond_t can_put;         // free slots for new requests
  pthread_cond_t can_get;         // requests waiting for a worker
} SessionBuffer;
 
/** @return 0 on success, 1 on error. */
int sb_init(SessionBuffer *b, size_t capacity);
 
/** Only call after all tasks have finished. */
void sb_destroy(SessionBuffer *b);
 
/**
 * (Host) Inserts a request. Blocks while there are max_clients
 * active sessions.
 *
 * @return 0 on success, 1 if the buffer was closed (sb_close).
 */
int sb_put(SessionBuffer *b, const SessionRequest *req);
 
/**
 * (Worker) Extracts a request. Blocks while there are no requests.
 *
 * @return 0 on success, 1 if the buffer was closed and is empty.
 */
int sb_get(SessionBuffer *b, SessionRequest *out);
 
/**
 * (Worker) Call when the session is done; releases a slot and
 * wakes up the host if it is blocked.
 */
void sb_session_done(SessionBuffer *b);
 
/** Wakes up all blocked tasks; put/get will start returning 1. */
void sb_close(SessionBuffer *b);
 
#endif // SESSION_BUFFER__H