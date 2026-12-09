# CloudIst

By taking the professor code from the first part of the project into consideration, we
took a new optimized look into cloudIST project from operating systems class.
The program simulates a data center that manages servers, VM types, reservations, and VM execution
commands, having a build in correlation between a client and a server which connect to eachother.

## Project Structure
Displayed using "tree" command in macOS terminal in the parent folder.
```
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
│   ├── datacenter_utils.c
│   ├── datacenter_utils.h
│   ├── datacenter.c
│   ├── datacenter.h
│   ├── main.c
│   ├── Makefile
│   ├── parser.c
│   ├── parser.h
│   ├── resources.c
│   └── resources.h
│
├── common
│   ├── common.h
│   ├── constants.h
│   ├── filesystem.c
│   ├── filesystem.h
│   ├── ipc_utils.c
│   └── ipc_utils.h
│
├── get-to-know.md
└── README.md
```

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

## Common

# ipc.utils.c & ipc.utils.h:
- created a file with intention of having all auxiliar functions for ipc, so we can use them in all client and
  even in server functions. All functions here are supposed to allow reusage, so we don't have to write all if()
  conditions over and over again;
- close_fd(): closes the file descriptor given, checking errors with unliking paths;
- unlink_fifo(): same issue as close_fd(), unlinks if non empty;
- pack_field(): copies a field into a serialized buffer and advances the byte offset;
