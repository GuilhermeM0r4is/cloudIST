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

# constants.h:
- we added a CONNECT_REQ_SIZE and CONNECT_RESP_SIZE macros, so we can have better optimized syscalls, with 
  this macro, we can try to have only 1 syscall write() or read() instead of having to change between 4 write();
- a DEFINE_REQ_SIZE macro with a total of 2113 bytes which stores the vm to be defined in cloudIst_define();
- creation of two macros called RESERVE_ITEM_SIZE and RESERVE_HDR_SIZE to allow the calloc() call in cloudIst_reserve()
  to be done using less memory than a defined previous value;
- a RUN_REQ_SIZE macro that allows the run message to be sent;
- a LIST_ITEM_SIZE macro to the buffer which allows the allocation for all vms given by the server;
- added a pid for connect macros so we can send that to the server when sending the request;
- changed HDR macro into allowing an extra value, which is related to the timeout value.

# api.c:
- first we created 4 static variables, so we can use the req/resp paths and fd during the whole file for the
  void functions;
- cleanup_session_pipes(): closes all file descriptors, and unlinks the req and resp fifos;
- send_connect_request(): opens the server register FIFO, sends the serialized CONNECT request, and closes it;
- cloudIst_connect(): copies into static buffers to save for later functions, unlinks fifos to make sure there
  are no problems when created them. sends a connection request, opens the request fifo with write only and takes
  the response with read so we can copy all server infos into the specifications;
- cloudIst_disconnect(): assures there are an active request fd, gathers the OPcode for disconnect, and writes_all()
  the file descriptor for the server, afterwards removes fifos and closes fd;
- send_request_get_status(): sends a serialized buffer, reading a 1-byte update status from server;
- cloudIst_define(): packs all fields into the buffer, sending a request afterwards for the server status update;
- cloudIst_reserve(): takes the reservation, packing all asked fields into the buffer, then takes a for loop which
  runs for each reservation item, assuring the vm_id, amount and server_id of each item gets stored into the buffer,
  sending a request afterwards and freeing the used memory, later we here added the timeout into the buffer so we
  can this to the server during the request;
- cloudIst_run(): similar to define, packs two fields, sends and sends the request to the server;
- print_vm_list(): unpacks and prints each VM record from a serialized response buffer;
- cloudIst_vm_list(): uses a request to the server by the opcode, gets the ammount of vms back, and then displays
  all existing vms in the server using an auxiliar function.

# common.h:
- added an unsigned int for timeout in reservation structure.

# paser.c
- parse_reserve(): adicionado o campo de read_size_t() para lermos o valor do timeout, atualizando o valor da reserva
  com o unsigned int obtido.

# client.c:
- criado um handler de sigusr1 no topo como variável global, juntamente a um handler minimalisto e simples async-
  -signal-safe para quando existir algum timeout durante uma reserva;
- uso de uma struct sigaction sa, que vai comunicar com o kernel para ele saber como reagir aos sinais;


## CloudIst
CloudIST is launched with: <servers> <ram> <disk> <cpus> <num_cores> <max_clients> <register_fifo>

How a client is served:
1. The host thread reads connect requests from the registration FIFO and puts them in a producer-consumer buffer. 
    It blocks when there are already max_clients active sessions.
2. A pool of max_clients worker threads, created at start-up, takes requests from the buffer. Each worker server
    one client session from connect to disconnect.
3. When a reservation is run, a timer thread enforces its maximum duration.

# server.c & server.h
- server_serve(): ignores SIGPIPE (writing to a dead client must not kill the server), removes a stale 
    registration FIFO, creates it with mkfifo(), starts the max_clients workers and runs the host loop;
- open_register_fifo(): opens the registration FIFO for reading;
- read_connect_request(): reads one connect message (OP_CODE | req_pipe[40] | resp_pipe[40] | client_id | client_pid) 
    into a SessionRequest.
- host_loop(): reads requests ->read_connect_request() and inserts them in the buffer -> sb_put() (blocking when it is full);
- worker_thread(): loops sb_get() -> session_run() -> sb_session_done().

# session_buffer.c & session_buffer.h
SessionRequest: what travels in the buffer (pipe names, client id and client pid);

SessionBuffer: circular buffer protected by a mutex (lock) and two condition variables (can_put / can_get). 
    can_put means that there are free slots for requests, can_get means that it can extract a request

- sb_put() / sb_get(): insert / extract a request, waiting on the condition variables with a while loop;
- sb_session_done(): called by the worker when its session ends, frees a slot and wakes up the host;
- sb_close(): wakes up every blocked thread so they can stop;
- sb_init() / sb_destroy(): setup and cleanup.

# session.c & session.h
- session_run(): opens the client FIFOs (request first, then response, the mirror of the 
    client's order,  opened with O_CLOEXEC so the VMs do not inherit them), registers
    the session, answers the connect and then serves requests till client disappeas or disconnects.
- handle_define() / handle_reserve() / handle_run() / handle_list(): read the fields of each request, 
    then send the result to datacenter.
- handle_list(): builds the whole answer in memory while holding the data center lock and 
    only sends it after releasing it, so a slow client can never block the server;
- send_connect_response(), send_result(), to_result(): helpers to build and send the responses;

At the end of session: a reservation that is not running is cancelled (reservation_cancel_pending), 
    VMs already running are not interrupted and the VM types defined by the client are kept.

# reservation_timer.c & reservation_timer.h
- reservation_timer_start(): called when a reservation is run. Gives the run a unique run_id and starts 
    a detached thread that counts the reservations timeout;
- timer_thread(): waits until the timeout or until the reservation ends by itself ->wait_for_run_end(). 
    If it expires, it sends SIGTERM to the running VMs ->reservation_signal_vms(), waits, then sends
    SIGKILL to the ones who are still alive and then sends SIGUSR1 to the client;
- wait_for_run_end(): waits on a condition variable (pthread_cond_timedwait) that is broadcast
    every time a reservation is removed. The reservation is looked up again after each wake-up.
- reservation_signal_vms(): sends a signal to every VM of the reservation that is still running;
- notify_client(): only sends SIGUSR1 if the owner still has an active session, so a pid that 
    may have been reused by another process is never signalled.

## Common

# ipc.utils.c & ipc.utils.h:
- created a file with intention of having all auxiliar functions for ipc, so we can use them in all client and
  even in server functions. All functions here are supposed to allow reusage, so we don't have to write all if()
  conditions over and over again;
- close_fd(): closes the file descriptor given, checking errors with unliking paths;
- unlink_fifo(): same issue as close_fd(), unlinks if non empty;
- pack_field(): copies a field into a serialized buffer and advances the byte offset;
