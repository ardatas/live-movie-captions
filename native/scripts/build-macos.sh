#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
  echo 'A macOS machine with an Xcode SDK is required to build the native binary.' >&2
  exit 2
fi
if ! command -v xcrun >/dev/null 2>&1; then
  echo 'Install Apple Command Line Tools or Xcode before building.' >&2
  exit 2
fi
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
case "$sdk_version" in 14.[23456789]*|14.[1-9][0-9]*|1[5-9].*|[2-9][0-9].*) ;; *)
  echo "macOS 14.2 or newer SDK required (found $sdk_version)." >&2; exit 2;;
esac
./scripts/test.sh
mkdir -p build/Captionlet.app/Contents/MacOS build/Captionlet.app/Contents/Resources
cp Resources/Info.plist build/Captionlet.app/Contents/Info.plist
xcrun --sdk macosx clang -std=c11 -O2 -Wall -Wextra -c Sources/AudioRing.c -mmacosx-version-min=14.2 -o build/AudioRing.o
xcrun --sdk macosx clang -O2 -fobjc-arc -fblocks -Wall -Wextra -mmacosx-version-min=14.2 \
  Sources/main.m Sources/SystemAudioTap.m build/AudioRing.o \
  -framework AppKit -framework Foundation -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework Speech -framework QuartzCore \
  -o build/Captionlet.app/Contents/MacOS/Captionlet
# Local personal test build: ad-hoc signing only, not a notarized internet distribution.
codesign --force --sign - build/Captionlet.app
codesign --verify --strict build/Captionlet.app
plutil -lint build/Captionlet.app/Contents/Info.plist
ditto -c -k --keepParent build/Captionlet.app build/Captionlet-macOS.zip
echo "Built $(pwd)/build/Captionlet.app and Captionlet-macOS.zip (local architecture: $(uname -m))."
echo "The app does not start capture on launch. Open it and choose Preview or Start."
