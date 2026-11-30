# adb tools

Small commands for working with Android phones from the terminal. They use Android Studio's adb (`~/Android/Sdk/platform-tools/adb`) when it's there, so Studio, scrcpy and these tools share one adb server.

| Command | What it does |
|---|---|
| `adbsnap` | Screenshot of the phone → clipboard. Shutter sound and a notification with a thumbnail. |
| `adbpair` | Pair a phone for wireless debugging by scanning a QR code in the terminal. No Android Studio needed. |
| `adbconnect` | Find your paired phones on the Wi-Fi and connect. Also moves a USB phone to Wi-Fi. |
| `adbmirror` | One app in its own resizable window. The app re-lays itself out as you resize it. |

Every command has `--help`.

## Needs

- **adb**: from Android Studio's SDK (preferred) or your distro's `android-tools` package
- **wl-clipboard** (Wayland) or **xclip** (X11) for `adbsnap`'s clipboard
- **qrencode** for `adbpair`'s QR code (`adbpair --code` works without it)
- **scrcpy** 3 or newer for `adbmirror` (5 or newer for live resizing) and `-m`/`--mirror`
- Optional: **avahi** (helps find phones), **NetworkManager** (`nmcli`, shows your Wi-Fi name), **libnotify** and **libcanberra** for notifications and sounds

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

## adbmirror

```bash
adbmirror            # the app that's open on your phone right now, in its own window
adbmirror spotify    # an app by name (part of the name is enough)
adbmirror --pick     # choose from your recent apps
adbmirror maps -q    # start square: many apps switch to their roomier tablet layout
adbmirror -l         # start wide (videos, games)
adbmirror --screen   # the whole phone screen instead
adbmirror --apps     # list the phone's apps
```

How it works: scrcpy creates a separate virtual screen on the phone and starts the app there, so only that app is mirrored. The virtual screen resizes with the window, so any size works and the app adapts as you drag. Close the window and the app goes back to the phone's own screen (`--kill` closes it instead).

- **Starting shape:** portrait, or landscape if the app is currently showing landscape. If you pick `-q`/`-p`/`-l` for an app, adbmirror remembers it.
- **Text size:** the app's density follows your desktop's scale (320 dpi at 200%), so the app's text looks the same size as everything else. Change it with `--dpi`.
- **HiDPI:** on a scaled Wayland desktop, scrcpy runs in real pixels (`SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY=1`), so the app stays sharp.
- More: `-t` always on top, `-o` phone screen off, `--fixed` no live resizing, `--no-audio`, and anything after `--` goes to scrcpy.

## Files

- Commands: this folder, linked into `~/.local/bin` by `./install.sh adb` from the repo root.
- Remembered phones: `~/.config/adbtools/devices.tsv`
- Shapes picked per app: `~/.config/adbtools/app-shapes.tsv`
- App names per phone (refreshed daily, or with `adbmirror --refresh`): `~/.cache/adbtools/apps-*.tsv`
- Last screenshot: `~/.cache/adbtools/last.png`
- Set `QUIET=1` to silence sounds and notifications, or `NO_COLOR=1` for plain text.
