<p align="center">
  <img src="docs/captionlet-icon.svg" alt="Captionlet logo" width="110" height="110" />
</p>

<h1 align="center">Captionlet</h1>
<p align="center"><strong>Words, as they happen.</strong></p>
<p align="center">Same-language live captions for the audio already playing on your Mac.</p>

Captionlet is an experimental native macOS app for making spoken audio easier to follow without pausing playback. It is designed to place a quiet, floating caption overlay on top of your existing apps while transcribing their system audio locally. It does not translate speech.

**Prototype status:** the native app builds and its portable buffer tests pass. The initial local build was verified on Apple Silicon with macOS 15.6.1 and the macOS 15.5 SDK. Real-world transcription quality, end-to-end delay, long-running capture, and full-screen compatibility are not validated production guarantees. There is no notarized public distribution yet.

## What you see

<p align="center"><img src="docs/native-controls.png" width="620" alt="Native Captionlet controls, German language selected, Start captions and Preview overlay buttons, and Off status" /></p>

*Actual initial AppKit control view rendered offscreen for documentation. The language is a neutral demo selection; no audio was captured.*

<p align="center"><img src="docs/native-overlay-preview.png" width="760" alt="Floating caption panel showing the synthetic text Preview only. Your spoken words will appear here." /></p>

*Actual caption overlay view rendered with synthetic preview text. This is not a recording or a live transcription result.*

## Features

- A compact macOS control window and menu-bar caption control.
- System playback audio only: no microphone, screen capture, Accessibility, camera, or app-content permission.
- Explicit Start and Stop. The app always launches with recording off.
- A floating, click-through subtitle panel on the main display, designed to avoid interrupting playback or taking keyboard focus.
- A no-capture **Preview overlay** option to see the caption format.
- Same-language, local speech recognition. If local recognition is unavailable, the initial implementation refuses to fall back to a cloud recognizer.
- No account, API key, audio files, or transcript history required. No translation or caption export in this prototype.

## Requirements

| Requirement | Details |
| --- | --- |
| Operating system | macOS 14.2 or newer |
| Language | An available local recognition model for the selected spoken language |
| Build tools | Apple Command Line Tools or Xcode with a macOS 14.2+ SDK |
| Permissions | System Audio Recording; Speech Recognition when the Apple recognition engine is used |

Local recognition availability is not the same as the full list of languages in the selection menu. Apple's Speech framework determines whether on-device recognition is supported and available for a particular Mac and locale; the app checks those capabilities before capturing. This is an experimental implementation, not a guarantee of support for every locale. See [Apple's on-device recognition documentation](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition).

## Build and run

Clone this repository on your Mac and build the native app:

```sh
git clone https://github.com/ardatas/live-movie-captions.git
cd live-movie-captions/native
./scripts/test.sh
./scripts/build-macos.sh
open build/Captionlet.app
```

The build script creates:

- `native/build/Captionlet.app`: the application bundle for your Mac's CPU architecture.
- `native/build/Captionlet-macOS.zip`: the packaged application for personal testing.

These are local ad-hoc-signed development artifacts, not notarized releases. They are not produced for every Mac architecture automatically. A source build is the intended way to try the prototype; respect macOS security prompts and do not bypass Gatekeeper. See [native/README.md](native/README.md) for additional build and test details.

## Using the app

1. Open Captionlet. The status should say **Off. No audio is being captured.**
2. Select the language actually being spoken in your audio, not the language you want to translate into.
3. Click **Preview overlay** to verify the caption's appearance. This shows a fixed example for about four seconds without capturing audio.
4. When you are ready, choose **Start captions**. macOS may request system-audio access and, for the Apple Speech engine, Speech Recognition permission. These are required only for live captioning. Do not grant unrelated permissions.
5. Play the audio you want to caption in your usual application. The intended behavior is to show recent recognition results near the bottom of the main display.
6. Choose **Stop captions** in the control window or menu bar when you finish. Closing the control window is not a substitute for explicitly stopping an active session. Quit the app to end the session completely.

If the selected local language is unsupported or the recognizer is unavailable, try another supported language or check language availability with macOS. Captionlet does not silently use online recognition.

## Technical design

The native application is written in Objective-C and C11 using AppKit, Core Audio, AVFoundation, and Apple's Speech framework. The initial implementation uses the following audio-only data path:

```text
Mac playback mix
    |
    v
Core Audio global process tap + private aggregate device
    |
    v
Bounded lock-free SPSC ring (mono Float32 PCM)
    |
    v
AVAudioPCMBuffer -> on-device speech recognizer
    |
    v
Recent partial text -> click-through AppKit subtitle panel
```

| Component | Purpose |
| --- | --- |
| [`SystemAudioTap`](native/Sources/SystemAudioTap.m) | Creates and tears down the documented Core Audio global output tap and private aggregate device. Reads the tap's actual PCM layout and does not open hardware microphone input. |
| [`AudioRing`](native/Sources/AudioRing.c) | Bounded single-producer/single-consumer queue using C11 atomics. Handles audio outside the UI thread, bounded overflow, recording gates, and teardown. |
| [`CaptionApp`](native/Sources/main.m) | AppKit controls and overlay, user-requested capture start/stop, local recognition, partial results, and resource lifecycle. |
| [`native/Tests`](native/Tests/) | Portable C11 tests for queue edge cases, overflow, wraparound, gates and concurrent ordered samples. |

The Core Audio callback transfers PCM data into the ring instead of doing recognition work. A timer drains bounded batches for recognition; the Apple Speech implementation requests partial results, retains only recent text, and rotates sessions approximately every 45 seconds. Exact end-to-end latency has not yet been measured. The app stops on unsupported input format or failed local recognition rather than switching to screen capture, microphone capture, or cloud speech.

The tap uses Apple's documented [Core Audio taps API](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps), introduced with macOS 14.2. The Apple Speech path explicitly sets [`requiresOnDeviceRecognition`](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) and checks matching support.

## Privacy and permissions

- Captionlet starts in the Off state and requests capture only after an explicit Start.
- Only output audio made available by the Core Audio tap is processed. The app does not extract video frames, inspect other app contents, install a virtual driver, switch playback devices, or use microphone or screen recording fallbacks.
- The recognition path is restricted to local processing. Audio is held temporarily in a bounded in-memory ring; there is no transcript history or uploaded audio in this prototype.
- Stop gates audio ingestion, tears down the tap and aggregate device, clears the ring, ends recognition, and removes displayed captions.
- A global playback mix may contain multiple simultaneous apps, calls or notifications. Close unrelated audio or pause Captionlet before private media; only use it with audio you are entitled to transcribe.

## Current limitations

- Live capture and recognition have not yet been fully evaluated across languages, hardware, routes, or long-running sessions. Captions may lag, omit words, or revise partial results.
- A supported speech-recognition locale may be unavailable locally. No network recognition fallback is provided; language assets are governed by the selected recognition engine.
- Captions remain in the original language; translation and automatically detecting or separating simultaneous speakers are outside the current scope.
- The initial overlay targets the main display; full-screen Spaces and multiple displays are not guaranteed.
- Protected playback may not expose audio to the documented tap. Captionlet neither bypasses DRM nor promises compatibility with every streaming service.
- The bundled app remains a development build. Public distribution requires appropriate code signing and notarization.

## Browser prototypes

<p align="center"><img src="docs/landing-concept-preview.png" width="760" alt="Concept landing page showing an original synthetic animated city scene with prerecorded captions" /></p>

*Screenshot of the separately developed landing-page concept. Its animation, audio, and caption timing are synthetic and scripted; it does not listen to the computer or demonstrate real live recognition.*

The root HTML, CSS and JavaScript files are the original browser experiment. They support local video selection, a scripted caption demonstration and optional browser-specific speech recognition from the microphone. This older experiment is separate from the native audio-only app; microphone recognition depends on browser support and may use the browser provider's network services. The root prototype does not implement native system-audio capture and is not the recommended product path.

```sh
python3 -m http.server 8765 --bind 127.0.0.1
# Open http://127.0.0.1:8765
node --test captions.test.mjs
```

## Development and testing

Run the portable native checks from the repository root:

```sh
./native/scripts/test.sh
```

For an intentional capture test, use a short synthetic or consented speech clip with no unrelated audio playing. Verify selected-language recognition, start/stop behavior, unchanged speaker output, and offline operation. Measure end-to-end delay and dropped words before making performance claims. Longer synthetic playback tests should check recognition rollover and buffer behavior.

The AppKit, Core Audio and Speech implementation can be built and exercised only on a compatible Mac; Linux can run the portable C tests without native audio capture.
