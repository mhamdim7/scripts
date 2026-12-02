#!/usr/bin/env python3
"""Wi-Fi Display (Miracast) receiver window, used by dexdisplay.

Connects to a Miracast source (a phone running Wireless DeX, for example) that is
already reachable over Wi-Fi Direct, answers its RTSP control messages, plays the
H.264/AAC stream in a GTK window, and sends clicks, drags, scrolling and keys back to
the source over the user input back channel (UIBC).

usage: wfd-player.py SOURCE_IP [--title TEXT] [--rtp-port N]
       wfd-player.py --check        report missing GStreamer/GTK parts, exit 1 if any
Prints one status line per event on stdout:  PLAYING | INPUT on | CLOSED reason
Details go to stderr.
"""
import argparse
import socket
import struct
import sys
import threading
import time

RTSP_PORT = 7236


def status(*words):
    print(*words, flush=True)


def log(msg):
    print(f"[{time.strftime('%T')}] {msg}", file=sys.stderr, flush=True)


# ---------------------------------------------------------------- RTSP (WFD) control
class Rtsp(threading.Thread):
    """The sink side of the Wi-Fi Display RTSP exchange (M1..M7, keep-alives)."""

    # What we tell the source we can do (answers to its GET_PARAMETER, M3)
    PARAMS = {
        # native 1080p; every CEA, VESA and handheld mode, H.264 constrained high up to level 4.2
        "wfd_video_formats": "40 00 02 10 0001ffff 3fffffff 00000fff 00 0000 0000 00 none none",
        "wfd_audio_codecs": "AAC 00000001 00",
        "wfd_uibc_capability": "input_category_list=GENERIC, HIDC;"
                               "generic_cap_list=Keyboard, Mouse, SingleTouch;"
                               "hidc_cap_list=Keyboard/USB, Mouse/USB;port=none",
        "wfd_content_protection": "none",
        # Samsung asks these before it starts DeX on a display
        "wfd_sec_dex_support": "yes",
        "wfd_sec_dex_mouse_support": "yes",
    }

    def __init__(self, src, rtp_port, on_play, on_close, on_uibc, on_setup, connect_seconds=25):
        super().__init__(daemon=True)
        self.src, self.rtp_port = src, rtp_port
        self.on_play, self.on_close, self.on_uibc, self.on_setup = on_play, on_close, on_uibc, on_setup
        self.connect_seconds = connect_seconds
        self.sock = None
        self.cseq = 0
        self.session = None
        self.url = f"rtsp://{src}/wfd1.0/streamid=0"
        self.pending = {}  # our CSeq → method
        self.lock = threading.Lock()
        self.uibc_port, self.uibc_hidc = 0, False

    def connect(self):
        # The source accepts exactly one control connection, so never probe the port:
        # retry until this connection (the real one) gets through.
        deadline = time.monotonic() + self.connect_seconds
        while time.monotonic() < deadline:
            try:
                return socket.create_connection((self.src, RTSP_PORT), timeout=2)
            except OSError:
                time.sleep(0.4)
        return None

    def run(self):
        self.sock = self.connect()
        if not self.sock:
            self.on_close("could not reach the phone")
            return
        self.sock.settimeout(None)
        log(f"connected to {self.src}:{RTSP_PORT}")
        reader = self.sock.makefile("rb")
        try:
            while True:
                msg = self.read(reader)
                if msg is None:
                    break
                self.handle(*msg)
        except OSError as e:
            log(f"control connection: {e}")
        self.on_close("the phone ended the session")

    @staticmethod
    def read(reader):
        start = reader.readline()
        while start in (b"\r\n", b"\n"):
            start = reader.readline()
        if not start:
            return None
        headers = {}
        while True:
            line = reader.readline()
            if not line or line in (b"\r\n", b"\n"):
                break
            k, _, v = line.decode(errors="replace").partition(":")
            headers[k.strip().lower()] = v.strip()
        body = reader.read(int(headers.get("content-length", 0) or 0))
        return start.decode(errors="replace").strip(), headers, body.decode(errors="replace")

    def send(self, first, headers=(), body=""):
        with self.lock:
            text = first + "\r\n" + "".join(h + "\r\n" for h in headers)
            if body:
                text += f"Content-Type: text/parameters\r\nContent-Length: {len(body)}\r\n"
            text += "\r\n" + body
            self.sock.sendall(text.encode())
        log(">>> " + first)

    def request(self, method, url, headers=(), body=""):
        with self.lock:
            self.cseq += 1
            cseq = self.cseq
        self.pending[str(cseq)] = method
        self.send(f"{method} {url} RTSP/1.0", [f"CSeq: {cseq}", *headers], body)

    def reply(self, headers, extra=(), body=""):
        self.send("RTSP/1.0 200 OK", [f"CSeq: {headers.get('cseq', '0')}", *extra], body)

    def handle(self, start, headers, body):
        log("<<< " + start)
        params = {}
        for line in body.splitlines():
            k, sep, v = line.partition(":")
            if k.strip():
                params[k.strip()] = v.strip() if sep else None
        if start.startswith("OPTIONS"):  # M1
            self.reply(headers, ["Public: org.wfa.wfd1.0, GET_PARAMETER, SET_PARAMETER"])
            self.request("OPTIONS", "*", ["Require: org.wfa.wfd1.0"])  # M2
        elif start.startswith("GET_PARAMETER"):  # M3, or an empty keep-alive
            if params:
                log("    asked: " + ", ".join(params))
            if "wfd_client_rtp_ports" in params:
                rtp = f"RTP/AVP/UDP;unicast {self.rtp_port} 0 mode=play"
            out = "".join(f"{k}: {rtp if k == 'wfd_client_rtp_ports' else self.PARAMS.get(k, 'none')}\r\n"
                          for k in params)
            self.reply(headers, body=out)
        elif start.startswith("SET_PARAMETER"):  # M4, triggers
            self.reply(headers)
            if params.get("wfd_video_formats"):
                log("    video: " + params["wfd_video_formats"])
            if params.get("wfd_presentation_URL"):
                self.url = params["wfd_presentation_URL"].split()[0]
            cap = params.get("wfd_uibc_capability") or ""
            for part in cap.split(";"):
                k, _, v = part.strip().partition("=")
                if k == "port" and v.isdigit():
                    self.uibc_port, self.uibc_hidc = int(v), "HIDC" in cap
            if (params.get("wfd_uibc_setting") or "").startswith("enable") and self.uibc_port:
                self.on_uibc(self.src, self.uibc_port, self.uibc_hidc)
            trigger = params.get("wfd_trigger_method")
            if trigger == "SETUP":
                self.request("SETUP", self.url,
                             [f"Transport: RTP/AVP/UDP;unicast;client_port={self.rtp_port}-{self.rtp_port + 1}"])
            elif trigger in ("PLAY", "PAUSE", "TEARDOWN") and self.session:
                self.request(trigger, self.url, [f"Session: {self.session}"])
        elif start.startswith("RTSP/"):
            method = self.pending.pop(headers.get("cseq", ""), "")
            if method == "SETUP" and headers.get("session"):
                self.session = headers["session"].split(";")[0]
                # Where our RTCP receiver reports go: the source adapts its bitrate to them
                for part in headers.get("transport", "").split(";"):
                    k, _, v = part.strip().partition("=")
                    nums = v.split("-")
                    if k == "server_port" and nums[0].isdigit():
                        self.on_setup(int(nums[1]) if len(nums) > 1 and nums[1].isdigit() else int(nums[0]) + 1)
                self.request("PLAY", self.url, [f"Session: {self.session}"])
            elif method == "PLAY":
                self.on_play()
                self.request_idr()
            elif method == "TEARDOWN":
                self.close()
        else:
            self.send("RTSP/1.0 501 Not Implemented", [f"CSeq: {headers.get('cseq', '0')}"])

    def request_idr(self):
        """Ask for a key frame (after the start, or when the picture broke up)."""
        try:
            self.request("SET_PARAMETER", "rtsp://localhost/wfd1.0", body="wfd_idr_request\r\n")
        except OSError:
            pass

    def teardown(self):
        try:
            if self.session:
                self.request("TEARDOWN", self.url, [f"Session: {self.session}"])
        except OSError:
            pass

    def close(self):
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except (OSError, AttributeError):
            pass


# ---------------------------------------------------------------- user input back channel
# evdev key code → USB HID usage (keyboard page)
HID = {1: 0x29, 2: 0x1E, 3: 0x1F, 4: 0x20, 5: 0x21, 6: 0x22, 7: 0x23, 8: 0x24, 9: 0x25, 10: 0x26,
       11: 0x27, 12: 0x2D, 13: 0x2E, 14: 0x2A, 15: 0x2B, 16: 0x14, 17: 0x1A, 18: 0x08, 19: 0x15,
       20: 0x17, 21: 0x1C, 22: 0x18, 23: 0x0C, 24: 0x12, 25: 0x13, 26: 0x2F, 27: 0x30, 28: 0x28,
       30: 0x04, 31: 0x16, 32: 0x07, 33: 0x09, 34: 0x0A, 35: 0x0B, 36: 0x0D, 37: 0x0E, 38: 0x0F,
       39: 0x33, 40: 0x34, 41: 0x35, 43: 0x31, 44: 0x1D, 45: 0x1B, 46: 0x06, 47: 0x19, 48: 0x05,
       49: 0x11, 50: 0x10, 51: 0x36, 52: 0x37, 53: 0x38, 55: 0x55, 57: 0x2C, 58: 0x39, 59: 0x3A,
       60: 0x3B, 61: 0x3C, 62: 0x3D, 63: 0x3E, 64: 0x3F, 65: 0x40, 66: 0x41, 67: 0x42, 68: 0x43,
       69: 0x53, 70: 0x47, 71: 0x5F, 72: 0x60, 73: 0x61, 74: 0x56, 75: 0x5C, 76: 0x5D, 77: 0x5E,
       78: 0x57, 79: 0x59, 80: 0x5A, 81: 0x5B, 82: 0x62, 83: 0x63, 86: 0x64, 87: 0x44, 88: 0x45,
       96: 0x58, 98: 0x54, 99: 0x46, 102: 0x4A, 103: 0x52, 104: 0x4B, 105: 0x50, 106: 0x4F,
       107: 0x4D, 108: 0x51, 109: 0x4E, 110: 0x49, 111: 0x4C, 113: 0x7F, 114: 0x81, 115: 0x80,
       119: 0x48, 127: 0x65}
# evdev modifier key code → bit in the HID modifier byte
MODS = {29: 0x01, 42: 0x02, 56: 0x04, 125: 0x08, 97: 0x10, 54: 0x20, 100: 0x40, 126: 0x80}
# Standard USB boot keyboard report descriptor
KEYBOARD_DESCRIPTOR = bytes.fromhex(
    "05010906a101050719e029e71500250175019508810295017508810195057501050819012905910295017503"
    "910195067508150025650507190029658100c0")


class Uibc:
    """Wi-Fi Display UIBC packets: generic pointer events and USB HID keyboard reports.

    Samsung phones inject generic pointer events as touch (tap, drag, long press) and
    ignore generic scroll events, so the window turns scrolling into finger drags."""

    def __init__(self, sock, hidc):
        self.sock = sock
        self.hidc = hidc
        self.keys, self.mods = [], 0
        if hidc:
            self.hid(KEYBOARD_DESCRIPTOR, usage=1)

    @classmethod
    def connect(cls, host, port, hidc):
        sock = socket.create_connection((host, port), timeout=5)
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        return cls(sock, hidc)

    def packet(self, category, body):  # category 0 = generic, 1 = HIDC
        if (4 + len(body)) % 2:
            body += b"\0"
        self.sock.sendall(struct.pack(">BBH", 0, category, 4 + len(body)) + body)

    def pointer(self, ie, x, y):  # 0 = finger down, 1 = up, 2 = move
        data = struct.pack(">BBHH", 1, 0, x, y)  # one pointer, id 0
        self.packet(0, struct.pack(">BH", ie, len(data)) + data)

    def hid(self, report, usage=0):
        # input path 1 = USB, HID type 0 = keyboard, usage 0 = report / 1 = report descriptor
        self.packet(1, struct.pack(">BBBH", 1, 0, usage, len(report)) + report)

    def key(self, code, down):
        """evdev key code pressed/released → the full keyboard report."""
        if code in MODS:
            self.mods = self.mods | MODS[code] if down else self.mods & ~MODS[code]
        elif code in HID:
            usage = HID[code]
            if down and usage not in self.keys:
                self.keys = (self.keys + [usage])[-6:]
            elif not down and usage in self.keys:
                self.keys.remove(usage)
        else:
            return
        self.hid(bytes([self.mods, 0] + self.keys + [0] * (6 - len(self.keys))))

    def release_all(self):
        if self.keys or self.mods:
            self.keys, self.mods = [], 0
            self.hid(bytes(8))

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


# ---------------------------------------------------------------- window
def load_gui():
    import gi
    gi.require_version("Gtk", "4.0")
    gi.require_version("Gdk", "4.0")
    gi.require_version("Gst", "1.0")
    from gi.repository import Gdk, GLib, Gst, Gtk
    return Gdk, GLib, Gst, Gtk


def check():
    """Print what's missing for the window; True when it can run."""
    try:
        _, _, Gst, _ = load_gui()
    except (ImportError, ValueError) as e:
        print(f"python3-gobject with GTK 4 and GStreamer: {e}")
        return False
    Gst.init(None)
    missing = [f"GStreamer element {e}" for e in
               ("udpsrc", "rtpbin", "rtpmp2tdepay", "tsdemux", "h264parse", "gtk4paintablesink")
               if not Gst.ElementFactory.find(e)]
    if not any(Gst.ElementFactory.find(e) for e in ("vah264dec", "avdec_h264", "openh264dec")):
        missing.append("an H.264 decoder (vah264dec, avdec_h264 or openh264dec)")
    for m in missing:
        print(m)
    return not missing


def run_window(args):
    Gdk, GLib, Gst, Gtk = load_gui()
    Gst.init(None)

    def first_element(*names):
        return next((n for n in names if Gst.ElementFactory.find(n)), None)

    class Player(Gtk.Application):
        def __init__(self):
            super().__init__(application_id="local.dexdisplay.Player")
            self.uibc = None
            self.pipeline = None
            self.closed = False
            self.last_move = 0.0
            self.down = False
            self.pointer = (0, 0)
            self.drag_start = (0, 0)
            self.scrolling = None
            self.scroll_timer = 0
            self.rtsp = Rtsp(args.source, args.rtp_port, self.play_later, self.close_later,
                             self.input_later, self.setup_later)

        def do_activate(self):
            self.window = Gtk.ApplicationWindow(application=self, title=args.title)
            self.window.set_default_size(1280, 720)
            css = Gtk.CssProvider()
            css.load_from_string("window, picture { background: black; }")
            Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, 800)

            video = first_element("vah264dec", "avdec_h264", "openh264dec")
            audio = first_element("avdec_aac", "fdkaacdec", "faad")
            convert = "vapostproc" if video == "vah264dec" and first_element("vapostproc") else "videoconvert"
            rtp = args.rtp_port
            desc = ("rtpbin name=rb latency=30 "
                    f"udpsrc port={rtp} buffer-size=4194304 "
                    "caps=application/x-rtp,media=video,clock-rate=90000,encoding-name=MP2T ! rb.recv_rtp_sink_0 "
                    f"udpsrc port={rtp + 1} ! rb.recv_rtcp_sink_0 "
                    f"rb.send_rtcp_src_0 ! udpsink name=rtcp host={args.source} port={rtp + 1} sync=false async=false "
                    "rb. ! rtpmp2tdepay ! tsdemux name=d "
                    f"d. ! h264parse ! queue max-size-buffers=3 ! {video} ! {convert} "
                    "! gtk4paintablesink name=sink sync=false ")
            if audio:
                desc += f"d. ! aacparse ! queue ! {audio} ! audioconvert ! audioresample ! autoaudiosink sync=false"
            self.pipeline = Gst.parse_launch(desc)
            session = self.pipeline.get_by_name("rb").emit("get-internal-session", 0)
            if session:
                session.set_property("rtcp-min-interval", 1_000_000_000)  # report every second
            self.paintable = self.pipeline.get_by_name("sink").props.paintable
            self.picture = Gtk.Picture(paintable=self.paintable, can_shrink=True, hexpand=True, vexpand=True)
            self.picture.set_content_fit(Gtk.ContentFit.CONTAIN)
            self.window.set_child(self.picture)
            bus = self.pipeline.get_bus()
            bus.add_signal_watch()
            bus.connect("message::error", self.on_error)
            self.pipeline.set_state(Gst.State.PLAYING)

            motion = Gtk.EventControllerMotion()
            motion.connect("motion", self.on_motion)
            self.picture.add_controller(motion)
            # The phone injects pointer events as touch: left button = finger (tap, drag),
            # right button = long press (context menus), scrolling = a finger drag.
            drag = Gtk.GestureDrag(button=1)
            drag.connect("drag-begin", self.on_drag_begin)
            drag.connect("drag-update", self.on_drag_update)
            drag.connect("drag-end", self.on_drag_end)
            self.picture.add_controller(drag)
            right = Gtk.GestureClick(button=3)
            right.connect("pressed", self.on_right_click)
            self.picture.add_controller(right)
            scroll = Gtk.EventControllerScroll(flags=Gtk.EventControllerScrollFlags.BOTH_AXES
                                               | Gtk.EventControllerScrollFlags.KINETIC)
            scroll.connect("scroll", self.on_scroll)
            scroll.connect("decelerate", self.on_fling)
            self.picture.add_controller(scroll)
            keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
            keys.connect("key-pressed", self.on_key, True)
            keys.connect("key-released", self.on_key, False)
            self.window.add_controller(keys)
            self.window.connect("notify::is-active", self.on_focus)
            self.window.connect("close-request", self.on_close_request)
            self.window.present()
            self.rtsp.start()

        # -- RTSP callbacks (they run on the control thread)
        def play_later(self):
            GLib.idle_add(lambda: status("PLAYING") and False)

        def close_later(self, reason):
            GLib.idle_add(self.finish, reason)

        def setup_later(self, rtcp_port):
            GLib.idle_add(lambda: self.pipeline.get_by_name("rtcp").set_property("port", rtcp_port) and False)

        def input_later(self, host, port, hidc):
            def go():
                try:
                    self.uibc = Uibc.connect(host, port, hidc)
                    status("INPUT on")
                except OSError as e:
                    log(f"input channel: {e}")
                return False
            GLib.idle_add(go)

        def on_error(self, _bus, msg):
            err, dbg = msg.parse_error()
            log(f"player: {err.message} ({dbg})")
            self.rtsp.request_idr()

        # -- input
        def video_size(self):
            return self.paintable.get_intrinsic_width(), self.paintable.get_intrinsic_height()

        def to_video(self, x, y):
            vw, vh = self.video_size()
            w, h = self.picture.get_width(), self.picture.get_height()
            if vw <= 0 or vh <= 0 or w <= 0 or h <= 0:
                return None
            scale = min(w / vw, h / vh)
            vx = (x - (w - vw * scale) / 2) / scale
            vy = (y - (h - vh * scale) / 2) / scale
            return int(min(max(vx, 0), vw - 1)), int(min(max(vy, 0), vh - 1))

        def on_motion(self, _ctl, x, y):
            self.pointer = (x, y)  # only remembered: touch input has no hover

        def on_drag_begin(self, _g, x, y):
            self.drag_start = (x, y)
            p = self.to_video(x, y)
            if self.uibc and p and not self.scrolling:
                self.down = True
                self.send(self.uibc.pointer, 0, *p)

        def on_drag_update(self, _g, dx, dy):
            now = time.monotonic()
            if not (self.uibc and self.down) or now - self.last_move < 0.008:
                return
            p = self.to_video(self.drag_start[0] + dx, self.drag_start[1] + dy)
            if p:
                self.last_move = now
                self.send(self.uibc.pointer, 2, *p)

        def on_drag_end(self, _g, dx, dy):
            if not (self.uibc and self.down):
                return
            self.down = False
            p = self.to_video(self.drag_start[0] + dx, self.drag_start[1] + dy)
            if p:
                self.send(self.uibc.pointer, 1, *p)

        def on_right_click(self, _g, _n, x, y):
            p = self.to_video(x, y)
            if self.uibc and p and not self.down and not self.scrolling:
                self.send(self.uibc.pointer, 0, *p)
                GLib.timeout_add(650, lambda: self.uibc and self.send(self.uibc.pointer, 1, *p) and False)

        def on_scroll(self, ctl, dx, dy):
            """Wheel/touchpad scrolling becomes one finger drag that lifts after a short pause."""
            if not self.uibc or self.down:
                return True
            wheel = ctl.get_unit() == Gdk.ScrollUnit.WHEEL
            step = 90 if wheel else 2.2  # video pixels per wheel notch / per touchpad pixel
            if not self.scrolling:
                p = self.to_video(*self.pointer)
                if not p:
                    return True
                self.scrolling = list(p)
                self.send(self.uibc.pointer, 0, *p)
            vw, vh = self.video_size()
            self.scrolling[0] = int(min(max(self.scrolling[0] - dx * step, 0), vw - 1))
            self.scrolling[1] = int(min(max(self.scrolling[1] - dy * step, 0), vh - 1))
            self.send(self.uibc.pointer, 2, *self.scrolling)
            if self.scroll_timer:
                GLib.source_remove(self.scroll_timer)
            # lift the finger at the screen edge (a new drag starts next time) or after a pause
            edge = self.scrolling[1] in (0, vh - 1) or self.scrolling[0] in (0, vw - 1)
            self.scroll_timer = GLib.timeout_add(1 if edge else 140, self.end_scroll)
            return True

        def on_fling(self, _ctl, vx, vy):
            """Fingers left the touchpad while moving: lift the emulated finger while it is still
            moving at that speed, so the phone keeps the list scrolling."""
            if not (self.scrolling and self.uibc):
                return
            if self.scroll_timer:
                GLib.source_remove(self.scroll_timer)
                self.scroll_timer = 0
            vw, vh = self.video_size()
            step = 2.2 * 0.010  # touchpad pixels/s → video pixels per 10 ms
            for _ in range(4):
                self.scrolling[0] = int(min(max(self.scrolling[0] - vx * step, 0), vw - 1))
                self.scrolling[1] = int(min(max(self.scrolling[1] - vy * step, 0), vh - 1))
                self.send(self.uibc.pointer, 2, *self.scrolling)
                time.sleep(0.010)
            self.end_scroll()

        def end_scroll(self):
            self.scroll_timer = 0
            if self.scrolling and self.uibc:
                self.send(self.uibc.pointer, 1, *self.scrolling)
            self.scrolling = None
            return False

        def on_key(self, _ctl, keyval, keycode, _state, down):
            if keyval == Gdk.KEY_F11:
                if down:
                    if self.window.is_fullscreen():
                        self.window.unfullscreen()
                    else:
                        self.window.fullscreen()
                return True
            if self.uibc and self.uibc.hidc:
                self.send(self.uibc.key, keycode - 8, down)  # GDK key codes are evdev codes + 8
            return True

        def on_focus(self, window, _pspec):
            if self.uibc and not window.is_active():
                self.send(self.uibc.release_all)  # no stuck keys after Alt+Tab

        def send(self, fn, *a):
            try:
                fn(*a)
            except OSError as e:
                log(f"input channel lost: {e}")
                self.uibc = None

        # -- shutdown
        def on_close_request(self, _w):
            self.rtsp.teardown()
            GLib.timeout_add(300, self.finish, "window closed")
            return True

        def finish(self, reason):
            if not self.closed:
                self.closed = True
                status(f"CLOSED {reason}")
                if self.uibc:
                    self.uibc.close()
                if self.pipeline:
                    self.pipeline.set_state(Gst.State.NULL)
                self.rtsp.close()
                self.quit()
            return False

    return Player().run([])


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("source", nargs="?", help="IP address of the Miracast source (the phone)")
    ap.add_argument("--title", default="Wireless display")
    ap.add_argument("--rtp-port", type=int, default=1028)
    ap.add_argument("--check", action="store_true", help="report missing parts and exit")
    args = ap.parse_args()
    if args.check:
        sys.exit(0 if check() else 1)
    if not args.source:
        ap.error("the source address is missing")
    sys.exit(run_window(args))


if __name__ == "__main__":
    main()
