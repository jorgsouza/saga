"""Compara as variantes ONNX do Kokoro com o modelo PyTorch (referência aprovada pelo ouvido).

Uso: <venv com kokoro>/bin/python tools/compare_onnx.py
Mede: tamanho, velocidade na CPU e semelhança do espectro com a referência.
"""
import os
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort
import soundfile as sf
import torch
from huggingface_hub import hf_hub_download
from kokoro import KModel, KPipeline

OUT = Path(__file__).resolve().parent / "out"
OUT.mkdir(exist_ok=True)
REPO = "onnx-community/Kokoro-82M-v1.0-ONNX"
TEXT = "Era quase meia-noite quando Helena fechou o caderno. Lá fora, a chuva de novembro batia devagar na janela."
VARIANTS = ["model.onnx", "model_fp16.onnx", "model_q8f16.onnx", "model_quantized.onnx"]


def spec(x):
    """Magnitude log do espectro em quadros de 20 ms (para comparar sem depender da fase)."""
    n, hop = 1024, 480
    frames = np.lib.stride_tricks.sliding_window_view(x, n)[::hop] * np.hanning(n)
    return np.log1p(np.abs(np.fft.rfft(frames, axis=1)))


def similarity(a, b):
    sa, sb = spec(a), spec(b)
    m = min(len(sa), len(sb))
    return float(np.corrcoef(sa[:m].ravel(), sb[:m].ravel())[0, 1])


g2p = KPipeline(lang_code="p", model=False)
ps = next(iter(g2p(TEXT, voice="pf_dora"))).phonemes
model = KModel().eval()
vocab = model.vocab
ids = [vocab[c] for c in ps if c in vocab]
pack = g2p.load_voice("pf_dora")
ref_s = pack[len(ps) - 1]
with torch.no_grad():
    ref = model(ps, ref_s, 1.0).numpy()
sf.write(OUT / "ref_pytorch.wav", ref, 24000)

# A voz .bin do repositório ONNX deve ser a mesma do .pt
bin_voice = np.fromfile(hf_hub_download(REPO, "voices/pf_dora.bin"), dtype=np.float32).reshape(-1, 256)
print(f"fonemas: {ps}")
print(f"voz .bin == .pt: {np.allclose(bin_voice, pack.squeeze(1).numpy(), atol=1e-6)}  shape={bin_voice.shape}")

for v in VARIANTS:
    path = hf_hub_download(REPO, f"onnx/{v}")
    sess = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
    if v == VARIANTS[0]:
        print("entradas:", [(i.name, i.type, i.shape) for i in sess.get_inputs()])
        print("saídas:", [(o.name, o.type, o.shape) for o in sess.get_outputs()])
    feeds = {"input_ids": np.array([[0, *ids, 0]], dtype=np.int64),
             "style": ref_s.numpy().astype(np.float32),
             "speed": np.array([1.0], dtype=np.float32)}
    sess.run(None, feeds)  # aquece
    t0 = time.perf_counter()
    audio = sess.run(None, feeds)[0].reshape(-1)
    dt = time.perf_counter() - t0
    sf.write(OUT / f"onnx_{v.replace('.onnx', '')}.wav", audio, 24000)
    mb = os.path.getsize(path) / 1e6
    print(f"{v:22s} {mb:6.0f} MB  {len(audio)/24000/dt:5.1f}x tempo real  semelhança={similarity(ref, audio):.4f}  dur={len(audio)/24000:.2f}s (ref {len(ref)/24000:.2f}s)")
