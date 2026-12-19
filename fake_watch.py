#!/usr/bin/env python3
"""
fake_watch.py - a simulated Casio WQV-1 on a pseudo-terminal, for testing
wqv1link.py without the real watch.

Modeled on FakeWatchTransport.cs from open-wqv-link (MIT). The fake opens a pty
pair; wqv1link.py opens the slave side (/dev/ttysNNN) as if it were the
USB-serial adapter, and the fake answers on the master side the way the watch
behind the Casio IR adapter would.

It deliberately keeps its own framing code instead of importing wqv1link's, so a
framing bug in the script cannot be hidden by the same bug in the fake.

Read-only, like the real tool: it only implements the watch's side of the
download ("send all images") flow. Upload-to-watch is not simulated.

Run standalone to poke at it by hand:
    python3 fake_watch.py --photos 3 --latency 0.05
    python3 wqv1link.py download -p /dev/ttysNNN     # in another terminal
"""

from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
import os
import select
import threading
import time
import tty
from typing import List, Optional, Sequence, Tuple

BOF, EOF, ESC = 0xC0, 0xC1, 0x7D
RECORD_SIZE, NAME_LEN, IMG = 0x1C3D, 24, 120
PIXEL_BYTES = IMG * IMG // 2


# ---------------------------------------------------------------- framing (independent copy)

def frame(addr: int, ctrl: int, data: bytes = b"") -> bytes:
    body = bytes((addr, ctrl)) + bytes(data)
    ck = sum(body) & 0xFFFF
    body += bytes((ck >> 8, ck & 0xFF))
    out = bytearray((BOF,))
    for b in body:
        out += bytes((ESC, b ^ 0x20)) if b in (BOF, EOF, ESC) else bytes((b,))
    out.append(EOF)
    return bytes(out)


class Parser:
    def __init__(self) -> None:
        self.buf = bytearray()

    def feed(self, chunk: bytes) -> List[Tuple[int, int, bytes]]:
        frames = []
        for b in chunk:
            if b != EOF:
                self.buf.append(b)
                continue
            start = self.buf.rfind(BOF)
            seg, self.buf = bytes(self.buf[start + 1:]) if start >= 0 else b"", bytearray()
            body, esc = bytearray(), False
            for x in seg:
                if esc:
                    body.append(x ^ 0x20)
                    esc = False
                elif x == ESC:
                    esc = True
                else:
                    body.append(x)
            if esc or len(body) < 4 or (sum(body[:-2]) & 0xFFFF) != (body[-2] << 8 | body[-1]):
                continue          # the watch silently ignores garbage
            frames.append((body[0], body[1], bytes(body[2:-2])))
        return frames


# ---------------------------------------------------------------- test photos

def make_record(index: int, name: Optional[str] = None,
                date: Tuple[int, int, int, int, int] = (0, 7, 14, 13, 45)) -> bytes:
    """A 7229-byte record whose pixels are easy to check.

    date = (year-2000, month, day, hour, minute), in the watch's own order.
    The picture is asymmetric on purpose: pixel (x, y) has value
    (x // 8 + index) & 15, except that the first pixel of each row is 15 (black)
    and the second is 0 (white). A swapped nibble order shows up at once.
    """
    name = name if name is not None else f"PHOTO {index}"
    rec = bytearray(name.encode("ascii")[:NAME_LEN].ljust(NAME_LEN, b" "))
    rec += bytes(date)
    for y in range(IMG):
        for x in range(0, IMG, 2):
            left = 15 if x == 0 else (x // 8 + index + y // 30) & 15
            right = 0 if x == 0 else ((x + 1) // 8 + index + y // 30) & 15
            rec.append(left | (right << 4))       # LOW nibble = left pixel
    assert len(rec) == RECORD_SIZE
    return bytes(rec)


def pixel(record: bytes, x: int, y: int) -> int:
    b = record[NAME_LEN + 5 + (y * IMG + x) // 2]
    return (b >> 4) if x & 1 else (b & 0x0F)


# ---------------------------------------------------------------- the watch

@dataclasses.dataclass
class Options:
    packet_size: int = 128            # image bytes per data packet (real watch: 128)
    latency: float = 0.0              # seconds before each reply goes out
    drop_every: int = 0               # drop every n-th reply (0 = never); counts all replies
    corrupt_every: int = 0            # break the checksum of every n-th reply
    usb_loss_every: int = 0           # cut a 62-byte slice out of every n-th reply, like the
                                      # lost FTDI USB packets seen on real hardware
    echo: bool = False                # reflect every host frame back, like IR bouncing off a surface
    ua_repeats: int = 1               # times the 63 connect reply is sent (real watch repeats it)
    ignore_hellos: int = 0            # hellos to ignore before answering
    watch_address: Optional[int] = None   # None = take the address offered
    clock: bytes = b"\x0c\x24\x3b\xa8"    # hh mm ss 1/256s in the hello reply
    extra: bytes = b""                # bytes sent after the last record
    reject_computed_close: bool = False   # only accept the literal 54 06 close
    ignore_disconnect: bool = False   # never answer the close / 53 frames
    silent_after_packets: Optional[int] = None  # stop answering once this many packets went out
    hangup_after_packets: Optional[int] = None  # close the pty (like pulling the USB plug)
    header_count: Optional[int] = None    # override the count byte in the header (Groeber shows 01)


class FakeWatch:
    """A WQV-1 behind a pty. Use as a context manager; `.port` is the path to open."""

    def __init__(self, records: Sequence[bytes], opts: Optional[Options] = None):
        self.opts = opts or Options()
        self.count = len(records)
        self.payload = b"".join(records) + self.opts.extra
        self.master, self.slave = os.openpty()
        tty.setraw(self.slave)
        self.port = os.ttyname(self.slave)
        self.parser = Parser()
        self.host_frames: List[Tuple[int, int, bytes]] = []
        self.packets_sent = 0
        self.state = "idle"
        self.addr = 0
        self.hellos = 0
        self.replies = 0
        self.packet = 0               # index of the packet the watch sends next
        self.packet_sent = False
        self.outbox: List[Tuple[float, bytes]] = []
        self.last_ready = 0.0
        self.hung_up = False
        self._stop = threading.Event()
        self._lock = threading.Lock()
        self._thread = threading.Thread(target=self._run, daemon=True)

    # ---- lifecycle
    def __enter__(self) -> "FakeWatch":
        self._thread.start()
        return self

    def __exit__(self, *exc) -> None:
        self.close()

    def close(self) -> None:
        self._stop.set()
        self._thread.join(2)
        for fd in (self.master, self.slave):
            try:
                os.close(fd)
            except OSError:
                pass

    @property
    def disconnected(self) -> bool:
        return self.state == "disconnected"

    def ctrls(self) -> List[int]:
        return [c for _, c, _ in self.host_frames]

    # ---- I/O loop
    def _run(self) -> None:
        while not self._stop.is_set() and not self.hung_up:
            with self._lock:
                now = time.monotonic()
                while self.outbox and self.outbox[0][0] <= now:
                    _, data = self.outbox.pop(0)
                    try:
                        os.write(self.master, data)
                    except OSError:
                        return
                wait = min(0.01, max(0.0, self.outbox[0][0] - now)) if self.outbox else 0.01
            r, _, _ = select.select([self.master], [], [], wait)
            if r:
                try:
                    chunk = os.read(self.master, 4096)
                except OSError:
                    continue      # no slave opened yet / slave closed: keep waiting
                with self._lock:
                    for f in self.parser.feed(chunk):
                        self.host_frames.append(f)
                        if self.opts.echo:
                            self._enqueue(frame(*f), 0.0)
                        self._handle(*f)

    def _hangup(self) -> None:
        self.hung_up = True
        try:
            os.close(self.master)
        except OSError:
            pass

    def _enqueue(self, data: bytes, delay: float) -> None:
        # one serial line: nothing overtakes what was queued earlier
        ready = max(time.monotonic() + delay, self.last_ready)
        self.last_ready = ready
        self.outbox.append((ready, data))

    def _reply(self, ctrl: int, data: bytes = b"", addr: Optional[int] = None, extra_delay: float = 0.0) -> None:
        self.replies += 1
        o = self.opts
        if o.drop_every and self.replies % o.drop_every == 0:
            return
        raw = bytearray(frame(self.addr if addr is None else addr, ctrl, data))
        if o.corrupt_every and self.replies % o.corrupt_every == 0:
            raw[-2] ^= 0x01
        if o.usb_loss_every and self.replies % o.usb_loss_every == 0:
            cut = (self.replies * 7) % max(1, len(raw) - 62) if len(raw) > 62 else 0
            raw = raw[:cut] + raw[cut + 62:]
        self._enqueue(bytes(raw), o.latency + extra_delay)

    # ---- protocol (watch side, download only)
    def _handle(self, addr: int, ctrl: int, d: bytes) -> None:
        o = self.opts
        if addr == 0xFF and ctrl == 0xB3:
            self.hellos += 1
            if self.hellos > o.ignore_hellos and self.state in ("idle", "disconnected"):
                self._reply(0xA3, o.clock, addr=0xFF)
            return
        if addr == 0xFF and ctrl == 0x93 and len(d) >= 5:
            self.addr = o.watch_address if o.watch_address is not None else d[4]
            self.state = "connected"
            for i in range(o.ua_repeats):
                self._reply(0x63, extra_delay=0.02 * i)   # real watch repeats 63 about every 20 ms
            return
        if addr != self.addr or self.state == "idle":
            return
        if self.state == "disconnected" and ctrl != 0x53:
            return
        if o.ignore_disconnect and (ctrl == 0x53 or (ctrl & 0x1F) == 0x14):
            return

        if ctrl == 0x11 and self.state == "connected":
            self._reply(0x01)
        elif ctrl == 0x10 and d == b"\x01":
            self.state = "requested"
            self._reply(0x21)
        elif ctrl == 0x11 and self.state in ("requested", "header"):
            self.state = "header"
            n = o.header_count if o.header_count is not None else self.count
            self._reply(0x20, bytes((0x07, 0xFA, RECORD_SIZE >> 8, RECORD_SIZE & 0xFF, n & 0xFF)))
        elif ctrl == 0x32 and d == b"\x06" and self.state in ("header", "data"):
            self.state, self.packet, self.packet_sent = "data", 0, False
            self._reply(0x41)
        elif ctrl == 0x53:
            self.state = "disconnected"
            self._reply(0x63)
        elif (ctrl & 0x1F) == 0x11 and self.state == "data":
            self._data_poll(ctrl >> 5)
        elif (ctrl & 0x1F) == 0x14 and self.state in ("data", "closing"):
            if o.reject_computed_close and ctrl != 0x54:
                return
            self.state = "closing"
            ns = (ctrl >> 1) & 7
            self._reply((((ns + 1) & 7) << 5) | 0x01)
        # anything else (including upload commands) is ignored

    def _data_poll(self, nr: int) -> None:
        # Nr acknowledging the packet already sent -> move on; a repeated Nr -> resend it
        if self.packet_sent and nr == (self.packet + 2) & 7:
            self.packet += 1
            self.packet_sent = False
        if nr != (self.packet + 1) & 7:
            return
        o = self.opts
        if o.hangup_after_packets is not None and self.packet >= o.hangup_after_packets:
            self._hangup()
            return
        if o.silent_after_packets is not None and self.packet >= o.silent_after_packets:
            return
        start = self.packet * o.packet_size
        chunk = self.payload[start:start + o.packet_size]
        self.packet_sent = True
        self.packets_sent += 1
        self._reply(0x40 | (((self.packet + 1) & 7) << 1), b"\x05" + chunk)


# ---------------------------------------------------------------- CLI

def main() -> None:
    ap = argparse.ArgumentParser(description="simulated WQV-1 on a pty")
    ap.add_argument("--photos", type=int, default=2)
    ap.add_argument("--dump", help="serve the records from this dump.bin instead of test photos")
    for f in dataclasses.fields(Options):
        if f.name in ("clock", "extra"):
            continue
        flag = "--" + f.name.replace("_", "-")
        if f.type in (bool, "bool"):
            ap.add_argument(flag, action="store_true")
        elif "float" in str(f.type):
            ap.add_argument(flag, type=float, default=f.default)
        else:
            ap.add_argument(flag, type=int, default=f.default)
    a = ap.parse_args()
    if a.dump:
        raw = open(a.dump, "rb").read()
        records = [raw[i:i + RECORD_SIZE] for i in range(0, len(raw) - RECORD_SIZE + 1, RECORD_SIZE)]
    else:
        records = [make_record(i + 1, date=(1, 2, 3 + i, 14, 30 + i)) for i in range(a.photos)]
    opts = Options(**{f.name: getattr(a, f.name) for f in dataclasses.fields(Options)
                      if f.name not in ("clock", "extra")})
    with FakeWatch(records, opts) as w:
        print(f"fake WQV-1 with {len(records)} photo(s) listening on {w.port}  (Ctrl+C to stop)", flush=True)
        try:
            while not w.hung_up:
                time.sleep(0.5)
        except KeyboardInterrupt:
            pass
        print(f"\nhost sent {len(w.host_frames)} frame(s); {w.packets_sent} data packet(s) went out")


if __name__ == "__main__":
    main()
