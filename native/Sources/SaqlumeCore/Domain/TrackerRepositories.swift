import Foundation

/// The other repositories of a project (task 469): a heading of its own
/// `.saqlume/tracker/workflow.md`, `# Repositories` (or `# Репозитории`), and a list
/// under it, a repository a line: `- ../api {main: develop}`. A task done in
/// a working copy of one of them is reviewed and shown as one done in the
/// project's own. The design is
/// `docs/records/2026-12-26-second-repository-design.md`.
struct TrackerRepositories: Equatable, Sendable {
    /// One line of the list.
    struct Row: Equatable, Sendable {
        /// Its line in the file.
        let line: Int
        /// As written: from the root of the project's main copy, from `~/`,
        /// or whole.
        let path: String
        /// The branch everybody's work comes to there; nil in a row that
        /// names none.
        let main: String?
        /// Why the row does not do, by its words alone. It stays in the list,
        /// so that a copy of its repository is refused with the reason.
        var problem: String?
    }

    let rows: [Row]
    /// The line of the heading.
    let line: Int

    /// The most repositories a project names.
    static let mostRows = 10

    /// The tag a heading of another name says it by.
    private static let tag = "repositories"
    private static let names: Set<String> = ["repositories", "репозитории"]

    /// Whether [heading], a `#` one, is this one, as
    /// `TrackerSessionNaming.isHeading` tells its own.
    static func isHeading(_ heading: TrackerWorkflowHeading) -> Bool {
        if heading.tags.contains(where: { TrackerCycleKind(rawValue: $0.key) != nil }) { return false }
        return names.contains(heading.name.lowercased()) || heading.tags.contains { $0.key == tag }
    }

    /// The list under [heading]. Lines that are no items of it are for
    /// people, and its `##` are nobody's to read.
    static func read(_ heading: TrackerWorkflowHeading, warn: TrackerWorkflowReading.Warn) -> TrackerRepositories {
        for tag in heading.tags where tag.key != Self.tag {
            warn(heading.line, "Unknown tag \"\(tag.key)\" is ignored.")
        }
        var rows: [Row] = []
        var isCode = false
        for (place, text) in heading.body.enumerated() {
            let line = heading.line + 1 + place
            let bare = text.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") || bare.hasPrefix("~~~") {
                isCode.toggle()
                continue
            }
            guard !isCode, let mark = bare.first, "-*+".contains(mark), bare.dropFirst().first?.isWhitespace == true
            else { continue }
            guard rows.count < mostRows else {
                warn(line, "More than \(mostRows) repositories; the rest are ignored.")
                break
            }
            let row = row(bare.dropFirst(), line: line, after: rows, warn: warn)
            if let problem = row.problem { warn(line, problem) }
            rows.append(row)
        }
        if rows.isEmpty { warn(heading.line, "The list of repositories is empty.") }
        return TrackerRepositories(rows: rows, line: heading.line)
    }

    private static func row(
        _ text: Substring, line: Int, after rows: [Row], warn: TrackerWorkflowReading.Warn
    ) -> Row {
        let (title, tags) = TrackerWorkflowScan.titleAndTags(text)
        var path = title
        if path.count > 1, path.hasPrefix("`"), path.hasSuffix("`") { path = String(path.dropFirst().dropLast()) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        var main: String?
        for tag in tags {
            if tag.key == "main" {
                main = tag.value.flatMap { isBranch($0) ? $0 : nil }
            } else {
                warn(line, "Unknown tag \"\(tag.key)\" is ignored.")
            }
        }
        let problem: String? =
            if path.isEmpty {
                "The repository has no path."
            } else if main == nil {
                "The repository \"\(path)\" names no main branch: \(path) {main: <branch>}."
            } else if rows.contains(where: { $0.path == path }) {
                "The repository \"\(path)\" is named twice."
            } else {
                nil
            }
        return Row(line: line, path: path, main: main, problem: problem)
    }

    /// Whether [word] can be a branch's name: the least git asks of one.
    private static func isBranch(_ word: String) -> Bool {
        !word.isEmpty && !word.hasPrefix("-") && !word.contains { $0.isWhitespace || "~^:?*[\\".contains($0) }
            && !word.contains("..")
    }

    static let describedTwice = "The repositories are listed twice; the second heading is ignored."

    /// The heading and the list as a file writes them, nil with no rows.
    func markdown(_ language: AppLanguage.Resolved) -> String? {
        guard !rows.isEmpty else { return nil }
        let list = rows.map { "- \($0.path)" + ($0.main.map { " {main: \($0)}" } ?? "") }
        return "# " + (language == .ru ? "Репозитории" : "Repositories") + "\n\n" + list.joined(separator: "\n")
    }
}
