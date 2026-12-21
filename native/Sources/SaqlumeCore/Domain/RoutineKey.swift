import Foundation

/// The key of a routine: its address in place of a number, written `@whats-new`
/// in a feed and naming its folder `.tracker/routines/<key>/`. It is made once
/// and never changes. The window holds its key field to the same rules; both
/// sides read them from `protocol/fixtures/routine-keys.json`.
struct RoutineKey: Hashable, Comparable, Sendable, CustomStringConvertible {
    let value: String

    static let shortest = 2
    static let longest = 40

    /// Words written after `@` in another sense: the agents and mentions of
    /// chats and prompts, and the words of the tracker's own addresses
    /// (`tracker-new:…@epic`) and kinds.
    static let reserved: Set<String> = [
        "claude", "codex", "agy", "here", "all", "everyone",
        "epic", "routine", "periodic", "release", "task",
    ]

    enum Problem: Equatable, Sendable {
        /// Not lowercase Latin letters and digits in dashed words starting with
        /// a letter, or not 2 to 40 characters.
        case bad
        case reserved
    }

    /// What is wrong with `text` as a key, nil when it is one.
    static func problem(_ text: String) -> Problem? {
        guard (shortest...longest).contains(text.count), isWellFormed(text) else { return .bad }
        return reserved.contains(text) ? .reserved : nil
    }

    init?(_ text: String) {
        guard Self.problem(text) == nil else { return nil }
        value = text
    }

    var description: String { value }

    static func < (lhs: RoutineKey, rhs: RoutineKey) -> Bool { lhs.value < rhs.value }

    /// `[a-z][a-z0-9]*(-[a-z0-9]+)*`: a key reads and prints in `@key`, and its
    /// end is plain.
    private static func isWellFormed(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, ("a"..."z").contains(first) else { return false }
        var dash = false
        for scalar in text.unicodeScalars {
            if scalar == "-" {
                if dash { return false }
                dash = true
            } else if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                dash = false
            } else {
                return false
            }
        }
        return !dash
    }
}

extension RoutineKey {
    /// The start of a key from `text`: its slug (`TrackerSlug.make`) with
    /// what comes before the first letter cut off. "" when nothing is left;
    /// it may still be too short or reserved.
    static func stem(_ text: String) -> String {
        let slug = TrackerSlug.make(text)
        guard let letter = slug.firstIndex(where: { ("a"..."z").contains($0) }) else { return "" }
        return String(slug[letter...])
    }

    /// The key of a routine that had a number: from the slug of its folder, else
    /// from its title, else `routine-<number>`; made unlike every key of
    /// `taken` by `unique`.
    static func derive(slug: String?, title: String, number: Int, taken: Set<RoutineKey>) -> RoutineKey {
        let found = [slug, title].lazy
            .compactMap { $0 }
            .compactMap { RoutineKey(stem($0)) }
            .first
        // `routine-<number>` holds the grammar for any number.
        return unique(found ?? RoutineKey(value: "routine-\(number)"), taken: taken)
    }

    /// `key`, or else the first of `key-2`, `key-3`, … no key of `taken` has.
    /// The base is shortened at a word boundary (a single word hard) so that
    /// the suffix fits in 40 characters.
    static func unique(_ key: RoutineKey, taken: Set<RoutineKey>) -> RoutineKey {
        var candidate = key
        var count = 1
        while taken.contains(candidate) {
            count += 1
            let suffix = "-\(count)"
            let base = shortened(key.value, to: longest - suffix.count)
            candidate = RoutineKey(value: base + suffix)
        }
        return candidate
    }

    private init(value: String) {
        self.value = value
    }

    private static func shortened(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        var kept = ""
        for word in text.split(separator: "-") {
            let next = kept.isEmpty ? String(word) : kept + "-" + word
            if next.count > limit {
                return kept.isEmpty ? String(word.prefix(limit)) : kept
            }
            kept = next
        }
        return kept
    }
}

extension RoutineKey: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let key = RoutineKey(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a routine key: \(text)")
        }
        self = key
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
