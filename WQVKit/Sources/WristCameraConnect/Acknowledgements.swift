import SwiftUI

enum Credits {
    struct Entry: Identifiable {
        let name: String
        let what: String
        let url: String
        var id: String { name }
    }

    static let aboutBlurb = """
    Downloads photos from the Casio WQV-1 wrist camera over infrared.

    Built on the protocol work of Marcus Gröber and Josh Main (Open WQV Link), with help from Kees Jongenburger's notes. See Help › Acknowledgements.

    Casio and WQV are trademarks of Casio Computer Co., Ltd. This app is not affiliated with or endorsed by Casio.
    """

    static let protocolCredits: [Entry] = [
        Entry(name: "Marcus Gröber", what: "Documented the WQV-1 infrared protocol: frames, the handshake and the transfer.",
              url: "https://www.mgroeber.de/wqvprot.html"),
        Entry(name: "Josh Main — Open WQV Link", what: "Verified the protocol on a real watch and corrected it: 128-byte packets, hour before minute, and pixel order. This app's protocol code follows his work.",
              url: "https://github.com/JoshuMain/open-wqv-link"),
        Entry(name: "Kees Jongenburger", what: "WQV-2 protocol notes, used to settle the pixel order.",
              url: "https://wqv-wristcam.sourceforge.net/protocol/protocol.html"),
    ]

    static let relatedCredits: [Entry] = [
        Entry(name: "wqvpad by cloakedkeys", what: "Identified Casio's IR adapters (PAD-1, PAD-2/2B, PAD-5) and USB serial cables that suit them.",
              url: "https://github.com/cloakedkeys/wqvpad"),
        Entry(name: "Chris Covell", what: "WQV Link connection guide.", url: "https://chrismcovell.com/WQVLink_Connection_Help/"),
        Entry(name: "WQV Blink by partlyhuman", what: "A standalone ESP32 download device.", url: "https://github.com/partlyhuman/wqv-blink"),
        Entry(name: "WQV Palm by c0lvert", what: "Downloads WQV photos with a Palm handheld.", url: "https://github.com/nptzed/wqv-palm"),
    ]

    static let openWQVLinkLicense = """
    MIT License

    Copyright (c) 2026 Joshua Main

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
}

struct AcknowledgementsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Acknowledgements").font(.largeTitle.weight(.semibold))
                    Text("\(AppInfo.name) stands on the work of people who kept these watches talking.")
                        .foregroundStyle(.secondary)
                }
                section("The protocol", Credits.protocolCredits)
                section("Related projects", Credits.relatedCredits)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Open WQV Link licence").font(.headline)
                    Text(Credits.openWQVLinkLicense)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                }
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
        }
    }

    private func section(_ title: String, _ entries: [Credits.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            ForEach(entries) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Link(e.name, destination: URL(string: e.url)!).font(.callout.weight(.semibold))
                    Text(e.what).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
