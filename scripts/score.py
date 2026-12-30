"""Compares a transcript with a reference. Standard library only.

    python scripts/score.py reference.txt transcript.txt ...

- Word and character error rate, after removing case, punctuation and Arabic or Devanagari marks.
- Sound score: overlap of consonant sequences, so the same word in Urdu and Hindi letters counts as equal. A rough guide, not a standard metric.
"""

import re
import sys
import unicodedata as u
from collections import Counter
from pathlib import Path

DEVANAGARI = dict(zip("कखगघङचछजझञटठडढणतथदधनपफबभमयरलवशषसह", "k k g g n c c j j n t t d d n t t d d n p f b b m y r l v s s s h".split()))
DOTTED = {"क": "k", "ख": "k", "ग": "g", "ज": "z", "ड": "r", "ढ": "r", "फ": "f"}  # followed by a nukta
ARABIC = dict(
    zip(
        "بپتٹثجچحخدڈذرڑزژسشصضطظعغفقکكگلمنںوہهھءیيےىئۓة",
        "b p t t s j c h k d d z r r z z s s s z t z _ g f k k k g l m n n v h h _ _ y y _ y _ _ _".replace("_", "-").split(),
    )
)
LATIN = {"c": "k", "q": "k", "w": "v", "x": "ks"}
PAIRS = {"sh": "s", "ch": "c", "ph": "f", "th": "t", "kh": "k", "gh": "g", "dh": "d", "bh": "b", "ck": "k"}
NUKTA = "\u093c"


def distance(a, b):
    """Edit distance between two sequences, with Myers' bit-parallel method."""
    if not a:
        return len(b)
    mask = {}
    for i, c in enumerate(a):
        mask[c] = mask.get(c, 0) | (1 << i)
    v, m, score, last = -1, 0, len(a), 1 << (len(a) - 1)
    for c in b:
        eq = mask.get(c, 0)
        x = eq | m
        d = (((eq & v) + v) ^ v) | eq
        up, down = m | ~(d | v), v & d
        score += bool(up & last) - bool(down & last)
        up, down = (up << 1) | 1, down << 1
        v, m = down | ~(x | up), up & x
    return score


def normal(text):
    """Small letters, plain digits, one form for look-alike Arabic letters, and no punctuation or vowel marks."""
    text = u.normalize("NFKC", text.casefold()).translate(str.maketrans("كيىأإآ", "کییااا"))
    text = re.sub("[\u064b-\u065f\u0640\u093c\u200c\u200d']", "", text)
    text = "".join(str(u.decimal(c)) if c.isdecimal() else c if u.category(c)[0] in "LMN" else " " for c in text)
    return " ".join(text.split())


def error_rates(reference, text):
    """(word error rate, character error rate), as fractions. They can be above 1."""
    a, b = normal(reference), normal(text)
    return tuple(distance(x, y) / max(1, len(x)) for x, y in ((a.split(), b.split()), (a, b)))


def skeleton(word):
    """The consonants of a word in rough Latin letters: the same for one word written in Urdu, Hindi or Latin script."""
    word, out, i = u.normalize("NFD", word.casefold()), "", 0
    while i < len(word):
        c = word[i]
        if word[i + 1 : i + 2] == NUKTA and c in DOTTED:
            out += DOTTED[c]
            i += 1
        elif c in DEVANAGARI:
            out += DEVANAGARI[c]
        elif c in "ंँ":
            out += "n"
        elif c in ARABIC:
            out += ARABIC[c].replace("-", "")
        elif word[i : i + 2] in PAIRS:
            out += PAIRS[word[i : i + 2]]
            i += 1
        elif "a" <= c <= "z":
            out += "" if c in "aeiou" else LATIN.get(c, c)
        elif c.isdecimal():
            out += str(u.decimal(c))
        i += 1
    out = re.sub("[vyh]", "", out.replace("z", "j"))
    return re.sub(r"(.)\1+", r"\1", out)


def sound_score(reference, text, n=6):
    """F score, 0 to 1, of shared runs of n consonants."""

    def grams(t):
        s = "".join(map(skeleton, re.findall(r"[^\s.,;:!?\"“”()\[\]{}،۔؟।…*/\\-]+", t)))
        return Counter(s[i : i + n] for i in range(len(s) - n + 1))

    a, b = grams(reference), grams(text)
    return 2 * (a & b).total() / max(1, a.total() + b.total())


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    wanted = Path(sys.argv[1]).read_text()
    for name in sys.argv[2:]:
        got = Path(name).read_text()
        words, letters = error_rates(wanted, got)
        print(f"WER {words:6.1%}   CER {letters:6.1%}   sound {sound_score(wanted, got):6.1%}   {Path(name).name}")
