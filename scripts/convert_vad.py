"""Turns Silero's published speech detector into the small NumPy file engine/vad.py reads. PyTorch is not needed.

    python scripts/convert_vad.py silero_vad.jit assets/vad.npz      (needs NumPy)

A TorchScript file is a zip with one pickle and raw tensor data. The unpickler below knows only the few names it needs and refuses
everything else, so a changed file cannot run code. `fetch_assets.py` also checks the file's SHA-256 first.
"""

import io
import pickle  # noqa: S403 - only used through the restricted reader below  # nosec B403
import sys
import zipfile
from collections import OrderedDict

import numpy as np

KINDS = {"FloatStorage": np.float32, "LongStorage": np.int64, "IntStorage": np.int32, "BoolStorage": np.bool_, "DoubleStorage": np.float64}
# Name in the engine: (path inside the model, how to shape it)
WANTED = {
    "basis": ("stft.forward_basis_buffer", lambda x: x[:, 0]),
    "ih": ("decoder.rnn.weight_ih", None),
    "hh": ("decoder.rnn.weight_hh", None),
    "bih": ("decoder.rnn.bias_ih", None),
    "bhh": ("decoder.rnn.bias_hh", None),
    "wo": ("decoder.decoder.2.weight", lambda x: x[0, :, 0]),
    "bo": ("decoder.decoder.2.bias", lambda x: x[0]),
    **{f"w{i}": (f"encoder.{i}.reparam_conv.weight", None) for i in range(4)},
    **{f"b{i}": (f"encoder.{i}.reparam_conv.bias", None) for i in range(4)},
}


class Module:
    """Stands in for every TorchScript class: just a bag of attributes."""

    def __setstate__(self, state):
        self.__dict__.update(state)


class Reader(pickle.Unpickler):
    def __init__(self, z, root):
        super().__init__(io.BytesIO(z.read(f"{root}/data.pkl")))
        self.z, self.root = z, root

    def find_class(self, module, name):
        if module.startswith("__torch__"):
            return type(name, (Module,), {})
        if (module, name) == ("collections", "OrderedDict"):
            return OrderedDict
        if module == "torch" and name in KINDS:
            return KINDS[name]
        if (module, name) == ("torch._utils", "_rebuild_tensor_v2"):
            return self.tensor
        if module == "torch.jit._pickle":
            return lambda value, *_: value
        raise pickle.UnpicklingError(f"Unexpected name in the model file: {module}.{name}")

    def persistent_load(self, ref):
        _, kind, key, _, _ = ref
        return np.frombuffer(self.z.read(f"{self.root}/data/{key}"), kind)

    @staticmethod
    def tensor(storage, offset, size, stride, *_):
        return np.lib.stride_tricks.as_strided(storage[offset:], size, [s * storage.itemsize for s in stride]).copy()


def walk(x, path):
    for part in path.split("."):
        x = x[part] if isinstance(x, dict) else getattr(x, part)
    return x


def convert(source, dest):
    with zipfile.ZipFile(source) as z:
        root = z.namelist()[0].split("/")[0]
        model = Reader(z, root).load()._model
    out = {}
    for name, (path, shape) in WANTED.items():
        x = walk(model, path)
        out[name] = (shape(x) if shape else x).astype("f4")
    np.savez(dest, **out)


if __name__ == "__main__":
    convert(*sys.argv[1:3])
