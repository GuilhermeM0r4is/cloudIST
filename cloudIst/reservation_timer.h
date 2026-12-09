#ifndef RESERVATION_TIMER__H
#define RESERVATION_TIMER__H

#include "datacenter.h"

#ifdef __APPLE__
#define TIMER_CLOCK_ID CLOCK_REALTIME
#else
#define TIMER_CLOCK_ID CLOCK_MONOTONIC
#endif

/**
 * Starts the timer that enforces a reservation's maximum run time
 * (Exercise 2). Must be called with dc->lock held, right after the
 * reservation's VMs were launched.
 *
 * A detached thread is created. If the reservation is still running
 * res->timeout seconds later, the thread:
 *   1. sends SIGTERM to the VMs that are still running;
 *   2. waits up to VM_TERM_GRACE_SECONDS for them to finish;
 *   3. sends SIGKILL to the VMs that survived;
 *   4. sends SIGUSR1 to the client that owns the reservation, if that
 *      client still has an active session.
 * If every VM finishes before the timeout, the thread just exits.
 *
 * Assigns a new res->run_id, which identifies this execution (the
 * reservation cannot be tracked by pointer: the reservations array is
 * shifted whenever one is removed).
 *
 * @param dc Pointer to the Data Center (dc->lock must be held).
 * @param res Reservation that was just started (RES_STATE_RUNNING).
 *
 * @return 0 on success.
 * @return 1 if the thread could not be created.
 */
int reservation_timer_start(DataCenter *dc, Reservation *res);

/**
 * Sends a signal to every VM of the reservation that is still running.
 * Must be called with dc->lock held (VMs that already terminated are removed
 * from the reservation under that lock, so their pids are never signalled).
 *
 * @param res Reservation whose VMs are signalled.
 * @param sig Signal to send (e.g. SIGTERM, SIGKILL).
 */
void reservation_signal_vms(const Reservation *res, int sig);

#endif // RESERVATION_TIMER__H
