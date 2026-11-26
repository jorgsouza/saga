"""Baixa o modelo Kokoro (ONNX fp16) e as vozes pt-BR, e gera o gabarito de fonemas.

Uso: <venv com kokoro>/bin/python tools/prepare_assets.py
Saídas:
  Resources/kokoro/{model_fp16.onnx, pf_dora.bin, pm_alex.bin, pm_santa.bin, vocab.json}
  Packages/KokoroPT/Tests/KokoroPTTests/Fixtures/ptbr.json  (texto → trechos → fonemas → ids, pelo Kokoro em Python)
"""
import json
import shutil
from pathlib import Path

from huggingface_hub import hf_hub_download
from kokoro import KPipeline

ROOT = Path(__file__).resolve().parents[1]
KOKORO = ROOT / "Resources" / "kokoro"
FIXTURE = ROOT / "Packages" / "KokoroPT" / "Tests" / "KokoroPTTests" / "Fixtures" / "ptbr.json"
ONNX_REPO = "onnx-community/Kokoro-82M-v1.0-ONNX"
VOICES = ["pf_dora", "pm_alex", "pm_santa"]

# Frases variadas: pontuação, aspas, parênteses, números, siglas, palavras em inglês, quebras de linha.
CORPUS = [
    "Era quase meia-noite quando Helena fechou o caderno.",
    "Lá fora, a chuva de novembro batia devagar na janela, e a cidade parecia ter esquecido o próprio barulho.",
    "— Será que é tarde demais? — perguntou para o gato, que nem se deu ao trabalho de abrir os olhos.",
    "Ela tinha passado três anos tentando entender por que o projeto dera errado.",
    "Agora, com 42 páginas de anotações e uma xícara de café já fria, a resposta parecia simples: ninguém tinha perguntado ao cliente.",
    "O livro custa R$ 59,90 e tem 320 páginas (sem contar os anexos).",
    "Em 1º de janeiro de 2025, às 14h30, o Dr. Silva disse: «Não há pressa.»",
    "Ah! Oh... Hum; então: sim, não, talvez?",
    "A divisão artificial entre produto e engenharia custa caro; quando o atraso cresce, todos perdem.",
    "Kent Beck, criador da programação extrema e do desenvolvimento orientado a testes, escreveu Tidy First.",
    "O engenheiro usou o framework React com TypeScript e fez o deploy no Kubernetes.",
    "Ele leu \"O Pequeno Príncipe\" em francês, e depois em português.",
    "São Paulo, Rio de Janeiro e Belo Horizonte ficam no Sudeste do Brasil.",
    "Pão, coração, mãe, irmã, lições, avô e avó.",
    "Exceção, excesso, exceto, fixo, táxi, próximo, auxílio.",
    "Quero que você leia isto agora, por favor!",
    "Primeira linha\nsegunda linha\n\nterceira linha.",
    "Ela respondeu: \"sim\"; ele, porém, ficou calado (por enquanto).",
    "Capítulo 3: o começo do fim.",
    "50% dos usuários preferem ouvir a ler; o restante, não.",
    "www.exemplo.com.br e contato@exemplo.com",
    "Hoje é 26/11/2026.",
    "Ninguém sabia o que fazer… até que alguém sugeriu: “vamos perguntar ao cliente”.",
    "¿Qué? ¡Não entendi!",
    "a",
    "...",
    "Recomendo muito este livro a engenheiros em qualquer etapa da carreira, ajudando a pensar no produto e a construir uma base sólida de ferramentas para alcançar resultados mensuráveis.",
    # longo, para testar a divisão em trechos de ~400 caracteres
    " ".join([
        "Esta estante abre arquivos EPUB que você já tem no computador.",
        "Toque em Adicionar EPUB, escolha o arquivo, e ele aparece na estante com capa, título e autor.",
        "O arquivo não sai da sua máquina.",
        "A página abre o EPUB dentro do navegador e guarda uma cópia só neste navegador, para você voltar ao livro depois sem escolher o arquivo de novo.",
        "A página também lembra onde você parou.",
        "Livros comprados na Apple Books ou na Amazon costumam vir com proteção contra cópia, o DRM.",
        "Esses arquivos não abrem aqui.",
    ]),
]


def main():
    KOKORO.mkdir(parents=True, exist_ok=True)
    shutil.copy(hf_hub_download(ONNX_REPO, "onnx/model_fp16.onnx"), KOKORO / "model_fp16.onnx")
    for v in VOICES:
        shutil.copy(hf_hub_download(ONNX_REPO, f"voices/{v}.bin"), KOKORO / f"{v}.bin")
    config = json.loads(Path(hf_hub_download("hexgrad/Kokoro-82M", "config.json")).read_text())
    (KOKORO / "vocab.json").write_text(json.dumps(config["vocab"], ensure_ascii=False, indent=0))

    vocab = config["vocab"]
    pipe = KPipeline(lang_code="p", model=False)
    cases = []
    for text in CORPUS:
        chunks = []
        for r in pipe(text, voice="pf_dora"):
            chunks.append({"graphemes": r.graphemes, "phonemes": r.phonemes,
                           "ids": [vocab[c] for c in r.phonemes if c in vocab]})
        cases.append({"text": text, "chunks": chunks})
    FIXTURE.parent.mkdir(parents=True, exist_ok=True)
    FIXTURE.write_text(json.dumps(cases, ensure_ascii=False, indent=1))
    print(f"✓ {KOKORO}  ✓ {FIXTURE} ({len(cases)} casos)")


if __name__ == "__main__":
    main()
