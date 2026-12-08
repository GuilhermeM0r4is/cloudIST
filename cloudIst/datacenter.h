#ifndef DATACENTER__H
#define DATACENTER__H
 
#include <stdio.h>
#include <sys/types.h>
#include <pthread.h>
 
#include "resources.h"
#include "../common/constants.h"
#include "../common/filesystem.h"
#include "../common/common.h"
 
 
/**
 * Active client session. The node lives inside the worker's Session (on its
 * stack) and is linked in dc->sessions between datacenter_register_session()
 * and datacenter_unregister_session(). It lets the server know, at any time,
 * whether a client is still connected and which pid to notify (SIGUSR1).
 */
typedef struct ClientSession {
    unsigned int client_id;
    pid_t pid;                       // pid sent by the client in the connect.
    struct ClientSession *next;
} ClientSession;
 
typedef struct DataCenter {
    Server *servers;                 // List of Servers.
    size_t num_servers;              // Number of Servers.
 
    pthread_mutex_t lock;     // Protects shared DataCenter state, including running.
 
    VMType vm_types[MAX_VM_TYPES];
    size_t num_vm_types;
 
    Reservation reservations[MAX_RESERVATIONS];
    size_t num_reservations;
 
    int running;                 
    pthread_t waiter_tid;
 
    size_t local_cores;
 
    pthread_cond_t reservation_cond;  // Broadcast (with lock held) whenever a reservation is removed.
                                      // Timer threads wait on it. Uses CLOCK_MONOTONIC.
    ClientSession *sessions;          // Active client sessions. Protected by lock.
    unsigned long next_run_id;        // Last run_id handed out. Protected by lock.
} DataCenter;
/**
 * Thread-safe printf: prints to stdout while holding the print lock
 * and flushes stdout before returning.
 *
 * Must not be called by a child process after fork().
 *
 * @param format printf-style format string.
 */
void datacenter_printf(const char *format, ...)
    __attribute__((format(printf, 1, 2)));
 
/**
 * Initializes a Data Center.
 *
 * @param dc DataCenter being initialized.
 * 
 * @return 0 on success.
 * @return 1 on error.
 */
int datacenter_init(DataCenter *dc);
 
/**
 * Stops the VM waiter, waits for running VMs to finish, and frees the
 * Data Center's allocated resources.
 *
 * @param dc DatacCenter being destroyed.
 */
void datacenter_destroy(DataCenter *dc);
 
/**
 * Prepares a Data Center to serve clients: validates the configuration and
 * allocates the list of Servers, all with the given resources.
 *
 * @param dc Pointer to Datacenter being configured.
 * @param num_servers Number of Servers in the Data Center.
 * @param resources Pointer to resources of every PC on the Datacenter.
 * @param local_cores Number of local machine cores selected for CloudIST.
 *
 * @return 0 on success.
 * @return 1 on error.
 */
int datacenter_setup(DataCenter *dc, size_t num_servers, Resources *resources, size_t local_cores);
 
/**
 * Defines a VM for the Data Center
 *
 * @param dc Pointer to a Data Center.
 * @param type Pointer to VM type.
 * 
 * @return 0 on success.
 * @return 1 on error.
 */
int datacenter_define_VM(DataCenter *dc, struct VMType *type);
 
/**
 * Reserves a set of VMs for a given reservation.
 *
 * @param dc Pointer to a Data Center.
 * @param reservation Pointer to a Reservation.
 * @param client_id Id of the client that owns the reservation.
 * 
 * @return 0 on success.
 * @return 1 on error.
 */
int datacenter_reserve(DataCenter *dc, Reservation *reservation, unsigned int client_id);
 
/**
 * Lists the current state of the Data Center.
 *
 * @param dc Pointer to a Data Center.
 * 
 * @return 0 on success.
 * @return 1 on error.
 */
int datacenter_list(DataCenter *dc);
 
/**
 * Executes a reservation, launching the VMs.
 *
 * @param dc Pointer to a Data Center.
 * @param reservation_id ID of the reservation to execute.
 * 
 * @return 0 on success.
 * @return 1 on error.
 */
int datacenter_execute(DataCenter *dc, const char *reservation_id);
 
/**
 * Executes a delay command.
 * 
 * @param delay_ms Delay in ms.
 */
void datacenter_wait(unsigned int delay_ms);
 
/**
 * Registers an active client session, so that the server can notify the
 * client (SIGUSR1) if its reservation exceeds the timeout.
 *
 * @param dc Pointer to a Data Center.
 * @param s Session node (client_id and pid already filled in). Must remain
 *          valid until datacenter_unregister_session().
 */
void datacenter_register_session(DataCenter *dc, ClientSession *s);
 
/**
 * Removes a client session registered with datacenter_register_session().
 *
 * @param dc Pointer to a Data Center.
 * @param s Session node to remove.
 */
void datacenter_unregister_session(DataCenter *dc, ClientSession *s);
 
#endif // DATACENTER__H