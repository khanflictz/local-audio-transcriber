# Guide for AI coding agents

People should start with [README.md](README.md). This page is the short version for an AI helper working in this repository.

## What this is

A Mac app and command line tool that turns recordings into a transcript and an English translation. Swift does the window and the steps, Python finds pauses and talks to an optional language model, and a patched whisper.cpp does the listening.

## Where things are

| Path | What |
|---|---|
| `app/` | The app and command line in one program. `Shared.swift` holds the main steps, `Interface.swift` the window |
| `engine/` | Python steps: speech windows and the optional local AI |
| `patches/` | The changes to whisper.cpp |
| `scripts/` | Downloads, whisper.cpp build, demo, benchmark, publish check |
| `tests/` | Python unit tests (any system), `integration.sh` (macOS) |

The design is explained in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), the threats in [SECURITY.md](SECURITY.md).

## Set up

Needs an Apple silicon Mac. Run from the project folder.

```bash
brew install python@3.12 ffmpeg cmake
python3.12 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt
python scripts/fetch_assets.py && scripts/build_whisper.sh
./build.sh
python scripts/fetch_assets.py --models   # about 6.3 GB of models; ask first
```

## Run

```bash
A="build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber"
"$A" --help
"$A" --data /tmp/try run --mode both --language auto recording.m4a
scripts/demo.sh /tmp/transcriber-demo     # computer voices, needs the large model
```

## Check your work

Run all of these before you say a change is done. They need no AI model unless a comment says so.

```bash
pip install -r requirements-dev.txt
ruff check . && ruff format --check .
bandit -q -c bandit.yaml -r engine scripts
python -m unittest discover -s tests
tests/integration.sh                      # macOS, after ./build.sh; skips 9 checks without the small model
scripts/check_publish.sh
```

CI runs the same checks: [.github/workflows/ci.yml](.github/workflows/ci.yml).

## Settings and data

| Name | Meaning |
|---|---|
| `~/Documents/LocalAudioTranscriber` | Transcripts |
| `~/Library/Application Support/LocalAudioTranscriber` | Models, search index, `config.json` |
| `--data DIR` | Moves both into one folder. Use it for every experiment, so real transcripts are never touched |
| `MODELS` | Model folder for `tests/integration.sh` |

## Good to know

- NumPy is the only Python package. Please don't add PyTorch.
- If a change alters what a transcript looks like, change the version in `Options.profile`, so old results are not reused.
- To change whisper.cpp, edit a checkout of the pinned commit and save `git diff` as `patches/whisper.cpp-1.7.5.patch`.
- Only one heavy model runs at a time, behind a file lock shared with fieldnotes-ai.
- The app never hides doubtful lines, it marks them. Keep it that way.

## Rules

- **Never commit** real recordings, transcripts, names from them, or model files. `scripts/check_publish.sh` refuses most of them.
- **Ask the person first** before a big download, installing software, or deleting anything outside the project folder.
- **Keep it local.** Don't add accounts, telemetry, cloud calls or a server that listens beyond this Mac.
- **Only claim what was measured.** Numbers in the docs need the machine and the method.
- Start helper programs with argument lists, never through a shell.
