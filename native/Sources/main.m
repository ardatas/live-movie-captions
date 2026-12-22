#import <AppKit/AppKit.h>
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import "SystemAudioTap.h"
#include <math.h>
#include <stdio.h>
#include <dispatch/dispatch.h>

static NSString *const AppName = @"Captionlet";
static NSString *const DefaultLocale = @"de-DE";
static const NSTimeInterval RotationInterval = 45.0;
static const NSTimeInterval CaptionIdleSeconds = 5.0;
static NSString *CaptionTail(NSString *text) {
    // Composed-character safe: retain just the recent part of an evolving hypothesis.
    NSArray<NSString *> *parts = [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    for (NSString *word in parts) if (word.length) [words addObject:word];
    NSUInteger start = words.count > 16 ? words.count - 16 : 0;
    NSString *tail = [[words subarrayWithRange:NSMakeRange(start, words.count - start)] componentsJoinedByString:@" "];
    if (tail.length > 200) {
        NSRange range = [tail rangeOfComposedCharacterSequencesForRange:NSMakeRange(tail.length - 200, 200)];
        tail = [tail substringWithRange:range];
    }
    return tail;
}

@interface CaptionApp : NSObject <NSApplicationDelegate, NSWindowDelegate>
@end

@implementation CaptionApp {
    NSWindow *_controls;
    NSPanel *_overlay;
    NSTextField *_caption;
    NSTextField *_status;
    NSPopUpButton *_languages;
    NSButton *_toggle;
    NSButton *_preview;
    NSStatusItem *_menuItem;
    NSMenuItem *_menuToggle;
    SystemAudioTap *_tap;
    SFSpeechRecognizer *_recognizer;
    SFSpeechAudioBufferRecognitionRequest *_request;
    SFSpeechRecognitionTask *_task;
    AVAudioFormat *_format;
    NSTimer *_timer;
    NSTimeInterval _taskStarted;
    NSTimeInterval _lastCaption;
    NSString *_lastHypothesis;
    NSTimeInterval _started;
    NSUInteger _generation;
    NSUInteger _recognitionEpoch;
    NSUInteger _consecutiveErrors;
    BOOL _starting;
    BOOL _capturing;
    BOOL _rolling;
    BOOL _everReceivedFrames;
    size_t _lastDropCount;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender { (void)sender; return NO; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible {
    (void)sender; (void)visible; [self showControls:nil]; return YES;
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification; [self stopWithMessage:nil];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self setupApplicationMenu];
    [self setupOverlay];
    [self setupControls];
    [self setupStatusMenu];
    [self showControls:nil];
}

- (void)setupApplicationMenu {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    [bar addItem:root];
    NSMenu *app = [[NSMenu alloc] initWithTitle:AppName];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Captionlet" action:@selector(terminate:) keyEquivalent:@"q"];
    [app addItem:quit];
    root.submenu = app;
    NSApp.mainMenu = bar;
}

- (void)setupStatusMenu {
    _menuItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _menuItem.button.title = @"CC";
    _menuItem.button.toolTip = @"Captionlet (inactive)";
    NSMenu *menu = [[NSMenu alloc] initWithTitle:AppName];
    NSMenuItem *controls = [[NSMenuItem alloc] initWithTitle:@"Open Captionlet" action:@selector(showControls:) keyEquivalent:@""];
    controls.target = self;
    [menu addItem:controls];
    _menuToggle = [[NSMenuItem alloc] initWithTitle:@"Start live captions" action:@selector(toggle:) keyEquivalent:@""];
    _menuToggle.target = self;
    [menu addItem:_menuToggle];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"];
    [menu addItem:quit];
    _menuItem.menu = menu;
}

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame font:(NSFont *)font {
    NSTextField *field = [NSTextField labelWithString:text];
    field.frame = frame;
    field.font = font;
    return field;
}

- (void)setupControls {
    _controls = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 324)
                                            styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable)
                                              backing:NSBackingStoreBuffered defer:NO];
    _controls.title = AppName;
    _controls.releasedWhenClosed = NO;
    _controls.delegate = self;
    [_controls center];
    NSView *view = _controls.contentView;
    NSTextField *headline = [self label:@"Captionlet" frame:NSMakeRect(28, 268, 444, 40) font:[NSFont systemFontOfSize:32 weight:NSFontWeightSemibold]];
    [view addSubview:headline];
    NSTextField *summary = [NSTextField wrappingLabelWithString:@"Live words for whatever you’re listening to. The captions stay in the original language."];
    summary.frame = NSMakeRect(30, 218, 436, 47);
    summary.font = [NSFont systemFontOfSize:15];
    summary.textColor = NSColor.secondaryLabelColor;
    [view addSubview:summary];

    NSTextField *languageLabel = [self label:@"Spoken language" frame:NSMakeRect(30, 179, 146, 22) font:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]];
    [view addSubview:languageLabel];
    _languages = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(181, 175, 285, 30) pullsDown:NO];
    NSArray<NSLocale *> *locales = [SFSpeechRecognizer.supportedLocales.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSLocale *a, NSLocale *b) {
        return [a.localeIdentifier localizedCaseInsensitiveCompare:b.localeIdentifier];
    }];
    for (NSLocale *locale in locales) {
        NSString *identifier = locale.localeIdentifier;
        NSString *name = [[NSLocale localeWithLocaleIdentifier:@"en-US"] displayNameForKey:NSLocaleIdentifier value:identifier] ?: identifier;
        NSString *title = [NSString stringWithFormat:@"%@ (%@)", name, identifier];
        [_languages addItemWithTitle:title];
        _languages.lastItem.representedObject = identifier;
        _languages.lastItem.toolTip = @"Availability of offline recognition is checked before starting.";
    }
    NSInteger defaultIndex = 0;
    for (NSInteger i = 0; i < _languages.numberOfItems; i++) {
        NSString *candidate = [[_languages itemAtIndex:i].representedObject stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
        if ([candidate caseInsensitiveCompare:DefaultLocale] == NSOrderedSame) { defaultIndex = i; break; }
    }
    if (_languages.numberOfItems) [_languages selectItemAtIndex:defaultIndex];
    [view addSubview:_languages];

    _toggle = [NSButton buttonWithTitle:@"Start captions" target:self action:@selector(toggle:)];
    _toggle.frame = NSMakeRect(26, 123, 236, 42);
    _toggle.bezelStyle = NSBezelStyleRounded;
    _toggle.keyEquivalent = @"\r";
    _toggle.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    [view addSubview:_toggle];
    _preview = [NSButton buttonWithTitle:@"Preview overlay" target:self action:@selector(preview:)];
    _preview.frame = NSMakeRect(277, 123, 191, 42);
    _preview.bezelStyle = NSBezelStyleRounded;
    [view addSubview:_preview];

    _status = [NSTextField wrappingLabelWithString:@"Off. No audio is being captured."];
    _status.frame = NSMakeRect(30, 77, 438, 43);
    _status.textColor = NSColor.secondaryLabelColor;
    _status.font = [NSFont systemFontOfSize:13];
    [view addSubview:_status];
    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(30, 67, 436, 2)];
    line.boxType = NSBoxSeparator;
    [view addSubview:line];
    NSTextField *privacy = [NSTextField wrappingLabelWithString:@"System playback audio only. No microphone or screen recording. Speech stays on this Mac; no transcript history."];
    privacy.frame = NSMakeRect(30, 18, 436, 38);
    privacy.font = [NSFont systemFontOfSize:12];
    privacy.textColor = NSColor.secondaryLabelColor;
    [view addSubview:privacy];
}

- (void)setupOverlay {
    _overlay = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 760, 104)
                                        styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                          backing:NSBackingStoreBuffered defer:NO];
    _overlay.opaque = NO;
    _overlay.backgroundColor = NSColor.clearColor;
    _overlay.level = NSFloatingWindowLevel;
    _overlay.floatingPanel = YES;
    _overlay.hidesOnDeactivate = NO;
    _overlay.ignoresMouseEvents = YES;
    _overlay.hasShadow = YES;
    _overlay.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                 NSWindowCollectionBehaviorFullScreenAuxiliary |
                                 NSWindowCollectionBehaviorIgnoresCycle;
    NSView *body = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 760, 104)];
    body.wantsLayer = YES;
    body.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0.06 alpha:0.91].CGColor;
    body.layer.cornerRadius = 19;
    body.layer.masksToBounds = YES;
    body.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _overlay.contentView = body;
    _caption = [NSTextField wrappingLabelWithString:@""];
    _caption.frame = NSMakeRect(20, 12, 720, 80);
    _caption.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _caption.alignment = NSTextAlignmentCenter;
    _caption.textColor = NSColor.whiteColor;
    _caption.font = [NSFont systemFontOfSize:25 weight:NSFontWeightSemibold];
    _caption.maximumNumberOfLines = 2;
    _caption.lineBreakMode = NSLineBreakByTruncatingHead;
    [_caption setAccessibilityLabel:@"Live captions"];
    [body addSubview:_caption];
}

- (void)showControls:(id)sender {
    (void)sender;
    [NSApp activateIgnoringOtherApps:YES];
    [_controls makeKeyAndOrderFront:nil];
}

- (void)positionOverlay {
    // The main display only; no reading the screen or other windows. Display geometry isn't content capture.
    NSScreen *screen = NSScreen.mainScreen ?: NSScreen.screens.firstObject;
    if (!screen) return;
    NSRect visible = screen.visibleFrame;
    CGFloat width = MIN(820.0, MAX(280.0, visible.size.width - 80.0));
    CGFloat y = NSMinY(visible) + 62.0;
    [_overlay setFrame:NSMakeRect(NSMidX(visible) - width / 2.0, y, width, 104.0) display:YES];
}

- (void)showCaption:(NSString *)text {
    _caption.stringValue = text ?: @"";
    if (!text.length) { [_overlay orderOut:nil]; return; }
    [self positionOverlay];
    [_overlay orderFrontRegardless];
}

- (void)preview:(id)sender {
    (void)sender;
    if (_starting || _capturing) return;
    _generation++;
    NSUInteger token = _generation;
    [self showCaption:@"Preview only. Your spoken words will appear here."];
    _status.stringValue = @"Preview only. No audio is being captured.";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self->_generation != token || self->_capturing || self->_starting) return;
        [self showCaption:nil];
        self->_status.stringValue = @"Off. No audio is being captured.";
    });
}

- (void)updateControls {
    BOOL active = _starting || _capturing;
    _toggle.title = active ? @"Stop captions" : @"Start captions";
    _menuToggle.title = active ? @"Stop captions" : @"Start live captions";
    _menuItem.button.title = active ? @"CC ●" : @"CC";
    _menuItem.button.toolTip = _capturing ? @"Captionlet is capturing system audio locally" : (_starting ? @"Captionlet is starting" : @"Captionlet (inactive)");
    _languages.enabled = !active;
    _preview.enabled = !active;
}

- (void)toggle:(id)sender {
    (void)sender;
    if (_capturing || _starting) { [self stopWithMessage:nil]; return; }
    [self begin];
}

- (void)begin {
    [self showCaption:nil];
    NSString *identifier = _languages.selectedItem.representedObject;
    if (!identifier) { _status.stringValue = @"Choose an available speech language first."; return; }
    _recognizer = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:identifier]];
    // Never start system audio (and never send it elsewhere) if offline speech is unavailable.
    if (!_recognizer || !_recognizer.supportsOnDeviceRecognition) {
        [self stopWithMessage:@"Offline recognition isn’t supported for this language on your Mac. Try another language. No audio was captured."];
        return;
    }
    _starting = YES;
    _generation++;
    NSUInteger generation = _generation;
    [self updateControls];
    _status.stringValue = @"Requesting Speech Recognition permission; no audio capture yet.";
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_generation != generation || !self->_starting) return;
            if (status != SFSpeechRecognizerAuthorizationStatusAuthorized) {
                [self stopWithMessage:@"Speech Recognition access is not granted. Change it in System Settings → Privacy & Security if you want to proceed."];
                return;
            }
            [self startAuthorized];
        });
    }];
}

- (void)startAuthorized {
    if (!_recognizer.supportsOnDeviceRecognition || !_recognizer.isAvailable) {
        [self stopWithMessage:@"On-device recognition is currently unavailable. Try again when the language is available; no audio was captured."];
        return;
    }

    _tap = [[SystemAudioTap alloc] init];
    _status.stringValue = @"Opening the audio-only tap. macOS may request system audio permission.";
    NSError *error = nil;
    if (![_tap start:&error]) {
        [self stopWithMessage:error.localizedDescription ?: @"Could not open system audio. Check system audio recording permission."];
        return;
    }
    _format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:_tap.sampleRate channels:1];
    if (!_format) { [self stopWithMessage:@"Cannot use this audio format."]; return; }
    _starting = NO;
    _capturing = YES;
    _consecutiveErrors = 0;
    _everReceivedFrames = NO;
    _lastDropCount = 0;
    _started = NSProcessInfo.processInfo.systemUptime;
    _lastCaption = _started;
    [self updateControls];
    _status.stringValue = @"On · listening to system playback only. Waiting for speech…";
    if (![self startSpeechTask]) return;

    _timer = [NSTimer timerWithTimeInterval:0.12 target:self selector:@selector(drain:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (BOOL)startSpeechTask {
    if (!_capturing || !_recognizer || !_recognizer.supportsOnDeviceRecognition || !_recognizer.isAvailable) {
        [self stopWithMessage:@"On-device Speech Recognition became unavailable. Capture stopped."];
        return NO;
    }
    _recognitionEpoch++;
    NSUInteger epoch = _recognitionEpoch;
    _request = [[SFSpeechAudioBufferRecognitionRequest alloc] init];
    _request.requiresOnDeviceRecognition = YES;   // never permit a network fallback
    _request.shouldReportPartialResults = YES;
    _request.taskHint = SFSpeechRecognitionTaskHintDictation;
    _taskStarted = NSProcessInfo.processInfo.systemUptime;
    _lastHypothesis = nil;
    _rolling = NO;
    __weak CaptionApp *weakSelf = self;
    _task = [_recognizer recognitionTaskWithRequest:_request resultHandler:^(SFSpeechRecognitionResult *result, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            CaptionApp *self = weakSelf;
            if (!self || !self->_capturing || self->_recognitionEpoch != epoch) return;
            if (result) {
                NSString *hypothesis = CaptionTail(result.bestTranscription.formattedString);
                if (hypothesis.length && ![hypothesis isEqualToString:self->_lastHypothesis]) {
                    self->_lastHypothesis = hypothesis;
                    [self showCaption:hypothesis];
                    self->_lastCaption = NSProcessInfo.processInfo.systemUptime;
                    self->_consecutiveErrors = 0;
                }
            }
            if (error) {
                self->_consecutiveErrors++;
                if (self->_consecutiveErrors >= 4) {
                    [self stopWithMessage:@"Offline recognition stopped unexpectedly. Try another language or restart captions."];
                } else if (!self->_rolling) {
                    self->_status.stringValue = @"On · speech paused, retrying locally…";
                    [self scheduleRollAfter:0.7];
                }
            } else if (result.isFinal && !self->_rolling) {
                [self scheduleRollAfter:0.0];
            }
        });
    }];
    if (!_task) { [self stopWithMessage:@"Could not start offline Speech Recognition."]; return NO; }
    return YES;
}

// Finish this session and begin another. No disk audio cache or online fallback.
// Buffered system audio is preserved in the bounded ring during the transition.
- (void)scheduleRollAfter:(NSTimeInterval)delay {
    if (!_capturing || _rolling) return;
    _rolling = YES;
    NSUInteger generation = _generation;
    _recognitionEpoch++; // Ignore old callbacks immediately.
    [_request endAudio];
    [_task cancel];
    _request = nil;
    _task = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self->_capturing && self->_generation == generation) [self startSpeechTask];
    });
}

- (void)drain:(NSTimer *)timer {
    (void)timer;
    if (!_capturing || !_tap.ring) return;
    AudioRing *ring = _tap.ring;
    if (atomic_load_explicit(&ring->malformed, memory_order_relaxed)) {
        [self stopWithMessage:@"Audio layout changed unexpectedly. Restart captions after changing playback devices."];
        return;
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!_rolling && now - _taskStarted >= RotationInterval) [self scheduleRollAfter:0.0];
    if (_request && !_rolling) {
        // Drain enough for two timer intervals. Bounded work per tick, independent of input callback.
        AVAudioFrameCount chunk = (AVAudioFrameCount)ceil(_tap.sampleRate * 0.25);
        NSUInteger loops = 0;
        while (AudioRingAvailable(ring) > 0 && loops++ < 4) {
            AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_format frameCapacity:chunk];
            if (!pcm || !pcm.floatChannelData) {
                [self stopWithMessage:@"Could not allocate a speech audio frame."]; return;
            }
            size_t count = AudioRingPop(ring, pcm.floatChannelData[0], chunk);
            if (!count) break;
            _everReceivedFrames = YES;
            pcm.frameLength = (AVAudioFrameCount)count;
            [_request appendAudioPCMBuffer:pcm];
        }
    }
    size_t droppedCount = atomic_load_explicit(&ring->dropped, memory_order_relaxed);
    if (droppedCount != _lastDropCount) {
        _lastDropCount = droppedCount;
        _status.stringValue = @"On · audio buffer overrun; some speech may have been skipped.";
    } else if (_everReceivedFrames && !_rolling) {
        _status.stringValue = @"On · system audio only · offline recognition.";
    } else if (!_everReceivedFrames && now - _started > 7.0) {
        _status.stringValue = @"On · no audio arriving yet. Play audio and check System Audio Recording permission.";
    }
    if (_caption.stringValue.length && now - _lastCaption > CaptionIdleSeconds) [self showCaption:nil];
}

- (void)stopWithMessage:(NSString *)message {
    _generation++;
    _recognitionEpoch++;
    _starting = NO;
    _capturing = NO;
    _rolling = NO;
    [_timer invalidate]; _timer = nil;
    [_tap stop]; _tap = nil; // Stop audio ingestion and free/zero the ring before ending recognition.
    [_request endAudio]; [_task cancel];
    _request = nil; _task = nil; _recognizer = nil; _format = nil; _lastHypothesis = nil;
    [self showCaption:nil];
    [self updateControls];
    _status.stringValue = message ?: @"Off. No audio is being captured.";
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        (void)argc; (void)argv;
        if (@available(macOS 14.2, *)) {
            NSApplication *app = NSApplication.sharedApplication;
            __attribute__((objc_precise_lifetime)) CaptionApp *delegate = [[CaptionApp alloc] init];
            [app setActivationPolicy:NSApplicationActivationPolicyRegular];
            app.delegate = delegate;
            [app run];
        } else {
            fprintf(stderr, "Captionlet requires macOS 14.2 or newer.\n");
            return 1;
        }
    }
    return 0;
}
