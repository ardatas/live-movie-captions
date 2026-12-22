#ifndef CAPTIONLET_AUDIO_RING_H
#define CAPTIONLET_AUDIO_RING_H
#include <stddef.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdbool.h>

typedef struct {
    float *frames;
    size_t capacity;
    _Atomic size_t readPos;
    _Atomic size_t writePos;
    _Atomic size_t dropped;
    _Atomic size_t malformed;
    _Atomic bool accepting;
} AudioRing;

// Single producer (HAL callback), single consumer (main queue).
// Init/dispose outside active audio I/O only.
int AudioRingInit(AudioRing *ring, size_t capacity);
void AudioRingDispose(AudioRing *ring);
size_t AudioRingPush(AudioRing *ring, const float *samples, size_t count);
size_t AudioRingPop(AudioRing *ring, float *destination, size_t limit);
size_t AudioRingAvailable(const AudioRing *ring);
#endif
