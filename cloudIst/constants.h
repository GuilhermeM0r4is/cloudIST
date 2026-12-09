#ifndef CLOUDIST_SERVER_CONSTANTS__H
#define CLOUDIST_SERVER_CONSTANTS__H
 
// Result codes for the session
#define RESULT_OK    ((char) 0)
#define RESULT_ERROR ((char) 1)
 
// Size of a single entry in the list response:
// char[44] vm_id | char[40] vm_type_id | int client_id | size_t server_id | char state
#define LIST_ENTRY_SIZE \
  ((size_t) (MAX_VM_ID_STRING) + MAX_STRING_SIZE + sizeof(int) + sizeof(size_t) + sizeof(char))
 
// Exercise 2: seconds a VM has to terminate after SIGTERM before it gets SIGKILL.
#define VM_TERM_GRACE_SECONDS 2U
 
#endif // CLOUDIST_SERVER_CONSTANTS__H
 