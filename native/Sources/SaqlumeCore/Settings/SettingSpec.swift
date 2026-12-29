import Foundation

/// A setting's value, as the settings file writes it: one JSON literal.
enum SettingValue: Equatable, Sendable {
    case integer(Int)
    case number(Double)
    case flag(Bool)
    case text(String)
    /// Words in an order the owner chose (task 561).
    case list([String])

    /// A literal of the file, before its setting says what it may be: a whole
    /// number is an integer here however it is written, `3` or `3.0`.
    init?(_ json: JSONValue) {
        switch json {
        case let .bool(value): self = .flag(value)
        case let .number(value): self = Int(exactly: value).map(SettingValue.integer) ?? .number(value)
        case let .string(value): self = .text(value)
        case let .array(items):
            let words = items.compactMap { if case let .string(word) = $0 { word } else { nil } }
            guard words.count == items.count else { return nil }
            self = .list(words)
        case .null, .object: return nil
        }
    }

    var json: JSONValue {
        switch self {
        case let .integer(value): .number(Double(value))
        case let .number(value): .number(value)
        case let .flag(value): .bool(value)
        case let .text(value): .string(value)
        case let .list(words): .array(words.map(JSONValue.string))
        }
    }

    /// The value as the file writes it.
    var literal: String {
        switch self {
        case let .integer(value): return String(value)
        case let .number(value): return String(value)
        case let .flag(value): return String(value)
        case let .text(value): return Self.quoted(value)
        case let .list(words): return "[" + words.map(Self.quoted).joined(separator: ", ") + "]"
        }
    }

    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}

/// What a setting may be.
enum SettingKind: Equatable, Sendable {
    case integer(ClosedRange<Int>)
    case number(ClosedRange<Double>)
    case flag
    case choice([String])
    /// Text of at most so many characters.
    case text(Int)
    /// A whole number of the range, so far apart from its lower end.
    case steps(ClosedRange<Int>, by: Int)
    /// The parts of something by their names, in the order the owner says, one
    /// with `-` before it hidden.
    case parts([String])
    /// The rows of the charts, top to bottom, each its number and the charts
    /// at its left and right: `1 processor memory`, `-4 none none` a hidden
    /// one. `rows` are those that ship.
    case chartRows(charts: [String], rows: [String])
    /// Logins of Claude by the names Saqlume calls them (`ClaudeLogin`),
    /// `sharedLogin` the one with no folder of its own.
    case logins
    /// The colours of what the owner can paint. A session names those it
    /// changes alone, the file and the window all of them.
    case colours(SettingColours)
    /// Keys pressed together (`Shortcut`), or none.
    case shortcut(linux: Bool)

    static let noChart = "none"
    /// No folder has a slash in its name, so no other login is called this:
    /// `shared` could be `~/.claude-shared`.
    static let sharedLogin = "/shared"
    private static let longestLogin = 40
    private static let mostLogins = 100

    /// `value` as this setting keeps it; nil when it may not be that.
    func taking(_ value: SettingValue) -> SettingValue? {
        switch (self, value) {
        case let (.integer(range), .integer(number)): range.contains(number) ? value : nil
        case let (.number(range), .integer(number)): range.contains(Double(number)) ? .number(Double(number)) : nil
        case let (.number(range), .number(number)): range.contains(number) ? value : nil
        case (.flag, .flag): value
        case let (.choice(options), .text(text)): options.contains(text) ? value : nil
        case let (.text(longest), .text(text)): text.count <= longest ? value : nil
        case let (.steps(range, step), .integer(number)):
            range.contains(number) && (number - range.lowerBound).isMultiple(of: step) ? value : nil
        case let (.parts(names), .list(words)):
            Self.whole(words, shipped: names) { names.contains($0) ? $0 : nil }
        case let (.chartRows(charts, rows), .list(words)):
            Self.whole(words, shipped: rows) { row in
                let said = row.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                guard said.count == 3, said[1...].allSatisfy({ $0 == Self.noChart || charts.contains($0) }) else {
                    return nil
                }
                return rows.contains { Self.name(of: $0) == said[0] } ? said[0] : nil
            }
        case let (.logins, .list(words)):
            words.count <= Self.mostLogins && Set(words).count == words.count && words.allSatisfy(Self.isLogin)
                ? value : nil
        case let (.colours(colours), .list(words)): colours.kept(words).map(SettingValue.list)
        case let (.shortcut(linux), .text(text)): Shortcut.taking(text, linux: linux).map(SettingValue.text)
        default: nil
        }
    }

    /// What is allowed, in words an agent reads.
    var allowed: String {
        switch self {
        case let .integer(range): "a whole number from \(range.lowerBound) to \(range.upperBound)"
        case let .number(range): "a number from \(range.lowerBound) to \(range.upperBound)"
        case .flag: "true or false"
        case let .choice(options): "one of " + options.map { SettingValue.text($0).literal }.joined(separator: ", ")
        case let .text(longest): "text of at most \(longest) characters"
        case let .steps(range, step): "a whole number from \(range.lowerBound) to \(range.upperBound) in steps of \(step)"
        case let .parts(names):
            "a list of strings, each of these once in the order they stand, with - before one that is hidden: "
                + names.joined(separator: ", ")
        case let .chartRows(charts, rows):
            "a list of \(rows.count) strings, the rows from top to bottom, each \"number left right\" with every "
                + "number from 1 to \(rows.count) once and - before it when the row is hidden; left and right are "
                + "\(Self.noChart) or one of " + charts.joined(separator: ", ")
        case .logins:
            "a list of strings, each the name of a login once, such as c1; \(Self.sharedLogin) is the one a program "
                + "signs in with when it names none"
        case let .colours(colours): colours.allowed
        case let .shortcut(linux): Shortcut.allowed(linux: linux)
        }
    }

    /// The same for one who gave `value`, with why that will not do where the
    /// rule alone does not say it.
    func allowed(instead value: SettingValue?) -> String {
        guard case let .shortcut(linux) = self, case let .text(text)? = value,
              let refusal = Shortcut.refusal(of: text, linux: linux) else { return allowed }
        return "not \(text), \(refusal), but \(allowed)"
    }

    /// The parts or rows a list of this kind leaves out, by their names. The
    /// file may leave them out, and they stand as they ship; whoever changes a
    /// list for the owner names them all, or would move what nobody asked for.
    func missing(in value: SettingValue) -> [String] {
        guard case let .list(words) = value else { return [] }
        let named = Set(words.map(Self.name))
        return switch self {
        case let .parts(names): names.filter { !named.contains($0) }
        case let .chartRows(_, rows): rows.map(Self.name).filter { !named.contains($0) }
        default: []
        }
    }

    var isShortcut: Bool { if case .shortcut = self { true } else { false } }

    var isList: Bool {
        switch self {
        case .parts, .chartRows, .logins, .colours: true
        default: false
        }
    }

    private static func isLogin(_ name: String) -> Bool {
        name == sharedLogin || (1...longestLogin).contains(name.count) && !name.contains("/")
            && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    /// `words` with each of `shipped` once: one they leave out stands at its
    /// own place as it ships, so a part a later version brings appears where
    /// it does for everybody. Nil when one is told twice or not known: `name`
    /// says whose word it is, the `-` before it taken off.
    private static func whole(
        _ words: [String], shipped: [String], name: (String) -> String?
    ) -> SettingValue? {
        var kept: [(name: String, word: String)] = []
        for word in words {
            guard let known = name(word.hasPrefix("-") ? String(word.dropFirst()) : word),
                  !kept.contains(where: { $0.name == known }) else { return nil }
            kept.append((known, word))
        }
        let names = shipped.map(Self.name)
        for (index, known) in names.enumerated() where !kept.contains(where: { $0.name == known }) {
            kept.insert((known, shipped[index]), at: min(index, kept.count))
        }
        return .list(kept.map(\.word))
    }

    /// The part or the row a word of a list is about.
    private static func name(of word: String) -> String {
        String((word.hasPrefix("-") ? word.dropFirst() : word[...]).prefix { $0 != " " })
    }
}

/// When a changed setting takes effect.
enum SettingApplies: Equatable, Sendable {
    case atOnce
    /// At once, but only for what begins after the change: what that is.
    case toNewOnes(String)
    case afterHelperRestart
    case afterWindowRestart
}

/// Who may change a setting.
enum SettingLock: Equatable, Sendable {
    case none
    /// It limits the agents themselves: a session or a line of the file only
    /// proposes a value, and the owner's press in the window moves it (task
    /// 560). `place` is its section of the Settings page, nil when it has none
    /// there; `onlyThere` the value nothing but that page sets.
    case owner(place: String?, onlyThere: SettingValue? = nil)
}

/// What a setting waits for before its value can take effect.
enum SettingNeed: String, Equatable, Sendable {
    case telegramToken = "telegram_token"
}

/// What of the computer and of Saqlume decides whether a setting does
/// anything.
struct SettingSurroundings: Equatable, Sendable {
    var linux = false
    var hasLid = true
    var chatLinked = true
}

/// The computer a setting's limits and default may depend on.
struct SettingHost: Equatable, Sendable {
    let cores: Int
    let memoryBytes: UInt64
    var linux = false

    static var current: SettingHost {
        #if os(Linux)
        let linux = true
        #else
        let linux = false
        #endif
        return SettingHost(
            cores: ProcessInfo.processInfo.processorCount, memoryBytes: ProcessInfo.processInfo.physicalMemory,
            linux: linux)
    }
}

/// One setting of Saqlume (task 558): what a session finds it by, what it may
/// be and when a change of it is felt. There is no way to make one without a
/// description.
struct SettingSpec: Sendable {
    let key: String
    /// The same in a few words, for the list of them all.
    let brief: String
    /// What the setting does, for the agent that looks for it: in English, as
    /// everything a session reads; it tells the owner in their language.
    let what: String
    let unit: String?
    let applies: SettingApplies
    let lock: SettingLock
    let kind: @Sendable (SettingHost) -> SettingKind
    let byDefault: @Sendable (SettingHost) -> SettingValue
    /// What a value means on this computer, where the number alone does not
    /// say it.
    let effect: (@Sendable (SettingValue, SettingValues) -> String)?
    /// What a smaller value deletes for good; nil when nothing is.
    let loses: String?
    /// Values that do the same: a change from one to another moves nothing.
    let alike: [SettingValue]
    /// Why the setting does nothing as things stand; nil when it does.
    let idle: (@Sendable (SettingValues, SettingSurroundings) -> String?)?
    /// The rule this is a number of (task 563): its grade is another setting.
    let rule: String?
    /// The value while nobody names one, where another setting says it.
    let stands: (@Sendable (SettingValues) -> SettingValue)?
    /// Seldom asked for: the short list says it with the others of its group
    /// in one line (`SettingCatalog.foldedGroups`).
    let folded: Bool

    init(
        key: String, brief: String, what: String, unit: String?, applies: SettingApplies, lock: SettingLock = .none,
        kind: @escaping @Sendable (SettingHost) -> SettingKind,
        byDefault: @escaping @Sendable (SettingHost) -> SettingValue,
        effect: (@Sendable (SettingValue, SettingValues) -> String)? = nil,
        loses: String? = nil,
        alike: [SettingValue] = [],
        idle: (@Sendable (SettingValues, SettingSurroundings) -> String?)? = nil,
        rule: String? = nil,
        stands: (@Sendable (SettingValues) -> SettingValue)? = nil,
        folded: Bool = false
    ) {
        self.key = key
        self.brief = brief
        self.what = what
        self.unit = unit
        self.applies = applies
        self.lock = lock
        self.kind = kind
        self.byDefault = byDefault
        self.effect = effect
        self.loses = loses
        self.alike = alike
        self.idle = idle
        self.rule = rule
        self.stands = stands
        self.folded = folded
    }

    /// What a change from `was` to `now` deletes for good.
    func lost(from was: SettingValue, to now: SettingValue) -> String? {
        guard let loses, case let (.integer(before), .integer(after)) = (was, now), after < before else { return nil }
        return loses
    }

    /// Whether `key` has the form of a setting's: words of small letters,
    /// digits and `_`, two or more, joined by dots.
    static func isKey(_ key: String) -> Bool {
        let words = key.split(separator: ".", omittingEmptySubsequences: false)
        return words.count > 1 && words.allSatisfy { word in
            guard let first = word.utf8.first, (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(first) else {
                return false
            }
            return word.utf8.allSatisfy {
                (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                    || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) || $0 == UInt8(ascii: "_")
            }
        }
    }
}
