#if os(macOS)
import AppKit
import SwiftUI
import WQVKit
import WristCameraConnectCore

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
            StatusView(symbol: "dot.radiowaves.left.and.right", title: DownloadText.waitingTitle,
                       detail: DownloadText.waitingDetail(left),
                       spinning: true)
        case .downloading:
            DownloadingView()
        case .finished(let n, _):
            StatusView(symbol: "checkmark.circle.fill", tint: .green,
                       title: DownloadText.finishedTitle(n),
                       detail: model.photos.message ?? DownloadText.finishedDetail,
                       thumbnails: download.arrived)
        case .failed(let message, let saved, _):
            StatusView(symbol: "exclamationmark.triangle.fill", tint: .orange, title: DownloadText.failedTitle,
                       detail: DownloadText.failedDetail(message, saved: saved), thumbnails: download.arrived)
        case .cancelled(let saved, _):
            StatusView(symbol: "xmark.circle", tint: .secondary, title: DownloadText.cancelledTitle,
                       detail: DownloadText.cancelledDetail(saved: saved),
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
                        Text(AdapterText.connection(port))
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
                ForEach(Array(DownloadText.steps.enumerated()), id: \.offset) { Step(n: $0.offset + 1, text: $0.element) }
            }
            Spacer(minLength: 0)
            Label(DownloadText.readOnly, systemImage: "lock.shield")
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
                Text(p.map(DownloadText.photoOf) ?? "")
                Spacer()
                if let left = p.flatMap(DownloadText.timeLeft) { Text(left) }
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            ArrivedStrip(photos: model.download.arrived)
            Spacer(minLength: 0)
            Text(DownloadText.keepStill)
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
                    Text(DownloadText.noAdapterTitle).font(.title2.weight(.semibold))
                    Text(DownloadText.noAdapterDetail).foregroundStyle(.secondary)
                }
            }
            Text("You need").font(.headline)
            let symbols = ["dot.radiowaves.right", "cable.connector", "macbook"]
            ForEach(Array(DownloadText.needs.enumerated()), id: \.offset) { i, need in
                Need(symbol: symbols[i], title: need.title, detail: need.detail)
            }
            Spacer(minLength: 0)
            Text(DownloadText.updatesWhenPlugged)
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
#endif
