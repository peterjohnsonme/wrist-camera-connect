# Wrist Camera Connect

[![Tests](https://github.com/peterjohnsonme/wrist-camera-connect/actions/workflows/test.yml/badge.svg)](https://github.com/peterjohnsonme/wrist-camera-connect/actions/workflows/test.yml)

**Get the photos off your Casio WQV-1 wrist camera, on a modern Mac.**

The WQV-1 (2000) takes 120 × 120 photos in 16 shades of grey and sends them over infrared. Casio's
software for it ran on Windows 98. Wrist Camera Connect is a native Mac app that downloads every
photo from the watch through Casio's own infrared adapter. There's nothing to build or solder, and
no drivers to install.

- **One click to download.** The app finds your adapter, guides you through setting up the watch, and
  shows each photo as it arrives.
- **Your photos, kept safe.** Every download goes in a new folder with the raw data, and nothing is ever
  overwritten. The app only reads from the watch and never changes or deletes anything on it.
- **Into Photos on the right day.** *Add to Photos* files each picture under the date it was taken.
- **Crisp, not blurry.** Photos are saved as lossless PNGs, scaled so every watch pixel stays a sharp
  square.

## What you need

| | | |
|---|---|---|
| **Watch** | Casio WQV-1 | Tested |
| **Infrared adapter** | Casio **PAD-2**, the serial adapter from the PC link kit | Tested |
| | Casio PAD-2B, or the Extended Systems JetEye ESI-9680 it's based on | Should work |
| | Casio PAD-1 | Should work (draws more power than some cables give) |
| | Casio PAD-5 and other USB IrDA dongles | Not supported |
| **Cable** | USB to RS-232 (9-pin) cable with an **FTDI** chip | Tested; macOS has the driver built in |
| | CH340/CH341, Prolific PL2303, Silicon Labs CP210x | Untested; Prolific needs its App Store driver |
| **Mac** | macOS 14 Sonoma or later | |

**Plug the cable straight into your Mac.** On the test setup, a USB dock lost data on about 70% of
replies, while a direct connection lost none. Also avoid null-modem cables: they swap the wires
that power Casio's adapter.

The adapter takes its power from the serial port, so there's no battery or power supply to worry
about. The app shows what it has detected; click the adapter status in the toolbar for details.

## Using it

1. Plug in the adapter. The toolbar shows **Adapter connected**.
2. Click **Download from Watch**.
3. On the watch, press MODE until you reach **IR**, then choose **COM → PC**. The watch shows REMOTE.
4. Point the watch's infrared window at the adapter, 5–10 cm away, resting on the desk.
5. Click **Start Download**. The watch waits about two minutes for the Mac. A download runs at about
   2 KB/s, so six photos take around 25 seconds and a full watch of 100 takes about six minutes.

Photos are saved in `~/Pictures/Wrist Camera Connect/`, one folder per download:

```
20261219-152713/
  001 20261209-0033 untitled.png   1200 × 1200 PNG, dated when the photo was taken
  ...
  dump.bin                         the raw data exactly as the watch sent it
  session.log                      a byte-by-byte trace of the conversation
```

If a download is interrupted, the photos that arrived in full are still saved, along with
`partial.bin`.

### About the image format

The watch stores each photo as 120 × 120 pixels, 4 bits each. The app uses **PNG** because it's
lossless: the 16 greys and the hard pixel edges come through exactly. JPEG or HEIC would blur them.
*Add to Photos* and saved files are **1200 × 1200**, with each watch pixel enlarged to a sharp 10 × 10
square. Otherwise apps smooth a 120-pixel image into a blur when they show it larger. *Export…* also
offers the original 120 × 120.

## Troubleshooting

| Problem | What to try |
|---|---|
| The watch doesn't answer | Check it shows REMOTE (IR → COM → PC), point the two infrared windows straight at each other, 5–10 cm apart, and keep away from bright sunlight. |
| Slow downloads, or "stopped answering partway through" | Plug the cable straight into the Mac, not into a hub or dock. |
| No adapter detected | Try another cable; check its chip in the adapter popover. FTDI cables need no driver. |
| Something else | Each download folder has a `session.log`. It records every byte, which makes problems easy to diagnose. |

## Building from source

You need Xcode 16 or later, or the Swift 6 toolchain.

```sh
scripts/build-app.sh            # builds dist/Wrist Camera Connect.app
open "dist/Wrist Camera Connect.app"
```

The build is signed ad hoc, which is fine for your own Mac. Sharing it with other people needs a
Developer ID signature and notarization.

### Repository layout

```
WQVKit/                     Swift package
  Sources/WQVKit/           protocol, serial port, adapter detection, photo decoding
  Sources/WristCameraConnect/  the SwiftUI app
  Sources/wqv/              command-line tool (ports, ping, download, decode)
  Tests/                    tests, including a simulated watch
docs/PROTOCOL.md            the WQV-1 protocol, with real byte examples
docs/examples/              a real photo record and the image it decodes to
scripts/build-app.sh        builds the .app bundle
```

### Tests

```sh
cd WQVKit && swift test
```

The tests run against a simulated watch, both in memory and on a pseudo-terminal, which uses the
same serial port code as a real USB adapter. The simulated watch can drop, corrupt and echo
replies, lose USB packets, go silent, or be unplugged mid-transfer. The tests check that the
downloader recovers, or keeps every photo that arrived. They also decode the real photo record in
`docs/examples/`. Nothing else needs to be installed.

### Command line

```sh
WQVKit/.build/debug/wqv ports                      # list adapters, with chip and hub detection
WQVKit/.build/debug/wqv download -p /dev/cu.usbserial-XXXX
WQVKit/.build/debug/wqv decode path/to/dump.bin    # turn a raw dump into PNGs
```

PNGs are 1200 × 1200, like the app's; add `--scale 1` for the original 120 × 120.

## How it works

The watch speaks a simplified IrDA link protocol at 115200 baud. Casio's adapter turns infrared into
ordinary serial data, and a USB serial cable carries it to the Mac. The app does the rest:

1. **Handshake:** it sends a hello frame every 200 ms. The watch answers with its clock, and they agree
   on an address.
2. **Request:** it asks for all images. The watch replies with the photo count and record size
   (7229 bytes per photo).
3. **Transfer:** it polls for 128-byte packets with rolling sequence numbers. Damaged packets are asked
   for again at once.
4. **Close:** it ends the transfer and disconnects, and the watch returns to its menu.

Each photo record is a 24-byte name, five date bytes (year, month, day, hour, minute), and 7200 bytes
of pixels, two per byte, with the low nibble on the left.

**Writing your own downloader?** [docs/PROTOCOL.md](docs/PROTOCOL.md) documents every step in a
language-neutral way, with the bytes from a real download, a real photo to test your decoder
against, and the places where the original notes were wrong. The first version of this project was
a Python script; it is in the git history if you want it.

## Credits

This app exists because other people worked out how these watches talk:

- **Marcus Gröber** documented the WQV-1 infrared protocol: <https://www.mgroeber.de/wqvprot.html>
- **Josh Main** built [Open WQV Link](https://github.com/JoshuMain/open-wqv-link) and verified and
  corrected the protocol on a real watch. Our protocol code follows his work (MIT licence).
- **Kees Jongenburger**'s WQV-2 notes settled the pixel order:
  <https://wqv-wristcam.sourceforge.net/protocol/protocol.html>
- [wqvpad](https://github.com/cloakedkeys/wqvpad), [Chris Covell's connection guide](https://chrismcovell.com/WQVLink_Connection_Help/),
  [WQV Blink](https://github.com/partlyhuman/wqv-blink) and [WQV Palm](https://github.com/nptzed/wqv-palm)
  helped with the hardware notes.

Full notices and licences are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Licence

MIT: see [LICENSE](LICENSE). Third-party notices, including Open WQV Link's MIT licence, are in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

---

Casio and WQV are trademarks of Casio Computer Co., Ltd. Wrist Camera Connect is an independent
project, not affiliated with or endorsed by Casio.
