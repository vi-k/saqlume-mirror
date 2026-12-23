import Foundation

/// The sign of a task type (task 424,
/// `docs/records/2026-12-19-types-in-own-files-design.md`, «Знак и цвет»):
/// a sign of the set by its name, or an icon of the type's own, a file
/// beside the type's file by its name alone.
enum TrackerTypeSign: Equatable, Sendable {
    case set(String)
    case file(String)
}

/// The signs a type's file may name, a table of their own: a sign renamed in
/// the window's code does not break the files that name it. The key is the
/// word of the file, the value the same word the window matches to its
/// `AgentSign`. A new sign comes with a new version of saqlume.
enum TrackerTypeSigns {
    static let names = [
        "sparkles", "bug", "debt", "comment", "pencil", "magnifier", "chart", "code", "checklist",
        "globe", "phone", "person", "gauge", "chip", "tree", "branch", "link", "tag", "pin", "eye",
        "memory", "clock", "sliders",
    ]

    static let table: [String: String] = Dictionary(uniqueKeysWithValues: names.map { ($0, $0) })

    /// The sign of a type that names none, or none it may: a solid circle of
    /// the type's colour, and so not of the set.
    static let fallback = "swatch"

    /// The most characters of an icon's name before its extension.
    static let longestIconStem = 64

    /// Whether [word] is an icon's name by the rule
    /// `^[a-z0-9][a-z0-9._-]{0,63}\.(svg|png)$`: a name alone, no folder,
    /// so the icon cannot leave the folder of the file that names it.
    static func isIconName(_ word: String) -> Bool {
        let scalars = Array(word.unicodeScalars)
        guard word.hasSuffix(".svg") || word.hasSuffix(".png") else { return false }
        let stem = scalars.dropLast(4)
        guard let first = stem.first, stem.count <= longestIconStem else { return false }
        func letterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
        }
        return letterOrDigit(first)
            && stem.dropFirst().allSatisfy { letterOrDigit($0) || $0 == "." || $0 == "_" || $0 == "-" }
    }
}

/// The colours a type may take: the hues of the palette of sections, made
/// for both themes (task 101).
enum TrackerTypeColours {
    static let names = [
        "grey", "red", "orange", "yellow", "lime", "green", "teal", "sky", "blue", "indigo", "violet",
        "magenta", "pink",
    ]

    /// The colour of a type that names none, or none of the palette.
    static let fallback = "grey"
}

/// What a type's `#` heading says: its name and the tags of its look. A
/// value left nil is the type's below it, or the default, as the build of
/// the project's types says (step 4a of
/// `docs/records/2026-12-21-types-in-own-files-plan.md`). `line` is the
/// heading's, 1 without one. `signInvalid` and `colourInvalid` tell a tag
/// that names nothing it may, which the parse warns of, from no tag: an
/// addition without the tag takes the look of the type it lies over, one
/// with a wrong tag the default sign and grey.
struct TrackerTypeHeader: Equatable, Sendable {
    let name: String?
    let sign: TrackerTypeSign?
    let colour: String?
    let line: Int
    let signInvalid: Bool
    let colourInvalid: Bool

    init(
        name: String?, sign: TrackerTypeSign?, colour: String?, line: Int, signInvalid: Bool = false,
        colourInvalid: Bool = false
    ) {
        self.name = name
        self.sign = sign
        self.colour = colour
        self.line = line
        self.signInvalid = signInvalid
        self.colourInvalid = colourInvalid
    }
}

extension TrackerTypeHeader {
    /// The sign and colour of the task heading of a workflow file
    /// [heading], the feature's of its level when that file is the
    /// feature's (task 424): nil when it names neither. A tag that names
    /// nothing it may warns, as a type's heading's does.
    static func look(of heading: TrackerWorkflowHeading, warn: TrackerWorkflowReading.Warn) -> TrackerTypeHeader? {
        var sign: TrackerTypeSign?
        var colour: String?
        var signInvalid = false
        var colourInvalid = false
        var named = false
        for tag in heading.tags {
            switch tag.key {
            case "sign":
                named = true
                sign = TrackerTypeFile.sign(tag.value, line: heading.line, warn: warn)
                signInvalid = sign == nil
            case "colour":
                named = true
                colour = TrackerTypeFile.colour(tag.value, line: heading.line, warn: warn)
                colourInvalid = colour == nil
            default: continue
            }
        }
        guard named else { return nil }
        return TrackerTypeHeader(
            name: nil, sign: sign, colour: colour, line: heading.line, signInvalid: signInvalid,
            colourInvalid: colourInvalid)
    }

    /// This look laid over [base], as an addition's task heading over its
    /// base's: a tag it names, a wrong one too, stands; one it does not
    /// name is the base's.
    func over(_ base: TrackerTypeHeader?) -> TrackerTypeHeader {
        let keepsSign = sign == nil && !signInvalid
        let keepsColour = colour == nil && !colourInvalid
        return TrackerTypeHeader(
            name: name ?? base?.name, sign: keepsSign ? base?.sign : sign,
            colour: keepsColour ? base?.colour : colour, line: line,
            signInvalid: keepsSign ? base?.signInvalid ?? false : signInvalid,
            colourInvalid: keepsColour ? base?.colourInvalid ?? false : colourInvalid)
    }
}

/// What a type's file lies over: nothing (a full file), the same type below
/// it (`extends`), or another type of the project (`extends feature`).
enum TrackerTypeBase: Equatable, Sendable {
    case none
    case below
    case type(TrackerTypeKey)
}

/// A task type's own file, `types/<key>.md` (task 424): one `#` heading
/// with the type's name, sign and colour; the text before the first `##`,
/// the type's intro, and among it the type's fields, each a section
/// `### … {field: …}` (task 425); and under it the stages and events of
/// the type's cycle, read as the task cycle of `workflow.md` reads them.
/// A file marked `extends` is an addition, over the same type below it or,
/// by its key, over another type, and is read as an addition of the task
/// cycle reads.
///
/// The limits are a workflow file's: a full file at most 64 KiB, with 1 to
/// 20 stages and a gate last; an addition is held to them once composed.
struct TrackerTypeFile: Equatable, Sendable {
    let key: TrackerTypeKey
    let header: TrackerTypeHeader
    let intro: String
    /// The cycle, as the task cycle of a document with no other: its
    /// warnings the header's too. Its first thing is empty: the type's is
    /// `intro`.
    let document: TrackerWorkflowDocument
    let base: TrackerTypeBase
    /// The line of the mark `extends`, the first that is not empty; 1 for a
    /// file with no mark. A base that is missing or does not apply is a
    /// problem of this line (review of task 424, round 1, finding 9).
    var markLine: Int = 1
    /// The fields the file declares, in the order written, each key once
    /// (task 425); the build lays them over its base's.
    var fields: [TrackerTypeField] = []
    /// The fields of the base the file takes away, `{field: <key>, drop}`.
    var fieldDrops: [TrackerTypeFieldDrop] = []

    /// Parses the text of the file of [key], or names the first fatal
    /// problem and its line.
    static func parse(_ text: String, key: TrackerTypeKey) -> Result<TrackerTypeFile, TrackerWorkflowIssue> {
        guard text.utf8.count <= TrackerWorkflow.maximumBytes else {
            return .failure(
                TrackerWorkflowIssue(
                    line: 1, message: "The file is longer than \(TrackerWorkflow.maximumBytes) bytes."))
        }
        let scan = TrackerWorkflowScan(text)
        let openFence = scan.openFence.map { $0.line + 1 }
        func fail(_ line: Int, _ message: String) -> Result<TrackerTypeFile, TrackerWorkflowIssue> {
            .failure(TrackerWorkflowIssue(line: line, message: message).naming(openFenceAt: openFence))
        }

        let base: TrackerTypeBase
        switch scan.mark {
        case .extends(nil)?: base = .below
        case .extends(let other?)?: base = .type(other)
        default: base = .none
        }

        let tops = scan.headings.filter { $0.level == 1 }
        if tops.count > 1 {
            return fail(tops[1].line, "A type's file has one # heading, its name; this is another.")
        }
        let title = tops.first
        if let title, let early = scan.headings.first(where: { $0.level == 2 && $0.line < title.line }) {
            return fail(early.line, "A stage stands before the type's # heading.")
        }

        var warnings: [TrackerWorkflowIssue] = []
        func warn(_ line: Int, _ message: String) {
            warnings.append(TrackerWorkflowIssue(line: line, message: message))
        }
        let header: TrackerTypeHeader
        var fields: [TrackerTypeField] = []
        var fieldDrops: [TrackerTypeFieldDrop] = []
        // The lines of the intro under the heading: all but the fields'.
        var introLines: [String] = []
        if let title {
            // A `<!--` a written file escapes counts as shown, as a stage's.
            let shown = title.name.replacingOccurrences(of: "<!\\--", with: "<!--")
            if shown.count > TrackerWorkflow.longestName {
                return fail(title.line, "A type name is longer than \(TrackerWorkflow.longestName) characters.")
            }
            var sign: TrackerTypeSign?
            var colour: String?
            var signInvalid = false
            var colourInvalid = false
            for tag in title.tags {
                switch tag.key {
                case "sign":
                    sign = Self.sign(tag.value, line: title.line, warn: warn)
                    signInvalid = sign == nil
                case "colour":
                    colour = Self.colour(tag.value, line: title.line, warn: warn)
                    colourInvalid = colour == nil
                default: warn(title.line, "Unknown tag \"\(tag.key)\" is ignored.")
                }
            }
            header = TrackerTypeHeader(
                name: title.name.isEmpty ? nil : title.name, sign: sign, colour: colour, line: title.line,
                signInvalid: signInvalid, colourInvalid: colourInvalid)
            // The intro's type sections are no stage's: they stay in it. Its
            // fields' sections are the type's fields, and no part of it.
            var keys: Set<String> = []
            for chunk in title.chunks {
                if chunk.field {
                    switch TrackerTypeField.parse(chunk, warn: warn) {
                    case .field(let field)?:
                        guard keys.insert(field.key).inserted else {
                            warn(field.line, Self.declaredTwice(field.key))
                            continue
                        }
                        fields.append(field)
                    case .drop(let drop)?:
                        guard keys.insert(drop.key).inserted else {
                            warn(drop.line, Self.declaredTwice(drop.key))
                            continue
                        }
                        fieldDrops.append(drop)
                    case nil: break
                    }
                    continue
                }
                if let opened = chunk.typed {
                    warnings.append(TrackerWorkflowReading.strayTypeSection(line: opened.line))
                }
                introLines += chunk.lines
            }
        } else {
            header = TrackerTypeHeader(name: nil, sign: nil, colour: nil, line: 1)
        }
        // Without a name of its own, a type over another would look like
        // that other.
        if case .type = base, header.name == nil {
            return fail(header.line, "A type over another one needs a # heading with its name.")
        }
        let intro = TrackerWorkflowScan.joined(scan.preamble + introLines)

        // The stages are read as the task cycle's: the type's heading stands
        // for the task's, and the intro is no first thing of the cycle.
        let task = TrackerWorkflowHeading(level: 1, line: header.line, name: "Task", tags: [])
        let cycle = TrackerWorkflowScan(scan, preamble: [], headings: [task] + scan.headings.filter { $0.level == 2 })
        let document: Result<TrackerWorkflowDocument, TrackerWorkflowIssue>
        switch base {
        case .none:
            document = TrackerWorkflow.parseTypeCycle(text, scan: cycle).map { .full($0.warning(warnings)) }
        case .below, .type:
            document = TrackerWorkflowOverlay.parse(text, scan: cycle).map { .overlay($0.warning(warnings)) }
        }
        // The mark stands on the first line that is not empty, a byte order
        // mark aside, as the scan reads it.
        var markLine = 1
        if base != .none {
            let unmarked = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
            let lines = unmarked.replacingOccurrences(of: "\r\n", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: false)
            if let index = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                markLine = index + 1
            }
        }
        return document.map {
            TrackerTypeFile(
                key: key, header: header, intro: intro, document: $0, base: base, markLine: markLine,
                fields: fields, fieldDrops: fieldDrops)
        }
    }

    private static func declaredTwice(_ key: String) -> String {
        "The field \(key) is declared twice in the file; the second is skipped."
    }

    /// The sign a `sign` tag names: with the extension `.svg` or `.png` an
    /// icon by the rule of its name, else a sign of the set in any case. A
    /// value of neither warns and is nil: the default sign is drawn. The
    /// task heading of a workflow file reads its tag so too (task 424).
    static func sign(_ value: String?, line: Int, warn: TrackerWorkflowReading.Warn) -> TrackerTypeSign? {
        let word = (value ?? "").trimmingCharacters(in: .whitespaces)
        if word.isEmpty {
            warn(line, "The sign tag names no sign; the default sign is drawn.")
            return nil
        }
        let lowered = word.lowercased()
        if lowered.hasSuffix(".svg") || lowered.hasSuffix(".png") {
            guard TrackerTypeSigns.isIconName(word) else {
                warn(
                    line,
                    "The icon \"\(word)\" must be a file name of a-z, 0-9, ., _ and -, ending in .svg or .png; the default sign is drawn."
                )
                return nil
            }
            return .file(word)
        }
        guard let name = TrackerTypeSigns.table[lowered] else {
            warn(line, "\"\(word)\" is not a sign of the set; the default sign is drawn.")
            return nil
        }
        return .set(name)
    }

    /// The colour a `colour` tag names, in any case; one not of the palette
    /// warns and is nil: the type is grey.
    static func colour(_ value: String?, line: Int, warn: TrackerWorkflowReading.Warn) -> String? {
        let word = (value ?? "").trimmingCharacters(in: .whitespaces)
        if word.isEmpty {
            warn(line, "The colour tag names no colour; the type is grey.")
            return nil
        }
        guard let colour = TrackerTypeColours.names.first(where: { $0 == word.lowercased() }) else {
            warn(line, "\"\(word)\" is not a colour of the palette; the type is grey.")
            return nil
        }
        return colour
    }
}
