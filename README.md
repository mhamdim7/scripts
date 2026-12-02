# scripts

Small, friendly command-line tools for Linux, grouped by topic. Each one is a plain bash script with colors, sounds and desktop notifications. Only `dexdisplay` asks for root, and only for the Wi-Fi Direct settings.

| Topic | Command | What it does |
|---|---|---|
| [adb](adb/) | `adbsnap` | Phone screenshot straight to the clipboard 📸 |
| | `adbpair` | Pair a phone for wireless debugging by scanning a QR code in the terminal 📡 |
| | `adbconnect` | Find your paired phones on the Wi-Fi and connect 📶 |
| | `adbmirror` | A phone app, or the phone's whole desktop, in its own resizable window 🪟 |
| | `adbemu` | Your Android emulators in their own window, even pulled out of Android Studio 📱 |
| [dex](dex/) | `dexdisplay` | Your laptop as a Wireless DeX display for a Samsung phone 📺 |

## Install

```bash
git clone https://github.com/mhamdim7/scripts.git ~/scripts
cd ~/scripts
./install.sh          # links every command into ~/.local/bin
./install.sh adb      # or only one topic
```

The commands are links back into this folder, so `git pull` updates them. `./uninstall.sh` removes the links again.

Each topic's README lists what it needs. For example, [adb/](adb/) needs adb (Android Studio or `android-tools`). [dex/](dex/) needs sudo once per run, for the Wi-Fi Direct settings.

## Layout

```
scripts/
├── install.sh / uninstall.sh   link / unlink commands in ~/.local/bin
├── lib/ui.sh                   shared colors, messages, spinner, sounds, notifications
├── adb/                        one folder per topic
│   ├── adbsnap adbpair adbconnect    ← executable files = commands
│   ├── lib/adbtools.sh               ← helpers only this topic uses
│   └── README.md
└── tests/run.sh                lint + tests (no phone needed: uses a simulated one)
```

## Adding a script

1. Put it in a topic folder (make a new one if needed: `mkdir git`, `mkdir media`, ...).
2. Start it with the shared look and feel:
   ```bash
   #!/usr/bin/env bash
   set -euo pipefail
   APP_NAME="mytool"
   source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../lib/ui.sh"

   spin_start "Doing the thing…"; sleep 1; spin_stop
   ok "Done!"; sound complete; notify "mytool" "It worked"
   ```
3. `chmod +x` it, run `./install.sh`, and add it to the table above.

`lib/ui.sh` gives you `say ok warn oops hint die title`, `spin_start`/`spin_stop`, `sound`, `notify`, `has_tty`, `rand_str` and `wifi_name`. `NO_COLOR=1` and `QUIET=1` work for every script.

## Tests

```bash
tests/run.sh
```

This runs ShellCheck (if installed) and drives the adb tools against a simulated phone. GitHub Actions runs the same on every push.

## License

MIT. See [LICENSE](LICENSE).
