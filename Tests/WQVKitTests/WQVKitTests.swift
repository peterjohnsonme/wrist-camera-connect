import Foundation
import Testing
#if canImport(ImageIO)
import ImageIO
#endif
@testable import WQVKit
import WQVTestSupport

// MARK: helpers

func fastOptions() -> SessionOptions {
    var o = SessionOptions()
    o.helloInterval = 0.05
    o.helloWait = 3
    o.controlTimeout = 0.15
    o.dataTimeout = 0.2
    return o
}

func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("wqvkit-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func session(_ watch: FakeWatch, _ options: SessionOptions = fastOptions(), cancel: @escaping () -> Bool = { false }) -> Session {
    Session(transport: watch, trace: try! TraceLog(), options: options, isCancelled: cancel)
}

/// Connect + download + close, the way the app does it.
func download(_ watch: FakeWatch, _ options: SessionOptions = fastOptions(), expect: Int? = nil) throws -> (DownloadResult, Session) {
    let s = session(watch, options)
    try s.connect()
    return (try s.downloadAll(expectedCount: expect), s)
}

// MARK: framing and numbering

@Suite struct FramingTests {
    @Test func helloFrameBytes() {
        #expect(Framing.build(addr: 0xFF, ctrl: 0xB3) == [0xC0, 0xFF, 0xB3, 0x01, 0xB2, 0xC1])
    }

    @Test func escapingRoundTripsAndParserSkipsJunk() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let n = Int.random(in: 0..<140, using: &rng)
            let data = (0..<n).map { _ in [0xC0, 0xC1, 0x7D, 0x00, 0xFF, UInt8.random(in: 0...255, using: &rng)].randomElement()! as UInt8 }
            let a = UInt8.random(in: 0...255), c = UInt8.random(in: 0...255)
            let raw = Framing.build(addr: a, ctrl: c, data: data)
            #expect(raw.filter { $0 == 0xC0 }.count == 1 && raw.filter { $0 == 0xC1 }.count == 1)
            #expect(FrameParser().feed([0x00, 0x13, 0x37] + raw) == [Frame(addr: a, ctrl: c, data: data)])
        }
    }

    @Test func checksumIsTheLow16BitsOfTheSum() {
        #expect(Framing.checksum([UInt8](repeating: 0xFF, count: 300)) == UInt16(truncatingIfNeeded: 300 * 255))
    }

    @Test func parserReportsDamage() {
        var why: [String] = []
        let p = FrameParser { why.append($0.description) }
        var bad = Framing.build(addr: 2, ctrl: 0x44, data: [5, 1, 2, 3])
        bad[bad.count - 2] ^= 1
        #expect(p.feed(bad).isEmpty)
        #expect(p.feed([1, 2, 3, 0xC1]).isEmpty)
        #expect(p.checksumErrors == 1)
        #expect(why.count == 2 && why[0].hasPrefix("checksum mismatch") && why[1].hasPrefix("EOF without BOF"))
    }

    @Test func sequenceNumbersMatchGroeber() {
        #expect((0..<9).map(PacketSequence.get) == [0x31, 0x51, 0x71, 0x91, 0xB1, 0xD1, 0xF1, 0x11, 0x31])
        #expect((0..<9).map(PacketSequence.ret) == [0x42, 0x44, 0x46, 0x48, 0x4A, 0x4C, 0x4E, 0x40, 0x42])
        #expect(PacketSequence.close(afterPackets: 57) == 0x54)     // one photo: Gröber's capture
        #expect(PacketSequence.close(afterPackets: 339) == 0x94)    // six photos: the real watch accepted this
    }
}

// MARK: sessions against the simulated watch

@Suite(.serialized) struct SessionTests {
    @Test func cleanDownload() throws {
        let w = FakeWatch(records: FakeWatch.photos(3))
        let (r, s) = try download(w)
        #expect(r.records == Array(w.payload.prefix(3 * WQV.recordSize)))
        #expect(r.photoCount == 3 && r.trailing.isEmpty)
        #expect(w.disconnected && s.address == nil)
        #expect(Array(w.ctrls.prefix(5)) == [0xB3, 0x93, 0x11, 0x10, 0x11])
        #expect(Array(w.ctrls.suffix(2)) == [PacketSequence.close(afterPackets: w.packetsSent), 0x53])
    }

    @Test func neverSendsAnythingThatWritesToTheWatch() throws {
        let w = FakeWatch(records: FakeWatch.photos(2), options: .init(dropEvery: 5, echo: true))
        _ = try download(w)
        let allowed: Set<UInt8> = [0xB3, 0x93, 0x11, 0x10, 0x32, 0x53]
        for f in w.hostFrames {
            #expect(!(f.ctrl == 0x10 && f.data.first == 0x04), "upload request sent")
            #expect(allowed.contains(f.ctrl) || f.ctrl & 0x1F == 0x11 || f.ctrl & 0x1F == 0x14, "unexpected request \(f.ctrl)")
            if f.ctrl == 0x10 { #expect(f.data == [0x01]) }
        }
    }

    static let trouble: [(String, FakeWatch.Options)] = [
        ("slow, repeated 63s, ignored hellos", .init(latency: 0.05, uaRepeats: 4, ignoreHellos: 5)),
        ("dropped replies", .init(dropEvery: 7)),
        ("bad checksums", .init(corruptEvery: 5)),
        ("lost USB packets", .init(usbLossEvery: 3)),
        ("optical echo", .init(echo: true)),
        ("everything", .init(latency: 0.01, dropEvery: 11, corruptEvery: 13, usbLossEvery: 17, echo: true, uaRepeats: 3)),
        ("other address", .init(watchAddress: 0x05)),
    ]

    @Test(arguments: trouble.indices)
    func survivesLinkTrouble(_ i: Int) throws {
        let w = FakeWatch(records: FakeWatch.photos(2), options: Self.trouble[i].1)
        let (r, _) = try download(w)
        #expect(r.records == Array(w.payload.prefix(2 * WQV.recordSize)), "\(Self.trouble[i].0)")
    }

    @Test func damagedRepliesAreRetriedAtOnceWithRealTimeouts() throws {
        // The real fault behind a USB dock: 2 of 3 replies damaged. With only 1 s timeouts this
        // took ~1 packet/s and failed; with immediate retries it must be quick.
        let w = FakeWatch(records: FakeWatch.photos(1), options: .init(latency: 0.02, corruptEvery: 3, usbLossEvery: 2))
        let (r, s) = try download(w, SessionOptions())
        #expect(r.records == w.payload)
        #expect(s.fastRetries > 20)
        print("damaged-reply test: \(s.fastRetries) fast retries, \(s.timeouts) full timeouts")
        // Counted rather than timed, so a slow machine can't fail it: damaged replies must
        // be retried early, not after a full timeout.
        #expect(s.timeouts <= 2)
    }

    @Test func echoIsNotMistakenForDamage() throws {
        let w = FakeWatch(records: FakeWatch.photos(1), options: .init(latency: 0.12, echo: true))
        let (_, s) = try download(w, SessionOptions())
        #expect(s.fastRetries == 0 && s.echoes > 50)
    }

    @Test func closeFallsBackToLiteral54() throws {
        let w = FakeWatch(records: FakeWatch.photos(3), options: .init(rejectComputedClose: true))
        _ = try download(w)
        #expect(PacketSequence.close(afterPackets: w.packetsSent) != 0x54)
        #expect(w.ctrls.contains(0x54) && w.disconnected)
    }

    @Test func unansweredCloseKeepsTheData() throws {
        let w = FakeWatch(records: FakeWatch.photos(2), options: .init(ignoreDisconnect: true))
        let (r, s) = try download(w)
        #expect(r.records.count == 2 * WQV.recordSize && s.address == nil)
    }

    @Test func trailingBytesAreSeparated() throws {
        let w = FakeWatch(records: FakeWatch.photos(1), options: .init(extra: [UInt8](repeating: 0xAA, count: 300)))
        let (r, _) = try download(w)
        #expect(r.trailing == [UInt8](repeating: 0xAA, count: 57 * 128 - WQV.recordSize))
    }

    @Test func emptyWatch() throws {
        let w = FakeWatch(records: [])
        let (r, _) = try download(w)
        #expect(r.records.isEmpty && r.photoCount == 0 && w.disconnected)
    }

    @Test func countByteOf01CanBeOverridden() throws {
        let w1 = FakeWatch(records: FakeWatch.photos(3), options: .init(headerCount: 1))
        #expect(try download(w1).0.photoCount == 1)
        let w2 = FakeWatch(records: FakeWatch.photos(3), options: .init(headerCount: 1))
        #expect(try download(w2, expect: 3).0.records == w2.payload)
    }

    @Test func silentWatchKeepsWhatArrived() throws {
        let w = FakeWatch(records: FakeWatch.photos(3), options: .init(silentAfterPackets: 100))
        let s = session(w)
        try s.connect()
        #expect(throws: SessionError.self) { try s.downloadAll() }
        #expect(s.received == Array(w.payload.prefix(100 * 128)))
        #expect(Photo.decode(records: s.received).count == 1)
    }

    @Test func unpluggedAdapterKeepsWhatArrived() throws {
        let w = FakeWatch(records: FakeWatch.photos(3), options: .init(unplugAfterPackets: 130))
        let s = session(w)
        try s.connect()
        #expect(throws: TransportError.disconnected) { try s.downloadAll() }
        #expect(s.received == Array(w.payload.prefix(130 * 128)))
        #expect(Photo.decode(records: s.received).count == 2)
    }

    @Test func cancelClosesPolitelyAndKeepsData() throws {
        let w = FakeWatch(records: FakeWatch.photos(2))
        var polls = 0          // packets received so far; "Cancel" is pressed at 70
        let s = session(w, cancel: { polls >= 70 })
        try s.connect()
        #expect(throws: SessionError.cancelled) {
            try s.downloadAll { polls = $0.packets }
        }
        #expect(s.received.count == 70 * 128 && s.received == Array(w.payload.prefix(70 * 128)))
        #expect(w.disconnected)
    }

    @Test func pingWhenWatchIgnoresBareDisconnect() throws {
        // What the real watch did: hello, connect, ready fine; a 53 right after went unanswered.
        let w = FakeWatch(records: FakeWatch.photos(1), options: .init(uaRepeats: 2, ignoreBareDisconnect: true))
        let s = session(w)
        let info = try s.connect()
        #expect(info.clock == [0x0C, 0x24, 0x3B, 0xA8] && info.address == 2)
        #expect(throws: SessionError.self) { try s.disconnect() }
        #expect(Array(w.ctrls.suffix(3)) == [0x53, 0x53, 0x53])
    }

    @Test func noWatchFailsCleanly() {
        var o = fastOptions()
        o.helloWait = 0.25
        let w = FakeWatch(records: [], options: .init(ignoreHellos: .max))
        let s = session(w, o)
        #expect(throws: SessionError.noReply(what: "hello (FF B3)", tries: 5, checksumErrors: 0)) { try s.connect() }
    }
}

// MARK: photos, PNG and the download store

@Suite struct PhotoTests {
    @Test func lowNibbleIsLeftAndZeroIsWhite() {
        let rec = FakeWatch.record(index: 1)
        let p = Photo.decode(records: rec)[0]
        let g = p.grey()
        for y in [0, 59, 119] {
            #expect(g[y * 120] == 0 && g[y * 120 + 1] == 255)
            for x in 0..<120 { #expect(Int(g[y * 120 + x]) == 255 - 17 * FakeWatch.pixel(rec, x: x, y: y)) }
        }
        #expect(p.grey(invert: true)[0] == 255)
        #expect(p.grey(swapNibbles: true)[0] == 255)
    }

    @Test func datesAreHourThenMinute() {
        // Bytes from the real watch, photo 3: 1A 0C 12 15 29 = 2026-12-18 21:41.
        var rec = FakeWatch.record(index: 3)
        rec.replaceSubrange(24..<29, with: [0x1A, 0x0C, 0x12, 0x15, 0x29])
        let p = Photo.decode(records: rec)[0]
        #expect(p.dateComponents == DateComponents(year: 2026, month: 12, day: 18, hour: 21, minute: 41))
        #expect(p.fileName == "001 20261218-2141 PHOTO 3.png")
    }

    @Test func impossibleDatesAreNil() {
        var rec = FakeWatch.record(index: 1)
        rec.replaceSubrange(24..<29, with: [0x1A, 0x0C, 0x12, 0x29, 0x15])   // Gröber's order: hour 41
        let p = Photo.decode(records: rec)[0]
        #expect(p.date == nil && p.fileName.contains("nodate"))
    }

    @Test func namesAreCleanedAndBlankOnesSayUntitled() {
        let blank = Photo.decode(records: FakeWatch.record(index: 1, name: ""))[0]
        #expect(blank.name == "" && blank.fileName.hasSuffix(" untitled.png"))
        let odd = Photo.decode(records: FakeWatch.record(index: 1, name: "A/B:C?"))[0]
        #expect(odd.fileName.hasSuffix(" A_B_C.png"))
    }

    @Test func trailingPartialRecordIsIgnored() {
        #expect(Photo.decode(records: FakeWatch.photos(2).flatMap { $0 } + [1, 2, 3]).count == 2)
    }

    @Test func pngHasPixelsAndDateTaken() throws {
        var rec = FakeWatch.record(index: 1)
        rec.replaceSubrange(24..<29, with: [0x1A, 0x0C, 0x12, 0x15, 0x29])
        let png = try Photo.decode(records: rec)[0].pngData(scale: 2)
        let r = try PNGReader([UInt8](png))
        #expect(r.width == 240 && r.height == 240)
        #expect(r.exifString(0x9003) == "2026:12:18 21:41:00")      // DateTimeOriginal
        #expect(r.exifString(0x010F) == "CASIO" && r.exifString(0x0110) == "WQV-1")
        #expect(r.text["Title"] == "PHOTO 1")
        // top-left 2x2 block is black, the next is white
        #expect(r.pixels[0] == 0 && r.pixels[1] == 0 && r.pixels[2] == 255)
        #if canImport(ImageIO)
        // And macOS reads it the same way (Photos and Finder use ImageIO).
        let src = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(img.width == 240 && img.height == 240)
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let exif = props?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:12:18 21:41:00")
        let tiff = props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFMake] as? String == "CASIO")
        let data = try #require(img.dataProvider?.data) as Data
        #expect(data[0] == 0 && data[1] == 0 && data[2] == 255)
        #endif
    }

    @Test func pngEncoderRoundTripsAnyPicture() throws {
        // Noise, flat areas and repeats: every filter and match length gets used.
        var rng = SystemRandomNumberGenerator()
        for (w, h) in [(1, 1), (7, 3), (120, 120), (300, 40)] {
            var px = (0..<(w * h)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            for i in stride(from: 0, to: px.count / 2, by: 1) { px[i] = UInt8(i / 37 % 16 * 17) }
            let r = try PNGReader(PNG.grey(width: w, height: h, pixels: px))
            #expect(r.width == w && r.height == h && r.pixels == px)
        }
    }

    @Test func sha256MatchesTheStandard() {
        #expect(SHA256Digest.hex([]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256Digest.hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let long = Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)
        #expect(SHA256Digest.hex(long) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func runFoldersAreNeverReusedAndFilesNeverOverwritten() throws {
        let root = tempDir()
        let now = Date()
        let a = try DownloadStore.makeRunFolder(in: root, date: now)
        let b = try DownloadStore.makeRunFolder(in: root, date: now)
        #expect(a != b && b.lastPathComponent.hasSuffix("-2"))
        try DownloadStore.writeNew(Data([1]), named: "dump.bin", in: a)
        #expect(throws: (any Error).self) { try DownloadStore.writeNew(Data([2]), named: "dump.bin", in: a) }
        #expect(FileManager.default.contents(atPath: a.appendingPathComponent("dump.bin").path) == Data([1]))
    }

    @Test func savedPhotosCarryTheDateTaken() throws {
        let folder = tempDir()
        let urls = try DownloadStore.savePhotos(Photo.decode(records: FakeWatch.photos(2).flatMap { $0 }), in: folder)
        #expect(urls.map(\.lastPathComponent) == ["001 20010203-1430 PIC1.png", "002 20010204-1431 PIC2.png"])
        let mod = try FileManager.default.attributesOfItem(atPath: urls[0].path)[.modificationDate] as? Date
        #expect(mod == Calendar(identifier: .gregorian).date(from: DateComponents(year: 2001, month: 2, day: 3, hour: 14, minute: 30)))
    }

    @Test func hubDepth() {
        #expect(AdapterDiscovery.hubsAbove(locationID: 0x0010_0000) == 0)   // straight into the Mac (seen on the real setup)
        #expect(AdapterDiscovery.hubsAbove(locationID: 0x0211_2400) == 3)   // the CalDigit dock that lost USB packets
        #expect(AdapterDiscovery.hubsAbove(sysfsName: "1-2") == 0)
        #expect(AdapterDiscovery.hubsAbove(sysfsName: "3-1.4.2") == 2)
        #expect(AdapterDiscovery.chip(vendorID: 0x0403, productID: 0x6001) == .ftdi)
        #expect(AdapterDiscovery.chip(vendorID: 0x1A86, productID: 0x7523) == .ch34x)
    }

    @Test func portsSortRecommendedFirstThenByNumber() {
        let ports = [SerialPortInfo(path: "COM10", chip: .ftdi), SerialPortInfo(path: "COM1", chip: .notUSB),
                     SerialPortInfo(path: "COM9", chip: .ftdi), SerialPortInfo(path: "COM3", chip: .ch34x)]
        #expect(AdapterDiscovery.sorted(ports).map(\.path) == ["COM9", "COM10", "COM3", "COM1"])
    }
}

@Suite struct ExportTests {
    @Test func tenTimesPNGIsSharpGreyAndSmall() throws {
        let photo = Photo.decode(records: FakeWatch.record(index: 1))[0]
        let png = try photo.pngData(scale: 10)
        let r = try PNGReader([UInt8](png))
        #expect(r.width == 1200 && r.height == 1200)
        // every watch pixel is a solid 10 x 10 block: (0,0) black block, (1,0) white block
        for y in 0..<10 { for x in 0..<10 { #expect(r.pixels[y * 1200 + x] == 0 && r.pixels[y * 1200 + 10 + x] == 255) } }
        #expect(r.pixels == photo.scaledGrey(scale: 10))
        #expect(png.count < 120_000)
        #if canImport(ImageIO)
        let src = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(img.width == 1200 && img.height == 1200)
        #expect(img.colorSpace?.model == .monochrome && img.bitsPerPixel == 8)
        let data = try #require(img.dataProvider?.data) as Data
        for y in 0..<10 { for x in 0..<10 { #expect(data[y * img.bytesPerRow + x] == 0 && data[y * img.bytesPerRow + 10 + x] == 255) } }
        #endif
    }
}

/// docs/PROTOCOL.md, Appendix B.1 and B.2 (B.3 is RealRecordTests).
@Suite struct ProtocolTestVectors {
    func hex(_ s: String) -> [UInt8] { s.split(separator: " ").map { UInt8($0, radix: 16)! } }

    @Test func frames() {
        #expect(Framing.build(addr: 0xFF, ctrl: 0xB3) == hex("C0 FF B3 01 B2 C1"))
        #expect(Framing.build(addr: 0x02, ctrl: 0x11) == hex("C0 02 11 00 13 C1"))
        #expect(Framing.build(addr: 0x02, ctrl: 0x32, data: [0x06]) == hex("C0 02 32 06 00 3A C1"))
        let escaped = hex("C0 02 42 05 7D E0 7D 5D 01 86 C1")
        #expect(Framing.build(addr: 0x02, ctrl: 0x42, data: [0x05, 0xC0, 0x7D]) == escaped)
        #expect(FrameParser().feed(escaped) == [Frame(addr: 0x02, ctrl: 0x42, data: [0x05, 0xC0, 0x7D])])
    }

    @Test func sequenceNumbers() {
        let cases: [(Int, UInt8, UInt8)] = [(0, 0x31, 0x42), (6, 0xF1, 0x4E), (7, 0x11, 0x40), (8, 0x31, 0x42), (338, 0x71, 0x46)]
        for (i, poll, reply) in cases {
            #expect(PacketSequence.get(i) == poll && PacketSequence.ret(i) == reply)
        }
        #expect(PacketSequence.close(afterPackets: 1) == 0x54)
        #expect(PacketSequence.close(afterPackets: 339) == 0x94)
    }
}
