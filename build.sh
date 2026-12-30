#!/bin/zsh
# Builds "build/Local Audio Transcriber.app". Run scripts/fetch_assets.py and scripts/build_whisper.sh first. Models are never bundled.
#   PYTHON       Python 3.12 to use            (default: python3.12)
#   SIGN_ID      code signing identity         (default: "-", which signs for this Mac only)
#   NUMPY_FROM   folder that already holds numpy, for offline builds
set -eu
cd "$(dirname "$0")"
A="build/Local Audio Transcriber.app"; R=$A/Contents/Resources
PYTHON=${PYTHON:-python3.12}; SIGN_ID=${SIGN_ID:--}
for f in vad.npz whisper-cli Whisper-LICENSE.txt; do [ -f assets/$f ] || { echo "assets/$f is missing. See Install in README.md."; exit 1; }; done
rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$R/engine" "$R/lib"
cp app/Info.plist "$A/Contents/"; cp app/AppIcon.icns "app/About these files.md" app/Silero-LICENSE.txt assets/{vad.npz,whisper-cli,Whisper-LICENSE.txt} LICENSE "$R/"; cp engine/*.py "$R/engine/"
if [ -n "${NUMPY_FROM:-}" ]; then cp -R "$NUMPY_FROM"/numpy "$NUMPY_FROM"/numpy-*.dist-info "$R/lib/"
else "$PYTHON" -m pip install --quiet --disable-pip-version-check --only-binary=:all: --target "$R/lib" -r requirements.txt; fi
swiftc ${=SWIFT_FLAGS:--O} -swift-version 5 -target arm64-apple-macosx14.0 -file-prefix-map "$PWD=." app/*.swift -o "$A/Contents/MacOS/LocalAudioTranscriber"
strip -x "$A/Contents/MacOS/LocalAudioTranscriber" 2>/dev/null
find "$R/lib" "$R/whisper-cli" -type f \( -name '*.so' -o -name '*.dylib' -o -name whisper-cli \) -print0 | xargs -0 codesign --force --sign "$SIGN_ID" 2>/dev/null
codesign --force --sign "$SIGN_ID" "$A"
codesign --verify --deep --strict "$A" && echo "Built $A"
