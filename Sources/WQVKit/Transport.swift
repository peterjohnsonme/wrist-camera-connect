import Foundation

/// A byte pipe to the watch: a serial port, or a simulated watch in tests.
public protocol WQVTransport: AnyObject {
    /// Sends all bytes (blocking until written).
    func write(_ bytes: [UInt8]) throws
    /// Returns the bytes available within `timeout` seconds; empty if none arrived.
    func read(timeout: TimeInterval) throws -> [UInt8]
    /// Drops anything already received but not yet read.
    func discardInput()
}

public enum TransportError: Error, CustomStringConvertible, Equatable {
    /// `code` is errno on macOS and Linux, and GetLastError() on Windows.
    case openFailed(path: String, code: Int32)
    case configureFailed(path: String, code: Int32)
    /// Another program has the port open.
    case busy(path: String)
    case disconnected
    case io(code: Int32)

    public var description: String {
        switch self {
        case .openFailed(let path, let c): return "could not open \(path): \(SystemError.message(c))"
        case .configureFailed(let path, let c): return "could not configure \(path): \(SystemError.message(c))"
        case .busy(let path): return "\(path) is in use by another program"
        case .disconnected: return "the adapter was disconnected"
        case .io(let c): return "serial I/O error: \(SystemError.message(c))"
        }
    }
}

/// Byte trace. Every line is written and flushed as it happens, so a log survives a
/// crash, a force quit or a pulled cable.
public final class TraceLog: @unchecked Sendable {
    private let handle: FileHandle?
    private let start = Date()
    private let lock = NSLock()
    public let url: URL?
    public var echoToStandardError = false

    public init(url: URL? = nil, header: String? = nil) throws {
        self.url = url
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                _ = FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            handle = try FileHandle(forWritingTo: url)
            handle?.seekToEndOfFile()
        } else {
            handle = nil
        }
        if let header { write("# \(header)  started \(Self.timestamp())") }
    }

    deinit { try? handle?.close() }

    public func sent(_ bytes: [UInt8]) { line(">", Hex.string(bytes)) }
    public func received(_ bytes: [UInt8]) { line("<", Hex.string(bytes)) }
    public func note(_ text: String) { line("#", text) }

    private func line(_ tag: String, _ text: String) {
        let t = String(format: "%9.3f", Date().timeIntervalSince(start))
        write("\(t) \(tag) \(text)")
    }

    private func write(_ text: String) {
        lock.lock()
        defer { lock.unlock() }
        handle?.write(Data((text + "\n").utf8))
        if echoToStandardError { FileHandle.standardError.write(Data((text + "\n").utf8)) }
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: Date())
    }
}
