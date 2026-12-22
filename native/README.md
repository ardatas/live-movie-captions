# Captionlet — native macOS v0.2 prototype

Same-language live subtitles for audio playing on your Mac. Captionlet is the working product name, and the stable application bundle identifier is `com.ardatas.live-movie-captions`.

## Get started

On first launch, **Language packs** opens. Select **Download** next to one or more spoken languages:

| Captionlet pack | Approx. download |
| --- | ---: |
| Deutsch | 45 MB |
| English (US) | 40 MB |
| Türkçe | 35 MB |
| Français | 41 MB |
| Español | 39 MB |
| Italiano | 48 MB |

Each download is explicit; nothing downloads automatically. Once installation completes, select the language marked **Captionlet pack** in the main window (a newly installed pack is selected automatically). Offline packs need system audio permission only when you click **Start captions**. **Manage languages…** is available later in the controls, application menu, and menu-bar menu. **Delete** removes the actual packs from this Mac, after you confirm. **Remove incomplete** handles a damaged previous installation. Download/pack management is disabled while captions are active. Sizes are upstream approximate compressed sizes; installed files are larger.

Apple's separate **Apple (system)** languages use its on-device recognizer and may require Speech Recognition authorization as well. On macOS 14/15, Apple manages those models, and Captionlet cannot download or delete them via a public API. The newer macOS 26+ `AssetInventory` manages system reservations/releases, not app-owned model files or guaranteed immediate disk deletion. Captionlet does not pretend otherwise. Available Apple locales are listed separately, and a request is always required to stay on-device; unsupported/unavailable recognizers fail closed.

## What it does

- A small control window, original menu-bar badge and explicit Start/Stop.
- A floating, click-through, two-line subtitle panel on the main display. It tries to join full-screen Spaces; behavior can vary with display arrangement and individual apps.
- `Preview overlay` shows sample text for four seconds without capturing audio.
- Only a private Core Audio global output mix is tapped, not the microphone, display pixels, app contents, or keyboard.
- Same-language recognition from installed Captionlet packs (Vosk), or Apple's on-device Speech framework. No translation or remote fallback.
- Playback output continues normally: Captionlet does not switch devices, mute, install drivers, inject into other apps or access video.
- No transcript history, cloud ASR, telemetry or stored audio files. The short in-memory audio ring is bounded and drained; on Stop the tap is gated off, torn down and the ring wiped. Recognition resources are canceled/freed.
- Network activity is limited to explicit model downloads; recognition does not need a connection after pack installation.

## Requirements and reproducible build

- macOS **14.2+**, Xcode or Apple Command Line Tools with a macOS 14.2+ SDK.
- macOS System Audio Recording permission on the first explicit Start. Apple system recognition also asks for Speech Recognition permission; Captionlet packs do not. No microphone, screen recording, Accessibility, camera or automation permission request.
- No API keys. The first local build retrieves the **pinned Vosk 0.3.44 universal2 runtime**, about 4.7 MB, from the official PyPI release; its published SHA-256 is checked on every build. The engine is bundled locally and no language weights are bundled. The build reuses an existing verified engine cache; no model download occurs at build time.

From Terminal in this folder:

```sh
./scripts/build-macos.sh
open build/Captionlet.app
```

This produces `build/Captionlet.app` and `build/Captionlet-macOS.zip` for the target Mac's CPU. To keep an earlier build intact:

```sh
CAPTIONLET_BUILD_DIR=build/v0.2 ./scripts/build-macos.sh
open build/v0.2/Captionlet.app
```

The app is ad-hoc-signed for local testing, not Developer ID signed/notarized distribution. For sharing beyond personal testing, set up Apple's proper distribution/signing process; do not bypass Gatekeeper. Opening the app does not start capture or download a pack.

## Language storage and download integrity

Captionlet-owned packs live in `~/Library/Application Support/Captionlet/LanguagePacks/` in their versioned directories. Downloads use the official Vosk catalog's HTTPS endpoints, ephemeral URLSession, destination host/path checks, bounded compressed/uncompressed sizes, ZIP CRC and header verification, path traversal/symlink/duplicate rejection, and temporary staging. A local SHA-256 receipt records what was downloaded. Upstream does not publish per-pack SHA-256 digests in its model catalog, so this receipt is not a publisher-authenticated checksum. The app does not silently fall back to another source, run model files as scripts, or transmit audio. The official Vosk engine's published wheel checksum is pinned separately.

Model weights are not committed here. Vosk, Kaldi, OpenFst and the six upstream catalog entries are Apache-2.0 licensed; see bundled `Resources/ThirdParty/` and the official model catalog.

## Verified testing / runtime scope

**Native v0.2 successfully built on an Apple Silicon Mac running macOS 15.6.1 (SDK 15.5).** Portable queue tests, code signature, bundle plist and ZIP integrity passed.

```sh
./scripts/test.sh
./scripts/test-packs.sh
```

Tests cover empty queue, ring wrap, overflow without overwrite, unsigned-counter rollover, recording gate, 60,000 concurrent ordered samples, disposal, privacy declarations, safe extraction, traversal/symlink/case-duplicate/CRC rejection, installed-model detection and real directory deletion.

Optional **explicit** developer integration test:

```sh
./scripts/test-packs.sh --download-smoke-test
```

This downloads the official English model into an isolated temporary test folder, validates and installs it, creates a synthetic speech file without playback, processes its 48 kHz mono samples locally through the Vosk worker, then removes the actual model directory and temporary files. This integration test passed: "the quick brown fox jumps over the lazy dog this is a local caption test" was recognized. No personal data, playback audio, microphone, system audio recording permission or persistent language assets were accessed. English is verified end-to-end in this test; the other five catalog models are not yet runtime-verified.

**Live playback capture/permission prompts, overlay behavior in live apps, full-screen behavior, and end-to-end subtitle latency are still unverified.** For a user-led test, close unrelated audio sources; launch Captionlet Off, try Preview, install/select a language, and explicitly Start. Use only a consented test clip. Check captions, unchanged playback output, no microphone/screen permission, and macOS capture indicator disappearing on Stop. Test a 90-second clip and two start/stop cycles. Quit before testing a different output route.

## Architecture / limitations

`SystemAudioTap` creates a mono global process tap and private aggregate device. It reads Core Audio's actual PCM format, stops for unsupported layouts, and never opens hardware inputs. Hardware callback copies float samples into a bounded lock-free SPSC ring. With a Captionlet pack, an isolated serial recognition worker consumes PCM samples and returns partial/final hypotheses, then releases the loaded model on stop. With Apple speech, a main-thread timer passes PCM frames to an on-device `SFSpeechAudioBufferRecognitionRequest`; sessions rotate roughly every 45 seconds. Caption quality/timing depend on language model, speech/music mix and hardware. Mixed simultaneous speakers, unsupported languages, protected playback, device changes, and full-screen overlays are not guaranteed. Short session rollover gaps/revisions are possible on the Apple engine; exact live latency is unmeasured.

This MVP deliberately avoids a virtual driver, screen-capture fallback and microphone fallback. It does not claim to intercept DRM-protected audio; respect service and OS restrictions. If OS playback isn't exposed to the documented audio-only API, no captions are generated for it.

## Primary references

- [Apple: Capturing system audio with Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps)
- [Apple: mono global tap initializer](https://developer.apple.com/documentation/coreaudio/catapdescription/initmonoglobaltapbutexcludeprocesses:)
- [Apple: audio-only permission usage description](https://developer.apple.com/documentation/bundleresources/information-property-list/nsaudiocaptureusagedescription)
- [Apple: require on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)
- [Apple: supports on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition)
- [Apple: system-managed AssetInventory](https://developer.apple.com/documentation/speech/assetinventory)
- [Vosk: official model catalog](https://alphacephei.com/vosk/models)
- [Vosk: pinned macOS runtime release](https://pypi.org/project/vosk/0.3.44/#files)
