# adb tools

Three small commands for working with Android phones from the terminal. They use Android Studio's adb (`~/Android/Sdk/platform-tools/adb`) when it's there, so Studio, scrcpy and these tools share one adb server.

| Command | What it does |
|---|---|
| `adbsnap` | Screenshot of the phone → clipboard. Shutter sound and a notification with a thumbnail. |
| `adbpair` | Pair a phone for wireless debugging by scanning a QR code in the terminal. No Android Studio needed. |
| `adbconnect` | Find your paired phones on the Wi-Fi and connect. Also moves a USB phone to Wi-Fi. |

Every command has `--help`.

## Needs

- **adb**: from Android Studio's SDK (preferred) or your distro's `android-tools` package
- **wl-clipboard** (Wayland) or **xclip** (X11) for `adbsnap`'s clipboard
- **qrencode** for `adbpair`'s QR code (`adbpair --code` works without it)
- Optional: **scrcpy** for `-m`/`--mirror`, **avahi** (helps find phones), **NetworkManager** (`nmcli`, shows your Wi-Fi name), **libnotify** and **libcanberra** for notifications and sounds

On Fedora: `sudo dnf install wl-clipboard qrencode`

## adbsnap

```bash
adbsnap              # screenshot → clipboard (paste with Ctrl+V)
adbsnap -s           # also save to ~/Pictures/Screenshots
adbsnap -t 3         # 3-second countdown first
adbsnap -b           # burst: Enter = snap, q = quit
adbsnap -o shot.png  # also save to a file
```

## adbpair (once per phone)

```bash
adbpair              # shows a QR code: Phone → Developer options → Wireless debugging → Pair device with QR code
adbpair --code       # or pair with the 6-digit code
adbpair -m           # open scrcpy right after
```

The QR code needs `qrencode`:  `sudo dnf install qrencode`

## adbconnect

```bash
adbconnect           # find paired phones on this Wi-Fi and connect
adbconnect pixel     # connect to a remembered phone by (part of) its name
adbconnect -m        # connect and open scrcpy
adbconnect --usb     # phone on a cable → move it to Wi-Fi, then unplug
adbconnect --list    # remembered phones
adbconnect --off     # disconnect all Wi-Fi devices
```

## Files

- Commands: this folder, linked into `~/.local/bin` by `./install.sh adb` from the repo root.
- Remembered phones: `~/.config/adbtools/devices.tsv`
- Last screenshot: `~/.cache/adbtools/last.png`
- Set `QUIET=1` to silence sounds and notifications, or `NO_COLOR=1` for plain text.
