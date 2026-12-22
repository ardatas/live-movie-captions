<p align="center">
  <img src="docs/captionlet-icon.svg" alt="Captionlet logo" width="110" height="110" />
</p>

<h1 align="center">Captionlet</h1>
<p align="center"><strong>Words, as they happen.</strong></p>
<p align="center">Same-language live captions for the audio already playing on your Mac.</p>

Captionlet is an experimental native macOS app for making spoken audio easier to follow without pausing playback. It is designed to place a quiet, floating caption overlay on top of your existing apps while transcribing their system audio locally. It does not translate speech.

**Prototype status (v0.2):** the native app builds with a language-pack manager and a bundled local Vosk engine. The local build was verified on Apple Silicon with macOS 15.6.1 and the macOS 15.5 SDK. Portable buffer and archive-fixture tests pass. An isolated English-pack integration test downloaded and validated the official model, installed it, correctly decoded a 48 kHz synthetic speech file, and removed the model afterward. The other five catalog entries have not been tested end-to-end. No live system-audio capture or capture-permission test was performed; transcription quality, latency, long-running capture and full-screen behavior remain unvalidated. There is no notarized public distribution yet.

## What you see

<p align="center"><img src="docs/native-controls.png" width="620" alt="Native Captionlet controls, German language selected, Manage languages, Start captions and Preview overlay buttons, and Off status" /></p>

*Actual v0.2 AppKit control view rendered offscreen for documentation with a neutral demo language. No audio was captured. The Manage languages button opens the separate pack manager below.*

<p align="center"><img src="docs/native-language-packs.png" width="720" alt="Native language-pack manager showing six uninstalled languages, their download sizes and Download buttons" /></p>

*Actual v0.2 language-pack manager rendered with an empty documentation-only model directory. No models were downloaded for this screenshot.*

<p align="center"><img src="docs/native-overlay-preview.png" width="760" alt="Floating caption panel showing the synthetic text Preview only. Your spoken words will appear here." /></p>

*Actual caption overlay view rendered with synthetic preview text. This is not a recording or a live transcription result.*

## Features

- A compact macOS control window and menu-bar caption control.
- System playback audio only: no microphone, screen capture, Accessibility, camera, or app-content permission.
- Explicit Start and Stop. The app always launches with recording off.
- A floating, click-through subtitle panel on the main display, designed to avoid interrupting playback or taking keyboard focus.
- A no-capture **Preview overlay** option to see the caption format.
- Same-language, local speech recognition using optional downloadable Vosk packs or macOS-managed Apple Speech languages. No cloud recognition fallback.
- Download and delete Captionlet-owned language packs from the UI; downloads are optional and explicitly initiated.
- No account, API key, audio files, or transcript history required. No translation or caption export in this prototype.

## Requirements

| Requirement | Details |
| --- | --- |
| Operating system | macOS 14.2 or newer |
| Language | An installed Captionlet pack or a locally available Apple Speech language |
| Build tools | Apple Command Line Tools or Xcode with a macOS 14.2+ SDK; internet on a first uncached build |
| Permissions | System Audio Recording; Speech Recognition when the Apple recognition engine is used |

Captionlet provides two distinct local recognition paths: an installed Captionlet/Vosk pack, or Apple Speech with system-managed on-device language assets. Apple determines support and availability per Mac and locale; the app checks those capabilities before capturing. Captionlet cannot install or delete Apple's separate language assets. See [Apple's on-device recognition documentation](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition).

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

The build fetches a pinned Vosk 0.3.44 universal runtime wheel (about 4.7 MB) from PyPI if needed, verifies its expected SHA-256 digest and bundles the native library. It does not download recognition model weights.

These are local ad-hoc-signed development artifacts, not notarized releases. They are not produced for every Mac architecture automatically. A source build is the intended way to try the prototype; respect macOS security prompts and do not bypass Gatekeeper. See [native/README.md](native/README.md) for additional build and test details.

## Using the app

1. Open Captionlet. The status should say **Off. No audio is being captured.**
2. On first launch, the optional language-pack manager opens. Download the languages you want or close it if you prefer an available Apple system language. Reopen it later via **Manage languages…**.
3. Select the spoken language from the main menu. An installed model is labeled **Captionlet pack**; separately available Apple recognizers are labeled **Apple (system)**. Choose the language actually being spoken, not a translation target.
4. Click **Preview overlay** to verify the caption's appearance. This shows a fixed example for about four seconds without capturing audio.
5. When you are ready, choose **Start captions**. macOS may request system-audio access and, for the Apple Speech engine, Speech Recognition permission. These are required only for live captioning. Do not grant unrelated permissions.
6. Play the audio you want to caption in your usual application. The intended behavior is to show recent recognition results near the bottom of the main display.
7. Choose **Stop captions** in the control window or menu bar when you finish. Closing the control window is not a substitute for explicitly stopping an active session. Quit the app to end the session completely.

If the selected recognition engine cannot load its local language model, try another installed or available language. Captionlet does not silently use online recognition.

## Optional offline language packs

The Captionlet-owned Vosk catalog offers six small models. Download sizes are approximate ZIP transfer sizes; installed files use additional disk space.

| Spoken language | Download size |
| --- | ---: |
| German | 45 MB |
| English (US) | 40 MB |
| Turkish | 35 MB |
| French | 41 MB |
| Spanish | 39 MB |
| Italian | 48 MB |

Use **Manage languages…** while captioning is off. Choose **Download**, wait for the model to install, and use it in the main window. A newly installed pack is selected automatically. Select **Delete** and confirm to remove its files; it can be downloaded again later. An incomplete installation can be removed and retried. A download can be canceled while in progress. Nothing is installed automatically at first launch.

These are app-owned models from the official [Vosk catalog](https://alphacephei.com/vosk/models), stored in `~/Library/Application Support/Captionlet/LanguagePacks/`. The manager restricts model downloads to the official HTTPS origin, validates ZIP paths, sizes and CRC checksums, and records the downloaded archive's SHA-256 digest in a local installation receipt. Vosk does not publish per-pack digests for comparison here, so the receipt is not a publisher signature. Model downloads require an internet connection; installed packs are used locally without uploading speech.

## Technical design

The native application is written in Objective-C and C11 using AppKit, Core Audio, AVFoundation, Apple's Speech framework, and an embedded Vosk/Kaldi speech runtime. The app uses the following audio-only data path:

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
Apple Speech (AVAudioPCMBuffer) OR Vosk local decoder
    |
    v
Recent partial text -> click-through AppKit subtitle panel
```

| Component | Purpose |
| --- | --- |
| [`SystemAudioTap`](native/Sources/SystemAudioTap.m) | Creates and tears down the documented Core Audio global output tap and private aggregate device. Reads the tap's actual PCM layout and does not open hardware microphone input. |
| [`AudioRing`](native/Sources/AudioRing.c) | Bounded single-producer/single-consumer queue using C11 atomics. Handles audio outside the UI thread, bounded overflow, recording gates, and teardown. |
| [`CaptionApp`](native/Sources/main.m) | AppKit controls and overlay, user-requested capture start/stop, local recognition, partial results, and resource lifecycle. |
| [`LanguagePacks`](native/Sources/LanguagePacks.m) / [`PackArchive`](native/Sources/PackArchive.m) | Optional model downloads, archive validation, local installation receipts and deletion. |
| [`VoskCaptionSession`](native/Sources/VoskCaptionSession.m) | Loads the bundled Vosk library, prepares the selected local model, converts PCM samples and sends recent partial/final text back to the interface on the main queue. |
| [`native/Tests`](native/Tests/) | Portable C11 audio-ring tests and macOS pack/archive tests. |

The Core Audio callback transfers PCM data into the ring instead of doing recognition work. Bounded batches feed the selected recognizer. The Apple Speech implementation requests partial results and rotates sessions approximately every 45 seconds. The Vosk path runs on a separate serial worker, converts float PCM to 16-bit samples and returns partial/final text. Exact end-to-end latency has not yet been measured. The app stops on unsupported input format or failed local recognition rather than switching to screen capture, microphone capture, or cloud speech.

The tap uses Apple's documented [Core Audio taps API](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps), introduced with macOS 14.2. The Apple Speech path explicitly sets [`requiresOnDeviceRecognition`](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) and checks matching support.

## Privacy and permissions

- Captionlet starts in the Off state and requests capture only after an explicit Start.
- Only output audio made available by the Core Audio tap is processed. The app does not extract video frames, inspect other app contents, install a virtual driver, switch playback devices, or use microphone or screen recording fallbacks.
- The recognition path is restricted to local processing. Audio is held temporarily in a bounded in-memory ring; there is no transcript history or uploaded audio in this prototype. An explicit language-pack download connects only to its official model host and contains no captured audio.
- Stop gates audio ingestion, tears down the tap and aggregate device, clears the ring, ends recognition, and removes displayed captions.
- A global playback mix may contain multiple simultaneous apps, calls or notifications. Close unrelated audio or pause Captionlet before private media; only use it with audio you are entitled to transcribe.

## Current limitations

- Live capture and recognition have not yet been fully evaluated across languages, hardware, routes, or long-running sessions. Captions may lag, omit words, or revise partial results.
- A system-managed speech-recognition locale may be unavailable locally. Optional Captionlet packs require a successful download/install before use. No network recognition fallback is provided.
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
# macOS-only pack/archive checks; see native README for test details
./native/scripts/test-packs.sh
```

An optional maintainer smoke test, `./native/scripts/test-packs.sh --download-smoke-test`, downloads the English pack into an isolated temporary directory and tests a locally synthesized speech file without playback or capture. It removes the temporary model after validation. The default tests do not download model weights.

For an intentional capture test, use a short synthetic or consented speech clip with no unrelated audio playing. Verify selected-language recognition, start/stop behavior, unchanged speaker output, and offline operation. Measure end-to-end delay and dropped words before making performance claims. Longer synthetic playback tests should check recognition rollover and buffer behavior.

The AppKit, Core Audio and Speech implementation can be built and exercised only on a compatible Mac; Linux can run the portable C tests without native audio capture.
