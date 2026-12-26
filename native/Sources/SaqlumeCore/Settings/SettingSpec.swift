import Foundation

/// A setting's value, as the settings file writes it: one JSON literal.
enum SettingValue: Equatable, Sendable {
    case integer(Int)
    case number(Double)
    case flag(Bool)
    case text(String)

    /// A literal of the file, before its setting says what it may be: a whole
    /// number is an integer here however it is written, `3` or `3.0`.
    init?(_ json: JSONValue) {
        switch json {
        case let .bool(value): self = .flag(value)
        case let .number(value): self = Int(exactly: value).map(SettingValue.integer) ?? .number(value)
        case let .string(value): self = .text(value)
        case .null, .array, .object: return nil
        }
    }

    var json: JSONValue {
        switch self {
        case let .integer(value): .number(Double(value))
        case let .number(value): .number(value)
        case let .flag(value): .bool(value)
        case let .text(value): .string(value)
        }
    }

    /// The value as the file writes it.
    var literal: String {
        switch self {
        case let .integer(value): return String(value)
        case let .number(value): return String(value)
        case let .flag(value): return String(value)
        case let .text(value):
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        }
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

    /// `value` as this setting keeps it; nil when it may not be that.
    func taking(_ value: SettingValue) -> SettingValue? {
        switch (self, value) {
        case let (.integer(range), .integer(number)): range.contains(number) ? value : nil
        case let (.number(range), .integer(number)): range.contains(Double(number)) ? .number(Double(number)) : nil
        case let (.number(range), .number(number)): range.contains(number) ? value : nil
        case (.flag, .flag): value
        case let (.choice(options), .text(text)): options.contains(text) ? value : nil
        case let (.text(longest), .text(text)): text.count <= longest ? value : nil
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
        }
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

    static var current: SettingHost {
        SettingHost(
            cores: ProcessInfo.processInfo.processorCount, memoryBytes: ProcessInfo.processInfo.physicalMemory)
    }
}

/// One setting of Saqlume (task 558): what a session finds it by, what it may
/// be and when a change of it is felt. There is no way to make one without a
/// description.
struct SettingSpec: Sendable {
    let key: String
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
    let effect: (@Sendable (SettingValue, SettingHost) -> String)?
    /// Values that do the same: a change from one to another moves nothing.
    let alike: [SettingValue]
    /// Why the setting does nothing as things stand; nil when it does.
    let idle: (@Sendable (SettingValues, SettingSurroundings) -> String?)?

    init(
        key: String, what: String, unit: String?, applies: SettingApplies, lock: SettingLock = .none,
        kind: @escaping @Sendable (SettingHost) -> SettingKind,
        byDefault: @escaping @Sendable (SettingHost) -> SettingValue,
        effect: (@Sendable (SettingValue, SettingHost) -> String)? = nil,
        alike: [SettingValue] = [],
        idle: (@Sendable (SettingValues, SettingSurroundings) -> String?)? = nil
    ) {
        self.key = key
        self.what = what
        self.unit = unit
        self.applies = applies
        self.lock = lock
        self.kind = kind
        self.byDefault = byDefault
        self.effect = effect
        self.alike = alike
        self.idle = idle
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
