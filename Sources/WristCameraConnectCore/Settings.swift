import Foundation

/// Where the app keeps its few settings: UserDefaults on macOS, a JSON file on Windows.
public protocol SettingsStore: AnyObject {
    func strings(_ key: String) -> [String]
    func setStrings(_ value: [String], _ key: String)
    func flag(_ key: String) -> Bool
    func setFlag(_ value: Bool, _ key: String)
}

extension UserDefaults: SettingsStore {
    public func strings(_ key: String) -> [String] { stringArray(forKey: key) ?? [] }
    public func setStrings(_ value: [String], _ key: String) { set(value, forKey: key) }
    public func flag(_ key: String) -> Bool { bool(forKey: key) }
    public func setFlag(_ value: Bool, _ key: String) { set(value, forKey: key) }
}

/// Settings in a small JSON file, written whole on every change.
public final class JSONSettingsStore: SettingsStore, @unchecked Sendable {
    public let url: URL
    private var values: [String: Value]
    private let lock = NSLock()

    private enum Value: Codable {
        case strings([String])
        case bool(Bool)
    }

    public init(url: URL) {
        self.url = url
        values = (try? JSONDecoder().decode([String: Value].self, from: Data(contentsOf: url))) ?? [:]
    }

    public func strings(_ key: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        if case .strings(let v) = values[key] { return v }
        return []
    }

    public func setStrings(_ value: [String], _ key: String) { set(.strings(value), key) }

    public func flag(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if case .bool(let v) = values[key] { return v }
        return false
    }

    public func setFlag(_ value: Bool, _ key: String) { set(.bool(value), key) }

    private func set(_ value: Value, _ key: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(values).write(to: url, options: .atomic)
    }
}
