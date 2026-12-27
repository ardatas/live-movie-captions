#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then echo "macOS pack tests require the Apple SDK."; exit 2; fi
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
xcrun clang -std=c11 -O2 -c Sources/AudioRing.c -o "$tmp/ring.o"
xcrun clang -O2 -fobjc-arc -fblocks -ISources Tests/pack_manager_test.m Sources/PackArchive.m Sources/LanguagePacks.m Sources/VoskCaptionSession.m "$tmp/ring.o" -framework Foundation -framework AVFoundation -lz -o "$tmp/pack-test"
python3 - "$tmp" <<'PY'
from pathlib import Path
import sys,zipfile,stat
root=Path(sys.argv[1])
def make(name, entries):
    with zipfile.ZipFile(root/(name+'.zip'),'w',compression=zipfile.ZIP_DEFLATED) as z:
        for path,data in entries: z.writestr(path,data)
make('valid',[('fixture/am/final.mdl','model'),('fixture/conf/model.conf','config')])
make('traversal',[('fixture/../escape','bad')])
with zipfile.ZipFile(root/'symlink.zip','w') as z:
    info=zipfile.ZipInfo('fixture/link'); info.create_system=3; info.external_attr=(stat.S_IFLNK|0o777)<<16; z.writestr(info,'/tmp')
make('duplicate',[('fixture/A','one'),('fixture/a','two')])
with zipfile.ZipFile(root/'crc.zip','w',compression=zipfile.ZIP_STORED) as z: z.writestr('fixture/model','payload')
p=root/'crc.zip'; data=p.read_bytes(); p.write_bytes(data.replace(b'payload',b'changed',1))
PY
"$tmp/pack-test" "$tmp"
# Exercise the actual Vosk callback adapter with a deterministic ABI fixture.
xcrun clang -std=c17 -Wall -Wextra -Werror -dynamiclib Tests/vosk_result_fixture.c -o "$tmp/libvosk-fixture.dylib"
xcrun clang -O2 -fobjc-arc -fblocks -ISources Tests/vosk_result_boundary_test.m Sources/VoskCaptionSession.m Sources/CaptionTextFilter.m "$tmp/ring.o" -framework Foundation -o "$tmp/vosk-boundary-test"
"$tmp/vosk-boundary-test" "$tmp/libvosk-fixture.dylib"
# Explicit developer integration test only. Downloads ~40 MB English model into
# the temporary test directory, generates synthetic speech file (no playback),
# decodes, removes the model, then removes all temporary data on exit.
if [ "${1:-}" = "--download-smoke-test" ]; then
  ./scripts/prepare-vosk.sh
  /usr/bin/say -v Samantha -o "$tmp/synthetic.aiff" 'The quick brown fox jumps over the lazy dog. This is a local caption test.'
  /usr/bin/afconvert -f WAVE -d LEI16@48000 -c 1 "$tmp/synthetic.aiff" "$tmp/synthetic.wav"
  library="$(pwd)/build/vendor/extracted/libvosk.dylib"
  "$tmp/pack-test" "$tmp" "$library" "$tmp/synthetic.wav"
fi
