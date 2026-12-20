import Foundation
@testable import WQVKit

/// A minimal PNG reader for the tests, so the encoder is checked on every platform (on macOS,
/// ImageIO checks it too). Handles what PNG.grey writes: 8-bit grey, filters 0-4, and any
/// deflate block type.
struct PNGReader {
    var width = 0
    var height = 0
    var pixels: [UInt8] = []
    var text: [String: String] = [:]
    var exif: [UInt8]?
    var chunkTypes: [String] = []

    init(_ data: [UInt8]) throws {
        guard data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { throw Bad.format("signature") }
        var i = 8
        var idat: [UInt8] = []
        while i + 8 <= data.count {
            let length = Int(be32(data, i))
            let type = String(decoding: data[(i + 4)..<(i + 8)], as: UTF8.self)
            let body = Array(data[(i + 8)..<(i + 8 + length)])
            let crc = be32(data, i + 8 + length)
            guard CRC32.checksum(Array(data[(i + 4)..<(i + 8 + length)])) == crc else { throw Bad.format("CRC of \(type)") }
            chunkTypes.append(type)
            switch type {
            case "IHDR":
                width = Int(be32(body, 0))
                height = Int(be32(body, 4))
                guard body[8] == 8, body[9] == 0 else { throw Bad.format("not 8-bit grey") }
            case "tEXt":
                let nul = body.firstIndex(of: 0)!
                text[String(decoding: body[..<nul], as: UTF8.self)] = String(decoding: body[(nul + 1)...], as: UTF8.self)
            case "eXIf": exif = body
            case "IDAT": idat += body
            default: break
            }
            i += 12 + length
        }
        guard chunkTypes.last == "IEND" else { throw Bad.format("no IEND") }
        let raw = try Inflate.zlib(idat)
        pixels = try Self.unfilter(raw, width: width, height: height)
    }

    /// An ASCII tag from the eXIf TIFF structure, looking in IFD0 and the Exif IFD.
    func exifString(_ tag: UInt16) -> String? {
        guard let e = exif, e.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) else { return nil }
        func be16(_ i: Int) -> UInt16 { UInt16(e[i]) << 8 | UInt16(e[i + 1]) }
        func search(_ ifd: Int) -> String? {
            let n = Int(be16(ifd))
            for k in 0..<n {
                let entry = ifd + 2 + k * 12
                let t = be16(entry), count = Int(be32(e, entry + 4))
                if t == 0x8769, let s = search(Int(be32(e, entry + 8))) { return s }
                if t == tag {
                    let start = count <= 4 ? entry + 8 : Int(be32(e, entry + 8))
                    return String(decoding: e[start..<(start + count - 1)], as: UTF8.self)
                }
            }
            return nil
        }
        return search(Int(be32(e, 4)))
    }

    enum Bad: Error { case format(String) }

    private func be32(_ d: [UInt8], _ i: Int) -> UInt32 { Self.be32(d, i) }
    private static func be32(_ d: [UInt8], _ i: Int) -> UInt32 {
        UInt32(d[i]) << 24 | UInt32(d[i + 1]) << 16 | UInt32(d[i + 2]) << 8 | UInt32(d[i + 3])
    }

    private static func unfilter(_ raw: [UInt8], width w: Int, height h: Int) throws -> [UInt8] {
        guard raw.count == (w + 1) * h else { throw Bad.format("size \(raw.count)") }
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            let filter = raw[y * (w + 1)]
            for x in 0..<w {
                let v = raw[y * (w + 1) + 1 + x]
                let a = x > 0 ? Int(out[y * w + x - 1]) : 0
                let b = y > 0 ? Int(out[(y - 1) * w + x]) : 0
                let c = x > 0 && y > 0 ? Int(out[(y - 1) * w + x - 1]) : 0
                let pred: Int
                switch filter {
                case 0: pred = 0
                case 1: pred = a
                case 2: pred = b
                case 3: pred = (a + b) / 2
                case 4:
                    let p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                    pred = pa <= pb && pa <= pc ? a : pb <= pc ? b : c
                default: throw Bad.format("filter \(filter)")
                }
                out[y * w + x] = v &+ UInt8(pred & 0xFF)
            }
        }
        return out
    }
}

/// RFC 1950/1951 decoder (stored, fixed and dynamic blocks).
enum Inflate {
    static func zlib(_ d: [UInt8]) throws -> [UInt8] {
        guard d.count > 6, (UInt16(d[0]) << 8 | UInt16(d[1])) % 31 == 0, d[0] & 0x0F == 8 else {
            throw PNGReader.Bad.format("zlib header")
        }
        let out = try inflate(Array(d[2...]))
        let adler = UInt32(d[d.count - 4]) << 24 | UInt32(d[d.count - 3]) << 16 | UInt32(d[d.count - 2]) << 8 | UInt32(d[d.count - 1])
        guard Adler32.checksum(out) == adler else { throw PNGReader.Bad.format("adler32") }
        return out
    }

    struct Bits {
        let d: [UInt8]
        var pos = 0
        mutating func bit() throws -> Int {
            guard pos / 8 < d.count else { throw PNGReader.Bad.format("out of data") }
            let b = Int(d[pos / 8] >> UInt8(pos % 8)) & 1
            pos += 1
            return b
        }
        mutating func bits(_ n: Int) throws -> Int {
            var v = 0
            for k in 0..<n { v |= try bit() << k }
            return v
        }
    }

    /// Canonical Huffman decoding table: (code length, code) -> symbol.
    struct Huffman {
        var table: [Int: Int] = [:]
        init(_ lengths: [Int]) {
            var code = 0
            for len in 1...15 {
                for (sym, l) in lengths.enumerated() where l == len {
                    table[len << 16 | code] = sym
                    code += 1
                }
                code <<= 1
            }
        }
        func decode(_ b: inout Bits) throws -> Int {
            var code = 0
            for len in 1...15 {
                code = code << 1 | (try b.bit())
                if let s = table[len << 16 | code] { return s }
            }
            throw PNGReader.Bad.format("bad code")
        }
    }

    static let lBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let dBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                        4097, 6145, 8193, 12289, 16385, 24577]
    static let dExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    static func inflate(_ d: [UInt8]) throws -> [UInt8] {
        var b = Bits(d: d)
        var out: [UInt8] = []
        var final = 0
        repeat {
            final = try b.bits(1)
            switch try b.bits(2) {
            case 0:
                b.pos = (b.pos + 7) / 8 * 8
                let len = try b.bits(16)
                _ = try b.bits(16)
                for _ in 0..<len { out.append(UInt8(try b.bits(8))) }
            case 1:
                let lit = Huffman((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
                let dist = Huffman([Int](repeating: 5, count: 30))
                try block(&b, lit, dist, &out)
            case 2:
                let hlit = try b.bits(5) + 257, hdist = try b.bits(5) + 1, hclen = try b.bits(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var cl = [Int](repeating: 0, count: 19)
                for k in 0..<hclen { cl[order[k]] = try b.bits(3) }
                let clh = Huffman(cl)
                var lengths: [Int] = []
                while lengths.count < hlit + hdist {
                    let s = try clh.decode(&b)
                    switch s {
                    case 0...15: lengths.append(s)
                    case 16: lengths += [Int](repeating: lengths.last!, count: 3 + (try b.bits(2)))
                    case 17: lengths += [Int](repeating: 0, count: 3 + (try b.bits(3)))
                    default: lengths += [Int](repeating: 0, count: 11 + (try b.bits(7)))
                    }
                }
                try block(&b, Huffman(Array(lengths[..<hlit])), Huffman(Array(lengths[hlit...])), &out)
            default: throw PNGReader.Bad.format("block type 3")
            }
        } while final == 0
        return out
    }

    static func block(_ b: inout Bits, _ lit: Huffman, _ dist: Huffman, _ out: inout [UInt8]) throws {
        while true {
            let s = try lit.decode(&b)
            if s < 256 { out.append(UInt8(s)); continue }
            if s == 256 { return }
            let li = s - 257
            let length = lBase[li] + (try b.bits(lExtra[li]))
            let di = try dist.decode(&b)
            let distance = dBase[di] + (try b.bits(dExtra[di]))
            guard distance <= out.count else { throw PNGReader.Bad.format("distance too far") }
            for _ in 0..<length { out.append(out[out.count - distance]) }
        }
    }
}
