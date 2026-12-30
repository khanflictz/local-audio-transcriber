# Local Audio Transcriber

**Drop in a recording, get a transcript and an English translation. Everything runs on your Mac.**

A macOS app around [whisper.cpp](https://github.com/ggml-org/whisper.cpp) for voice messages, meetings and videos in many languages. It cuts recordings at natural pauses, marks the lines that need checking, keeps a searchable history, and can ask a local language model about a transcript.

![The main window with a French recording and its English translation](docs/images/main.png)

*Every picture on this page shows computer voices from the demo below. No real recording is used.*

## What it does

| | |
|---|---|
| **Reads** | Audio and video that FFmpeg can open: M4A, MP3, WAV, OPUS, MP4, MOV and more. Files stay where they are. |
| **Writes** | The original words, an English translation, or both, with Whisper large-v3 or small, on the GPU or the CPU. |
| **Handles mixed languages** | Can detect the language again during a recording. An optional mode for Dakhni (Hyderabadi Urdu) writes speech heard as Hindi in Urdu script. |
| **Shows its doubts** | Weak scores, loops, repeated lines and well-known Whisper inventions are listed in a review report. The Maximum preset listens to up to three of them again. |
| **Finds** | Full-text search over all transcripts, in any script. |
| **Exports** | PDF, Word, text, SRT and VTT, in one language or both. |
| **Answers questions** | Summary, timeline, names and dates, or your own question, with Qwen3.5-4B on this Mac. Optional. |
| **Does not repeat work** | Results are stored by the recording's checksum, so a renamed copy or a missing file costs only what is missing. |

![Timestamps on, with a Hindi recording](docs/images/timestamps.png)

## How it fits together

```mermaid
flowchart LR
  A["Recording"] --> F["FFmpeg<br/>16 kHz mono"]
  subgraph Mac["Your Mac"]
    F --> E["Enhance<br/>light filter, optional"]
    F --> V["Speech windows<br/>Silero in NumPy"]
    E --> W["whisper.cpp<br/>patched, Metal or CPU"]
    V --> W
    W --> R["Checks and<br/>review report"]
    R --> D[("Results folder<br/>JSON, TXT, SRT")]
    D --> S[("SQLite FTS5<br/>search")]
    UI["SwiftUI app<br/>and command line"] --> D
    UI --> S
    UI -- "one request" --> P["Local AI step"]
    P -- "private Unix socket" --> L["llama.cpp<br/>Qwen3.5-4B"]
  end
```

More detail: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Technology

Swift 5 (SwiftUI, AVFoundation, CryptoKit, Metal through ggml) · Python 3.12 with NumPy as its only package · C++ (whisper.cpp patch) · SQLite FTS5 · FFmpeg · llama.cpp · GitHub Actions

## Install

You need an Apple silicon Mac with macOS 14 or newer, Xcode command line tools and [Homebrew](https://brew.sh). The two Whisper models take 3.6 GB, and the optional language model 2.7 GB. It was developed on an M3 Pro with 18 GB of memory and has only been run on macOS 26.

```bash
brew install python@3.12 ffmpeg cmake
```

Homebrew's Python has no NumPy, so the scripts need a virtual environment. The built app carries its own copy.

```bash
python3.12 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt
```

```bash
python scripts/fetch_assets.py && scripts/build_whisper.sh
```

```bash
./build.sh && ./install.sh
```

The app downloads a Whisper model the first time it is needed. To get all models at once, run `python scripts/fetch_assets.py --models`. Every download is checked against a SHA-256 in the source. The app is signed for your own Mac only; it is not notarized by Apple.

**Local AI (optional):** `brew install llama.cpp`, then get the models as above. To use another program or GGUF model, copy [config/config.example.json](config/config.example.json) to `~/Library/Application Support/LocalAudioTranscriber/config.json` and edit it.

### Try it with computer voices

This needs the large model, and keeps everything in one separate folder:

```bash
scripts/demo.sh /tmp/transcriber-demo
```

```bash
"build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber" --data /tmp/transcriber-demo
```

### Command line

```bash
"build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber" run --mode both --language auto recording.m4a
```

Use `--help` for all options.

## Privacy and security

- There is no account, telemetry or cloud service. The app has no code that uploads anything.
- The network is used only to download public model files. `--offline` turns that off.
- The language model server uses a Unix socket in a folder only you can open, and stops after each request.
- Results go to `~/Documents/LocalAudioTranscriber`. If your Documents folder syncs, they sync too.

Threat model and how to report a problem: [SECURITY.md](SECURITY.md).

## Tests and checks

```bash
pip install -r requirements-dev.txt && python -m unittest discover -s tests
```

```bash
tests/integration.sh
```

- **34 unit tests** run on any system: speech windows, the speech detector's arithmetic, the local AI step with a pretend model, download checks and scoring.
- **52 macOS checks** use the built app's own files and speech made by `say`: nine file formats, exports, search, damaged output, cancelling, caching, and real transcription with the small model. Without that model, nine of them are skipped and reported as skipped.

CI runs Ruff, Bandit, pip-audit, Gitleaks and a script that refuses models, media and personal paths. Actions are pinned to commits. CodeQL and the macOS build run once the repository is public.

Speed and word errors on computer voices: [docs/BENCHMARKS.md](docs/BENCHMARKS.md).

## Choices worth explaining

- **Windows before Whisper.** Whisper works on 30 seconds at a time and can lose its place in long audio. The app finds pauses first and decodes each window on its own, so one bad passage cannot spoil the next.
- **Quiet speech is never dropped.** Only runs of exact digital zero are skipped. A window with low speech probability is transcribed and marked.
- **No PyTorch.** The Silero speech detector is re-implemented in NumPy. Its output differs from the original by less than 0.00002 on six synthetic clips.
- **A patch, not a fork.** The whisper.cpp changes are one file against a fixed commit, and both language features stay off unless the app asks for them.
- **Two separate passes.** The translation comes from the sound, not from the transcript, so an error in one is not copied into the other. Comparing them helps to spot mistakes.
- **Translations by the language model are checked.** Each line must come back once, in Latin letters, with the same numbers. Lines that fail twice are marked, not guessed.
- **One heavy model at a time.** A file lock is shared with [fieldnotes-ai](https://github.com/khanflictz/fieldnotes-ai), so two large models do not compete for memory.

## Limits

- Whisper can write fluent sentences nobody said, above all in noise and silence. A line without a flag can still be wrong. Check important words against the recording.
- Translations can be wrong in small ways. In the first picture "déjeuner" at 13:00 became "breakfast at 13 a.m.".
- Dakhni mode has no public test set, so no accuracy is claimed for it.
- There is no speaker identification.
- Local AI was tested with a llama.cpp server from LM Studio, not with the Homebrew version.
- macOS on Apple silicon only. Linux CI covers only the Python parts.

## Licence

[MIT](LICENSE). Models and tools have their own licences: [THIRD_PARTY.md](THIRD_PARTY.md).
