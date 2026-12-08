#include "datacenter.h"
#include "datacenter_utils.h"
#include "reservation_timer.h"
 
#include <stdio.h>
#include <stdarg.h>
#include <time.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/wait.h>
#include <sys/types.h>
#include <dirent.h>
#include <unistd.h>
 
static pthread_mutex_t print_lock = PTHREAD_MUTEX_INITIALIZER;
 
void datacenter_printf(const char *format, ...) {
  va_list args;
 
  pthread_mutex_lock(&print_lock);
 
  va_start(args, format);
  vprintf(format, args);
  va_end(args);
 
  fflush(stdout);
 
  pthread_mutex_unlock(&print_lock);
}
 
void * datacenter_vm_wait_thread(void *arg) {
  DataCenter *dc = (DataCenter *) arg;
 
  while (1) {
    // Read running under the same lock used when shutdown changes it
    pthread_mutex_lock(&dc->lock);
    int should_stop = !dc->running;
    pthread_mutex_unlock(&dc->lock);
 
    if (should_stop)
      break;
 
    int wstatus = 0;
    pid_t term_pid = waitpid(-1, &wstatus, 0);
 
    if (term_pid == -1 && errno == EINTR)
      continue;
 
    if (term_pid > 0) {
      vm_destroy(dc, term_pid);
    } else if (errno == ECHILD) {
      // No child is available; pause to avoid spinning while the waiter is idle
      // There's a better way to do this, but it requires more complex synchronization
      sleep(1);
    } else {
      perror("Failed to wait for VM");
      sleep(1);
    }
  }
 
  // Go backwards through the reservations to wait for all VMs to finish, since
  // removing reservations from the front of the list will shift the remaining reservations down
  size_t i = dc->num_reservations;
  while (i > 0) {
    i--;
    wait_for_all_vms(dc, &dc->reservations[i]);
  }
 
  return NULL;
}
// Destroys a VM and cleans up its resources, main function is to be called by the waiter thread when a VM
// process terminates. It will also clean up the reservation if all VMs have terminated
int datacenter_init(DataCenter *dc) {
  dc->servers = NULL;
  dc->num_servers = 0;
  dc->num_vm_types = 0;
  dc->num_reservations = 0;
  dc->sessions = NULL;
  dc->next_run_id = 0;
 
  int init_error = pthread_mutex_init(&dc->lock, NULL);
  if (init_error != 0) {
    fprintf(stderr, "Failed to initialize Data Center mutex: %s\n",
            strerror(init_error));
    return 1;
  }
 
  // Timer threads sleep on this condition until a timeout, so it uses the
  // monotonic clock: changes to the wall clock must not affect the timeouts.
  pthread_condattr_t cond_attr;
  init_error = pthread_condattr_init(&cond_attr);
  if (init_error == 0) {
    init_error = pthread_condattr_setclock(&cond_attr, CLOCK_MONOTONIC);
    if (init_error == 0)
      init_error = pthread_cond_init(&dc->reservation_cond, &cond_attr);
    pthread_condattr_destroy(&cond_attr);
  }
  if (init_error != 0) {
    fprintf(stderr, "Failed to initialize Data Center condition variable: %s\n",
            strerror(init_error));
    pthread_mutex_destroy(&dc->lock);
    return 1;
  }
 
  dc->running = 1;
  init_error = pthread_create(&dc->waiter_tid, NULL, datacenter_vm_wait_thread, (void*) dc);
  if (init_error != 0) {
    fprintf(stderr, "Failed to create VM waiting thread: %s\n",
            strerror(init_error));
    pthread_cond_destroy(&dc->reservation_cond);
    pthread_mutex_destroy(&dc->lock);
    return 1;
  }
 
  return 0;
}
 
// Stops the VM waiter, waits for running VMs to finish, and frees the Data Center's allocated resources
void datacenter_destroy(DataCenter *dc) {
  // Set the stop flag under the lock so the waiter sees it consistently
  pthread_mutex_lock(&dc->lock);
  dc->running = 0;
  pthread_mutex_unlock(&dc->lock);
 
  pthread_join(dc->waiter_tid, NULL);
 
  for (size_t i = 0; i < dc->num_servers; i++) {
    for(size_t j = 0; j < dc->servers[i].num_hosted_vms; j++){
      free(dc->servers[i].hosted_vms[j]);
    }
  }
  free(dc->servers);
  pthread_cond_destroy(&dc->reservation_cond);
  pthread_mutex_destroy(&dc->lock);
}
// Sets up the Data Center with the given number of servers, each with the specified resources
int datacenter_setup(DataCenter *dc, size_t num_servers, Resources *resources, size_t local_cores) {
  if (num_servers == 0 || resources->ram == 0 || resources->disk == 0 || resources->cpu <= 0.0) {
    fprintf(stderr, "Invalid configuration values.\n");
    return 1;
  }
 
  dc->servers = (Server*)malloc(num_servers*sizeof(Server));
 
  if(dc->servers == NULL){
    fprintf(stderr, "Failed to allocate memory for servers.\n");
    return 1;
  }
 
  for (size_t i = 0; i < num_servers; i++) {
    dc->servers[i].id = i+1;
    dc->servers[i].total = *resources;
    dc->servers[i].available = *resources;
    dc->servers[i].num_hosted_vms = 0;
  }
 
  dc->num_servers = num_servers;
  dc->local_cores = local_cores;
 
  return 0;
}
 
// Destroys a VM and cleans up its resources, main function is to be called by the waiter thread when a VM
int datacenter_define_VM(DataCenter *dc, VMType *type){
    if (!file_exists(type->exec_path)) {
        fprintf(stderr, "Invalid executable path %s.\n", type->exec_path);
        return 1;
    }
 
    if (!path_exists(type->input_folder)) {
        fprintf(stderr, "Invalid input folder %s.\n", type->input_folder);
        return 1;
    }
 
    pthread_mutex_lock(&dc->lock);
    if(VMType_exists(dc, type->id) != NULL){
        pthread_mutex_unlock(&dc->lock);
        fprintf(stderr, "VM type with id %s already exists.\n", type->id);
        return 1;
    }
 
    if(dc->num_vm_types >= MAX_VM_TYPES){
        pthread_mutex_unlock(&dc->lock);
        fprintf(stderr, "Maximum of VM types reached.\n");
        return 1;
    }
 
    dc->vm_types[dc->num_vm_types++] = *type;
 
    pthread_mutex_unlock(&dc->lock);
 
    return 0;
}
 
// Reserve
int datacenter_reserve(DataCenter *dc, Reservation *reservation, unsigned int client_id) {
    if(reservation_validate(dc, reservation)) {
        return 1;
    }
 
    while(1) {
        switch(reservation_try_apply(dc, reservation, client_id)) {
            case 0: // success
                return 0;
 
            case 2: // failure, don't try again
                return 1;
 
            case 1: // failure, resources in used
 
                fprintf(stderr, "No enough current capacity. Waiting...\n");
                // Wait for 1 second before trying again 
                //(could be improved with a condition variable to avoid busy waiting, TODO?)
                sleep(1); 
                continue;
 
            default:
                return 1;
        }
    }  
}
 
// Executes a reservation, launching the VMs
int datacenter_execute(DataCenter *dc, const char *reservation_id) {
    pthread_mutex_lock(&dc->lock);
    Reservation *res = find_pending_reservation(dc, reservation_id);
 
    if (!res) {
        pthread_mutex_unlock(&dc->lock);
        return 1;
    }
 
    // Must be set before spawn_all_vms, otherwise might race with the waiting thread
    res->running_vms = res->num_vms;
    if (spawn_all_vms(dc, res) != 0) {
        pthread_mutex_unlock(&dc->lock);
        return 1;
    }
 
    res->state = RES_STATE_RUNNING;
 
    // The maximum run time (Exercise 2) starts counting now. If the timer
    // cannot be started the VMs would run unbounded, so they are killed.
    if (reservation_timer_start(dc, res) != 0) {
        fprintf(stderr, "Failed to start the timeout timer for reservation %s.\n", res->id);
        reservation_signal_vms(res, SIGKILL);
        pthread_mutex_unlock(&dc->lock);
        return 1;
    }
 
    pthread_mutex_unlock(&dc->lock);
 
    return 0;
}
 
// List
int datacenter_list(DataCenter *dc) {
  pthread_mutex_lock(&dc->lock);
 
  pthread_mutex_lock(&print_lock);
 
  printf("=================================== DATA CENTER STATUS ===================================\n");
  printf("\n[ PHYSICAL SERVERS ] (%zu total)\n", dc->num_servers);
  printf("------------------------------------------------------------------------------------------\n");
 
  for (size_t i = 0; i < dc->num_servers; i++) {
    Server *server = &dc->servers[i];
 
    Resources used = server->total;
    resources_sub(&used, server->available);
 
    printf(" Server #%zu\n", server->id);
    printf("   ├─ Resources Total     : %6.2f vCPUs | %3zu GB RAM | %3zu GB Disk\n",
            server->total.cpu, server->total.ram, server->total.disk);
    printf("   ├─ Resources Used      : %6.2f vCPUs | %3zu GB RAM | %3zu GB Disk\n",
            used.cpu, used.ram, used.disk);
    printf("   ├─ Resources Available : %6.2f vCPUs | %3zu GB RAM | %3zu GB Disk\n",
            server->available.cpu, server->available.ram, server->available.disk);
    printf("   └─ Hosted VMs (%zu):\n", server->num_hosted_vms);
 
    if (server->num_hosted_vms == 0) {
      printf("        (None)\n");
    } else {
      for (size_t j = 0; j < server->num_hosted_vms; j++) {
        VM *vm = server->hosted_vms[j];
        const char *prefix = (j == server->num_hosted_vms - 1) ? "└──" : "├──";
 
        printf("        %s VM ID : %-16s | Type: %-10s | State: %-10s",
                prefix,
                vm->id,
                vm->type ? vm->type->id : "Unknown",
                vm_state_to_string(vm->state));
 
        if (vm->state == VM_STATE_RUNNING) {
          printf(" | PID: %d", (int)vm->pid);
        }
        printf("\n");
      }
    }
    printf("\n");
  }
 
  printf("[ DEFINED VM TYPES ] (%zu registered)\n", dc->num_vm_types);
  printf("------------------------------------------------------------------------------------------\n");
  if (dc->num_vm_types == 0) {
    printf(" (None)\n\n");
  } else {
      for (size_t i = 0; i < dc->num_vm_types; i++) {
        VMType vt = dc->vm_types[i];
        printf("  * Type ID: %-12s | Requirements: %.2f vCPU, %zu GB RAM, %zu GB Disk\n",
                vt.id, vt.required.cpu, vt.required.ram, vt.required.disk);
        printf("    ├─ Executable : %s\n", vt.exec_path);
        printf("    └─ Input Dir  : %s\n\n", vt.input_folder);
      }
      printf("\n");
  }
 
  printf("[ RESERVATIONS ] (%zu total)\n", dc->num_reservations);
  printf("------------------------------------------------------------------------------------------\n");
  if (dc->num_reservations == 0) {
    printf(" (None)\n\n");
  } else {
    for (size_t i = 0; i < dc->num_reservations; i++) {
      Reservation res = dc->reservations[i];
      printf("  * Reservation ID: %-12s | State: %-8s | Total VMs: %zu\n",
              res.id, res_state_to_string(res.state), res.num_vms);
 
      printf("    ├─ Requested Pairs:\n");
      for (size_t k = 0; k < res.items_count; k++) {
        printf("    │    • %-12s : %zu unit(s)\n", res.items[k].vm_type_id, res.items[k].amount);
      }
 
      printf("    └─ Allocated VMs:\n");
      if (res.num_vms == 0) {
        printf("         (None)\n");
      } else {
          for (size_t k = 0; k < res.num_vms; k++) {
            VM *vm = res.vms[k];
            const char *prefix = (k == res.num_vms - 1) ? "└──" : "├──";
            printf("         %s ID: %-15s | Host Server: #%zu\n",
                    prefix,
                    vm->id,
                    vm->server->id);
          }
      }
      printf("\n");
    }
  }
 
  printf("================================================================--------------------------\n\n");
  
  fflush(stdout);
  pthread_mutex_unlock(&print_lock);
 
  pthread_mutex_unlock(&dc->lock);
 
  return 0;
}
 
void datacenter_wait(unsigned int delay_ms){
  struct timespec delay = (struct timespec){delay_ms / 1000, (delay_ms % 1000) * 1000000};
  nanosleep(&delay, NULL);
}
 
void datacenter_register_session(DataCenter *dc, ClientSession *s) {
  pthread_mutex_lock(&dc->lock);
  s->next = dc->sessions;
  dc->sessions = s;
  pthread_mutex_unlock(&dc->lock);
}
 
void datacenter_unregister_session(DataCenter *dc, ClientSession *s) {
  pthread_mutex_lock(&dc->lock);
 
  ClientSession **link = &dc->sessions;
  while (*link != NULL && *link != s)
    link = &(*link)->next;
 
  if (*link != NULL)
    *link = s->next;
 
  pthread_mutex_unlock(&dc->lock);
}
 