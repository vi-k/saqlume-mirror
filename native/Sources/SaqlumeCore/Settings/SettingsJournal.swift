import Foundation

/// A setting that went from one value to another, the default said outright.
struct SettingMove: Equatable, Sendable {
    let key: String
    let was: SettingValue
    let now: SettingValue

    /// The other half of the pair of `key`, where it is another in `after`
    /// than in `before`; of a shortcut, the other one that moved with it.
    init?(with key: String, from before: SettingValues, to after: SettingValues) {
        let catalog = after.catalog
        let along = catalog.isShortcut(key)
            ? catalog.shortcuts.first { $0 != key && before.value(of: $0) != after.value(of: $0) }
            : catalog.pair(with: key)?.other(than: key)
        guard let other = along,
              let was = before.value(of: other), let now = after.value(of: other), was != now
        else { return nil }
        (self.key, self.was, self.now) = (other, was, now)
    }

    init(_ key: String, was: SettingValue, now: SettingValue) { (self.key, self.was, self.now) = (key, was, now) }

    init?(_ json: JSONValue) {
        guard case let .object(fields) = json, case let .string(key)? = fields["key"],
              let was = fields["was"].flatMap(SettingValue.init), let now = fields["now"].flatMap(SettingValue.init)
        else { return nil }
        (self.key, self.was, self.now) = (key, was, now)
    }

    var json: JSONValue { .object(["key": .string(key), "was": was.json, "now": now.json]) }
}

/// One change of a setting (task 558): what it was, what it is and by whom.
struct SettingChange: Equatable, Sendable {
    enum Author: Equatable, Sendable {
        /// The file was found so: the owner's editor, or a session's.
        case file
        /// A session, on these words of the owner's.
        case session(id: String, name: String?, words: String, wordsAt: Date)
        /// The owner's press in the window.
        case window
        /// Saqlume itself, as Telegram that did not start is turned off.
        case helper
        /// Carried over from where the setting lay before: `settings.json`, or
        /// the window's memory.
        case moved
    }

    /// Who proposed what the owner then decided on the plaque (task 560).
    enum Asker: Equatable, Sendable {
        case file
        case session(id: String, name: String?)
    }

    /// The longest a message of the owner's is kept; of a longer one, the part
    /// with the quote (`SettingPermission.kept`).
    static let longestWords = 500

    let at: Date
    let key: String
    /// Nil for the default, here and in `now`; in `now` also for a line that
    /// went, though the other half of its pair may give it another value. The
    /// two are the same for a grade chosen anew, which took numbers back.
    let was: SettingValue?
    let now: SettingValue?
    let by: Author
    let askedBy: Asker?
    /// What was proposed and did not come to be: then `was` and `now` are the
    /// value that stayed.
    let refused: SettingValue?
    /// The other half of its pair, moved with it though nobody named it.
    let also: SettingMove?

    /// Times are kept to the second, as the file writes them, so the change
    /// reads the same before a restart of the helper and after it.
    init(
        at: Date, key: String, was: SettingValue?, now: SettingValue?, by: Author, askedBy: Asker? = nil,
        refused: SettingValue? = nil, also: SettingMove? = nil
    ) {
        self.at = Self.whole(at)
        self.key = key
        self.was = was
        self.now = now
        self.askedBy = askedBy
        self.refused = refused
        self.also = also
        switch by {
        case .file, .window, .helper, .moved: self.by = by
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
        case at, key, was, now, by, session, refused, also
        case askedBy = "asked_by"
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
        let by: Author = switch try fields.decode(String.self, forKey: .by) {
        case "session":
            .session(
                id: try fields.decode(String.self, forKey: .session),
                name: try fields.decodeIfPresent(String.self, forKey: .sessionName),
                words: try fields.decode(String.self, forKey: .words),
                wordsAt: try fields.decode(Date.self, forKey: .wordsAt))
        case "window": .window
        case "helper": .helper
        case "moved": .moved
        default: .file
        }
        let askedBy: Asker? = switch try fields.decodeIfPresent(String.self, forKey: .askedBy) {
        case "session"?:
            .session(
                id: try fields.decode(String.self, forKey: .session),
                name: try fields.decodeIfPresent(String.self, forKey: .sessionName))
        case "file"?: .file
        default: nil
        }
        self.init(
            at: try fields.decode(Date.self, forKey: .at), key: try fields.decode(String.self, forKey: .key),
            was: try value(.was), now: try value(.now), by: by, askedBy: askedBy, refused: try value(.refused),
            also: try fields.decodeIfPresent(JSONValue.self, forKey: .also).flatMap(SettingMove.init))
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(at, forKey: .at)
        try fields.encode(key, forKey: .key)
        try fields.encode(was?.json ?? .null, forKey: .was)
        try fields.encode(now?.json ?? .null, forKey: .now)
        try fields.encodeIfPresent(refused?.json, forKey: .refused)
        try fields.encodeIfPresent(also?.json, forKey: .also)
        switch askedBy {
        case .file?: try fields.encode("file", forKey: .askedBy)
        case let .session(id, name)?:
            try fields.encode("session", forKey: .askedBy)
            try fields.encode(id, forKey: .session)
            try fields.encodeIfPresent(name, forKey: .sessionName)
        case nil: break
        }
        switch by {
        case .file, .window, .helper, .moved: try fields.encode(by.name, forKey: .by)
        case let .session(id, name, words, wordsAt):
            try fields.encode(by.name, forKey: .by)
            try fields.encode(id, forKey: .session)
            try fields.encodeIfPresent(name, forKey: .sessionName)
            try fields.encode(words, forKey: .words)
            try fields.encode(wordsAt, forKey: .wordsAt)
        }
    }
}

extension SettingChange {
    /// Whether it is a change of `key`, by name or along with its other half.
    func moves(_ key: String) -> Bool { self.key == key || also?.key == key }
}

extension SettingChange.Author {
    var name: String {
        switch self {
        case .file: "file"
        case .session: "session"
        case .window: "window"
        case .helper: "helper"
        case .moved: "moved"
        }
    }
}

/// Every change of a setting, a JSON line each (task 558): what the owner may
/// ask about, and the value that stays in force when a line of the settings
/// file is spoiled while the helper is not there to remember it.
struct SettingsJournal: Sendable {
    static let name = "settings-changes.jsonl"
    /// Past so many lines the oldest go, down to `kept`; the last one of each
    /// setting stays, and the last one somebody chose.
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

    /// The last change of `key` somebody chose: what Saqlume had to do itself
    /// takes no word of the owner's back. Chosen with it is what went along.
    func lastChosen(_ key: String) -> SettingChange? { changes.last { $0.moves(key) && $0.by != .helper } }

    /// What was in force when the journal was last written, by key: the
    /// settings changed from their defaults, to values they may still have.
    /// Not those under the owner's lock: the file sets none of them.
    func inForce(_ catalog: SettingCatalog) -> [String: SettingValue] {
        var found: [String: SettingValue] = [:]
        for change in changes { found[change.key] = change.now }
        return found.reduce(into: [:]) { kept, one in
            guard let spec = catalog[one.key], spec.lock == .none else { return }
            kept[one.key] = spec.kind(catalog.host).taking(one.value)
        }
    }

    /// Adds `change`. It stands in `changes` even when the file was not
    /// written, and goes there with the next one.
    mutating func add(_ change: SettingChange) throws {
        changes.append(change)
        if changes.count > Self.longest {
            var last: [String: Int] = [:]
            var chosen: [String: Int] = [:]
            for (index, one) in changes.enumerated() {
                last[one.key] = index
                guard one.by != .helper else { continue }
                chosen[one.key] = index
                if let also = one.also { chosen[also.key] = index }
            }
            let from = changes.count - Self.kept
            let staying = Set(last.values).union(chosen.values)
            changes = changes.indices.filter { $0 >= from || staying.contains($0) }.map { changes[$0] }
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
            var reading = SettingsFile.parse(data, catalog: catalog)
            var changed = reading.values
            for key in reading.broken { changed[key] = before[key] }
            part(&changed, &reading, before: before, catalog: catalog)
            var values = SettingValues(catalog: catalog, changed: changed)
            let late = values.settleShortcuts()
            for (key, holder) in late {
                guard let line = reading.lines[key] else { continue }
                reading.problems.append(SettingsFile.Problem(
                    line: line, key: key, found: changed[key]?.literal, kind: .taken(other: holder)))
            }
            if !late.isEmpty { reading.problems.sort { $0.line < $1.line } }
            changed = values.changed
            return Settled(changed: changed, reading: reading)
        }
    }

    /// Two values that do not go together are neither in force: what was
    /// stays, or the defaults where that does not go together either.
    private static func part(
        _ changed: inout [String: SettingValue], _ reading: inout SettingsFile.Reading,
        before: [String: SettingValue], catalog: SettingCatalog
    ) {
        for pair in catalog.pairs {
            let said = SettingValues(catalog: catalog, changed: changed)
            guard !pair.stands(in: said) else { continue }
            let key = reading.lines[pair.lower] != nil ? pair.lower : pair.upper
            if let line = reading.lines[key], let value = said.value(of: key), let other = pair.other(than: key),
               let against = said.value(of: other) {
                reading.problems.append(SettingsFile.Problem(
                    line: line, key: key, found: value.literal,
                    kind: .against(other: other, value: against, side: pair.side(of: key))))
                reading.problems.sort { $0.line < $1.line }
            }
            let stood = pair.stands(in: SettingValues(catalog: catalog, changed: before))
            for key in [pair.lower, pair.upper] { changed[key] = stood ? before[key] : nil }
        }
    }

    static func effective(data: URL, catalog: SettingCatalog = SettingCatalog()) -> SettingValues {
        let settled = settle(
            SettingsStore(data: data).read(), before: SettingsJournal(data: data).inForce(catalog), catalog: catalog)
        return SettingValues(catalog: catalog, changed: settled.changed)
    }
}
