// The two calls Blood's runtime needs that only arrived in iOS 17.4, so that it also runs on
// 17.0. Same contract as <os/os_sync_wait_on_address.h>, on a condition variable. One is
// enough for every address: a waiter may wake early, and Blood checks again.
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t woken = PTHREAD_COND_INITIALIZER;

/// Sleeps until a wake, unless the 4 or 8 bytes at `addr` already differ from `value`.
int os_sync_wait_on_address(void *addr, uint64_t value, size_t size, uint32_t flags) {
    (void)flags;
    pthread_mutex_lock(&lock);
    int same = size == 8 ? atomic_load((_Atomic uint64_t *)addr) == value
                         : atomic_load((_Atomic uint32_t *)addr) == (uint32_t)value;
    if (same) pthread_cond_wait(&woken, &lock);
    pthread_mutex_unlock(&lock);
    return 0;
}

int os_sync_wake_by_address_all(void *addr, size_t size, uint32_t flags) {
    (void)addr, (void)size, (void)flags;
    pthread_mutex_lock(&lock);
    pthread_cond_broadcast(&woken);
    pthread_mutex_unlock(&lock);
    return 0;
}
