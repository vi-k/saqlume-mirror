import Foundation

/// A line diff of two texts as the feed writes it (tasks 155 and 334):
/// every line of the old text and the new, `  ` before a line both keep,
/// `- ` before one only the old has, `+ ` before one only the new has; an
/// empty line is `""`, `-` or `+`. Both texts can be read back from it.
enum TrackerTextDiff {
    /// The lines of [text], without the blank lines around it.
    static func lines(of text: String) -> [String] {
        let text = text.replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .newlines)
        return text.isEmpty ? [] : text.scalarComponents(separatedBy: "\n")
    }

    /// The diff of [old] and [new], a line each.
    static func written(from old: String, to new: String) -> [String] {
        let was = lines(of: old), now = lines(of: new)
        let change = now.difference(from: was)
        var gone = Set<Int>(), came = Set<Int>()
        for step in change {
            switch step {
            case let .remove(offset, _, _): gone.insert(offset)
            case let .insert(offset, _, _): came.insert(offset)
            }
        }
        var out: [String] = []
        var i = 0, j = 0
        while i < was.count || j < now.count {
            if i < was.count, gone.contains(i) {
                out.append(was[i].isEmpty ? "-" : "- " + was[i])
                i += 1
            } else if j < now.count, came.contains(j) {
                out.append(now[j].isEmpty ? "+" : "+ " + now[j])
                j += 1
            } else {
                out.append(was[i].isEmpty ? "" : "  " + was[i])
                i += 1
                j += 1
            }
        }
        return out
    }

    /// The old text and the new a diff [written] says, nil when a line of
    /// it is none of the three kinds.
    static func texts(_ written: [String]) -> (was: String, now: String)? {
        var was: [String] = [], now: [String] = []
        for line in written {
            if line.isEmpty {
                was.append("")
                now.append("")
            } else if line == "-" {
                was.append("")
            } else if line == "+" {
                now.append("")
            } else if line.hasPrefix("  ") {
                was.append(String(line.dropFirst(2)))
                now.append(String(line.dropFirst(2)))
            } else if line.hasPrefix("- ") {
                was.append(String(line.dropFirst(2)))
            } else if line.hasPrefix("+ ") {
                now.append(String(line.dropFirst(2)))
            } else {
                return nil
            }
        }
        return (was.joined(separator: "\n"), now.joined(separator: "\n"))
    }
}
