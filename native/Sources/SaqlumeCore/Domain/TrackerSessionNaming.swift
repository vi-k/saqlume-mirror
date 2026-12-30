import Foundation

/// How a project names its sessions (task 496): a heading of its own
/// `.saqlume/tracker/workflow.md`, `# Sessions {name: tez, field: tickets mr}` (or
/// `# Сессии`). `name` is the project's short name, which stands for its
/// folder's; `fields` the keys of the task fields a task's session goes by,
/// the first that is filled. The design is
/// `docs/records/2026-12-25-session-names-design.md`.
struct TrackerSessionNaming: Equatable, Sendable {
    /// Nil without a `name` that does.
    let name: String?
    /// Each once, in the order of preference; empty without a `field`.
    let fields: [String]
    /// The line of the heading.
    let line: Int

    /// The most characters of a short name, as a person counts them.
    static let longestName = 20
    /// The most fields a heading names.
    static let mostFields = 5

    /// The tag a heading of another name says it by, as `{task}` does a cycle.
    private static let tag = "sessions"
    private static let names: Set<String> = ["sessions", "сессии"]

    /// Whether [heading], a `#` one, is this one: by the tag, or by the name
    /// when no tag of a cycle says otherwise (`# Сессии {task}` is a cycle).
    static func isHeading(_ heading: TrackerWorkflowHeading) -> Bool {
        if heading.tags.contains(where: { TrackerCycleKind(rawValue: $0.key) != nil }) { return false }
        return names.contains(heading.name.lowercased()) || heading.tags.contains { $0.key == tag }
    }

    /// What [heading] says; a part that does not do warns and is left out
    /// alone. Its text and its `##` are nobody's to read.
    static func read(_ heading: TrackerWorkflowHeading, warn: TrackerWorkflowReading.Warn) -> TrackerSessionNaming {
        var name: String?
        var fields: [String] = []
        for tag in heading.tags {
            switch tag.key {
            case Self.tag: break
            case "name":
                let word = tag.value ?? ""
                if isShortName(word) {
                    name = word
                } else {
                    warn(
                        heading.line,
                        "\"\(word)\" is not a short name: a letter first, then letters, digits, _ and -, "
                            + "at most \(longestName) characters; ignored.")
                }
            case "field":
                let words = (tag.value ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
                if words.isEmpty { warn(heading.line, "The field tag names no field.") }
                for word in words {
                    if !TrackerTypeField.isValidKey(word) {
                        warn(heading.line, "\"\(word)\" is not a field key; ignored.")
                    } else if fields.contains(word) {
                        warn(heading.line, "The field \"\(word)\" is named twice; the second is ignored.")
                    } else if fields.count == mostFields {
                        warn(heading.line, "More than \(mostFields) fields; \"\(word)\" is ignored.")
                    } else {
                        fields.append(word)
                    }
                }
            default:
                warn(heading.line, "Unknown tag \"\(tag.key)\" is ignored.")
            }
        }
        return TrackerSessionNaming(name: name, fields: fields, line: heading.line)
    }

    static let describedTwice = "The names of the sessions are described twice; the second heading is ignored."

    /// Whether [word] does as a short name (the owner's rule, task 533): a
    /// letter of any language first, then letters, digits, `_` and `-`. The
    /// marks some scripts write a letter with (a vowel of Hindi, the breve
    /// of a `й` typed as two) follow a letter; nothing unseen does. The
    /// window tells the same by `trackerShortNameFits`; both are held to
    /// `protocol/fixtures/tracker-short-names.json`.
    static func isShortName(_ word: String) -> Bool {
        guard let first = word.unicodeScalars.first, isLetter(first), word.count <= longestName else { return false }
        return word.unicodeScalars.allSatisfy { scalar in
            guard !scalar.properties.isDefaultIgnorableCodePoint else { return false }
            switch scalar {
            case "0"..."9", "_", "-": return true
            default: return isLetter(scalar) || isMark(scalar)
            }
        }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    private static func isOneLine(_ text: String) -> Bool {
        !text.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: true
            default: false
            }
        }
    }

    /// This one without the fields no type of the project has, or that are
    /// no text in one: [kinds] are the kinds a key has among the types that
    /// apply. Each left out warns.
    func checked(
        kinds: (String) -> [TrackerTypeField.Kind], warn: TrackerWorkflowReading.Warn
    ) -> TrackerSessionNaming {
        let kept = fields.filter { key in
            let found = kinds(key)
            if found.isEmpty {
                warn(line, "No task type has the field \"\(key)\"; no session is named by it.")
            } else if found.contains(where: { $0 != .text }) {
                warn(line, "The field \"\(key)\" is not text in every type; no session is named by it.")
            } else {
                return true
            }
            return false
        }
        return TrackerSessionNaming(name: name, fields: kept, line: line)
    }

    /// The heading as a file writes it, nil with nothing to say.
    func markdown(_ language: AppLanguage.Resolved) -> String? {
        var tags: [String] = []
        if let name { tags.append("name: \(name)") }
        if !fields.isEmpty { tags.append("field: " + fields.joined(separator: " ")) }
        guard !tags.isEmpty else { return nil }
        return "# " + (language == .ru ? "Сессии" : "Sessions") + " {" + tags.joined(separator: ", ") + "}"
    }

    // MARK: - A field's value as a name

    /// The most characters of a part a session is named by.
    static let longestPart = 60

    /// The parts of [value], a text field's, that do as a session's name:
    /// between its commas, a run of blanks one space, at most `longestPart`
    /// characters on one line, not beginning with `-`, which a command line
    /// takes for an option.
    static func parts(of value: String) -> [String] {
        value.split(separator: ",").compactMap { piece in
            let part = piece.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !part.isEmpty, part.count <= longestPart, !part.hasPrefix("-"), isOneLine(part) else { return nil }
            return part
        }
    }
}
