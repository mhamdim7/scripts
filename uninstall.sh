#!/usr/bin/env bash
# Remove the command links that ./install.sh made (only links pointing into this repo).
#
#   ./uninstall.sh        remove all of them
#   ./uninstall.sh adb    remove only the adb/ commands
set -euo pipefail
REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
APP_NAME="scripts"
# shellcheck source=lib/ui.sh
source "$REPO/lib/ui.sh"

BIN_DIR=${BIN_DIR:-$HOME/.local/bin}
prefix="$REPO/${1:+$1/}"

removed=0
for link in "$BIN_DIR"/*; do
  [[ -L $link ]] || continue
  target=$(readlink -f "$link" || true)
  [[ $target == "$prefix"* ]] || continue
  rm -f "$link"
  ok "Removed ${link##*/}"
  removed=$((removed + 1))
done
say "🧹 Removed $removed link(s). Settings the tools saved (like ~/.config/adbtools) are left alone."
