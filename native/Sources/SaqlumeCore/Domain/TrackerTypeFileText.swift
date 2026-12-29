import Foundation

/// The texts the window's «New type…» and «Sign and colour…» write (task
/// 424, step 8 of `docs/records/2026-12-21-types-in-own-files-plan.md`;
/// «Как заводится новый тип» of
/// `docs/records/2026-12-19-types-in-own-files-design.md`): the file of a
/// new type, and the changes of a `#` heading's tags that leave the rest of
/// a file as it is, its line endings and byte order mark included.
enum TrackerTypeFileText {
    /// Why [name] is no type's name, nil when it is one: one line of at most
    /// `TrackerWorkflow.longestName` characters, with no braces, which would
    /// read as tags, nor a comment's marks.
    static func nameProblem(_ name: String) -> String? {
        if name.isEmpty { return "A type's name is empty." }
        if name.count > TrackerWorkflow.longestName {
            return "A type's name is longer than \(TrackerWorkflow.longestName) characters."
        }
        if name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return "A type's name is one line."
        }
        if name.contains("{") || name.contains("}") || name.contains("<!--") || name.contains("-->") {
            return "A type's name has no braces and no <!-- or -->."
        }
        return nil
    }

    /// The file of a new type named [name]: from nothing, an intro and one
    /// stage, a gate, so that it applies at once; over [base], the mark
    /// `extends <base>` and the heading alone. The heading carries [sign]
    /// and [colour] when given. A comment at the top says what a heading's
    /// tags take and what the keys `design` and `build` mean.
    static func new(
        name: String, base: TrackerTypeKey?, sign: String?, colour: String?, language: AppLanguage.Resolved
    ) -> String {
        let tags = [sign.map { "sign: \($0)" }, colour.map { "colour: \($0)" }].compactMap { $0 }
        let heading = "# \(name)" + (tags.isEmpty ? "" : " {\(tags.joined(separator: ", "))}")
        let hint = hint(over: base != nil, language)
        if let base {
            return "<!-- saqlume-workflow: extends \(base) -->\n" + hint + "\n" + heading + "\n"
        }
        let intro: String
        let stage: String
        switch language {
        case .ru:
            intro = "Что это за задачи и что в них важно: сессия читает это после вступления workflow.md."
            stage = "## Готово {id: done, gate}\nЧем кончается задача этого типа. Владелец принимает её здесь."
        case .en:
            intro = "What these tasks are and what matters in them: a session reads this after the intro of workflow.md."
            stage = "## Done {id: done, gate}\nWhat a task of this type ends with. The owner accepts it here."
        }
        return hint + "\n" + heading + "\n" + intro + "\n\n" + stage + "\n"
    }

    /// The comment of a new type's file: the signs of the set, the
    /// colours, an icon of one's own, and the special keys of stages.
    private static func hint(over: Bool, _ language: AppLanguage.Resolved) -> String {
        let signs = TrackerTypeSigns.names.joined(separator: " ")
        let colours = TrackerTypeColours.names.joined(separator: " ")
        let lines: [String]
        switch language {
        case .ru:
            lines = [
                "<!--",
                "Файл типа задачи. Заголовок # — название типа, в фигурных скобках его знак и цвет.",
                "sign — знак из набора: \(signs).",
                "Или свой значок: файл SVG или PNG в этой же папке, sign: имя.svg. Он рисуется",
                "силуэтом в цвете типа; у PNG нужна прозрачность, фон SVG станет квадратом.",
                "colour — цвет: \(colours); без него — серый.",
                over
                    ? "Ниже можно менять этапы основы, как в дополнении workflow.md: drop, replace, after, before, текст к этапу."
                    : "Этапы — разделы ## Название {id: ключ}, как у # Задача в workflow.md; последний — ворота (gate).",
                "Ключ design — этап, чьё решение проходит ревью до ворот; build — этап, с которого ревью",
                "считает начало работы. Этапу без такого смысла дай другой ключ.",
                "Поля задачи — разделы ### под заголовком #, до этапов, например:",
                "### День выхода {field: day, date, important}",
                "Вид — date (день), choice (один из списка), choices (несколько из списка) или text",
                "(строка до 200 знаков). У choice и choices под заголовком строки вариантов - ключ: название;",
                "остальные строки — подсказка сессии. important — значение видно на вкладке и в ряду задачи,",
                "owner — правит только владелец.",
                "-->",
            ]
        case .en:
            lines = [
                "<!--",
                "A task type's file. The # heading is the type's name, its sign and colour in the braces.",
                "sign: a sign of the set: \(signs).",
                "Or an icon of your own: an SVG or PNG file in this folder, sign: name.svg. It is drawn",
                "as a silhouette in the type's colour; a PNG needs transparency, an SVG's background becomes a square.",
                "colour: \(colours); grey without it.",
                over
                    ? "Below, change the stages of the base as in an addition of workflow.md: drop, replace, after, before, text to a stage."
                    : "Stages are ## Name {id: key} sections, as under # Task in workflow.md; the last one is a gate.",
                "The key design is a stage whose decision is reviewed before its gate; build, the stage review",
                "counts the start of the work from. Give a stage without that meaning another key.",
                "A task's fields are ### sections under the # heading, before the stages, for example:",
                "### Release day {field: day, date, important}",
                "The kind is date (a day), choice (one of a list), choices (some of a list) or text (a line",
                "of up to 200 characters). Under a choice or choices heading, lines of options - key: name;",
                "the other lines are a hint to the session. important shows the value on the task's tab and in",
                "its row, owner lets the owner alone set it.",
                "-->",
            ]
        }
        return lines.joined(separator: "\n")
    }

    /// [text] of a type's file with the tags `sign` and `colour` of its `#`
    /// heading [sign] and [colour], a nil one taken away; the rest of the
    /// file as it is. A file with no `#` heading takes one named [name]
    /// after its mark, before its first stage. Nil when the heading's line
    /// holds a comment: it is not rewritten.
    static func settingLook(in text: String, name: String, sign: String?, colour: String?) -> String? {
        var file = Lines(text)
        let scan = TrackerWorkflowScan(text)
        let set: [(key: String, value: String?)] = [("sign", sign), ("colour", colour)]
        if let top = scan.headings.first(where: { $0.level == 1 }) {
            let index = top.line - 1
            guard scan.outside[index] == file.lines[index] else { return nil }
            file.lines[index] = retagged(file.lines[index], set)
            return file.text
        }
        let heading = retagged("# \(name)", set)
        // After the mark, the first line that is not empty; at the top
        // without one.
        var at = 0
        if scan.mark != nil, let mark = file.lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            at = mark + 1
        }
        var inserted = [heading]
        if at < file.lines.count, !file.lines[at].trimmingCharacters(in: .whitespaces).isEmpty { inserted.append("") }
        file.insert(inserted, at: at)
        return file.text
    }

    /// [text] of a workflow file with the tags `sign` and `colour` of its
    /// task heading, the feature's look when the file is the feature's,
    /// [sign] and [colour], a nil one taken away; its list and the rest of
    /// the file as they are. Nil when the file has no task heading or its
    /// line holds a comment: it is not rewritten.
    static func settingTaskLook(in text: String, sign: String?, colour: String?) -> String? {
        var file = Lines(text)
        let scan = TrackerWorkflowScan(text)
        guard
            let task = scan.headings.first(where: {
                $0.level == 1 && TrackerWorkflowReading.cycle($0, warn: { _, _ in })?.kind == .task
            })
        else { return nil }
        let index = task.line - 1
        guard scan.outside[index] == file.lines[index] else { return nil }
        file.lines[index] = retagged(file.lines[index], [("sign", sign), ("colour", colour)])
        return file.text
    }

    /// [text] of a workflow file with [key] in the `types` of its task
    /// heading, at its place (`placing`); a heading without the tag takes
    /// `types` of [list], the list that applies, and [key]. A file with no
    /// task heading takes one, named in [language], at its end. The rest of
    /// the file as it is; the text itself when [key] is in the list
    /// already. Nil when the heading's line holds a comment.
    static func addingType(
        _ key: TrackerTypeKey, to text: String, list: [TrackerTypeKey], language: AppLanguage.Resolved
    ) -> String? {
        settingTypes(in: text, list: list, language: language) { words in
            words.contains { $0.lowercased() == key.rawValue } ? nil : placing(key, in: words)
        }
    }

    /// [text] of a workflow file without [key] in the `types` of its task
    /// heading, however often and in whatever case it is named (task 534);
    /// a heading without the tag, and a file without the heading, take the
    /// list that applies, [list], without it, as in `addingType`. Nil when
    /// the heading's line holds a comment.
    static func removingType(
        _ key: TrackerTypeKey, from text: String, list: [TrackerTypeKey], language: AppLanguage.Resolved
    ) -> String? {
        settingTypes(in: text, list: list, language: language) { words in
            words.filter { $0.lowercased() != key.rawValue }
        }
    }

    /// [text] of a workflow file with [key] first in the `types` of its
    /// task heading, the default of new tasks (task 534); a heading without
    /// the tag, and a file without the heading, take [list] so, as in
    /// `addingType`. Nil when the heading's line holds a comment.
    static func puttingFirst(
        _ key: TrackerTypeKey, in text: String, list: [TrackerTypeKey], language: AppLanguage.Resolved
    ) -> String? {
        settingTypes(in: text, list: list, language: language) { words in
            [key.rawValue] + words.filter { $0.lowercased() != key.rawValue }
        }
    }

    /// [words] of a list of types with [key]: a standard one before the
    /// first that follows it in the standard order, so that a type back in
    /// the list is the default of new tasks where it was one (task 534);
    /// any other last.
    private static func placing(_ key: TrackerTypeKey, in words: [String]) -> [String] {
        let later = TrackerTypeKey.standard.drop { $0 != key }.dropFirst().map(\.rawValue)
        let index = words.firstIndex { later.contains($0.lowercased()) } ?? words.endIndex
        return Array(words[..<index]) + [key.rawValue] + Array(words[index...])
    }

    /// [text] with the words of `types` of its task heading as [change]
    /// makes them of those there, nil for as they are. The words are
    /// [list] where nothing names them.
    private static func settingTypes(
        in text: String, list: [TrackerTypeKey], language: AppLanguage.Resolved, _ change: ([String]) -> [String]?
    ) -> String? {
        var file = Lines(text)
        let scan = TrackerWorkflowScan(text)
        let task = scan.headings.first {
            $0.level == 1 && TrackerWorkflowReading.cycle($0, warn: { _, _ in })?.kind == .task
        }
        guard let task else {
            let words = list.map(\.rawValue)
            let keys = (change(words) ?? words).joined(separator: " ")
            let name = language == .ru ? "Задача" : "Task"
            var out = text
            if !out.isEmpty, !out.hasSuffix("\n") { out += "\n" }
            if !out.isEmpty { out += "\n" }
            return out + "# \(name) {types: \(keys)}\n"
        }
        let index = task.line - 1
        guard scan.outside[index] == file.lines[index] else { return nil }
        let value: String
        if let named = task.tags.first(where: { $0.key == "types" }) {
            // The empty words between two spaces stay, and the spaces with
            // them.
            let words = (named.value ?? "").trimmingCharacters(in: .whitespaces)
                .split(omittingEmptySubsequences: false, whereSeparator: \.isWhitespace).map(String.init)
                .drop { $0.isEmpty }.map { $0 }
            guard let changed = change(words), changed != words else { return text }
            value = changed.joined(separator: " ")
        } else {
            let words = list.map(\.rawValue)
            value = (change(words) ?? words).joined(separator: " ")
        }
        file.lines[index] = retagged(file.lines[index], [("types", value)])
        return file.text
    }

    /// A heading's [line] with each tag of [set] given its value, in its
    /// place when the heading has it, else after the others; a nil value
    /// takes the tag away. The other tags stay as written; a heading left
    /// with none loses its braces.
    static func retagged(_ line: String, _ set: [(key: String, value: String?)]) -> String {
        var head = line
        while head.last == " " || head.last == "\t" { head.removeLast() }
        var pieces: [String] = []
        if head.hasSuffix("}"), let open = head.lastIndex(of: "{") {
            let inside = head[head.index(after: open)..<head.index(before: head.endIndex)]
            pieces = inside.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            head = String(head[..<open])
            while head.last == " " || head.last == "\t" { head.removeLast() }
        }
        func key(_ piece: String) -> String {
            let name = piece.firstIndex(of: ":").map { piece[..<$0] } ?? piece[...]
            return name.trimmingCharacters(in: .whitespaces).lowercased()
        }
        var out: [String] = []
        var done: Set<String> = []
        for piece in pieces {
            let name = key(piece)
            guard let entry = set.first(where: { $0.key == name }) else {
                out.append(piece)
                continue
            }
            if !done.contains(name), let value = entry.value { out.append("\(name): \(value)") }
            done.insert(name)
        }
        for entry in set where !done.contains(entry.key) {
            if let value = entry.value { out.append("\(entry.key): \(value)") }
        }
        return out.isEmpty ? head : head + " {" + out.joined(separator: ", ") + "}"
    }

    /// A text by its lines as `TrackerWorkflowScan` numbers them: without
    /// its byte order mark, each line without the `\r` of a CRLF end; both
    /// put back when it is written.
    struct Lines {
        let mark: Bool
        var lines: [String]
        var returns: [Bool]

        init(_ text: String) {
            mark = text.hasPrefix("\u{FEFF}")
            let body = mark ? String(text.dropFirst()) : text
            var lines: [String] = []
            var returns: [Bool] = []
            // A CRLF is one character of a Swift string, not a "\r" and a
            // "\n".
            var line = ""
            for character in body {
                if character == "\n" || character == "\r\n" {
                    lines.append(line)
                    returns.append(character == "\r\n")
                    line = ""
                } else {
                    line.append(character)
                }
            }
            lines.append(line)
            returns.append(false)
            self.lines = lines
            self.returns = returns
        }

        /// [new] lines before the line at [index], ending as the line
        /// before them does.
        mutating func insert(_ new: [String], at index: Int) {
            let crlf = index > 0 ? returns[index - 1] : (returns.first ?? false)
            lines.insert(contentsOf: new, at: index)
            returns.insert(contentsOf: Array(repeating: crlf, count: new.count), at: index)
        }

        mutating func remove(_ range: Range<Int>) {
            lines.removeSubrange(range)
            returns.removeSubrange(range)
        }

        mutating func removeLast() {
            lines.removeLast()
            returns.removeLast()
        }

        var text: String {
            var out = mark ? "\u{FEFF}" : ""
            for (index, line) in lines.enumerated() {
                out += line
                if index < lines.count - 1 { out += returns[index] ? "\r\n" : "\n" }
            }
            return out
        }
    }
}
