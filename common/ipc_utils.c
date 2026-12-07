#include "ipc_utils.h"

#include <unistd.h>
#include <string.h>

int close_fd(int *fd) {
    if (*fd == -1) {
        return 0;
    }
    // assures there's no fail with the unlinking paths
    int ret = (close(*fd) == -1) ? 1 : 0;
    *fd = -1;
    return ret;
}

int unlink_fifo(char *path) {
    if (path[0] == '\0') {
        return 0;
    }
    // assures there's no fail with the unlinking paths
    int ret = (unlink(path) == -1) ? 1 : 0;
    path[0] = '\0';
    return ret;
}

void pack_field(char *buf, size_t *offset, const void *src, size_t copy_len, size_t field_size) {
    memcpy(buf + *offset, src, copy_len);
    *offset += field_size;
}
