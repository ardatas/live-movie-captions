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
./scripts/prepare-vosk.sh
output="${CAPTIONLET_BUILD_DIR:-build}"
app="$output/Captionlet.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Captionlet.icns Resources/captionlet-menubar-template*.png "$app/Contents/Resources/"
cp -R Resources/ThirdParty "$app/Contents/Resources/"
cp build/vendor/extracted/libvosk.dylib "$app/Contents/Frameworks/libvosk.dylib"
xcrun --sdk macosx clang -std=c11 -O2 -Wall -Wextra -c Sources/AudioRing.c -mmacosx-version-min=14.2 -o "$output/AudioRing.o"
xcrun --sdk macosx clang -O2 -fobjc-arc -fblocks -Wall -Wextra -mmacosx-version-min=14.2 \
  Sources/main.m Sources/SystemAudioTap.m Sources/LanguagePacks.m Sources/PackArchive.m Sources/VoskCaptionSession.m Sources/CaptionTextFilter.m "$output/AudioRing.o" \
  -framework AppKit -framework Foundation -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework Speech -framework QuartzCore -lz \
  -o "$app/Contents/MacOS/Captionlet"
# Local personal test build: ad-hoc signing only, not a notarized internet distribution.
codesign --force --sign - "$app/Contents/Frameworks/libvosk.dylib"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
plutil -lint "$app/Contents/Info.plist"
ditto -c -k --keepParent "$app" "$output/Captionlet-macOS.zip"
echo "Built $(pwd)/$app and $output/Captionlet-macOS.zip (local architecture: $(uname -m))."
echo "The app does not start capture on launch. Downloads require explicit selection."
