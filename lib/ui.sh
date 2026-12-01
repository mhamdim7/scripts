# shellcheck shell=bash
# Shared look & feel for every script in this repo: colors, messages, a spinner,
# desktop sounds and notifications. Source it near the top of a script:
#
#   source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../lib/ui.sh"
#
# Set APP_NAME before sourcing to name your notifications.
# Environment: NO_COLOR=1 for plain text, QUIET=1 for no sounds/notifications.
# shellcheck disable=SC2034  # variables here are used by the scripts that source this file

# ------------------------------------------------------------------ colors & messages
if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
  BOLD=$'\e[1m' DIM=$'\e[2m' RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m'
  BLUE=$'\e[34m' MAGENTA=$'\e[35m' CYAN=$'\e[36m' RESET=$'\e[0m'
else
  BOLD="" DIM="" RED="" GREEN="" YELLOW="" BLUE="" MAGENTA="" CYAN="" RESET=""
fi

say()   { printf '%s\n' "$*"; }
ok()    { printf '%s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
warn()  { printf '%s!%s %s\n' "$YELLOW" "$RESET" "$*" >&2; }
oops()  { printf '%s✘%s %s\n' "$RED" "$RESET" "$*" >&2; }
hint()  { printf '  %s%s%s\n' "$DIM" "$*" "$RESET"; }
die()   { spin_stop; oops "$*"; exit 1; }
title() { printf '\n%s%s%s %s%s%s\n\n' "$BOLD" "$1" "$RESET" "$DIM" "${2:-}" "$RESET"; }

# True when we can ask the user something on a terminal (NO_PROMPT=1 says never ask)
has_tty() { [[ -z ${NO_PROMPT:-} ]] && (exec </dev/tty) 2>/dev/null; }

# choose "Question?" item... → prints the number (1-based) of the item picked.
# The menu goes to stderr, so it works inside $(...). Needs a terminal.
choose() {
  local question=$1 i answer
  shift
  (($#)) || return 1
  printf '%s%s%s\n' "$BOLD" "$question" "$RESET" >&2
  for ((i = 1; i <= $#; i++)); do
    printf '  %s%d%s) %s\n' "$CYAN" "$i" "$RESET" "${!i}" >&2
  done
  read -r -p "Pick [1]: " answer </dev/tty || answer=""
  answer=${answer:-1}
  if ! [[ $answer =~ ^[0-9]+$ ]] || ((answer < 1 || answer > $#)); then
    return 1
  fi
  printf '%s\n' "$answer"
}

# ------------------------------------------------------------------ spinner
SPIN_PID=""
spin_start() { # message
  if [[ ! -t 1 ]]; then say "$1"; return; fi
  spin_stop
  local msg=$1 plain cols
  # One line only: a message wider than the terminal would wrap, and every frame of
  # the spinner would then print a new line. Cut it to fit (without its colors).
  cols=${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}
  # shellcheck disable=SC2001  # a ${var//...} pattern can't express "digits and ;" without extglob
  plain=$(sed 's/\x1b\[[0-9;]*m//g' <<<"$msg")
  if ((${#plain} > cols - 6)); then
    msg="${plain:0:cols-7}…"
  fi
  (
    local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) i=0
    while :; do
      printf '\r%s%s%s %s ' "$CYAN" "${frames[i % 10]}" "$RESET" "$msg"
      i=$((i + 1))
      sleep 0.1
    done
  ) &
  SPIN_PID=$!
  disown "$SPIN_PID" 2>/dev/null || true
}
spin_stop() {
  if [[ -n $SPIN_PID ]]; then
    kill "$SPIN_PID" 2>/dev/null || true
    SPIN_PID=""
    printf '\r\e[K'
  fi
}
trap spin_stop EXIT
trap 'spin_stop; printf "\n"; exit 130' INT

# ------------------------------------------------------------------ desktop bits
QUIET=${QUIET:-0}

sound() { # freedesktop sound name: camera-shutter, complete, dialog-error, ...
  ((QUIET)) && return 0
  if command -v canberra-gtk-play >/dev/null 2>&1; then
    canberra-gtk-play -i "$1" >/dev/null 2>&1 &
  elif command -v paplay >/dev/null 2>&1 && [[ -f /usr/share/sounds/freedesktop/stereo/$1.oga ]]; then
    paplay "/usr/share/sounds/freedesktop/stereo/$1.oga" >/dev/null 2>&1 &
  fi
  return 0
}

notify() { # summary body [icon-name-or-image-path]
  ((QUIET)) && return 0
  command -v notify-send >/dev/null 2>&1 || return 0
  notify-send -a "${APP_NAME:-scripts}" -i "${3:-dialog-information}" "$1" "${2:-}" >/dev/null 2>&1 || true
}

# ------------------------------------------------------------------ small utilities
rand_str() { # length [alphabet]  (no look-alike characters by default)
  local n=$1 chars=${2:-abcdefghijkmnpqrstuvwxyz23456789} out="" i
  for ((i = 0; i < n; i++)); do out+=${chars:SRANDOM % ${#chars}:1}; done
  printf '%s' "$out"
}

wifi_name() { # name of the Wi-Fi network this computer is on (empty if unknown)
  nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1 == "yes" { print $2; exit }'
}
