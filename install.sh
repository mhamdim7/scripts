#!/usr/bin/env bash
# Link the commands in this repo into ~/.local/bin so they work from anywhere.
#
#   ./install.sh          link every command
#   ./install.sh adb      link only the commands in adb/
#
# A command is any executable file directly inside a topic folder (adb/adbsnap, ...).
# Links point back into this folder, so a `git pull` updates the commands too.
set -euo pipefail
REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
APP_NAME="scripts"
# shellcheck source=lib/ui.sh
source "$REPO/lib/ui.sh"

BIN_DIR=${BIN_DIR:-$HOME/.local/bin}

case ${1:-} in
  -h|--help)
    sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

topics=("$@")
if ((${#topics[@]} == 0)); then
  for dir in "$REPO"/*/; do
    dir=${dir%/}
    case ${dir##*/} in lib|tests|docs) continue ;; esac
    topics+=("${dir##*/}")
  done
fi

mkdir -p "$BIN_DIR"
linked=0
for topic in "${topics[@]}"; do
  [[ -d $REPO/$topic ]] || die "No topic folder called \"$topic\" in $REPO"
  for cmd in "$REPO/$topic"/*; do
    [[ -f $cmd && -x $cmd ]] || continue
    name=${cmd##*/}
    link="$BIN_DIR/$name"
    if [[ -e $link && ! -L $link ]]; then
      warn "Skipped $name: $link already exists and isn't a link."
      continue
    fi
    ln -sfn "$cmd" "$link"
    ok "$name  ${DIM}($topic)${RESET}"
    linked=$((linked + 1))
  done
done

say ""
say "🔗 Linked $linked command(s) into $BIN_DIR"
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) warn "$BIN_DIR isn't on your PATH yet. Add this to ~/.bashrc:  export PATH=\"$BIN_DIR:\$PATH\"" ;;
esac
