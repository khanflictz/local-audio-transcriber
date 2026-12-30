"""Silero's speech detector, run with NumPy so the app does not need PyTorch. Weights: vad.npz, made by scripts/convert_vad.py."""

from pathlib import Path

import numpy as np

STEP = 512  # samples in one frame, 32 ms at 16 kHz
CONTEXT = 64  # samples of the frame before, which the model also sees
RESOURCES = Path(__file__).resolve().parents[1]
PLACES = RESOURCES / "vad.npz", RESOURCES / "assets/vad.npz"  # inside the app, inside a checkout


def _conv(x, w, b, stride):
    """x: (frames, channels, n). One-dimensional convolution with padding 1, then ReLU."""
    x = np.pad(x, ((0, 0), (0, 0), (1, 1)))
    v = np.lib.stride_tricks.sliding_window_view(x, w.shape[2], axis=2)[:, :, ::stride]
    y = np.einsum("tcnk,ock->ton", v, w, optimize=True)
    return np.maximum(y + b[None, :, None], 0)


class Detector:
    """Feed it 16 kHz mono float audio in order. It remembers what came before, like the original model."""

    def __init__(self, weights=None):
        self.w = dict(np.load(weights or next(p for p in PLACES if p.exists())))
        self.context = np.zeros(CONTEXT, "f4")
        self.h = self.c = np.zeros(128, "f4")

    def __call__(self, pcm):
        """The speech probability of every 32 ms. Only the last piece of a recording may have a length that is not a multiple of 512."""
        n = -(-len(pcm) // STEP)
        if not n:
            return np.zeros(0, "f4")
        w = self.w
        x = np.concatenate([self.context, pcm.astype("f4"), np.zeros(n * STEP - len(pcm), "f4")])
        self.context = x[-CONTEXT:]
        frames = np.lib.stride_tricks.sliding_window_view(x, STEP + CONTEXT)[::STEP]
        frames = np.pad(frames, ((0, 0), (0, 64)), mode="reflect")
        half = w["basis"].shape[0] // 2
        s = np.lib.stride_tricks.sliding_window_view(frames, 256, axis=1)[:, ::128] @ w["basis"].T
        z = np.sqrt(s[..., :half] ** 2 + s[..., half:] ** 2).transpose(0, 2, 1)
        for i, stride in enumerate((1, 2, 2, 1)):
            z = _conv(z, w[f"w{i}"], w[f"b{i}"], stride)
        out = np.zeros(n, "f4")
        for t, v in enumerate(z[:, :, 0]):  # one LSTM step for each frame
            gates = w["ih"] @ v + w["bih"] + w["hh"] @ self.h + w["bhh"]
            i_, f, k, o = gates[:128], gates[128:256], gates[256:384], gates[384:]
            keep = 1 / (1 + np.exp(-np.concatenate([i_, f, o])))
            self.c = keep[128:256] * self.c + keep[:128] * np.tanh(k)
            self.h = keep[256:] * np.tanh(self.c)
            out[t] = 1 / (1 + np.exp(-(w["wo"] @ np.maximum(self.h, 0) + w["bo"])))
        return out
