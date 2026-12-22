#include "AudioRing.h"
#include <assert.h>
#include <stdio.h>
#include <pthread.h>
#include <sched.h>
#define N 60000

static AudioRing shared;
static void *producer(void *ignored) {
    (void)ignored;
    for (size_t i = 0; i < N; i++) {
        float frame = (float)i;
        while (!AudioRingPush(&shared, &frame, 1)) sched_yield();
    }
    return NULL;
}
static void *consumer(void *ignored) {
    (void)ignored;
    size_t seen = 0;
    float chunk[17];
    while (seen < N) {
        const size_t count = AudioRingPop(&shared, chunk, 17);
        if (!count) { sched_yield(); continue; }
        for (size_t i = 0; i < count; i++) assert(chunk[i] == (float)(seen++));
    }
    return NULL;
}
int main(void) {
    AudioRing q;
    float out[9] = {0};
    const float a[] = {1,2,3,4,5,6};
    const float b[] = {7,8,9,10,11,12};
    assert(AudioRingInit(&q, 8));
    assert(!AudioRingAvailable(&q));
    assert(AudioRingPop(&q, out, 9) == 0);
    assert(AudioRingPush(&q, a, 6) == 6);
    assert(AudioRingPop(&q, out, 4) == 4);
    for (size_t i = 0; i < 4; i++) assert(out[i] == a[i]);
    assert(AudioRingPush(&q, b, 6) == 6);  // wrap
    assert(AudioRingAvailable(&q) == 8);
    assert(AudioRingPush(&q, a, 2) == 0); // producer cannot overwrite unread samples
    assert(atomic_load(&q.dropped) == 2);
    assert(AudioRingPop(&q, out, 9) == 8);
    for (size_t i = 0; i < 8; i++) assert(out[i] == (float)(i+5));
    assert(!AudioRingAvailable(&q));
    AudioRingDispose(&q);
    assert(q.frames == NULL);
    assert(!AudioRingInit(&q, 1));
    assert(!AudioRingInit(&q, 3));
    assert(AudioRingInit(&q, 8));
    atomic_store(&q.accepting, false);
    assert(AudioRingPush(&q, a, 6) == 0);
    assert(AudioRingAvailable(&q) == 0);
    AudioRingDispose(&q);
    puts("PASS: empty, wraparound FIFO, bounded overflow, teardown");

    assert(AudioRingInit(&q, 8));
    atomic_store(&q.readPos, SIZE_MAX - 2);
    atomic_store(&q.writePos, SIZE_MAX - 2);
    assert(AudioRingPush(&q, a, 6) == 6);
    assert(AudioRingPop(&q, out, 8) == 6);
    for (size_t i = 0; i < 6; i++) assert(out[i] == a[i]);
    AudioRingDispose(&q);
    puts("PASS: natural unsigned index wraparound");

    assert(AudioRingInit(&shared, 128));
    pthread_t writer, reader;
    assert(!pthread_create(&writer, NULL, producer, NULL));
    assert(!pthread_create(&reader, NULL, consumer, NULL));
    assert(!pthread_join(writer, NULL));
    assert(!pthread_join(reader, NULL));
    assert(!AudioRingAvailable(&shared));
    AudioRingDispose(&shared);
    puts("PASS: concurrent producer/consumer preserves 60,000 ordered samples");
    return 0;
}
