# dex

Your laptop as a **Wireless DeX** display. A Samsung phone or tablet lists the laptop like a Miracast TV, DeX opens in a window here, and your clicks, drags, scrolling and keys go back to the phone.

| Command | What it does |
|---|---|
| `dexdisplay` | Make this laptop a Wireless DeX display until you close the window 📺 |

## Needs

- **NetworkManager** with a Wi-Fi card that can do Wi-Fi Direct (most Intel cards can). Your normal Wi-Fi stays connected.
- **sudo**: Wi-Fi Direct settings need administrator rights, so `dexdisplay` asks for your password (or fingerprint) once when it starts.
- **Python 3 with GTK 4 and GStreamer** for the window: `python3-gobject`, `gtk4`, `gstreamer1-plugin-gtk4` and `gstreamer1-plugins-bad-free`. Fedora Workstation usually has them all.

`dexdisplay --check` says what's missing. On Fedora:

```bash
sudo dnf install python3-gobject gtk4 gstreamer1-plugin-gtk4 gstreamer1-plugins-bad-free
```

## dexdisplay

```bash
dexdisplay            # wait for the phone; then on the phone: Quick settings → DeX → pick this laptop
dexdisplay -n Office  # the name the phone lists (default: this computer's name)
dexdisplay --check    # check that everything it needs is installed
```

The first time, the phone asks **"Start Samsung DeX on …?"**; tap **Start now**. Then DeX runs in a resizable window. **F11** toggles full screen. Closing the window ends DeX and stops `dexdisplay`. Ending DeX on the phone keeps the laptop listed, so you can start again from the phone.

**Input:** the phone treats the laptop's mouse as a finger.

| On the laptop | In DeX |
|---|---|
| Click | Tap |
| Hold and drag | Drag: scroll lists, move windows |
| Right-click | Long press (context menus) |
| Wheel, two-finger scroll | Scroll; a flick keeps scrolling |
| Keyboard | A keyboard plugged into the phone |

**Wrong letters when typing?** The keys go to the phone as a USB keyboard, so the phone decides the layout. On the phone: Settings → General management → Physical keyboard, and pick the same layout as the laptop.

**Picture quality:** Wireless DeX is sent as 1920×1080 at 30 frames per second. That's the phone's limit for wireless displays: it ignores requests for 60 fps or higher resolutions, and the phone's DeX settings show the resolution greyed out. For a smoother (but not full-DeX) desktop, use `adbmirror --desktop` from the [adb](../adb/) tools. Tip: if your router's 5 GHz channel is a radar (DFS) channel, 52–144, the phone can't put Wi-Fi Direct there and has to juggle two channels. Moving the router to 36–48 lets it keep both connections on one channel, which cuts lag.

**How it works:**
1. A small root helper ([lib/wfd-advertise](lib/wfd-advertise)) sets runtime options on the Wi-Fi service that NetworkManager already runs: it makes the laptop show up as a Miracast display and offers TV-style push-button pairing. It undoes everything when it stops.
2. When the phone picks the laptop, NetworkManager makes the Wi-Fi Direct connection.
3. The window ([lib/wfd-player.py](lib/wfd-player.py)) speaks the Miracast protocol: it plays the phone's video and sound, and sends input back over Miracast's input channel (UIBC).

Tested with a Galaxy S26 (One UI 9). Other Miracast phones should work too, as a mirror instead of DeX.

## Files

- Log of the last run: `~/.cache/dexdisplay/dexdisplay.log`
- While it runs, NetworkManager holds an unsaved connection called `dexdisplay`. It's removed when you stop.
- Set `QUIET=1` to silence sounds and notifications, or `NO_COLOR=1` for plain text.
