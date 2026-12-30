# Changelog

Based on [Keep a Changelog](https://keepachangelog.com). Versions follow [Semantic Versioning](https://semver.org).

## 1.6.0 - 2026-12-30

First public source release. Earlier versions were private.

### Added
- `scripts/build_whisper.sh` builds whisper.cpp from its v1.7.5 commit with one readable patch file.
- Pinned downloads with SHA-256 checks. The app's own model download now uses a fixed revision too.
- `--data DIR` for a separate library, a demo made from computer voices, and window images drawn without screen capture.
- `config.json` for the paths of llama-server and the chat model.
- Unit tests, macOS integration tests, a repeatable benchmark and CI.

### Changed
- The speech detector runs on NumPy. PyTorch is no longer needed.
- Own app name, bundle id and folders, so it can sit beside a private build.
- "Dakhni + English" is off by default.
- Local AI uses Qwen3.5-4B with Homebrew's llama.cpp.

### Removed
- An experimental speaker review and a second speech model. They were not ready to publish.

## Before the public release

- **1.5 and 1.4**: experiments with a second speech model and speaker review, both removed above.
- **1.3 and 1.2**: speech windows, audio enhancement, review reports, search, exports, local AI.
- **1.1 and earlier**: queue, history, transcription and English translation with Whisper.
