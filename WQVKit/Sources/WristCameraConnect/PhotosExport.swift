import AppKit
import Observation
import Photos
import WQVKit

extension AppInfo {
    /// Every file we hand out is a PNG at 10x (1200 x 1200): lossless, so the 16 greys and
    /// hard pixel edges survive, and big enough that other apps never smooth it into a blur.
    /// The exact 120 x 120 data is always kept in dump.bin.
    static let exportScale = 10
}

/// Adds photos to the Photos library (add-only access), remembering which are already there.
@MainActor @Observable
final class PhotosAdder {
    private static let defaultsKey = "addedToPhotos"
    private(set) var added: Set<String>
    private(set) var busy = false
    /// A short confirmation or error, shown briefly over the gallery.
    var message: String?

    init() {
        added = Set(UserDefaults.standard.stringArray(forKey: Self.defaultsKey) ?? [])
    }

    func isAdded(_ p: LibraryPhoto) -> Bool { added.contains(p.contentKey) }

    func add(_ photos: [LibraryPhoto]) async {
        var seen = Set<String>()
        let todo = photos.filter { !added.contains($0.contentKey) && seen.insert($0.contentKey).inserted }
        guard !todo.isEmpty else {
            message = photos.count == 1 ? "Already in Photos" : "These photos are already in Photos"
            return
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            let alert = NSAlert()
            alert.messageText = "\(AppInfo.name) can't add to Photos"
            alert.informativeText = "Allow it in System Settings › Privacy & Security › Photos, then try again."
            alert.addButton(withTitle: "Open System Settings")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
            }
            return
        }
        busy = true
        defer { busy = false }
        do {
            let items: [(data: Data, date: Date?, name: String)] = try todo.map {
                (try $0.photo.pngData(scale: AppInfo.exportScale), $0.photo.date, $0.photo.fileName)
            }
            // @Sendable: Photos runs this on its own queue, and older compilers (Swift 6.0/6.1)
            // otherwise treat it as main-actor code being sent away.
            try await PHPhotoLibrary.shared().performChanges { @Sendable in
                for item in items {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = item.name
                    request.addResource(with: .photo, data: item.data, options: options)
                    request.creationDate = item.date      // so Photos files it on the day it was taken
                }
            }
            added.formUnion(todo.map(\.contentKey))
            UserDefaults.standard.set(Array(added), forKey: Self.defaultsKey)
            message = todo.count == 1 ? "Added to Photos" : "Added \(todo.count) photos to Photos"
        } catch {
            message = "Couldn't add to Photos: \(error.localizedDescription)"
        }
    }
}

@MainActor
enum Exporter {
    private static let sizeKey = "exportSizeLarge"

    /// Save panel with a Size choice: Original (the exact 120 x 120 watch data, the default)
    /// or Large (1200 x 1200, sharp 10 x 10 pixels). The last choice is remembered.
    static func export(_ photo: Photo) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = photo.fileName
        panel.canCreateDirectories = true

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Original (120 × 120)", "Large (1200 × 1200)"])
        popup.selectItem(at: UserDefaults.standard.bool(forKey: sizeKey) ? 1 : 0)
        let label = NSTextField(labelWithString: "Size:")
        let row = NSStackView(views: [label, popup])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        panel.accessoryView = row

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let large = popup.indexOfSelectedItem == 1
        UserDefaults.standard.set(large, forKey: sizeKey)
        do {
            try photo.pngData(scale: large ? AppInfo.exportScale : 1).write(to: url)
            stampDate(photo, url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// A full-size PNG in a temporary folder, for dragging out of the app.
    static func dragProvider(for photo: Photo) -> NSItemProvider {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("WristCameraConnect-drag", isDirectory: true)
        let url = dir.appendingPathComponent(photo.fileName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try photo.pngData(scale: AppInfo.exportScale).write(to: url, options: .atomic)
            stampDate(photo, url)
        } catch {
            return NSItemProvider()
        }
        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
    }

    private static func stampDate(_ photo: Photo, _ url: URL) {
        if let date = photo.date {
            try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
    }
}
