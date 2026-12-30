"""Measures speed and word errors on speech made by macOS, so anyone can repeat it. No recording is used. Needs NumPy and a built app.

    python scripts/benchmark.py [--models FOLDER] [--markdown]

Computer voices are clear and evenly paced. The error rates say that the pipeline works; they do not predict accuracy on real recordings.
"""

import argparse
import json
import platform
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "engine"), str(ROOT / "scripts")]
import score
import windows

APP = ROOT / "build/Local Audio Transcriber.app/Contents/MacOS/LocalAudioTranscriber"
MODELS = Path.home() / "Library/Application Support/LocalAudioTranscriber/Models"
TEXT = """The ferry leaves the old harbour before sunrise, when the water is still grey and the gulls are quiet.
Most of the passengers carry baskets, tools or folded coats, and nobody talks much until the coffee arrives.
On the far shore a narrow road climbs through orchards to a village with a stone bridge and a small library.
The librarian keeps a record of the weather, written by hand, that goes back almost ninety years.
Visitors often ask why the summers seem shorter now, and the answer is always the same careful smile.
In the afternoon the wind turns, the boats swing round on their ropes, and the market slowly closes.
Children run along the wall and count the lamps as they are lit, one after another, down to the water."""


def record(path, noise_db=None):
    subprocess.run(["say", "-v", "Samantha", "-r", "175", "-o", str(path), "--data-format=LEI16@16000", TEXT], check=True)
    with wave.open(str(path)) as f:
        x = np.frombuffer(f.readframes(f.getnframes()), "<i2").astype("f8")
    if noise_db is not None:
        noise = np.random.default_rng(0).normal(0, 1, len(x))
        x = x + noise * np.sqrt(np.mean(x**2)) / 10 ** (noise_db / 20)
        x *= min(1, 32000 / np.abs(x).max())
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 2, 16000, 0, "NONE", None))
        f.writeframes(x.astype("<i2").tobytes())
    return len(x) / 16000


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--models", type=Path, default=MODELS)
    p.add_argument("--markdown", action="store_true")
    a = p.parse_args()
    chip = subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip()
    memory = int(subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True).stdout) / 2**30
    print(f"{chip}, {memory:.0f} GB, macOS {platform.mac_ver()[0]}")
    rows = []
    with tempfile.TemporaryDirectory(prefix="lat-bench-") as d:
        d = Path(d)
        (d / "Support").mkdir()
        (d / "Support/Models").symlink_to(a.models)
        clips = {"clean": record(d / "clean.wav"), "white noise, 5 dB": record(d / "white noise, 5 dB.wav", 5)}
        t = time.perf_counter()
        windows.plan(*windows.measure(d / "clean.wav"))
        spent = time.perf_counter() - t
        print(f"Speech detector: {clips['clean']:.0f} s of audio in {spent:.2f} s ({clips['clean'] / spent:.0f}x real time)\n")
        for model, presets in (("small", ("Standard", "Enhanced")), ("large-v3", ("Enhanced",))):
            if not (a.models / f"ggml-{model}.bin").exists():
                print(f"Skipped {model}: not in {a.models.name}")
                continue
            for preset in presets:
                for clip, seconds in clips.items():
                    command = [str(APP), "--data", str(d), "run", "--offline", "--mode", "transcribe", "--language", "en"]
                    command += ["--model", model, "--preset", preset, str(d / f"{clip}.wav")]
                    t = time.perf_counter()
                    r = subprocess.run(command, capture_output=True, text=True)
                    spent = time.perf_counter() - t
                    if r.returncode:
                        sys.exit(r.stderr)
                    text = Path(json.loads(r.stdout)["outputs"]["original"]["text"]).read_text()
                    rows.append(
                        (
                            model,
                            preset,
                            clip,
                            f"{seconds:.0f} s",
                            f"{spent:.1f} s",
                            f"{seconds / spent:.0f}x",
                            f"{score.error_rates(TEXT, text)[0]:.1%}",
                        )
                    )
    head = ("model", "preset", "clip", "audio", "time", "speed", "word errors")
    if a.markdown:
        print("\n".join("| " + " | ".join(r) + " |" for r in (head, ["---"] * len(head), *rows)))
    else:
        for r in (head, *rows):
            print("  ".join(c.ljust(w) for c, w in zip(r, (9, 9, 18, 6, 7, 6, 11))).rstrip())


if __name__ == "__main__":
    main()
