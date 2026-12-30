"""Scoring, download checks and the restricted model reader."""

import hashlib
import io
import pickle
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import convert_vad
import fetch_assets
import score


class Score(unittest.TestCase):
    def test_distance(self):
        for a, b, d in (("kitten", "sitting", 3), ("", "abc", 3), ("abc", "", 3), ("same", "same", 0), ("a" * 200, "a" * 199 + "b", 1)):
            self.assertEqual(score.distance(a, b), d)

    def test_error_rates_ignore_case_and_punctuation(self):
        self.assertEqual(score.error_rates("Hello, world!", "hello world"), (0, 0))
        self.assertEqual(score.error_rates("one two three four", "one two tree four")[0], 0.25)
        self.assertEqual(score.error_rates("٢٥ كتاب", "25 کتاب"), (0, 0))

    def test_one_word_in_three_scripts(self):
        for words in (("कानून", "قانون", "qanoon"), ("बात", "بات", "baat"), ("फ़िल्म", "فلم", "film"), ("दोस्त", "دوست", "dost")):
            self.assertEqual(len(set(map(score.skeleton, words))), 1, words)

    def test_sound_score(self):
        text = "the harbour opens at ten in the morning"
        self.assertEqual(score.sound_score(text, text), 1)
        self.assertEqual(score.sound_score(text, "zzz"), 0)


class Downloads(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name)
        self.source = self.dir / "source"
        self.source.write_bytes(b"public file")

    def test_checksum_decides(self):
        good, dest = hashlib.sha256(b"public file").hexdigest(), self.dir / "a/file"
        with self.assertRaises(SystemExit):
            fetch_assets.fetch(dest, self.source.as_uri(), "0" * 64)
        self.assertEqual(list((self.dir / "a").iterdir()), [])
        fetch_assets.fetch(dest, self.source.as_uri(), good)
        self.assertEqual(dest.read_bytes(), b"public file")

    def test_every_download_is_pinned(self):
        for _, url, sha in fetch_assets.SMALL + fetch_assets.LARGE:
            self.assertRegex(url, r"^https://")
            self.assertNotRegex(url, r"/(main|master)/")
            self.assertRegex(sha, r"^[0-9a-f]{64}$")

    def test_app_and_script_agree_on_the_models(self):
        swift = (ROOT / "app/Shared.swift").read_text()
        for dest, _, sha in fetch_assets.LARGE[:2]:
            self.assertIn(sha, swift, dest.name)


class Reader(unittest.TestCase):
    def test_code_in_a_model_file_is_refused(self):
        class Trap:
            def __reduce__(self):
                return print, ("this must never run",)

        b = io.BytesIO()
        with zipfile.ZipFile(b, "w") as z:
            z.writestr("m/data.pkl", pickle.dumps(Trap()))
        with zipfile.ZipFile(b) as z, self.assertRaises(pickle.UnpicklingError):
            convert_vad.Reader(z, "m").load()


if __name__ == "__main__":
    unittest.main()
