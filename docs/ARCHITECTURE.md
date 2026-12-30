# Architecture

## Parts

| Folder | What it holds |
|---|---|
| `app/` | The SwiftUI app and command line, in one program |
| `engine/` | Python steps the app starts: speech windows and local AI |
| `patches/` | The changes to whisper.cpp |
| `scripts/` | Downloads, builds, demo, benchmark, scoring |
| `tests/` | Unit tests (any system) and integration checks (macOS) |

| Swift file | Job |
|---|---|
| `Shared.swift` | Options, models, lock, cache, running programs, publishing results |
| `Accuracy.swift` | Levels, enhancement, windows, flags, second listening, review report |
| `Windows.swift` | Decodes many windows with one model load |
| `Reader.swift` | Reads whisper.cpp output, and repairs it when it is damaged |
| `History.swift`, `Exports.swift` | Search index, PDF, Word and subtitle export |
| `Assistant.swift` | The local AI panel |
| `Interface.swift`, `Drops.swift` | Windows, queue, drag and drop |
| `Command.swift`, `main.swift` | Command line and start |

## One recording, step by step

1. **Checksum.** The key is the file's SHA-256 with the model, language and preset. Finished passes whose files still match their own checksums are reused.
2. **Decode.** FFmpeg makes 16 kHz mono audio. If FFmpeg is missing, macOS `afconvert` is tried.
3. **Levels.** Digital silence stops here. A recording of only zeros never reaches Whisper, which would invent text for it.
4. **Enhance** (unless "Use original audio" is on). A high-pass filter, light noise reduction and gentle levelling. If the length changes, the original is used.
5. **Windows.** `engine/windows.py` scores every 32 ms with Silero and cuts at the quietest, least speech-like place between 16.6 and 28.1 seconds. Without Python, a simpler level-based plan is used.
6. **Decode.** Up to 32 windows go to one whisper.cpp run, so the model loads once. Context between windows is off. If Metal fails, the CPU is used.
7. **Flags.** Weak scores, odd timing, loops, repeated lines, known inventions, and endings without text.
8. **Second listening** (Maximum only). Up to three of the most suspicious passages are decoded again from the untouched audio. The answer is added to the review report; it never replaces the transcript.
9. **Publish.** Text, timestamps, SRT and JSON are written, then checksums, then the index. Each file is replaced in one step.

The Standard preset skips steps 3 to 5 and gives the whole file to Whisper with context on.

## The whisper.cpp patch

`patches/whisper.cpp-1.7.5.patch` applies to commit `51c6961c` (v1.7.5):

- `LAT_REDETECT_LANGUAGE`: while decoding a long file, detect the language again and switch when it is at least 65% sure.
- `LAT_HINDI_AS_URDU`: decode with the Urdu token when Hindi was detected. Spoken Hindi and Urdu are very close, and Dakhni is often heard as Hindi.
- From upstream `549db937`: process audio down to 100 ms, so short windows and endings are not lost.

The first two are environment variables that only the app sets.

## Local AI

`engine/assistant.py` gets one JSON request on stdin. It splits the transcript into sections of about 1,650 characters, starts llama-server on a Unix socket at the first question that is not cached, and stops it at the end. Answers are cached by model and prompt.

For translation the model must return JSON with one string per line. Each line is checked for script, numbers and completeness. Failed lines are asked again in threes, and then marked as unavailable. Incomplete sections are not cached.

## Where things are kept

| Place | What |
|---|---|
| `~/Documents/LocalAudioTranscriber` | Results, index, log |
| `~/Library/Application Support/LocalAudioTranscriber` | Models, search index, AI cache, `config.json`, lock, temporary files |

`--data DIR` moves both into one folder. The search index and the history can be rebuilt from the results.

`processing.lock` is held while Whisper or the language model runs. fieldnotes-ai takes the same lock.
