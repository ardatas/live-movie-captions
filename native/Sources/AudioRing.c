#include "AudioRing.h"
#include <stdlib.h>
#include <string.h>

int AudioRingInit(AudioRing *ring, size_t capacity) {
    if (!ring || capacity < 2 || (capacity & (capacity - 1)) || capacity > SIZE_MAX / sizeof(float)) return 0;
    ring->frames = calloc(capacity, sizeof(float));
    ring->capacity = ring->frames ? capacity : 0;
    atomic_init(&ring->readPos, 0);
    atomic_init(&ring->writePos, 0);
    atomic_init(&ring->dropped, 0);
    atomic_init(&ring->malformed, 0);
    atomic_init(&ring->accepting, true);
    // A real-time producer must not use non-lock-free atomics.
    if (!ring->frames || !atomic_is_lock_free(&ring->readPos) ||
        !atomic_is_lock_free(&ring->writePos) || !atomic_is_lock_free(&ring->dropped) ||
        !atomic_is_lock_free(&ring->malformed) || !atomic_is_lock_free(&ring->accepting)) {
        AudioRingDispose(ring);
        return 0;
    }
    return 1;
}

void AudioRingDispose(AudioRing *ring) {
    if (!ring) return;
    if (ring->frames) {
        // Audio is transient, never written to disk. Wipe storage before release.
        volatile float *p = ring->frames;
        for (size_t i = 0; i < ring->capacity; i++) p[i] = 0.0f;
        free(ring->frames);
    }
    ring->frames = NULL;
    ring->capacity = 0;
}

static size_t min_size(size_t a, size_t b) { return a < b ? a : b; }

size_t AudioRingPush(AudioRing *ring, const float *samples, size_t count) {
    if (!ring || !ring->frames || !samples || !count ||
        !atomic_load_explicit(&ring->accepting, memory_order_acquire)) return 0;
    const size_t w = atomic_load_explicit(&ring->writePos, memory_order_relaxed);
    const size_t r = atomic_load_explicit(&ring->readPos, memory_order_acquire);
    const size_t freeFrames = ring->capacity - (w - r);
    const size_t n = min_size(freeFrames, count);
    const size_t begin = w % ring->capacity;
    const size_t first = min_size(n, ring->capacity - begin);
    memcpy(ring->frames + begin, samples, first * sizeof(float));
    memcpy(ring->frames, samples + first, (n - first) * sizeof(float));
    atomic_store_explicit(&ring->writePos, w + n, memory_order_release);
    if (n < count) atomic_fetch_add_explicit(&ring->dropped, count - n, memory_order_relaxed);
    return n;
}

size_t AudioRingPop(AudioRing *ring, float *destination, size_t limit) {
    if (!ring || !ring->frames || !destination || !limit) return 0;
    const size_t r = atomic_load_explicit(&ring->readPos, memory_order_relaxed);
    const size_t w = atomic_load_explicit(&ring->writePos, memory_order_acquire);
    const size_t n = min_size(w - r, limit);
    const size_t begin = r % ring->capacity;
    const size_t first = min_size(n, ring->capacity - begin);
    memcpy(destination, ring->frames + begin, first * sizeof(float));
    memcpy(destination + first, ring->frames, (n - first) * sizeof(float));
    // Zero after consumption before releasing slots back to producer.
    memset(ring->frames + begin, 0, first * sizeof(float));
    memset(ring->frames, 0, (n - first) * sizeof(float));
    atomic_store_explicit(&ring->readPos, r + n, memory_order_release);
    return n;
}

size_t AudioRingAvailable(const AudioRing *ring) {
    if (!ring || !ring->frames) return 0;
    const size_t r = atomic_load_explicit(&ring->readPos, memory_order_relaxed);
    const size_t w = atomic_load_explicit(&ring->writePos, memory_order_acquire);
    return w - r;
}
