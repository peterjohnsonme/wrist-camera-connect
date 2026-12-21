# Casio WQV-1 Infrared Download Protocol

| | |
|---|---|
| **Version** | 1.2 |
| **Date** | 2026-12-21 |
| **Status** | Informational. Community documentation, not endorsed by or affiliated with Casio. |
| **Applies to** | Casio WQV-1 wrist camera (2000), downloading photos to a computer |

## Abstract

This document specifies the protocol a computer uses to download photos from a Casio WQV-1 wrist
camera over infrared. It covers the serial link, frame format, connection procedure, data
transfer, timers and error recovery, and the photo record format. The protocol was first described
by Marcus Gröber and corrected by Open WQV Link. This document restates it in full, marks which
behaviour was verified on a real watch, and gives a complete annotated trace and test vectors so it
can be implemented in any language.

## Table of contents

- [Quick reference](#quick-reference)

1. [Introduction](#1-introduction)
2. [Physical layer](#2-physical-layer)
3. [Framing](#3-framing)
4. [Addressing](#4-addressing)
5. [Messages](#5-messages)
6. [Procedures](#6-procedures)
7. [Timers and error recovery](#7-timers-and-error-recovery)
8. [Photo record format](#8-photo-record-format)
9. [Interoperability notes](#9-interoperability-notes)
10. [Security considerations](#10-security-considerations)
11. [References](#11-references)

Appendices: [A. Annotated session trace](#appendix-a-annotated-session-trace) ·
[B. Test vectors](#appendix-b-test-vectors) ·
[C. Reference implementation](#appendix-c-reference-implementation) ·
[D. Document history](#appendix-d-document-history)

## Quick reference

The whole download on one page. The numbered sections give the detail, error handling and
evidence.

**Link:** 115200 bit/s, 8 data bits, no parity, 1 stop bit, no flow control. Turn DTR and RTS on:
they power the adapter. Connect the USB cable directly, not through a hub.

**Frame:**

```
C0 | addr | ctrl | data ... | sum-hi | sum-lo | C1        sum = (addr + ctrl + data) mod 65536
```

Between `C0` and `C1`, the bytes `C0`, `C1` and `7D` are sent as `7D` followed by the byte XOR `20`.

**Exchange** (the watch's address is `02` after connecting):

| Step | Host sends | Watch replies | Notes |
|---|---|---|---|
| Hello | `FF B3` | `FF A3` *clock(4)* | Repeat every 200 ms until the watch, in IR → COM → PC, answers. |
| Connect | `FF 93` *clock(4)* `02` | `02 63` | Echo the clock. Ignore repeated `63`s. |
| Ready | `02 11` | `02 01` | |
| Request | `02 10 01` | `02 21` | Every photo. |
| Header | `02 11` | `02 20 07 FA` *size(2) count(1)* | Size is 7229 (`1C 3D`). |
| Start | `02 32 06` | `02 41` | |
| Data | `02` *poll(i)* | `02` *reply(i)* `05` *data(128)* | For *i* = 0, 1, 2 ... until *count* × *size* bytes. |
| End | `02` *close(n)* `06` | `02 x1` | *n* = packets received. Any reply whose low four bits are `1`. |
| Disconnect | `02 53` | `02 63` | |

```
poll(i)  = (((i + 1) mod 8) << 5) | 0x11       31 51 71 91 B1 D1 F1 11, repeating
reply(i) = 0x40 | (((i + 1) mod 8) << 1)       42 44 46 48 4A 4C 4E 40, repeating
close(n) = (((n + 1) mod 8) << 5) | 0x14
```

If a reply is missing or its checksum is wrong, send the same frame again (after 500 ms for
control frames, 1 s for data polls).

**Record** (7229 bytes per photo, in order):

| Offset | Size | Contents |
|---|---|---|
| 0 | 24 | Name, ASCII, space-padded (usually blank) |
| 24 | 5 | Year − 2000, month, day, hour, minute (local time) |
| 29 | 7200 | 120 × 120 pixels, 4 bits each, rows top to bottom. Low four bits = left pixel. 0 = white, 15 = black. |

**Never send** anything else, in particular the upload request `10 04`: it changes the watch.

## 1. Introduction

### 1.1 Scope

This document covers **downloading every photo** from the watch. The watch also supports
uploading photos to it, which Gröber's notes identify by the request `10 04`. Uploading and any
other operation that changes or deletes data on the watch are out of scope.

A host implementing this document MUST NOT send any control byte or request that is not defined in
[Section 5](#5-messages).

### 1.2 Terminology

| Term | Meaning |
|---|---|
| **Host** | The computer downloading photos. The host always starts an exchange. |
| **Watch** | The WQV-1. It only sends a frame in reply to a frame from the host. |
| **Adapter** | The infrared transceiver between the watch and the host's serial port, such as the Casio PAD-2. |
| **Frame** | One message in either direction, as defined in [Section 3](#3-framing). |
| **Exchange** | One frame from the host and the watch's reply to it. |
| **Poll** | A host frame asking for the next data packet. |
| **Packet** | A watch frame carrying up to 128 bytes of photo data. |
| **Record** | The 7229 bytes describing one photo ([Section 8](#8-photo-record-format)). |

### 1.3 Notation

- Bytes are written as two hexadecimal digits, for example `C0`. Byte sequences are written in
  transmission order, separated by spaces.
- Multi-byte numbers are **big-endian** (most significant byte first) unless stated otherwise.
- Bits are numbered 7 (most significant) to 0 (least significant).
- `<<` is a left shift, `|` is bitwise OR, `&` is bitwise AND, `^` is bitwise XOR, and `mod` is the
  remainder after division.
- MUST marks a requirement for working with the watch, SHOULD a strong recommendation, and MAY an
  option.

### 1.4 Provenance of statements

Each behaviour is marked with one of:

- **[Verified]:** observed on a real WQV-1, connected through a Casio PAD-2 adapter and an FTDI
  FT232R USB serial cable on macOS, in December 2026.
- **[Prior work]:** taken from [[GROEBER](#ref-groeber)] or [[OWL](#ref-owl)], consistent with
  observed behaviour but not separately tested.

## 2. Physical layer

### 2.1 Link

```
Watch  ~~infrared~~>  Adapter  --RS-232-->  USB serial cable  --USB-->  Host
```

The adapter converts infrared to RS-232 serial and back. The host MUST configure its serial port
as follows. **[Verified]**

| Parameter | Value |
|---|---|
| Speed | 115200 bit/s |
| Data bits | 8 |
| Parity | None |
| Stop bits | 1 |
| Flow control | None |

### 2.2 Adapter power

The Casio PAD-2 is powered from the serial port's DTR and RTS lines. A host using a line-powered
adapter MUST assert both DTR and RTS before sending, and SHOULD allow about 300 ms for the adapter
to start. **[Verified]**

### 2.3 Echo

Some infrared adapters return the host's own transmissions to the host. A host SHOULD discard any
received frame identical to the frame it most recently sent. The PAD-2 did not echo. **[Verified]**

### 2.4 USB connection

USB hubs and docks can corrupt this link. Through a CalDigit TS4 dock, in two tests on different
ports (two and three hubs deep), the USB serial cable lost whole 62-byte USB packets. In the second
test, 40 of 62 data replies arrived exactly 62 bytes short, and about half of all attempts to set
the serial port's speed failed. Connected directly to the host, the same hardware had no errors.
**[Verified]** Hosts SHOULD advise users to connect the cable directly.

## 3. Framing

### 3.1 Frame format

```
+------+------+------+----------------+--------+--------+------+
|  C0  | addr | ctrl |  data (0..n)   | sum-hi | sum-lo |  C1  |
+------+------+------+----------------+--------+--------+------+
  BOF                                                      EOF
```

| Field | Size | Description |
|---|---|---|
| BOF | 1 | Beginning of frame, always `C0`. |
| addr | 1 | Address ([Section 4](#4-addressing)). |
| ctrl | 1 | Control byte, which identifies the message ([Section 5](#5-messages)). |
| data | 0 or more | Message data. |
| sum | 2 | Checksum ([Section 3.2](#32-checksum)), big-endian. |
| EOF | 1 | End of frame, always `C1`. |

Everything between BOF and EOF is subject to transparency ([Section 3.3](#33-transparency)).
**[Verified]**

### 3.2 Checksum

The checksum is the arithmetic sum of the `addr`, `ctrl` and `data` bytes, before transparency,
modulo 65536:

```
sum = (addr + ctrl + data[0] + ... + data[n-1]) mod 65536
```

It is sent as two bytes, high byte first. It is not the IrLAP frame check sequence. **[Verified]**

### 3.3 Transparency

After the checksum is computed, every byte from `addr` to `sum-lo` that equals `C0`, `C1` or `7D` is
replaced by the two bytes `7D`, (byte `^` `20`):

| Original | Transmitted |
|---|---|
| `C0` | `7D E0` |
| `C1` | `7D E1` |
| `7D` | `7D 5D` |

The receiver reverses this before checking the checksum. **[Verified]**

### 3.4 Reception

Replies can arrive split across several reads from the serial port. A receiver:

1. MUST buffer received bytes until it sees EOF (`C1`).
2. MUST take the bytes after the **last** BOF (`C0`) before that EOF, and discard any bytes
   before it.
3. MUST reverse transparency. If a `7D` is the last byte, the frame MUST be discarded.
4. MUST discard the frame if fewer than 4 bytes remain, or if the checksum does not match.

A discarded frame is treated as no reply ([Section 7](#7-timers-and-error-recovery)).

## 4. Addressing

| Address | Use |
|---|---|
| `FF` | Broadcast. Used by both sides until a connection is made. |
| `02` | The address the host proposes, and the watch adopts, in the connect exchange. |

After connecting, the host MUST use the address from the watch's connect reply
([Section 6.2](#62-connection)) for every frame. **[Verified]**

## 5. Messages

Messages are identified by the control byte and the direction. The data column lists the data
field's contents.

| Direction | ctrl | Data | Name | Section |
|---|---|---|---|---|
| Host → Watch | `B3` | none | Hello | [6.1](#61-discovery) |
| Watch → Host | `A3` | clock (4) | Hello reply | [6.1](#61-discovery) |
| Host → Watch | `93` | clock (4), address (1) | Connect | [6.2](#62-connection) |
| Watch → Host | `63` | none | Acknowledge connect or disconnect | [6.2](#62-connection), [6.9](#69-disconnection) |
| Host → Watch | `11` | none | Ready poll, header poll | [6.3](#63-ready), [6.5](#65-header) |
| Watch → Host | `01` | none | Ready | [6.3](#63-ready) |
| Host → Watch | `10` | `01` | Request all photos | [6.4](#64-request) |
| Watch → Host | `21` | none | Request accepted | [6.4](#64-request) |
| Watch → Host | `20` | header (5) | Header | [6.5](#65-header) |
| Host → Watch | `32` | `06` | Start data | [6.6](#66-start-of-data) |
| Watch → Host | `41` | none | Starting | [6.6](#66-start-of-data) |
| Host → Watch | see 6.7 | none | Data poll | [6.7](#67-data-transfer) |
| Watch → Host | see 6.7 | `05`, then up to 128 bytes | Data packet | [6.7](#67-data-transfer) |
| Host → Watch | see 6.8 | `06` | End of transfer | [6.8](#68-end-of-transfer) |
| Watch → Host | low four bits `1` | none | End acknowledged | [6.8](#68-end-of-transfer) |
| Host → Watch | `53` | none | Disconnect | [6.9](#69-disconnection) |

The control bytes resemble IrLAP's [[IRLAP](#ref-irlap)]: `93` and `53` match its SNRM and DISC
commands, `63` its UA response, and the data poll and packet bytes carry IrLAP-style receive and
send sequence numbers.

## 6. Procedures

### 6.0 Overview

```
   IDLE
    |  host sends Hello every 200 ms        (user puts the watch in IR > COM > PC)
    v
 DISCOVERY --- Hello reply (A3) ---> CONNECTING --- 63 ---> CONNECTED
                                                               |  11 / 01
                                                               v
                                                             READY
                                                               |  10 01 / 21,  11 / 20 header,  32 06 / 41
                                                               v
                                                           TRANSFER  <-- data poll / data packet, repeated
                                                               |  all bytes received
                                                               v
                                                            CLOSING  --- end of transfer / x1, then 53 / 63
                                                               v
                                                              IDLE
```

Every step is an exchange: the host sends one frame and waits for the expected reply, retrying as
described in [Section 7](#7-timers-and-error-recovery). Replies other than the expected one MUST be
ignored and do not end the wait.

### 6.1 Discovery

The user puts the watch in **IR → COM → PC** mode, and the watch shows REMOTE. The host sends
Hello, `FF B3` with no data, every 200 ms until a Hello reply arrives.

The Hello reply carries 4 clock bytes. They appear to be hours, minutes, seconds and a fraction of a
second: in the trace in Appendix A, `0F 1A 16` is 15:26:22, close to the time of the download. The
host MUST keep these bytes for the connect message. **[Verified]**

### 6.2 Connection

The host sends Connect: `FF 93`, the 4 clock bytes, and the address it proposes (`02`). The watch
replies with `63` from its new address. The watch may send `63` several more times, and the host
MUST ignore the repeats. **[Verified]**

### 6.3 Ready

The host sends `11` until the watch replies `01`. **[Verified]**

### 6.4 Request

The host sends `10` with data `01`, a request for every photo. The watch replies `21`.
**[Verified]**

### 6.5 Header

The host sends `11`. The watch replies `20` with 5 header bytes:

| Byte | Example | Meaning |
|---|---|---|
| 0–1 | `07 FA` | Unknown. The same in every download observed. |
| 2–3 | `1C 3D` | Record size in bytes, big-endian. 7229. **[Verified]** |
| 4 | `06` | Number of photos on the watch. **[Verified]** |

The host then expects *count* × *size* bytes of data. If the record size is not 7229, the host
SHOULD warn that [Section 8](#8-photo-record-format) may not apply.

### 6.6 Start of data

The host sends `32` with data `06`. The watch replies `41`. **[Verified]**

### 6.7 Data transfer

The host requests packets in order, numbered from *i* = 0. For packet *i*, the host sends a data
poll whose control byte is *poll(i)*, and the watch replies with a data packet whose control byte
is *reply(i)*:

```
poll(i)  = (((i + 1) mod 8) << 5) | 0x11
reply(i) = 0x40 | (((i + 1) mod 8) << 1)
```

| *i* mod 8 | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|---|
| poll(i) | `31` | `51` | `71` | `91` | `B1` | `D1` | `F1` | `11` |
| reply(i) | `42` | `44` | `46` | `48` | `4A` | `4C` | `4E` | `40` |

The data in each packet is the byte `05` followed by up to 128 bytes of photo data. The host:

1. MUST accept only a reply whose control byte is *reply(i)*.
2. MUST remove the leading `05` and append the remaining bytes to the data received.
3. MUST stop polling once it holds *count* × *size* bytes. Bytes beyond that are not part of any
   record and MAY be kept separately or discarded.

If no valid reply arrives, the host MUST send the same poll again; the watch then resends the same
packet. **[Verified]**

### 6.8 End of transfer

When all data has been received, the host sends the end-of-transfer message, with data `06`. Its
control byte depends on *n*, the number of packets received:

```
close(n) = (((n + 1) mod 8) << 5) | 0x14
```

The watch acknowledges with any control byte whose low four bits are `1`, for example `61`.
**[Verified]** for *n* = 339, where close(n) = `94`.

If the watch does not acknowledge, the host MAY send the end-of-transfer message with control byte
`54` instead. This is the value in Gröber's capture, and the value of close(n) whenever
(*n* + 1) mod 8 = 2. **[Prior work]**

If the user cancels during the transfer, the host SHOULD send one end-of-transfer message for the
packets received so far, then disconnect.

### 6.9 Disconnection

The host sends `53`. The watch replies `63` and returns to its COM menu. **[Verified]**

A `53` sent immediately after connecting, with no transfer, was ignored: the watch stayed on REMOTE
until it timed out by itself. **[Verified]** A host MUST NOT treat a missing reply to this as an
error.

If the end-of-transfer or disconnect exchange fails after all the data has been received, the host
MUST still treat the download as successful.

## 7. Timers and error recovery

### 7.1 Timers

The following values worked on real hardware and are RECOMMENDED. The watch answered control
messages within about 10–30 ms, and a full data exchange took about 60 ms (about 1.9 KB/s), so six
photos took 23 seconds and 100 photos would take about six minutes. **[Verified]**

| Timer | Value | Tries |
|---|---|---|
| Hello interval | 200 ms | until the user's wait limit (the reference app waits 2 minutes) |
| Control reply timeout | 500 ms | 5 |
| Data reply timeout | 1 s | 8 |
| Disconnect reply timeout | 500 ms | 3 |
| Quiet time before resending a damaged reply | 60 ms | up to 40 extra tries per exchange |

### 7.2 Retransmission

On a timeout, the host resends the same frame. A frame that was discarded under
[Section 3.4](#34-reception) counts as no reply.

A host MAY resend early: if part of a reply has arrived and then nothing more for the quiet time,
the reply is incomplete and can be requested again without waiting for the full timeout. The quiet
time MUST be longer than the gaps inside a normal reply; gaps of up to about 25 ms were observed
between USB reads. **[Verified]**

### 7.3 Partial downloads

If the transfer fails, every complete 7229-byte record already received is a valid photo. A host
SHOULD keep the data received so far rather than discard it.

## 8. Photo record format

### 8.1 Record

The data is *count* consecutive records, one per photo, in the watch's order. Each record is 7229
bytes:

| Offset | Size | Field | Description |
|---|---|---|---|
| 0 | 24 | name | ASCII, padded with spaces (`20`). Usually blank. |
| 24 | 1 | year | Year − 2000 |
| 25 | 1 | month | 1–12 |
| 26 | 1 | day | 1–31 |
| 27 | 1 | hour | 0–23 |
| 28 | 1 | minute | 0–59 |
| 29 | 7200 | pixels | [Section 8.2](#82-pixels) |

The date is the watch's local time, with no time zone. The hour comes before the minute.
**[Verified]**

### 8.2 Pixels

The image is 120 × 120 pixels, 4 bits per pixel, 2 pixels per byte. Rows run from top to bottom and
pixels from left to right. **[Verified]**

- The **low** four bits (bits 3–0) are the **left** pixel, and the high four bits the right pixel.
- Value 0 is white and value 15 is black.

A RECOMMENDED mapping to 8-bit grey (0 = black, 255 = white) is:

```
grey = 255 − 17 × value
```

## 9. Interoperability notes

### 9.1 Differences from earlier documentation

| Item | [[GROEBER](#ref-groeber)] | This document |
|---|---|---|
| Photo count, header byte 4 | `01` in the capture, easily read as a constant | The number of photos. **[Verified]** |
| End of transfer | The literal `54 06` | Depends on the packet count ([6.8](#68-end-of-transfer)). **[Verified]** |
| Date bytes | Minute before hour | Hour before minute, as corrected by [[OWL](#ref-owl)]. **[Verified]** |
| Packet payload | Different | 128 bytes after the `05`, as corrected by [[OWL](#ref-owl)]. **[Verified]** |
| Pixel order | Different | Low four bits are the left pixel, as corrected by [[OWL](#ref-owl)] and as in [[JONGENBURGER](#ref-jongenburger)]. **[Verified]** |

### 9.2 Adapters

Only the combination in [Section 1.4](#14-provenance-of-statements) has been verified in detail.
The reference implementation ([Appendix C](#appendix-c-reference-implementation)) has since also
downloaded from the same watch on Windows, where the serial settings in
[Section 2](#2-physical-layer) apply unchanged. Other serial
infrared adapters that pass SIR at 115200 bit/s are expected to work. USB IrDA dongles that do not
appear as a serial port, such as the Casio PAD-5, require a different driver and are not covered.

## 10. Security considerations

- **No authentication.** Anyone with a compatible adapter within infrared range can read every photo
  while the watch is in PC mode. The user enters this mode deliberately, and the watch leaves it
  after a timeout or when the session ends.
- **Weak integrity check.** The 16-bit sum detects most transmission errors but not deliberate
  changes, and some combinations of errors can cancel out. Implementations MUST NOT rely on it for
  anything beyond detecting line noise.
- **Writing to the watch.** The watch accepts uploads ([Section 1.1](#11-scope)). Implementations
  that only download MUST NOT send any message not listed in [Section 5](#5-messages), so a bug
  cannot change or delete the user's photos.
- **Untrusted input.** Hosts MUST validate lengths and the header's record size and count before
  allocating memory or indexing into received data. A damaged or malicious peer could send any
  values.

## 11. References

<a id="ref-groeber"></a>**[GROEBER]** Gröber, M., "Casio WQV-1 protocol".
<https://www.mgroeber.de/wqvprot.html>

<a id="ref-owl"></a>**[OWL]** Main, J., "Open WQV Link", MIT licence.
<https://github.com/JoshuMain/open-wqv-link>

<a id="ref-jongenburger"></a>**[JONGENBURGER]** Jongenburger, K., "WQV-2 protocol".
<https://wqv-wristcam.sourceforge.net/protocol/protocol.html>

<a id="ref-irlap"></a>**[IRLAP]** Infrared Data Association, "Serial Infrared Link Access Protocol
(IrLAP)", Version 1.1, 1996.

## Appendix A. Annotated session trace

A complete download of 6 photos, from the host's log. Times are seconds from opening the port. `>`
is host to watch, and `<` is watch to host. Data packets are shortened with `...`.

```
 0.313 > C0 FF B3 01 B2 C1                    Hello
 0.323 < C0 FF A3 0F 1A 16 04 01 E5 C1        Hello reply, clock 0F 1A 16 04
 0.323 > C0 FF 93 0F 1A 16 04 02 01 D7 C1     Connect, proposing address 02
 0.355 < C0 02 63 00 65 C1                    Acknowledged; watch is now at 02
 0.355 > C0 02 11 00 13 C1                    Ready poll
 0.371 < C0 02 63 00 65 C1                    Repeated 63: ignored
 0.387 < C0                                   Another repeated 63, split
 0.403 < 02 63 00 65 C1                       across two reads: ignored
 0.859 > C0 02 11 00 13 C1                    Ready poll, retried after timeout
 0.883 < C0 02 01 00 03 C1                    Ready
 0.884 > C0 02 10 01 00 13 C1                 Request all photos
 0.899 < C0 02                                Accepted, split
 0.915 < 21 00 23 C1                          across two reads
 0.915 > C0 02 11 00 13 C1                    Header poll
 0.931 < C0 02 20 07 FA 1C 3D 06 01 82 C1     Header: 7229-byte records, 6 photos
 0.932 > C0 02 32 06 00 3A C1                 Start data
 0.963 < C0 02 41 00 43 C1                    Starting
 0.964 > C0 02 31 00 33 C1                    Poll, packet 0
 1.235 < C0 02 42 05 20 20 20 ... 3A 6C C1    Packet 0: 05 + 128 bytes
 1.263 > C0 02 51 00 53 C1                    Poll, packet 1
 1.294 < C0 02 44 05 EE EE EE ... 53 3E C1    Packet 1
   ...
23.094 > C0 02 F1 00 F3 C1                    Poll, packet 334 (334 mod 8 = 6)
23.164 > C0 02 11 00 13 C1                    Poll, packet 335: numbering wraps
23.196 < C0 02 40 05 00 00 00 ...             Packet 335
   ...
23.342 > C0 02 71 00 73 C1                    Poll, packet 338, the last
23.386 < C0 02 46 05 00 00 00 ...             Packet 338
23.403 > C0 02 94 06 00 9C C1                 End of transfer, n = 339
23.434 < C0 02 61 00 63 C1                    Acknowledged
23.435 > C0 02 53 00 55 C1                    Disconnect
23.450 < C0 02 63 00 65 C1                    Acknowledged; the watch returns to its menu
```

6 × 7229 = 43,374 bytes took 339 packets.

## Appendix B. Test vectors

### B.1 Frames

| Frame (addr, ctrl, data) | Checksum | Transmitted bytes |
|---|---|---|
| `FF`, `B3`, none | `01B2` | `C0 FF B3 01 B2 C1` |
| `02`, `11`, none | `0013` | `C0 02 11 00 13 C1` |
| `02`, `32`, `06` | `003A` | `C0 02 32 06 00 3A C1` |
| `02`, `42`, `05 C0 7D` | `0186` | `C0 02 42 05 7D E0 7D 5D 01 86 C1` |

The last vector exercises transparency: the data bytes `C0` and `7D` are escaped, and the checksum
is computed over the original bytes.

### B.2 Sequence numbers

| *i* | poll(i) | reply(i) |
|---|---|---|
| 0 | `31` | `42` |
| 6 | `F1` | `4E` |
| 7 | `11` | `40` |
| 8 | `31` | `42` |
| 338 | `71` | `46` |

| *n* | close(n) |
|---|---|
| 1 | `54` |
| 339 | `94` |

### B.3 Photo record

[`examples/atv-record.bin`](examples/atv-record.bin) is one record from the session in Appendix A.
[`examples/atv.png`](examples/atv.png) is the expected image, shown here at 10×.

<img src="examples/atv.png" width="360" alt="The decoded example photo: a toy ATV with a rider">

```
Offset 0:   20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20 20   name: blank
Offset 24:  1A 0C 13 00 00                                                              2026-12-19 00:00
Offset 29:  EE EE DD DE ...                                                             pixels
```

| Check | Expected |
|---|---|
| Date | 2000 + `1A` (26), month `0C` (12), day `13` (19), 00:00, so 2026-12-19 00:00 |
| First 8 pixel values | `EE EE DD DE` → 14 14 14 14 13 13 14 13 |
| First 8 grey values | 17 17 17 17 34 34 17 34 |
| SHA-256 of all 14,400 grey values, one byte per pixel, row by row | `feef2f142d6a37131f9e99791d3c19be56f2774d9f05629102cab4dea2c0675c` |

## Appendix C. Reference implementation

The Swift package in this repository implements this document.

| Topic | File |
|---|---|
| Framing, checksum, transparency, reception, sequence numbers ([3](#3-framing), [6.7](#67-data-transfer), [6.8](#68-end-of-transfer)) | [`Sources/WQVKit/Framing.swift`](../Sources/WQVKit/Framing.swift) |
| Procedures, timers, retransmission ([6](#6-procedures), [7](#7-timers-and-error-recovery)) | [`Sources/WQVKit/Session.swift`](../Sources/WQVKit/Session.swift) |
| Records and pixels ([8](#8-photo-record-format)) | [`Sources/WQVKit/Photo.swift`](../Sources/WQVKit/Photo.swift) |
| A simulated watch for testing | [`Tests/WQVTestSupport/FakeWatch.swift`](../Tests/WQVTestSupport/FakeWatch.swift) |

The test vectors in Appendix B are checked by the package's tests. Every download made with the app
or the `wqv` command-line tool saves a `session.log` in the format of Appendix A.

## Appendix D. Document history

| Version | Date | Changes |
|---|---|---|
| 1.2 | 2026-12-21 | Noted that the reference implementation also works on Windows. |
| 1.1 | 2026-12-19 | Added the quick reference; removed the requirements-language section. |
| 1.0 | 2026-12-19 | First version, based on [[GROEBER](#ref-groeber)] and [[OWL](#ref-owl)] and checked against a real WQV-1. |
