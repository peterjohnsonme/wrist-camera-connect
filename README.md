# Wrist Camera Connect

[![Tests](https://github.com/peterjohnsonme/wrist-camera-connect/actions/workflows/test.yml/badge.svg)](https://github.com/peterjohnsonme/wrist-camera-connect/actions/workflows/test.yml)

**Get the photos off your Casio WQV-1 wrist camera, on a modern Mac or Windows PC.**

The WQV-1 (2000) takes 120 × 120 photos in 16 shades of grey and sends them over infrared. Casio's
software for it ran on Windows 98. Wrist Camera Connect is a native app for macOS and Windows that
downloads every photo from the watch through Casio's own infrared adapter. There's nothing to build
or solder, and no drivers to install.

![Wrist Camera Connect on a Mac, showing a downloaded photo in its library](docs/images/macos-app.png)

- **One click to download.** The app finds your adapter, guides you through setting up the watch, and
  shows each photo as it arrives.
- **Your photos, kept safe.** Every download goes in a new folder with the raw data, and nothing is ever
  overwritten. The app only reads from the watch and never changes or deletes anything on it.
- **Into Photos on the right day.** On a Mac, *Add to Photos* files each picture under the date it was
  taken. On Windows, the Photos app finds them in your Pictures folder, dated the same way.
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
| **Cable** | USB to RS-232 (9-pin) cable with an **FTDI** chip | Tested; macOS has the driver built in, Windows installs it by itself |
| | CH340/CH341, Prolific PL2303, Silicon Labs CP210x | Untested; on a Mac, Prolific needs its App Store driver |
| **Computer** | Mac with macOS 14 Sonoma or later | Tested |
| | 64-bit PC with Windows 10 or 11 | Tested |

**Plug the cable straight into your computer.** On the test setup, a USB dock lost data on about 70% of
replies, while a direct connection lost none. Also avoid null-modem cables: they swap the wires
that power Casio's adapter.

The adapter takes its power from the serial port, so there's no battery or power supply to worry
about. The app shows what it has detected. For details, click the adapter status in the toolbar on
a Mac, or *Adapter Help…* on Windows.

## Installing

Download the latest version from the
[Releases page](https://github.com/peterjohnsonme/wrist-camera-connect/releases/latest).

- **Mac:** `WristCameraConnect-<version>-macos.zip`. Unzip it and drag *Wrist Camera Connect* into
  Applications. The app isn't notarized by Apple yet, so the first time you open it macOS won't
  let it run: open *System Settings → Privacy & Security*, scroll down, and click *Open Anyway*.
- **Windows:** `WristCameraConnect-<version>-windows-x64-setup.exe` installs the app for your
  account, with a Start menu entry and an uninstaller, and needs no administrator rights. The
  `…-windows-x64.zip` is the same app to run from a folder: unzip it first, then run
  *Wrist Camera Connect.exe*. The app isn't code-signed yet, so Windows SmartScreen asks first:
  click *More info*, then *Run anyway*.

Uninstalling never touches your photos.

## Using it

1. Plug in the adapter. The app shows **Adapter connected**.
2. Click **Download from Watch**.
3. On the watch, press MODE until you reach **IR**, then choose **COM → PC**. The watch shows REMOTE.
4. Point the watch's infrared window at the adapter, 5–10 cm away, resting on the desk.
5. Click **Start Download**. The watch waits about two minutes for the computer. A download runs at about
   2 KB/s, so six photos take around 25 seconds and a full watch of 100 takes about six minutes.

Photos are saved in `Pictures/Wrist Camera Connect/` (`~/Pictures` on a Mac, your Pictures folder on
Windows), one folder per download:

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
Saved files, and the ones *Add to Photos* hands to Photos on a Mac, are **1200 × 1200**, with each
watch pixel enlarged to a sharp 10 × 10 square. Otherwise apps smooth a 120-pixel image into a
blur when they show it larger. *Export…* also offers the original 120 × 120.

## Troubleshooting

| Problem | What to try |
|---|---|
| The watch doesn't answer | Check it shows REMOTE (IR → COM → PC), point the two infrared windows straight at each other, 5–10 cm apart, and keep away from bright sunlight. |
| Slow downloads, or "stopped answering partway through" | Plug the cable straight into the computer, not into a hub or dock. |
| No adapter detected | Try another cable; check its chip under *Adapter Help*. FTDI cables need no driver. On Windows, check that the cable appears under *Ports (COM & LPT)* in Device Manager. |
| "The adapter is being used by another app" | Close any other program that uses serial ports, such as a terminal program or Arduino IDE. |
| Something else | Each download folder has a `session.log`. It records every byte, which makes problems easy to diagnose. |

## Building from source

Wrist Camera Connect is one Swift package. Both apps, the library and the command-line tool build
from it with the standard Swift tools.

### macOS

You need Xcode 16 or later, or the Swift 6 toolchain.

```sh
scripts/build-macos-app.sh      # builds dist/Wrist Camera Connect.app
open "dist/Wrist Camera Connect.app"
```

The build is signed ad hoc, as the released app is: macOS asks once before opening it on another
Mac (see [Installing](#installing)). A Developer ID signature and notarization would remove that.

### Windows

You need the [Swift toolchain for Windows](https://www.swift.org/install/windows/) (6.0 or later,
for example `winget install Swift.Toolchain`), which brings the Visual Studio build tools it needs.

```powershell
scripts\build-windows-app.ps1               # builds dist\Wrist Camera Connect\ and a .zip of it
scripts\build-windows-app.ps1 -Installer    # also builds the installer (needs Inno Setup 6)
& "dist\Wrist Camera Connect\Wrist Camera Connect.exe"
```

The folder holds the app, the `wqv` tool, the parts of the Swift runtime they use and the Visual
C++ runtime, so it runs on PCs without Swift installed. The installer, made with [Inno Setup](https://jrsoftware.org/isinfo.php)
from `packaging/windows/installer.iss`, installs it for the current user without an admin prompt
(in `%LOCALAPPDATA%\Programs`), adds it to the Start menu and to *Settings → Apps* for
uninstalling, and leaves the photos in Pictures alone. Every pull request builds both on GitHub
Actions, installs and uninstalls the installer, and attaches the zip and the installer to the run.
The app isn't code-signed, so Windows SmartScreen asks before running it the first time.

### Repository layout

The layout follows Swift Package Manager's conventions, so `swift build` and `swift test` work
the same on every platform, and other projects can depend on `WQVKit` by URL.

```
Package.swift                 one package for every platform
Sources/
  WQVKit/                     the WQV-1 protocol, photo decoding, PNG encoding (shared)
    Platform/                 serial ports and adapter detection for macOS, Windows and Linux
  WristCameraConnectCore/     the apps' shared logic: library, downloads, settings, wording
  WristCameraConnect/         the app
    main.swift                entry point on every platform
    macOS/                    SwiftUI user interface
    Windows/                  Win32 user interface
  wqv/                        command-line tool (ports, ping, download, decode)
Tests/
  WQVKitTests/                protocol, serial port and PNG tests
  WristCameraConnectCoreTests/  library and download tests
  WQVTestSupport/             a simulated watch, shared by the tests
docs/PROTOCOL.md              the WQV-1 protocol, with real byte examples
docs/examples/                a real photo record and the image it decodes to
docs/images/                  the screenshot above
assets/                       the app icon: .icns for the Mac, .ico and .res for Windows
packaging/windows/            the Inno Setup script for the Windows installer, and the
                              licences of the runtimes the Windows app ships with
scripts/                      build-macos-app.sh and build-windows-app.ps1 package the apps;
                              make-icons.mjs draws the icon and writes assets/;
                              screenshot-macos-app.sh and screenshot-windows-app.ps1
                              launch the apps in CI and capture their windows
```

Everything except the user interface is shared. The Windows app uses only Swift and Windows' own
APIs, with no third-party frameworks, the same way the Mac app uses only Apple's. The version
number lives in `Sources/WristCameraConnectCore/AppInfo.swift`, and both build scripts read it
from there.

The icon is drawn in code by `scripts/make-icons.mjs`, which writes every icon file in `assets/`.
To change it, edit the drawing there and run `node scripts/make-icons.mjs` (it needs Node and
Playwright's Chromium).

### Releasing

1. Set the new `version` (and `build`) in `Sources/WristCameraConnectCore/AppInfo.swift` and merge.
2. Start the *Release* workflow: on GitHub, *Actions → Release → Run workflow* on `main`, or
   push a tag with the version yourself: `git tag v0.2.2 && git push origin v0.2.2`.
3. The workflow checks the version (a run from `main` stops if that version was already
   released), builds the Mac app (Apple silicon and Intel), the Windows zip and the Windows
   installer, and attaches them to a **draft** GitHub release with generated notes.
4. Check the draft on GitHub, edit the notes, and publish it. Publishing creates the tag when
   the run was started from `main`.

Neither app is signed by a paid certificate yet: macOS asks people to allow the app in
*System Settings → Privacy & Security* the first time, and Windows SmartScreen asks them to
choose *More info → Run anyway*.

### Tests

```sh
swift test
```

The tests run against a simulated watch. They run in memory on every platform, and on a
pseudo-terminal on macOS and Linux, which uses the same serial port code as a real USB adapter.
The simulated watch can drop, corrupt and echo
replies, lose USB packets, go silent, or be unplugged mid-transfer. The tests check that the
downloader recovers, or keeps every photo that arrived. They also decode the real photo record in
`docs/examples/`, and check every PNG with an independent decoder. Nothing else needs to be
installed. GitHub Actions runs them on macOS, Windows and Linux.

### Command line

```sh
swift build --product wqv
.build/debug/wqv ports                          # list adapters, with chip and hub detection
.build/debug/wqv download -p /dev/cu.usbserial-XXXX   # on Windows: -p COM3
.build/debug/wqv decode path/to/dump.bin        # turn a raw dump into PNGs
```

PNGs are 1200 × 1200, like the app's; add `--scale 1` for the original 120 × 120. The tool also
builds on Linux, for USB serial cables at `/dev/ttyUSB*`.

## How it works

The watch speaks a simplified IrDA link protocol at 115200 baud. Casio's adapter turns infrared into
ordinary serial data, and a USB serial cable carries it to the computer. The app does the rest:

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
against, and the places where the original notes were wrong.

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
