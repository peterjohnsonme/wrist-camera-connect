// WQV-1 infrared protocol: constants, frames, framing and parsing.
//
// Sources: Marcus Gröber's protocol notes (mgroeber.de/wqvprot.html) and Josh Main's
// Open WQV Link (github.com/JoshuMain/open-wqv-link, MIT), which corrected them on a
// real watch. Verified again on a real WQV-1 through Casio's serial IR adapter.
// See THIRD-PARTY-NOTICES.md.

/// Every protocol constant in one place.
public enum WQV {
    // Framing
    public static let bof: UInt8 = 0xC0
    public static let eof: UInt8 = 0xC1
    public static let esc: UInt8 = 0x7D
    public static let escXor: UInt8 = 0x20
    public static let baudRate = 115_200

    // Connection
    public static let broadcast: UInt8 = 0xFF
    public static let ctrlHello: UInt8 = 0xB3
    public static let ctrlHelloReply: UInt8 = 0xA3
    public static let ctrlConnect: UInt8 = 0x93
    public static let ctrlUA: UInt8 = 0x63          // connect and disconnect acknowledgement
    public static let ctrlReady: UInt8 = 0x11
    public static let ctrlReadyReply: UInt8 = 0x01
    public static let ctrlDisconnect: UInt8 = 0x53
    public static let defaultAddress: UInt8 = 0x02
    public static let clockBytes = 4

    // Download every image. The only transfer this library implements: it never
    // sends the upload-to-watch request (10 04 ...) or anything that changes the watch.
    public static let ctrlRequestAll: UInt8 = 0x10
    public static let requestAllData: UInt8 = 0x01
    public static let ctrlRequestAllReply: UInt8 = 0x21
    public static let ctrlHeaderReply: UInt8 = 0x20   // data: 07 FA <size hi> <size lo> <count>
    public static let headerLength = 5
    public static let ctrlStartData: UInt8 = 0x32
    public static let startDataData: UInt8 = 0x06
    public static let ctrlStartDataReply: UInt8 = 0x41
    public static let dataPrefix: UInt8 = 0x05       // first byte of every data packet
    public static let packetPayload = 128
    public static let ctrlCloseFallback: UInt8 = 0x54  // the literal close in Gröber's capture

    // Photo record
    public static let recordSize = 0x1C3D            // 7229 bytes
    public static let nameLength = 24
    public static let dateLength = 5
    public static let imageSize = 120
    public static let pixelBytes = imageSize * imageSize / 2
}

/// One decoded frame: address, control byte and data (no framing, escapes or checksum).
public struct Frame: Equatable, Sendable, CustomStringConvertible {
    public var addr: UInt8
    public var ctrl: UInt8
    public var data: [UInt8]

    public init(addr: UInt8, ctrl: UInt8, data: [UInt8] = []) {
        self.addr = addr
        self.ctrl = ctrl
        self.data = data
    }

    public var description: String {
        var s = "[\(Hex.byte(addr)) \(Hex.byte(ctrl))"
        if !data.isEmpty { s += " " + Hex.string(data.prefix(12)) }
        if data.count > 12 { s += " ..." }
        return s + "]"
    }
}

public enum Hex {
    public static func byte(_ b: UInt8) -> String {
        let digits = Array("0123456789ABCDEF")
        return String([digits[Int(b >> 4)], digits[Int(b & 0x0F)]])
    }

    public static func string<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        bytes.map(byte).joined(separator: " ")
    }
}

public enum Framing {
    /// 16-bit sum of address, control and data, truncated (this is not the IrLAP CRC).
    public static func checksum<S: Sequence>(_ body: S) -> UInt16 where S.Element == UInt8 {
        var sum: UInt32 = 0
        for b in body { sum &+= UInt32(b) }
        return UInt16(truncatingIfNeeded: sum)
    }

    /// Replaces each C0, C1 or 7D with 7D, b ^ 0x20.
    public static func escape(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 8)
        for b in bytes {
            if b == WQV.bof || b == WQV.eof || b == WQV.esc {
                out.append(WQV.esc)
                out.append(b ^ WQV.escXor)
            } else {
                out.append(b)
            }
        }
        return out
    }

    /// Reverses `escape`. Nil on a dangling escape at the end.
    public static func unescape(_ bytes: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == WQV.esc {
                i += 1
                guard i < bytes.count else { return nil }
                out.append(bytes[i] ^ WQV.escXor)
            } else {
                out.append(bytes[i])
            }
            i += 1
        }
        return out
    }

    /// A complete frame: C0, escaped (addr ctrl data checksum-hi checksum-lo), C1.
    public static func build(addr: UInt8, ctrl: UInt8, data: [UInt8] = []) -> [UInt8] {
        var body = [addr, ctrl] + data
        let ck = checksum(body)
        body.append(UInt8(ck >> 8))
        body.append(UInt8(ck & 0xFF))
        return [WQV.bof] + escape(body) + [WQV.eof]
    }

    public static func build(_ frame: Frame) -> [UInt8] {
        build(addr: frame.addr, ctrl: frame.ctrl, data: frame.data)
    }
}

/// Why the parser threw bytes away.
public enum Discard: Sendable, CustomStringConvertible {
    case eofWithoutBof(count: Int)
    case danglingEscape([UInt8])
    case shortFrame([UInt8])
    case checksumMismatch([UInt8])

    public var description: String {
        switch self {
        case .eofWithoutBof(let n): return "EOF without BOF after \(n) byte(s)"
        case .danglingEscape(let b): return "dangling escape: \(Hex.string(b))"
        case .shortFrame(let b): return "short frame: \(Hex.string(b))"
        case .checksumMismatch(let b): return "checksum mismatch: \(Hex.string(b))"
        }
    }
}

/// On each EOF, decodes the bytes after the last BOF; junk and bad frames are reported, never thrown.
public final class FrameParser {
    private var buffer: [UInt8] = []
    public var onDiscard: ((Discard) -> Void)?
    public private(set) var checksumErrors = 0

    public init(onDiscard: ((Discard) -> Void)? = nil) {
        self.onDiscard = onDiscard
    }

    /// True while bytes of an unfinished frame are held.
    public var hasPartial: Bool { !buffer.isEmpty }

    public func reset() { buffer.removeAll(keepingCapacity: true) }

    public func feed<S: Sequence>(_ chunk: S) -> [Frame] where S.Element == UInt8 {
        var frames: [Frame] = []
        for b in chunk {
            guard b == WQV.eof else {
                buffer.append(b)
                continue
            }
            guard let start = buffer.lastIndex(of: WQV.bof) else {
                if !buffer.isEmpty { onDiscard?(.eofWithoutBof(count: buffer.count)) }
                buffer.removeAll(keepingCapacity: true)
                continue
            }
            let segment = Array(buffer[(start + 1)...])
            buffer.removeAll(keepingCapacity: true)
            guard let body = Framing.unescape(segment) else {
                onDiscard?(.danglingEscape(segment))
                continue
            }
            guard body.count >= 4 else {
                onDiscard?(.shortFrame(body))
                continue
            }
            let expected = UInt16(body[body.count - 2]) << 8 | UInt16(body[body.count - 1])
            guard Framing.checksum(body.dropLast(2)) == expected else {
                checksumErrors += 1
                onDiscard?(.checksumMismatch(body))
                continue
            }
            frames.append(Frame(addr: body[0], ctrl: body[1], data: Array(body[2..<(body.count - 2)])))
        }
        return frames
    }
}

/// Data-loop control bytes. These are IrLAP sequence numbers: our RR polls carry Nr in
/// bits 7-5, the watch's I-frames carry Ns in bits 3-1.
public enum PacketSequence {
    /// Poll for data packet i: 31 51 71 91 B1 D1 F1 11 ...
    public static func get(_ i: Int) -> UInt8 { UInt8((((i + 1) & 7) << 5) | 0x11) }

    /// The watch's reply to that poll: 42 44 46 48 4A 4C 4E 40 ...
    public static func ret(_ i: Int) -> UInt8 { UInt8(0x40 | (((i + 1) & 7) << 1)) }

    /// End-of-transfer I-frame after `packets` packets (0x54 when Nr = 2).
    public static func close(afterPackets packets: Int) -> UInt8 { UInt8((((packets + 1) & 7) << 5) | 0x14) }
}
