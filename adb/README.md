# adb tools

Small commands for working with Android phones from the terminal. They use Android Studio's adb (`~/Android/Sdk/platform-tools/adb`) when it's there, so Studio, scrcpy and these tools share one adb server.

| Command | What it does |
|---|---|
| `adbsnap` | Screenshot of the phone → clipboard. Shutter sound and a notification with a thumbnail. |
| `adbpair` | Pair a phone for wireless debugging by scanning a QR code in the terminal. No Android Studio needed. |
| `adbconnect` | Find your paired phones on the Wi-Fi and connect. Also moves a USB phone to Wi-Fi. |
| `adbmirror` | One app in its own resizable window. The app re-lays itself out as you resize it. |
| `adbemu` | Open an Android emulator in its own window, without Android Studio. Moves one out of Studio's Running Devices panel, apps still open. |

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
adbmirror              # the app that's open on your phone (or pick a recent one)
adbmirror spotify      # an app by name (part of the name is enough)
adbmirror --desktop    # your phone's desktop (Samsung DeX style)
adbmirror --screen     # the whole phone screen, as it is

adbmirror maps -q      # start square (-l wide, -p phone-shaped); remembered per app
adbmirror spotify -c   # clean: just the app, no status bar or taskbar
adbmirror notes -- --no-audio --always-on-top   # anything after -- goes to scrcpy
```

| | In the window | When you leave the app |
|---|---|---|
| `adbmirror NAME` | the app with Android's bars (status bar and nav, or a taskbar when the window is big) | the phone's desktop appears |
| `adbmirror NAME -c` | only the app, like a normal laptop app (right-click = Back) | the window goes empty |
| `adbmirror --desktop` | the phone's desktop: open several apps from its taskbar, each in its own window | — |

**How it works:** scrcpy creates a separate virtual screen on the phone and starts the app there, so only that app is mirrored. The virtual screen resizes with the window (`--flex-display`), so any size works and the app adapts as you drag. Closing the window gives the app back to the phone's own screen.

**Phone dark, mirror alive:** while an app or the desktop is mirrored, the phone's own screen goes dark but the phone stays awake. Its screen timeout is lengthened while the window is open and restored when you close it.
- **Locked phone:** adbmirror wakes it and asks you to unlock it once. A locked phone falls asleep after the lock screen's short timeout, which would freeze the window.
- **Using the phone meanwhile:** go ahead. Once you put it down, it goes dark again after its usual screen timeout. adbmirror watches the phone's own touchscreen and buttons; clicks in the window don't count. Locking it with the power button freezes the window until then; if that keeps happening, unlock the phone once.

**Good to know:**
- **Starting shape:** phone-shaped, wide if the app is currently showing landscape, wide for the desktop, or your pick (`-q` `-l` `-p`, remembered).
- **Text size:** the density is 160 × your desktop's scale (320 at 200%), so 1 Android dp = 1 desktop unit, the same match Chromebooks use. On scaled Wayland desktops scrcpy runs in real pixels (`SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY=1`), so the app stays sharp. Want it bigger or smaller? `ADBMIRROR_DPI=400 adbmirror --desktop` (higher = bigger). Phone-shaped windows always stay at least 380 dp wide.
- **Tablet or desktop layouts:** Android picks layouts by the screen's width in dp (pixels ÷ dpi × 160). A big window is many dp wide, so apps use their tablet or desktop layouts, the same effect as `adb shell wm density` on the phone.
- **Black window?** Apps that protect their screen (FLAG_SECURE: streaming, banking, DRM video) are shown black by Android in every mirror; adbmirror tells you when that's the case.
- **Security:** a paired computer can use the phone's apps through these windows without the PIN, the same full access any adb-paired computer has. Pair only your own computers, and keep them locked.

## adbemu

```bash
adbemu               # pick one of your emulators and open it in its own window
adbemu fold          # by name (part of the name is enough: phone, fold, pixel…)
adbemu --list        # your emulators and where each one is running
adbemu fold --cold   # start fresh instead of where you left off
adbemu --launchers   # add them to the app grid (and dock), one click each
```

**Already running inside Android Studio?** `adbemu NAME` moves it out: it closes the emulator in the Running Devices panel and reopens it in its own window. Quick Boot saves its state on the way, so your apps are still open, exactly as you left them. Android Studio keeps working with it; Run deploys to the standalone window.

**Good to know:**
- **Touchscreen:** taps and swipes on the window reach the emulator as touches.
- **No Android Studio needed:** it uses the emulator from the SDK (`~/Android/Sdk/emulator`, or `$ANDROID_HOME`). Emulators are made in Android Studio → Device Manager; re-run `adbemu --launchers` after adding one.
- **Always standalone:** to make Android Studio itself open emulators in their own window, untick Settings → Tools → Emulator → *Launch in the Running Devices tool window*.
- **Memory:** each emulator takes a few GB of RAM, and its Quick Boot snapshot takes about as much disk space.

## Files

- Commands: this folder, linked into `~/.local/bin` by `./install.sh adb` from the repo root.
- App-grid launchers from `adbemu --launchers`: `~/.local/share/applications/adbemu-*.desktop` (`adbemu --no-launchers` removes them)
- Emulator logs: `~/.cache/adbtools/adbemu-*.log`
- Remembered phones: `~/.config/adbtools/devices.tsv`
- Shapes picked per app: `~/.config/adbtools/app-shapes.tsv`
- App names per phone (refreshed daily, and when a name isn't found): `~/.cache/adbtools/apps-*.tsv`
- Last screenshot: `~/.cache/adbtools/last.png`
- Set `QUIET=1` to silence sounds and notifications, or `NO_COLOR=1` for plain text.
