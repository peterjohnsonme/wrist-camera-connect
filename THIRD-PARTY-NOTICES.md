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
pixel byte is the left pixel. `python/wqv1link.py` follows those corrections and his session
logic, and `python/fake_watch.py` is modelled on his `FakeWatchTransport.cs`. His licence:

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

`python/wqv1link.py` and `WQVKit/` (the Swift library behind the Mac app) were tested against a real
WQV-1 with Casio's PAD-2 serial IR adapter and an FTDI USB-to-RS-232 cable on macOS. Their
downloads were byte-for-byte identical to Open WQV Link's from the same watch. WQVKit uses only
Apple's frameworks (Foundation, IOKit, ImageIO, Photos).

## Libraries

- pyserial (BSD 3-Clause): <https://github.com/pyserial/pyserial>
- pytest (MIT), used only for the tests

## Trademarks

Casio and WQV are trademarks of Casio Computer Co., Ltd. This project is not affiliated
with or endorsed by Casio.
