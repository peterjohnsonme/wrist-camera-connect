import Foundation
import WQVKit

public struct DownloadRun: Identifiable, Hashable, Sendable {
    public let id: String              // folder name
    public let folder: URL
    public let date: Date
    public let photoCount: Int
    public let isPartial: Bool
}

public struct LibraryPhoto: Identifiable, Hashable, Sendable {
    public let id: String              // "<run>/<index>"
    public let contentKey: String      // same picture + date => same key, for "All Photos" de-duplication
    public let photo: Photo
    public let run: DownloadRun

    public var pngURL: URL? {
        let url = run.folder.appendingPathComponent(photo.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

/// Every download kept under Pictures/Wrist Camera Connect, one folder per download. The
/// files are the library: nothing else is stored but the list of downloads the user cleared.
public final class PhotoLibrary {
    public let root: URL
    /// Downloads shown in the Downloads list: every download except those the user cleared.
    public private(set) var runs: [DownloadRun] = []
    /// Every photo of every download.
    public private(set) var all: [LibraryPhoto] = []
    /// De-duplicated, newest first.
    public private(set) var unique: [LibraryPhoto] = []
    private let settings: SettingsStore
    private static let clearedKey = "clearedDownloads"
    /// Downloads cleared from the list. Their folders and photos stay; they're only hidden from
    /// the Downloads list, and their photos still appear in All Photos.
    private var cleared: Set<String>

    public init(root: URL, settings: SettingsStore) {
        self.root = root
        self.settings = settings
        cleared = Set(settings.strings(Self.clearedKey))
        reload()
    }

    public func photos(in runID: String?) -> [LibraryPhoto] {
        guard let runID else { return unique }
        return all.filter { $0.run.id == runID }
    }

    /// Removes downloads from the Downloads list without touching their files or photos.
    public func clearFromList(_ ids: Set<String>) {
        cleared.formUnion(ids)
        saveCleared()
        runs.removeAll { cleared.contains($0.id) }
    }

    private func saveCleared() {
        settings.setStrings(cleared.sorted(), Self.clearedKey)
    }

    public func reload() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey],
                                                   options: [.skipsHiddenFiles])) ?? []
        var runs: [DownloadRun] = []
        var all: [LibraryPhoto] = []
        for folder in folders {
            let dump = folder.appendingPathComponent("dump.bin"), partial = folder.appendingPathComponent("partial.bin")
            let isPartial = !fm.fileExists(atPath: dump.path)
            guard let data = fm.contents(atPath: (isPartial ? partial : dump).path) else { continue }
            let photos = Photo.decode(records: [UInt8](data))
            let date = Self.runDate(folder) ?? Date.distantPast
            let run = DownloadRun(id: folder.lastPathComponent, folder: folder, date: date,
                                  photoCount: photos.count, isPartial: isPartial)
            runs.append(run)
            for p in photos {
                all.append(LibraryPhoto(id: "\(run.id)/\(p.index)", contentKey: p.contentKey, photo: p, run: run))
            }
        }
        runs.sort { $0.date > $1.date }
        // Forget cleared downloads whose folders are gone, so the list stays tidy.
        let existing = Set(runs.map(\.id))
        if !cleared.isSubset(of: existing) {
            cleared.formIntersection(existing)
            saveCleared()
        }
        var seen = Set<String>()
        var unique: [LibraryPhoto] = []
        for p in all.sorted(by: { $0.run.date > $1.run.date }) where seen.insert(p.contentKey).inserted {
            unique.append(p)
        }
        unique.sort { ($0.photo.date ?? .distantPast, $0.photo.index) > ($1.photo.date ?? .distantPast, $1.photo.index) }
        self.runs = runs.filter { !cleared.contains($0.id) }
        self.all = all
        self.unique = unique
    }

    private static func runDate(_ folder: URL) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        if let d = f.date(from: String(folder.lastPathComponent.prefix(15))) { return d }
        return (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }
}
