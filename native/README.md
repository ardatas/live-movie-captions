# Captionlet — native macOS prototype

Same-language live subtitles for audio playing on your Mac. Captionlet is the provisional product name; the application bundle identifier is intentionally stable (`com.ardatas.live-movie-captions`).

**Status: local macOS prototype.** The source built successfully with the macOS 15.5 SDK on an Apple Silicon Mac running macOS 15.6.1. The ad-hoc signature, bundle plist, and portable audio-buffer tests passed. The app has not been launched or given capture permissions, so actual playback audio, on-device recognition, fullscreen behavior, and TCC prompts still require an explicit user-led test. The browser prototype remains separate at the repository root.

## What it does

- A small control window and menu-bar CC button. You choose the spoken language and explicitly Start or Stop.
- A floating, click-through, two-line subtitle panel on the main display. It tries to join full-screen Spaces; behavior can vary with display arrangement and individual apps.
- `Preview overlay` shows sample text for four seconds without capturing audio.
- Only a private Core Audio global output mix is tapped, not the microphone, display pixels, app contents, or keyboard.
- Same-language Speech recognition, with no translation. It refuses to start if the selected recognizer doesn't support offline recognition and every request explicitly requires it.
- Appless playback output continues normally: Captionlet does not switch devices, mute, install drivers, inject into other apps or access video.
- No transcript history, cloud ASR, telemetry, stored audio files or network fallback in this prototype. The short in-memory audio ring is bounded and drained; on Stop the tap is gated off, torn down and the ring wiped. OS speech resources are canceled.

## Requirements

- macOS **14.2+**, a Mac with a supported on-device Speech Recognition language.
- Xcode or Apple Command Line Tools with a macOS 14.2+ SDK for local compilation.
- macOS System Audio Recording and Speech Recognition permission, prompted on first explicit Start. There is no microphone, screen recording, Accessibility, camera or automation permission request.
- No external dependencies/API keys. No network request by the application to a speech provider. macOS itself may manage availability of on-device language assets; if local recognition is unavailable the app stops rather than fallback.

## Build a local app

On the target Mac, open Terminal in this folder. Run:

```sh
./scripts/test.sh
./scripts/build-macos.sh
open build/Captionlet.app
```

The build produces `build/Captionlet.app` and `build/Captionlet-macOS.zip` for the target Mac's CPU. It is an ad-hoc-signed **local test build**, not Developer ID signed/notarized distribution. For sharing beyond personal testing, set up Apple's proper distribution/signing process; do not bypass Gatekeeper. The command does not install dependencies, change system settings, or capture audio.

The bundled build script compiles on macOS; Linux can only run the portable tests. This local build is arm64. Actual playback-audio permission and live speech behavior still require a Mac test.

## Test without capturing personal audio

1. Close media, meetings, notifications and other audio before launching. Build and launch the app; do **not** click Start yet.
2. On launch, confirm the status is Off. Choose Preview overlay. Confirm it appears and clears within four seconds, no audio indicator/permission prompt, no click interception.
3. For an explicit opt-in synthetic test only: prepare a short known speech clip yourself. Choose the spoken language, click Start, grant only the native permissions if comfortable, and play the clip using your usual player. Verify intelligibility, latency, speaker output unchanged, no microphone or screen permission request. If your language is unsupported, the app must fail closed.
4. Click Stop. Verify captions vanish immediately, no further displayed text, audio indicator ends. Try two start/stop cycles, closing the controls while captioning, and stopping via menu bar.
5. For a sustained test, use a synthetic 90-second speech clip, check continuity across the 45-second recognition rollover and the absence of growing memory/backlog. Try an output-device route change separately; restart if needed. No real-world continuous capture or distribution before these tests.
6. Quit and verify capture cannot continue. Ensure a fresh launch is always Off. Check offline playback while disconnected from networking to confirm local behavior if the language model is installed.

## Architecture / limitations

`SystemAudioTap` creates a mono global process tap and private aggregate device. It reads Core Audio's actual PCM format, stops for unsupported layouts, and never opens hardware inputs. Hardware callback copies float samples into a bounded lock-free SPSC ring. A main-thread timer passes PCM frames to an on-device `SFSpeechAudioBufferRecognitionRequest`; partial transcription hypotheses become a recent rolling caption. Sessions restart approximately every 45 seconds. Caption quality and timing depend on the language model, speech/music mix and hardware. Mixed simultaneous speakers, unsupported languages, protected playback, device changes, and full-screen overlays are not guaranteed. Short session rollover gaps/revisions are possible; exact latency is unmeasured.

This MVP deliberately avoids a virtual driver, screen-capture fallback and microphone fallback. It does not claim to intercept DRM-protected audio; respect service and OS restrictions. If OS playback isn't exposed to the documented audio-only API, no captions are generated for it.

## Portable check

```sh
./scripts/test.sh
```

Tests cover empty queue, ring wrap, overflow without overwrite, unsigned-counter rollover, recording gate, 60,000 concurrent ordered samples, disposal, and privacy declarations. They run on Linux/macOS with a C11 compiler. The macOS AppKit/Speech/CoreAudio implementation requires the SDK and cannot be compiled or runtime-tested by those portable tests.

## Primary references

- [Apple: Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- [Apple: mono global tap initializer](https://developer.apple.com/documentation/coreaudio/catapdescription/initmonoglobaltapbutexcludeprocesses:)
- [Apple: audio-only permission usage description](https://developer.apple.com/documentation/bundleresources/information-property-list/nsaudiocaptureusagedescription)
- [Apple: require on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)
- [Apple: supports on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition)
