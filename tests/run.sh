#!/usr/bin/env bash
# Lint and test everything. No phone needed: tests/mocks/adb pretends to be one.
#   tests/run.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)
MOCKS="$ROOT/tests/mocks"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

PASS=0 FAIL=0
OUT="" STATUS=0
run() { OUT=$("$@" 2>&1); STATUS=$?; }
expect() { # name want-status [text the output must contain]...
  local name=$1 want=$2 good=1 needle
  shift 2
  [[ $STATUS == "$want" ]] || good=0
  for needle in "$@"; do [[ $OUT == *"$needle"* ]] || good=0; done
  if ((good)); then
    PASS=$((PASS + 1)); printf '  \e[32m✔\e[0m %s\n' "$name"
  else
    FAIL=$((FAIL + 1)); printf '  \e[31m✘ %s\e[0m (exit %s, wanted %s)\n' "$name" "$STATUS" "$want"
    printf '%s\n' "$OUT" | sed 's/^/      │ /'
  fi
}
check() { # name command...   (passes when the command succeeds)
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then STATUS=0; else STATUS=1; fi
  OUT="(check: $*)"
  expect "$name" 0
}
refute() { # name command...  (passes when the command fails)
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then STATUS=1; else STATUS=0; fi
  OUT="(should have failed: $*)"
  expect "$name" 0
}

# ---------------------------------------------------------------- lint
printf '\nShellCheck\n'
mapfile -t files < <(
  find "$ROOT" -path "$ROOT/.git" -prune -o -type f \( -name '*.sh' -o -perm -u+x \) -print |
    while read -r f; do head -c 64 "$f" | grep -q 'bash' && echo "$f"; done
)
if command -v shellcheck >/dev/null 2>&1; then
  run shellcheck "${files[@]}" # settings come from .shellcheckrc
  expect "${#files[@]} files are clean" 0
elif [[ -n ${REQUIRE_SHELLCHECK:-} ]]; then
  STATUS=1 OUT="shellcheck is not installed"; expect "shellcheck available" 0
else
  printf '  - skipped (shellcheck not installed)\n'
fi

# ---------------------------------------------------------------- test environment
export XDG_CONFIG_HOME="$TMP/config" XDG_CACHE_HOME="$TMP/cache" MOCK_STATE="$TMP/phone"
export ADB="$MOCKS/adb" PATH="$MOCKS:$PATH" QUIET=1 NO_COLOR=1 NO_PROMPT=1 WAYLAND_DISPLAY="" DISPLAY=""
unset ANDROID_SERIAL MOCK_USB
# A 1×1 PNG stands in for the phone's screen
export MOCK_PNG="$TMP/screen.png"
base64 -d >"$MOCK_PNG" <<<'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='
KNOWN="$XDG_CONFIG_HOME/adbtools/devices.tsv"
A="$ROOT/adb"

# ---------------------------------------------------------------- adbsnap
printf '\nadbsnap\n'
run "$A/adbsnap"
expect "no device → clear error" 1 "No device connected"
export MOCK_USB=1
run "$A/adbsnap" -o "$TMP/shot.png"
expect "screenshot over USB" 0 "Snap!" "Test Phone" "1×1"
check "warning before the image is cut off (file is the exact PNG)" cmp "$TMP/shot.png" "$MOCK_PNG"
run "$A/adbsnap" -d NOPE
expect "unknown device → clear error" 1 "isn't connected"
unset MOCK_USB

# ---------------------------------------------------------------- adbpair
printf '\nadbpair\n'
run "$A/adbpair" -t 15
expect "QR code → pair → connect" 0 "WIFI:T:ADB;S:adbpair-" "Phone found at 192.0.2.50:37001" "Paired" "Test Phone · Google Pixel 9 · Android 15" "76%"
check "phone is remembered with name and model" grep -q $'\tTest Phone (Google Pixel 9)\t192.0.2.50:41234\t' "$KNOWN"
run "$A/adbpair" 192.0.2.50:37002 000000
expect "wrong pairing code → clear error" 1 "Pairing failed"

# ---------------------------------------------------------------- adbconnect
printf '\nadbconnect\n'
run "$A/adbconnect" --list
expect "--list shows the phone as connected" 0 "Test Phone (Google Pixel 9)" "connected"
run "$A/adbconnect" --off
expect "--off disconnects Wi-Fi devices" 0 "Disconnected 192.0.2.50:41234"
run "$A/adbconnect" -t 3
expect "scan finds and connects the phone" 0 "Found 1 phone(s) on TestNet" "Connected to 192.0.2.50:41234"
run "$A/adbconnect" "test phone"
expect "connect by the phone's own name" 0 "Connected to 192.0.2.50:41234"
run "$A/adbconnect" "pixel 9"
expect "connect by model" 0 "Connected to 192.0.2.50:41234"
run "$A/adbconnect" nokia
expect "unknown name → clear error" 1 "No remembered phone matches"
run "$A/adbconnect" --forget test
expect "--forget removes it" 0 "Forgot 1 phone(s)"
run "$A/adbconnect" --list
expect "list is empty afterwards" 0 "No remembered phones yet"

# ---------------------------------------------------------------- adb's own auto-connect
# Real adb connects a paired phone by itself (NAME._adb-tls-connect._tcp). The tools
# must reuse that connection and never leave the same phone connected twice.
printf '\nauto-connect (same phone must never be connected twice)\n'
export MOCK_STATE="$TMP/phone2" XDG_CONFIG_HOME="$TMP/config2" MOCK_AUTOCONNECT=1
KNOWN="$XDG_CONFIG_HOME/adbtools/devices.tsv"
AUTO=adb-TEST123-AbCdEf._adb-tls-connect._tcp
wifi_count() { "$MOCKS/adb" devices | awk 'NR > 1 && ($1 ~ /:/ || $1 ~ /_adb-tls-connect/)' | wc -l; }

run "$A/adbpair" -t 15
expect "pairing works when adb connects by itself" 0 "Paired" "Wi-Fi  192.0.2.50:41234"
check "…and the phone is connected once, through adb's own connection" \
  test "$("$MOCKS/adb" devices | awk 'NR > 1 { print $1 }')" = "$AUTO"
check "…remembered with its IP:PORT" grep -q $'\t192.0.2.50:41234\t' "$KNOWN"
run "$A/adbconnect" -t 3
expect "adbconnect reuses adb's connection" 0 "Connected to 192.0.2.50:41234"
check "…still connected once" test "$(wifi_count)" -eq 1
echo "192.0.2.50:41234" >>"$MOCK_STATE/connected" # the duplicate older versions left behind
run "$A/adbconnect" -t 3
expect "an existing duplicate is cleaned up" 0 "extra connection was dropped"
check "…leaving only adb's own connection" test "$("$MOCKS/adb" devices | awk 'NR > 1 { print $1 }')" = "$AUTO"
run "$A/adbconnect" --list
expect "--list sees the auto-connected phone as connected" 0 "connected"
echo "192.0.2.50:41234" >>"$MOCK_STATE/connected"
run "$A/adbsnap" -o "$TMP/shot2.png"
expect "adbsnap treats both connections as one phone (no 'which device?')" 0 "Snap!"
unset MOCK_AUTOCONNECT

# ---------------------------------------------------------------- adbmirror
# Screen: 1920×1080 at 100% (tests/mocks/gdctl). Starting sizes are fitted to it:
# portrait 472×840, square 728×728, landscape 1496×840, at 160 dpi.
printf '\nadbmirror\n'
export MOCK_STATE="$TMP/phone3" XDG_CONFIG_HOME="$TMP/config3" MOCK_USB=1 ADBMIRROR_CHECK_SECONDS=1
unset MOCK_AUTOCONNECT
ARGS="$MOCK_STATE/scrcpy.args"
has_arg() { grep -qxF -- "$1" "$ARGS"; }

run "$A/adbmirror"
expect "mirrors the app that's open on the phone" 0 "Notes from Test Phone" "472×840 portrait" "160 dpi"
check "…on its own virtual screen, sized to fit the desktop" has_arg "--new-display=472x840/160"
check "…starting that app" has_arg "--start-app=com.example.notes"
check "…resizing live with the window" has_arg "--flex-display"
check "…giving the app back to the phone on close" has_arg "--no-vd-destroy-content"
check "…phone screen dark" has_arg "--turn-screen-off"
check "…phone kept awake (longer screen timeout while mirroring)" has_arg "--screen-off-timeout=3600"
check "…and while charging" has_arg "--stay-awake"
MOCK_ROTATION=1 run "$A/adbmirror"
expect "landscape when the app is showing landscape" 0 "1496×840 landscape"
run "$A/adbmirror" maps -q
expect "opens an app by name, square" 0 "Maps from Test Phone" "728×728 square"
check "…starting Maps" has_arg "--start-app=com.example.maps"
run "$A/adbmirror" maps
expect "remembers the shape picked for that app" 0 "728×728 square"
run "$A/adbmirror" maps -p
expect "-p goes back to phone-shaped" 0 "472×840 portrait"
run "$A/adbmirror" music studio
expect "names with spaces work without quotes" 0 "Music Studio"
run "$A/adbmirror" music
expect "several matches + no terminal → takes the best one" 0 "Music Player"
run "$A/adbmirror" com.example.studio
expect "exact package name works" 0 "Music Studio"
run "$A/adbmirror" whatsapp
expect "unknown app → clear error" 1 "No app on Test Phone matches"
MOCK_NEW_APP=1 run "$A/adbmirror" camera
expect "a newly installed app is found (app list re-read)" 0 "Camera from Test Phone"
MOCK_FRONT=com.example.launcher run "$A/adbmirror"
expect "home screen → suggests recent apps" 1 "No app is open" "Recent ones: Maps, Notes"
run "$A/adbmirror" notes -c
expect "-c: just the app" 0 "Just the app, no bars"
check "…no Android bars on the virtual screen" has_arg "--no-vd-system-decorations"
run "$A/adbmirror" notes -- --no-audio --always-on-top
expect "options after -- go to scrcpy" 0 "Notes from Test Phone"
check "…--no-audio" has_arg "--no-audio"
check "…--always-on-top" has_arg "--always-on-top"
MOCK_SCALE=2.0 WAYLAND_DISPLAY=wayland-test run "$A/adbmirror" notes
expect "200% desktop: 320 dpi, so text matches the desktop" 0 "320 dpi"
check "…on the virtual screen, widened to 380 dp" has_arg "--new-display=760x840/320"
check "…with real pixels (SDL 1:1 on Wayland)" grep -qx "SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY=1" "$MOCK_STATE/scrcpy.env"
ADBMIRROR_DPI=400 run "$A/adbmirror" notes
expect "ADBMIRROR_DPI picks another density" 0 "400 dpi"
check "…and keeps the window at least 380 dp wide" has_arg "--new-display=952x840/400"
MOCK_LOCKED=1 ADBMIRROR_UNLOCK_SECONDS=2 run "$A/adbmirror" notes
expect "locked phone → asks to unlock it first" 1 "Unlock Test Phone once" "still locked"
MOCK_SCRCPY_FAIL=1 run "$A/adbmirror" notes
expect "scrcpy start error is shown" 1 "scrcpy stopped right away" "Could not start app"
MOCK_SECURE=com.example.bank run "$A/adbmirror" bank
expect "an app that blocks capture (FLAG_SECURE) gets an explanation" 0 "Bank protects its screen" "black"
MOCK_SECURE=com.example.bank run "$A/adbmirror" notes
refute "…normal apps don't" grep -q "protects its screen" <<<"$OUT"

run "$A/adbmirror" --desktop
expect "--desktop opens the phone's desktop, wide" 0 "Desktop of Test Phone" "1496×840 landscape" "screen is dark"
refute "…with no app started" grep -q -- "--start-app" "$ARGS"
check "…phone screen dark" has_arg "--turn-screen-off"
run "$A/adbmirror" --desktop -q
expect "--desktop -q: square" 0 "728×728 square"
run "$A/adbmirror" --desktop
expect "…the desktop remembers its own shape" 0 "728×728 square"
run "$A/adbmirror" --desktop -c
expect "--desktop -c → clear error" 1 "can't be clean"

MOCK_SCALE=2.0 WAYLAND_DISPLAY=wayland-test run "$A/adbmirror" --screen
expect "--screen mirrors the whole phone, as it is" 0 "Mirroring the whole screen"
check "…scaled like any other window on a 200% desktop (no real-pixel mode)" grep -qx "SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY=" "$MOCK_STATE/scrcpy.env"
refute "…no virtual screen" grep -q -- "--new-display" "$ARGS"
refute "…phone screen stays on" has_arg "--turn-screen-off"
MOCK_SECURE=com.example.notes run "$A/adbmirror" --screen
expect "…warns about apps that block capture" 0 "Notes protects its screen"
run "$A/adbmirror" --size 800x1400
expect "removed options give a clear error" 1 "Unknown option: --size"

# The timer: after the phone itself is used and left alone, darken it again
printf '\nadbmirror: phone goes dark again after use\n'
export MOCK_STATE="$TMP/phone4" XDG_CONFIG_HOME="$TMP/config4" ADBMIRROR_IDLE_SECONDS=1
HELPER="$MOCK_STATE/helper.args"
wait_for() { # condition seconds
  local i
  for ((i = 0; i < $2 * 5; i++)); do eval "$1" && return 0; sleep 0.2; done
  return 1
}
MOCK_TOUCH=touch MOCK_SCRCPY_RUN=7 run "$A/adbmirror" notes
expect "the message explains it" 0 "goes dark again by itself"
# shellcheck disable=SC2016  # the condition is evaluated later, on each try
check "phone touched, then left alone → dark again" wait_for '[[ -s $HELPER ]]' 8
check "…through an invisible scrcpy connection (--turn-screen-off)" grep -qx -- "--turn-screen-off" "$HELPER"
# shellcheck disable=SC2016
check "…which ends when the window closes" wait_for '! kill -0 "$(cat "$MOCK_STATE/helper.pid")" 2>/dev/null' 12
rm -f "$HELPER"
MOCK_TOUCH=sensor MOCK_SCRCPY_RUN=5 run "$A/adbmirror" notes
# shellcheck disable=SC2016
refute "a sensor event alone doesn't count as using the phone" wait_for '[[ -s $HELPER ]]' 5
unset MOCK_USB ADBMIRROR_IDLE_SECONDS

# ---------------------------------------------------------------- dexdisplay
printf '\ndexdisplay\n'
D="$ROOT/dex"
export MOCK_STATE="$TMP/dex" DEXDISPLAY_HELPER="$MOCKS/dex-helper" DEXDISPLAY_PLAYER="$MOCKS/dex-player"
mkdir -p "$MOCK_STATE"
NMLOG="$MOCK_STATE/nmcli.log"

run "$D/dexdisplay" --help
expect "--help explains it" 0 "your laptop as a Wireless DeX display" "Quick settings"
run "$D/dexdisplay" --check
expect "--check: everything there" 0 "Everything dexdisplay needs is here"
MOCK_P2P_STATE=none run "$D/dexdisplay" --check
expect "no Wi-Fi Direct → clear error" 1 "can't do Wi-Fi Direct"
MOCK_P2P_STATE=unavailable run "$D/dexdisplay" --check
expect "stuck Wi-Fi Direct device → turn Wi-Fi off and on" 1 "is unavailable" "Turn Wi-Fi off and on"
MOCK_PLAYER_MISSING="GStreamer element gtk4paintablesink" run "$D/dexdisplay" --check
expect "missing window parts are listed, with the Fedora packages" 1 "gtk4paintablesink" "sudo dnf install"
run "$D/dexdisplay" --size 2
expect "unknown option → clear error" 1 "Unknown option: --size"

run timeout 30 "$D/dexdisplay" -n "Test Laptop"
expect "a phone connects, DeX shows, the window is closed → done" 0 \
  "Ready" "Test Laptop" "Connecting to Test Phone" "Test Phone is showing DeX" "Window closed"
check "…NetworkManager connects to that phone as a Wi-Fi Display" grep -qF \
  "connection add type wifi-p2p con-name dexdisplay save no autoconnect no wifi-p2p.peer 02:00:00:00:00:01 wifi-p2p.wfd-ies 00:00:06:00:11:1c:44:01:2c" "$NMLOG"
check "…and brings the link up" grep -qx "connection up dexdisplay" "$NMLOG"
check "…the window gets the phone's address" grep -qx "192.0.2.1" "$MOCK_STATE/player.args"
check "…and is titled with the phone's name" grep -qx "Test Phone · DeX" "$MOCK_STATE/player.args"
check "…the link is dropped at the end" test "$(tail -1 "$NMLOG")" = "connection delete dexdisplay"
rm -f "$NMLOG" "$MOCK_STATE/player.args"
MOCK_PLAYER_END="the phone ended the session" MOCK_HELPER_END=error run timeout 30 "$D/dexdisplay"
expect "the phone ends DeX → it keeps waiting; a helper error is shown and ends it" 1 \
  "DeX ended (the phone ended the session)" "test error" "helper stopped"

printf '\nwfd-advertise (the root part, against a pretend wpa_supplicant)\n'
export MOCK_STATE="$TMP/wfd" MOCK_SIGNALS="$TMP/signals"
mkdir -p "$MOCK_STATE"
GDLOG="$MOCK_STATE/gdbus.log"
SIG="/fi/w1/wpa_supplicant1/Interfaces/4: fi.w1.wpa_supplicant1.Interface.P2PDevice"
{
  echo "$SIG.GONegotiationRequest (objectpath '/fi/w1/wpa_supplicant1/Interfaces/4/Peers/020000000042', uint16 4, byte 0x0d)"
  echo "$SIG.GroupStarted ({'interface_object': <objectpath '/fi/w1/wpa_supplicant1/Interfaces/5'>, 'role': <'client'>, 'persistent': <true>, 'IpAddr': <[byte 0xc0, 0xa8, 0x31, 0xc8]>, 'IpAddrMask': <[byte 0xff, 0xff, 0xff, 0x00]>, 'IpAddrGo': <[byte 0xc0, 0xa8, 0x31, 0x01]>},)"
  echo "$SIG.GroupFinished ({'interface_object': <objectpath '/fi/w1/wpa_supplicant1/Interfaces/5'>, 'role': <'client'>},)"
} >"$MOCK_SIGNALS"
sleep 4 &
run timeout 30 "$D/lib/wfd-advertise" --owner $! --name "Test Laptop"
expect "advertises, reports the phone, the link and its end" 0 "READY Test Laptop" \
  "REQUEST 02:00:00:00:00:42 Test's Phone" "CONNECTED p2p-wlan0-0 client 192.168.49.200 192.168.49.1" "DISCONNECTED"
check "…shows up as a Wi-Fi Display (display info set)" grep -qF \
  "WFDIEs <[byte 0x00, 0x00, 0x06, 0x00, 0x11, 0x1c, 0x44, 0x01, 0x2c]>" "$GDLOG"
check "…under the chosen name, as a monitor" grep -qF "'DeviceName': <'Test Laptop'>, 'PrimaryDeviceType'" "$GDLOG"
check "…offers push-button pairing like a TV" grep -qF "ConfigMethods <'display push_button keypad p2ps'>" "$GDLOG"
check "…makes phones forget old groups (fresh connections)" grep -qF "RemoveAllPersistentGroups" "$GDLOG"
check "…stops by itself when dexdisplay is gone, and undoes everything" grep -qF "WFDIEs <@ay []>" "$GDLOG"
refute "…never disconnects the normal Wi-Fi" grep -qF "P2PDevice.Disconnect" "$GDLOG"
echo "$SIG.InvitationReceived ({'sa': <[byte 0x02, 0x00, 0x00, 0x00, 0x00, 0x42]>, 'op_freq': <5745>},)" >"$MOCK_SIGNALS"
sleep 2 &
run timeout 30 "$D/lib/wfd-advertise" --owner $! --name "Test Laptop"
expect "a phone re-inviting into an old group is reported too" 0 "REQUEST 02:00:00:00:00:42 Test's Phone"
MOCK_GDBUS_DOWN=1 run timeout 30 "$D/lib/wfd-advertise" --owner $$
expect "no wpa_supplicant (or not root) → clear error" 1 "ERROR wpa_supplicant didn't answer"
unset MOCK_SIGNALS DEXDISPLAY_HELPER DEXDISPLAY_PLAYER

printf '\nwfd-player.py (the DeX window: handshake and input, no phone needed)\n'
run python3 -I "$ROOT/tests/dex_player_test.py"
expect "RTSP handshake with a pretend phone, and input packets" 0 "OK"

# ---------------------------------------------------------------- install / uninstall
printf '\ninstall.sh / uninstall.sh\n'
export BIN_DIR="$TMP/bin"
# Count the commands the way install.sh finds them, so adding one needs no test change
COMMANDS=0
for dir in "$ROOT"/*/; do
  case $(basename "$dir") in lib|tests|docs) continue ;; esac
  for f in "$dir"*; do [[ -f $f && -x $f ]] && COMMANDS=$((COMMANDS + 1)); done
done
run "$ROOT/install.sh"
expect "links every command ($COMMANDS)" 0 "Linked $COMMANDS command(s)"
check "adbsnap link points into the repo" test "$(readlink -f "$BIN_DIR/adbsnap")" = "$A/adbsnap"
run "$ROOT/uninstall.sh"
expect "removes the links again" 0 "Removed $COMMANDS link(s)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
