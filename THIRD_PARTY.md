# Third-party software and models

This repository holds none of these, except a small patch to whisper.cpp and the Silero licence text. `build.sh` puts NumPy, the patched whisper.cpp program and the converted speech detector into the app, with their licence texts.

| What | Used for | Licence | How it gets here | How the licence was checked |
|---|---|---|---|---|
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) 1.7.5 | Runs Whisper | MIT | Built from a fixed commit, patched | `LICENSE` in the source |
| [NumPy](https://numpy.org) 2.3.5 | Speech detector | BSD-3-Clause, plus bundled libraries' own licences | pip, into the app | `LICENSE.txt` in the package |
| [Silero VAD](https://github.com/snakers4/silero-vad) 6.3 | Speech detector weights | MIT | Pinned download, converted | `LICENSE` at tag v6.3 |
| [Whisper large-v3 and small](https://huggingface.co/ggerganov/whisper.cpp), GGML | Speech | MIT | Pinned download | `LICENSE` of [openai/whisper](https://github.com/openai/whisper); the converted files carry no licence text |
| [Qwen3.5-4B](https://huggingface.co/Qwen/Qwen3.5-4B), [GGUF by Unsloth](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF) | Local AI | Apache-2.0 | Pinned download, optional | Licence field inside the model file |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | Runs Qwen | MIT | You install it, optional | `LICENSE` in the project |
| [FFmpeg](https://ffmpeg.org) | Decoding, filters | GPL-3.0-or-later as built by Homebrew | You install it; started as a separate program | `ffmpeg -L` |

Development only, stated from general knowledge and not checked: Ruff (MIT), Bandit (Apache-2.0), pip-audit (Apache-2.0), coverage.py (Apache-2.0), Gitleaks (MIT).

The patch also contains upstream change [549db937](https://github.com/ggml-org/whisper.cpp/commit/549db9376fb0f31613379f3f7ecd0f3889e12a9d) (MIT, by the ggml authors). The app icon was drawn for this project by `scripts/make_icon.swift`. This list is not legal advice.

WhatsApp and macOS are trademarks of their owners. This project is not connected to them.
