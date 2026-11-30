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
export ADB="$MOCKS/adb" PATH="$MOCKS:$PATH" QUIET=1 NO_COLOR=1 WAYLAND_DISPLAY="" DISPLAY=""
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

# ---------------------------------------------------------------- install / uninstall
printf '\ninstall.sh / uninstall.sh\n'
export BIN_DIR="$TMP/bin"
run "$ROOT/install.sh"
expect "links every command" 0 "Linked 3 command(s)"
check "adbsnap link points into the repo" test "$(readlink -f "$BIN_DIR/adbsnap")" = "$A/adbsnap"
run "$ROOT/uninstall.sh"
expect "removes the links again" 0 "Removed 3 link(s)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
