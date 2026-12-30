# Contributing

1. Set up the project as in the README, then `pip install -r requirements-dev.txt`.
2. Before a pull request, run `ruff check . && ruff format --check .`, `bandit -q -c bandit.yaml -r engine scripts`, both test commands from the README and `scripts/check_publish.sh`.
3. Format Swift with `swift format -i --configuration .swift-format app/*.swift tests/*.swift scripts/*.swift`.
4. Never add real recordings, transcripts, names from them, or model files. Tests make their own speech with `say`.
5. If a change alters what a transcript looks like, change the version in `Options.profile`, so old results are not reused.
6. To change whisper.cpp, edit a checkout of the pinned commit and save `git diff` as `patches/whisper.cpp-1.7.5.patch`.
7. Report measurements with the machine, the audio and the method. Say what was not measured.
