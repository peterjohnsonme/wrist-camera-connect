import Foundation
import Testing
@testable import WQVKit

/// The real SerialPort class against fake_watch.py (the Python simulator) over a pty: the
/// same path as a USB adapter, minus the hardware. Skipped if the project's venv is missing.
enum PythonFake {
    static let projectRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let python = projectRoot.appendingPathComponent(".venv/bin/python")
    static let script = projectRoot.appendingPathComponent("python/fake_watch.py")
    static var available: Bool {
        FileManager.default.isExecutableFile(atPath: python.path) && FileManager.default.fileExists(atPath: script.path)
    }

    /// Starts the simulator and returns it with the pty path it prints.
    static func start(_ args: [String]) throws -> (Process, String) {
        let p = Process()
        p.executableURL = python
        p.arguments = ["-u", script.path] + args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        var text = ""
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let d = out.fileHandleForReading.availableData
            text += String(decoding: d, as: UTF8.self)
            if let r = text.range(of: #"/dev/ttys\d+"#, options: .regularExpression) { return (p, String(text[r])) }
        }
        p.terminate()
        throw TransportError.openFailed(path: "fake_watch.py", errno: ETIMEDOUT)
    }
}

@Suite(.serialized, .enabled(if: PythonFake.available, "needs ../.venv and fake_watch.py"))
struct SerialPortTests {
    func run(_ args: [String], photos: Int, options: SessionOptions = fastOptions()) throws -> (DownloadResult, Session) {
        let (proc, path) = try PythonFake.start(["--photos", "\(photos)"] + args)
        defer { proc.terminate(); proc.waitUntilExit() }
        let port = try SerialPort(path: path, settle: 0)
        defer { port.close() }
        let s = Session(transport: port, trace: try TraceLog(), options: options)
        try s.connect()
        return (try s.downloadAll(), s)
    }

    /// fake_watch.py's photos, rebuilt here to check the bytes (same make_record pattern).
    func expected(_ n: Int) -> [UInt8] {
        (0..<n).flatMap { FakeWatch.record(index: $0 + 1, name: "PHOTO \($0 + 1)", date: [1, 2, UInt8(3 + $0), 14, UInt8(30 + $0)]) }
    }

    @Test func downloadOverAPty() throws {
        let (r, _) = try run([], photos: 2)
        #expect(r.records == expected(2))
        let photos = Photo.decode(records: r.records)
        #expect(photos.map(\.fileName) == ["001 20010203-1430 PHOTO 1.png", "002 20010204-1431 PHOTO 2.png"])
    }

    @Test func realTimeoutsWithEchoRepeatsAndDrops() throws {
        // Two processes, real timeouts, ~realistic latency: what the Python tool was checked with.
        let (r, s) = try run(["--latency", "0.05", "--ua-repeats", "3", "--drop-every", "15", "--echo"], photos: 1,
                             options: SessionOptions())
        #expect(r.records == expected(1))
        #expect(s.echoes > 0)
    }

    @Test func lostUSBPacketsOverAPty() throws {
        let (r, s) = try run(["--usb-loss-every", "3"], photos: 1, options: SessionOptions())
        #expect(r.records == expected(1))
        #expect(s.fastRetries > 5)
    }

    @Test func unplugMidTransferIsReportedAndDataKept() throws {
        let (proc, path) = try PythonFake.start(["--photos", "3", "--hangup-after-packets", "130"])
        defer { proc.terminate(); proc.waitUntilExit() }
        let port = try SerialPort(path: path, settle: 0)
        defer { port.close() }
        let s = Session(transport: port, trace: try TraceLog(), options: fastOptions())
        try s.connect()
        #expect(throws: TransportError.disconnected) { try s.downloadAll() }
        #expect(s.received == Array(expected(3).prefix(130 * 128)))
    }
}
