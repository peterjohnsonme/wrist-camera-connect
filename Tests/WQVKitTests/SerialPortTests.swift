import Foundation
import Testing
@testable import WQVKit
import WQVTestSupport
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if canImport(Darwin) || canImport(Glibc)

/// Puts a FakeWatch on the far side of a pseudo-terminal, so the real SerialPort class is
/// tested on the same path a USB serial adapter takes: open, termios, poll, read, write,
/// tcdrain and hang-up. One background thread owns the watch.
final class PtyWatch: @unchecked Sendable {
    let watch: FakeWatch
    let path: String
    private var master: Int32
    private let slave: Int32
    private let lock = NSLock()
    private var running = true
    private let finished = DispatchSemaphore(value: 0)

    init(_ watch: FakeWatch) throws {
        self.watch = watch
        var m: Int32 = -1, s: Int32 = -1
        guard openpty(&m, &s, nil, nil, nil) == 0, let name = ttyname(s) else {
            throw TransportError.openFailed(path: "pty", code: errno)
        }
        var t = termios()
        tcgetattr(s, &t)
        cfmakeraw(&t)
        tcsetattr(s, TCSANOW, &t)
        master = m
        slave = s          // held open until stop(), so the master never sees a premature hang-up
        path = String(cString: name)
        Thread.detachNewThread { [self] in pump() }
    }

    private var isRunning: Bool { lock.withLock { running } }

    private func pump() {
        defer { finished.signal() }
        var buf = [UInt8](repeating: 0, count: 4096)
        while isRunning {
            var pfd = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, 2) > 0, pfd.revents & Int16(POLLIN) != 0 {
                let n = read(master, &buf, buf.count)
                if n > 0 {
                    do { try watch.write(Array(buf[0..<n])) } catch { return hangUp() }
                }
            }
            do {
                while true {
                    let out = try watch.read(timeout: 0)
                    if out.isEmpty { break }
                    var sent = 0
                    while sent < out.count {
                        let w = out[sent...].withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
                        if w <= 0 { break }
                        sent += w
                    }
                }
            } catch {
                return hangUp()      // the watch was "unplugged": the port sees a hang-up
            }
        }
    }

    private func hangUp() {
        lock.withLock {
            close(master)
            master = -1
        }
    }

    func stop() {
        lock.withLock { running = false }
        finished.wait()
        lock.withLock { if master >= 0 { close(master) } }
        close(slave)
    }
}

@Suite(.serialized)
struct SerialPortTests {
    func records(_ n: Int) -> [[UInt8]] {
        (0..<n).map { FakeWatch.record(index: $0 + 1, name: "PHOTO \($0 + 1)", date: [1, 2, UInt8(3 + $0), 14, UInt8(30 + $0)]) }
    }

    func run(_ options: FakeWatch.Options = .init(), photos: Int,
             session: SessionOptions = fastOptions()) throws -> (DownloadResult, Session) {
        let pty = try PtyWatch(FakeWatch(records: records(photos), options: options))
        defer { pty.stop() }
        let port = try SerialPort(path: pty.path, settle: 0)
        defer { port.close() }
        let s = Session(transport: port, trace: try TraceLog(), options: session)
        try s.connect()
        return (try s.downloadAll(), s)
    }

    @Test func downloadOverAPty() throws {
        let (r, _) = try run(photos: 2)
        #expect(r.records == records(2).flatMap { $0 })
        let photos = Photo.decode(records: r.records)
        #expect(photos.map(\.fileName) == ["001 20010203-1430 PHOTO 1.png", "002 20010204-1431 PHOTO 2.png"])
    }

    @Test func realTimeoutsWithEchoRepeatsAndDrops() throws {
        // Real timeouts and roughly real latency.
        var o = FakeWatch.Options()
        o.latency = 0.05
        o.uaRepeats = 3
        o.dropEvery = 15
        o.echo = true
        let (r, s) = try run(o, photos: 1, session: SessionOptions())
        #expect(r.records == records(1).flatMap { $0 })
        #expect(s.echoes > 0)
    }

    @Test func lostUSBPacketsOverAPty() throws {
        var o = FakeWatch.Options()
        o.usbLossEvery = 3
        let (r, s) = try run(o, photos: 1, session: SessionOptions())
        #expect(r.records == records(1).flatMap { $0 })
        #expect(s.fastRetries > 5)
    }

    @Test func unplugMidTransferIsReportedAndDataKept() throws {
        var o = FakeWatch.Options()
        o.unplugAfterPackets = 130
        let pty = try PtyWatch(FakeWatch(records: records(3), options: o))
        defer { pty.stop() }
        let port = try SerialPort(path: pty.path, settle: 0)
        defer { port.close() }
        let s = Session(transport: port, trace: try TraceLog(), options: fastOptions())
        try s.connect()
        #expect(throws: TransportError.disconnected) { try s.downloadAll() }
        #expect(s.received == Array(records(3).flatMap { $0 }.prefix(130 * 128)))
    }
}

#endif

/// A real record from a real WQV-1 (docs/examples/atv-record.bin), as walked through in docs/PROTOCOL.md.
@Suite struct RealRecordTests {
    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/examples/atv-record.bin")

    @Test func decodesTheATVExample() throws {
        let data = try #require(FileManager.default.contents(atPath: Self.file.path))
        #expect(data.count == WQV.recordSize)
        let photo = try #require(Photo.decode(records: [UInt8](data)).first)
        #expect(photo.name == "")
        #expect(photo.dateBytes == [0x1A, 0x0C, 0x13, 0x00, 0x00])
        #expect(photo.dateComponents == DateComponents(year: 2026, month: 12, day: 19, hour: 0, minute: 0))
        let grey = photo.grey()
        // First pixel bytes EE EE DD DE: low nibble first, 0 = white, so E -> 17 and D -> 34.
        #expect(Array(grey.prefix(8)) == [17, 17, 17, 17, 34, 34, 17, 34])
        let hash = SHA256Digest.hex(grey)
        #expect(hash == "feef2f142d6a37131f9e99791d3c19be56f2774d9f05629102cab4dea2c0675c")
    }
}
