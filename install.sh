#!/bin/zsh
# Puts the built app in your home Applications folder. Results and models live elsewhere and are not touched.
set -eu
cd "$(dirname "$0")"; A="$HOME/Applications/Local Audio Transcriber.app"; ID=io.github.khanflictz.local-audio-transcriber
[ -d "build/Local Audio Transcriber.app" ] || { echo "Run ./build.sh first."; exit 1; }
osascript -e "if application id \"$ID\" is running then tell application id \"$ID\" to quit" 2>/dev/null || true
for i in {1..30}; do pgrep -f "$A/Contents/MacOS/LocalAudioTranscriber" >/dev/null || break; sleep 0.5; done
mkdir -p "$HOME/Applications"; rm -rf "$A.new"; cp -cR "build/Local Audio Transcriber.app" "$A.new"; rm -rf "$A"; mv "$A.new" "$A"
codesign --verify --strict "$A"; echo "Installed $A"
