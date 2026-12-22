#import <AppKit/AppKit.h>
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import "SystemAudioTap.h"
#import "LanguagePacks.h"
#import "VoskCaptionSession.h"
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
    NSButton *_manage;
    NSWindow *_packWindow;
    NSMutableArray<NSButton *> *_packButtons;
    NSTextField *_packStatus;
    NSProgressIndicator *_packProgress;
    NSButton *_cancelPack;
    LanguagePacks *_packs;
    NSSet<NSString *> *_shownPackIDs;
    CaptionletPack *_previousActivePack;
    VoskCaptionSession *_vosk;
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
    (void)notification; [_packs cancel]; [self stopWithMessage:nil];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    _packs=[LanguagePacks new];
    __weak CaptionApp *weakSelf=self;
    _packs.changed=^{ [weakSelf packStateChanged]; };
    [self setupApplicationMenu];
    [self setupOverlay];
    [self setupControls];
    [self setupStatusMenu];
    [self showControls:nil];
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"CaptionletLanguageSetupSeen"]) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"CaptionletLanguageSetupSeen"];
        [self manageLanguages:nil];
    }
}

- (void)setupApplicationMenu {
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    [bar addItem:root];
    NSMenu *app = [[NSMenu alloc] initWithTitle:AppName];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Captionlet" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *manage=[[NSMenuItem alloc] initWithTitle:@"Manage languages…" action:@selector(manageLanguages:) keyEquivalent:@","];
    manage.target=self; [app addItem:manage];
    [app addItem:NSMenuItem.separatorItem];
    [app addItem:quit];
    root.submenu = app;
    NSApp.mainMenu = bar;
}

- (void)setupStatusMenu {
    _menuItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage *menuIcon=[[NSImage alloc] initWithContentsOfURL:[[NSBundle mainBundle] URLForResource:@"captionlet-menubar-template" withExtension:@"png"]];
    if (menuIcon) { menuIcon.template=YES; menuIcon.size=NSMakeSize(18,18); _menuItem.button.image=menuIcon; _menuItem.button.imagePosition=NSImageLeft; }
    _menuItem.button.title = menuIcon?@"":@"CC";
    _menuItem.button.toolTip = @"Captionlet (inactive)";
    NSMenu *menu = [[NSMenu alloc] initWithTitle:AppName];
    NSMenuItem *controls = [[NSMenuItem alloc] initWithTitle:@"Open Captionlet" action:@selector(showControls:) keyEquivalent:@""];
    controls.target = self;
    [menu addItem:controls];
    _menuToggle = [[NSMenuItem alloc] initWithTitle:@"Start live captions" action:@selector(toggle:) keyEquivalent:@""];
    _menuToggle.target = self;
    [menu addItem:_menuToggle];
    NSMenuItem *manage=[[NSMenuItem alloc] initWithTitle:@"Manage languages…" action:@selector(manageLanguages:) keyEquivalent:@""];
    manage.target=self; [menu addItem:manage];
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
    _controls = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 550, 369)
                                            styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable)
                                              backing:NSBackingStoreBuffered defer:NO];
    _controls.title = AppName;
    _controls.releasedWhenClosed = NO;
    _controls.delegate = self;
    [_controls center];
    NSView *view = _controls.contentView;
    NSTextField *headline = [self label:@"Captionlet" frame:NSMakeRect(28, 313, 494, 40) font:[NSFont systemFontOfSize:32 weight:NSFontWeightSemibold]];
    [view addSubview:headline];
    NSTextField *summary = [NSTextField wrappingLabelWithString:@"Live words for whatever you’re listening to. The captions stay in the original language."];
    summary.frame = NSMakeRect(30, 263, 486, 47);
    summary.font = [NSFont systemFontOfSize:15];
    summary.textColor = NSColor.secondaryLabelColor;
    [view addSubview:summary];

    NSTextField *languageLabel = [self label:@"Spoken language" frame:NSMakeRect(30, 226, 146, 22) font:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium]];
    [view addSubview:languageLabel];
    _languages = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(181, 222, 335, 30) pullsDown:NO];
    [self refreshLanguagePicker];
    _languages.target=self; _languages.action=@selector(languageSelected:);
    [view addSubview:_languages];
    _manage=[NSButton buttonWithTitle:@"Manage languages…" target:self action:@selector(manageLanguages:)];
    _manage.frame=NSMakeRect(181, 183, 335, 35);
    _manage.bezelStyle=NSBezelStyleRounded; [view addSubview:_manage];

    _toggle = [NSButton buttonWithTitle:@"Start captions" target:self action:@selector(toggle:)];
    _toggle.frame = NSMakeRect(26, 134, 270, 42);
    _toggle.bezelStyle = NSBezelStyleRounded;
    _toggle.keyEquivalent = @"\r";
    _toggle.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    [view addSubview:_toggle];
    _preview = [NSButton buttonWithTitle:@"Preview overlay" target:self action:@selector(preview:)];
    _preview.frame = NSMakeRect(308, 134, 210, 42);
    _preview.bezelStyle = NSBezelStyleRounded;
    [view addSubview:_preview];

    _status = [NSTextField wrappingLabelWithString:@"Off. No audio is being captured."];
    _status.frame = NSMakeRect(30, 86, 488, 43);
    _status.textColor = NSColor.secondaryLabelColor;
    _status.font = [NSFont systemFontOfSize:13];
    [view addSubview:_status];
    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(30, 74, 486, 2)];
    line.boxType = NSBoxSeparator;
    [view addSubview:line];
    NSTextField *privacy = [NSTextField wrappingLabelWithString:@"System playback audio only. No microphone or screen recording. Speech stays on this Mac; no transcript history."];
    privacy.frame = NSMakeRect(30, 20, 486, 38);
    privacy.font = [NSFont systemFontOfSize:12];
    privacy.textColor = NSColor.secondaryLabelColor;
    [view addSubview:privacy];
}

- (void)languageSelected:(id)sender {
    (void)sender;
    NSString *selection=_languages.selectedItem.representedObject;
    if (selection) [NSUserDefaults.standardUserDefaults setObject:selection forKey:@"CaptionletSelectedLanguage"];
}

- (void)refreshLanguagePicker {
    NSString *previous=_languages.selectedItem.representedObject ?: [NSUserDefaults.standardUserDefaults stringForKey:@"CaptionletSelectedLanguage"];
    [_languages removeAllItems];
    NSMutableSet *installedIDs=[NSMutableSet set];
    for (CaptionletPack *pack in [CaptionletPack catalog]) {
        if (![_packs isInstalled:pack]) continue;
        [installedIDs addObject:pack.identifier];
        [_languages addItemWithTitle:[NSString stringWithFormat:@"%@ · Captionlet pack",pack.title]];
        _languages.lastItem.representedObject=[@"pack:" stringByAppendingString:pack.identifier];
        _languages.lastItem.toolTip=@"App-owned model. Works offline after installation.";
    }
    _shownPackIDs=[installedIDs copy];
    NSArray<NSLocale *> *locales=[SFSpeechRecognizer.supportedLocales.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSLocale *a,NSLocale *b) {
        return [a.localeIdentifier localizedCaseInsensitiveCompare:b.localeIdentifier];
    }];
    for (NSLocale *locale in locales) {
        SFSpeechRecognizer *recognizer=[[SFSpeechRecognizer alloc] initWithLocale:locale];
        if (!recognizer.supportsOnDeviceRecognition) continue;
        NSString *identifier=locale.localeIdentifier;
        NSString *name=[[NSLocale localeWithLocaleIdentifier:@"en-US"] displayNameForKey:NSLocaleIdentifier value:identifier] ?: identifier;
        [_languages addItemWithTitle:[NSString stringWithFormat:@"%@ · Apple (system)",name]];
        _languages.lastItem.representedObject=[@"apple:" stringByAppendingString:identifier];
        _languages.lastItem.toolTip=@"Apple manages this language asset; availability is checked before starting.";
    }
    NSInteger selected=-1, german=-1;
    for (NSInteger i=0;i<_languages.numberOfItems;i++) {
        NSString *candidate=[_languages itemAtIndex:i].representedObject;
        if ([candidate isEqual:previous]) selected=i;
        if ([[candidate stringByReplacingOccurrencesOfString:@"_" withString:@"-"] caseInsensitiveCompare:[@"apple:" stringByAppendingString:DefaultLocale]]==NSOrderedSame) german=i;
    }
    if (selected>=0) [_languages selectItemAtIndex:selected];
    else if (_languages.numberOfItems) {
        NSString *first=[_languages itemAtIndex:0].representedObject;
        [_languages selectItemAtIndex:([first hasPrefix:@"pack:"]||german<0)?0:german];
    }
    if (!_languages.numberOfItems) {
        [_languages addItemWithTitle:@"Download a language first"];
        _languages.lastItem.representedObject=nil;
    }
}

- (void)manageLanguages:(id)sender {
    (void)sender;
    if (_starting || _capturing) { _status.stringValue=@"Stop captions before managing languages."; return; }
    if (!_packWindow) {
        _packWindow=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,610,440)
            styleMask:(NSWindowStyleMaskTitled|NSWindowStyleMaskClosable) backing:NSBackingStoreBuffered defer:NO];
        _packWindow.title=@"Captionlet · Language packs"; _packWindow.releasedWhenClosed=NO;
        [_packWindow center];
        NSView *body=_packWindow.contentView;
        [body addSubview:[self label:@"Make Captionlet yours" frame:NSMakeRect(24,386,560,40) font:[NSFont systemFontOfSize:27 weight:NSFontWeightSemibold]]];
        NSTextField *description=[NSTextField wrappingLabelWithString:@"Download only the spoken languages you want. Captionlet packs run offline and can be deleted here. Apple’s separate system-managed languages are available in the main menu and aren’t deleted by Captionlet."];
        description.frame=NSMakeRect(24,326,562,58); description.font=[NSFont systemFontOfSize:13]; description.textColor=NSColor.secondaryLabelColor; [body addSubview:description];
        _packButtons=[NSMutableArray array];
        NSArray *catalog=[CaptionletPack catalog];
        for (NSInteger i=0;i<(NSInteger)catalog.count;i++) {
            CaptionletPack *pack=catalog[i]; CGFloat y=287-i*38;
            [body addSubview:[self label:pack.title frame:NSMakeRect(28,y+4,200,25) font:[NSFont systemFontOfSize:15 weight:NSFontWeightMedium]]];
            [body addSubview:[self label:[NSString stringWithFormat:@"~%ld MB transfer",(long)pack.approxMB] frame:NSMakeRect(235,y+4,160,25) font:[NSFont systemFontOfSize:12]]];
            NSButton *button=[NSButton buttonWithTitle:@"Download" target:self action:@selector(packAction:)];
            button.frame=NSMakeRect(424,y,158,32); button.tag=i; button.bezelStyle=NSBezelStyleRounded;
            [_packButtons addObject:button]; [body addSubview:button];
        }
        _packStatus=[NSTextField wrappingLabelWithString:_packs.message];
        _packStatus.frame=NSMakeRect(24,31,420,43); _packStatus.textColor=NSColor.secondaryLabelColor; _packStatus.font=[NSFont systemFontOfSize:12]; [body addSubview:_packStatus];
        _packProgress=[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(28,16,390,12)];
        _packProgress.indeterminate=NO; _packProgress.minValue=0; _packProgress.maxValue=1; _packProgress.hidden=YES; [body addSubview:_packProgress];
        _cancelPack=[NSButton buttonWithTitle:@"Cancel download" target:self action:@selector(cancelPack:)];
        _cancelPack.frame=NSMakeRect(424,24,158,32); _cancelPack.bezelStyle=NSBezelStyleRounded; [body addSubview:_cancelPack];
    }
    [self packStateChanged];
    [NSApp activateIgnoringOtherApps:YES]; [_packWindow makeKeyAndOrderFront:nil];
}

- (void)packStateChanged {
    NSArray *catalog=[CaptionletPack catalog];
    for (NSUInteger i=0;i<_packButtons.count;i++) {
        CaptionletPack *pack=catalog[i]; NSButton *button=_packButtons[i];
        BOOL installed=[_packs isInstalled:pack], hasFiles=[_packs hasPackFiles:pack];
        button.title=installed?@"Delete":(hasFiles?@"Remove incomplete":(_packs.active==pack?@"Installing…":@"Download"));
        button.enabled=!_packs.active && !_starting && !_capturing;
        button.toolTip=hasFiles?@"Remove the actual model files from this Mac.":@"Download this language model over HTTPS.";
    }
    _packStatus.stringValue=_packs.message ?: @"";
    _packProgress.hidden=(_packs.active==nil);
    _packProgress.doubleValue=_packs.progress;
    _cancelPack.hidden=(_packs.active==nil);
    NSMutableSet *installedIDs=[NSMutableSet set];
    for (CaptionletPack *pack in catalog) if ([_packs isInstalled:pack]) [installedIDs addObject:pack.identifier];
    if (!_starting && !_capturing && ![_shownPackIDs isEqualToSet:installedIDs]) {
        [self refreshLanguagePicker];
        if (_previousActivePack && [installedIDs containsObject:_previousActivePack.identifier]) {
            NSString *selection=[@"pack:" stringByAppendingString:_previousActivePack.identifier];
            for (NSMenuItem *item in _languages.itemArray) if ([item.representedObject isEqual:selection]) {
                [_languages selectItem:item]; [self languageSelected:nil]; break;
            }
        }
    }
    _previousActivePack=_packs.active;
    [self updateControls];
}

- (void)packAction:(NSButton *)button {
    if (_starting || _capturing || _packs.active) return;
    NSArray *catalog=[CaptionletPack catalog];
    if (button.tag<0 || (NSUInteger)button.tag>=catalog.count) return;
    CaptionletPack *pack=catalog[(NSUInteger)button.tag];
    if (![_packs hasPackFiles:pack]) { [_packs download:pack]; return; }
    NSAlert *alert=[NSAlert new]; alert.messageText=[NSString stringWithFormat:@"Delete %@ from this Mac?",pack.title];
    alert.informativeText=@"This removes the downloaded model files, not Apple's separate system speech assets. You can download it again later.";
    [alert addButtonWithTitle:@"Delete pack"]; [alert addButtonWithTitle:@"Cancel"];
    if ([alert runModal]==NSAlertFirstButtonReturn) {
        NSError *error=nil;
        if (![_packs remove:pack error:&error]) _packStatus.stringValue=error.localizedDescription?:@"Cannot remove pack.";
    }
}
- (void)cancelPack:(id)sender { (void)sender; [_packs cancel]; }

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
    _menuItem.button.title = _menuItem.button.image ? (active?@"●":@"") : (active?@"CC ●":@"CC");
    _menuItem.button.toolTip = _capturing ? @"Captionlet is capturing system audio locally" : (_starting ? @"Captionlet is starting" : @"Captionlet (inactive)");
    _languages.enabled = !active;
    _preview.enabled = !active;
    _manage.enabled = !active;
    _toggle.enabled = active || !_packs.active;
    for (NSButton *button in _packButtons) button.enabled=!active && !_packs.active;
}

- (void)toggle:(id)sender {
    (void)sender;
    if (_capturing || _starting) { [self stopWithMessage:nil]; return; }
    if (_packs.active) { _status.stringValue=@"Finish or cancel the language download first."; return; }
    [_packWindow orderOut:nil];
    [self begin];
}

- (void)begin {
    [self showCaption:nil];
    NSString *selection = _languages.selectedItem.representedObject;
    if (!selection) { _status.stringValue=@"Choose or download a speech language first."; [self manageLanguages:nil]; return; }
    [self languageSelected:nil];
    if ([selection hasPrefix:@"pack:"]) {
        NSString *identifier=[selection substringFromIndex:5];
        for (CaptionletPack *pack in [CaptionletPack catalog]) {
            if ([pack.identifier isEqual:identifier] && [_packs isInstalled:pack]) { [self beginPack:pack]; return; }
        }
        _status.stringValue=@"This pack is missing. Download it again."; [self manageLanguages:nil]; return;
    }
    if (![selection hasPrefix:@"apple:"]) return;
    NSString *identifier=[selection substringFromIndex:6];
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

- (void)beginPack:(CaptionletPack *)pack {
    _starting=YES; _generation++; NSUInteger generation=_generation;
    [self updateControls];
    _status.stringValue=@"Preparing downloaded offline model; no audio capture yet.";
    NSURL *library=[[[NSBundle mainBundle] privateFrameworksURL] URLByAppendingPathComponent:@"libvosk.dylib"];
    _vosk=[[VoskCaptionSession alloc] initWithLibraryURL:library];
    [_vosk prepareModel:[_packs modelURL:pack] completion:^(NSError *error) {
        if (self->_generation!=generation || !self->_starting) return;
        if (error) { [self stopWithMessage:error.localizedDescription]; return; }
        [self startAuthorized];
    }];
}

- (void)startAuthorized {
    if (!_vosk && (!_recognizer.supportsOnDeviceRecognition || !_recognizer.isAvailable)) {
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
    if (!_vosk) {
        _format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:_tap.sampleRate channels:1];
        if (!_format) { [self stopWithMessage:@"Cannot use this audio format."]; return; }
    }
    _starting = NO;
    _capturing = YES;
    _consecutiveErrors = 0;
    _everReceivedFrames = NO;
    _lastDropCount = 0;
    _started = NSProcessInfo.processInfo.systemUptime;
    _lastCaption = _started;
    [self updateControls];
    _status.stringValue = @"On · listening to system playback only. Waiting for speech…";
    if (_vosk) {
        NSUInteger generation=_generation;
        BOOL ok=[_vosk startWithRing:_tap.ring sampleRate:_tap.sampleRate caption:^(NSString *text) {
            if (self->_generation!=generation || !self->_capturing) return;
            NSString *hypothesis=CaptionTail(text);
            if (hypothesis.length && ![hypothesis isEqual:self->_lastHypothesis]) {
                self->_lastHypothesis=hypothesis; [self showCaption:hypothesis];
                self->_lastCaption=NSProcessInfo.processInfo.systemUptime;
            }
        } failure:^(NSString *message) {
            if (self->_generation==generation && self->_capturing) [self stopWithMessage:message];
        }];
        if (!ok) { [self stopWithMessage:@"Could not initialize the language pack for this audio format."]; return; }
    } else if (![self startSpeechTask]) return;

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
    if (_vosk) { if (atomic_load_explicit(&ring->readPos,memory_order_relaxed)>0) _everReceivedFrames=YES; }
    else if (!_rolling && now - _taskStarted >= RotationInterval) [self scheduleRollAfter:0.0];
    if (!_vosk && _request && !_rolling) {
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
    if (_tap.ring) atomic_store_explicit(&_tap.ring->accepting,false,memory_order_release);
    [_vosk stop]; _vosk=nil;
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
