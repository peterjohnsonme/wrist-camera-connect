# Casio WQV-1 infrared protocol

How to download photos from a Casio WQV-1 wrist camera over infrared, written so you can implement
it in any language. Every byte example below comes from a real download: a WQV-1 talking to a Mac
through Casio's PAD-2 adapter and an FTDI USB serial cable, in December 2026.

Labels used throughout:

- **Verified:** seen on a real watch in that download, or in the earlier test runs.
- **From earlier work:** taken from [Gröber's notes](https://www.mgroeber.de/wqvprot.html) or
  [Open WQV Link](https://github.com/JoshuMain/open-wqv-link), and consistent with what we saw, but
  not separately tested.

This document covers downloading only. The watch also accepts uploads (request `10 04`, from
Gröber's notes); nothing here sends it, or anything else that changes or deletes data on the watch.

Contents: [1 Physical link](#1-physical-link) · [2 Frames](#2-frames) · [3 A download, step by step](#3-a-download-step-by-step)
· [4 Timing and retries](#4-timing-and-retries) · [5 Photo records](#5-photo-records)
· [6 Worked example](#6-worked-example-a-real-photo) · [7 Pitfalls](#7-pitfalls)
· [8 Corrections to earlier notes](#8-corrections-to-earlier-notes) · [9 Reference implementation](#9-reference-implementation)

## 1. Physical link

```
WQV-1  ~~infrared~~>  Casio PAD-2  --RS-232-->  USB serial cable  --USB-->  computer
```

| | |
|---|---|
| Serial settings | 115200 baud, 8 data bits, no parity, 1 stop bit, no flow control. **Verified** |
| Adapter power | The PAD-2 takes its power from the **DTR and RTS** lines. Set both on. **Verified** |
| Who talks first | The computer always starts. The watch only ever answers a frame it was sent. **Verified** |
| Echo | The PAD-2 did not echo our own frames back to us. Other infrared adapters may, so ignore any received frame identical to the one you just sent. |

**Use a direct USB connection.** Through a USB dock (three hub levels deep), whole 62-byte USB
packets from the FTDI chip were lost, and about 70% of replies arrived damaged. Plugged straight
into the computer, there were no errors at all. **Verified**

## 2. Frames

Every message in both directions is one frame:

```
C0 | addr | ctrl | data ... | sum-hi | sum-lo | C1
```

| Field | Meaning |
|---|---|
| `C0`, `C1` | Start and end of the frame. |
| `addr` | `FF` (broadcast) until connected, then the address agreed during connection, normally `02`. |
| `ctrl` | What the frame is: see section 3. |
| `data` | Zero or more bytes. |
| `sum` | 16-bit sum of `addr`, `ctrl` and every `data` byte, keeping the low 16 bits, sent high byte first. It is a plain sum, not the IrLAP CRC. |

**Escaping.** After computing the checksum, every byte between `C0` and `C1` (address, control,
data and both checksum bytes) that equals `C0`, `C1` or `7D` is sent as `7D` followed by the byte
XOR `20`. So `C0` → `7D E0`, `C1` → `7D E1`, `7D` → `7D 5D`. Receivers undo this before checking
the sum.

**Example.** The hello frame has address `FF`, control `B3` and no data. `FF + B3 = 01B2`, so:

```
C0 FF B3 01 B2 C1
```

**Receiving.** Replies can be split across several reads, which is normal with USB serial cables.
Keep a buffer, and on each `C1` take the bytes after the most recent `C0`, unescape them, and
check that there are at least 4 bytes and the checksum matches. Throw away anything else. **Verified**

## 3. A download, step by step

On the watch, press MODE to reach **IR**, then choose **COM → PC**. The watch shows REMOTE and
starts listening.

These are the frames from the real download, with timestamps in seconds from opening the port.
`>` is the computer, `<` is the watch.

### 3.1 Hello

Send the hello frame every 200 ms until the watch answers. (The app keeps trying for two
minutes.)

```
0.313 > C0 FF B3 01 B2 C1
0.323 < C0 FF A3 0F 1A 16 04 01 E5 C1          FF A3 + 4 clock bytes
```

The 4 bytes after `A3` are the watch's clock. They look like hours, minutes, seconds and a
fraction: `0F 1A 16` is 15:26:22, close to the time of this download.

### 3.2 Connect

Send the clock bytes back with the address you want the watch to use (`02`):

```
0.323 > C0 FF 93 0F 1A 16 04 02 01 D7 C1       FF 93 + clock + address 02
0.355 < C0 02 63 00 65 C1                      63: accepted, now at address 02
```

From here on, use the address from the watch's reply. The watch repeats its `63` a few times
(two extra here, one of them split across two reads), so keep reading past repeats.

### 3.3 Ready

```
0.355 > C0 02 11 00 13 C1
0.371 < C0 02 63 00 65 C1                      a repeated 63: ignore it
0.859 > C0 02 11 00 13 C1                      no 01 yet, so ask again
0.883 < C0 02 01 00 03 C1                      01: ready
```

### 3.4 Request all photos

```
0.884 > C0 02 10 01 00 13 C1                   10 01: send every photo
0.915 < C0 02 21 00 23 C1                      21: accepted
```

### 3.5 Header

```
0.915 > C0 02 11 00 13 C1
0.931 < C0 02 20 07 FA 1C 3D 06 01 82 C1       20 + 5 header bytes
```

| Header byte | Value | Meaning |
|---|---|---|
| 1–2 | `07 FA` | Unknown. The same in every download from this watch. |
| 3–4 | `1C 3D` | Record size, high byte first: 7229 bytes per photo. **Verified** |
| 5 | `06` | Number of photos on the watch. **Verified:** this watch held 6 photos. |

Expect to receive count × size bytes: 6 × 7229 = 43,374 here.

### 3.6 Start the data

```
0.932 > C0 02 32 06 00 3A C1                   32 06: start
0.963 < C0 02 41 00 43 C1                      41: starting
```

### 3.7 Data packets

Ask for each packet with a poll, and the watch answers with `05` followed by 128 bytes of data.
For packet number *i*, counting from 0:

```
poll  = (((i + 1) mod 8) << 5) | 0x11
reply = 0x40 | (((i + 1) mod 8) << 1)
```

| *i* mod 8 | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| Poll | `31` | `51` | `71` | `91` | `B1` | `D1` | `F1` | `11` |
| Reply | `42` | `44` | `46` | `48` | `4A` | `4C` | `4E` | `40` |

These are IrLAP-style sequence numbers: the poll carries the number of the packet it wants in
bits 7–5, and the reply carries its own number in bits 3–1.

```
0.964 > C0 02 31 00 33 C1                      packet 0, please
1.235 < C0 02 42 05 20 20 20 ... 3A 6C C1      42 + 05 + 128 bytes
1.263 > C0 02 51 00 53 C1                      packet 1
1.294 < C0 02 44 05 EE EE EE ... 53 3E C1
...
23.094 > C0 02 F1 00 F3 C1                     packet 334 (334 mod 8 = 6)
23.164 > C0 02 11 00 13 C1                     packet 335: the numbers wrap round
23.196 < C0 02 40 05 00 00 ...
```

Drop the `05` from each reply and append the other 128 bytes. Stop once you have count × size
bytes. The last packet can run past the end; those extra bytes are not part of any photo. Here
43,374 bytes took 339 packets.

**Lost or damaged replies:** send the same poll again, and the watch resends the same packet.
**Verified** on the dock connection described in section 1, where most replies needed resending.

### 3.8 End the transfer

Send the end-of-transfer frame with data `06`. Its control byte depends on *n*, the number of
packets received:

```
close = (((n + 1) mod 8) << 5) | 0x14
```

The watch replies with any control byte whose low four bits are `1`.

```
23.403 > C0 02 94 06 00 9C C1                  n = 339: (340 mod 8) = 4, so 94
23.434 < C0 02 61 00 63 C1                     61: done
```

If the watch doesn't answer, try the fixed value `54 06`, which is what appears in Gröber's
capture. (`54` is the formula's value whenever (*n* + 1) mod 8 = 2.)

### 3.9 Disconnect

```
23.435 > C0 02 53 00 55 C1
23.450 < C0 02 63 00 65 C1
```

The watch shows SENDING, then 0%, then goes back to its COM menu. **Verified**

## 4. Timing and retries

What the real link looked like:

- The watch answers a control frame in about 10–30 ms.
- One data packet (poll, 128-byte reply) takes about 60 ms, or about 1.9 KB/s overall. Six
  photos took 23 seconds, so a full watch of 100 photos should take about six minutes.
- Inside one reply there can be gaps of up to about 25 ms between USB reads.

Settings that worked:

| Setting | Value |
|---|---|
| Hello | every 200 ms |
| Control frames | wait 500 ms for a reply, up to 5 tries |
| Data polls | wait 1 s, up to 8 tries |
| Damaged reply | if part of a reply arrived and then nothing more for 60 ms, resend straight away (up to 40 extra times) |

## 5. Photo records

The data is count records of 7229 bytes each, one per photo, in the watch's order.

| Offset | Length | Contents |
|---|---|---|
| 0 | 24 | Name, ASCII, padded with spaces. Usually blank. |
| 24 | 1 | Year − 2000 |
| 25 | 1 | Month, 1–12 |
| 26 | 1 | Day |
| 27 | 1 | Hour, 0–23. **Verified:** hour comes before minute. |
| 28 | 1 | Minute |
| 29 | 7200 | Pixels: 120 × 120, 4 bits each |

The date is the watch's local time, with no time zone.

**Pixels.** Rows go from top to bottom and pixels from left to right, two per byte:

- The **low** four bits are the **left** pixel, and the high four bits the right one. **Verified:**
  with the halves swapped, edges come out visibly jagged.
- **0 is white and 15 is black. Verified.** A common mapping to 8-bit grey is
  `grey = 255 − 17 × value`.

## 6. Worked example: a real photo

[`examples/atv-record.bin`](examples/atv-record.bin) is one 7229-byte record from the download
above, and [`examples/atv.png`](examples/atv.png) is what it should decode to, shown here at 10×.

<img src="examples/atv.png" width="360" alt="The decoded example photo: a toy ATV with a rider">

The first 37 bytes:

```
20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20    name: blank
1A 0C 13 00 00                                                               date
EE EE DD DE ...                                                              pixels
```

- **Date:** `1A 0C 13 00 00` is year 2000 + 26, month 12, day 19, 00:00, so **2026-12-19 00:00**.
- **Pixels:** each byte gives its low half first, so `EE EE DD DE` is the values
  `14 14 14 14 13 13 14 13`. As grey (`255 − 17 × value`) that's `17 17 17 17 34 34 17 34`: the
  very dark top-left corner of the photo.
- **Check your decoder:** the full 14,400 grey bytes (one per pixel, row by row) have the SHA-256
  hash `feef2f142d6a37131f9e99791d3c19be56f2774d9f05629102cab4dea2c0675c`.

## 7. Pitfalls

- **Hubs and docks lose data.** If replies keep failing their checksum, connect the cable
  directly (section 1).
- **Don't disconnect straight after connecting.** A bare `53` sent just after connecting was
  ignored: the watch stayed on REMOTE until it timed out by itself. After a transfer, `53` works.
  **Verified**
- **Replies arrive in pieces.** Buffer received bytes until you see `C1`, as in section 2.
- **Repeated replies.** The watch repeats `63` after connecting. Match on the control byte you
  are waiting for and ignore the rest.
- **Keep what you have.** If a download fails partway, every complete 7229-byte record received
  so far is still a good photo.

## 8. Corrections to earlier notes

Gröber's notes were the starting point for every later project. On a real watch, these details
differ from them:

| Detail | Earlier notes | Actual |
|---|---|---|
| Photo count, header byte 5 | `01` in the capture, so easy to take as a constant | The number of photos. **Verified** (6) |
| End of transfer | The literal `54 06` | Control byte depends on the packet count (section 3.8). `54` is one case. **Verified** (`94` after 339 packets) |
| Date bytes | Minute before hour | Hour before minute. Corrected by Open WQV Link. **Verified** |
| Packet payload | Different | 128 bytes after the `05`, as corrected by Open WQV Link. **Verified** |
| Pixel order | Different | Low four bits are the left pixel, as corrected by Open WQV Link and as in Kees Jongenburger's WQV-2 notes. **Verified** |

## 9. Reference implementation

The Swift code in this repository follows this document, and the files are short:

| Topic | File |
|---|---|
| Constants, frames, checksum, escaping, parsing, packet numbering | [`WQVKit/Sources/WQVKit/Framing.swift`](../WQVKit/Sources/WQVKit/Framing.swift) |
| The download, step by step, with retries | [`WQVKit/Sources/WQVKit/Session.swift`](../WQVKit/Sources/WQVKit/Session.swift) |
| Records, dates and pixels | [`WQVKit/Sources/WQVKit/Photo.swift`](../WQVKit/Sources/WQVKit/Photo.swift) |
| A simulated watch, for testing without one | [`WQVKit/Tests/WQVKitTests/FakeWatch.swift`](../WQVKit/Tests/WQVKitTests/FakeWatch.swift) |

Every download made by the app or the `wqv` command-line tool also saves a `session.log` with
every byte sent and received, in the same format as the examples above.

## Sources

- Marcus Gröber, WQV-1 protocol notes: <https://www.mgroeber.de/wqvprot.html>
- Josh Main, Open WQV Link: <https://github.com/JoshuMain/open-wqv-link> (MIT)
- Kees Jongenburger, WQV-2 protocol notes: <https://wqv-wristcam.sourceforge.net/protocol/protocol.html>
