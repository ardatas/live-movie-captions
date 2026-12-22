#import "SystemAudioTap.h"
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#include <math.h>
#include <stdlib.h>

static NSString *const TapErrorDomain = @"com.ardatas.live-movie-captions.audio";
static BOOL Fail(NSError **error, NSString *step, OSStatus status) {
    if (error) *error = [NSError errorWithDomain:TapErrorDomain code:status userInfo:@{
        NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@ (Core Audio status %d).", step, (int)status]
    }];
    return NO;
}

@implementation SystemAudioTap {
    AudioObjectID _tapID;
    AudioObjectID _aggregateID;
    AudioDeviceIOProcID _ioProc;
    AudioRing *_ring;
    BOOL _deviceStarted;
    double _sampleRate;
}

- (double)sampleRate { return _sampleRate; }
- (AudioRing *)ring { return _ring; }

- (BOOL)start:(NSError **)error {
    if (_deviceStarted) return YES;
    [self stop];

    // Global output mix. No input device, app enumeration, display capture, or audio routing changes.
    CATapDescription *description = [[CATapDescription alloc] initMonoGlobalTapButExcludeProcesses:@[]];
    description.name = @"Captionlet (temporary audio tap)";
    description.privateTap = YES;
    description.muteBehavior = CATapUnmuted;
    _tapID = kAudioObjectUnknown;
    OSStatus status = AudioHardwareCreateProcessTap(description, &_tapID);
    if (status != noErr) { [self stop]; return Fail(error, @"Could not create an audio-only tap", status); }

    AudioObjectPropertyAddress formatAddress = {
        kAudioTapPropertyFormat, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    AudioStreamBasicDescription asbd = {0};
    UInt32 formatSize = sizeof(asbd);
    status = AudioObjectGetPropertyData(_tapID, &formatAddress, 0, NULL, &formatSize, &asbd);
    if (status != noErr) { [self stop]; return Fail(error, @"Could not read tap audio format", status); }
    // Fail closed rather than reinterpret an unexpected data layout as speech.
    if (asbd.mFormatID != kAudioFormatLinearPCM ||
        !(asbd.mFormatFlags & kAudioFormatFlagIsFloat) ||
        (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) ||
        asbd.mBitsPerChannel != 32 || asbd.mBytesPerFrame != sizeof(float) ||
        asbd.mChannelsPerFrame != 1 || !isfinite(asbd.mSampleRate) ||
        asbd.mSampleRate < 8000 || asbd.mSampleRate > 192000) {
        [self stop]; return Fail(error, @"Unsupported audio tap format; expected mono Float32", -1);
    }
    _sampleRate = asbd.mSampleRate;

    // Use the documented tap UID property; do not make a new default input/output device.
    AudioObjectPropertyAddress uidAddress = {
        kAudioTapPropertyUID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    CFStringRef uid = NULL;
    UInt32 uidSize = sizeof(uid);
    status = AudioObjectGetPropertyData(_tapID, &uidAddress, 0, NULL, &uidSize, &uid);
    if (status != noErr || !uid) { [self stop]; return Fail(error, @"Could not identify temporary tap", status ?: -1); }
    NSString *tapUID = CFBridgingRelease(uid);
    NSDictionary *aggregateDescription = @{
        @kAudioAggregateDeviceNameKey: @"Captionlet temporary private input",
        @kAudioAggregateDeviceUIDKey: [NSUUID UUID].UUIDString,
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceTapAutoStartKey: @YES,
        @kAudioAggregateDeviceTapListKey: @[
            @{ @kAudioSubTapUIDKey: tapUID, @kAudioSubTapDriftCompensationKey: @YES }
        ]
    };
    status = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)aggregateDescription, &_aggregateID);
    if (status != noErr) { [self stop]; return Fail(error, @"Could not open private tap-only input", status); }

    // About two seconds of transient memory, bounded so a slow recognizer cannot accumulate a recording.
    // Allocate power-of-two capacity so a wrapping unsigned counter still indexes the ring correctly.
    size_t capacity = 1;
    while (capacity < (size_t)ceil(_sampleRate * 2.0)) capacity *= 2;
    _ring = calloc(1, sizeof(*_ring));
    if (!_ring || !AudioRingInit(_ring, capacity)) {
        [self stop]; return Fail(error, @"Could not allocate lock-free audio buffer", -1);
    }
    AudioRing *ring = _ring;
    // The real-time callback performs no allocations, Objective-C messaging, logging or task dispatch.
    // The main-thread timer owns speech recognition and consumes the ring.
    status = AudioDeviceCreateIOProcIDWithBlock(&_ioProc, _aggregateID, NULL,
        ^(const AudioTimeStamp *now, const AudioBufferList *inInputData, const AudioTimeStamp *inputTime,
          AudioBufferList *outOutputData, const AudioTimeStamp *outputTime) {
            (void)now; (void)inputTime; (void)outOutputData; (void)outputTime;
            if (!atomic_load_explicit(&ring->accepting, memory_order_acquire)) return;
            if (!inInputData || inInputData->mNumberBuffers == 0) return;
            if (inInputData->mNumberBuffers != 1) {
                atomic_fetch_add_explicit(&ring->malformed, 1, memory_order_relaxed); return;
            }
            const AudioBuffer *buffer = &inInputData->mBuffers[0];
            if (!buffer->mData || !buffer->mDataByteSize) return;
            if (buffer->mNumberChannels != 1 || buffer->mDataByteSize % sizeof(float)) {
                atomic_fetch_add_explicit(&ring->malformed, 1, memory_order_relaxed); return;
            }
            AudioRingPush(ring, buffer->mData, buffer->mDataByteSize / sizeof(float));
        });
    if (status != noErr) { [self stop]; return Fail(error, @"Could not register the input callback", status); }
    status = AudioDeviceStart(_aggregateID, _ioProc);
    if (status != noErr) { [self stop]; return Fail(error, @"System audio access failed; check Privacy & Security", status); }
    _deviceStarted = YES;
    return YES;
}

- (void)stop {
    if (_ring) atomic_store_explicit(&_ring->accepting, false, memory_order_release);
    BOOL cleanupFailed = NO;
    if (_aggregateID != kAudioObjectUnknown && _ioProc) {
        if (_deviceStarted) AudioDeviceStop(_aggregateID, _ioProc);
        // Callback storage must outlive the IOProc; on exceptional teardown failure do not free
        // live callback memory (a bounded leak is safer than a use-after-free). OS releases on exit.
        OSStatus removal = AudioDeviceDestroyIOProcID(_aggregateID, _ioProc);
        if (removal != noErr) { _ring = NULL; cleanupFailed = YES; NSLog(@"Captionlet: HAL callback disposal failed (%d)", (int)removal); }
    }
    _ioProc = NULL;
    _deviceStarted = NO;
    if (_aggregateID != kAudioObjectUnknown) {
        if (AudioHardwareDestroyAggregateDevice(_aggregateID) != noErr) cleanupFailed = YES;
        _aggregateID = kAudioObjectUnknown;
    }
    if (_tapID != kAudioObjectUnknown) {
        if (AudioHardwareDestroyProcessTap(_tapID) != noErr) cleanupFailed = YES;
        _tapID = kAudioObjectUnknown;
    }
    if (_ring) { AudioRingDispose(_ring); free(_ring); _ring = NULL; }
    _sampleRate = 0;
    // Fail closed on exceptional HAL teardown failure. Ending this process releases its private
    // tap; the callback is already gated off, so no additional input is processed.
    if (cleanupFailed) { NSLog(@"Captionlet: closing after a temporary audio-resource cleanup error."); exit(EXIT_FAILURE); }
}
- (void)dealloc { [self stop]; }
@end
