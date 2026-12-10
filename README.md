# CloudIST

By taking the professor code from the first part of the project into consideration, we
took a new optimized look into cloudIST project from operating systems class.
The program simulates a data center that manages servers, VM types, reservations, and VM execution
commands, having a build in correlation between a client and a server which connect to eachother.

## Project Structure
Displayed using "tree" command in macOS terminal in the parent folder.
.
├── client
│   ├── api.c
│   ├── api.h
│   ├── client.c
│   ├── common.h
│   ├── constants.h
│   ├── filesystem.c
│   ├── filesystem.h
│   ├── Makefile
│   ├── parser.c
│   └── parser.h
│
├── cloudIst
│   ├── constants.h
│   ├── datacenter_utils.c
│   ├── datacenter_utils.h
│   ├── datacenter.c
│   ├── datacenter.h
│   ├── main.c
│   ├── Makefile
│   ├── parser.c
│   ├── parser.h
│   ├── reservation_timer.c
│   ├── reservation_timer.h
│   ├── resources.c
│   ├── resources.h
│   ├── server.c
│   ├── server.h
│   ├── session_buffer.c
│   ├── session_buffer.h
│   ├── session.c
│   └── session.h

│
├── common
│   ├── common.h
│   ├── constants.h
│   ├── filesystem.c
│   └── filesystem.h
│
├── get-to-know.md
└── README.md

## Client
To implement the given instructions, we took this decisions:

# ipc.utils.c & ipc.utils.h:
- created a file with intention of having all auxiliar functions for ipc, so we can use them in all client and
    even in server functions. All functions here are supposed to allow reusage, so we don't have to write all if()
    conditions over and over again;
- close_fd(): closes the file descriptor given, checking errors with unliking paths;
- unlink_fifo(): same issue as close_fd(), unlinks if non empty;
- pack_field(): copies a field into a serialized buffer and advances the byte offset.

# api.c:
- first we created 4 static variables, so we can use the req/resp paths and fd during the whole file for the
    void functions;
- cleanup_session_pipes(): closes all file descriptors, and unlinks the req and resp fifos;
- cloudIst_connect():

## CloudIst
The server is a single autonomous process, launched with: CloudIST <servers> <ram> <disk> <cpus> <num_cores> 
<max_clients> <register_fifo>

How a client is served (overview):
1. The host thread reads connect requests from the registration FIFO and puts them in a producer-consumer buffer. 
    It blocks when there are already max_clients active sessions.
2. A pool of max_clients worker threads, created at start-up, takes requests from the buffer. Each worker server
    one client session from connect to disconnect.
3. When a reservation e run, a timer thread enforces its maximum duration.

# main.c
- parses and validates the 7 command line arguments (the FIFO name must fit in 40 bytes);
- calls datacenter_init(), datacenter_setup() and server_serve(). server_serve() only returns on error, 
    in which case datacenter_destroy() frees everything before exiting.

# server.c & server.h
- server_serve(): ignores SIGPIPE (writing to a dead client must not kill the server), removes a stale 
    registration FIFO, creates it with mkfifo(), starts the max_clients workers and runs the host loop;
- open_register_fifo(): opens the registration FIFO for reading and also keeps a "dummy" write end 
    open, so the host never reads EOF when the last client closes its end (no need to reopen the FIFO);
- read_connect_request(): reads one connect message (OP_CODE | req_pipe[40] | resp_pipe[40] | client_id | client_pid) 
    into a SessionRequest.
- host_loop(): reads requests and inserts them in the buffer with sb_put() (blocking when it is full);
- worker_thread(): loops sb_get() -> session_run() -> sb_session_done().

# session_buffer.c & session_buffer.h
- SessionRequest: what travels in the buffer (pipe names, client id and client pid);
- SessionBuffer: circular buffer protected by a mutex and two condition variables (can_put / can_get). 
    Besides count (requests waiting) it keeps active (requests waiting + sessions in progress), and the producer 
    blocks while active == capacity (max_clients): this is what makes the host wait until a session ends;
- sb_put() / sb_get(): insert / extract a request, waiting on the condition variables with a while loop;
- sb_session_done(): called by the worker when its session ends, frees a slot and wakes up the host;
- sb_close(): wakes up every blocked thread so they can stop;
- sb_init() / sb_destroy(): setup and cleanup.

# session.c & session.h
- session_run(): the whole life of a session. Opens the client FIFOs (request first, then response, 
    the mirror of the client's order, otherwise both sides would deadlock; opened with O_CLOEXEC so 
    the VMs do not inherit them), registers the session, answers the connect and then serves requests 
    until disconnect or until the client disappears (EOF on the request FIFO, e.g. kill -9);
- handle_define() / handle_reserve() / handle_run() / handle_list(): read the fields of each request, 
    call the data center and send the 1 byte result. A session can only hold one reservation and can only run its own reservation;
- handle_list(): builds the whole answer in memory while holding the data center lock and 
    only sends it after releasing it, so a slow client can never block the server;
- send_connect_response(), send_result(), to_result(): helpers to build and send the responses;
- end of session: a reservation that is not running yet is cancelled (reservation_cancel_pending), 
    VMs already running are not interrupted and the VM types defined by the client are kept.

# reservation_timer.c & reservation_timer.h
- reservation_timer_start(): called when a reservation is run. Gives the run a unique run_id and starts 
    a detached thread that counts the reservation's timeout;
- timer_thread(): waits until the timeout or until the reservation ends by itself. If it expires,
    it sends SIGTERM to the running VMs, waits up to 2 seconds, sends SIGKILL to the ones that are 
    still alive and finally sends SIGUSR1 to the client;
- wait_for_run_end(): waits on a condition variable (pthread_cond_timedwait, no polling) that is 
    broadcast every time a reservation is removed. The reservation is looked up again after each wake-up, 
    because the reservations array shifts when one is removed (that is why a run_id is used instead of a pointer);
- reservation_signal_vms(): sends a signal to every VM of the reservation that is still running;
- notify_client(): only sends SIGUSR1 if the owner still has an active session, so a pid that 
    may have been reused by another process is never signalled.

# constants.h
- RESULT_OK / RESULT_ERROR: values of the result byte of every response;
- LIST_ENTRY_SIZE: size of each VM entry in the list response;
- VM_TERM_GRACE_SECONDS: seconds a VM has to exit after SIGTERM before it receives SIGKILL.

## Common

# constants.h:
- we added a CONNECT_REQ_SIZE and CONNECT_RESP_SIZE macros, so we can have better optimized syscalls, with 
    this macro, we can try to have only 1 syscall write() or read() instead of having to change between 4 write().
