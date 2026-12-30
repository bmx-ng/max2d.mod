#include <brl.mod/blitz.mod/blitz.h>

/* Decoders and GC finalizers can update these alongside the render thread.
   No synchronization of the cached resources themselves is implied. */
static __thread int paused;

void max2d_cache_pause(int change) {
    paused += change;
}

void max2d_cache_lookup(BBLONG *value) {
    if (!paused) __atomic_fetch_add(value, 1, __ATOMIC_RELAXED);
}

void max2d_cache_add(BBLONG *value, BBLONG delta) {
    __atomic_fetch_add(value, delta, __ATOMIC_RELAXED);
}

BBLONG max2d_cache_read(BBLONG *value) {
    return __atomic_load_n(value, __ATOMIC_RELAXED);
}
