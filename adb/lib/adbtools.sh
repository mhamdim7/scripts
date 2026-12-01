# shellcheck shell=bash
# adb helpers for adbsnap, adbpair and adbconnect (on top of the repo-wide lib/ui.sh).
# shellcheck disable=SC2034  # variables here are used by the scripts that source this file

# shellcheck source=lib/ui.sh  # found via the repo root in .shellcheckrc
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/ui.sh"

ADBTOOLS_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/adbtools"
ADBTOOLS_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/adbtools"
KNOWN_DEVICES="$ADBTOOLS_CONFIG/devices.tsv" # serial, name, address, last seen

# ------------------------------------------------------------------ adb itself
# Prefer Android Studio's adb so Studio, scrcpy and these tools share one adb server.
if [[ -n ${ADB:-} ]]; then
  :
elif [[ -x ${ANDROID_HOME:-$HOME/Android/Sdk}/platform-tools/adb ]]; then
  ADB="${ANDROID_HOME:-$HOME/Android/Sdk}/platform-tools/adb"
elif command -v adb >/dev/null 2>&1; then
  ADB=$(command -v adb)
else
  printf 'adb not found. Install Android Studio (SDK platform-tools) or your distro'\''s android-tools package.\n' >&2
  exit 1
fi
export ADB # scrcpy reads $ADB too
# adb reads standard input: inside a `while read` loop it would swallow the loop's
# remaining lines (e.g. the second connected device). The tools never pipe into adb.
adb() { "$ADB" "$@" </dev/null; }

# ------------------------------------------------------------------ devices
# Connected devices, one per line: serial<TAB>model
list_devices() {
  adb devices -l 2>/dev/null | awk 'NR > 1 && $2 == "device" {
    model = ""
    for (i = 3; i <= NF; i++) if ($i ~ /^model:/) model = substr($i, 7)
    gsub(/_/, " ", model)
    print $1 "\t" model
  }'
}

is_wireless() { [[ $1 == *:* || $1 == *_adb-tls-connect* ]]; }

# adb connects paired phones over Wi-Fi by itself, as NAME._adb-tls-connect._tcp
is_auto_connected() { [[ $1 == *._adb-tls-connect* ]]; }

serialno_of() { # serial -> the phone's hardware serial number (same for every connection to it)
  adb -s "$1" shell getprop ro.serialno 2>/dev/null | tr -d '\r' || true
}

# If a phone is connected twice (adb's own Wi-Fi connection + an IP:PORT one),
# drop the IP:PORT copy and keep adb's, which survives port changes.
# DUPLICATE_OF[ip:port] = the connection it was a copy of.
declare -A DUPLICATE_OF=()
drop_duplicates() {
  local s sn
  local -a all
  local -A auto=()
  DUPLICATE_OF=()
  mapfile -t all < <(list_devices | cut -f1)
  for s in "${all[@]}"; do
    is_auto_connected "$s" || continue
    sn=$(serialno_of "$s")
    [[ -n $sn ]] && auto[$sn]=$s
  done
  ((${#auto[@]})) || return 0
  for s in "${all[@]}"; do
    [[ $s == *:* ]] || continue
    sn=$(serialno_of "$s")
    if [[ -n $sn && -n ${auto[$sn]:-} ]]; then
      adb disconnect "$s" >/dev/null 2>&1 || true
      DUPLICATE_OF[$s]=${auto[$sn]}
    fi
  done
}

# Sets SERIAL. Uses $1, then $ANDROID_SERIAL, then asks if several are connected.
# PICK_FILTER=usb limits the choice to phones plugged in by cable.
pick_device() {
  local want=${1:-${ANDROID_SERIAL:-}} n i choice row
  local -a rows=()
  if [[ -n $want ]]; then
    if ! list_devices | cut -f1 | grep -qxF -- "$want"; then
      die "$want isn't connected. Connected now: $(list_devices | cut -f1 | paste -sd ' ' || true)"
    fi
    SERIAL=$want
    return
  fi
  while IFS= read -r row; do
    if [[ ${PICK_FILTER:-} == usb ]]; then
      is_wireless "${row%%$'\t'*}" && continue
      [[ $row == emulator-* ]] && continue
    fi
    rows+=("$row")
  done < <(list_devices)
  n=${#rows[@]}
  if ((n > 1)); then
    # The same phone can show up twice (USB + Wi-Fi, or two Wi-Fi connections):
    # list each phone once, preferring adb's own Wi-Fi connection.
    local -A seen=()
    local -a unique=()
    local sn
    for row in "${rows[@]}"; do is_auto_connected "${row%%$'\t'*}" && unique+=("$row"); done
    for row in "${rows[@]}"; do is_auto_connected "${row%%$'\t'*}" || unique+=("$row"); done
    rows=()
    for row in "${unique[@]}"; do
      sn=$(serialno_of "${row%%$'\t'*}")
      if [[ -n $sn ]]; then
        [[ -n ${seen[$sn]:-} ]] && continue
        seen[$sn]=1
      fi
      rows+=("$row")
    done
    n=${#rows[@]}
  fi
  if ((n == 0)); then
    [[ ${PICK_FILTER:-} == usb ]] && die "No phone plugged in by USB. Connect it with the cable (USB debugging on) and try again."
    die "No device connected. Plug in your phone with USB debugging on, or run ${BOLD}adbconnect${RESET} / ${BOLD}adbpair${RESET}."
  elif ((n == 1)); then
    SERIAL=${rows[0]%%$'\t'*}
    return
  fi
  if ! has_tty; then
    die "Several devices are connected; choose one with -d SERIAL."
  fi
  say "${BOLD}Which device?${RESET}"
  for ((i = 0; i < n; i++)); do
    local serial=${rows[i]%%$'\t'*} model=${rows[i]#*$'\t'} icon="🔌"
    is_wireless "$serial" && icon="📶"
    [[ $serial == emulator-* ]] && icon="🖥️"
    printf '  %s%d%s) %s %s %s(%s)%s\n' "$CYAN" $((i + 1)) "$RESET" "$icon" "${model:-unknown}" "$DIM" "$serial" "$RESET"
  done
  read -r -p "Pick [1]: " choice </dev/tty || choice=""
  choice=${choice:-1}
  if ! [[ $choice =~ ^[0-9]+$ ]] || ((choice < 1 || choice > n)); then
    die "No device number $choice."
  fi
  SERIAL=${rows[choice - 1]%%$'\t'*}
}

# Fills, for device $1:
#   DEV_NAME        what to call it: the phone's own name ("Alex's Pixel") or else its model
#   DEV_MODEL_NAME  maker + model ("Google Pixel 9")
#   DEV_LABEL       both, for the remembered list ("Alex's Pixel (Google Pixel 9)")
#   DEV_ANDROID DEV_SERIALNO DEV_BATTERY DEV_CHARGING
device_info() {
  local line friendly
  # shellcheck disable=SC2016  # expanded on the phone, not here
  line=$(adb -s "$1" shell 'printf "%s|%s|%s|%s|%s|%s|%s\n" "$(getprop ro.product.manufacturer)" "$(getprop ro.product.model)" "$(getprop ro.build.version.release)" "$(getprop ro.serialno)" "$(dumpsys battery 2>/dev/null | grep -m1 " level:" | tr -dc 0-9)" "$(dumpsys battery 2>/dev/null | grep -m1 " status:" | tr -dc 0-9)" "$(settings get global device_name 2>/dev/null)"' 2>/dev/null | tr -d '\r' | tail -n1 || true)
  IFS='|' read -r DEV_MAKER DEV_MODEL DEV_ANDROID DEV_SERIALNO DEV_BATTERY DEV_CHARGING friendly <<<"$line"
  local raw_model=$DEV_MODEL
  DEV_MAKER=${DEV_MAKER^}
  DEV_MODEL=${DEV_MODEL//_/ }
  DEV_MODEL_NAME="$DEV_MAKER $DEV_MODEL"
  [[ ${DEV_MODEL,,} == "${DEV_MAKER,,}"* ]] && DEV_MODEL_NAME=$DEV_MODEL
  [[ -n ${DEV_MODEL_NAME// /} ]] || DEV_MODEL_NAME="Android device"
  # The name set on the phone (Settings → About phone), unless it's unset or just the model
  if [[ -n $friendly && $friendly != null && $friendly != "$raw_model" && $friendly != "$DEV_MODEL" ]]; then
    DEV_NAME=$friendly
    DEV_LABEL="$friendly ($DEV_MODEL_NAME)"
  else
    DEV_NAME=$DEV_MODEL_NAME
    DEV_LABEL=$DEV_MODEL_NAME
  fi
}

battery_bar() { # level charging-status
  local level=${1:-0} status=${2:-0} filled color bar="" i
  [[ $level =~ ^[0-9]+$ ]] || { printf '?'; return; }
  filled=$(((level + 5) / 10))
  if ((level > 50)); then color=$GREEN; elif ((level > 20)); then color=$YELLOW; else color=$RED; fi
  for ((i = 0; i < 10; i++)); do
    if ((i < filled)); then bar+="▰"; else bar+="▱"; fi
  done
  printf '%s%s%s %d%%' "$color" "$bar" "$RESET" "$level"
  case $status in 2) printf ' ⚡ charging' ;; 5) printf ' ✨ full' ;; esac
}

device_card() { # serial [ip:port]
  device_info "$1"
  local link="🔌 USB" model="" where=${2:-$1}
  is_auto_connected "$where" && where="auto-connected by adb"
  is_wireless "$1" && link="📶 Wi-Fi  ${DIM}${where}${RESET}"
  [[ $1 == emulator-* ]] && link="🖥️  Emulator"
  [[ $DEV_NAME != "$DEV_MODEL_NAME" ]] && model="$DEV_MODEL_NAME · "
  printf '\n  📱  %s%s%s %s· %sAndroid %s%s\n' "$BOLD" "$DEV_NAME" "$RESET" "$DIM" "$model" "${DEV_ANDROID:-?}" "$RESET"
  printf '  🔋  %s\n' "$(battery_bar "$DEV_BATTERY" "$DEV_CHARGING")"
  printf '  %s\n\n' "$link"
}

# Remember a phone for adbconnect: save_device serialno name address
save_device() {
  [[ -n $1 ]] || return 0
  mkdir -p "$ADBTOOLS_CONFIG"
  touch "$KNOWN_DEVICES"
  local tmp
  tmp=$(mktemp)
  awk -F'\t' -v s="$1" '$1 != s' "$KNOWN_DEVICES" >"$tmp"
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$(date '+%Y-%m-%d %H:%M')" >>"$tmp"
  mv "$tmp" "$KNOWN_DEVICES"
}

launch_mirror() { # serial
  if ! command -v scrcpy >/dev/null 2>&1; then
    warn "scrcpy isn't installed, so no mirror."
    return 0
  fi
  setsid -f scrcpy -s "$1" --window-title "$DEV_NAME" >/dev/null 2>&1 </dev/null
  ok "Mirroring $DEV_NAME with scrcpy 🪞"
}

# ------------------------------------------------------------------ Wi-Fi discovery (mDNS)
# Services of a type (_adb-tls-pairing or _adb-tls-connect), one per line: name<TAB>host:port
mdns_find() {
  local type=$1
  {
    adb mdns services 2>/dev/null | awk -v t="$type" 'index($2, t) == 1 { print $1 "\t" $3 }'
    if command -v avahi-browse >/dev/null 2>&1; then
      timeout 4 avahi-browse -rpt "${type}._tcp" 2>/dev/null |
        awk -F';' '$1 == "=" && $3 == "IPv4" { print $4 "\t" $8 ":" $9 }'
    fi
  } | awk -F'\t' '!seen[$1]++'
}
