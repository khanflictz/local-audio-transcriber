#!/bin/zsh
# macOS tests with the built app's own files and synthetic speech. Run ./build.sh first. Needs FFmpeg.
#   MODELS   folder with ggml-small.bin (default: the app's model folder). Without it the transcription checks are skipped.
set -eu
cd "$(dirname "$0")/.."
MODELS=${MODELS:-$HOME/Library/Application Support/LocalAudioTranscriber/Models}
R="build/Local Audio Transcriber.app/Contents/Resources"; W=build/tests
[ -d "$R" ] || { echo "Run ./build.sh first."; exit 1; }
rm -rf $W; mkdir -p $W/media; cp -R "$R"/ $W/
say -o $W/say.wav --data-format=LEI16@16000 "The harbour opens at ten in the morning. Please bring two maps, a lamp and warm clothes for the walk."
for name in mp3 m4a wav ogg opus flac mp4 mov webm; do
  ffmpeg -v error -nostdin -y -i $W/say.wav -map_metadata -1 "$W/media/Voice note (sample) – 1.$name"
done
ffmpeg -v error -nostdin -y -stream_loop 9 -i $W/say.wav $W/media/Long.wav
ffmpeg -v error -nostdin -y -f lavfi -i anullsrc=r=16000:cl=mono -t 6 $W/media/Silence.wav
sources=(app/*.swift); swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 ${sources:#*main.swift} tests/Integration.swift -o $W/integration
A="build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber"
if "$A" --data $W/none nonsense 2>/dev/null; then echo "FAIL   an unknown command is refused"; exit 1; else echo "PASS   an unknown command is refused"; fi
$W/integration $W/media "$MODELS"
