#include "reservation_timer.h"
 
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
 
#include "constants.h"
 
typedef struct {
  DataCenter *dc;
  unsigned long run_id;
  struct timespec deadline;           // CLOCK_MONOTONIC instant of the timeout
} TimerArgs;
 
static struct timespec deadline_from_now(unsigned int seconds) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  ts.tv_sec += (time_t) seconds;
  return ts;
}
 
// dc->lock must be held. The pointer is only valid until the lock is released.
static Reservation *find_run(DataCenter *dc, unsigned long run_id) {
  for (size_t i = 0; i < dc->num_reservations; i++) {
    if (dc->reservations[i].run_id == run_id)
      return &dc->reservations[i];
  }
  return NULL;
}
 
void reservation_signal_vms(const Reservation *res, int sig) {
  for (size_t k = 0; k < res->num_vms; k++) {
    VM *vm = res->vms[k];
 
    if (vm != NULL && vm->state == VM_STATE_RUNNING && vm->pid > 0)
      kill(vm->pid, sig);
  }
}
 
// dc->lock must be held. Waits until the run no longer exists (all of its VMs
// finished and the reservation was removed) or until `deadline` passes.
//
// pthread_cond_timedwait releases the lock while waiting, so the reservations
// array can change: the reservation is looked up again after every wake-up.
//
// @return the reservation if it still exists at the deadline, NULL if it ended.
static Reservation *wait_for_run_end(DataCenter *dc, unsigned long run_id,
                                     const struct timespec *deadline) {
  Reservation *res;
 
  while ((res = find_run(dc, run_id)) != NULL) {
    int rc = pthread_cond_timedwait(&dc->reservation_cond, &dc->lock, deadline);
 
    if (rc == ETIMEDOUT)
      return find_run(dc, run_id);
  }
 
  return NULL;
}
 
// dc->lock must be held. The signal is only sent if the client that owns the
// reservation still has an active session: otherwise its pid may already
// belong to an unrelated process, and SIGUSR1 terminates by default.
static void notify_client(DataCenter *dc, unsigned int client_id) {
  for (ClientSession *s = dc->sessions; s != NULL; s = s->next) {
    if (s->client_id == client_id && s->pid > 0) {
      kill(s->pid, SIGUSR1);
      return;
    }
  }
}
 
static void *timer_thread(void *arg) {
  TimerArgs *args = (TimerArgs *) arg;
  DataCenter *dc = args->dc;
  unsigned long run_id = args->run_id;
  struct timespec deadline = args->deadline;
  free(args);
 
  pthread_mutex_lock(&dc->lock);
 
  // Sleep until the timeout, or until the reservation finishes by itself.
  Reservation *res = wait_for_run_end(dc, run_id, &deadline);
  if (res == NULL) {
    pthread_mutex_unlock(&dc->lock);
    return NULL;
  }
 
  // Timeout exceeded.
  unsigned int client_id = res->client_id;
  fprintf(stderr, "Reservation %s exceeded its timeout (%us). Terminating its VMs.\n",
          res->id, res->timeout);
 
  reservation_signal_vms(res, SIGTERM);
 
  // The grace period ends early if every VM exits (reservation removed).
  struct timespec grace = deadline_from_now(VM_TERM_GRACE_SECONDS);
  res = wait_for_run_end(dc, run_id, &grace);
 
  if (res != NULL) {
    fprintf(stderr, "Reservation %s: VMs still running after %us, sending SIGKILL.\n",
            res->id, VM_TERM_GRACE_SECONDS);
    reservation_signal_vms(res, SIGKILL);
  }
 
  notify_client(dc, client_id);
 
  pthread_mutex_unlock(&dc->lock);
  return NULL;
}
 
int reservation_timer_start(DataCenter *dc, Reservation *res) {
  TimerArgs *args = malloc(sizeof(*args));
  if (args == NULL)
    return 1;
 
  res->run_id = ++dc->next_run_id;
 
  args->dc = dc;
  args->run_id = res->run_id;
  args->deadline = deadline_from_now(res->timeout);
 
  pthread_t tid;
  if (pthread_create(&tid, NULL, timer_thread, args) != 0) {
    free(args);
    res->run_id = 0;
    return 1;
  }
 
  // Nobody joins it: its resources are released when it returns
  pthread_detach(tid);
  return 0;
}
 