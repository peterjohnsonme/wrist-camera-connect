#if os(macOS)
import SwiftUI
import WQVKit
import WristCameraConnectCore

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
                Text(AdapterText.badge(port))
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
                    ForEach(AdapterText.tips, id: \.self) { Tip($0) }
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

    private var title: String { AdapterText.title(port) }
    private var detail: String { AdapterText.detail(port) }
    private func technical(_ p: SerialPortInfo) -> String { p.technicalSummary }
}

extension HardwareRow.Status {
    var color: Color {
        switch self {
        case .tested: return .green
        case .shouldWork: return .blue
        case .untested: return .secondary
        case .unsupported: return .red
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
#endif
