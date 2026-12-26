import Foundation

/// One change of a setting (task 558): what it was, what it is and by whom.
struct SettingChange: Equatable, Sendable {
    enum Author: Equatable, Sendable {
        /// The file was found so: the owner's editor, or a session's.
        case file
        /// A session, on these words of the owner's.
        case session(id: String, name: String?, words: String, wordsAt: Date)
    }

    /// The longest a message of the owner's is kept; of a longer one, the part
    /// with the quote (`SettingPermission.kept`).
    static let longestWords = 500

    let at: Date
    let key: String
    /// Nil for the default, here and in `now`.
    let was: SettingValue?
    let now: SettingValue?
    let by: Author

    /// Times are kept to the second, as the file writes them, so the change
    /// reads the same before a restart of the helper and after it.
    init(at: Date, key: String, was: SettingValue?, now: SettingValue?, by: Author) {
        self.at = Self.whole(at)
        self.key = key
        self.was = was
        self.now = now
        switch by {
        case .file: self.by = .file
        case let .session(id, name, words, wordsAt):
            let cut = words.count > Self.longestWords ? words.prefix(Self.longestWords - 1) + "…" : words[...]
            self.by = .session(id: id, name: name, words: String(cut), wordsAt: Self.whole(wordsAt))
        }
    }

    private static func whole(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

extension SettingChange: Codable {
    private enum CodingKeys: String, CodingKey {
        case at, key, was, now, by, session
        case sessionName = "session_name"
        case words
        case wordsAt = "words_at"
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys) throws -> SettingValue? {
            guard let json = try fields.decodeIfPresent(JSONValue.self, forKey: key) else { return nil }
            guard let value = SettingValue(json) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: fields, debugDescription: "no value of a setting")
            }
            return value
        }
        let by: Author
        if try fields.decode(String.self, forKey: .by) == "session" {
            by = .session(
                id: try fields.decode(String.self, forKey: .session),
                name: try fields.decodeIfPresent(String.self, forKey: .sessionName),
                words: try fields.decode(String.self, forKey: .words),
                wordsAt: try fields.decode(Date.self, forKey: .wordsAt))
        } else {
            by = .file
        }
        self.init(
            at: try fields.decode(Date.self, forKey: .at), key: try fields.decode(String.self, forKey: .key),
            was: try value(.was), now: try value(.now), by: by)
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(at, forKey: .at)
        try fields.encode(key, forKey: .key)
        try fields.encode(was?.json ?? .null, forKey: .was)
        try fields.encode(now?.json ?? .null, forKey: .now)
        switch by {
        case .file: try fields.encode("file", forKey: .by)
        case let .session(id, name, words, wordsAt):
            try fields.encode("session", forKey: .by)
            try fields.encode(id, forKey: .session)
            try fields.encodeIfPresent(name, forKey: .sessionName)
            try fields.encode(words, forKey: .words)
            try fields.encode(wordsAt, forKey: .wordsAt)
        }
    }
}

/// Every change of a setting, a JSON line each (task 558): what the owner may
/// ask about, and the value that stays in force when a line of the settings
/// file is spoiled while the helper is not there to remember it.
struct SettingsJournal: Sendable {
    static let name = "settings-changes.jsonl"
    /// Past so many lines the oldest go, down to `kept`; the last one of each
    /// setting stays.
    static let longest = 1_000
    static let kept = 800

    let url: URL
    private(set) var changes: [SettingChange]
    /// The file lacks something `changes` has: the next line is written with
    /// all the others.
    private var behind = false

    /// A line that does not read is passed over.
    init(data: URL) {
        url = data.appendingPathComponent(Self.name)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let text = (try? Data(contentsOf: url)) ?? Data()
        changes = text.split(separator: 0x0A).compactMap { try? decoder.decode(SettingChange.self, from: Data($0)) }
        // Cut off within a line: the next one must not go on in it.
        behind = !text.isEmpty && text.last != 0x0A
    }

    func last(of key: String) -> SettingChange? { changes.last { $0.key == key } }

    /// What was in force when the journal was last written, by key: the
    /// settings changed from their defaults, to values they may still have.
    func inForce(_ catalog: SettingCatalog) -> [String: SettingValue] {
        var found: [String: SettingValue] = [:]
        for change in changes { found[change.key] = change.now }
        return found.reduce(into: [:]) { kept, one in
            kept[one.key] = catalog[one.key]?.kind(catalog.host).taking(one.value)
        }
    }

    /// Adds `change`. It stands in `changes` even when the file was not
    /// written, and goes there with the next one.
    mutating func add(_ change: SettingChange) throws {
        changes.append(change)
        if changes.count > Self.longest {
            var last: [String: Int] = [:]
            for (index, one) in changes.enumerated() { last[one.key] = index }
            let from = changes.count - Self.kept
            changes = changes.indices.filter { $0 >= from || last[changes[$0].key] == $0 }.map { changes[$0] }
            behind = true
        }
        let whole = behind || !FileManager.default.fileExists(atPath: url.path)
        behind = true
        if whole {
            try changes.reduce(into: Data()) { $0.append(try Self.line($1)) }.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else {
            let line = try Self.line(change)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        }
        behind = false
    }

    private static func line(_ change: SettingChange) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(change) + Data([0x0A])
    }
}

/// The settings in force, read with no helper to ask: by the wrapper of heavy
/// runs, and by the helper itself when it starts.
enum SettingsReading {
    struct Settled: Equatable, Sendable {
        /// The settings changed from their defaults.
        var changed: [String: SettingValue]
        var reading = SettingsFile.Reading()
        var trouble: SettingsStore.Trouble?
    }

    /// What `look` puts in force where `before` was: a spoiled line leaves
    /// its setting as it was, a file that says nothing at all leaves them all.
    static func settle(
        _ look: SettingsStore.Look, before: [String: SettingValue], catalog: SettingCatalog
    ) -> Settled {
        switch look {
        case .absent: return Settled(changed: [:])
        case let .trouble(trouble): return Settled(changed: before, trouble: trouble)
        case let .text(data):
            let reading = SettingsFile.parse(data, catalog: catalog)
            var changed = reading.values
            for key in reading.broken { changed[key] = before[key] }
            return Settled(changed: changed, reading: reading)
        }
    }

    static func effective(data: URL, catalog: SettingCatalog = SettingCatalog()) -> SettingValues {
        let settled = settle(
            SettingsStore(data: data).read(), before: SettingsJournal(data: data).inForce(catalog), catalog: catalog)
        return SettingValues(catalog: catalog, changed: settled.changed)
    }
}
