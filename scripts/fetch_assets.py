"""Downloads the public files the app needs and checks each one against a pinned SHA-256. Nothing is uploaded.
Needs NumPy (requirements.txt), which Homebrew's Python does not include: use a virtual environment as the README shows.
Needs numpy (requirements.txt) to unpack the speech detector's weights.

python scripts/fetch_assets.py            the speech detector for the build (about 2 MB)
python scripts/fetch_assets.py --models   also the AI models (about 6.3 GB)
python scripts/fetch_assets.py --check    only check what is already here
"""

import argparse
import hashlib
import importlib.util
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
MODELS = Path.home() / "Library/Application Support/LocalAudioTranscriber/Models"
HF = "https://huggingface.co"
SMALL = [
    (
        ASSETS / "silero_vad.jit",
        "https://raw.githubusercontent.com/snakers4/silero-vad/v6.3/src/silero_vad/data/silero_vad.jit",
        "07b3e9d41c520f59db3ca3f38fb944eb87e641bc3108ba14254f062b3fd9b24a",
    ),
]
WHISPER = f"{HF}/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1"
LARGE = [
    (MODELS / "ggml-large-v3.bin", f"{WHISPER}/ggml-large-v3.bin", "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2"),
    (MODELS / "ggml-small.bin", f"{WHISPER}/ggml-small.bin", "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"),
    (
        MODELS / "Qwen3.5-4B-Q4_K_M.gguf",
        f"{HF}/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf",
        "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
    ),
]


def digest(path):
    with open(path, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def fetch(dest, url, want):
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(dest.name + ".part")
    with urllib.request.urlopen(url, timeout=60) as r, open(part, "wb") as f:  # noqa: S310 - the addresses above are all https  # nosec B310
        while block := r.read(1 << 20):
            f.write(block)
    if digest(part) != want:
        part.unlink()
        raise SystemExit(f"{dest.name}: the download does not match its checksum and was removed")
    part.replace(dest)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--models", action="store_true")
    p.add_argument("--check", action="store_true")
    a = p.parse_args()
    if not a.check and not importlib.util.find_spec("numpy"):
        raise SystemExit("numpy is missing. Run: pip install -r requirements.txt")
    bad = 0
    for dest, url, want in SMALL + (LARGE if a.models or a.check else []):
        good = dest.exists() and digest(dest) == want
        if not good and not a.check:
            print(f"Getting {dest.name}", flush=True)
            fetch(dest, url, want)
            good = True
        bad += not good
        print(f"{'ok     ' if good else 'missing'} {dest}")
    if not a.check:
        from convert_vad import convert

        convert(ASSETS / "silero_vad.jit", ASSETS / "vad.npz")
        print(f"ok      {ASSETS / 'vad.npz'} (made from silero_vad.jit)")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
