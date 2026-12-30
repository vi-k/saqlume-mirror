import Foundation

/// The setup of a project in its `.saqlume/tracker/workflow.md` (task 533): the
/// sections that say nothing of how its tasks go — its short name
/// (`# Sessions`) and its other repositories (`# Repositories`). The owner
/// sets the name in the window, so a file may be of them alone; and they stay
/// when the project's order of work is made, replaced or given up.
enum TrackerWorkflowSetup {
    /// What a change of the short name makes of the file.
    enum Edit: Equatable {
        case text(String)
        /// Nothing is left but the mark of an addition: the file goes.
        case remove
        case same
        /// The heading's line holds a comment: it is not rewritten.
        case commented
    }

    /// [text], the project's file, nil for none, with the short name [name],
    /// nil to take it away; the rest of the file as it is, its line endings
    /// and byte order mark included.
    static func naming(_ text: String?, name: String?, language: AppLanguage.Resolved) -> Edit {
        func heading(_ name: String) -> String {
            TrackerSessionNaming(name: name, fields: [], line: 0).markdown(language) ?? ""
        }
        guard let text else {
            return name.map { .text(TrackerWorkflowDocument.extendsMark + "\n" + heading($0) + "\n") } ?? .same
        }
        var file = TrackerTypeFileText.Lines(text)
        let scan = TrackerWorkflowScan(text)
        let sessions = scan.headings.filter { $0.level == 1 && TrackerSessionNaming.isHeading($0) }
        guard let top = sessions.first else {
            guard let name else { return .same }
            return .text(appending([heading(name)], to: file).text)
        }
        let index = top.line - 1
        let line = file.lines[index]
        if name == nil, !top.tags.contains(where: { $0.key == "name" }) { return .same }
        guard scan.outside[index] == line else { return .commented }
        let changed = TrackerTypeFileText.retagged(line, [("name", name)])
        if changed == line { return .same }
        file.lines[index] = changed
        // A heading left with nothing to say goes, unless a second one, now
        // ignored, would be read in its place.
        let section = ranges(scan, file).first { $0.lowerBound == index }
        if name == nil, !changed.hasSuffix("}"), sessions.count == 1, let section,
            section.dropFirst().allSatisfy({ isBlank(file.lines[$0]) })
        {
            drop(section, from: &file)
            if isAlone(file, TrackerWorkflowScan(file.text)), sections(of: file.text).isEmpty { return .remove }
        }
        return .text(file.text)
    }

    /// Whether [text] is an addition that says nothing but the setup: the
    /// mark, those sections and empty lines. Anything else, a comment too, is
    /// an order of work of the project's own.
    static func isAlone(_ text: String) -> Bool {
        isAlone(TrackerTypeFileText.Lines(text), TrackerWorkflowScan(text))
    }

    private static func isAlone(_ file: TrackerTypeFileText.Lines, _ scan: TrackerWorkflowScan) -> Bool {
        guard scan.mark == .extends(nil) else { return false }
        let mark = file.lines.firstIndex { !isBlank($0) }
        let setup = ranges(scan, file)
        return file.lines.indices.allSatisfy { index in
            index == mark || isBlank(file.lines[index]) || setup.contains { $0.contains(index) }
        }
    }

    /// The sections of the setup of [text] as they are written, each by its
    /// lines without the empty ones at its end; none for a file without.
    static func sections(of text: String) -> [[String]] {
        let file = TrackerTypeFileText.Lines(text)
        return ranges(TrackerWorkflowScan(text), file).map { range in
            var lines = Array(file.lines[range])
            while let last = lines.last, isBlank(last) { lines.removeLast() }
            return lines
        }
    }

    /// An addition of [sections] alone, nil for none of them.
    static func alone(_ sections: [[String]]) -> String? {
        sections.isEmpty ? nil : adding(sections, to: TrackerWorkflowDocument.extendsMark + "\n")
    }

    /// [text], the order of work the project's file is to be, with
    /// [sections] at its end. Those of its own go first: the first heading
    /// is the one read, and another's would stand before the project's.
    static func adding(_ sections: [[String]], to text: String) -> String {
        guard !sections.isEmpty else { return text }
        var file = TrackerTypeFileText.Lines(text)
        for range in ranges(TrackerWorkflowScan(text), file).reversed() { drop(range, from: &file) }
        return sections.reduce(file) { appending($1, to: $0) }.text
    }

    /// The lines of each section of the setup: from its heading to the next
    /// `#` one, its `##` included, which are nobody's to read.
    private static func ranges(_ scan: TrackerWorkflowScan, _ file: TrackerTypeFileText.Lines) -> [Range<Int>] {
        let tops = scan.headings.filter { $0.level == 1 }
        return tops.enumerated().compactMap { place, heading in
            guard TrackerSessionNaming.isHeading(heading) || TrackerRepositories.isHeading(heading) else { return nil }
            let end = place + 1 < tops.count ? tops[place + 1].line - 1 : file.lines.count
            return (heading.line - 1)..<end
        }
    }

    /// [file] with [lines] at its end, an empty line before them but after
    /// the mark of an addition alone, and a line end after them.
    private static func appending(_ lines: [String], to file: TrackerTypeFileText.Lines) -> TrackerTypeFileText.Lines {
        var file = file
        while let last = file.lines.last, isBlank(last) { file.removeLast() }
        let written = file.lines.filter { !isBlank($0) }
        let afterMark = written.count == 1 && TrackerWorkflowScan(written[0]).mark == .extends(nil)
        // The last line may have had no end: all end as the first one does.
        let crlf = file.returns.first ?? false
        let start = max(file.lines.count - 1, 0)
        file.insert((file.lines.isEmpty || afterMark ? [] : [""]) + lines + [""], at: file.lines.count)
        for index in start..<file.returns.count { file.returns[index] = crlf }
        return file
    }

    /// Takes the lines of [range] out of [file], whose last line keeps its
    /// end.
    private static func drop(_ range: Range<Int>, from file: inout TrackerTypeFileText.Lines) {
        file.remove(range)
        if let last = file.lines.last, !isBlank(last) { file.insert([""], at: file.lines.count) }
    }

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }
}
