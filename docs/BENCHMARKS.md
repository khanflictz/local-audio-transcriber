# Benchmarks

Run it yourself (about a minute with both models; needs the built app and NumPy):

```bash
python scripts/benchmark.py
```

## Result

Apple M3 Pro, 18 GB, macOS 26.7.5, Python 3.12.10, NumPy 2.3.5, 2026-12-30. One 40-second text of 131 words, read by the macOS voice Samantha. Two runs are shown.

| Model | Preset | Clip | Time, run 1 | Time, run 2 | Word errors |
|---|---|---|---:|---:|---:|
| small | Standard | clean | 3.6 s | 3.6 s | 3.8% |
| small | Standard | white noise, 5 dB | 4.6 s | 2.3 s | 8.4% |
| small | Enhanced | clean | 5.8 s | 3.1 s | 2.3% |
| small | Enhanced | white noise, 5 dB | 5.4 s | 3.1 s | 9.9% |
| large-v3 | Enhanced | clean | 14.2 s | 12.4 s | 2.3% |
| large-v3 | Enhanced | white noise, 5 dB | 16.5 s | 14.9 s | 1.5% |

The speech detector alone took 0.04 s for the 40-second clip.

## How to read this

- Time is the whole command: starting, checking the model's SHA-256, decoding, loading the model and writing the files. On a short clip much of it is loading, so longer recordings run faster per minute.
- The Mac was in normal use, with other apps open. Earlier runs on the same day, while other AI work was running, took up to 24.3 s for the same large-v3 work. Word errors were the same in every run.
- Word errors ignore case and punctuation. A different spelling counts as an error.
- One percent is about one word here. Differences this small do not show that one setting is better. Enhanced was slightly worse than Standard on the noisy clip with the small model.
- A computer voice is clear and even. **These numbers do not predict accuracy on real recordings.**

## The NumPy speech detector

Compared frame by frame with the original TorchScript model in PyTorch 2.6.0, on speech, quiet speech, noise, a tone, silence and a mix (5,814 frames): the largest difference in speech probability was 0.0000185. On a 130-second synthetic file, the windows were identical to those made with PyTorch. This check needs PyTorch, so it is not part of the test suite.

## Not benchmarked

Accuracy on real speech, accents, phone calls, overlapping speakers, translation quality, Dakhni mode and the local AI's answers. No public test set has been run for them, so no numbers are given.
