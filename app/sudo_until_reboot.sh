#!/bin/bash
# Makes one sudo authentication (password or Touch ID) last until the Mac
# restarts, for every window and app of this user, the Space-Clean app included.
#   app/sudo_until_reboot.sh          install
#   app/sudo_until_reboot.sh --undo   go back to macOS's default (5 minutes, per window)
# Run it yourself in Terminal: it asks for your password once.
#
# Trade-off: after you authenticate once, anything running as you can use sudo
# without asking until restart. `sudo -k` ends the current authentication at any time.
set -euo pipefail

FILE="/etc/sudoers.d/spaceclean"
USER_NAME="$(id -un)"

if [[ "${1:-}" == "--undo" ]]; then
    sudo rm -f "$FILE" # SAFE: only the file this script installs
    sudo -k
    echo "Desfeito: o sudo voltou ao padrão do macOS."
    exit 0
fi

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT # SAFE: temp file this script created
cat > "$TMP" << EOF
# Space-Clean: one sudo authentication lasts until restart, in every window.
# Remove with: app/sudo_until_reboot.sh --undo
Defaults:$USER_NAME timestamp_type=global, timestamp_timeout=-1
EOF

# A broken sudoers file locks sudo out, so validate before installing.
sudo visudo -cf "$TMP"
sudo install -m 0440 -o root -g wheel "$TMP" "$FILE"
sudo visudo -c > /dev/null
echo "Pronto: depois de autenticar uma vez, o sudo não pede mais até reiniciar o Mac."
echo "Para desfazer: app/sudo_until_reboot.sh --undo"
