#include <sys/types.h>

#define MAX_STRING_SIZE        40
#define MAX_PATH_SIZE          1024
#define MAX_PIPE_PATH_LENGTH   40

#define MAX_VM_TYPES           128
#define MAX_VM_ID_STRING       MAX_STRING_SIZE + 4 // 4 = "_" + 3 digits
#define MAX_HOSTED_VMS         128

#define MAX_RESERVATIONS       256
#define MAX_RESERVATIONS_ITEMS 32
#define MAX_RESERVATION_VMS    128

#define CLOUDIST_ROOT "/tmp/CloudIST"

/* Our intention with this is to allow the connection writes and reads to work with just one
   syscall write() to save memory and optimize the program */
#define CONNECT_REQ_SIZE  (sizeof(char) + (2 * MAX_PIPE_PATH_LENGTH) + sizeof(unsigned int) + sizeof(pid_t))
#define CONNECT_RESP_SIZE (sizeof(char) + (3 * sizeof(size_t)) + sizeof(double))

// buffer size to allocate all the information for a new vm to be defined
#define DEFINE_REQ_SIZE   (sizeof(char) + MAX_STRING_SIZE + (2 * MAX_PATH_SIZE) + (2 * sizeof(size_t)) + sizeof(double))
#define RUN_REQ_SIZE      (sizeof(char) + MAX_STRING_SIZE)

/* This two macros allow total_len to be calculated cloudIst_reserve() so that calloc() can be
   done, using way less memory than just setting it as a default value */
#define RESERVE_ITEM_SIZE (MAX_STRING_SIZE + (2 * sizeof(size_t)))
#define RESERVE_HDR_SIZE  (sizeof(char) + MAX_STRING_SIZE + sizeof(unsigned int) + sizeof(size_t))

// size of the buffer which allows the allocation for all vms given by the server
#define LIST_ITEM_SIZE (MAX_VM_ID_STRING + MAX_STRING_SIZE + sizeof(int) + sizeof(size_t) + sizeof(char))
