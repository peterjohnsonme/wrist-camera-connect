/// A small PNG writer for 8-bit greyscale images, so photos are encoded the same way on every
/// platform without ImageIO or zlib. Rows are filtered (None, Sub or Up, whichever is
/// smallest) and compressed with LZ77 and the fixed Huffman codes of deflate, which suits
/// pixel art scaled up with sharp edges: a 1200 x 1200 photo comes to a few tens of KB.
public enum PNG {
    public struct Metadata: Sendable {
        /// tEXt chunks, such as "Title" and "Description" (Latin-1 text).
        public var text: [(key: String, value: String)] = []
        /// An eXIf chunk with TIFF Make, Model and DateTime, and Exif DateTimeOriginal.
        public var make: String?
        public var model: String?
        /// "yyyy:MM:dd HH:mm:ss", the Exif date format.
        public var dateTime: String?

        public init() {}
    }

    public static func grey(width: Int, height: Int, pixels: [UInt8], metadata: Metadata = Metadata()) -> [UInt8] {
        precondition(pixels.count == width * height)
        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        var ihdr: [UInt8] = []
        ihdr.appendBigEndian(UInt32(width))
        ihdr.appendBigEndian(UInt32(height))
        ihdr += [8, 0, 0, 0, 0]          // 8 bits, greyscale, deflate, adaptive filtering, no interlace
        chunk("IHDR", ihdr, into: &out)
        for (key, value) in metadata.text {
            chunk("tEXt", latin1(key) + [0] + latin1(value), into: &out)
        }
        if let exif = exif(metadata) { chunk("eXIf", exif, into: &out) }
        chunk("IDAT", zlib(filtered(width: width, height: height, pixels: pixels)), into: &out)
        chunk("IEND", [], into: &out)
        return out
    }

    // MARK: Chunks

    private static func chunk(_ type: String, _ data: [UInt8], into out: inout [UInt8]) {
        out.appendBigEndian(UInt32(data.count))
        let body = Array(type.utf8) + data
        out += body
        out.appendBigEndian(CRC32.checksum(body))
    }

    private static func latin1(_ s: String) -> [UInt8] {
        s.unicodeScalars.map { $0.value < 256 ? UInt8($0.value) : UInt8(ascii: "?") }
    }

    /// A big-endian TIFF structure: IFD0 (Make, Model, DateTime, Exif pointer) and an Exif
    /// IFD (DateTimeOriginal).
    static func exif(_ m: Metadata) -> [UInt8]? {
        var ifd0: [(tag: UInt16, value: [UInt8])] = []
        if let v = m.make { ifd0.append((0x010F, Array(v.utf8) + [0])) }
        if let v = m.model { ifd0.append((0x0110, Array(v.utf8) + [0])) }
        if let v = m.dateTime { ifd0.append((0x0132, Array(v.utf8) + [0])) }
        guard !ifd0.isEmpty else { return nil }
        let exifIFD: [(tag: UInt16, value: [UInt8])] = m.dateTime.map { [(0x9003, Array($0.utf8) + [0])] } ?? []

        func size(_ entries: Int) -> Int { 2 + entries * 12 + 4 }
        let ifd0Start = 8
        let ifd0Count = ifd0.count + (exifIFD.isEmpty ? 0 : 1)
        let exifStart = ifd0Start + size(ifd0Count)
        var dataStart = exifStart + (exifIFD.isEmpty ? 0 : size(exifIFD.count))
        var extra: [UInt8] = []

        func entries(_ list: [(tag: UInt16, value: [UInt8])], into out: inout [UInt8]) {
            for e in list {
                out.appendBigEndian(e.tag)
                out.appendBigEndian(UInt16(2))                     // ASCII
                out.appendBigEndian(UInt32(e.value.count))
                if e.value.count <= 4 {
                    out += e.value + [UInt8](repeating: 0, count: 4 - e.value.count)
                } else {
                    out.appendBigEndian(UInt32(dataStart))
                    extra += e.value
                    dataStart += e.value.count
                    if e.value.count % 2 == 1 { extra.append(0); dataStart += 1 }   // word alignment
                }
            }
        }

        var out: [UInt8] = [0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 8]   // "MM", 42, IFD0 at 8
        out.appendBigEndian(UInt16(ifd0Count))
        entries(ifd0, into: &out)
        if !exifIFD.isEmpty {
            out.appendBigEndian(UInt16(0x8769))                    // ExifIFDPointer, LONG
            out.appendBigEndian(UInt16(4))
            out.appendBigEndian(UInt32(1))
            out.appendBigEndian(UInt32(exifStart))
        }
        out.appendBigEndian(UInt32(0))                             // no next IFD
        if !exifIFD.isEmpty {
            out.appendBigEndian(UInt16(exifIFD.count))
            entries(exifIFD, into: &out)
            out.appendBigEndian(UInt32(0))
        }
        return out + extra
    }

    // MARK: Filtering

    static func filtered(width: Int, height: Int, pixels: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity((width + 1) * height)
        var none = [UInt8](repeating: 0, count: width)
        var sub = none, up = none
        for y in 0..<height {
            let row = y * width
            var costNone = 0, costSub = 0, costUp = 0
            for x in 0..<width {
                let p = pixels[row + x]
                let a: UInt8 = x > 0 ? pixels[row + x - 1] : 0
                let b: UInt8 = y > 0 ? pixels[row - width + x] : 0
                none[x] = p
                sub[x] = p &- a
                up[x] = p &- b
                costNone += Int(Int8(bitPattern: p).magnitude)
                costSub += Int(Int8(bitPattern: sub[x]).magnitude)
                costUp += Int(Int8(bitPattern: up[x]).magnitude)
            }
            if costUp <= costSub && costUp <= costNone && y > 0 {
                out.append(2); out += up
            } else if costSub <= costNone {
                out.append(1); out += sub
            } else {
                out.append(0); out += none
            }
        }
        return out
    }

    // MARK: zlib / deflate

    static func zlib(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]                            // deflate, 32K window, fastest
        out += Deflate.compress(data)
        out.appendBigEndian(Adler32.checksum(data))
        return out
    }
}

/// Deflate with fixed Huffman codes and greedy LZ77 matching over hash chains.
enum Deflate {
    private static let lengthBase: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                                            35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra: [Int] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                                             3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase: [Int] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385,
                                          513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra: [Int] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7,
                                           8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    static func compress(_ data: [UInt8]) -> [UInt8] {
        var w = BitWriter()
        w.write(1, bits: 1)                                        // final block
        w.write(1, bits: 2)                                        // fixed Huffman codes
        let n = data.count
        let window = 32768, hashSize = 1 << 15, maxChain = 48, maxLength = 258
        var head = [Int](repeating: -1, count: hashSize)
        var prev = [Int](repeating: -1, count: window)
        func hash(_ i: Int) -> Int {
            (Int(data[i]) << 10 ^ Int(data[i + 1]) << 5 ^ Int(data[i + 2])) & (hashSize - 1)
        }
        func insert(_ i: Int) {
            guard i + 2 < n else { return }
            let h = hash(i)
            prev[i & (window - 1)] = head[h]
            head[h] = i
        }
        var i = 0
        while i < n {
            var bestLength = 0, bestDistance = 0
            if i + 2 < n {
                var candidate = head[hash(i)]
                var chain = 0
                let limit = min(maxLength, n - i)
                while candidate >= 0 && i - candidate <= window && chain < maxChain {
                    var length = 0
                    while length < limit && data[candidate + length] == data[i + length] { length += 1 }
                    if length > bestLength {
                        bestLength = length
                        bestDistance = i - candidate
                        if length == limit { break }
                    }
                    candidate = prev[candidate & (window - 1)]
                    chain += 1
                }
            }
            if bestLength >= 3 {
                writeLength(bestLength, &w)
                writeDistance(bestDistance, &w)
                for k in i..<(i + bestLength) { insert(k) }
                i += bestLength
            } else {
                writeLiteral(Int(data[i]), &w)
                insert(i)
                i += 1
            }
        }
        writeLiteral(256, &w)                                      // end of block
        return w.finish()
    }

    /// Fixed literal/length code (RFC 1951 3.2.6), written most significant bit first.
    private static func writeLiteral(_ v: Int, _ w: inout BitWriter) {
        switch v {
        case 0...143: w.writeReversed(0x30 + v, bits: 8)
        case 144...255: w.writeReversed(0x190 + v - 144, bits: 9)
        case 256...279: w.writeReversed(v - 256, bits: 7)
        default: w.writeReversed(0xC0 + v - 280, bits: 8)
        }
    }

    private static func writeLength(_ length: Int, _ w: inout BitWriter) {
        var code = lengthBase.count - 1
        while lengthBase[code] > length { code -= 1 }
        writeLiteral(257 + code, &w)
        if lengthExtra[code] > 0 { w.write(length - lengthBase[code], bits: lengthExtra[code]) }
    }

    private static func writeDistance(_ distance: Int, _ w: inout BitWriter) {
        var code = distBase.count - 1
        while distBase[code] > distance { code -= 1 }
        w.writeReversed(code, bits: 5)
        if distExtra[code] > 0 { w.write(distance - distBase[code], bits: distExtra[code]) }
    }
}

struct BitWriter {
    private var bytes: [UInt8] = []
    private var buffer: UInt32 = 0
    private var count = 0

    /// Least significant bit first, as deflate packs data values.
    mutating func write(_ value: Int, bits: Int) {
        buffer |= UInt32(value) << UInt32(count)
        count += bits
        while count >= 8 {
            bytes.append(UInt8(truncatingIfNeeded: buffer))
            buffer >>= 8
            count -= 8
        }
    }

    /// Most significant bit first, as deflate packs Huffman codes.
    mutating func writeReversed(_ code: Int, bits: Int) {
        var r = 0
        for b in 0..<bits where code & (1 << b) != 0 { r |= 1 << (bits - 1 - b) }
        write(r, bits: bits)
    }

    mutating func finish() -> [UInt8] {
        if count > 0 { bytes.append(UInt8(truncatingIfNeeded: buffer)) }
        buffer = 0
        count = 0
        return bytes
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in data { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

enum Adler32 {
    static func checksum(_ data: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        var i = 0
        while i < data.count {
            let end = min(data.count, i + 5552)                    // largest run before the sums overflow
            while i < end {
                a += UInt32(data[i])
                b += a
                i += 1
            }
            a %= 65521
            b %= 65521
        }
        return b << 16 | a
    }
}

extension Array where Element == UInt8 {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ v: T) {
        Swift.withUnsafeBytes(of: v.bigEndian) { append(contentsOf: $0) }
    }
}
