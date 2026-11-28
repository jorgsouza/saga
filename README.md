# Saga (readtome)

Leitor de EPUB para iPhone que lê o livro em voz alta com o **Phonon 40m-pt** (Gradium), uma voz neural que roda
**no próprio aparelho** (Neural Engine): sem internet, sem conta e sem custo por uso. A voz padrão é a Manuela-Lu,
com mais 11 vozes brasileiras no menu.

- **Leitor:** a mesma página da Estante Falante (`App/Web/estante-falante.html`), aberta num WKWebView.
- **Voz:** `App/Voice.swift` com o pacote Swift `ptts` 0.7.1 ([xn-ptts](https://github.com/gradium-ai/xn-ptts)) e o modelo
  convertido para Core ML em `Resources/Models` (192 MB). O áudio toca no player nativo (`App/NativeVoice.swift`).
- **Antes:** a voz era o Kokoro (`Packages/KokoroPT`, ainda no repositório, fora do app).
- **Ligação entre as duas:** `App/LocalScheme.swift` responde em `readtome://app/` às mesmas rotas do `server.py` do Mac
  (`/tts/health` e `POST /tts`), então a página usa o motor de voz que ela já tem.

## Segurança

Um EPUB é conteúdo de terceiros. O capítulo é limpo no documento inerte do `DOMParser` (sem script, eventos,
`javascript:`, animações SVG que trocam `href`, `srcset`, iframes) antes de entrar na página, e o app ainda serve a
página com CSP de nonce: só o script da própria página roda e nada sai para a internet além das fontes.
Testado com um EPUB malicioso (8 vetores, nenhum executou).

## Preparar o modelo (uma vez)

O modelo não fica no git. O Phonon 40m-pt é restrito no Hugging Face: aceite os termos em
https://huggingface.co/gradium/phonon-40m-pt e rode `hf auth login`. Depois, com o código do xn-ptts v0.7.1 e as
vozes `pt` do catálogo `gradium/phonon-voices` numa pasta (cada arquivo com o nome da voz), converta num Docker
descartável e copie o resultado para `Resources/Models`:

```bash
docker run --rm -v "$PWD/xn-ptts":/src:ro -v "$HOME/.cache/huggingface/hub/models--gradium--phonon-40m-pt":/hfmodel:ro -v "$PWD/vozes-pt":/vozes:ro -v "$PWD/Models-out":/out rust:1-bookworm sh -c 'cp -r /src /tmp/w && mkdir -p /tmp/ck && cp -L /hfmodel/snapshots/*/* /tmp/ck/ && cd /tmp/w && cargo run --release -p ptts --example export_coreml -- --model /tmp/ck --voices /vozes /out/Models'
xcodegen generate
```

Na primeira leitura depois de instalar, o iPhone compila o modelo para o aparelho (uns 10 s).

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

Com a conta gratuita o app para de abrir depois de **7 dias**; basta rodar de novo pelo Xcode, ou usar a renovação abaixo.

### Renovar sem cabo (atalho do iPhone)

`scripts/renovar.sh` assina o app com um perfil novo de 7 dias e reinstala no iPhone pela rede (iPhone no mesmo
Wi-Fi do Mac, Mac ligado com a sessão aberta). No Terminal, basta rodá-lo. Pelo iPhone:

1. No Mac: Ajustes → Geral → Compartilhamento → **Login Remoto** ligado.
2. No app Atalhos: ação **Executar script via SSH** com host `<nome-do-mac>.local` (rede local; o Tailscale não
   é necessário, porque a instalação já exige o iPhone no mesmo Wi-Fi do Mac), porta 22, seu usuário,
   autenticação **Chave SSH** e script `.../scripts/renovar.sh`; depois **Mostrar Resultado**.
3. Libere a chave pública do atalho em `~/.ssh/authorized_keys` presa ao script:
   `restrict,command="/caminho/scripts/renovar.sh" ssh-ed25519 AAAA... atalho-renovar-saga`
4. Opcional: Automação semanal no Atalhos (Hora do Dia → **Executar Atalho**). Para o Mac estar acordado
   na hora: `sudo pmset repeat wakeorpoweron U 22:55:00` (domingo, 22:55), MacBook na tomada com a tampa
   aberta e "Evitar repouso automático no adaptador" ligado em Ajustes → Bateria → Opções.

Pelo SSH a conta da Apple do Xcode não fica disponível, então o script abre `scripts/renovar.command` no Terminal
da sessão do Mac e devolve o resultado ao atalho. Histórico em `~/Library/Logs/saga-renovar.log`. Se aparecer
"A compilação falhou", entre de novo na conta em Xcode → Settings → Accounts. Com a conta
de desenvolvedor paga (US$ 99/ano) ele dura 1 ano e pode ir pelo TestFlight.

## Limitações conhecidas

- Só português do Brasil. Exige iOS 18.
- Ouvir com a tela bloqueada não foi testado (o modo de áudio em segundo plano está ligado, mas o WebKit
  pode pausar).
- Livros com DRM (Apple Books, Kindle) não abrem.
- Licenças: o modelo Phonon 40m é **CC BY-NC 4.0** (uso pessoal ok; publicar na App Store, mesmo grátis, exige
  licença comercial da Gradium); o runtime xn-ptts é MIT/Apache-2.0.
