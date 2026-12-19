"""End-to-end tests: wqv1link.py talking to fake_watch.py over a real pty."""

import os
import random
import struct
import sys
import zlib

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import fake_watch as fw  # noqa: E402
import wqv1link as wl  # noqa: E402


@pytest.fixture(autouse=True)
def fast_timeouts(monkeypatch):
    # Real values are 0.2 / 0.5 / 1.0 s; shrink them so retries don't take minutes.
    monkeypatch.setattr(wl, "HELLO_INTERVAL", 0.05)
    monkeypatch.setattr(wl, "CTRL_TIMEOUT", 0.15)
    monkeypatch.setattr(wl, "DATA_TIMEOUT", 0.2)


def photos(n):
    return [fw.make_record(i + 1, name=f"PIC{i + 1}", date=(1, 2, 3 + i, 14, 30 + i)) for i in range(n)]


def run(*argv):
    return wl.main([str(a) for a in argv])


def download(watch, out, *extra):
    return run("download", "-p", watch.port, "--settle", "0", "--out", out, *extra)


def run_dirs(out):
    return sorted(os.path.join(out, d) for d in os.listdir(out))


def only_run_dir(out):
    dirs = run_dirs(out)
    assert len(dirs) == 1, dirs
    return dirs[0]


def pngs(d):
    return sorted(f for f in os.listdir(d) if f.endswith(".png"))


def read_png_grey(path):
    """Minimal decoder for the 8-bit greyscale, filter-0 PNGs wqv1link writes."""
    raw = open(path, "rb").read()
    pos, idat, w = 8, b"", 0
    while pos < len(raw):
        n, = struct.unpack(">I", raw[pos:pos + 4])
        tag, data = raw[pos + 4:pos + 8], raw[pos + 8:pos + 8 + n]
        if tag == b"IHDR":
            w, h = struct.unpack(">II", data[:8])
        elif tag == b"IDAT":
            idat += data
        pos += 12 + n
    rows = zlib.decompress(idat)
    return [rows[y * (w + 1) + 1:(y + 1) * (w + 1)] for y in range(h)]


# ---------------------------------------------------------------- framing / numbering

def test_hello_frame_bytes():
    assert wl.build_frame(0xFF, 0xB3) == bytes.fromhex("C0 FF B3 01 B2 C1")


def test_framing_matches_independent_copy_and_roundtrips():
    rng = random.Random(1)
    for _ in range(500):
        data = bytes(rng.choice([0xC0, 0xC1, 0x7D, 0x00, 0xFF, rng.randrange(256)]) for _ in range(rng.randrange(140)))
        addr, ctrl = rng.randrange(256), rng.randrange(256)
        raw = wl.build_frame(addr, ctrl, data)
        assert raw == fw.frame(addr, ctrl, data)
        assert raw.count(0xC0) == 1 and raw.count(0xC1) == 1
        assert wl.FrameParser().feed(b"\x00junk" + raw) == [wl.Frame(addr, ctrl, data)]


def test_sequence_numbers_match_groeber():
    assert [wl.seq_get(i) for i in range(9)] == [0x31, 0x51, 0x71, 0x91, 0xB1, 0xD1, 0xF1, 0x11, 0x31]
    assert [wl.seq_ret(i) for i in range(9)] == [0x42, 0x44, 0x46, 0x48, 0x4A, 0x4C, 0x4E, 0x40, 0x42]
    # one photo = 57 packets -> 0x54, the close in Groeber's capture
    assert wl.close_ctrl(-(-wl.RECORD_SIZE // 128)) == 0x54


# ---------------------------------------------------------------- downloads

def check_clean(watch, out, n):
    d = only_run_dir(out)
    dump = open(os.path.join(d, "dump.bin"), "rb").read()
    assert dump == watch.payload[:n * wl.RECORD_SIZE]
    assert not os.path.exists(os.path.join(d, "partial.bin"))
    assert len(pngs(d)) == n
    assert os.path.exists(os.path.join(d, "session.log"))
    return d


def test_clean_download(tmp_path):
    recs = photos(3)
    with fw.FakeWatch(recs) as w:
        assert download(w, tmp_path) == 0
        d = check_clean(w, tmp_path, 3)
        assert w.disconnected
        ctrls = w.ctrls()
        assert ctrls[:5] == [0xB3, 0x93, 0x11, 0x10, 0x11]
        assert ctrls[-2:] == [wl.close_ctrl(w.packets_sent), 0x53]
    names = pngs(d)
    assert names[0] == "001 20010203-1430 PIC1.png"
    assert names[2] == "003 20010205-1432 PIC3.png"


def test_pixel_order_and_shades(tmp_path):
    with fw.FakeWatch(photos(1)) as w:
        assert download(w, tmp_path) == 0
    d = only_run_dir(tmp_path)
    img = read_png_grey(os.path.join(d, pngs(d)[0]))
    rec = photos(1)[0]
    assert len(img) == 120 and len(img[0]) == 120
    for y in (0, 59, 119):
        assert img[y][0] == 0 and img[y][1] == 255       # black then white at the left edge
        for x in range(120):
            assert img[y][x] == 255 - 17 * fw.pixel(rec, x, y)


@pytest.mark.parametrize("opts", [
    fw.Options(latency=0.05, ua_repeats=4, ignore_hellos=5),
    fw.Options(drop_every=7),
    fw.Options(corrupt_every=5),
    fw.Options(echo=True),
    fw.Options(echo=True, drop_every=11, corrupt_every=13, ua_repeats=3, latency=0.01),
    fw.Options(watch_address=0x05),
], ids=["slow-repeats-ignored-hellos", "drops", "bad-checksums", "echo", "everything", "other-address"])
def test_download_survives_link_trouble(tmp_path, opts):
    with fw.FakeWatch(photos(2), opts) as w:
        assert download(w, tmp_path) == 0
        check_clean(w, tmp_path, 2)


def test_close_falls_back_to_literal_54(tmp_path):
    with fw.FakeWatch(photos(3), fw.Options(reject_computed_close=True)) as w:
        assert download(w, tmp_path) == 0
        check_clean(w, tmp_path, 3)
        assert wl.close_ctrl(w.packets_sent) != 0x54
        assert 0x54 in w.ctrls() and w.disconnected


def test_unanswered_close_keeps_data(tmp_path):
    with fw.FakeWatch(photos(2), fw.Options(ignore_disconnect=True)) as w:
        assert download(w, tmp_path) == 0
        check_clean(w, tmp_path, 2)


def test_trailing_bytes_go_to_extra_bin(tmp_path):
    with fw.FakeWatch(photos(1), fw.Options(extra=b"\xAA" * 300)) as w:
        assert download(w, tmp_path) == 0
        d = check_clean(w, tmp_path, 1)
    extra = open(os.path.join(d, "extra.bin"), "rb").read()
    # 1 record = 57 packets = 7296 bytes; 67 of the padding ride in the last packet
    assert extra == b"\xAA" * (57 * 128 - wl.RECORD_SIZE)


def test_empty_watch(tmp_path):
    with fw.FakeWatch([]) as w:
        assert download(w, tmp_path) == 0
        assert w.disconnected
    d = only_run_dir(tmp_path)
    assert open(os.path.join(d, "dump.bin"), "rb").read() == b""


def test_count_byte_of_01_and_expect_override(tmp_path):
    # Groeber's capture shows 01 as the last header byte for "all images";
    # if a real watch does that, --expect gets everything anyway.
    with fw.FakeWatch(photos(3), fw.Options(header_count=1)) as w:
        assert download(w, tmp_path / "a") == 0
        assert len(pngs(only_run_dir(tmp_path / "a"))) == 1
    with fw.FakeWatch(photos(3), fw.Options(header_count=1)) as w:
        assert download(w, tmp_path / "b", "--expect", 3) == 0
        check_clean(w, tmp_path / "b", 3)


# ---------------------------------------------------------------- salvage

def check_partial(watch, out, whole):
    d = only_run_dir(out)
    assert not os.path.exists(os.path.join(d, "dump.bin"))
    partial = open(os.path.join(d, "partial.bin"), "rb").read()
    assert len(partial) > 0 and partial == watch.payload[:len(partial)]
    assert len(pngs(d)) == whole == len(partial) // wl.RECORD_SIZE
    assert os.path.exists(os.path.join(d, "session.log"))
    return partial


def test_watch_goes_silent_mid_transfer(tmp_path):
    with fw.FakeWatch(photos(3), fw.Options(silent_after_packets=100)) as w:
        assert download(w, tmp_path) == 1
        partial = check_partial(w, tmp_path, whole=1)
    assert len(partial) == 100 * 128


def test_usb_unplugged_mid_transfer(tmp_path):
    with fw.FakeWatch(photos(3), fw.Options(hangup_after_packets=130)) as w:
        assert download(w, tmp_path) == 1
        partial = check_partial(w, tmp_path, whole=2)
    assert len(partial) == 130 * 128


def test_ctrl_c_mid_transfer(tmp_path, monkeypatch, capsys):
    real = wl.Link.xfer
    polls = []

    def xfer(self, addr, ctrl, *a, **kw):
        if (ctrl & 0x1F) == 0x11:          # ready, header and data polls
            polls.append(ctrl)
            if len(polls) == 70:           # Ctrl+C partway through photo 2
                raise KeyboardInterrupt
        return real(self, addr, ctrl, *a, **kw)

    monkeypatch.setattr(wl.Link, "xfer", xfer)
    with fw.FakeWatch(photos(2)) as w:
        assert download(w, tmp_path) == 1
        check_partial(w, tmp_path, whole=1)
        assert w.disconnected              # the one polite close attempt got through
    assert "failed: cancelled" in capsys.readouterr().err


def test_two_runs_never_share_a_folder(tmp_path):
    # Two downloads in the same second must not overwrite each other's dump.bin.
    for _ in range(2):
        with fw.FakeWatch(photos(1)) as w:
            assert download(w, tmp_path) == 0
    dirs = run_dirs(tmp_path)
    assert len(dirs) == 2
    for d in dirs:
        assert os.path.getsize(os.path.join(d, "dump.bin")) == wl.RECORD_SIZE


def test_decode_command_matches_download(tmp_path):
    with fw.FakeWatch(photos(2)) as w:
        assert download(w, tmp_path / "dl") == 0
    d = only_run_dir(tmp_path / "dl")
    assert run("decode", os.path.join(d, "dump.bin"), "--out", tmp_path / "dec") == 0
    assert pngs(tmp_path / "dec") == pngs(d)


# ---------------------------------------------------------------- diagnostics

def test_ping(tmp_path, capsys):
    log = tmp_path / "ping.log"
    with fw.FakeWatch(photos(1), fw.Options(echo=True, ua_repeats=3)) as w:
        assert run("ping", "-p", w.port, "--settle", "0", "--log", log) == 0
        assert w.disconnected
        assert w.ctrls() == [0xB3, 0x93, 0x11, 0x53]
    assert "clock 12:36:59" in capsys.readouterr().out
    assert "> C0 FF B3 01 B2 C1" in log.read_text()


def test_ping_when_watch_ignores_bare_disconnect(tmp_path, capsys):
    # What the real watch did on 2026-12-19: hello, connect and ready all fine, 53 unanswered.
    with fw.FakeWatch(photos(1), fw.Options(ignore_disconnect=True, ua_repeats=2)) as w:
        assert run("ping", "-p", w.port, "--settle", "0", "--log", tmp_path / "p.log") == 0
        assert w.ctrls()[-3:] == [0x53] * 3
    assert "did not answer the disconnect" in capsys.readouterr().out


def test_ping_with_no_watch_fails_cleanly(tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(wl, "HELLO_TRIES", 5)
    with fw.FakeWatch(photos(1), fw.Options(ignore_hellos=10 ** 6)) as w:
        assert run("ping", "-p", w.port, "--settle", "0", "--log", tmp_path / "p.log") == 1
    assert "no valid reply to hello" in capsys.readouterr().err


def test_echo_command_counts_reflections(tmp_path, capsys):
    with fw.FakeWatch([], fw.Options(echo=True, ignore_hellos=10 ** 6)) as w:
        assert run("echo", "-p", w.port, "--settle", "0", "--count", 5, "--log", tmp_path / "e.log") == 0
    assert "5/5 frames came back intact" in capsys.readouterr().out


def test_lost_usb_packets_retry_fast_with_real_timeouts(tmp_path, monkeypatch):
    # Real hardware on 2026-12-19: ~70% of data replies lost a whole 62-byte FTDI USB
    # packet. With the real 1 s data timeout, retrying only on timeout gave ~0.4
    # packets/s and gave up after 8 damaged tries. Damaged replies must be retried at once.
    monkeypatch.setattr(wl, "HELLO_INTERVAL", 0.200)
    monkeypatch.setattr(wl, "CTRL_TIMEOUT", 0.500)
    monkeypatch.setattr(wl, "DATA_TIMEOUT", 1.000)
    opts = fw.Options(usb_loss_every=2, corrupt_every=3, latency=0.02)   # 2 of every 3 replies damaged
    import time
    t0 = time.monotonic()
    with fw.FakeWatch(photos(1), opts) as w:
        assert download(w, tmp_path) == 0
        check_clean(w, tmp_path, 1)
    assert time.monotonic() - t0 < 20     # ~57 packets x ~3 tries x ~0.1 s; timeout-only would be ~110 s


def test_echo_is_not_mistaken_for_damage(tmp_path, monkeypatch):
    # An optical echo arrives before the watch's reply; it must not trigger a fast resend.
    with fw.FakeWatch(photos(1), fw.Options(echo=True, latency=0.12)) as w:
        assert download(w, tmp_path) == 0
        check_clean(w, tmp_path, 1)
        polls = [c for c in w.ctrls() if c & 0x1F == 0x11]
    assert len(polls) == len(set(range(len(polls)))) and len(polls) <= 57 + 3
