import Foundation

/// A field a task type declares in its own file (task 425,
/// `docs/records/2026-12-22-type-fields-design.md`): a `###` section under
/// the type's `#` heading, `### Name {field: <key>, <kind>[, important][, owner]}`,
/// its options lines `- <key>: <name>` and the rest of its lines the hint.
/// A task keeps the field's value in its header, `field.<key>: <value>`.
struct TrackerTypeField: Equatable, Sendable {
    /// What a value of the field is: a day, one of the options, some of
    /// them, or a short line of text.
    enum Kind: String, CaseIterable, Sendable {
        case date, choice, choices, text
    }

    /// An option of a `choice` or `choices` field: the key a header keeps
    /// and the name shown, the key when it has none of its own.
    struct Option: Equatable, Sendable {
        let key: String
        let name: String
    }

    /// How a number of a `text` value opens (task 492), a line
    /// `- TT-{n}: https://…/TT-{n}`: `{n}` of [pattern] is its digits, the
    /// rest its letters, and they take the place of each `{n}` of [address],
    /// a page of the web. The window finds them in a value.
    struct Link: Equatable, Sendable {
        let pattern: String
        let address: String
    }

    let key: String
    /// The section's heading, the key when it has none.
    let name: String
    let kind: Kind
    /// The options of a `choice` or `choices` field in the order written;
    /// none for the others.
    let options: [Option]
    /// Whether the value stands on the task's tab and in its row (task 599).
    let important: Bool
    /// Whether the owner alone sets it.
    let owner: Bool
    /// The section's lines that are no option, joined.
    let hint: String
    /// The line of the section's heading.
    let line: Int
    /// The links of a `text` field, in the order written; none for the
    /// others.
    var links: [Link] = []

    /// The most options a field has.
    static let mostOptions = 40

    /// The most links a field has.
    static let mostLinks = 10

    /// What a field's section reads as: a field, or `drop`, a field of the
    /// base taken away.
    enum Parsed: Equatable, Sendable {
        case field(TrackerTypeField)
        case drop(TrackerTypeFieldDrop)
    }

    /// Whether [key] is a field's or an option's key by the rule
    /// `^[a-z0-9][a-z0-9-]{0,39}$`, a stage key's.
    static func isValidKey(_ key: String) -> Bool { TrackerWorkflow.isValidID(key) }

    private static let keyRule =
        "1 to \(TrackerWorkflow.longestID) characters of a-z, 0-9 and -, starting with a letter or a digit"

    /// The field of a field's section [chunk] (`TrackerWorkflowChunk.field`),
    /// or its `drop`; nil when the section declares none, which it has
    /// already warned of. A tag it does not know warns and does nothing.
    static func parse(_ chunk: TrackerWorkflowChunk, warn: TrackerWorkflowReading.Warn) -> Parsed? {
        guard let opened = chunk.typed, let heading = chunk.lines.first else { return nil }
        let line = opened.line
        let skipped = "the field is skipped."

        guard let word = opened.tags.first(where: { $0.key == TrackerWorkflowReading.fieldTag })?.value,
            !word.isEmpty
        else {
            warn(line, "A field needs a key: {field: <key>, …}; " + skipped)
            return nil
        }
        guard isValidKey(word) else {
            warn(line, "\"\(word)\" is not a field key: \(keyRule); " + skipped)
            return nil
        }
        let key = word

        var kinds: [Kind] = []
        var important = false
        var owner = false
        var drop = false
        var keyed = false
        var unknown: [String] = []
        for tag in opened.tags {
            if tag.key == TrackerWorkflowReading.fieldTag, !keyed {
                keyed = true
                continue
            }
            let known = Kind(rawValue: tag.key) != nil || ["important", "owner", "drop"].contains(tag.key)
            guard known else {
                unknown.append(tag.key)
                continue
            }
            if tag.value != nil {
                warn(line, "The \(tag.key) tag takes no value; it is read as \(tag.key).")
            }
            switch tag.key {
            case "important": important = true
            case "owner": owner = true
            case "drop": drop = true
            default:
                if let kind = Kind(rawValue: tag.key), !kinds.contains(kind) { kinds.append(kind) }
            }
        }

        if drop {
            for tag in opened.tags where tag.key != TrackerWorkflowReading.fieldTag && tag.key != "drop" {
                warn(line, "The tag \"\(tag.key)\" is ignored beside drop.")
            }
            return .drop(TrackerTypeFieldDrop(key: key, line: line))
        }
        for tag in unknown {
            warn(line, "Unknown tag \"\(tag)\" is ignored.")
        }
        guard let kind = kinds.first else {
            warn(line, "A field needs one kind: date, choice, choices or text; " + skipped)
            return nil
        }
        guard kinds.count == 1 else {
            let named = kinds.map(\.rawValue)
            warn(
                line,
                "A field takes one kind, not \(named.dropLast().joined(separator: ", ")) and \(named.last!); "
                    + skipped)
            return nil
        }

        let title = TrackerWorkflowScan.titleAndTags(heading.dropFirst(3)).title
        // A `<!--` a written file escapes counts as shown, as a stage's.
        let shown = title.replacingOccurrences(of: "<!\\--", with: "<!--")
        guard shown.count <= TrackerWorkflow.longestName else {
            warn(line, "A field name is longer than \(TrackerWorkflow.longestName) characters; " + skipped)
            return nil
        }

        let listed = kind == .choice || kind == .choices
        var options: [Option] = []
        var hint: [String] = []
        var links: [Link] = []
        var overflowed = false
        for (offset, text) in chunk.lines.dropFirst().enumerated() {
            let at = line + 1 + offset
            if kind == .text, let read = link(text) {
                switch read {
                case .failure(let why):
                    warn(at, why.message + "; the line is read as the hint.")
                    hint.append(text)
                case .success(let link) where links.contains(where: { $0.pattern == link.pattern }):
                    warn(at, "The link \(link.pattern) is given twice; the second is skipped.")
                case .success where links.count == mostLinks:
                    if !overflowed { warn(at, "A field takes at most \(mostLinks) links; the rest are skipped.") }
                    overflowed = true
                case .success(let link): links.append(link)
                }
                continue
            }
            guard listed, text.hasPrefix("- ") else {
                hint.append(text)
                continue
            }
            let item = text.dropFirst(2).trimmingCharacters(in: .whitespaces)
            var optionKey = item
            var optionName = ""
            if let colon = item.firstIndex(of: ":") {
                optionKey = item[..<colon].trimmingCharacters(in: .whitespaces)
                optionName = item[item.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            guard isValidKey(optionKey) else {
                warn(at, "\"\(optionKey)\" is not an option key: \(keyRule); the line is read as the hint.")
                hint.append(text)
                continue
            }
            if options.contains(where: { $0.key == optionKey }) {
                warn(at, "The option \(optionKey) is given twice; the second is skipped.")
                continue
            }
            let name = optionName.isEmpty ? optionKey : optionName
            if name.replacingOccurrences(of: "<!\\--", with: "<!--").count > TrackerWorkflow.longestName {
                warn(
                    at,
                    "An option name is longer than \(TrackerWorkflow.longestName) characters; the option is skipped.")
                continue
            }
            if options.count == mostOptions {
                if !overflowed {
                    warn(at, "A field takes at most \(mostOptions) options; the rest are skipped.")
                    overflowed = true
                }
                continue
            }
            options.append(Option(key: optionKey, name: name))
        }
        if listed, options.isEmpty {
            warn(line, "A \(kind.rawValue) field needs an option, a line \"- <key>: <name>\"; " + skipped)
            return nil
        }
        return .field(
            TrackerTypeField(
                key: key, name: title.isEmpty ? key : title, kind: kind, options: options, important: important,
                owner: owner, hint: TrackerWorkflowScan.joined(hint), line: line, links: links))
    }

    /// Why a line of a link is none.
    private struct BadLink: Error {
        let message: String
    }

    /// The link of [text], a line `- <pattern>: <address>` with an address
    /// of the web, or why it is none; nil for a line that declares none: any
    /// other, and one with no `{n}` at all, which a file of before task 492
    /// may have as its hint.
    private static func link(_ text: String) -> Result<Link, BadLink>? {
        guard text.hasPrefix("- "), let colon = text.range(of: ": ") else { return nil }
        let pattern = text[..<colon.lowerBound].dropFirst(2).trimmingCharacters(in: .whitespaces)
        let address = text[colon.upperBound...].trimmingCharacters(in: .whitespaces)
        let lowered = address.lowercased()
        guard lowered.hasPrefix("http://") || lowered.hasPrefix("https://") else { return nil }
        let numbers = pattern.components(separatedBy: "{n}").count - 1
        guard numbers > 0 || address.contains("{n}") else { return nil }
        guard numbers == 1, !pattern.contains(where: \.isWhitespace) else {
            return .failure(BadLink(message: "The link \"\(pattern)\" needs one {n} and no spaces before its colon"))
        }
        guard address.contains("{n}") else {
            return .failure(BadLink(message: "The address of the link \(pattern) has no {n}"))
        }
        guard !address.contains(where: \.isWhitespace),
            let host = URLComponents(string: address.replacingOccurrences(of: "{n}", with: "1"))?.host, !host.isEmpty
        else { return .failure(BadLink(message: "The address of the link \(pattern) is no address of the web")) }
        return .success(Link(pattern: pattern, address: address))
    }

    /// The fields the sections of [chunks] declare, in the order written,
    /// and those they drop, each key once: the lines under the `#` heading of
    /// a type's file, and of the epic cycle of a workflow (task 492).
    static func declared(
        in chunks: [TrackerWorkflowChunk], warn: TrackerWorkflowReading.Warn
    ) -> (own: [TrackerTypeField], drops: [TrackerTypeFieldDrop]) {
        var own: [TrackerTypeField] = []
        var drops: [TrackerTypeFieldDrop] = []
        var keys: Set<String> = []
        func first(_ key: String, _ line: Int) -> Bool {
            if keys.insert(key).inserted { return true }
            warn(line, "The field \(key) is declared twice in the file; the second is skipped.")
            return false
        }
        for chunk in chunks where chunk.field {
            switch parse(chunk, warn: warn) {
            case .field(let field)?: if first(field.key, field.line) { own.append(field) }
            case .drop(let drop)?: if first(drop.key, drop.line) { drops.append(drop) }
            case nil: break
            }
        }
        return (own, drops)
    }
}

extension TrackerTypeField {
    /// The most fields a type has.
    static let mostFields = 20

    /// The fields of a type whose file declares [own] and takes [drops]
    /// away over [base], its base's fields as built (task 425): the base's
    /// in their order, a field of a key the base has in its place whole,
    /// a new one after them. A drop of a key the base has not, a full
    /// file's every drop among them, warns at its line.
    static func composed(
        base: [TrackerTypeField], own: [TrackerTypeField], drops: [TrackerTypeFieldDrop],
        warn: TrackerWorkflowReading.Warn
    ) -> [TrackerTypeField] {
        var fields = base
        for drop in drops {
            guard let index = fields.firstIndex(where: { $0.key == drop.key }) else {
                warn(drop.line, "The base has no field \(drop.key) to drop; nothing is dropped.")
                continue
            }
            fields.remove(at: index)
        }
        for field in own {
            if let index = fields.firstIndex(where: { $0.key == field.key }) {
                fields[index] = field
            } else {
                fields.append(field)
            }
        }
        return fields
    }

    /// The first `mostFields` of [fields], a type's limit (task 425).
    /// [warn] names each field cut, [owner] whose they are. Any of them may
    /// be important: «сколько человек выбрал, столько пусть и видит» (the
    /// owner, task 599).
    static func limited(
        _ fields: [TrackerTypeField], of owner: String = "A type", warn: (_ field: TrackerTypeField, _ message: String) -> Void
    ) -> [TrackerTypeField] {
        for field in fields.dropFirst(mostFields) {
            warn(field, "\(owner) has at most \(mostFields) fields; the field \(field.key) is skipped.")
        }
        return Array(fields.prefix(mostFields))
    }
}

/// `### {field: <key>, drop}` of a type's file: the field of the base of the
/// key taken away (task 425).
struct TrackerTypeFieldDrop: Equatable, Sendable {
    let key: String
    let line: Int
}

/// Why a value is no good for its field (task 425): the code the window and
/// a session's `field_problems` name it by, `protocol/fixtures/tracker-type-fields.json`.
enum TrackerFieldProblem: String, Error, Equatable, Sendable {
    case notADate = "not_a_date"
    case notAnOption = "not_an_option"
    case notAList = "not_a_list"
    case notAString = "not_a_string"
    case repeated
    case tooLong = "too_long"
    case notOneLine = "not_one_line"

    /// The words of a refusal and of `field_problems`.
    var message: String {
        switch self {
        case .notADate: "not a day of the calendar written YYYY-MM-DD"
        case .notAnOption: "not one of the field's options"
        case .notAList: "not a list of the field's option keys"
        case .notAString: "not a string"
        case .repeated: "an option given twice"
        case .tooLong: "longer than \(TrackerTypeField.longestText) characters"
        case .notOneLine: "not one line"
        }
    }
}

/// A field's value as a header has it, read for show: the value, a list of
/// option keys for `choices` and a string for the others, or what is wrong
/// with it, the value as written beside.
enum TrackerFieldReading: Equatable, Sendable {
    case value(JSONValue)
    case problem(raw: String, TrackerFieldProblem)
}

extension TrackerTypeField {
    /// The header's key of a field is this and the field's key.
    static let headerPrefix = "field."

    /// The most characters of a `text` value.
    static let longestText = 200

    /// [value], as the window or a session gives it, as a header stores it,
    /// or why it cannot: `null`, `""` and `[]` take the value away (nil). A
    /// day is `YYYY-MM-DD`, a day of the calendar; a choice is a key of an
    /// option in any case, stored as declared; choices a list of such keys,
    /// each once, stored in the order of the options, joined by `, `; a text
    /// one line with no control characters, composed (NFC), its ends
    /// trimmed, at most `longestText` characters: a longer one is refused,
    /// not cut.
    func normalized(_ value: JSONValue) -> Result<String?, TrackerFieldProblem> {
        switch value {
        case .null: return .success(nil)
        case .string(let text) where text.isEmpty: return .success(nil)
        case .array(let items) where items.isEmpty: return .success(nil)
        default: break
        }
        switch kind {
        case .date:
            guard case .string(let text) = value else { return .failure(.notAString) }
            let day = text.trimmingCharacters(in: .whitespaces)
            if day.isEmpty { return .success(nil) }
            return Self.isDay(day) ? .success(day) : .failure(.notADate)
        case .choice:
            guard case .string(let text) = value else { return .failure(.notAString) }
            let word = text.trimmingCharacters(in: .whitespaces)
            if word.isEmpty { return .success(nil) }
            guard let option = option(word) else { return .failure(.notAnOption) }
            return .success(option.key)
        case .choices:
            guard case .array(let items) = value else { return .failure(.notAList) }
            var chosen: Set<String> = []
            for item in items {
                guard case .string(let text) = item else { return .failure(.notAList) }
                guard let option = option(text.trimmingCharacters(in: .whitespaces)) else {
                    return .failure(.notAnOption)
                }
                guard chosen.insert(option.key).inserted else { return .failure(.repeated) }
            }
            return .success(options.filter { chosen.contains($0.key) }.map(\.key).joined(separator: ", "))
        case .text:
            guard case .string(let text) = value else { return .failure(.notAString) }
            if text.unicodeScalars.contains(where: Self.breaksTheLine) { return .failure(.notOneLine) }
            let line = text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return .success(nil) }
            return line.count <= Self.longestText ? .success(line) : .failure(.tooLong)
        }
    }

    /// [raw], a value as a header has it (`TrackerDocument.fields`), read as
    /// `normalized` reads a value given: a `choices` value is its keys split
    /// at commas. An empty one is no value, `null`.
    func reading(_ raw: String) -> TrackerFieldReading {
        if raw.trimmingCharacters(in: .whitespaces).isEmpty { return .value(.null) }
        let given: JSONValue =
            kind == .choices
            ? .array(raw.split(separator: ",", omittingEmptySubsequences: false).map { .string(String($0)) })
            : .string(raw)
        switch normalized(given) {
        case .success(let stored?):
            guard kind == .choices else { return .value(.string(stored)) }
            return .value(.array(stored.components(separatedBy: ", ").map(JSONValue.string)))
        case .success(nil): return .value(.null)
        case .failure(let problem): return .problem(raw: raw, problem)
        }
    }

    /// [text], a value of the field, with each address one of its links makes
    /// said by that link's pattern (task 638), as the window shows it
    /// (`trackerFieldNumbered`): `https://…/merge_requests/2522` is `!2522`.
    /// A longer address, as of a comment there, stays whole.
    func numbered(_ text: String) -> String {
        guard !links.isEmpty, text.contains("://") else { return text }
        let quoted = NSRegularExpression.escapedPattern(for:)
        let marks = #"[,;.:!?>»“”"')\]}]"#
        let numbers = links.map { link in
            link.pattern.components(separatedBy: "{n}").map(quoted).joined(separator: "[0-9]+")
        }
        // Where an address ends: before a space or the end, or before a comma
        // or a `;` another link begins right after.
        let number = "(?:\(numbers.joined(separator: "|")))(?=\\s|\(marks)|\\z)"
        let end = "(?=\(marks)*(?:\\s|\\z|(?<=[,;])(?:(?i:https?)://\\S|\(number))))"
        return links.reduce(text) { text, link in
            var parts = link.address.components(separatedBy: "{n}").map(quoted)
            let first = parts.removeFirst()
            let address = first + "([0-9]+)" + parts.joined(separator: "(?:\\1)")
            guard
                let found = try? NSRegularExpression(
                    pattern: #"(?<![^\s,;(\[{<«„“"'])"# + address + end)
            else { return text }
            return found.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text),
                withTemplate: link.pattern.components(separatedBy: "{n}")
                    .map(NSRegularExpression.escapedTemplate(for:)).joined(separator: "$1"))
        }
    }

    /// The option of [word], whatever its case.
    private func option(_ word: String) -> Option? {
        let key = word.lowercased()
        return options.first { $0.key == key }
    }

    /// A control character or a line or paragraph separator: none stands in
    /// a line of text.
    private static func breaksTheLine(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }

    /// Whether [text] is `YYYY-MM-DD` of a day of the Gregorian calendar,
    /// with no zone: `2026-02-30` is not.
    static func isDay(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count == 10, scalars[4] == "-", scalars[7] == "-" else { return false }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for scalar in scalars[range] {
                guard ("0"..."9").contains(scalar) else { return nil }
                value = value * 10 + Int(scalar.value - 48)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
            (1...12).contains(month)
        else { return false }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        return (1...days).contains(day)
    }
}
