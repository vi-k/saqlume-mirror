#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The files `Settings` are kept in (task 559): the helper's state in
/// `state.json`, and `settings.json` that held the settings and the state
/// together before the settings file. That one is read once, to move what it
/// says, and stays as it was: a return to an earlier version finds it.
struct HelperStateFile: Sendable {
    static let name = "state.json"
    static let formerName = "settings.json"
    /// Nothing larger is a file of the helper's: refused when read, and so
    /// never written.
    static let maximumBytes = 256 * 1024
    /// What an earlier version reads back of its file.
    static let formerMaximumBytes = 16_384

    let data: URL

    var url: URL { data.appendingPathComponent(Self.name) }
    var formerURL: URL { data.appendingPathComponent(Self.formerName) }

    /// The state, the settings of the settings file at their defaults; nil
    /// when nothing was moved here yet. A folder in its place is nothing moved:
    /// only `settings.json` has what there is.
    func read() throws -> Settings? {
        var folder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), folder.boolValue { return nil }
        guard let data = try Self.bytes(of: url) else { return nil }
        var fields = try JSONDecoder().decode([String: JSONValue].self, from: data)
        // The one field a former file always had.
        fields[Settings.CodingKeys.sleepMode.rawValue] = .string(SleepMode.agentsOnly.rawValue)
        return try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(fields))
    }

    /// `settings.json` as a whole; nil when there is none.
    func readFormer() throws -> Settings? {
        try Self.bytes(of: formerURL).map { try JSONDecoder().decode(Settings.self, from: $0) }
    }

    /// What is kept beside the settings under the owner's lock; nothing when
    /// it does not read.
    func readLocks() -> SettingLocks {
        guard let data = try? Self.bytes(of: url),
              let locks = try? JSONDecoder().decode(SettingLocks.self, from: data) else { return SettingLocks() }
        return locks
    }

    /// Writes `settings` without what the settings file says, and `locks`
    /// beside them.
    func write(_ settings: Settings, locks: SettingLocks) throws {
        var fields = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(settings))
        for field in HelperSettings.ofFile { fields[field.stored.rawValue] = nil }
        fields.merge(try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(locks))) { $1 }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try Self.write(encoder.encode(fields), to: url, atMost: Self.maximumBytes)
    }

    func writeFormer(_ settings: Settings, atMost limit: Int = formerMaximumBytes) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try Self.write(encoder.encode(settings), to: formerURL, atMost: limit)
    }

    private static func write(_ data: Data, to url: URL, atMost limit: Int) throws {
        guard data.count <= limit else { throw LiveHelperDaemonError.settingsTooLarge }
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func bytes(of url: URL) throws -> Data? {
        var status = stat()
        guard lstat(url.path, &status) == 0 else {
            if errno == ENOENT { return nil }
            throw LiveHelperDaemonError.settingsUnreadable
        }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_size <= maximumBytes else {
            throw LiveHelperDaemonError.settingsUnreadable
        }
        return try Data(contentsOf: url)
    }
}
