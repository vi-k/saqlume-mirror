import Foundation

/// What a landing says once it is in: the files to test around again and the
/// rules to read again (task 545).
enum LandingReport {
    static let mostPaths = 50
    /// The instructions of the agents, wherever in the project they are.
    static let ruleFiles: Set<String> = ["AGENTS.md", "CLAUDE.md", "GEMINI.md"]

    static func landed(_ order: LandingOrder, commit: String, ours: [String], theirs: [String]) -> String {
        let shared = Set(ours).intersection(theirs).sorted()
        let rules = theirs.filter { ruleFiles.contains(($0 as NSString).lastPathComponent) }.sorted()
        var words = ["\(order.branch) is landed: \(order.into) is at \(commit)"]
        if !shared.isEmpty {
            words.append("\(order.into) changed these files of the branch too; run the tests around them:\n" + list(shared))
        }
        if !rules.isEmpty { words.append("the rules changed; read them again:\n" + list(rules)) }
        return words.joined(separator: "\n")
    }

    static func list(_ lines: [String]) -> String {
        let shown = lines.prefix(mostPaths).map { "  \($0)" }
        let left = lines.count - shown.count
        return (shown + (left > 0 ? ["  and \(left) more"] : [])).joined(separator: "\n")
    }
}
