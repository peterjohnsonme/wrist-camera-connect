import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One photo record: 24-byte name, 5 date bytes, 7200 bytes of 4-bit pixels.
public struct Photo: Sendable, Equatable, Identifiable {
    public var index: Int                 // 1-based position on the watch
    public var name: String               // trimmed; often empty
    public var dateBytes: [UInt8]         // year-2000, month, day, HOUR, MINUTE
    public var pixels: [UInt8]            // 7200 bytes, LOW nibble = left pixel
    public var id: Int { index }

    /// Year-2000, month 1-12, day, hour, minute (hour before minute: Open WQV Link's
    /// correction, confirmed on a real watch where Gröber's order gave hour 41).
    public var dateComponents: DateComponents? {
        guard dateBytes.count >= 5 else { return nil }
        let c = DateComponents(year: 2000 + Int(dateBytes[0]), month: Int(dateBytes[1]), day: Int(dateBytes[2]),
                               hour: Int(dateBytes[3]), minute: Int(dateBytes[4]))
        guard (1...12).contains(c.month!), (1...31).contains(c.day!), (0...23).contains(c.hour!),
              (0...59).contains(c.minute!), c.isValidDate(in: Calendar(identifier: .gregorian)) else { return nil }
        return c
    }

    /// The date taken, in the Mac's time zone (the watch stores local time).
    public var date: Date? {
        guard let c = dateComponents else { return nil }
        return Calendar(identifier: .gregorian).date(from: c)
    }

    /// Splits downloaded records into photos; a trailing partial record is ignored.
    public static func decode(records: [UInt8]) -> [Photo] {
        let n = records.count / WQV.recordSize
        return (0..<n).map { k in
            let rec = records[(k * WQV.recordSize)..<((k + 1) * WQV.recordSize)]
            let nameBytes = rec.prefix(WQV.nameLength)
            let name = String(nameBytes.map { b -> Character in
                (0x20..<0x7F).contains(b) ? Character(UnicodeScalar(b)) : (b >= 0x80 ? "?" : " ")
            }).trimmingCharacters(in: .whitespaces)
            let dateStart = rec.startIndex + WQV.nameLength
            return Photo(index: k + 1, name: name,
                         dateBytes: Array(rec[dateStart..<(dateStart + WQV.dateLength)]),
                         pixels: Array(rec[(dateStart + WQV.dateLength)...]))
        }
    }

    /// 120 x 120 8-bit grey, row-major. 0 = white, 15 = black unless `invert`.
    public func grey(swapNibbles: Bool = false, invert: Bool = false) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: WQV.imageSize * WQV.imageSize)
        for (j, b) in pixels.prefix(WQV.pixelBytes).enumerated() {
            var left = b & 0x0F, right = b >> 4
            if swapNibbles { swap(&left, &right) }
            out[2 * j] = invert ? 17 * left : 255 - 17 * left
            out[2 * j + 1] = invert ? 17 * right : 255 - 17 * right
        }
        return out
    }

    public func cgImage(scale: Int = 1, swapNibbles: Bool = false, invert: Bool = false) -> CGImage? {
        let size = WQV.imageSize, s = max(1, scale), w = size * s
        let src = grey(swapNibbles: swapNibbles, invert: invert)
        var px = [UInt8](repeating: 0, count: w * w)
        for y in 0..<w {
            for x in 0..<w { px[y * w + x] = src[(y / s) * size + x / s] }   // nearest neighbour
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: w, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// PNG with the date taken (EXIF DateTimeOriginal), camera (TIFF Make/Model) and name.
    public func pngData(scale: Int = 1, swapNibbles: Bool = false, invert: Bool = false) throws -> Data {
        guard let image = cgImage(scale: scale, swapNibbles: swapNibbles, invert: invert) else {
            throw PhotoError.encodingFailed
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw PhotoError.encodingFailed
        }
        var tiff: [CFString: Any] = [kCGImagePropertyTIFFMake: "CASIO", kCGImagePropertyTIFFModel: "WQV-1"]
        var exif: [CFString: Any] = [:]
        var png: [CFString: Any] = [kCGImagePropertyPNGTitle: name.isEmpty ? "WQV-1 photo \(index)" : name]
        if let date {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            exif[kCGImagePropertyExifDateTimeOriginal] = f.string(from: date)
            tiff[kCGImagePropertyTIFFDateTime] = f.string(from: date)
        }
        png[kCGImagePropertyPNGDescription] = "WQV date bytes \(Hex.string(dateBytes))"
        let props: [CFString: Any] = [kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: exif,
                                      kCGImagePropertyPNGDictionary: png]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw PhotoError.encodingFailed }
        return data as Data
    }

    /// "003 20261218-2141 untitled.png": index first so the watch's order is kept.
    public var fileName: String {
        let stamp: String
        if let date {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmm"
            stamp = f.string(from: date)
        } else {
            stamp = "nodate"
        }
        let safe = name.replacingOccurrences(of: "[^A-Za-z0-9 ._-]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ._"))
        return String(format: "%03d", index) + " \(stamp) \(safe.isEmpty ? "untitled" : safe).png"
    }
}

public enum PhotoError: Error {
    case encodingFailed
}

/// Where downloads go. Never overwrites: every run gets a new folder, and every file is
/// created exclusively. dump.bin and partial.bin may be the only copy of someone's photos.
public enum DownloadStore {
    /// Creates <root>/<yyyyMMdd-HHmmss>, or -2, -3 ... if that exists.
    public static func makeRunFolder(in root: URL, date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let stem = f.string(from: date)
        var n = 1
        while true {
            let url = root.appendingPathComponent(n == 1 ? stem : "\(stem)-\(n)", isDirectory: true)
            do {
                // withIntermediateDirectories: false fails if it already exists: no reuse.
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
                return url
            } catch CocoaError.fileWriteFileExists {
                n += 1
            }
        }
    }

    /// Writes a new file; throws rather than replace an existing one.
    @discardableResult
    public static func writeNew(_ data: Data, named name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Saves each photo as PNG, with the file dated when the photo was taken.
    public static func savePhotos(_ photos: [Photo], in folder: URL, scale: Int = 1) throws -> [URL] {
        try photos.map { p in
            let url = try writeNew(try p.pngData(scale: scale), named: p.fileName, in: folder)
            if let date = p.date {
                try? FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
            }
            return url
        }
    }
}
