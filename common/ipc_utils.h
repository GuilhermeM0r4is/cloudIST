#ifndef IPC_UTILS_H
#define IPC_UTILS_H

#include <stddef.h>

/**
 * Closes a file descriptor if valid and resets it to -1.
 * @param fd Pointer to the file descriptor to close.
 * @return 0 on success or if already closed, 1 on close error.
 */
int close_fd(int *fd);

/**
 * Unlinks a FIFO path if non-empty and clears the stored path string.
 * @param path Buffer holding the FIFO path.
 * @return 0 on success or if empty, 1 on unlink error.
 */
int unlink_fifo(char *path);

/**
 * Copies a field into a serialized buffer and advances the byte offset.
 * @param buf Destination byte buffer (must be zero-initialized for string padding).
 * @param offset Pointer to the current write cursor in buf.
 * @param src Pointer to the data to copy.
 * @param copy_len Number of actual bytes to copy from src.
 * @param field_size Fixed protocol size of the field to advance offset by.
 */
void pack_field(char *buf, size_t *offset, const void *src, size_t copy_len, size_t field_size);

#endif // IPC_UTILS_H
