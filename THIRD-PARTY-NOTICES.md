# Third-party notices and credits

## Protocol documentation

- **Marcus Gröber**, "Casio WQV-1 Wrist Camera protocol":
  <https://www.mgroeber.de/wqvprot.html>. The frame format, handshake and transfer
  sequence come from these notes. No code from the page is included.
- **Kees Jongenburger**, WQV-2 protocol notes:
  <https://wqv-wristcam.sourceforge.net/protocol/protocol.html>. Josh Main used them to
  settle the pixel nibble order.

## Open WQV Link, by Josh Main (MIT)

<https://github.com/JoshuMain/open-wqv-link>

Josh verified the protocol on a real WQV-1 and corrected Gröber's notes on three points:
data comes in 128-byte packets, the date is hour then minute, and the low nibble of each
pixel byte is the left pixel. This project's protocol code follows those corrections and
his session logic, and its simulated watch is modelled on his `FakeWatchTransport.cs`. His licence:

```
MIT License

Copyright (c) 2026 Joshua Main

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Related projects and hardware research

No code from these projects is included. Their documentation informed our hardware notes:

- **wqvpad**, by cloakedkeys: <https://github.com/cloakedkeys/wqvpad>. Identifies Casio's IR
  adapters: the PAD-1 is a Parallax LiteLink, the PAD-2/2B is an Extended Systems JetEye ESI-9680, and
  the PAD-5 is a USB device with a SigmaTel STIr4200 chip. It also covers USB-to-serial adapter
  choices.
- **Chris Covell**, WQV Link connection guide: <https://chrismcovell.com/WQVLink_Connection_Help/>
- **WQV Blink**, by partlyhuman: <https://github.com/partlyhuman/wqv-blink>. A standalone
  ESP32 + TFDU4101 download device.
- **WQV Palm**, by nptzed (c0lvert): <https://github.com/nptzed/wqv-palm>. A Palm OS
  downloader.

## This project

`Sources/WQVKit/` (the Swift library behind the Mac and Windows apps) was tested against a real
WQV-1 with Casio's PAD-2 serial IR adapter and an FTDI USB-to-RS-232 cable on macOS. Its
downloads were byte-for-byte identical to Open WQV Link's from the same watch. The Windows app
has since downloaded from the same watch too. WQVKit uses only the Swift standard library,
Foundation and each system's own APIs (IOKit on macOS, the Win32 API on Windows); its PNG
encoder and SHA-256 are its own. The Mac app also uses Apple's Photos framework. The app icon
was drawn for this project from a photo of the watch, without Casio's marks.

## Shipped with the Windows app

macOS has the Swift runtime built in, so the Mac app ships no third-party libraries. The Windows app
carries these beside it, with their licence texts in its `licenses` folder (copies are in
[`packaging/windows/licenses/`](packaging/windows/licenses/)):

- **The Swift runtime and Foundation**, from the Swift project: Apache License 2.0 with Runtime
  Library Exception (`Swift-LICENSE.txt`).
- **ICU**, the Unicode library Foundation uses for dates and text (`_FoundationICU.dll`), by
  Unicode, Inc. and others: Unicode License v3, with ICU's notices for the data it includes
  (`ICU-LICENSE.txt`).
- **Microsoft's Visual C++ runtime**, redistributable under Microsoft's terms for it.

The Windows installer is made with Inno Setup, by Jordan Russell and Martijn Laan.

## Trademarks

Casio and WQV are trademarks of Casio Computer Co., Ltd. This project is not affiliated
with or endorsed by Casio.
