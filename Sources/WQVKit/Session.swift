import Foundation

/// Timing and retry settings. The defaults match the Python tool and Open WQV Link.
public struct SessionOptions: Sendable {
    public var helloInterval: TimeInterval = 0.200
    public var helloWait: TimeInterval = 30           // keep saying hello this long
    public var controlTimeout: TimeInterval = 0.500
    public var controlTries = 5
    public var dataTimeout: TimeInterval = 1.000
    public var dataTries = 8                          // silent timeouts allowed per packet
    public var disconnectTries = 3
    /// Retry a damaged or cut-short reply once nothing has arrived for this long. On real
    /// hardware, gaps of up to ~25 ms were seen inside a reply (FTDI USB packets).
    public var quietRetry: TimeInterval = 0.060
    /// Extra, immediate retries allowed per request for damaged replies.
    public var fastRetries = 40
    public var assignedAddress: UInt8 = WQV.defaultAddress

    public init() {}
}

public enum SessionError: Error, CustomStringConvertible, Equatable {
    case noReply(what: String, tries: Int, checksumErrors: Int)
    case cancelled
    case notConnected

    public var description: String {
        switch self {
        case .noReply(let what, let tries, let errs):
            return "no valid reply to \(what) after \(tries) tries (\(errs) checksum errors so far)"
        case .cancelled: return "cancelled"
        case .notConnected: return "not connected to the watch"
        }
    }
}

public struct WatchInfo: Sendable, Equatable {
    /// The watch's clock when it answered: hours, minutes, seconds, 1/256 s.
    public var clock: [UInt8]
    public var address: UInt8
}

public struct DownloadProgress: Sendable {
    public init(bytes: Int, totalBytes: Int, packets: Int, photoCount: Int, bytesPerSecond: Double) {
        self.bytes = bytes
        self.totalBytes = totalBytes
        self.packets = packets
        self.photoCount = photoCount
        self.bytesPerSecond = bytesPerSecond
    }

    public var bytes: Int
    public var totalBytes: Int
    public var packets: Int
    public var photoCount: Int
    public var bytesPerSecond: Double

    public var fraction: Double { totalBytes == 0 ? 1 : Double(bytes) / Double(totalBytes) }
    /// 1-based number of the photo being received.
    public var currentPhoto: Int { min(photoCount, bytes / WQV.recordSize + 1) }
    public var secondsLeft: Double? { bytesPerSecond > 0 ? Double(totalBytes - bytes) / bytesPerSecond : nil }
}

public struct DownloadResult: Sendable {
    /// count x recordSize bytes of photo records.
    public var records: [UInt8]
    /// Anything the watch sent after the last record.
    public var trailing: [UInt8]
    public var photoCount: Int
    public var recordSize: Int
}

/// Sends requests and reads replies, half-duplex and PC-driven: clear input, send one
/// frame, read until a wanted reply, a damaged reply goes quiet, or the deadline.
final class Exchange {
    let transport: WQVTransport
    let trace: TraceLog
    let options: SessionOptions
    private let cancelRequested: () -> Bool
    /// Set while the polite close after a cancel runs, so it isn't cancelled too.
    var ignoreCancel = false
    var isCancelled: Bool { !ignoreCancel && cancelRequested() }
    let parser = FrameParser()
    private var pending: [Frame] = []
    private var lastSent: Frame?
    private var damaged = false        // a frame was thrown away since the last send
    private var gaveUpEarly = false
    private var lastReceive = Date.distantPast
    private(set) var echoes = 0
    private(set) var fastRetries = 0
    private(set) var timeouts = 0

    init(transport: WQVTransport, trace: TraceLog, options: SessionOptions, isCancelled: @escaping () -> Bool) {
        self.transport = transport
        self.trace = trace
        self.options = options
        cancelRequested = isCancelled
        parser.onDiscard = { [weak self] why in
            self?.damaged = true
            self?.trace.note(why.description)
        }
    }

    func send(_ frame: Frame) throws {
        parser.reset()
        pending.removeAll()
        transport.discardInput()
        let raw = Framing.build(frame)
        lastSent = frame
        damaged = false
        gaveUpEarly = false
        trace.sent(raw)
        try transport.write(raw)
    }

    /// The next frame that isn't our own echo, or nil at the deadline / when a damaged reply has ended.
    func receive(until deadline: Date) throws -> Frame? {
        while true {
            while !pending.isEmpty {
                let f = pending.removeFirst()
                if f == lastSent {             // our own IR bouncing back
                    echoes += 1
                    trace.note("ignored our own echo")
                    continue
                }
                return f
            }
            if isCancelled { throw SessionError.cancelled }
            let now = Date()
            if now >= deadline { return nil }
            if (damaged || parser.hasPartial) && now.timeIntervalSince(lastReceive) >= options.quietRetry {
                gaveUpEarly = true
                return nil
            }
            let chunk = try transport.read(timeout: min(0.020, deadline.timeIntervalSince(now)))
            if !chunk.isEmpty {
                trace.received(chunk)
                lastReceive = Date()
                pending.append(contentsOf: parser.feed(chunk))
            }
        }
    }

    /// Sends `frame` until `want` accepts a reply. `tries` bounds silent timeouts; damaged
    /// replies are retried at once, up to `options.fastRetries` extra times.
    func transfer(_ frame: Frame, tries: Int, timeout: TimeInterval, what: String,
                  onTry: ((Int) -> Void)? = nil, want: (Frame) -> Bool) throws -> Frame {
        var silent = 0, fast = 0, attempt = 0
        while silent < tries && fast <= options.fastRetries {
            if isCancelled { throw SessionError.cancelled }
            attempt += 1
            onTry?(attempt)
            try send(frame)
            let deadline = Date().addingTimeInterval(timeout)
            while let f = try receive(until: deadline) {
                if want(f) { return f }
                trace.note("unexpected \(f)")
            }
            if gaveUpEarly {
                trace.note("damaged reply; retrying at once")
                fast += 1
                fastRetries += 1
            } else {
                silent += 1
                timeouts += 1
            }
        }
        throw SessionError.noReply(what: what, tries: attempt, checksumErrors: parser.checksumErrors)
    }
}

/// One conversation with the watch. Read-only: it can connect, download every photo and
/// disconnect, and nothing else. Blocking; run it off the main thread.
public final class Session {
    private let exchange: Exchange
    private let options: SessionOptions
    public private(set) var address: UInt8?
    /// Every data byte received so far in `downloadAll`, kept even when it fails, so the
    /// caller can save what arrived.
    public private(set) var received: [UInt8] = []

    public var trace: TraceLog { exchange.trace }
    public var checksumErrors: Int { exchange.parser.checksumErrors }
    public var echoes: Int { exchange.echoes }
    public var fastRetries: Int { exchange.fastRetries }
    /// Waits that ran to the full timeout (no valid reply, and nothing to retry early).
    public var timeouts: Int { exchange.timeouts }

    public init(transport: WQVTransport, trace: TraceLog, options: SessionOptions = SessionOptions(),
                isCancelled: @escaping () -> Bool = { false }) {
        self.options = options
        exchange = Exchange(transport: transport, trace: trace, options: options, isCancelled: isCancelled)
    }

    /// Says hello until the watch answers (it must be in IR -> COM -> PC), then connects.
    /// `onHello` reports each hello sent, for a "waiting for the watch" display.
    @discardableResult
    public func connect(onHello: ((Int) -> Void)? = nil) throws -> WatchInfo {
        let hellos = max(1, Int((options.helloWait / options.helloInterval).rounded()))
        let hello = try exchange.transfer(Frame(addr: WQV.broadcast, ctrl: WQV.ctrlHello), tries: hellos,
                                          timeout: options.helloInterval, what: "hello (FF B3)", onTry: onHello) {
            $0.addr == WQV.broadcast && $0.ctrl == WQV.ctrlHelloReply && $0.data.count >= WQV.clockBytes
        }
        let clock = Array(hello.data.prefix(WQV.clockBytes))
        trace.note("watch answered, clock \(Hex.string(clock))")

        let ua = try exchange.transfer(Frame(addr: WQV.broadcast, ctrl: WQV.ctrlConnect, data: clock + [options.assignedAddress]),
                                       tries: options.controlTries, timeout: options.controlTimeout,
                                       what: "connect (FF 93)") { $0.ctrl == WQV.ctrlUA }
        let adr = ua.addr
        address = adr
        trace.note("connected, watch uses address \(Hex.byte(adr))")
        // The watch repeats its 63 a few times; read past them to the 01.
        _ = try exchange.transfer(Frame(addr: adr, ctrl: WQV.ctrlReady), tries: options.controlTries,
                                  timeout: options.controlTimeout, what: "ready (11)") {
            $0.addr == adr && $0.ctrl == WQV.ctrlReadyReply
        }
        return WatchInfo(clock: clock, address: adr)
    }

    /// Plain disconnect. Note: a real watch ignored this straight after `connect` (it stays on
    /// REMOTE and times out by itself), but answers it after a transfer.
    public func disconnect(tries: Int? = nil) throws {
        guard let adr = address else { return }
        _ = try exchange.transfer(Frame(addr: adr, ctrl: WQV.ctrlDisconnect), tries: tries ?? options.disconnectTries,
                                  timeout: options.controlTimeout, what: "disconnect (53)") { $0.ctrl == WQV.ctrlUA }
        address = nil
        trace.note("disconnected cleanly")
    }

    private func closeTransfer(packets: Int, tries: Int) throws {
        guard let adr = address else { return }
        let ack: (Frame) -> Bool = { $0.ctrl & 0x0F == 0x01 }
        do {
            _ = try exchange.transfer(Frame(addr: adr, ctrl: PacketSequence.close(afterPackets: packets), data: [WQV.startDataData]),
                                      tries: tries, timeout: options.controlTimeout, what: "end of transfer", want: ack)
        } catch SessionError.noReply {
            _ = try exchange.transfer(Frame(addr: adr, ctrl: WQV.ctrlCloseFallback, data: [WQV.startDataData]),
                                      tries: tries, timeout: options.controlTimeout, what: "end of transfer (54 06)", want: ack)
        }
        try disconnect(tries: tries)
    }

    /// Downloads every photo, then ends the transfer and disconnects. On failure the bytes
    /// received so far stay in `received`. `expectedCount` overrides the watch's count.
    public func downloadAll(expectedCount: Int? = nil, progress: ((DownloadProgress) -> Void)? = nil) throws -> DownloadResult {
        guard let adr = address else { throw SessionError.notConnected }
        received = []
        _ = try exchange.transfer(Frame(addr: adr, ctrl: WQV.ctrlRequestAll, data: [WQV.requestAllData]),
                                  tries: options.controlTries, timeout: options.controlTimeout,
                                  what: "request all (10 01)") { $0.ctrl == WQV.ctrlRequestAllReply }
        let header = try exchange.transfer(Frame(addr: adr, ctrl: WQV.ctrlReady), tries: options.controlTries,
                                           timeout: options.controlTimeout, what: "header poll (11)") {
            $0.ctrl == WQV.ctrlHeaderReply && $0.data.count >= WQV.headerLength
        }.data
        let size = Int(header[2]) << 8 | Int(header[3])
        var count = Int(header[4])
        trace.note("header \(Hex.string(header)) -> \(count) photo(s) x \(size) bytes")
        if size != WQV.recordSize {
            trace.note("WARNING: record size \(size) != \(WQV.recordSize); decoding may be off")
        }
        if let expectedCount {
            trace.note("overriding photo count \(count) -> \(expectedCount)")
            count = expectedCount
        }
        _ = try exchange.transfer(Frame(addr: adr, ctrl: WQV.ctrlStartData, data: [WQV.startDataData]),
                                  tries: options.controlTries, timeout: options.controlTimeout,
                                  what: "start data (32 06)") { $0.ctrl == WQV.ctrlStartDataReply }

        let total = count * size
        received.reserveCapacity(total + WQV.packetPayload)
        var packets = 0
        var warned = false
        let started = Date()
        progress?(DownloadProgress(bytes: 0, totalBytes: total, packets: 0, photoCount: count, bytesPerSecond: 0))
        do {
            while received.count < total {
                let ret = PacketSequence.ret(packets)
                let f = try exchange.transfer(Frame(addr: adr, ctrl: PacketSequence.get(packets)),
                                              tries: options.dataTries, timeout: options.dataTimeout,
                                              what: "data poll \(Hex.byte(PacketSequence.get(packets))) (packet \(packets))") {
                    $0.ctrl == ret
                }
                var data = f.data[...]
                if data.first == WQV.dataPrefix {
                    data = data.dropFirst()
                } else if !warned {
                    trace.note("note: data packet didn't start with 05 (\(Hex.string(data.prefix(4))))")
                    warned = true
                }
                received.append(contentsOf: data)
                packets += 1
                let done = min(received.count, total)
                let rate = Double(done) / max(0.001, Date().timeIntervalSince(started))
                progress?(DownloadProgress(bytes: done, totalBytes: total, packets: packets, photoCount: count, bytesPerSecond: rate))
            }
        } catch SessionError.cancelled {
            // Like Open WQV Link: try once to end the transfer politely, then give up.
            trace.note("cancelled; attempting a clean disconnect")
            exchange.ignoreCancel = true
            defer { exchange.ignoreCancel = false }
            do {
                try closeTransfer(packets: packets, tries: 1)
            } catch {
                trace.note("disconnect after cancel failed: \(error)")
            }
            throw SessionError.cancelled
        }

        do {
            try closeTransfer(packets: packets, tries: options.disconnectTries)
        } catch {
            // All the data is in; a lost close reply must not throw it away.
            trace.note("WARNING: \(error) - keeping the data; the watch leaves COM mode by itself")
            address = nil
        }
        return DownloadResult(records: Array(received.prefix(total)), trailing: Array(received.dropFirst(total)),
                              photoCount: count, recordSize: size)
    }
}
