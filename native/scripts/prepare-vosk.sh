#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/vendor
wheel="build/vendor/vosk-0.3.44-py3-none-macosx_10_6_universal2.whl"
sha=029d0b3d6a5cff874c575b8a5814a4cccfb37608cff52e846c02a8c67a882801
if [ ! -f "$wheel" ]; then
  temp="$(mktemp build/vendor/.vosk-wheel.XXXXXX)"
  trap 'rm -f "$temp"' EXIT HUP INT TERM
  /usr/bin/curl --fail --location --proto '=https' --tlsv1.2 --max-time 120 --max-filesize 10000000 -o "$temp" \
    'https://files.pythonhosted.org/packages/44/19/5e8299237bc2005c3d155d3b48adba6fd6484465ad5c970302fc1d37947d/vosk-0.3.44-py3-none-macosx_10_6_universal2.whl'
  printf '%s  %s\n' "$sha" "$temp" | shasum -a 256 -c
  mv "$temp" "$wheel"
fi
printf '%s  %s\n' "$sha" "$wheel" | shasum -a 256 -c
mkdir -p build/vendor/extracted
unzip -p "$wheel" vosk/libvosk.dyld > build/vendor/extracted/libvosk.dylib
chmod 755 build/vendor/extracted/libvosk.dylib
