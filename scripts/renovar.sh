#!/bin/zsh
# Renova o Saga no iPhone: assina de novo (perfil gratuito vale 7 dias) e reinstala pela rede.
#
# Pelo SSH (atalho "Renovar Saga" do iPhone, via Tailscale) a conta da Apple do Xcode não fica acessível,
# então o script abre scripts/renovar.command no Terminal da sessão aberta do Mac (que tem a conta e acesso
# a Documentos), espera terminar e devolve o resultado. No Terminal, faz a renovação direto.
set -u
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

REPO="${0:A:h:h}"
DEVICE="00008150-000D29082293401C"   # iPhone de Jorge
TEAM="W8R28ZNB5W"                    # Personal Team
BUNDLE="br.dev.jorgesouza.readtome"
LOG="$HOME/Library/Logs/saga-renovar.log"
RESULT="$HOME/Library/Logs/saga-renovar.result"

if [[ -n "${SSH_CONNECTION:-}" ]]; then
  rm -f "$RESULT"
  open -g -a Terminal "$REPO/scripts/renovar.command" 2>/dev/null || {
    echo "O Mac não está com a sessão aberta. Abra a sessão no Mac e tente de novo."; exit 6; }
  for _ in {1..300}; do [[ -s "$RESULT" ]] && { cat "$RESULT"; exit 0; }; sleep 1; done
  echo "A renovação passou de 5 minutos. Veja $LOG no Mac."; exit 7
fi

LOCK="/tmp/saga-renovar.lock"
if ! mkdir "$LOCK" 2>/dev/null; then echo "Já tem uma renovação rodando. Espere um pouco."; exit 1; fi
BACKUP="$(mktemp -d)"
trap 'rmdir "$LOCK"; rm -rf "$BACKUP"' EXIT

exec 3>&1 >>"$LOG" 2>&1
echo "=== $(date '+%F %T') renovação"
say() { echo "$1" >&3; echo "$1"; echo "$1" > "$RESULT"; }

if ! xcrun devicectl list devices 2>/dev/null | grep "$DEVICE" | grep -q -E "connected|available"; then
  say "O Mac não achou o iPhone. Deixe o iPhone desbloqueado, no mesmo Wi-Fi do Mac (ou no cabo), e tente de novo."
  exit 2
fi

cd "$REPO" || { say "Pasta do projeto não encontrada: $REPO"; exit 3; }
args=(-project ReadToMe.xcodeproj -scheme ReadToMe -configuration Release -destination "id=$DEVICE")
APP="$(xcodebuild "${args[@]}" -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR /{print $2; exit}')/ReadToMe.app"
# sem o .app antigo, o Xcode assina de novo com o perfil novo (senão reaproveita o que vence em 7 dias)
rm -rf "$APP"
# Tira de lado só o perfil gratuito deste app: o Xcode baixa um novo, com 7 dias cheios a partir de agora.
# Se a compilação falhar, o perfil volta para o lugar.
moved=()
for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
  for p in "$dir"/*.mobileprovision(N); do
    appid=$(security cms -D -i "$p" 2>/dev/null | plutil -extract Entitlements.application-identifier raw -o - - 2>/dev/null)
    if [[ "$appid" == "$TEAM.$BUNDLE" ]]; then
      mkdir -p "$BACKUP/${#moved}" && mv "$p" "$BACKUP/${#moved}/" && moved+=("$p") && echo "perfil antigo tirado de lado: ${p:t}"
    fi
  done
done
restore() { local i=0; for p in "${moved[@]}"; do mv "$BACKUP/$i/${p:t}" "$p"; i=$((i+1)); done; }

if ! xcodebuild "${args[@]}" -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" build; then
  restore
  say "A compilação falhou. Detalhes em $LOG"
  exit 4
fi

if ! xcrun devicectl device install app --device "$DEVICE" "$APP"; then
  say "Compilou, mas não instalou no iPhone. Ele está desbloqueado e no mesmo Wi-Fi? Detalhes em $LOG"
  exit 5
fi

expira=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null)
say "Saga renovado ✅ Vale até ${expira:-daqui a 7 dias}."
