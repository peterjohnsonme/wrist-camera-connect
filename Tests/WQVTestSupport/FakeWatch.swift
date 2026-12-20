import Foundation
import WQVKit

/// A simulated WQV-1 as an in-memory transport. Ported from fake_watch.py, itself modelled
/// on FakeWatchTransport.cs from Open WQV Link (MIT). It keeps its own framing code so a
/// framing bug in WQVKit can't be hidden by the same bug here.
public final class FakeWatch: WQVTransport, @unchecked Sendable {
    public struct Options: Sendable {
        public init(
            packetSize: Int = 128,
            latency: TimeInterval = 0,
            dropEvery: Int = 0,
            corruptEvery: Int = 0,
            usbLossEvery: Int = 0,
            echo: Bool = false,
            uaRepeats: Int = 1,
            ignoreHellos: Int = 0,
            watchAddress: UInt8? = nil,
            clock: [UInt8] = [0x0C,
            0x24,
            0x3B,
            0xA8],
            extra: [UInt8] = [],
            rejectComputedClose: Bool = false,
            ignoreDisconnect: Bool = false,
            ignoreBareDisconnect: Bool = false,
            silentAfterPackets: Int? = nil,
            unplugAfterPackets: Int? = nil,
            headerCount: Int? = nil
        ) {
            self.packetSize = packetSize
            self.latency = latency
            self.dropEvery = dropEvery
            self.corruptEvery = corruptEvery
            self.usbLossEvery = usbLossEvery
            self.echo = echo
            self.uaRepeats = uaRepeats
            self.ignoreHellos = ignoreHellos
            self.watchAddress = watchAddress
            self.clock = clock
            self.extra = extra
            self.rejectComputedClose = rejectComputedClose
            self.ignoreDisconnect = ignoreDisconnect
            self.ignoreBareDisconnect = ignoreBareDisconnect
            self.silentAfterPackets = silentAfterPackets
            self.unplugAfterPackets = unplugAfterPackets
            self.headerCount = headerCount
        }
        public var packetSize = 128
        public var latency: TimeInterval = 0
        public var dropEvery = 0               // drop every n-th reply
        public var corruptEvery = 0            // break the checksum of every n-th reply
        public var usbLossEvery = 0            // cut a 62-byte slice out of every n-th reply (real FTDI fault)
        public var echo = false                // reflect each host frame, like IR off a surface
        public var uaRepeats = 1
        public var ignoreHellos = 0
        public var watchAddress: UInt8?
        public var clock: [UInt8] = [0x0C, 0x24, 0x3B, 0xA8]
        public var extra: [UInt8] = []
        public var rejectComputedClose = false
        public var ignoreDisconnect = false
        public var ignoreBareDisconnect = false   // the real watch: no 63 for a 53 straight after connecting
        public var silentAfterPackets: Int?
        public var unplugAfterPackets: Int?
        public var headerCount: Int?
    }

    public let opts: Options
    public let count: Int
    public let payload: [UInt8]
    public private(set) var hostFrames: [(addr: UInt8, ctrl: UInt8, data: [UInt8])] = []
    public private(set) var packetsSent = 0
    public private(set) var state = "idle"
    private var addr: UInt8 = 0
    private var hellos = 0
    private var replies = 0
    private var packet = 0
    private var packetSent = false
    private var transferred = false
    private var unplugged = false
    private var outbox: [(ready: Date, bytes: [UInt8])] = []
    private var lastReady = Date.distantPast
    private var inBuffer: [UInt8] = []

    public init(records: [[UInt8]], options: Options = Options()) {
        opts = options
        count = records.count
        payload = records.flatMap { $0 } + options.extra
    }

    public var ctrls: [UInt8] { hostFrames.map(\.ctrl) }
    public var disconnected: Bool { state == "disconnected" }

    // MARK: transport
    public func write(_ bytes: [UInt8]) throws {
        if unplugged { throw TransportError.disconnected }
        for f in parse(bytes) {
            hostFrames.append(f)
            if opts.echo { enqueue(frame(f.addr, f.ctrl, f.data), delay: 0) }
            handle(f.addr, f.ctrl, f.data)
        }
    }

    public func read(timeout: TimeInterval) throws -> [UInt8] {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if unplugged { throw TransportError.disconnected }
            if let first = outbox.first, first.ready <= Date() {
                outbox.removeFirst()
                return first.bytes
            }
            let next = outbox.first?.ready ?? deadline
            let wake = min(next, deadline)
            if Date() >= deadline { return [] }
            Thread.sleep(forTimeInterval: max(0.0005, wake.timeIntervalSinceNow))
        }
    }

    public func discardInput() {
        let now = Date()
        outbox.removeAll { $0.ready <= now }
    }

    // MARK: independent framing
    private func frame(_ a: UInt8, _ c: UInt8, _ d: [UInt8]) -> [UInt8] {
        var body = [a, c] + d
        let sum = body.reduce(0) { $0 + Int($1) } & 0xFFFF
        body += [UInt8(sum >> 8), UInt8(sum & 0xFF)]
        var out: [UInt8] = [0xC0]
        for b in body {
            if b == 0xC0 || b == 0xC1 || b == 0x7D { out += [0x7D, b ^ 0x20] } else { out.append(b) }
        }
        return out + [0xC1]
    }

    private func parse(_ chunk: [UInt8]) -> [(addr: UInt8, ctrl: UInt8, data: [UInt8])] {
        var frames: [(addr: UInt8, ctrl: UInt8, data: [UInt8])] = []
        for b in chunk {
            if b != 0xC1 { inBuffer.append(b); continue }
            defer { inBuffer = [] }
            guard let s = inBuffer.lastIndex(of: 0xC0) else { continue }
            var body: [UInt8] = [], esc = false
            for x in inBuffer[(s + 1)...] {
                if esc { body.append(x ^ 0x20); esc = false } else if x == 0x7D { esc = true } else { body.append(x) }
            }
            guard !esc, body.count >= 4 else { continue }
            let sum = body.dropLast(2).reduce(0) { $0 + Int($1) } & 0xFFFF
            guard sum == Int(body[body.count - 2]) << 8 | Int(body[body.count - 1]) else { continue }
            frames.append((body[0], body[1], Array(body[2..<(body.count - 2)])))
        }
        return frames
    }

    private func enqueue(_ bytes: [UInt8], delay: TimeInterval) {
        let ready = max(Date().addingTimeInterval(delay), lastReady)
        lastReady = ready
        outbox.append((ready, bytes))
    }

    private func reply(_ ctrl: UInt8, _ data: [UInt8] = [], addr a: UInt8? = nil, extraDelay: TimeInterval = 0) {
        replies += 1
        if opts.dropEvery > 0 && replies % opts.dropEvery == 0 { return }
        var raw = frame(a ?? addr, ctrl, data)
        if opts.corruptEvery > 0 && replies % opts.corruptEvery == 0 { raw[raw.count - 2] ^= 0x01 }
        if opts.usbLossEvery > 0 && replies % opts.usbLossEvery == 0 && raw.count > 62 {
            let cut = (replies * 7) % (raw.count - 62)
            raw.removeSubrange(cut..<(cut + 62))
        }
        enqueue(raw, delay: opts.latency + extraDelay)
    }

    // MARK: the watch's side of "download all" (read-only, like the real tool)
    private func handle(_ a: UInt8, _ c: UInt8, _ d: [UInt8]) {
        if a == 0xFF && c == 0xB3 {
            hellos += 1
            if hellos > opts.ignoreHellos && (state == "idle" || state == "disconnected") {
                reply(0xA3, opts.clock, addr: 0xFF)
            }
            return
        }
        if a == 0xFF && c == 0x93 && d.count >= 5 {
            addr = opts.watchAddress ?? d[4]
            state = "connected"
            for i in 0..<opts.uaRepeats { reply(0x63, extraDelay: 0.02 * Double(i)) }
            return
        }
        guard a == addr, state != "idle" else { return }
        if state == "disconnected" && c != 0x53 { return }
        if opts.ignoreDisconnect && (c == 0x53 || c & 0x1F == 0x14) { return }
        if opts.ignoreBareDisconnect && c == 0x53 && !transferred { return }

        if c == 0x11 && state == "connected" {
            reply(0x01)
        } else if c == 0x10 && d == [0x01] {
            state = "requested"
            reply(0x21)
        } else if c == 0x11 && (state == "requested" || state == "header") {
            state = "header"
            let n = opts.headerCount ?? count
            reply(0x20, [0x07, 0xFA, 0x1C, 0x3D, UInt8(n & 0xFF)])
        } else if c == 0x32 && d == [0x06] && (state == "header" || state == "data") {
            state = "data"
            packet = 0
            packetSent = false
            reply(0x41)
        } else if c == 0x53 {
            state = "disconnected"
            reply(0x63)
        } else if c & 0x1F == 0x11 && state == "data" {
            dataPoll(Int(c >> 5))
        } else if c & 0x1F == 0x14 && (state == "data" || state == "closing") {
            if opts.rejectComputedClose && c != 0x54 { return }
            state = "closing"
            transferred = true
            let ns = Int(c >> 1) & 7
            reply(UInt8((((ns + 1) & 7) << 5) | 0x01))
        }
        // anything else, including any upload request, is ignored
    }

    private func dataPoll(_ nr: Int) {
        if packetSent && nr == (packet + 2) & 7 {
            packet += 1
            packetSent = false
        }
        guard nr == (packet + 1) & 7 else { return }
        if let n = opts.unplugAfterPackets, packet >= n { unplugged = true; return }
        if let n = opts.silentAfterPackets, packet >= n { return }
        let start = packet * opts.packetSize
        let chunk = start < payload.count ? Array(payload[start..<min(payload.count, start + opts.packetSize)]) : []
        packetSent = true
        packetsSent += 1
        reply(UInt8(0x40 | (((packet + 1) & 7) << 1)), [0x05] + chunk)
    }

    // MARK: test photos
    /// Same pattern as fake_watch.make_record: first pixel of each row black, second white.
    public static func record(index: Int, name: String? = nil, date: [UInt8] = [0, 7, 14, 13, 45]) -> [UInt8] {
        var rec = Array((name ?? "PHOTO \(index)").utf8.prefix(24))
        rec += [UInt8](repeating: 0x20, count: 24 - rec.count)
        rec += date
        for y in 0..<120 {
            for x in stride(from: 0, to: 120, by: 2) {
                let left = x == 0 ? 15 : (x / 8 + index + y / 30) & 15
                let right = x == 0 ? 0 : ((x + 1) / 8 + index + y / 30) & 15
                rec.append(UInt8(left | (right << 4)))
            }
        }
        precondition(rec.count == 0x1C3D)
        return rec
    }

    public static func pixel(_ rec: [UInt8], x: Int, y: Int) -> Int {
        let b = rec[29 + (y * 120 + x) / 2]
        return Int(x & 1 == 1 ? b >> 4 : b & 0x0F)
    }

    public static func photos(_ n: Int) -> [[UInt8]] {
        (0..<n).map { record(index: $0 + 1, name: "PIC\($0 + 1)", date: [1, 2, UInt8(3 + $0), 14, UInt8(30 + $0)]) }
    }
}
