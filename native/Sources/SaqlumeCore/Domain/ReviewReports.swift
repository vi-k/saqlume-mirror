import Foundation

/// A finding as the reviewer's list names it.
struct ReviewHeadline: Equatable, Sendable {
    let finding: Int
    let title: String
}

/// What the judge said of one finding.
struct JudgeRow: Equatable, Sendable {
    let finding: Int
    var verdict: TrackerFindingVerdict
    var rule: String? = nil
    var severity: TrackerFindingSeverity? = nil
    var fromFix = false
    var fate: TrackerFindingFate
    /// The task that covers it, with the fate `task` alone.
    var task: Int? = nil
    var reason: String
    /// The class of cases the bar is silent about, «when …»: the owner is
    /// asked whether it is a defect.
    var ask: String? = nil
}

struct JudgeReport: Equatable, Sendable {
    /// Every point of the project's bar.
    let bar: [String]
    let rows: [JudgeRow]
}

/// Why a report does not do, as the feed says it; the window says only that
/// the report does not do.
enum ReviewReportFault: Error, Equatable, Sendable {
    /// It does not name its brief.
    case noID
    /// No `json` block.
    case noTable
    case badTable
    /// Findings the judge did not judge.
    case missing([Int])

    var written: String {
        switch self {
        case .noID: "no_id"
        case .noTable: "no_table"
        case .badTable: "bad_table"
        case .missing(let findings): "missing " + findings.map(String.init).joined(separator: " ")
        }
    }
}

/// Reads the reports of a review the app runs (task 390): the last `json`
/// block is for the program, the rest for people.
enum ReviewReports {
    /// The findings the reviewer's report [text] on the brief [id] lists.
    static func reviewer(_ text: String, id: String) -> Result<[ReviewHeadline], ReviewReportFault> {
        table(text, id: id).flatMap { table in
            guard let rows = table as? [Any], rows.count <= TrackerReviewPost.mostFindings else {
                return .failure(.badTable)
            }
            var read: [ReviewHeadline] = []
            for row in rows {
                guard let row = row as? [String: Any], let finding = number(row["finding"]),
                    let title = line(row["title"], longest: TrackerReviewPost.longestTitle),
                    !read.contains(where: { $0.finding == finding })
                else { return .failure(.badTable) }
                read.append(ReviewHeadline(finding: finding, title: title))
            }
            return .success(read)
        }
    }

    /// What the judge's report [text] on the brief [id] says of every one of
    /// [findings], in their order.
    static func judge(_ text: String, id: String, findings: [Int]) -> Result<JudgeReport, ReviewReportFault> {
        table(text, id: id).flatMap { table in
            guard let table = table as? [String: Any], let rows = table["findings"] as? [Any] else {
                return .failure(.badTable)
            }
            var bar: [String] = []
            func add(_ point: String) { if !bar.contains(point) { bar.append(point) } }
            for case let point as String in table["bar"] as? [Any] ?? [] {
                if bar.count < TrackerReviewPost.mostBar, let point = self.point(point) { add(point) }
            }
            var read: [Int: JudgeRow] = [:]
            for row in rows {
                guard let row = row as? [String: Any], let judged = judgeRow(row),
                    findings.contains(judged.finding), read[judged.finding] == nil
                else { return .failure(.badTable) }
                read[judged.finding] = judged
                // A point its own list leaves out is the bar's all the same.
                if let rule = judged.rule { add(rule) }
            }
            let missing = findings.filter { read[$0] == nil }
            guard missing.isEmpty else { return .failure(.missing(missing)) }
            return .success(JudgeReport(bar: bar, rows: findings.compactMap { read[$0] }))
        }
    }

    private static func judgeRow(_ row: [String: Any]) -> JudgeRow? {
        guard let finding = number(row["finding"]),
            let verdict = (row["verdict"] as? String).flatMap(TrackerFindingVerdict.init(rawValue:)),
            var fate = (row["fate"] as? String).flatMap(TrackerFindingFate.init(rawValue:)),
            let reason = line(row["reason"], longest: TrackerReviewPost.longestReason)
        else { return nil }
        let ask = verdict == .unconfirmed ? nil : line(row["ask"], longest: TrackerReviewPost.longestReason)
        let severity = (row["severity"] as? String).flatMap(TrackerFindingSeverity.init(reading:))
        if severity == nil, verdict == .defect || ask != nil { return nil }
        let task = fate == .task ? number(row["task"]) : nil
        if fate == .task, task == nil { fate = .offer }
        return JudgeRow(
            finding: finding, verdict: verdict, rule: (row["rule"] as? String).flatMap(point),
            severity: verdict == .defect || ask != nil ? severity : nil, fromFix: row["from_fix"] as? Bool ?? false,
            fate: fate, task: task, reason: reason, ask: ask)
    }

    // MARK: - The parts

    private static func table(_ text: String, id: String) -> Result<Any, ReviewReportFault> {
        guard names(text, id: id) else { return .failure(.noID) }
        guard let block = lastBlock(text) else { return .failure(.noTable) }
        guard let table = try? JSONSerialization.jsonObject(with: Data(block.utf8)) else { return .failure(.badTable) }
        return .success(table)
    }

    /// Whether a line of [text] names the brief [id] as its first is told
    /// to: an agent may say something before its report.
    static func names(_ text: String, id: String) -> Bool {
        text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
            .contains { TrackerJudgeBrief.fingerprint(ofReport: $0) == id }
    }

    /// What the last fenced block named `json` in [text] holds; nil with
    /// none, or with one never closed.
    static func lastBlock(_ text: String) -> String? {
        var last: String?
        var open: (mark: Character, length: Int, isJSON: Bool, lines: [String])?
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            let mark = bare.first
            let length = mark.map { mark in bare.prefix { $0 == mark }.count } ?? 0
            let rest = bare.dropFirst(length).trimmingCharacters(in: .whitespaces)
            if let block = open {
                if mark == block.mark, length >= block.length, rest.isEmpty {
                    if block.isJSON { last = block.lines.joined(separator: "\n") }
                    open = nil
                } else {
                    open?.lines.append(line)
                }
            } else if let mark, mark == "`" || mark == "~", length >= 3 {
                open = (mark, length, rest.lowercased() == "json", [])
            }
        }
        return last
    }

    /// A whole number from 1, written so or as a string; a JSON `true` is
    /// none.
    private static func number(_ value: Any?) -> Int? {
        let number: Int?
        switch value {
        case let text as String: number = Int(text.trimmingCharacters(in: CharacterSet(charactersIn: " #")))
        case let value as NSNumber:
            number = CFGetTypeID(value) == CFBooleanGetTypeID() || value.doubleValue != value.doubleValue.rounded()
                ? nil : value.intValue
        default: number = nil
        }
        return number.flatMap { $0 > 0 ? $0 : nil }
    }

    /// [value] on one line, cut to [longest]; nil when there is nothing.
    private static func line(_ value: Any?, longest: Int) -> String? {
        guard let text = value as? String else { return nil }
        let one = text.split { $0.isWhitespace }.joined(separator: " ")
        guard !one.isEmpty else { return nil }
        return one.count <= longest ? one : String(one.prefix(longest - 1)) + "…"
    }

    /// The name of a point of the bar, the words after it left out.
    private static func point(_ text: String) -> String? {
        let word = text.split { $0.isWhitespace }.first.map(String.init)?
            .trimmingCharacters(in: CharacterSet(charactersIn: ",;.:()"))
        guard let word, !word.isEmpty, word != "-", word.count <= TrackerReviewPost.longestRule else { return nil }
        return word
    }
}
