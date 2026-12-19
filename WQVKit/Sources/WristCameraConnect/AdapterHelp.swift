import SwiftUI
import WQVKit

/// The toolbar's adapter status. Click it for what's connected and what's supported.
struct AdapterBadge: View {
    @Environment(AppModel.self) private var model
    @State private var showHelp = false

    var body: some View {
        let port = model.adapters.selected
        Button {
            showHelp.toggle()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(port == nil ? Color.secondary : port!.isBehindHub ? .orange : .green)
                    .frame(width: 8, height: 8)
                Text(port == nil ? "No adapter" : port!.isBehindHub ? "Adapter behind a hub" : "Adapter connected")
                    .font(.callout)
                Image(systemName: "info.circle")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Adapter status and supported hardware")
        .popover(isPresented: $showHelp, arrowEdge: .bottom) {
            AdapterHelpView(port: port)
        }
    }
}

struct AdapterHelpView: View {
    let port: SerialPortInfo?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StatusSection(port: port)
                Divider()
                HardwareSection(title: "Infrared adapter", rows: HardwareRow.irAdapters)
                HardwareSection(title: "USB to serial (RS-232, 9-pin) cable", rows: HardwareRow.usbChips,
                                highlight: port.map { HardwareRow.id(for: $0.chip) })
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tips").font(.headline)
                    Tip("Plug the cable straight into your Mac. Hubs and docks can lose data from the adapter.")
                    Tip("Don't use a null-modem cable or adapter. It swaps the wires that power Casio's adapter.")
                    Tip("Avoid no-name cables that claim an FTDI chip. Counterfeit chips are common.")
                }
            }
            .padding(18)
        }
        .frame(width: 440, height: 520)
    }
}

private struct StatusSection: View {
    let port: SerialPortInfo?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let port {
                    Text(technical(port))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var icon: String {
        guard let port else { return "cable.connector.slash" }
        return port.isBehindHub ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
    }

    private var tint: Color {
        guard let port else { return .secondary }
        return port.isBehindHub ? .orange : .green
    }

    private var title: String {
        guard let port else { return "No adapter connected" }
        return port.displayName
    }

    private var detail: String {
        guard let port else {
            return "Plug a USB to serial cable into your Mac, with Casio's infrared adapter on the other end. This updates as soon as it's connected."
        }
        var s: String
        switch port.chip {
        case .ftdi: s = "Tested and recommended."
        case .pico: s = "Should work with Open WQV Link's Pico bridge firmware. Untested with this app."
        default: s = "This chip hasn't been tested yet. It may work; if it doesn't, an FTDI cable is the safe choice."
        }
        if let hubs = port.hubsAbove {
            s += hubs == 0 ? " Plugged straight into your Mac."
                : " It's connected through \(hubs == 1 ? "a USB hub" : "\(hubs) USB hubs"), which can lose data. If downloads fail or are slow, plug it straight into your Mac."
        }
        return s
    }

    private func technical(_ p: SerialPortInfo) -> String {
        var parts = [p.path]
        if let v = p.vendorID, let d = p.productID { parts.append(String(format: "USB %04X:%04X", v, d)) }
        if let n = p.productName { parts.append(n) }
        return parts.joined(separator: " · ")
    }
}

struct HardwareRow: Identifiable {
    enum Status: String {
        case tested = "Tested"
        case shouldWork = "Should work"
        case untested = "Untested"
        case unsupported = "Not supported"

        var color: Color {
            switch self {
            case .tested: return .green
            case .shouldWork: return .blue
            case .untested: return .secondary
            case .unsupported: return .red
            }
        }
    }

    let id: String
    let name: String
    let note: String
    let status: Status

    static let irAdapters: [HardwareRow] = [
        HardwareRow(id: "pad2", name: "Casio PAD-2", note: "The serial adapter from Casio's PC link kit.", status: .tested),
        HardwareRow(id: "pad2b", name: "Casio PAD-2B · Extended Systems JetEye ESI-9680",
                    note: "The PAD-2/2B is a rebadged JetEye, so a JetEye should behave the same.", status: .shouldWork),
        HardwareRow(id: "pad1", name: "Casio PAD-1",
                    note: "Needs more power from the serial port than some USB cables give.", status: .shouldWork),
        HardwareRow(id: "pad5", name: "Casio PAD-5 and other USB IrDA dongles",
                    note: "They aren't serial ports and macOS has no driver for them.", status: .unsupported),
    ]

    static let usbChips: [HardwareRow] = [
        HardwareRow(id: "ftdi", name: "FTDI (FT232R and similar)",
                    note: "Driver built into macOS; nothing to install.", status: .tested),
        HardwareRow(id: "ch34x", name: "WCH CH340 / CH341",
                    note: "Recent macOS versions include a driver for most of these.", status: .untested),
        HardwareRow(id: "prolific", name: "Prolific PL2303",
                    note: "Needs Prolific's \u{201C}PL2303 Serial\u{201D} driver from the App Store.", status: .untested),
        HardwareRow(id: "cp210x", name: "Silicon Labs CP210x",
                    note: "May need the Silicon Labs driver.", status: .untested),
    ]

    static func id(for chip: SerialPortInfo.Chip) -> String? {
        switch chip {
        case .ftdi: return "ftdi"
        case .ch34x: return "ch34x"
        case .prolific: return "prolific"
        case .cp210x: return "cp210x"
        default: return nil
        }
    }
}

private struct HardwareSection: View {
    let title: String
    let rows: [HardwareRow]
    var highlight: String?? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 10) {
                    Text(row.status.rawValue)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(row.status.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(row.status.color.opacity(0.14)))
                        .frame(width: 92, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(row.name).font(.callout.weight(.medium))
                            if case .some(.some(let id)) = highlight, id == row.id {
                                Text("connected").font(.caption2).foregroundStyle(.green)
                            }
                        }
                        Text(row.note).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

private struct Tip: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
