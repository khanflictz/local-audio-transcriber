"""Speech windows and the NumPy speech detector. No recording and no downloaded file is needed, except where a test says so."""

import sys
import tempfile
import unittest
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engine"))
import vad
import windows


def write(path, pcm, rate=16000):
    with wave.open(str(path), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(rate)
        f.writeframes((np.clip(pcm, -1, 1) * 32767).astype("<i2").tobytes())


def pretend_weights(seed=3):
    """Random numbers in the shapes of the real model. Good enough to test the arithmetic, not the detection."""
    r = np.random.default_rng(seed)
    sizes = {"basis": (258, 256), "ih": (512, 128), "hh": (512, 128), "bih": (512,), "bhh": (512,), "wo": (128,), "bo": ()}
    sizes |= {
        "w0": (128, 129, 3),
        "w1": (64, 128, 3),
        "w2": (64, 64, 3),
        "w3": (128, 64, 3),
        "b0": (128,),
        "b1": (64,),
        "b2": (64,),
        "b3": (128,),
    }
    return {k: r.normal(0, 0.03, v).astype("f4") for k, v in sizes.items()}


class Plan(unittest.TestCase):
    def test_short_recording_is_one_window(self):
        self.assertEqual(windows.plan([0.9] * 100, [0.1] * 100, 3190), [[0, 3190, 0.9]])

    def test_nothing_is_lost_and_no_window_is_too_long(self):
        r = np.random.default_rng(0)
        for n in (899, 1500, 5000, 20011):
            out = windows.plan(r.random(n), r.random(n) + 0.01, n * 32)
            self.assertEqual((out[0][0], out[-1][1]), (0, n * 32))
            for a, b in zip(out, out[1:]):
                self.assertEqual(a[1], b[0])
            self.assertLessEqual(max(b - a for a, b, _ in out), windows.LONGEST * 32)

    def test_cut_lands_in_the_pause(self):
        speech, energy = np.full(1400, 0.95), np.full(1400, 0.3)
        speech[700:720] = energy[700:720] = 0.01
        first = windows.plan(speech, energy, 1400 * 32)[0]
        self.assertTrue(700 * 32 <= first[1] <= 720 * 32)

    def test_only_long_digital_silence_is_skipped(self):
        energy = np.full(1000, 0.2)
        energy[200:250] = 0  # 1.6 s: kept
        self.assertEqual(windows.regions(energy), [(0, 1000)])
        energy[400:700] = 0  # 9.6 s: skipped, with an edge on both sides
        self.assertEqual(windows.regions(energy), [(0, 418), (682, 1000)])
        energy[400:700] = 1e-4  # very quiet is not silence
        self.assertEqual(windows.regions(energy), [(0, 1000)])

    def test_silence_at_the_ends(self):
        energy = np.full(600, 0.2)
        energy[:150] = energy[450:] = 0
        self.assertEqual(windows.regions(energy), [(132, 468)])
        self.assertEqual(windows.plan(np.zeros(300), np.zeros(300), 9600), [])
        self.assertEqual(windows.plan([], [], 0), [])

    def test_unlikely_speech_is_kept(self):
        self.assertEqual(windows.plan([0.02] * 200, [0.01] * 200, 6400), [[0, 6400, 0.02]])


class Measure(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.file = Path(folder.name) / "a.wav"

    def test_levels_and_length(self):
        pcm = np.zeros(16000 * 20 + 77)
        pcm[512 * 3 + 5] = 0.5
        write(self.file, pcm)
        speech, energy, total = windows.measure(self.file, lambda x: np.zeros(len(x) // 512))
        self.assertEqual(len(speech), len(energy))
        self.assertEqual((len(energy), total), (626, 20005))
        self.assertEqual(np.flatnonzero(energy).tolist(), [3])

    def test_other_formats_are_refused(self):
        write(self.file, np.zeros(800), rate=8000)
        with self.assertRaises(ValueError):
            windows.measure(self.file, lambda x: x)


class Detector(unittest.TestCase):
    def detector(self):
        with tempfile.TemporaryDirectory() as d:
            np.savez(d + "/w.npz", **pretend_weights())
            return vad.Detector(d + "/w.npz")

    def test_pieces_give_the_same_answer_as_the_whole(self):
        pcm = np.random.default_rng(1).normal(0, 0.1, 512 * 90 + 100).astype("f4")
        whole = self.detector()(pcm)
        d = self.detector()
        pieces = np.concatenate([d(pcm[:5120]), d(pcm[5120:10240]), d(pcm[10240:])])
        self.assertEqual(len(whole), 91)
        np.testing.assert_allclose(whole, pieces, atol=1e-6)

    def test_empty(self):
        self.assertEqual(len(self.detector()(np.zeros(0, "f4"))), 0)

    @unittest.skipUnless((ROOT / "assets/vad.npz").exists(), "run scripts/fetch_assets.py first")
    def test_published_weights_ignore_tones_and_silence(self):
        t = np.arange(16000 * 4) / 16000
        for pcm in (np.zeros(64000, "f4"), 0.3 * np.sin(2 * np.pi * 440 * t)):
            self.assertLess(vad.Detector(ROOT / "assets/vad.npz")(pcm).max(), 0.35)


if __name__ == "__main__":
    unittest.main()
