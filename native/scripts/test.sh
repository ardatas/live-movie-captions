#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror -pthread -I Sources Sources/AudioRing.c Tests/audio_ring_test.c -o "$tmp/ring-test"
"$tmp/ring-test"
if [ "$(uname -s)" = Darwin ] && command -v xcrun >/dev/null 2>&1; then
  xcrun clang -O2 -fobjc-arc -Wall -Wextra -Werror -I Sources Sources/CaptionTextFilter.m Tests/caption_text_filter_test.m -framework Foundation -o "$tmp/text-filter-test"
  "$tmp/text-filter-test"
fi
if command -v python3 >/dev/null 2>&1; then
  python3 - <<'PY'
import plistlib
from pathlib import Path
with Path('Resources/Info.plist').open('rb') as f:
    data = plistlib.load(f)
assert data['LSMinimumSystemVersion'] == '14.2'
assert data['CFBundleIdentifier'] == 'com.ardatas.live-movie-captions'
for key in ('NSMicrophoneUsageDescription','NSScreenCaptureUsageDescription','NSCameraUsageDescription','NSAppleEventsUsageDescription'):
    assert key not in data, key
assert data['NSAudioCaptureUsageDescription']
assert data['NSSpeechRecognitionUsageDescription']
print('PASS: bundle privacy declarations restricted to system audio and speech')
PY
fi
