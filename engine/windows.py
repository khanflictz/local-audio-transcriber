"""Cuts a recording into windows of at most about 29 seconds, at the quietest and least speech-like places.

Only runs of digital zero may be left out. Quiet or unlikely speech is kept and marked instead, because dropping it could lose words.

    python windows.py audio.wav windows.json      audio: 16 kHz, mono, 16-bit. Needs NumPy; the app carries its own copy
    Output: [[start ms, end ms, highest speech probability], ...]
"""

import json
import sys
import wave
from pathlib import Path

for place in ("lib", "engine"):  # the app runs this file in isolated mode, so its own folders are added here
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / place))
import numpy as np
from vad import STEP, Detector

BLOCK = STEP * 512  # about 16 seconds, so long recordings never sit in memory
LONGEST, EARLIEST, LATEST, REST = 898, 520, 878, 190  # frames of 32 ms
SILENCE, EDGE = 100, 18  # 3.2 s of zeros may be skipped, keeping about 0.6 s on each side


def regions(energy):
    """Frame ranges left after removing long runs of digital zero."""
    out, start = [], 0
    for a, b in np.flatnonzero(np.diff(np.r_[False, energy == 0, False])).reshape(-1, 2):
        if b - a < SILENCE:
            continue
        if a > start:
            out.append((start, a + EDGE))
        start = b - EDGE if b < len(energy) else b
    if start < len(energy):
        out.append((start, len(energy)))
    return out


def plan(speech, energy, total_ms):
    """Windows in milliseconds. A cut goes where smoothed speech probability and level are lowest, and a little later when equal."""
    speech, energy = np.asarray(speech), np.asarray(energy)
    if not len(speech):
        return []
    smooth = np.convolve(speech, np.ones(7) / 7, mode="same")
    out = []
    for a, b in regions(energy):
        while a < b:
            end = b
            if b - a > LONGEST:
                low, high = a + EARLIEST, min(a + LATEST, b - REST)
                i = np.arange(low, high)
                end = int(i[np.argmin(smooth[i] + 0.22 * np.minimum(energy[i], 0.25) + 0.00015 * (high - i))])
            out.append([int(a * 32), min(int(end * 32), total_ms), round(float(max(speech[a:end])), 3)])
            a = end
    return out


def measure(path, detector=None):
    """Speech probability and peak level for every frame, and the length in milliseconds."""
    detector = detector or Detector()
    speech, energy = [np.zeros(0)], [np.zeros(0)]
    with wave.open(str(path), "rb") as f:
        if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (16000, 1, 2):
            raise ValueError("Expected 16 kHz mono 16-bit audio")
        total = round(f.getnframes() / 16)
        while raw := f.readframes(BLOCK):
            x = np.frombuffer(raw, "<i2").astype("f4") / 32768
            x = np.pad(x, (0, -len(x) % STEP))
            speech.append(detector(x))
            energy.append(np.abs(x.reshape(-1, STEP)).max(axis=1))
    return np.concatenate(speech), np.concatenate(energy), total


if __name__ == "__main__":
    Path(sys.argv[2]).write_text(json.dumps(plan(*measure(sys.argv[1]))))
