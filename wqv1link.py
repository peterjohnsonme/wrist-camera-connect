#!/usr/bin/env python3
"""
wqv1link.py - pull photos off a Casio WQV-1 wrist camera from macOS (or Linux)
through Casio's original serial IR adapter and a USB-to-RS-232 adapter.

    [WQV-1] ~~IR~~ [Casio serial IR adapter] --RS-232--> [USB-serial] --USB--> [Mac]

No kernel driver is involved. macOS already exposes the USB-serial adapter as
/dev/cu.*; this script is the "driver": it speaks the watch's protocol over
that port at 115200 8N1.

Protocol sources
  * Marcus Groeber, "Casio WQV-1 Wrist Camera protocol" (mgroeber.de/wqvprot.html)
  * Josh Main, open-wqv-link (github.com/JoshuMain/open-wqv-link, MIT licence),
    which corrected Groeber's notes on a real watch: data comes in 128-byte
    packets, the date field is hour *then* minute, and the LOW nibble of each
    pixel byte is the LEFT pixel. This script follows those corrections.
  * Kees Jongenburger's WQV-2 notes (wqv-wristcam.sourceforge.net), which Josh
    used for the nibble order.
  See THIRD-PARTY-NOTICES.md for full credits and Josh's MIT licence.

Requires Python 3.8+ and pyserial:   python3 -m pip install pyserial

Commands
  ports                       list serial ports
  sniff    -p PORT            print raw bytes the IR adapter receives
  blast    -p PORT            flash the IR LED (look with a phone's front camera)
  echo     -p PORT            send frames and count what comes back
  ping     -p PORT            handshake with the watch, print its clock, hang up
  download -p PORT [--out D]  download every photo -> dump.bin + PNGs + session.log
  decode   FILE   [--out D]   turn a dump.bin into PNGs, no watch needed

On the watch choose IR -> COM -> PC, hold it 5-10 cm from the adapter with the
IR windows facing, then run the command within about two minutes.
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import re
import struct
import sys
import time
import zlib
from typing import Callable, List, NamedTuple, Optional

# ---------------------------------------------------------------- constants

BOF, EOF, ESC, ESC_XOR = 0xC0, 0xC1, 0x7D, 0x20
BAUD = 115200

BROADCAST = 0xFF
C_HELLO, C_HELLO_REPLY = 0xB3, 0xA3          # XID-like discovery
C_CONNECT, C_UA = 0x93, 0x63                 # connect / unnumbered ack
C_READY, C_READY_REPLY = 0x11, 0x01          # RR poll / reply
C_REQ_ALL, C_REQ_ALL_REPLY = 0x10, 0x21      # "send all images" (+ data 01)
C_HEADER_REPLY = 0x20                        # 07 FA <size hi> <size lo> <count>
C_START, C_START_REPLY = 0x32, 0x41          # start data (+ data 06)
C_CLOSE_FALLBACK = 0x54                      # literal close from Groeber's capture
C_DISC = 0x53                                # disconnect
DATA_PREFIX = 0x05                           # first byte of every data packet
ASSIGNED_ADDR = 0x02

RECORD_SIZE = 0x1C3D                         # 7229 bytes per photo
NAME_LEN, DATE_LEN = 24, 5
IMG = 120                                    # 120 x 120 pixels, 4 bits each
PIXEL_BYTES = IMG * IMG // 2

HELLO_INTERVAL, HELLO_TRIES = 0.200, 150     # 30 s of hellos
CTRL_TIMEOUT, CTRL_TRIES = 0.500, 5
DATA_TIMEOUT, DATA_TRIES = 1.000, 8
DISC_TRIES = 3
# Retry a damaged reply once nothing has arrived for this long (the watch's replies
# showed gaps of up to ~25 ms between FTDI USB packets, so 60 ms means "it's over").
QUIET_RETRY = 0.060
FAST_RETRIES = 40


class LinkError(Exception):
    pass


# ---------------------------------------------------------------- framing

def checksum(body: bytes) -> int:
    """16-bit sum of address, control and data (not the IrLAP CRC)."""
    return sum(body) & 0xFFFF


def escape(data: bytes) -> bytes:
    out = bytearray()
    for b in data:
        if b in (BOF, EOF, ESC):
            out += bytes((ESC, b ^ ESC_XOR))
        else:
            out.append(b)
    return bytes(out)


def unescape(data: bytes) -> Optional[bytes]:
    out, i = bytearray(), 0
    while i < len(data):
        b = data[i]
        if b == ESC:
            i += 1
            if i >= len(data):
                return None          # dangling escape
            out.append(data[i] ^ ESC_XOR)
        else:
            out.append(b)
        i += 1
    return bytes(out)


def build_frame(addr: int, ctrl: int, data: bytes = b"") -> bytes:
    body = bytes((addr, ctrl)) + bytes(data)
    ck = checksum(body)
    return bytes((BOF,)) + escape(body + bytes((ck >> 8, ck & 0xFF))) + bytes((EOF,))


class Frame(NamedTuple):
    addr: int
    ctrl: int
    data: bytes

    def __str__(self) -> str:
        return f"[{self.addr:02X} {self.ctrl:02X}{' ' + hexs(self.data[:12]) if self.data else ''}" \
               f"{' ...' if len(self.data) > 12 else ''}]"


class FrameParser:
    """On each EOF, decode the bytes after the last BOF; skip junk and bad frames."""

    def __init__(self, on_discard: Callable[[str], None] = lambda s: None):
        self.buf = bytearray()
        self.on_discard = on_discard
        self.checksum_errors = 0

    def reset(self) -> None:
        self.buf.clear()

    def feed(self, chunk: bytes) -> List[Frame]:
        frames = []
        for b in chunk:
            if b != EOF:
                self.buf.append(b)
                continue
            start = self.buf.rfind(bytes((BOF,)))
            if start < 0:
                if self.buf:
                    self.on_discard(f"EOF without BOF after {len(self.buf)} byte(s)")
                self.buf.clear()
                continue
            seg = bytes(self.buf[start + 1:])
            self.buf.clear()
            body = unescape(seg)
            if body is None:
                self.on_discard(f"dangling escape: {hexs(seg)}")
            elif len(body) < 4:
                self.on_discard(f"short frame: {hexs(body)}")
            elif checksum(body[:-2]) != (body[-2] << 8 | body[-1]):
                self.checksum_errors += 1
                self.on_discard(f"checksum mismatch: {hexs(body)}")
            else:
                frames.append(Frame(body[0], body[1], bytes(body[2:-2])))
        return frames


def seq_get(i: int) -> int:
    """RR poll for data packet i: 31 51 71 91 B1 D1 F1 11 ..."""
    return (((i + 1) & 7) << 5) | 0x11


def seq_ret(i: int) -> int:
    """I-frame the watch answers with for packet i: 42 44 46 48 4A 4C 4E 40 ..."""
    return 0x40 | (((i + 1) & 7) << 1)


def close_ctrl(packets: int) -> int:
    """End-of-transfer I-frame after `packets` data packets (0x54 for Nr = 2)."""
    return ((((packets + 1) & 7)) << 5) | 0x14


def hexs(b: bytes) -> str:
    return " ".join(f"{x:02X}" for x in b)


# ---------------------------------------------------------------- trace log

class Trace:
    """Byte trace. With a path, every line is written and flushed as it happens,
    so the log survives a crash, a hang that needs kill, or a yanked cable."""

    def __init__(self, verbose: bool = False, path: Optional[str] = None):
        self.verbose = verbose
        self.lines: List[str] = []
        self.path = path
        self.t0 = time.monotonic()
        self.fh = None
        if path:
            os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
            self.fh = open(path, "a", buffering=1)
            self.fh.write(f"# wqv1link {' '.join(sys.argv[1:])}  started {time.strftime('%Y-%m-%d %H:%M:%S')}\n")

    def _emit(self, tag: str, text: str) -> None:
        line = f"{time.monotonic() - self.t0:9.3f} {tag} {text}"
        self.lines.append(line)
        if self.fh:
            self.fh.write(line + "\n")
        if self.verbose:
            print(line, file=sys.stderr)

    def sent(self, b: bytes) -> None:
        self._emit(">", hexs(b))

    def recv(self, b: bytes) -> None:
        self._emit("<", hexs(b))

    def note(self, s: str) -> None:
        self._emit("#", s)

    def save(self) -> None:
        """Flush and close the log file (it is already up to date)."""
        if self.fh:
            self.fh.close()
            self.fh = None
            print(f"byte trace: {self.path}", file=sys.stderr)


# ---------------------------------------------------------------- serial link

def open_port(path: str, dtr: bool = True, rts: bool = True, settle: float = 0.3):
    try:
        import serial  # pyserial
    except ImportError:
        sys.exit("pyserial is missing:  python3 -m pip install pyserial")
    if sys.platform == "darwin" and path.startswith("/dev/tty."):
        print(f"note: on macOS use the /dev/cu.* twin of {path}; /dev/tty.* waits for carrier detect",
              file=sys.stderr)
    s = serial.Serial()
    s.port, s.baudrate = path, BAUD
    s.bytesize, s.parity, s.stopbits = serial.EIGHTBITS, serial.PARITY_NONE, serial.STOPBITS_ONE
    s.timeout, s.write_timeout = 0.02, 2
    s.xonxoff = s.rtscts = s.dsrdtr = False
    # Serial IR pods of this era usually run off the RS-232 DTR/RTS lines, so
    # both are raised by default. --no-dtr / --no-rts exist for experiments.
    s.dtr, s.rts = dtr, rts
    try:
        s.open()
    except Exception as e:  # serial.SerialException, PermissionError, ...
        raise LinkError(f"could not open {path}: {e}") from e
    time.sleep(settle)          # let a line-powered adapter charge up
    s.reset_input_buffer()
    return s


class Link:
    """Half-duplex, PC-driven: clear input, send one frame, read until a wanted reply."""

    def __init__(self, port, trace: Trace):
        self.port = port
        self.trace = trace
        self.parser = FrameParser(self._discard)
        self.pending: List[Frame] = []
        self.last_sent: Optional[Frame] = None
        self.echoes = 0
        self.damaged = False      # a frame was thrown away since the last send
        self.early = False        # receive() gave up early on a damaged reply
        self.last_rx = 0.0
        self.fast_retries = 0

    def _discard(self, why: str) -> None:
        self.damaged = True
        self.trace.note(why)

    def send(self, addr: int, ctrl: int, data: bytes = b"") -> None:
        self.parser.reset()
        self.pending.clear()
        self.port.reset_input_buffer()
        raw = build_frame(addr, ctrl, data)
        self.last_sent = Frame(addr, ctrl, bytes(data))
        self.trace.sent(raw)
        self.port.write(raw)
        self.port.flush()

    def receive(self, deadline: float) -> Optional[Frame]:
        while True:
            while self.pending:
                f = self.pending.pop(0)
                if f == self.last_sent:       # our own IR bouncing back, or a local echo
                    self.echoes += 1
                    self.trace.note("ignored our own echo")
                    continue
                return f
            if time.monotonic() >= deadline:
                return None
            if (self.damaged or self.parser.buf) and time.monotonic() - self.last_rx >= QUIET_RETRY:
                self.early = True   # a reply came and went damaged or cut short: retry now
                return None
            chunk = self.port.read(max(1, self.port.in_waiting))
            if chunk:
                self.trace.recv(chunk)
                self.last_rx = time.monotonic()
                self.pending.extend(self.parser.feed(chunk))

    def xfer(self, addr: int, ctrl: int, data: bytes, want: Callable[[Frame], bool],
             tries: int, timeout: float, what: str,
             on_try: Optional[Callable[[int], None]] = None) -> Frame:
        """Send, then wait for a wanted reply. `tries` bounds silent timeouts. A reply that
        arrives damaged (seen on real hardware: whole USB packets from the FTDI chip lost)
        is retried as soon as the line goes quiet, up to FAST_RETRIES extra times."""
        silent = fast = attempt = 0
        while silent < tries and fast <= FAST_RETRIES:
            attempt += 1
            if on_try:
                on_try(attempt)
            self.send(addr, ctrl, data)
            self.damaged = self.early = False
            deadline = time.monotonic() + timeout
            while True:
                f = self.receive(deadline)
                if f is None:
                    break
                if want(f):
                    return f
                self.trace.note(f"unexpected {f}")
            if self.early:
                self.trace.note("damaged reply; retrying at once")
                fast += 1
                self.fast_retries += 1
            else:
                silent += 1
        raise LinkError(f"no valid reply to {what} after {attempt} tries "
                        f"({self.parser.checksum_errors} checksum errors so far)")


# ---------------------------------------------------------------- session

class Session:
    def __init__(self, link: Link):
        self.link = link
        self.addr: Optional[int] = None

    def connect(self, quiet: bool = False, wait: Optional[float] = None) -> bytes:
        tries = HELLO_TRIES if wait is None else max(1, round(wait / HELLO_INTERVAL))
        def tick(n: int) -> None:
            if not quiet and (n == 1 or n % 10 == 0):
                print(f"\rwaiting for the watch... ({n * HELLO_INTERVAL:4.1f} s)", end="", file=sys.stderr)

        hello = self.link.xfer(BROADCAST, C_HELLO, b"",
                               lambda f: f.addr == BROADCAST and f.ctrl == C_HELLO_REPLY and len(f.data) >= 4,
                               tries, HELLO_INTERVAL, "hello (FF B3)", tick)
        if not quiet:
            print("", file=sys.stderr)
        clock = hello.data[:4]
        self.link.trace.note(f"watch answered, clock {hexs(clock)}")
        ua = self.link.xfer(BROADCAST, C_CONNECT, clock + bytes((ASSIGNED_ADDR,)),
                            lambda f: f.ctrl == C_UA, CTRL_TRIES, CTRL_TIMEOUT, "connect (FF 93)")
        self.addr = ua.addr
        self.link.trace.note(f"connected, watch uses address {self.addr:02X}")
        adr = self.addr
        # the watch repeats its 63 a few times; xfer reads past them to the 01
        self.link.xfer(adr, C_READY, b"", lambda f: f.addr == adr and f.ctrl == C_READY_REPLY,
                       CTRL_TRIES, CTRL_TIMEOUT, "ready (11)")
        return clock

    def disconnect(self, tries: int = DISC_TRIES) -> None:
        if self.addr is None:
            return
        self.link.xfer(self.addr, C_DISC, b"", lambda f: f.ctrl == C_UA, tries, CTRL_TIMEOUT, "disconnect (53)")
        self.addr = None
        self.link.trace.note("disconnected cleanly")

    def close_transfer(self, packets: int, tries: int = DISC_TRIES) -> None:
        adr = self.addr
        ack = lambda f: (f.ctrl & 0x0F) == 0x01  # noqa: E731
        try:
            self.link.xfer(adr, close_ctrl(packets), bytes((0x06,)), ack, tries, CTRL_TIMEOUT, "end of transfer")
        except LinkError:
            self.link.xfer(adr, C_CLOSE_FALLBACK, bytes((0x06,)), ack, tries, CTRL_TIMEOUT, "end of transfer (54 06)")
        self.disconnect(tries)

    def download_all(self, expect: Optional[int] = None, partial: Optional[bytearray] = None):
        """Returns (records, trailing_bytes, count, record_size). Data so far is kept in `partial`."""
        adr = self.addr
        assert adr is not None, "connect first"
        lk = self.link
        lk.xfer(adr, C_REQ_ALL, bytes((0x01,)), lambda f: f.ctrl == C_REQ_ALL_REPLY,
                CTRL_TRIES, CTRL_TIMEOUT, "request all (10 01)")
        hdr = lk.xfer(adr, C_READY, b"", lambda f: f.ctrl == C_HEADER_REPLY and len(f.data) >= 5,
                      CTRL_TRIES, CTRL_TIMEOUT, "header poll (11)").data
        size, count = hdr[2] << 8 | hdr[3], hdr[4]
        lk.trace.note(f"header {hexs(hdr)} -> {count} photo(s) x {size} bytes")
        if size != RECORD_SIZE:
            lk.trace.note(f"WARNING: record size {size} != {RECORD_SIZE}; decoding may be off")
        if expect is not None:
            lk.trace.note(f"overriding photo count {count} -> {expect}")
            count = expect
        print(f"watch reports {count} photo(s)", file=sys.stderr)
        lk.xfer(adr, C_START, bytes((0x06,)), lambda f: f.ctrl == C_START_REPLY,
                CTRL_TRIES, CTRL_TIMEOUT, "start data (32 06)")

        total = count * size
        buf = partial if partial is not None else bytearray()
        packets, warned, t0 = 0, False, time.monotonic()
        try:
            while len(buf) < total:
                ret = seq_ret(packets)
                f = lk.xfer(adr, seq_get(packets), b"", lambda fr, r=ret: fr.ctrl == r,
                            DATA_TRIES, DATA_TIMEOUT, f"data poll {seq_get(packets):02X} (packet {packets})")
                data = f.data
                if data[:1] == bytes((DATA_PREFIX,)):
                    data = data[1:]
                elif not warned:
                    lk.trace.note(f"note: data packet didn't start with 05 ({hexs(data[:4])})")
                    warned = True
                buf += data
                packets += 1
                done = min(len(buf), total)
                rate = done / max(0.001, time.monotonic() - t0)
                eta = (total - done) / rate if rate else 0
                print(f"\r{done:6d}/{total} bytes  photo {min(count, done // max(1, size) + 1)}/{count}  "
                      f"{rate / 1024:4.2f} KB/s  ~{eta:4.0f} s left ", end="", file=sys.stderr)
        except KeyboardInterrupt:
            # Like open-wqv-link: try once to end the transfer politely, then give up.
            lk.trace.note("cancelled; attempting a clean disconnect")
            try:
                self.close_transfer(packets, tries=1)
            except (LinkError, OSError) as e:
                lk.trace.note(f"disconnect after cancel failed: {e}")
            raise
        print("", file=sys.stderr)
        try:
            self.close_transfer(packets)
        except LinkError as e:
            lk.trace.note(f"WARNING: {e} - keeping the data; the watch leaves COM mode by itself")
            self.addr = None
        return bytes(buf[:total]), bytes(buf[total:]), count, size


# ---------------------------------------------------------------- images

class Photo(NamedTuple):
    index: int
    name: str
    date: Optional[dt.datetime]
    date_bytes: bytes
    pixels: bytes   # 7200 packed 4-bit pixels


def decode_date(d: bytes) -> Optional[dt.datetime]:
    """year-2000, month 1-12, day, HOUR, MINUTE (hour/minute order verified by open-wqv-link)."""
    try:
        return dt.datetime(2000 + d[0], d[1], d[2], d[3], d[4])
    except (ValueError, IndexError):
        return None


def decode_records(raw: bytes) -> List[Photo]:
    photos = []
    for k in range(len(raw) // RECORD_SIZE):
        rec = raw[k * RECORD_SIZE:(k + 1) * RECORD_SIZE]
        name = "".join(chr(b) if 0x20 <= b < 0x7F else "?" if b >= 0x80 else " "
                       for b in rec[:NAME_LEN]).strip(" ")
        date_bytes = rec[NAME_LEN:NAME_LEN + DATE_LEN]
        photos.append(Photo(k + 1, name, decode_date(date_bytes), bytes(date_bytes),
                            bytes(rec[NAME_LEN + DATE_LEN:])))
    return photos


def to_grey(photo: Photo, swap_nibbles: bool = False, invert: bool = False) -> bytes:
    """120*120 8-bit grey, row-major. Low nibble = left pixel; 0 = white, 15 = black."""
    lut_w = bytes(255 - 17 * v for v in range(16))
    lut = bytes(17 * v for v in range(16)) if invert else lut_w
    out = bytearray(IMG * IMG)
    for j, b in enumerate(photo.pixels[:PIXEL_BYTES]):
        left, right = b & 0x0F, b >> 4
        if swap_nibbles:
            left, right = right, left
        out[2 * j], out[2 * j + 1] = lut[left], lut[right]
    return bytes(out)


def png_bytes(grey: bytes, w: int, h: int, scale: int = 1, text: Optional[dict] = None) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    rows = []
    for y in range(h):
        row = grey[y * w:(y + 1) * w]
        if scale > 1:
            row = bytes(p for p in row for _ in range(scale))
        rows.extend([b"\x00" + row] * scale)
    out = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w * scale, h * scale, 8, 0, 0, 0, 0))
    for k, v in (text or {}).items():
        out += chunk(b"tEXt", k.encode("latin-1") + b"\x00" + v.encode("latin-1", "replace"))
    return out + chunk(b"IDAT", zlib.compress(b"".join(rows), 6)) + chunk(b"IEND", b"")


def safe_name(s: str) -> str:
    s = re.sub(r"[^A-Za-z0-9 ._-]+", "_", s).strip(" ._")
    return s or "untitled"


def save_photos(photos: List[Photo], out_dir: str, scale: int = 1, swap_nibbles: bool = False,
                invert: bool = False) -> List[str]:
    os.makedirs(out_dir, exist_ok=True)
    paths = []
    for p in photos:
        text = {"Title": p.name or f"WQV-1 photo {p.index}", "Software": "wqv1link.py",
                "Source": "Casio WQV-1", "WQV date bytes": hexs(p.date_bytes)}
        if p.date:
            text["Creation Time"] = p.date.strftime("%Y-%m-%d %H:%M")
        stamp = p.date.strftime("%Y%m%d-%H%M") if p.date else "nodate"
        fname = f"{p.index:03d} {stamp} {safe_name(p.name)}.png"
        path = os.path.join(out_dir, fname)
        with open(path, "wb") as fh:
            fh.write(png_bytes(to_grey(p, swap_nibbles, invert), IMG, IMG, scale, text))
        if p.date:  # so Finder and Photos sort by the time the picture was taken
            t = time.mktime(p.date.timetuple())
            os.utime(path, (t, t))
        paths.append(path)
    return paths


# ---------------------------------------------------------------- commands

def cmd_ports(_args) -> int:
    try:
        from serial.tools import list_ports
    except ImportError:
        sys.exit("pyserial is missing:  python3 -m pip install pyserial")
    ports = sorted(list_ports.comports(), key=lambda p: p.device)
    if not ports:
        print("no serial ports found - is the USB-serial adapter plugged in (and its driver installed)?")
    for p in ports:
        hint = "  <- try this one" if re.search(r"usbserial|usbmodem|PL2303|wchusbserial|ttyUSB", p.device) else ""
        print(f"{p.device:32s} {p.description or ''}{hint}")
    return 0


def _trace(args) -> Trace:
    """Every port command keeps a log: --log, or wqv-logs/<command>-<timestamp>.log."""
    path = args.log or _unique_path(os.path.join("wqv-logs", f"{args.cmd}-{time.strftime('%Y%m%d-%H%M%S')}"), ".log")
    return Trace(args.verbose, path)


def _unique_path(stem: str, suffix: str = "") -> str:
    """stem+suffix, or stem-2+suffix, stem-3+suffix ... whichever does not exist yet."""
    path, n = stem + suffix, 1
    while os.path.exists(path):
        n += 1
        path = f"{stem}-{n}{suffix}"
    return path


def _open(args, trace: Trace):
    trace.note(f"open {args.port} 115200 8N1 dtr={not args.no_dtr} rts={not args.no_rts} settle={args.settle}")
    return open_port(args.port, dtr=not args.no_dtr, rts=not args.no_rts, settle=args.settle)


def _close(port) -> None:
    try:
        port.close()
    except OSError:
        pass        # device already gone (cable pulled)


def cmd_sniff(args) -> int:
    trace = _trace(args)
    port = _open(args, trace)
    parser = FrameParser(lambda s: print(f"  # {s}"))
    print("listening; Ctrl+C to stop. A TV remote aimed at the adapter should produce bytes.")
    total = 0
    try:
        while True:
            b = port.read(max(1, port.in_waiting))
            if b:
                total += len(b)
                trace.recv(b)
                print(f"{time.strftime('%H:%M:%S')} < {hexs(b)}")
                for f in parser.feed(b):
                    print(f"  frame {f}")
    except KeyboardInterrupt:
        print(f"\n{total} byte(s) received")
    finally:
        trace.note(f"{total} byte(s) received")
        _close(port)
        trace.save()
    return 0


def cmd_blast(args) -> int:
    trace = _trace(args)
    port = _open(args, trace)
    print(f"sending 0x00 bytes for {args.seconds} s; point a phone's FRONT camera at the adapter")
    end, sent = time.monotonic() + args.seconds, 0
    try:
        while time.monotonic() < end:
            sent += port.write(b"\x00" * 1024) or 0
    except KeyboardInterrupt:
        pass
    finally:
        trace.note(f"blast: wrote {sent} zero bytes")
        _close(port)
        trace.save()
    return 0


def cmd_echo(args) -> int:
    trace = _trace(args)
    port = _open(args, trace)
    link = Link(port, trace)
    n, got_bytes, echoes, other = args.count, 0, 0, 0
    print(f"sending {n} hello frames. Hold a mirror or white card 2-5 cm in front of the adapter.")
    try:
        for _ in range(n):
            link.send(BROADCAST, C_HELLO)
            deadline = time.monotonic() + 0.2
            while time.monotonic() < deadline:
                b = port.read(max(1, port.in_waiting))
                if b:
                    got_bytes += len(b)
                    trace.recv(b)
                    for f in link.parser.feed(b):
                        if f == link.last_sent:
                            echoes += 1
                        else:
                            other += 1
                            print(f"  other frame: {f}")
    finally:
        _close(port)
    summary = f"{echoes}/{n} frames came back intact, {got_bytes} byte(s) received in total, {other} other frame(s)"
    trace.note(summary)
    print(summary)
    if got_bytes == 0:
        print("nothing at all came back: check adapter power (DTR/RTS), the cable, and try `sniff` with a TV remote")
    elif echoes == 0:
        print("bytes arrived but no clean echo: alignment/distance, or the adapter isn't at 115200")
    trace.save()
    return 0


def cmd_ping(args) -> int:
    trace = _trace(args)
    port = _open(args, trace)
    try:
        sess = Session(Link(port, trace))
        clock = sess.connect(wait=args.wait)
        hh, mm, ss, ff = clock
        print(f"watch says hello: clock {hh:02d}:{mm:02d}:{ss:02d} +{ff}/256 s, address {sess.addr:02X}")
        try:
            sess.disconnect()
            print("disconnected cleanly")
        except LinkError as e:
            # Seen on a real watch: it ignores a bare 53 straight after connecting
            # and stays on "REMOTE" until it times out. The link itself works.
            trace.note(f"WARNING: {e}")
            print("connected OK, but the watch did not answer the disconnect; it will leave COM mode by itself")
        return 0
    except (LinkError, OSError, KeyboardInterrupt) as e:
        print(f"\nfailed: {_why(e)}", file=sys.stderr)
        trace.note(f"failed: {_why(e)}")
        return 1
    finally:
        _close(port)
        trace.save()


def _why(e: BaseException) -> str:
    if isinstance(e, KeyboardInterrupt):
        return "cancelled"
    return f"{type(e).__name__}: {e}" if not isinstance(e, LinkError) else str(e)


def cmd_download(args) -> int:
    # A fresh folder per run (never reused), so an earlier dump.bin is never overwritten.
    run_dir = _unique_path(os.path.join(args.out, time.strftime("%Y%m%d-%H%M%S")))
    os.makedirs(run_dir)
    trace = Trace(args.verbose, os.path.join(run_dir, "session.log"))
    port = _open(args, trace)
    partial = bytearray()
    try:
        sess = Session(Link(port, trace))
        sess.connect(wait=args.wait)
        records, extra, count, size = sess.download_all(args.expect, partial)
    except (Exception, KeyboardInterrupt) as e:
        # Anything at all (watch gone quiet, cable pulled, Ctrl+C, a bug): keep what arrived.
        print(f"\nfailed: {_why(e)}", file=sys.stderr)
        trace.note(f"failed: {_why(e)}")
        if partial:
            with open(os.path.join(run_dir, "partial.bin"), "wb") as fh:
                fh.write(partial)
            trace.note(f"kept {len(partial)} bytes in partial.bin")
            saved = save_photos(decode_records(bytes(partial)), run_dir, args.scale, args.swap_nibbles, args.invert)
            print(f"kept {len(partial)} bytes in partial.bin; {len(saved)} whole photo(s) saved to {run_dir}",
                  file=sys.stderr)
        if not isinstance(e, (LinkError, OSError, KeyboardInterrupt)):
            raise     # a bug: the data is safe, now show the traceback
        return 1
    finally:
        _close(port)
        trace.save()

    with open(os.path.join(run_dir, "dump.bin"), "wb") as fh:
        fh.write(records)
    if extra:
        with open(os.path.join(run_dir, "extra.bin"), "wb") as fh:
            fh.write(extra)
    photos = decode_records(records)
    save_photos(photos, run_dir, args.scale, args.swap_nibbles, args.invert)
    print(f"saved {len(photos)} photo(s) to {run_dir}")
    return 0


def cmd_decode(args) -> int:
    with open(args.file, "rb") as fh:
        raw = fh.read()
    photos = decode_records(raw)
    out = args.out or os.path.join(os.path.dirname(os.path.abspath(args.file)), "decoded")
    save_photos(photos, out, args.scale, args.swap_nibbles, args.invert)
    left = len(raw) % RECORD_SIZE
    print(f"decoded {len(photos)} photo(s) into {out}" + (f" ({left} trailing bytes ignored)" if left else ""))
    for p in photos:
        print(f"  {p.index:3d}  {p.date or hexs(p.date_bytes):>19}  {p.name!r}")
    return 0


def main(argv: Optional[List[str]] = None) -> int:
    ap = argparse.ArgumentParser(description="Casio WQV-1 photo downloader for a serial IR adapter")
    sub = ap.add_subparsers(dest="cmd", required=True)

    def port_opts(p):
        p.add_argument("-p", "--port", required=True, help="e.g. /dev/cu.usbserial-1410")
        p.add_argument("-v", "--verbose", action="store_true", help="print every byte sent and received")
        p.add_argument("--log", help="byte trace file (default wqv-logs/<command>-<time>.log; "
                                     "download always writes session.log in its run folder)")
        p.add_argument("--no-dtr", action="store_true", help="leave DTR low (adapter power experiments)")
        p.add_argument("--no-rts", action="store_true", help="leave RTS low (adapter power experiments)")
        p.add_argument("--settle", type=float, default=0.3, help="seconds to wait after opening (default 0.3)")
        p.add_argument("--wait", type=float, help="seconds to keep sending hellos (default 30)")

    def image_opts(p):
        p.add_argument("--scale", type=int, default=1, choices=(1, 2, 4, 8), help="enlarge PNGs (nearest neighbour)")
        p.add_argument("--swap-nibbles", action="store_true", help="high nibble = left pixel (if photos look jagged)")
        p.add_argument("--invert", action="store_true", help="0 = black instead of white")

    sub.add_parser("ports", help="list serial ports").set_defaults(fn=cmd_ports)
    p = sub.add_parser("sniff", help="print raw received bytes"); port_opts(p); p.set_defaults(fn=cmd_sniff)
    p = sub.add_parser("blast", help="flash the IR LED"); port_opts(p)
    p.add_argument("--seconds", type=float, default=10); p.set_defaults(fn=cmd_blast)
    p = sub.add_parser("echo", help="send frames, count reflections"); port_opts(p)
    p.add_argument("--count", type=int, default=20); p.set_defaults(fn=cmd_echo)
    p = sub.add_parser("ping", help="handshake with the watch"); port_opts(p); p.set_defaults(fn=cmd_ping)
    p = sub.add_parser("download", help="download every photo"); port_opts(p); image_opts(p)
    p.add_argument("--out", default="wqv-photos", help="output root (default ./wqv-photos)")
    p.add_argument("--expect", type=int, help="override the photo count the watch reports")
    p.set_defaults(fn=cmd_download)
    p = sub.add_parser("decode", help="dump.bin -> PNGs"); image_opts(p)
    p.add_argument("file"); p.add_argument("--out"); p.set_defaults(fn=cmd_decode)

    args = ap.parse_args(argv)
    try:
        return args.fn(args)
    except LinkError as e:
        print(f"error: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
