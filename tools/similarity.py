"""Semelhança de espectro entre dois WAVs (1,0 = iguais). Uso: python tools/similarity.py ref.wav outro.wav"""
import sys

import numpy as np
import soundfile as sf


def spec(x):
    n, hop = 1024, 480
    frames = np.lib.stride_tricks.sliding_window_view(x, n)[::hop] * np.hanning(n)
    return np.log1p(np.abs(np.fft.rfft(frames, axis=1)))


def similarity(a, b):
    sa, sb = spec(a), spec(b)
    m = min(len(sa), len(sb))
    return float(np.corrcoef(sa[:m].ravel(), sb[:m].ravel())[0, 1])


if __name__ == "__main__":
    a, _ = sf.read(sys.argv[1])
    for path in sys.argv[2:]:
        b, _ = sf.read(path)
        print(f"{path}: {similarity(a, b):.4f}  ({len(b) / 24000:.2f}s vs {len(a) / 24000:.2f}s)")
