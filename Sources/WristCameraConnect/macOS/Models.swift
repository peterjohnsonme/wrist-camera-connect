#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import Observation
import WQVKit
import WristCameraConnectCore

extension AppInfo {
    static var libraryRoot: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(shortName, isDirectory: true)
    }
}

/// Opens Finder windows. Since macOS 14, apps take turns being active: unless this app hands
/// over first, Finder opens its window behind ours and it looks as if nothing happened.
@MainActor
enum Finder {
    /// A Finder window with these files or folders selected.
    static func reveal(_ urls: [URL]) {
        NSApplication.shared.yieldActivation(toApplicationWithBundleIdentifier: "com.apple.finder")
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// A Finder window showing this folder's contents.
    static func open(_ folder: URL) {
        NSApplication.shared.yieldActivation(toApplicationWithBundleIdentifier: "com.apple.finder")
        NSWorkspace.shared.open(folder)
    }
}

@MainActor @Observable
final class AppModel {
    let adapters = AdapterMonitor()
    let library = Library(root: AppInfo.libraryRoot)
    let download = DownloadController()
    let photos = PhotosAdder()
    /// Kept here, not in the window, so closing and reopening the window during a download
    /// brings its progress sheet back.
    var showDownload = false
    /// Set by the main window; used to reopen it from the Dock or when quitting mid-download.
    @ObservationIgnored var openMainWindow: (() -> Void)?
}

// MARK: - Adapter

/// Watches for USB-serial adapters coming and going.
@MainActor @Observable
final class AdapterMonitor {
    private(set) var ports: [SerialPortInfo] = []
    var selectedPath: String?
    @ObservationIgnored private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    var selected: SerialPortInfo? { ports.first { $0.path == selectedPath } }

    func refresh() {
        let found = AdapterDiscovery.ports().filter(\.isLikelyAdapter)
        if found != ports { ports = found }
        if selectedPath == nil || !found.contains(where: { $0.path == selectedPath }) {
            selectedPath = found.first?.path       // recommended chips sort first
        }
    }
}

// MARK: - Library

/// The shared PhotoLibrary, observable for SwiftUI, with a cache of decoded images.
@MainActor @Observable
final class Library {
    @ObservationIgnored private let core: PhotoLibrary
    private(set) var runs: [DownloadRun] = []
    private(set) var all: [LibraryPhoto] = []
    private(set) var unique: [LibraryPhoto] = []
    @ObservationIgnored private var images: [String: CGImage] = [:]

    var root: URL { core.root }

    init(root: URL) {
        core = PhotoLibrary(root: root, settings: UserDefaults.standard)
        publish()
    }

    func photos(in runID: String?) -> [LibraryPhoto] { core.photos(in: runID) }

    func image(_ p: LibraryPhoto) -> CGImage? {
        if let img = images[p.id] { return img }
        let img = p.photo.cgImage()
        images[p.id] = img
        return img
    }

    /// Removes downloads from the Downloads list without touching their files or photos.
    func clearFromList(_ ids: Set<String>) {
        core.clearFromList(ids)
        publish()
    }

    func reload() {
        core.reload()
        publish()
    }

    private func publish() {
        if runs != core.runs { runs = core.runs }
        if all.map(\.id) != core.all.map(\.id) { all = core.all }
        if unique.map(\.id) != core.unique.map(\.id) { unique = core.unique }
    }
}

extension Photo {
    /// The photo as an 8-bit grey CGImage, enlarged `scale` times with sharp pixels.
    func cgImage(scale: Int = 1) -> CGImage? {
        let w = WQV.imageSize * max(1, scale)
        guard let provider = CGDataProvider(data: Data(scaledGrey(scale: scale)) as CFData) else { return nil }
        return CGImage(width: w, height: w, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

// MARK: - Download

/// Runs a download through the shared DownloadJob and publishes its state.
@MainActor @Observable
final class DownloadController {
    private(set) var state = DownloadState()
    @ObservationIgnored private let flag = CancelFlag()
    /// Keeps the Mac awake and stops App Nap from slowing the download thread.
    @ObservationIgnored private var activity: NSObjectProtocol?

    var phase: DownloadPhase { state.phase }
    var progress: DownloadProgress? { state.progress }
    var arrived: [Photo] { state.arrived }
    var cancelling: Bool { state.cancelling }
    var isRunning: Bool { state.isRunning }

    func reset() { state.reset() }

    func cancel() {
        state.cancelling = true
        flag.set()
    }

    func start(portPath: String, root: URL, onFinish: @escaping @MainActor () -> Void) {
        guard !isRunning else { return }
        flag.reset()
        state.begin()
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Downloading photos from the watch")
        DownloadJob.start(portPath: portPath, root: root, flag: flag) { [weak self] update in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.apply(update)
                    if update.isFinal { onFinish() }
                }
            }
        }
    }

    private func apply(_ u: DownloadUpdate) {
        state.apply(u)
        if u.isFinal {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            if !NSApplication.shared.isActive { NSApplication.shared.requestUserAttention(.informationalRequest) }
        }
    }
}
#endif
