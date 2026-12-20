import AppKit
import CryptoKit
import Foundation
import Observation
import WQVKit

enum AppInfo {
    /// Display name, used everywhere the user sees the app's name.
    static let name = "Wrist Camera Connect"
    /// Library folder under ~/Pictures.
    static let shortName = "Wrist Camera Connect"
    static let helloWait: TimeInterval = 120          // the watch gives up after about two minutes

    static var libraryRoot: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(shortName, isDirectory: true)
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
    /// Downloads waiting for the user to confirm moving them to the Trash.
    var removalRequest: Set<String>?

    func requestRemoval(_ ids: Set<String>) {
        if !ids.isEmpty { removalRequest = ids }
    }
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

extension SerialPortInfo {
    var displayName: String {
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

    var isBehindHub: Bool { (hubsAbove ?? 0) > 0 }
}

// MARK: - Library

struct DownloadRun: Identifiable, Hashable {
    let id: String              // folder name
    let folder: URL
    let date: Date
    let photoCount: Int
    let isPartial: Bool
}

struct LibraryPhoto: Identifiable, Hashable {
    let id: String              // "<run>/<index>"
    let contentKey: String      // same picture + date => same key, for "All Photos" de-duplication
    let photo: Photo
    let run: DownloadRun
    var pngURL: URL? {
        let url = run.folder.appendingPathComponent(photo.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Every download kept under ~/Pictures/Wrist Camera Connect, one folder per download.
@MainActor @Observable
final class Library {
    let root: URL
    private(set) var runs: [DownloadRun] = []
    private(set) var all: [LibraryPhoto] = []          // every photo of every download
    private(set) var unique: [LibraryPhoto] = []       // de-duplicated, newest first
    @ObservationIgnored private var images: [String: CGImage] = [:]

    init(root: URL) {
        self.root = root
        reload()
    }

    func photos(in runID: String?) -> [LibraryPhoto] {
        guard let runID else { return unique }
        return all.filter { $0.run.id == runID }
    }

    func image(_ p: LibraryPhoto) -> CGImage? {
        if let img = images[p.id] { return img }
        let img = p.photo.cgImage()
        images[p.id] = img
        return img
    }

    func reload() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey],
                                                   options: [.skipsHiddenFiles])) ?? []
        var runs: [DownloadRun] = []
        var all: [LibraryPhoto] = []
        for folder in folders {
            let dump = folder.appendingPathComponent("dump.bin"), partial = folder.appendingPathComponent("partial.bin")
            let isPartial = !fm.fileExists(atPath: dump.path)
            guard let data = fm.contents(atPath: (isPartial ? partial : dump).path) else { continue }
            let photos = Photo.decode(records: [UInt8](data))
            let date = Self.runDate(folder) ?? Date.distantPast
            let run = DownloadRun(id: folder.lastPathComponent, folder: folder, date: date,
                                  photoCount: photos.count, isPartial: isPartial)
            runs.append(run)
            for p in photos {
                var h = SHA256()
                h.update(data: Data(p.dateBytes + p.pixels))
                let key = h.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
                all.append(LibraryPhoto(id: "\(run.id)/\(p.index)", contentKey: key, photo: p, run: run))
            }
        }
        runs.sort { $0.date > $1.date }
        var seen = Set<String>()
        var unique: [LibraryPhoto] = []
        for p in all.sorted(by: { $0.run.date > $1.run.date }) where seen.insert(p.contentKey).inserted {
            unique.append(p)
        }
        unique.sort { ($0.photo.date ?? .distantPast, $0.photo.index) > ($1.photo.date ?? .distantPast, $1.photo.index) }
        self.runs = runs
        self.all = all
        self.unique = unique
    }

    /// How many distinct photos would no longer be in the library if these downloads went:
    /// photos that also exist in a download being kept don't count.
    func photosLost(removing ids: Set<String>) -> Int {
        let kept = Set(all.filter { !ids.contains($0.run.id) }.map(\.contentKey))
        return Set(all.filter { ids.contains($0.run.id) }.map(\.contentKey)).subtracting(kept).count
    }

    /// Moves download folders to the Trash, so they can be put back from Finder. Only folders
    /// of listed downloads, directly inside `root`, are touched.
    func moveToTrash(_ ids: Set<String>) throws {
        defer { reload() }
        for run in runs where ids.contains(run.id) {
            guard run.folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL else { continue }
            try FileManager.default.trashItem(at: run.folder, resultingItemURL: nil)
        }
    }

    private static func runDate(_ folder: URL) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        if let d = f.date(from: String(folder.lastPathComponent.prefix(15))) { return d }
        return (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }
}

// MARK: - Download

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
    func reset() { lock.withLock { value = false } }
}

/// Runs a download on its own thread (the session blocks) and publishes its progress.
@MainActor @Observable
final class DownloadController {
    enum Phase: Equatable {
        case ready
        case waiting(secondsLeft: Int)
        case downloading
        case finished(count: Int, folder: URL)
        case failed(message: String, saved: Int, folder: URL?)
        case cancelled(saved: Int, folder: URL?)
    }

    private(set) var phase: Phase = .ready
    private(set) var progress: DownloadProgress?
    private(set) var arrived: [Photo] = []
    private(set) var cancelling = false
    @ObservationIgnored private let flag = CancelFlag()
    /// Keeps the Mac awake and stops App Nap from slowing the download thread.
    @ObservationIgnored private var activity: NSObjectProtocol?

    var isRunning: Bool {
        switch phase {
        case .waiting, .downloading: return true
        default: return false
        }
    }

    func reset() {
        guard !isRunning else { return }
        phase = .ready
        progress = nil
        arrived = []
    }

    func cancel() {
        cancelling = true
        flag.set()
    }

    func start(portPath: String, root: URL, onFinish: @escaping @MainActor () -> Void) {
        guard !isRunning else { return }
        flag.reset()
        cancelling = false
        arrived = []
        progress = nil
        phase = .waiting(secondsLeft: Int(AppInfo.helloWait))
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Downloading photos from the watch")
        let flag = self.flag
        let post: @Sendable (Update) -> Void = { [weak self] update in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.apply(update)
                    if update.isFinal { onFinish() }
                }
            }
        }
        let thread = Thread {
            Self.perform(portPath: portPath, root: root, flag: flag, post: post)
        }
        thread.name = "WQV download"
        thread.start()
    }

    enum Update: Sendable {
        case waiting(Int)
        case progress(DownloadProgress)
        case photo(Photo)
        case finished(Int, URL)
        case failed(String, Int, URL?)
        case cancelled(Int, URL?)

        var isFinal: Bool {
            switch self {
            case .finished, .failed, .cancelled: return true
            default: return false
            }
        }
    }

    private func apply(_ u: Update) {
        switch u {
        case .waiting(let s): phase = .waiting(secondsLeft: s)
        case .progress(let p):
            phase = .downloading
            progress = p
        case .photo(let p): arrived.append(p)
        case .finished(let n, let folder): phase = .finished(count: n, folder: folder)
        case .failed(let m, let n, let folder): phase = .failed(message: m, saved: n, folder: folder)
        case .cancelled(let n, let folder): phase = .cancelled(saved: n, folder: folder)
        }
        if u.isFinal {
            cancelling = false
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            if !NSApplication.shared.isActive { NSApplication.shared.requestUserAttention(.informationalRequest) }
        }
    }

    /// The whole download, blocking. Runs on a background thread. Read-only toward the
    /// watch; every file is new (DownloadStore never overwrites).
    nonisolated private static func perform(portPath: String, root: URL, flag: CancelFlag,
                                            post: @escaping @Sendable (Update) -> Void) {
        let folder: URL
        do {
            folder = try DownloadStore.makeRunFolder(in: root)
        } catch {
            post(.failed("Couldn't create a folder for the photos: \(error.localizedDescription)", 0, nil))
            return
        }
        let trace = (try? TraceLog(url: folder.appendingPathComponent("session.log"),
                                   header: "\(AppInfo.name) download from \(portPath)")) ?? (try! TraceLog())
        trace.note("open \(portPath) 115200 8N1 dtr=true rts=true")
        let port: SerialPort
        do {
            port = try SerialPort(path: portPath)
        } catch {
            trace.note("failed: \(error)")
            post(.failed(friendly(error), 0, folder))
            return
        }
        var options = SessionOptions()
        options.helloWait = AppInfo.helloWait
        let session = Session(transport: port, trace: trace, options: options, isCancelled: { flag.isSet })
        do {
            try session.connect { n in
                let left = AppInfo.helloWait - Double(n) * options.helloInterval
                if n % 5 == 1 { post(.waiting(max(0, Int(left.rounded())))) }
            }
            var shown = 0
            let result = try session.downloadAll { p in
                post(.progress(p))
                let whole = min(p.photoCount, session.received.count / WQV.recordSize)
                while shown < whole {
                    let rec = Array(session.received[(shown * WQV.recordSize)..<((shown + 1) * WQV.recordSize)])
                    if var photo = Photo.decode(records: rec).first {
                        photo.index = shown + 1
                        post(.photo(photo))
                    }
                    shown += 1
                }
            }
            port.close()
            try DownloadStore.writeNew(Data(result.records), named: "dump.bin", in: folder)
            if !result.trailing.isEmpty {
                try DownloadStore.writeNew(Data(result.trailing), named: "extra.bin", in: folder)
            }
            let saved = try DownloadStore.savePhotos(Photo.decode(records: result.records), in: folder,
                                                     scale: AppInfo.exportScale)
            trace.note("saved \(saved.count) photo(s)")
            post(.finished(saved.count, folder))
        } catch {
            port.close()
            trace.note("failed: \(error)")
            var saved = 0
            if !session.received.isEmpty {
                do {
                    try DownloadStore.writeNew(Data(session.received), named: "partial.bin", in: folder)
                    saved = try DownloadStore.savePhotos(Photo.decode(records: session.received), in: folder,
                                                         scale: AppInfo.exportScale).count
                    trace.note("kept \(session.received.count) bytes in partial.bin, \(saved) whole photo(s)")
                } catch {
                    trace.note("could not save the partial data: \(error)")
                }
            }
            if case SessionError.cancelled = error {
                post(.cancelled(saved, folder))
            } else {
                post(.failed(friendly(error), saved, folder))
            }
        }
    }

    nonisolated private static func friendly(_ error: Error) -> String {
        switch error {
        case SessionError.noReply(let what, _, _) where what.hasPrefix("hello"):
            return "The watch didn't answer. Check that it shows IR → COM → PC and faces the adapter from 5–10 cm away, then try again."
        case SessionError.noReply:
            return "The watch stopped answering partway through. Keep it still, facing the adapter, and try again."
        case TransportError.disconnected:
            return "The adapter was unplugged during the download."
        case TransportError.openFailed(_, let e) where e == EBUSY:
            return "The adapter is being used by another app. Quit that app and try again."
        default:
            return "Something went wrong: \(error)"
        }
    }
}
