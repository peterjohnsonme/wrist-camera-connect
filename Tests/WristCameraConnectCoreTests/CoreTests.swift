import Foundation
import Testing
import WQVKit
import WQVTestSupport
@testable import WristCameraConnectCore

func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("wcc-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func fastOptions() -> SessionOptions {
    var o = SessionOptions()
    o.helloInterval = 0.05
    o.helloWait = 3
    o.controlTimeout = 0.15
    o.dataTimeout = 0.2
    return o
}

/// Collects a download's updates as they're posted from its thread.
final class Updates: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [DownloadUpdate] = []
    func add(_ u: DownloadUpdate) { lock.lock(); list.append(u); lock.unlock() }
    var all: [DownloadUpdate] { lock.lock(); defer { lock.unlock() }; return list }
}

/// Runs DownloadJob against a simulated watch, the way both apps do, and returns the state
/// the user would see.
func runDownload(_ watch: FakeWatch, root: URL, cancelAfter: Int? = nil) -> (DownloadState, [DownloadUpdate]) {
    let updates = Updates()
    let flag = CancelFlag()
    DownloadJob.perform(portPath: "SIM", root: root, flag: flag, options: fastOptions(), transport: { _ in watch }) { u in
        updates.add(u)
        if case .progress(let p) = u, let n = cancelAfter, p.packets >= n { flag.set() }
    }
    var state = DownloadState()
    state.begin()
    for u in updates.all { state.apply(u) }
    return (state, updates.all)
}

@Suite struct DownloadJobTests {
    @Test func downloadSavesEverythingAndReportsEachPhoto() throws {
        let root = tempDir()
        let (state, updates) = runDownload(FakeWatch(records: FakeWatch.photos(3)), root: root)
        guard case .finished(3, let folder) = state.phase else { Issue.record("\(state.phase)"); return }
        #expect(state.arrived.map(\.index) == [1, 2, 3])
        #expect(updates.last?.isFinal == true && updates.filter(\.isFinal).count == 1)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(files == ["001 20010203-1430 PIC1.png", "002 20010204-1431 PIC2.png", "003 20010205-1432 PIC3.png",
                          "dump.bin", "session.log"])
    }

    @Test func noWatchFailsWithAFriendlyMessage() {
        var o = FakeWatch.Options()
        o.ignoreHellos = 1000
        let (state, _) = runDownload(FakeWatch(records: FakeWatch.photos(1), options: o), root: tempDir())
        guard case .failed(let message, 0, _) = state.phase else { Issue.record("\(state.phase)"); return }
        #expect(message.hasPrefix("The watch didn't answer"))
    }

    @Test func cancelKeepsWholePhotos() {
        let (state, _) = runDownload(FakeWatch(records: FakeWatch.photos(3)), root: tempDir(), cancelAfter: 70)
        guard case .cancelled(let saved, _) = state.phase else { Issue.record("\(state.phase)"); return }
        #expect(saved == 1)
        #expect(!state.cancelling && !state.isRunning)
    }

    @Test func unpluggedAdapterKeepsWhatArrived() {
        var o = FakeWatch.Options()
        o.unplugAfterPackets = 130
        let (state, _) = runDownload(FakeWatch(records: FakeWatch.photos(3), options: o), root: tempDir())
        guard case .failed(let message, 2, let folder?) = state.phase else { Issue.record("\(state.phase)"); return }
        #expect(message == "The adapter was unplugged during the download.")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("partial.bin").path))
    }
}

@Suite struct LibraryTests {
    @Test func libraryListsDownloadsAndDeduplicatesPhotos() throws {
        let root = tempDir()
        _ = runDownload(FakeWatch(records: FakeWatch.photos(2)), root: root)
        Thread.sleep(forTimeInterval: 1.1)        // a new run folder name
        _ = runDownload(FakeWatch(records: FakeWatch.photos(3)), root: root)
        let settings = JSONSettingsStore(url: root.appendingPathComponent("settings.json"))
        let library = PhotoLibrary(root: root, settings: settings)
        #expect(library.runs.map(\.photoCount) == [3, 2])           // newest first
        #expect(library.all.count == 5)
        #expect(library.unique.count == 3)                          // the same two photos came twice
        #expect(library.photos(in: library.runs[1].id).count == 2)
    }

    @Test func clearingTheListKeepsFilesAndIsRemembered() throws {
        let root = tempDir()
        _ = runDownload(FakeWatch(records: FakeWatch.photos(1)), root: root)
        let settingsURL = tempDir().appendingPathComponent("settings.json")
        let library = PhotoLibrary(root: root, settings: JSONSettingsStore(url: settingsURL))
        let run = try #require(library.runs.first)
        library.clearFromList([run.id])
        #expect(library.runs.isEmpty)
        #expect(library.unique.count == 1)                          // still in All Photos
        #expect(FileManager.default.fileExists(atPath: run.folder.path))
        let reopened = PhotoLibrary(root: root, settings: JSONSettingsStore(url: settingsURL))
        #expect(reopened.runs.isEmpty && reopened.all.count == 1)
    }

    @Test func contentKeyMatchesTheMacAppsEarlierKeys() {
        // Earlier Mac versions stored SHA-256(date bytes + pixels), first 12 bytes in hex, as
        // "added to Photos" markers; the key must not change.
        let p = Photo.decode(records: FakeWatch.record(index: 1))[0]
        #expect(p.contentKey == String(SHA256Digest.hex(p.dateBytes + p.pixels).prefix(24)))
        #expect(p.contentKey.count == 24)
    }
}

@Suite struct SettingsTests {
    @Test func jsonSettingsRoundTrip() {
        let url = tempDir().appendingPathComponent("sub/settings.json")
        let a = JSONSettingsStore(url: url)
        #expect(a.strings("x").isEmpty && !a.flag("y"))
        a.setStrings(["b", "a"], "x")
        a.setFlag(true, "y")
        let b = JSONSettingsStore(url: url)
        #expect(b.strings("x") == ["b", "a"] && b.flag("y"))
    }
}

@Suite struct WordingTests {
    @Test func adapterWording() {
        #expect(AdapterText.badge(nil) == "No adapter")
        let direct = SerialPortInfo(path: "COM3", chip: .ftdi, vendorID: 0x403, productID: 0x6001, hubsAbove: 0)
        let hub = SerialPortInfo(path: "COM4", chip: .ch34x, vendorID: 0x1A86, productID: 0x7523, hubsAbove: 2)
        #expect(AdapterText.badge(direct) == "Adapter connected")
        #expect(AdapterText.badge(hub) == "Adapter behind a hub")
        #expect(AdapterText.detail(hub).contains("2 USB hubs"))
        #expect(direct.technicalSummary == "COM3 · USB 0403:6001")
    }

    @Test func runSummaryCountsPhotos() {
        func run(_ n: Int, partial: Bool = false) -> DownloadRun {
            DownloadRun(id: "r", folder: URL(fileURLWithPath: "/r"), date: Date(), photoCount: n, isPartial: partial)
        }
        #expect(LibraryText.runSummary(run(1)) == "1 photo")
        #expect(LibraryText.runSummary(run(3)) == "3 photos")
        #expect(LibraryText.runSummary(run(1, partial: true)) == "1 photo · incomplete")
    }

    @Test func downloadWording() {
        #expect(DownloadText.time(125) == "2:05")
        #expect(DownloadText.cancelledDetail(saved: 0) == "Nothing was saved.")
        #expect(DownloadText.cancelledDetail(saved: 2) == "The 2 photos that arrived in full were saved.")
        let p = DownloadProgress(bytes: 7229, totalBytes: 7229 * 3, packets: 57, photoCount: 3, bytesPerSecond: 2048)
        #expect(DownloadText.photoOf(p) == "Photo 2 of 3")
        #expect(DownloadText.timeLeft(p) == "About 8 s left")
    }
}
