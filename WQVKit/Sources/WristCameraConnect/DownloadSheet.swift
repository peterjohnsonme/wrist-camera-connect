import AppKit
import SwiftUI
import WQVKit

struct DownloadSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Called on close with the new download's folder, if photos were saved.
    let onClose: (URL?) -> Void

    private var download: DownloadController { model.download }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            Divider()
            buttons
                .padding(16)
        }
        .frame(width: 560, height: 470)
        .onAppear { download.reset() }
    }

    @ViewBuilder private var content: some View {
        switch download.phase {
        case .ready:
            if model.adapters.selected == nil {
                HardwareGuide()
            } else {
                ReadyView()
            }
        case .waiting(let left):
            StatusView(symbol: "dot.radiowaves.left.and.right", title: "Looking for your watch…",
                       detail: "Set the watch to IR → COM → PC and point it at the adapter. \(timeText(left)) left.",
                       spinning: true)
        case .downloading:
            DownloadingView()
        case .finished(let n, _):
            StatusView(symbol: "checkmark.circle.fill", tint: .green,
                       title: n == 1 ? "1 photo downloaded" : "\(n) photos downloaded",
                       detail: model.photos.message ?? "They're in your library, and saved in Pictures › \(AppInfo.shortName).",
                       thumbnails: download.arrived)
        case .failed(let message, let saved, _):
            StatusView(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "The download didn't finish",
                       detail: message + savedNote(saved), thumbnails: download.arrived)
        case .cancelled(let saved, _):
            StatusView(symbol: "xmark.circle", tint: .secondary, title: "Download cancelled",
                       detail: saved > 0 ? savedNote(saved).trimmingCharacters(in: .whitespaces) : "Nothing was saved.",
                       thumbnails: download.arrived)
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack {
            if case .failed(_, _, let folder?) = download.phase {
                Button("Show Log") {
                    NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("session.log")])
                }
            }
            Spacer()
            switch download.phase {
            case .ready:
                Button("Cancel") { close(nil) }.keyboardShortcut(.cancelAction)
                Button("Start Download") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.adapters.selected == nil)
            case .waiting, .downloading:
                Button(download.cancelling ? "Cancelling…" : "Cancel") { download.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(download.cancelling)
            case .finished(_, let folder):
                Button("Add All to Photos") {
                    Task { await model.photos.add(model.library.photos(in: folder.lastPathComponent)) }
                }
                .disabled(model.photos.busy)
                Button("Done") { close(folder) }.keyboardShortcut(.defaultAction)
            case .failed(_, let saved, let folder), .cancelled(let saved, let folder):
                Button("Close") { close(saved > 0 ? folder : nil) }.keyboardShortcut(.cancelAction)
                Button("Try Again") { start() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.adapters.selected == nil)
            }
        }
    }

    private func start() {
        guard let port = model.adapters.selected else { return }
        download.start(portPath: port.path, root: model.library.root) { model.library.reload() }
    }

    private func close(_ folder: URL?) {
        download.reset()
        onClose(folder)
        dismiss()
    }

    private func savedNote(_ n: Int) -> String {
        switch n {
        case 0: return ""
        case 1: return " The 1 photo that arrived in full was saved."
        default: return " The \(n) photos that arrived in full were saved."
        }
    }

    private func timeText(_ s: Int) -> String { String(format: "%d:%02d", s / 60, s % 60) }
}

// MARK: - States

struct ReadyView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var adapters = model.adapters
        VStack(alignment: .leading, spacing: 18) {
            Text("Download from Watch").font(.title2.weight(.semibold))
            if adapters.ports.count > 1 {
                Picker("Adapter", selection: $adapters.selectedPath) {
                    ForEach(adapters.ports) { p in Text("\(p.displayName) (\(p.path))").tag(Optional(p.path)) }
                }
            }
            if let port = adapters.selected {
                HStack(spacing: 10) {
                    Image(systemName: port.isBehindHub ? "exclamationmark.triangle.fill" : "cable.connector")
                        .foregroundStyle(port.isBehindHub ? .orange : .green)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(port.displayName).font(.headline)
                        Text(port.isBehindHub
                             ? "Connected through a USB hub or dock. If the download is slow or fails, plug the adapter straight into your Mac."
                             : "Connected directly to your Mac.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
            }
            VStack(alignment: .leading, spacing: 12) {
                Step(n: 1, text: "On the watch, press MODE until you reach IR, then choose COM → PC.")
                Step(n: 2, text: "Point the watch's infrared window at the adapter, 5–10 cm away. Rest it on the desk so it stays still.")
                Step(n: 3, text: "Click Start Download. The watch waits about two minutes for the Mac, and a full watch takes up to six minutes.")
            }
            Spacer(minLength: 0)
            Label("Read-only: nothing on the watch is changed or deleted.", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct Step: View {
    let n: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.callout.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DownloadingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.download.progress
        VStack(spacing: 18) {
            Text("Downloading…").font(.title2.weight(.semibold))
            ProgressView(value: p?.fraction ?? 0)
                .progressViewStyle(.linear)
            HStack {
                Text(p.map { "Photo \($0.currentPhoto) of \($0.photoCount)" } ?? "")
                Spacer()
                if let left = p?.secondsLeft, p?.bytes ?? 0 > 0 {
                    Text(left < 60 ? "About \(Int(left.rounded(.up))) s left" : "About \(Int((left / 60).rounded(.up))) min left")
                }
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            ArrivedStrip(photos: model.download.arrived)
            Spacer(minLength: 0)
            Text("Keep the watch still and facing the adapter.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct ArrivedStrip: View {
    let photos: [Photo]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(photos) { p in
                        PixelImage(image: p.cgImage())
                            .frame(width: 84, height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .transition(.scale.combined(with: .opacity))
                            .id(p.id)
                    }
                }
                .animation(.spring(duration: 0.35), value: photos.count)
            }
            .frame(height: photos.isEmpty ? 0 : 90)
            .onChange(of: photos.count) {
                if let last = photos.last { withAnimation { proxy.scrollTo(last.id, anchor: .trailing) } }
            }
        }
    }
}

struct StatusView: View {
    let symbol: String
    var tint: Color = .accentColor
    let title: String
    let detail: String
    var spinning = false
    var thumbnails: [Photo] = []

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: symbol)
                .font(.system(size: 44))
                .foregroundStyle(tint)
                .symbolEffect(.variableColor.iterative, isActive: spinning)
            Text(title).font(.title2.weight(.semibold))
            Text(detail)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            ArrivedStrip(photos: thumbnails)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Hardware guide

struct HardwareGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "cable.connector.slash")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                    Text("Connect Your Adapter").font(.title2.weight(.semibold))
                    Text("No USB serial adapter is plugged in.").foregroundStyle(.secondary)
                }
            }
            Text("You need").font(.headline)
            Need(symbol: "dot.radiowaves.right", title: "Casio's infrared adapter",
                 detail: "The PC-link adapter that came with the watch. Tested: PAD-2. Expected to work: PAD-2B and the Extended Systems JetEye ESI-9680 it's based on, and the PAD-1.")
            Need(symbol: "cable.connector", title: "A USB to RS-232 (9-pin) cable with an FTDI chip",
                 detail: "macOS has a built-in driver, so there's nothing to install. Avoid null-modem cables.")
            Need(symbol: "macbook", title: "Plug it straight into your Mac",
                 detail: "USB hubs and docks can lose data from the adapter.")
            Spacer(minLength: 0)
            Text("This window updates as soon as the adapter is plugged in.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct Need: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 24)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
