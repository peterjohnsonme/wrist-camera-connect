import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WQVKit

enum SidebarItem: Hashable {
    case all
    case run(String)
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var sidebar: SidebarItem? = .all
    @State private var selection: LibraryPhoto.ID?
    @State private var showInspector = true
    @AppStorage("thumbnailSize") private var thumbnailSize = 168.0

    private var photos: [LibraryPhoto] {
        if case .run(let id) = sidebar { return model.library.photos(in: id) }
        return model.library.photos(in: nil)
    }

    private var selected: LibraryPhoto? { photos.first { $0.id == selection } }

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            Gallery(photos: photos, selection: $selection, size: thumbnailSize, onDownload: { model.showDownload = true })
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !photos.isEmpty {
                        HStack {
                            Spacer()
                            Image(systemName: "photo").imageScale(.small).foregroundStyle(.secondary)
                            Slider(value: $thumbnailSize, in: 96...360)
                                .frame(width: 160)
                                .help("Thumbnail size")
                            Image(systemName: "photo").imageScale(.large).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.bar)
                    }
                }
                .navigationTitle(title)
                .navigationSubtitle(subtitle)
        }
        .inspector(isPresented: $showInspector) {
            PhotoInspector(photo: selected)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { AdapterBadge() }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.showDownload = true
                } label: {
                    Label("Download from Watch", systemImage: "applewatch.radiowaves.left.and.right")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .help("Download every photo from the watch")
                .keyboardShortcut("d", modifiers: .command)
                Button {
                    showInspector.toggle()
                } label: {
                    Label("Info", systemImage: "sidebar.trailing")
                }
                .help("Show or hide photo info")
            }
        }
        .sheet(isPresented: Bindable(model).showDownload) {
            DownloadSheet { folder in
                if let folder { sidebar = .run(folder.lastPathComponent) }
            }
        }
        .onChange(of: sidebar) { selection = nil }
        .removalConfirmation(sidebar: $sidebar)
        .onAppear { model.openMainWindow = { [openWindow] in openWindow(id: "main") } }
        // Pick up anything changed in Finder while the app was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.library.reload()
        }
        .overlay(alignment: .bottom) {
            if let message = model.photos.message {
                Text(message)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 4, y: 2)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: message) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { model.photos.message = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: model.photos.message)
    }

    private var title: String {
        if case .run(let id) = sidebar, let run = model.library.runs.first(where: { $0.id == id }) {
            return run.date.formatted(date: .abbreviated, time: .shortened)
        }
        return "All Photos"
    }

    private var subtitle: String {
        let n = photos.count
        return n == 1 ? "1 photo" : "\(n) photos"
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Section("Library") {
                Label("All Photos", systemImage: "photo.on.rectangle")
                    .badge(model.library.unique.count)
                    .tag(SidebarItem.all)
            }
            if !model.library.runs.isEmpty {
                Section("Downloads") {
                    ForEach(model.library.runs) { run in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(run.date.formatted(date: .abbreviated, time: .shortened))
                            Text(run.isPartial ? "\(run.photoCount) photos · incomplete" : "\(run.photoCount) photos")
                                .font(.caption)
                                .foregroundStyle(run.isPartial ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        }
                        .tag(SidebarItem.run(run.id))
                        .contextMenu {
                            Button("Add All to Photos") {
                                Task { await model.photos.add(model.library.photos(in: run.id)) }
                            }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([run.folder]) }
                            Divider()
                            Button("Move to Trash…", role: .destructive) { model.requestRemoval([run.id]) }
                            Button("Move All Downloads to Trash…", role: .destructive) {
                                model.requestRemoval(Set(model.library.runs.map(\.id)))
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if case .run(let id) = selection { model.requestRemoval([id]) }
        }
    }
}

// MARK: - Gallery

/// A WQV photo scaled up with hard pixel edges, the way it looked on the watch.
struct PixelImage: View {
    let image: CGImage?

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.none)
                .aspectRatio(1, contentMode: .fit)
        } else {
            Rectangle().fill(.quaternary).aspectRatio(1, contentMode: .fit)
        }
    }
}

struct Gallery: View {
    @Environment(AppModel.self) private var model
    let photos: [LibraryPhoto]
    @Binding var selection: LibraryPhoto.ID?
    let size: Double
    let onDownload: () -> Void

    var body: some View {
        if photos.isEmpty {
            ContentUnavailableView {
                Label("No Photos Yet", systemImage: "camera")
            } description: {
                Text("Connect your infrared adapter, set the watch to IR → COM → PC, and download its photos.")
            } actions: {
                Button("Download from Watch", action: onDownload)
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size * 1.25), spacing: 18)], spacing: 22) {
                    ForEach(photos) { p in
                        PhotoTile(photo: p, image: model.library.image(p), selected: selection == p.id)
                            .onTapGesture { selection = p.id }
                    }
                }
                .padding(20)
            }
            .background(.background)
            .onTapGesture { selection = nil }
        }
    }
}

struct PhotoTile: View {
    let photo: LibraryPhoto
    let image: CGImage?
    let selected: Bool

    var body: some View {
        VStack(spacing: 6) {
            PixelImage(image: image)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor.opacity(0.25) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            Text(photo.photo.date?.formatted(date: .abbreviated, time: .shortened) ?? "No date")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onDrag { Exporter.dragProvider(for: photo.photo) }
        .contextMenu { PhotoActions(photo: photo) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(photo.photo.name.isEmpty ? "Photo \(photo.photo.index)" : photo.photo.name)
    }
}

// MARK: - Inspector

struct PhotoActions: View {
    @Environment(AppModel.self) private var model
    let photo: LibraryPhoto

    var body: some View {
        let inPhotos = model.photos.isAdded(photo)
        Button {
            Task { await model.photos.add([photo]) }
        } label: {
            Label(inPhotos ? "In Photos" : "Add to Photos", systemImage: inPhotos ? "checkmark" : "photo.badge.plus")
        }
        .disabled(inPhotos || model.photos.busy)
        Button {
            Exporter.export(photo.photo)
        } label: {
            Label("Export…", systemImage: "square.and.arrow.up")
        }
        if let url = photo.pngURL {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}

struct PhotoInspector: View {
    @Environment(AppModel.self) private var model
    let photo: LibraryPhoto?

    var body: some View {
        if let photo {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PixelImage(image: model.library.image(photo))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(photo.photo.name.isEmpty ? "Untitled" : photo.photo.name)
                            .font(.title3.weight(.semibold))
                        Text(photo.photo.date?.formatted(date: .complete, time: .shortened) ?? "The watch recorded no valid date")
                            .foregroundStyle(.secondary)
                    }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Size").foregroundStyle(.secondary)
                            Text("120 × 120, 16 greys")
                        }
                        GridRow {
                            Text("On watch").foregroundStyle(.secondary)
                            Text("Photo \(photo.photo.index)")
                        }
                        GridRow {
                            Text("Downloaded").foregroundStyle(.secondary)
                            Text(photo.run.date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    .font(.callout)
                    VStack(alignment: .leading, spacing: 8) {
                        PhotoActions(photo: photo)
                    }
                    .buttonStyle(.bordered)
                    .labelStyle(.titleAndIcon)
                    Text("Photos gets a 1200 × 1200 PNG, with every watch pixel a sharp 10 × 10 square. Export lets you choose that or the original 120 × 120.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "photo", description: Text("Select a photo to see its details."))
        }
    }
}

// MARK: - Removing downloads

private struct RemovalConfirmation: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var sidebar: SidebarItem?

    func body(content: Content) -> some View {
        let ids = model.removalRequest ?? []
        content.alert(title(ids), isPresented: Binding(
            get: { model.removalRequest != nil },
            set: { if !$0 { model.removalRequest = nil } }
        )) {
            Button("Move to Trash", role: .destructive) { remove(ids) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(message(ids))
        }
    }

    private func title(_ ids: Set<String>) -> String {
        ids.count == 1 ? "Move this download to the Trash?" : "Move all \(ids.count) downloads to the Trash?"
    }

    private func message(_ ids: Set<String>) -> String {
        let library = model.library
        let lost = library.photosLost(removing: ids)
        let remaining = library.unique.count - lost
        var s: String
        if lost == 0 {
            s = "Every photo in it is also in another download, so your library won't change."
        } else if remaining == 0 {
            s = "Your library will be empty."
        } else {
            s = "\(lost == 1 ? "1 photo" : "\(lost) photos") will no longer be in your library."
        }
        s += " You can put \(ids.count == 1 ? "the folder" : "the folders") back from the Trash in Finder."
        s += " Photos you added to Apple Photos aren't affected."
        return s
    }

    private func remove(_ ids: Set<String>) {
        if case .run(let id) = sidebar, ids.contains(id) { sidebar = .all }
        do {
            try model.library.moveToTrash(ids)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

extension View {
    func removalConfirmation(sidebar: Binding<SidebarItem?>) -> some View {
        modifier(RemovalConfirmation(sidebar: sidebar))
    }
}
