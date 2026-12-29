import Foundation

/// What a session that holds no task is told beside the owner's message
/// (task 612): a heading of the workflow, `# Without a task` (or `# Без
/// задачи`), and the text under it. The standard has one; the owner's file
/// and a project's add to it, `{replace}` it or `{drop}` it, as they do a
/// stage. The design is
/// `docs/records/2026-12-29-offer-a-task-first-design.md`.
struct TrackerNoTask: Equatable, Sendable {
    /// What the heading does to the text below it in the chain.
    enum Say: Equatable, Sendable {
        case add(String)
        case replace(String)
        /// Sessions are told nothing.
        case nothing
    }

    /// Nil for a heading that changes nothing: a skeleton, or one whose tags
    /// do not go together.
    let say: Say?
    /// The line of the heading.
    let line: Int

    /// The most characters of the text as composed: it goes beside every
    /// message of the owner to a session without a task, and Claude Code
    /// keeps what a hook says to about ten thousand.
    static let longest = 2_000

    /// The tag a heading of another name says it by.
    private static let tag = "no-task"
    private static let names: Set<String> = ["without a task", "без задачи"]

    /// Whether [heading], a `#` one, is this one, as
    /// `TrackerSessionNaming.isHeading` tells its own.
    static func isHeading(_ heading: TrackerWorkflowHeading) -> Bool {
        if heading.tags.contains(where: { TrackerCycleKind(rawValue: $0.key) != nil }) { return false }
        return names.contains(heading.name.lowercased()) || heading.tags.contains { $0.key == tag }
    }

    static func read(_ heading: TrackerWorkflowHeading, warn: TrackerWorkflowReading.Warn) -> TrackerNoTask {
        var replace = false
        var drop = false
        for tag in heading.tags {
            switch tag.key {
            case Self.tag: break
            case "replace": replace = true
            case "drop": drop = true
            default: warn(heading.line, "Unknown tag \"\(tag.key)\" is ignored.")
            }
        }
        let text = TrackerWorkflowScan.joined(heading.body)
        let say: Say?
        switch (replace, drop) {
        case (true, true):
            warn(heading.line, "replace and drop do not go together; the section is skipped.")
            say = nil
        case (false, true):
            if !text.isEmpty { warn(heading.line, "The section is dropped; its text is ignored.") }
            say = .nothing
        case (true, false):
            if text.isEmpty {
                warn(heading.line, "The section has no text to replace with; it is skipped. To say nothing, use drop.")
            }
            say = text.isEmpty ? nil : .replace(text)
        case (false, false):
            say = text.isEmpty ? nil : .add(text)
        }
        return TrackerNoTask(say: say, line: heading.line)
    }

    /// The text of a full file, which lies over nothing: empty to say
    /// nothing, nil when the file does not say, and the standard's applies.
    func whole(warn: TrackerWorkflowReading.Warn) -> String? {
        switch say {
        case .add(let text)?, .replace(let text)?: return limited(text, warn: warn)
        case .nothing?: return ""
        case nil:
            warn(line, "The section has no text; the standard's applies.")
            return nil
        }
    }

    /// The text of an addition over [base], its own after the base's as
    /// [append] puts them.
    func over(
        _ base: String?, append: (String, String) -> String, warn: TrackerWorkflowReading.Warn
    ) -> String? {
        switch say {
        case .add(let text)?: limited(append(base ?? "", text), warn: warn)
        case .replace(let text)?: limited(text, warn: warn)
        case .nothing?: ""
        case nil: base
        }
    }

    /// [text] cut to `longest` at the end of a word.
    private func limited(_ text: String, warn: TrackerWorkflowReading.Warn) -> String {
        guard text.count > Self.longest else { return text }
        warn(line, "What a session without a task is told is longer than \(Self.longest) characters; the rest is cut.")
        let head = text.prefix(Self.longest - 1)
        let end = head.lastIndex(where: \.isWhitespace) ?? head.endIndex
        return head[..<end].trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static let describedTwice = "What a session without a task is told is described twice; the second heading is ignored."

    /// The warning at a `##` under the heading.
    static func unread(_ heading: TrackerWorkflowHeading) -> String {
        "\"\(heading.name)\" stands under what a session without a task is told, which has no sections; it is ignored."
    }

    /// The heading of the section in [language].
    static func title(_ language: AppLanguage.Resolved) -> String {
        "# " + (language == .ru ? "Без задачи" : "Without a task")
    }

    /// [text] as a full file writes it, empty as dropped; nil for a workflow
    /// that does not say.
    static func markdown(_ text: String?, _ language: AppLanguage.Resolved) -> String? {
        guard let text else { return nil }
        return text.isEmpty ? title(language) + " {drop}" : title(language) + "\n" + TrackerWorkflowScan.literal(text)
    }
}
