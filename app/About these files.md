# About these files

Local Audio Transcriber saves its results here. Each recording has a folder, and each combination of model, language and preset has a folder inside it.

- `… — Original.txt` is the transcript, `… — English.txt` is Whisper's English translation. `(timestamps)`, `.srt` and `.json` versions sit beside them.
- `original.review.txt` and `english.review.txt` list the lines that need checking, with the reason. They are hints, not proof: a line without a flag can still be wrong.
- `metadata.json` holds file paths, checksums and settings. History can be rebuilt from these files with Diagnostics & Repair.
- Your recordings are not copied here. The app remembers where they are.

If your Documents folder syncs to a cloud service, these files sync too.
