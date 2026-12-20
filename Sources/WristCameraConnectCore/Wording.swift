import Foundation
import WQVKit

// Everything the apps say, so the Mac and Windows apps say the same thing.

extension SerialPortInfo {
    public var displayName: String {
        switch chip {
        case .ftdi: return "FTDI USB serial adapter"
        case .ch34x: return "CH34x USB serial adapter"
        case .prolific: return "Prolific USB serial adapter"
        case .cp210x: return "Silicon Labs USB serial adapter"
        case .pico: return "Raspberry Pi Pico bridge"
        case .otherUSB: return productName ?? "USB serial adapter"
        case .notUSB: return path
        }
    }

    public var isBehindHub: Bool { (hubsAbove ?? 0) > 0 }

    /// Port, USB IDs and product name, for the adapter details.
    public var technicalSummary: String {
        var parts = [path]
        if let v = vendorID, let d = productID { parts.append(String(format: "USB %04X:%04X", v, d)) }
        if let n = productName { parts.append(n) }
        return parts.joined(separator: " · ")
    }
}

public enum AdapterText {
    /// The short status shown in the toolbar.
    public static func badge(_ port: SerialPortInfo?) -> String {
        guard let port else { return "No adapter" }
        return port.isBehindHub ? "Adapter behind a hub" : "Adapter connected"
    }

    public static func title(_ port: SerialPortInfo?) -> String {
        port?.displayName ?? "No adapter connected"
    }

    public static func detail(_ port: SerialPortInfo?) -> String {
        guard let port else {
            return "Plug a USB to serial cable into your \(AppInfo.computer), with Casio's infrared adapter on the other end. This updates as soon as it's connected."
        }
        var s: String
        switch port.chip {
        case .ftdi: s = "Tested and recommended."
        case .pico: s = "Should work with Open WQV Link's Pico bridge firmware. Untested with this app."
        default: s = "This chip hasn't been tested yet. It may work; if it doesn't, an FTDI cable is the safe choice."
        }
        if let hubs = port.hubsAbove {
            s += hubs == 0 ? " Plugged straight into your \(AppInfo.computer)."
                : " It's connected through \(hubs == 1 ? "a USB hub" : "\(hubs) USB hubs"), which can lose data. If downloads fail or are slow, plug it straight into your \(AppInfo.computer)."
        }
        return s
    }

    /// The line under the adapter in the download window.
    public static func connection(_ port: SerialPortInfo) -> String {
        port.isBehindHub
            ? "Connected through a USB hub or dock. If the download is slow or fails, plug the adapter straight into your \(AppInfo.computer)."
            : port.hubsAbove == nil ? "Connected as \(port.path)." : "Connected directly to your \(AppInfo.computer)."
    }

    public static var tips: [String] {
        [
            "Plug the cable straight into your \(AppInfo.computer). Hubs and docks can lose data from the adapter.",
            "Don't use a null-modem cable or adapter. It swaps the wires that power Casio's adapter.",
            "Avoid no-name cables that claim an FTDI chip. Counterfeit chips are common.",
        ]
    }
}

public struct HardwareRow: Identifiable, Sendable {
    public enum Status: String, Sendable {
        case tested = "Tested"
        case shouldWork = "Should work"
        case untested = "Untested"
        case unsupported = "Not supported"
    }

    public let id: String
    public let name: String
    public let note: String
    public let status: Status

    public static let irAdapters: [HardwareRow] = [
        HardwareRow(id: "pad2", name: "Casio PAD-2", note: "The serial adapter from Casio's PC link kit.", status: .tested),
        HardwareRow(id: "pad2b", name: "Casio PAD-2B · Extended Systems JetEye ESI-9680",
                    note: "The PAD-2/2B is a rebadged JetEye, so a JetEye should behave the same.", status: .shouldWork),
        HardwareRow(id: "pad1", name: "Casio PAD-1",
                    note: "Needs more power from the serial port than some USB cables give.", status: .shouldWork),
        HardwareRow(id: "pad5", name: "Casio PAD-5 and other USB IrDA dongles",
                    note: "They aren't serial ports, and this app needs one.", status: .unsupported),
    ]

    public static var usbChips: [HardwareRow] {
        #if os(macOS)
        let notes = ["Driver built into macOS; nothing to install.",
                     "Recent macOS versions include a driver for most of these.",
                     "Needs Prolific's \u{201C}PL2303 Serial\u{201D} driver from the App Store.",
                     "May need the Silicon Labs driver."]
        #else
        let notes = ["Windows installs the driver by itself the first time it's plugged in.",
                     "Windows usually installs the driver by itself; otherwise it's on WCH's website.",
                     "Prolific's current Windows driver refuses many older and imitation chips.",
                     "Windows usually installs the driver by itself; otherwise it's on Silicon Labs' website."]
        #endif
        return [
            HardwareRow(id: "ftdi", name: "FTDI (FT232R and similar)", note: notes[0], status: .tested),
            HardwareRow(id: "ch34x", name: "WCH CH340 / CH341", note: notes[1], status: .untested),
            HardwareRow(id: "prolific", name: "Prolific PL2303", note: notes[2], status: .untested),
            HardwareRow(id: "cp210x", name: "Silicon Labs CP210x", note: notes[3], status: .untested),
        ]
    }

    public static func id(for chip: SerialPortInfo.Chip) -> String? {
        switch chip {
        case .ftdi: return "ftdi"
        case .ch34x: return "ch34x"
        case .prolific: return "prolific"
        case .cp210x: return "cp210x"
        default: return nil
        }
    }
}

public enum DownloadText {
    public static let title = "Download from Watch"
    public static let readOnly = "Read-only: nothing on the watch is changed or deleted."
    public static let keepStill = "Keep the watch still and facing the adapter."

    public static var steps: [String] {
        [
            "On the watch, press MODE until you reach IR, then choose COM → PC.",
            "Point the watch's infrared window at the adapter, 5–10 cm away. Rest it on the desk so it stays still.",
            "Click Start Download. The watch waits about two minutes for the \(AppInfo.computer), and a full watch takes up to six minutes.",
        ]
    }

    /// What's needed, shown when no adapter is plugged in: (title, detail).
    public static var needs: [(title: String, detail: String)] {
        #if os(macOS)
        let cable = "macOS has a built-in driver, so there's nothing to install. Avoid null-modem cables."
        #else
        let cable = "Windows installs its driver by itself the first time you plug it in. Avoid null-modem cables."
        #endif
        return [
            ("Casio's infrared adapter",
             "The PC-link adapter that came with the watch. Tested: PAD-2. Expected to work: PAD-2B and the Extended Systems JetEye ESI-9680 it's based on, and the PAD-1."),
            ("A USB to RS-232 (9-pin) cable with an FTDI chip", cable),
            ("Plug it straight into your \(AppInfo.computer)", "USB hubs and docks can lose data from the adapter."),
        ]
    }

    public static let noAdapterTitle = "Connect Your Adapter"
    public static let noAdapterDetail = "No USB serial adapter is plugged in."
    public static let updatesWhenPlugged = "This window updates as soon as the adapter is plugged in."

    public static let waitingTitle = "Looking for your watch…"
    public static func waitingDetail(_ secondsLeft: Int) -> String {
        "Set the watch to IR → COM → PC and point it at the adapter. \(time(secondsLeft)) left."
    }

    public static let downloadingTitle = "Downloading…"
    public static func photoOf(_ p: DownloadProgress) -> String { "Photo \(p.currentPhoto) of \(p.photoCount)" }
    public static func timeLeft(_ p: DownloadProgress) -> String? {
        guard let left = p.secondsLeft, p.bytes > 0 else { return nil }
        return left < 60 ? "About \(Int(left.rounded(.up))) s left" : "About \(Int((left / 60).rounded(.up))) min left"
    }

    public static func finishedTitle(_ n: Int) -> String { n == 1 ? "1 photo downloaded" : "\(n) photos downloaded" }
    public static var finishedDetail: String {
        #if os(macOS)
        return "They're in your library, and saved in Pictures › \(AppInfo.shortName)."
        #else
        return "They're in your library, and saved in Pictures › \(AppInfo.shortName), where the Photos app finds them too."
        #endif
    }
    public static let failedTitle = "The download didn't finish"
    public static func failedDetail(_ message: String, saved: Int) -> String { message + savedNote(saved) }
    public static let cancelledTitle = "Download cancelled"
    public static func cancelledDetail(saved: Int) -> String {
        saved > 0 ? savedNote(saved).trimmingCharacters(in: .whitespaces) : "Nothing was saved."
    }

    public static func savedNote(_ n: Int) -> String {
        switch n {
        case 0: return ""
        case 1: return " The 1 photo that arrived in full was saved."
        default: return " The \(n) photos that arrived in full were saved."
        }
    }

    public static func time(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }

    public static let quitTitle = "A download is in progress"
    public static let quitDetail = "If you quit now, the download stops. Photos that have arrived in full are kept."
}

public enum LibraryText {
    public static let emptyTitle = "No Photos Yet"
    public static let emptyDetail = "Connect your infrared adapter, set the watch to IR → COM → PC, and download its photos."
    public static func count(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }
    public static func runSummary(_ run: DownloadRun) -> String {
        run.isPartial ? "\(run.photoCount) photos · incomplete" : "\(run.photoCount) photos"
    }
    public static let size = "120 × 120, 16 greys"
    public static let noDate = "The watch recorded no valid date"
    public static let exportSizes = ["Original (120 × 120)", "Large (1200 × 1200)"]
    public static let exportSizeKey = "exportSizeLarge"
}

public enum Credits {
    public struct Entry: Identifiable, Sendable {
        public let name: String
        public let what: String
        public let url: String
        public var id: String { name }
    }

    public static let aboutBlurb = """
    Downloads photos from the Casio WQV-1 wrist camera over infrared.

    Built on the protocol work of Marcus Gröber and Josh Main (Open WQV Link), with help from Kees Jongenburger's notes. See Help › Acknowledgements.

    Casio and WQV are trademarks of Casio Computer Co., Ltd. This app is not affiliated with or endorsed by Casio.
    """

    public static let protocolCredits: [Entry] = [
        Entry(name: "Marcus Gröber", what: "Documented the WQV-1 infrared protocol: frames, the handshake and the transfer.",
              url: "https://www.mgroeber.de/wqvprot.html"),
        Entry(name: "Josh Main — Open WQV Link", what: "Verified the protocol on a real watch and corrected it: 128-byte packets, hour before minute, and pixel order. This app's protocol code follows his work.",
              url: "https://github.com/JoshuMain/open-wqv-link"),
        Entry(name: "Kees Jongenburger", what: "WQV-2 protocol notes, used to settle the pixel order.",
              url: "https://wqv-wristcam.sourceforge.net/protocol/protocol.html"),
    ]

    public static let relatedCredits: [Entry] = [
        Entry(name: "wqvpad by cloakedkeys", what: "Identified Casio's IR adapters (PAD-1, PAD-2/2B, PAD-5) and USB serial cables that suit them.",
              url: "https://github.com/cloakedkeys/wqvpad"),
        Entry(name: "Chris Covell", what: "WQV Link connection guide.", url: "https://chrismcovell.com/WQVLink_Connection_Help/"),
        Entry(name: "WQV Blink by partlyhuman", what: "A standalone ESP32 download device.", url: "https://github.com/partlyhuman/wqv-blink"),
        Entry(name: "WQV Palm by c0lvert", what: "Downloads WQV photos with a Palm handheld.", url: "https://github.com/nptzed/wqv-palm"),
    ]

    public static let openWQVLinkLicense = """
    MIT License

    Copyright (c) 2026 Joshua Main

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """

    /// Everything above as plain text, for a text view.
    public static var plainText: String {
        var s = "\(AppInfo.name) stands on the work of people who kept these watches talking.\n\n"
        for (title, entries) in [("The protocol", protocolCredits), ("Related projects", relatedCredits)] {
            s += title.uppercased() + "\n\n"
            for e in entries { s += "\(e.name)\n\(e.what)\n\(e.url)\n\n" }
        }
        return s + "OPEN WQV LINK LICENCE\n\n" + openWQVLinkLicense
    }
}
