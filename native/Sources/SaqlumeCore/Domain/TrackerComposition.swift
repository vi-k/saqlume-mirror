import Foundation

/// The composition of a release: the section `## Composition` of the
/// request of its `release.md`, before the feed, a line for each task the
/// owner accepted, `- #<number> <title>`; the closing adds the commit of
/// the task's snapshot, `- #<number> @<commit> <title>`. A closed release is
/// this section, not a search for the tasks that name it (the design's
/// «Приёмка держит состав»).
enum TrackerComposition {
    /// One task of the composition.
    struct Line: Equatable, Sendable {
        let number: Int
        /// The commit of the task's snapshot, once the release is closed;
        /// nil before, and for a task the index had no row of then.
        let commit: String?
        let title: String
    }

    /// The heading of the section, in English as the feed's notes are.
    static let heading = "## Composition"

    /// A line of a task: its title after a space, none for a task with no
    /// title (`- #5`, `- #5 @abc1234`), as an editor trimming the ends of
    /// lines leaves `- #5 `. The window reads it with the same pattern
    /// (`trackerShippedComposition`).
    private static let pattern = try! NSRegularExpression(
        pattern: #"^- #(\d+)(?: @([0-9a-f]{7,40}))?(?: (.*))?$"#)

    /// The lines of the section in [body], a request: the blank lines and
    /// the lines starting `- #` after its heading, up to any other line;
    /// one of those not of the shape above is left out. Nil when the body
    /// has no such section: nothing was accepted.
    static func parse(_ body: String) -> [Line]? {
        var found = false
        var lines: [Line] = []
        for raw in body.scalarComponents(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line == heading {
                found = true
                lines = []
                continue
            }
            guard found else { continue }
            guard inside(line) else { break }
            let range = NSRange(line.startIndex..., in: line)
            guard let match = pattern.firstMatch(in: line, range: range),
                let numberRange = Range(match.range(at: 1), in: line),
                let number = Int(line[numberRange]), number > 0
            else { continue }
            let commit = Range(match.range(at: 2), in: line).map { String(line[$0]) }
            let title = Range(match.range(at: 3), in: line).map { String(line[$0]) } ?? ""
            lines.append(Line(number: number, commit: commit, title: title))
        }
        return found ? lines : nil
    }

    /// [body] with its section replaced by one listing [lines] in their
    /// order, at its end; the rest of the body as it was, its line endings
    /// LF.
    static func replacing(in body: String, with lines: [Line]) -> String {
        var kept: [String] = []
        var inSection = false
        for raw in body.scalarComponents(separatedBy: "\n") {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            if line == heading {
                inSection = true
                continue
            }
            if inSection {
                if inside(line) { continue }
                inSection = false
            }
            kept.append(line)
        }
        while kept.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { kept.removeLast() }
        var out = kept
        if !out.isEmpty { out.append("") }
        out.append(heading)
        out.append("")
        out += lines.map(render)
        return out.joined(separator: "\n") + "\n"
    }

    /// Whether [line] belongs to a section it follows: blank, or a task's.
    private static func inside(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).isEmpty || line.hasPrefix("- #")
    }

    /// `- #<number> <title>`, with `@<commit>` before the title when known;
    /// no space after the number or the commit for a task with no title.
    static func render(_ line: Line) -> String {
        let title = line.title.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        return "- #\(line.number)" + (line.commit.map { " @\($0)" } ?? "") + (title.isEmpty ? "" : " " + title)
    }
}
