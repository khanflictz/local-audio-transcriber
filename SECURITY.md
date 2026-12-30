# Security

## Reporting a problem

Please use **Security > Report a vulnerability** on GitHub, not a public issue. Only the latest release gets fixes.

## What is protected, and how

| Risk | Answer |
|---|---|
| Recordings leave the Mac | No upload code exists. The only network use is downloading public model files, and `--offline` turns that off |
| Another device or program reaches the language model | llama-server uses a Unix socket inside a folder only you can open, and runs only while it answers |
| A changed download | Models and the speech detector are checked against SHA-256 values in the source. whisper.cpp is fetched by commit |
| A harmful model file | The speech detector is unpacked by a reader that knows only the names it needs and refuses all others |
| Command injection | Helper programs are started with argument lists, never through a shell. FFmpeg may open local files only |
| Text in a recording that gives the AI orders | Transcripts are marked as untrusted in the prompt. The model has no tools, so the worst result is a wrong answer |
| Two programs using the same files | A lock file; a second writer is refused |
| Others on this Mac reading results | New folders are created for your user only (0700) |
| Private data in the repository | `.gitignore`, Gitleaks and `scripts/check_publish.sh` in CI |

## What is not protected

- Transcripts, the search index and cached AI answers are not encrypted. Use FileVault. If Documents syncs to a cloud service, results sync too.
- Any program running as your user can read them.
- Local builds are signed for one Mac only. They are not notarized and do not use the App Sandbox.
- FFmpeg and llama.cpp come from Homebrew and are not pinned by this project. FFmpeg reads untrusted media, so keep it up to date.
