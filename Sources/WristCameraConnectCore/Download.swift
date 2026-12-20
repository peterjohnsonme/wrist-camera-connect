import Foundation
import WQVKit

public final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    public func set() { lock.lock(); value = true; lock.unlock() }
    public func reset() { lock.lock(); value = false; lock.unlock() }
}

public enum DownloadPhase: Equatable, Sendable {
    case ready
    case waiting(secondsLeft: Int)
    case downloading
    case finished(count: Int, folder: URL)
    case failed(message: String, saved: Int, folder: URL?)
    case cancelled(saved: Int, folder: URL?)

    public var isRunning: Bool {
        switch self {
        case .waiting, .downloading: return true
        default: return false
        }
    }
}

/// What the download thread reports, in order. The last one is always final.
public enum DownloadUpdate: Sendable {
    case waiting(Int)
    case progress(DownloadProgress)
    case photo(Photo)
    case finished(Int, URL)
    case failed(String, Int, URL?)
    case cancelled(Int, URL?)

    public var isFinal: Bool {
        switch self {
        case .finished, .failed, .cancelled: return true
        default: return false
        }
    }
}

/// A download's state as the user sees it, built up from updates. Both apps keep one and
/// draw it; neither touches the watch directly.
public struct DownloadState: Sendable {
    public private(set) var phase: DownloadPhase = .ready
    public private(set) var progress: DownloadProgress?
    public private(set) var arrived: [Photo] = []
    public var cancelling = false

    public init() {}

    public var isRunning: Bool { phase.isRunning }

    public mutating func reset() {
        guard !isRunning else { return }
        self = DownloadState()
    }

    public mutating func begin() {
        self = DownloadState()
        phase = .waiting(secondsLeft: Int(AppInfo.helloWait))
    }

    public mutating func apply(_ u: DownloadUpdate) {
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
        if u.isFinal { cancelling = false }
    }
}

/// Runs one download on its own thread (the session blocks) and reports through `post`,
/// called on that thread; each app hands the updates to its UI thread.
public enum DownloadJob {
    public static func start(portPath: String, root: URL, flag: CancelFlag,
                             options: SessionOptions = defaultOptions(),
                             transport: (@Sendable (String) throws -> WQVTransport)? = nil,
                             post: @escaping @Sendable (DownloadUpdate) -> Void) {
        let thread = Thread {
            perform(portPath: portPath, root: root, flag: flag, options: options, transport: transport, post: post)
        }
        thread.name = "WQV download"
        thread.start()
    }

    public static func defaultOptions() -> SessionOptions {
        var options = SessionOptions()
        options.helloWait = AppInfo.helloWait
        return options
    }

    /// The whole download, blocking. Read-only toward the watch; every file is new
    /// (DownloadStore never overwrites). `transport` replaces the serial port in tests.
    public static func perform(portPath: String, root: URL, flag: CancelFlag, options: SessionOptions = defaultOptions(),
                               transport: (@Sendable (String) throws -> WQVTransport)? = nil,
                               post: @escaping @Sendable (DownloadUpdate) -> Void) {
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
        let port: WQVTransport
        do {
            port = try transport?(portPath) ?? SerialPort(path: portPath)
        } catch {
            trace.note("failed: \(error)")
            post(.failed(friendly(error), 0, folder))
            return
        }
        func closePort() { (port as? SerialPort)?.close() }
        let session = Session(transport: port, trace: trace, options: options, isCancelled: { flag.isSet })
        do {
            try session.connect { n in
                let left = options.helloWait - Double(n) * options.helloInterval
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
            closePort()
            try DownloadStore.writeNew(Data(result.records), named: "dump.bin", in: folder)
            if !result.trailing.isEmpty {
                try DownloadStore.writeNew(Data(result.trailing), named: "extra.bin", in: folder)
            }
            let saved = try DownloadStore.savePhotos(Photo.decode(records: result.records), in: folder,
                                                     scale: AppInfo.exportScale)
            trace.note("saved \(saved.count) photo(s)")
            post(.finished(saved.count, folder))
        } catch {
            closePort()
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

    public static func friendly(_ error: Error) -> String {
        switch error {
        case SessionError.noReply(let what, _, _) where what.hasPrefix("hello"):
            return "The watch didn't answer. Check that it shows IR → COM → PC and faces the adapter from 5–10 cm away, then try again."
        case SessionError.noReply:
            return "The watch stopped answering partway through. Keep it still, facing the adapter, and try again."
        case TransportError.disconnected:
            return "The adapter was unplugged during the download."
        case TransportError.busy:
            return "The adapter is being used by another app. Quit that app and try again."
        default:
            return "Something went wrong: \(error)"
        }
    }
}
