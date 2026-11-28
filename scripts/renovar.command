#!/bin/zsh
# Aberto no Terminal pelo atalho do iPhone (ver renovar.sh). Faz a renovação e fecha a janela.
"${0:A:h}/renovar.sh"
osascript -e 'tell application "Terminal" to close (every window whose name contains "renovar.command")' >/dev/null 2>&1 &
exit 0
