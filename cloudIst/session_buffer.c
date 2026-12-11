#include "session_buffer.h"
 
#include <stdlib.h>
 
// Buffer initialization
int sb_init(SessionBuffer *b, size_t capacity) {
  if (capacity == 0)
    return 1;
 
  b->slots = calloc(capacity, sizeof(SessionRequest));
  if (b->slots == NULL)
    return 1;
 
  b->capacity = capacity;
  b->head = b->tail = b->count = b->active = 0;
  b->closed = 0;
 
  if (pthread_mutex_init(&b->lock, NULL) != 0) {
    free(b->slots);
    return 1;
  }
  if (pthread_cond_init(&b->can_put, NULL) != 0) {
    pthread_mutex_destroy(&b->lock);
    free(b->slots);
    return 1;
  }
  if (pthread_cond_init(&b->can_get, NULL) != 0) {
    pthread_cond_destroy(&b->can_put);
    pthread_mutex_destroy(&b->lock);
    free(b->slots);
    return 1;
  }
 
  return 0;
}
 
// Buffer destruction
void sb_destroy(SessionBuffer *b) {
  pthread_cond_destroy(&b->can_get);
  pthread_cond_destroy(&b->can_put);
  pthread_mutex_destroy(&b->lock);
  free(b->slots);
}
 
// Inserts a request into the buffer. Blocks if the buffer is full.
int sb_put(SessionBuffer *b, const SessionRequest *req) {
  pthread_mutex_lock(&b->lock);
 
  // While loop is necessary because a thread can be woken up by a signal or by another
  // producer that has occupied the slot in the meantime
  while (b->active >= b->capacity && !b->closed)
    pthread_cond_wait(&b->can_put, &b->lock);
 
  if (b->closed) {
    pthread_mutex_unlock(&b->lock);
    return 1;
  }
 
  b->slots[b->tail] = *req;
  b->tail = (b->tail + 1) % b->capacity;
  b->count++;
  b->active++;
 
  pthread_cond_signal(&b->can_get);
  pthread_mutex_unlock(&b->lock);
  return 0;
}
 
int sb_get(SessionBuffer *b, SessionRequest *out) {
  pthread_mutex_lock(&b->lock);
 
  while (b->count == 0 && !b->closed)
    pthread_cond_wait(&b->can_get, &b->lock);
 
  if (b->count == 0) {          // closed and empty
    pthread_mutex_unlock(&b->lock);
    return 1;
  }
 
  *out = b->slots[b->head];
  b->head = (b->head + 1) % b->capacity;
  b->count--;                   // 'active' only decreases in sb_session_done
 
  pthread_mutex_unlock(&b->lock);
  return 0;
}
 
void sb_session_done(SessionBuffer *b) {
  pthread_mutex_lock(&b->lock);
  b->active--;
  pthread_cond_signal(&b->can_put);
  pthread_mutex_unlock(&b->lock);
}
 
void sb_close(SessionBuffer *b) {
  pthread_mutex_lock(&b->lock);
  b->closed = 1;
  pthread_cond_broadcast(&b->can_put);
  pthread_cond_broadcast(&b->can_get);
  pthread_mutex_unlock(&b->lock);
}