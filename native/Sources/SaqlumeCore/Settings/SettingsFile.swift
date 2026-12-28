import Foundation

/// The settings file as text (task 558): a line for each setting the owner
/// changed, `key = value`, the value one JSON literal. Read line by line, so a
/// line that is wrong spoils itself alone.
///
/// It is bytes here and not a `String`: a change of one setting leaves every
/// other byte as the owner wrote it, line endings and all.
enum SettingsFile {
    static let name = "settings.conf"

    /// What a file made by the helper begins with.
    static let header = """
        # saqlume settings that differ from the defaults, one per line: key = value.
        # Ask an agent session in saqlume to find and change one, or edit this file:
        # a change takes effect within seconds. Agents: use set_setting.

        """

    struct Problem: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// No `key = value`. The problem's key is the setting the line
            /// begins with, if any: it keeps what it had.
            case malformed
            /// A value this setting may not have, or none at all; what it may.
            case notAllowed(String)
            /// No setting of this version of Saqlume.
            case unknown
            /// The key stands again below, and that line counts.
            case repeated
            /// A value only the owner's press on the Settings page sets.
            case ownerOnly
            /// The line is right, and what the setting needs is not there yet.
            case needs(SettingNeed)
            /// The value does not go with that of `other`, which it has to be
            /// on that side of.
            case against(other: String, value: SettingValue, side: SettingPair.Side)
            /// The shortcut is that of `other`, which the file names too.
            case taken(other: String)
        }

        /// From 1, as an editor counts.
        let line: Int
        let key: String?
        /// The value as it stands in the file.
        let found: String?
        let kind: Kind

        /// Whether the mistake is of `key`, by itself or with its other half.
        func concerns(_ key: String) -> Bool {
            switch kind {
            case .against(key, _, _), .taken(key): return true
            default: break
            }
            return self.key == key
        }
    }

    struct Reading: Equatable, Sendable {
        /// The settings the file sets, each a value it may have.
        var values: [String: SettingValue] = [:]
        /// What the file says of the settings under the owner's lock: it sets
        /// none of them, and what differs waits for the owner's press.
        var locked: [String: SettingValue] = [:]
        /// The settings with a line that is wrong and none that is right:
        /// what was in force before stays.
        var broken: Set<String> = []
        var problems: [Problem] = []
        /// The line each value came from.
        var lines: [String: Int] = [:]
    }

    static func parse(_ data: Data, catalog: SettingCatalog) -> Reading {
        var reading = Reading()
        for (index, bytes) in lines(of: data).enumerated() {
            let number = index + 1
            guard let line = Line(bytes) else { continue }
            guard let key = line.key else {
                let named = line.named.flatMap { catalog[$0]?.key }
                reading.problems.append(Problem(line: number, key: named, found: nil, kind: .malformed))
                if let named { reading.broken.insert(named) }
                continue
            }
            guard let spec = catalog[key] else {
                reading.problems.append(Problem(line: number, key: key, found: line.written, kind: .unknown))
                continue
            }
            let kind = spec.kind(catalog.host)
            guard let taken = line.value.flatMap(kind.taking) else {
                reading.problems.append(
                    Problem(
                        line: number, key: key, found: line.written,
                        kind: .notAllowed(kind.allowed(instead: line.value))))
                reading.broken.insert(key)
                continue
            }
            if let earlier = reading.lines[key] {
                reading.problems.append(
                    Problem(line: earlier, key: key, found: (reading.values[key] ?? reading.locked[key])?.literal, kind: .repeated))
            }
            if spec.lock == .none { reading.values[key] = taken } else { reading.locked[key] = taken }
            reading.lines[key] = number
        }
        reading.broken.subtract(reading.values.keys)
        reading.broken.subtract(reading.locked.keys)
        reading.problems.sort { $0.line < $1.line }
        return reading
    }

    /// `data` with `key` set to `value`, or with no line of it when nil. The
    /// last line of the key is rewritten, any other of it goes, and nothing
    /// else changes.
    static func replacing(_ key: String, with value: SettingValue?, in data: Data) -> Data {
        var kept = lines(of: data)
        let ending = kept.first { $0.last == newline }.map { $0.dropLast().last == 0x0D ? "\r\n" : "\n" } ?? "\n"
        let places = kept.indices.filter { Line(kept[$0]).map { ($0.key ?? $0.named) == key } ?? false }
        var dropped = places
        if let value {
            let written = "\(key) = \(value.literal)"
            if let last = places.last {
                let old = kept[last]
                let note = Line(old)?.note.map { "  " + $0 } ?? ""
                kept[last] = Data((written + note + (old.last == newline ? ending : "")).utf8)
                dropped.removeLast()
            } else {
                if kept.isEmpty { kept = lines(of: Data(header.utf8)) }
                if let end = kept.last, end.last != newline { kept[kept.count - 1] = end + Data(ending.utf8) }
                kept.append(Data((written + ending).utf8))
            }
        }
        let gone = Set(dropped)
        return kept.indices.filter { !gone.contains($0) }.reduce(into: Data()) { $0.append(kept[$1]) }
    }

    // MARK: - Lines

    private static let newline: UInt8 = 0x0A

    /// The lines of `data`, each with its line feed.
    private static func lines(of data: Data) -> [Data] {
        var out: [Data] = []
        var from = data.startIndex
        while from < data.endIndex {
            let end = data[from...].firstIndex(of: newline).map { $0 + 1 } ?? data.endIndex
            out.append(Data(data[from..<end]))
            from = end
        }
        return out
    }

    /// A line that says something: nil for an empty one and for a comment.
    private struct Line {
        /// Nil when what stands before `=` is no key, or there is no `=`.
        let key: String?
        /// Without `key`, the one the line begins with: `runs.at_once 4`.
        let named: String?
        /// The value as written, without the comment after it.
        let written: String
        /// Nil when `written` is no literal a setting takes.
        let value: SettingValue?
        /// The comment after the value, from its `#`.
        let note: String?

        init?(_ bytes: Data) {
            var text = String(decoding: bytes, as: UTF8.self)[...]
            if text.unicodeScalars.first == "\u{FEFF}" { text = Substring(text.unicodeScalars.dropFirst()) }
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            guard let equals = line.firstIndex(of: "=") else {
                (key, named, written, value) = (nil, Self.key(beginning: line), line, nil)
                note = Self.comment(in: line[...]).map { String(line[$0...]) }
                return
            }
            let name = line[..<equals].trimmingCharacters(in: .whitespaces)
            key = SettingSpec.isKey(name) ? name : nil
            named = key == nil ? Self.key(beginning: line) : nil
            let rest = line[line.index(after: equals)...]
            let cut = Self.comment(in: rest)
            written = rest[..<(cut ?? rest.endIndex)].trimmingCharacters(in: .whitespaces)
            note = cut.map { String(rest[$0...]) }
            value = (try? JSONDecoder().decode(JSONValue.self, from: Data(written.utf8))).flatMap(SettingValue.init)
        }

        /// The key `line` begins with, a quote before it or a capital in it
        /// aside.
        private static func key(beginning line: String) -> String? {
            let word = line.lowercased().drop { !$0.isLetter }
                .prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") }
            return SettingSpec.isKey(String(word)) ? String(word) : nil
        }

        /// Where the comment after a value begins: the first `#` that is not
        /// within quotes.
        private static func comment(in text: Substring) -> Substring.Index? {
            var quoted = false
            var escaped = false
            for index in text.indices {
                let character = text[index]
                if escaped {
                    escaped = false
                } else if quoted, character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    quoted.toggle()
                } else if character == "#", !quoted {
                    return index
                }
            }
            return nil
        }
    }
}
