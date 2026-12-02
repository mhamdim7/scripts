#!/usr/bin/env python3
"""Tests for dex/lib/wfd-player.py without a phone or a desktop: a fake Miracast source
runs the RTSP handshake against the sink, and the input packets are checked byte by byte.
Needs only Python (the window part isn't loaded)."""
import importlib.util
import os
import socket
import struct
import sys
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("wfd_player", os.path.join(HERE, "..", "dex", "lib", "wfd-player.py"))
wfd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wfd)


class FakeSource:
    """The phone side of the RTSP control connection."""

    def __init__(self):
        self.server = socket.socket()
        self.server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.server.bind(("127.0.0.1", 0))
        self.server.listen(1)
        self.port = self.server.getsockname()[1]
        self.conn = self.reader = None

    def accept(self):
        self.server.settimeout(10)
        self.conn, _ = self.server.accept()
        self.conn.settimeout(10)
        self.reader = self.conn.makefile("rb")

    def send(self, first, headers=(), body=""):
        text = first + "\r\n" + "".join(h + "\r\n" for h in headers)
        if body:
            text += f"Content-Type: text/parameters\r\nContent-Length: {len(body)}\r\n"
        self.conn.sendall((text + "\r\n" + body).encode())

    def read(self):
        return wfd.Rtsp.read(self.reader)

    def close(self):
        for thing in (self.reader, self.conn, self.server):
            if thing:
                thing.close()


class RtspHandshake(unittest.TestCase):
    def test_full_session(self):
        src = FakeSource()
        wfd.RTSP_PORT = src.port
        events = []
        done = threading.Event()
        sink = wfd.Rtsp("127.0.0.1", 1028,
                        on_play=lambda: events.append("play"),
                        on_close=lambda why: (events.append("close"), done.set()),
                        on_uibc=lambda host, port, hidc: events.append(("uibc", port, hidc)),
                        on_setup=lambda rtcp: events.append(("rtcp", rtcp)),
                        connect_seconds=5)
        wfd.log = lambda msg: None  # keep the test output clean
        sink.start()
        src.accept()

        src.send("OPTIONS * RTSP/1.0", ["CSeq: 1", "Require: org.wfa.wfd1.0"])  # M1
        start, headers, _ = src.read()
        self.assertEqual(start, "RTSP/1.0 200 OK")
        self.assertEqual(headers["cseq"], "1")
        self.assertIn("GET_PARAMETER", headers["public"])
        start, headers, _ = src.read()  # M2 from the sink
        self.assertTrue(start.startswith("OPTIONS * RTSP/1.0"))
        src.send("RTSP/1.0 200 OK", [f"CSeq: {headers['cseq']}", "Public: org.wfa.wfd1.0, SETUP, PLAY"])

        src.send("GET_PARAMETER rtsp://localhost/wfd1.0 RTSP/1.0", ["CSeq: 2"],  # M3
                 "wfd_video_formats\r\nwfd_audio_codecs\r\nwfd_uibc_capability\r\nwfd_client_rtp_ports\r\n"
                 "wfd_sec_dex_support\r\nwfd_sec_rotation\r\n")
        start, headers, body = src.read()
        self.assertEqual(start, "RTSP/1.0 200 OK")
        answers = dict(line.split(": ", 1) for line in body.strip().splitlines())
        self.assertTrue(answers["wfd_video_formats"].startswith("40 00 02 10"))  # 1080p, H.264 CHP
        self.assertEqual(answers["wfd_audio_codecs"], "AAC 00000001 00")
        self.assertIn("generic_cap_list=Keyboard, Mouse, SingleTouch", answers["wfd_uibc_capability"])
        self.assertEqual(answers["wfd_client_rtp_ports"], "RTP/AVP/UDP;unicast 1028 0 mode=play")
        self.assertEqual(answers["wfd_sec_dex_support"], "yes")
        self.assertEqual(answers["wfd_sec_rotation"], "none")  # anything unknown: none

        src.send("SET_PARAMETER rtsp://localhost/wfd1.0 RTSP/1.0", ["CSeq: 3"],  # M4
                 "wfd_video_formats: 00 00 02 04 00000080 00000000 00000000 00 0000 0000 00 none none\r\n"
                 "wfd_uibc_capability: input_category_list=GENERIC, HIDC;generic_cap_list=Mouse;"
                 "hidc_cap_list=Keyboard/USB;port=44649\r\n"
                 "wfd_uibc_setting: enable\r\n"
                 "wfd_presentation_URL: rtsp://192.0.2.1/wfd1.0/streamid=0 none\r\n")
        start, headers, _ = src.read()
        self.assertEqual((start, headers["cseq"]), ("RTSP/1.0 200 OK", "3"))

        src.send("SET_PARAMETER rtsp://localhost/wfd1.0 RTSP/1.0", ["CSeq: 4"], "wfd_trigger_method: SETUP\r\n")
        self.assertEqual(src.read()[0], "RTSP/1.0 200 OK")
        start, headers, _ = src.read()  # M6
        self.assertEqual(start, "SETUP rtsp://192.0.2.1/wfd1.0/streamid=0 RTSP/1.0")
        self.assertEqual(headers["transport"], "RTP/AVP/UDP;unicast;client_port=1028-1029")
        src.send("RTSP/1.0 200 OK", [f"CSeq: {headers['cseq']}", "Session: 12345;timeout=30",
                                     "Transport: RTP/AVP/UDP;unicast;client_port=1028-1029;server_port=19000-19001"])
        start, headers, _ = src.read()  # M7
        self.assertEqual(start, "PLAY rtsp://192.0.2.1/wfd1.0/streamid=0 RTSP/1.0")
        self.assertEqual(headers["session"], "12345")
        src.send("RTSP/1.0 200 OK", [f"CSeq: {headers['cseq']}", "Session: 12345"])
        start, headers, body = src.read()  # asks for a key frame right away
        self.assertTrue(start.startswith("SET_PARAMETER"))
        self.assertEqual(body.strip(), "wfd_idr_request")
        src.send("RTSP/1.0 200 OK", [f"CSeq: {headers['cseq']}"])

        src.send("GET_PARAMETER rtsp://localhost/wfd1.0 RTSP/1.0", ["CSeq: 5", "Session: 12345"])  # keep-alive
        start, headers, body = src.read()
        self.assertEqual((start, headers["cseq"], body), ("RTSP/1.0 200 OK", "5", ""))

        src.conn.shutdown(socket.SHUT_RDWR)  # the phone ends DeX
        self.assertTrue(done.wait(5))
        src.close()
        sink.sock.close()
        self.assertEqual(events, [("uibc", 44649, True), ("rtcp", 19001), "play", "close"])

    def test_phone_unreachable(self):
        src = FakeSource()
        wfd.RTSP_PORT = src.port
        src.server.close()
        reasons = []
        sink = wfd.Rtsp("127.0.0.1", 1028, None, reasons.append, None, None, connect_seconds=1)
        sink.run()
        self.assertEqual(reasons, ["could not reach the phone"])
        src.close()


class InputPackets(unittest.TestCase):
    def setUp(self):
        self.a, self.b = socket.socketpair()

    def tearDown(self):
        self.a.close()
        self.b.close()

    def recv(self):
        header = self.b.recv(4)
        _, category, length = struct.unpack(">BBH", header)
        return category, self.b.recv(length - 4)

    def test_pointer(self):
        wfd.Uibc(self.a, hidc=False).pointer(0, 100, 200)  # finger down at 100,200
        category, body = self.recv()
        self.assertEqual(category, 0)  # generic
        self.assertEqual(body, bytes.fromhex("000006" "01" "00" "0064" "00c8") + b"\0")  # padded to even

    def test_keyboard(self):
        ui = wfd.Uibc(self.a, hidc=True)
        category, body = self.recv()  # the report descriptor comes first
        self.assertEqual((category, body[:3]), (1, bytes([1, 0, 1])))
        self.assertEqual(body[5:5 + len(wfd.KEYBOARD_DESCRIPTOR)], wfd.KEYBOARD_DESCRIPTOR)
        ui.key(42, True)  # left shift
        ui.key(30, True)  # A
        self.recv()
        category, body = self.recv()
        self.assertEqual(body[:5], bytes([1, 0, 0, 0, 8]))  # USB, keyboard, report, 8 bytes
        self.assertEqual(body[5:13], bytes([0x02, 0, 0x04, 0, 0, 0, 0, 0]))  # Shift + a
        ui.release_all()  # one report with nothing pressed
        self.assertEqual(self.recv()[1][5:13], bytes(8))
        ui.key(999, True)  # unknown keys are ignored
        self.b.settimeout(0.2)
        with self.assertRaises(socket.timeout):
            self.b.recv(1)


if __name__ == "__main__":
    result = unittest.main(argv=[sys.argv[0]], exit=False, verbosity=0).result
    sys.exit(0 if result.wasSuccessful() else 1)
