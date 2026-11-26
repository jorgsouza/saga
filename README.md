# Estante Falante (readtome)

Leitor de EPUB para iPhone que lê o livro em voz alta com o **Kokoro**, uma voz neural que roda
**no próprio aparelho**: sem internet, sem conta e sem custo por uso. A voz padrão é a Dora (pt-BR).

- **Leitor:** a mesma página da Estante Falante (`App/Web/estante-falante.html`), aberta num WKWebView.
- **Voz:** `Packages/KokoroPT`, em Swift, com espeak-ng 1.52 (fonemas) e ONNX Runtime 1.32 (modelo `model_fp16.onnx`, 156 MB).
- **Ligação entre as duas:** `App/LocalScheme.swift` responde em `readtome://app/` às mesmas rotas do `server.py` do Mac
  (`/tts/health` e `POST /tts`), então a página usa o motor de voz que ela já tem.

## Segurança

Um EPUB é conteúdo de terceiros. O capítulo é limpo no documento inerte do `DOMParser` (sem script, eventos,
`javascript:`, animações SVG que trocam `href`, `srcset`, iframes) antes de entrar na página, e o app ainda serve a
página com CSP de nonce: só o script da própria página roda e nada sai para a internet além das fontes.
Testado com um EPUB malicioso (8 vetores, nenhum executou).

## Pronúncia igual à do Mac

A conversão de texto em fonemas (`G2P.swift`) é um port fiel do Kokoro em Python (KPipeline 0.9.4 + misaki +
phonemizer) e usa o mesmo espeak-ng 1.52 com os mesmos dados. O teste compara 28 frases (pontuação, números,
siglas, palavras em inglês, quebras de linha, texto longo) com o gabarito gerado pelo Python:
**28/28 idênticas**. O áudio gerado no iPhone tem semelhança de espectro de 0,98 com o do PyTorch, a mesma
da versão ONNX no Python.

## Preparar (uma vez)

Os binários e o modelo não ficam no git; os scripts os recriam:

```bash
./scripts/build-espeak.sh        # espeak-ng 1.52 → Packages/KokoroPT/Frameworks/ESpeakNG.xcframework + Resources/espeak-ng-data
./scripts/build-ort.sh           # ONNX Runtime 1.32 (NuGet oficial, SHA-256 conferido) → Frameworks/ONNXRuntime.xcframework
python tools/prepare_assets.py   # modelo + vozes → Resources/kokoro, e o gabarito dos testes (precisa de kokoro, onnxruntime, huggingface_hub)
xcodegen generate                # gera ReadToMe.xcodeproj a partir do project.yml
```

Por que o ONNX Runtime vem do NuGet: o repositório SwiftPM da Microsoft saiu do GitHub e o
`download.onnxruntime.ai` está com certificado HTTPS inválido. O binário é o mesmo; o script só acrescenta
um module map para o Swift importar a API em C.

## Testes

```bash
cd Packages/KokoroPT && xcodebuild test -scheme KokoroPT -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Instalar no seu iPhone

1. Abra `ReadToMe.xcodeproj` no Xcode.
2. Em **ReadToMe → Signing & Capabilities**, escolha seu **Team** (sua conta Apple; a gratuita serve).
   Se o identificador `br.dev.jorgesouza.readtome` já estiver em uso, troque-o por outro.
3. Ligue o iPhone no cabo, desbloqueie e confie no Mac. No iPhone: **Ajustes → Privacidade e Segurança →
   Modo de Desenvolvedor → ativar** (reinicia o aparelho).
4. No Xcode, escolha o iPhone como destino e clique em **Run** (⌘R). Use a configuração **Release**
   (Product → Scheme → Edit Scheme → Run → Build Configuration) para a voz sair bem mais rápida.
5. Na primeira vez, o iPhone pede para confiar no desenvolvedor: **Ajustes → Geral → VPN e Gerenciamento
   de Dispositivos → seu e-mail → Confiar**.

Com a conta gratuita o app para de abrir depois de **7 dias**; basta rodar de novo pelo Xcode. Com a conta
de desenvolvedor paga (US$ 99/ano) ele dura 1 ano e pode ir pelo TestFlight.

## Limitações conhecidas

- Só português do Brasil (o espeak e o gabarito são de pt-BR).
- Ouvir com a tela bloqueada não foi testado (o modo de áudio em segundo plano está ligado, mas o WebKit
  pode pausar).
- Livros com DRM (Apple Books, Kindle) não abrem.
- Licenças: Kokoro (Apache-2.0), ONNX Runtime (MIT), espeak-ng (**GPL-3.0**: tudo bem para uso pessoal;
  distribuir o app exigiria publicar o código sob GPL).
