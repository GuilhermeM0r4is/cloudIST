# CloudIst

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

## Common

# constants.h:
- we added a CONNECT_REQ_SIZE and CONNECT_RESP_SIZE macros, so we can have better optimized syscalls, with 
  this macro, we can try to have only 1 syscall write() or read() instead of having to change between 4 write().
