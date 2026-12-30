#!/bin/zsh
# Makes a practice library from computer voices, using the real app and models. Nothing of yours is read or changed.
#   scripts/demo.sh DIR          then: "build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber" --data DIR
#   MODELS   folder with ggml-large-v3.bin (default: the app's model folder)
#   IMAGES   also draw the window, without showing it, to this folder
set -eu
ROOT="${0:A:h:h}"; D=${1:?Give a new folder}; mkdir -p "$D/Support" "$D/Recordings"; D="${D:A}"
MODELS=${MODELS:-$HOME/Library/Application Support/LocalAudioTranscriber/Models}
APP="$ROOT/build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber"
[ -e "$D/Support/Models" ] || ln -s "$MODELS" "$D/Support/Models"
speak() { say -v "$1" -o "$D/Recordings/tmp.wav" --data-format=LEI16@16000 "$3"; ffmpeg -v error -nostdin -y -i "$D/Recordings/tmp.wav" "$D/Recordings/$2"; }
speak Thomas "Visite du port.m4a" "Bonjour à tous. Le vieux port ouvre à dix heures. Nous allons d'abord voir le phare, puis le petit musée de la mer. Le déjeuner est prévu à treize heures sur la terrasse. Prenez une veste, car le vent se lève souvent l'après-midi."
speak Samantha "Garden club notes.mp3" "Welcome back to the garden club. The tomato seedlings are ready, so please collect six each. On Saturday we will repair the greenhouse door. If it rains, we meet in the library instead."
speak Lekha "Weather note.opus" "नमस्ते। आज सुबह हल्की बारिश हुई और दोपहर में धूप निकलेगी। शाम को मौसम ठंडा रहेगा, इसलिए गरम कपड़े साथ रखें।"
rm "$D/Recordings/tmp.wav"
for f in "Weather note.opus" "Garden club notes.mp3" "Visite du port.m4a"; do "$APP" --data "$D" run --offline "$D/Recordings/$f" >/dev/null; done
if [ -n "${IMAGES:-}" ]; then
  sources=("$ROOT"/app/*.swift)
  swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 ${sources:#*main.swift} "$ROOT/scripts/snapshot.swift" -o "$D/snapshot"
  mkdir -p "$IMAGES"; "$D/snapshot" "$D" "${IMAGES:A}"
fi
