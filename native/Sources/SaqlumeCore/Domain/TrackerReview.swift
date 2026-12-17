import Foundation

/// What the judge of a round of review said of one finding (task 269), by
/// the project's bar (`docs/review-bar.md` in saqlume).
enum TrackerFindingVerdict: String, CaseIterable, Equatable, Sendable {
    case defect
    case notDefect = "not_defect"
    case unconfirmed
}

/// What became of a finding: fixed in the task, written into another task,
/// offered to the owner, or nothing.
enum TrackerFindingFate: String, CaseIterable, Equatable, Sendable {
    case fix
    case task
    case offer
    case none
}

/// How grave a defect is (task 322): the owner's rounds of review are
/// counted by it — critical, important, minor — «бери
/// critical/important/minor» (the owner, 2026-12-14).
enum TrackerFindingSeverity: String, CaseIterable, Equatable, Sendable {
    case critical
    case important
    case minor

    /// The word the feed's line of a finding carries, its raw value.
    var word: String { rawValue }

    /// The severity [word] names: one of the raw values, or the words of
    /// the scale before (P1, P2, Minor in the feed; p1, p2 from a session
    /// whose schema was read before the change), nil for any other.
    init?(reading word: some StringProtocol) {
        switch word {
        case "critical", "p1", "P1": self = .critical
        case "important", "p2", "P2": self = .important
        case "minor", "Minor": self = .minor
        default: return nil
        }
    }
}

/// One finding of a round of review: its gist on one line, the verdict, the
/// point of the bar that decided it, when one did, and its fate. A defect
/// carries its [severity] (task 322), one written before it none; [fromFix]
/// says a fix of an earlier round brought it in.
struct TrackerFinding: Equatable, Sendable {
    var title: String
    var verdict: TrackerFindingVerdict
    var rule: String?
    var fate: TrackerFindingFate
    var severity: TrackerFindingSeverity? = nil
    var fromFix = false

    /// Whether the fix of it needs a round of review after it (task 332): a
    /// critical or important defect fixed in the task. A minor one is closed
    /// by a test, and a defect with no severity, handed by a session that
    /// has no field for it, says nothing of it.
    var needsARound: Bool {
        verdict == .defect && fate == .fix && (severity == .critical || severity == .important)
    }
}

/// The last result of a stage whose critical or important defect is fixed
/// in the task with no round after it (task 332): its round, and the place
/// among the feed's entries of the note since which the fix is unchecked.
/// Whatever answers the fix, the owner's word or their acceptance, comes
/// after that note: what was said before it was said of another result.
struct TrackerUncheckedFix: Equatable, Sendable {
    var round: Int
    var since: Int
}

/// The models of a round: the reviewer's with its effort, the judge's and
/// the author's, the session's own, which it names itself.
struct TrackerReviewModels: Equatable, Sendable {
    var reviewer: String
    var effort: String?
    var judge: String?
    var author: String?
}

/// The result of a round of review, as `post_review` hands it and the
/// feed's note keeps it (task 269): the round of stage [stage] by session
/// [by], who reviewed ([reviewer]: codex, claude), the models, the points
/// of the project's bar at the time, and the findings. A corrected result
/// stands in for the last one before it.
struct TrackerReviewResult: Equatable, Sendable {
    var round: Int
    var stage: String
    var by: String
    var reviewer: String
    var models: TrackerReviewModels
    var bar: [String]
    var findings: [TrackerFinding]
    var corrected = false
    /// The tracker's brief the round reviewed by (task 388); nil when the
    /// session named none.
    var brief: Int? = nil
    /// The tracker's brief its judge worked by (task 389); nil when the
    /// session named none.
    var judgeBrief: Int? = nil
}

/// A round of review begun that was none (`no_round`): why.
struct TrackerNoRound: Equatable, Sendable {
    var stage: String
    var by: String
    var reason: String
}

/// What a session hands with `post_review`, checked by the desk
/// (`TrackerDesk.agentReview`).
struct TrackerReviewPost: Equatable, Sendable {
    var round: Int?
    var reviewer: String?
    var model: String?
    var effort: String?
    var judge: String?
    var author: String?
    var findings: [TrackerFinding]?
    var bar: [String]?
    var corrected = false
    var noRound: String?
    /// The number of the tracker's brief the round reviewed by (task 388).
    var brief: Int? = nil
    /// The number of the tracker's brief its judge worked by (task 389).
    var judgeBrief: Int? = nil
    /// The session's server of MCP showed it the fields of task 322
    /// (`TrackerFields`): a defect then needs its severity.
    var fieldsKnown = false

    static let mostFindings = 100
    static let longestTitle = 200
    static let longestReviewer = 40
    static let longestModel = 60
    static let longestEffort = 12
    static let longestRule = 20
    static let mostBar = 200
    static let longestReason = 300
}

// MARK: - The note in the feed

extension TrackerFormat {
    /// The note of [result]:
    ///
    /// ```
    /// findings of round 2 at stage review by sq-#207: codex
    /// models: reviewer gpt-6.2-sol xhigh, judge claude-opus-5-5, author claude-opus-5-5
    /// bar: Н1 Н2 Д5
    /// - defect Д1 fix P2: <title>
    /// - defect Д1 fix Minor from-fix: <title>
    /// - unconfirmed - none: <title>
    /// ```
    ///
    /// A defect's severity and the mark of a fix of an earlier round that
    /// brought it in (task 322) follow the fate; one written before has
    /// neither and still reads.
    ///
    /// A corrected one begins `findings corrected of round`. A `: ` in the
    /// session's name becomes ` - `, as in an offer's: the name ends at the
    /// first one. No bar, no `bar:` line.
    static func reviewNote(_ result: TrackerReviewResult) -> String {
        let name = reviewSingleLine(result.by).replacingOccurrences(of: ": ", with: " - ")
        var note =
            "findings \(result.corrected ? "corrected " : "")of round \(result.round) at stage \(result.stage) "
            + "by \(name): \(reviewSingleLine(result.reviewer))\n"
        var models = "reviewer \(result.models.reviewer)"
        if let effort = result.models.effort { models += " \(effort)" }
        if let judge = result.models.judge { models += ", judge \(judge)" }
        if let author = result.models.author { models += ", author \(author)" }
        note += "models: \(models)\n"
        if let brief = result.brief { note += "brief: \(brief)\n" }
        if let judge = result.judgeBrief { note += "judge brief: \(judge)\n" }
        if !result.bar.isEmpty { note += "bar: \(result.bar.joined(separator: " "))\n" }
        for finding in result.findings {
            note += "- \(finding.verdict.rawValue) \(finding.rule ?? "-") \(finding.fate.rawValue)"
            if let severity = finding.severity { note += " \(severity.word)" }
            if finding.fromFix { note += " from-fix" }
            note += ": " + reviewSingleLine(finding.title).trimmingCharacters(in: .whitespaces) + "\n"
        }
        return note
    }

    /// The note of a round that was none.
    static func noRoundNote(stage: String, by: String, reason: String) -> String {
        let name = reviewSingleLine(by).replacingOccurrences(of: ": ", with: " - ")
        return "no round at stage \(stage) by \(name): "
            + reviewSingleLine(reason).trimmingCharacters(in: .whitespaces)
    }

    /// The result a note of the feed hands, nil for any other entry. The
    /// reading is strict: a line it does not know is passed over, and the
    /// result still counts; a finding line that does not read is passed
    /// over alike.
    static func reviewResult(in entry: TrackerEntry) -> TrackerReviewResult? {
        guard entry.author == "note" else { return nil }
        var lines = entry.text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
        guard let first = lines.first,
            let match = reviewPattern.firstMatch(in: first, range: NSRange(first.startIndex..., in: first)),
            let round = Range(match.range(at: 2), in: first).flatMap({ Int(first[$0]) }),
            let stage = Range(match.range(at: 3), in: first),
            let by = Range(match.range(at: 4), in: first),
            let reviewer = Range(match.range(at: 5), in: first)
        else { return nil }
        lines.removeFirst()
        var result = TrackerReviewResult(
            round: round, stage: String(first[stage]), by: String(first[by]),
            reviewer: String(first[reviewer]), models: TrackerReviewModels(reviewer: "unknown"), bar: [],
            findings: [], corrected: match.range(at: 1).location != NSNotFound)
        for line in lines {
            if line.hasPrefix("models: ") {
                result.models = models(in: line.dropFirst("models: ".count)) ?? result.models
            } else if line.hasPrefix("brief: "), let brief = Int(line.dropFirst("brief: ".count)), brief > 0 {
                result.brief = brief
            } else if line.hasPrefix("judge brief: "), let judge = Int(line.dropFirst("judge brief: ".count)),
                judge > 0
            {
                result.judgeBrief = judge
            } else if line.hasPrefix("bar: ") {
                result.bar = line.dropFirst("bar: ".count).split(separator: " ").map(String.init)
            } else if let finding = finding(in: line) {
                result.findings.append(finding)
            }
        }
        return result
    }

    /// The round that was none a note of the feed says, nil for any other.
    static func noRound(in entry: TrackerEntry) -> TrackerNoRound? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains("\n"),
            let match = noRoundPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let stage = Range(match.range(at: 1), in: text),
            let by = Range(match.range(at: 2), in: text),
            let reason = Range(match.range(at: 3), in: text)
        else { return nil }
        return TrackerNoRound(stage: String(text[stage]), by: String(text[by]), reason: String(text[reason]))
    }

    /// The results of [doc]'s feed in their order, a corrected one standing
    /// in for the last result before it.
    static func reviewResults(in doc: TrackerDocument) -> [TrackerReviewResult] {
        var results: [TrackerReviewResult] = []
        for entry in doc.entries {
            guard let result = reviewResult(in: entry) else { continue }
            if result.corrected, !results.isEmpty {
                results[results.count - 1] = result
            } else {
                results.append(result)
            }
        }
        return results
    }

    /// The fix of the last round of review at stage [stage] in [doc]'s feed
    /// that no round has checked (task 332), nil when that round has no
    /// critical or important defect fixed in the task, or the owner let the
    /// task go as it is since: accepted the stage, or closed the task, on
    /// their word or themselves. The feed alone keeps it: a round that was
    /// none, a step through other stages or a count begun anew hands no
    /// result, and a close with the epic says nothing of the task.
    ///
    /// It is unchecked since the first result of that round from which each
    /// correction after it has such a defect: one the owner let go stays let
    /// go when corrected, and one that was minor when they spoke does not.
    static func uncheckedFix(in doc: TrackerDocument, at stage: String) -> TrackerUncheckedFix? {
        var round: Int?
        var since: Int?
        for (place, entry) in doc.entries.enumerated() {
            guard let result = reviewResult(in: entry), result.stage == stage else { continue }
            round = result.round
            if !result.findings.contains(where: \.needsARound) {
                since = nil
            } else if since == nil || !result.corrected {
                since = place
            }
        }
        guard let round, let since else { return nil }
        let letGo = ["stage \(stage) accepted by ", "done by ", "closed by the owner"]
        let goes = doc.entries[since...].contains { entry in
            guard entry.author == "note" else { return false }
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return letGo.contains(where: text.hasPrefix)
        }
        return goes ? nil : TrackerUncheckedFix(round: round, since: since)
    }

    private static func models(in line: Substring) -> TrackerReviewModels? {
        var models: TrackerReviewModels?
        for part in line.components(separatedBy: ", ") {
            let words = part.split(separator: " ").map(String.init)
            guard words.count >= 2 else { continue }
            switch words[0] {
            case "reviewer":
                models = TrackerReviewModels(
                    reviewer: words[1], effort: words.count > 2 ? words[2] : nil,
                    judge: models?.judge, author: models?.author)
            case "judge" where models != nil: models?.judge = words[1]
            case "author" where models != nil: models?.author = words[1]
            default: continue
            }
        }
        return models
    }

    private static func finding(in line: String) -> TrackerFinding? {
        guard let match = findingPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
            let verdict = Range(match.range(at: 1), in: line).flatMap({
                TrackerFindingVerdict(rawValue: String(line[$0]))
            }),
            let rule = Range(match.range(at: 2), in: line).map({ String(line[$0]) }),
            let fate = Range(match.range(at: 3), in: line).flatMap({ TrackerFindingFate(rawValue: String(line[$0])) }),
            let title = Range(match.range(at: 6), in: line)
        else { return nil }
        let severity = Range(match.range(at: 4), in: line).flatMap { range in
            TrackerFindingSeverity(reading: line[range])
        }
        return TrackerFinding(
            title: String(line[title]), verdict: verdict, rule: rule == "-" ? nil : rule, fate: fate,
            severity: severity, fromFix: match.range(at: 5).location != NSNotFound)
    }

    private static func reviewSingleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    private static let reviewPattern = try! NSRegularExpression(
        pattern: #"^findings( corrected)? of round ([1-9][0-9]{0,3}) at stage (\S+) by (.+?): (.+)$"#)
    private static let noRoundPattern = try! NSRegularExpression(
        pattern: #"^no round at stage (\S+) by (.+?): (.+)$"#)
    private static let findingPattern = try! NSRegularExpression(
        // No colon in the verdict or the fate: with the severity a choice,
        // «fix:» of «- defect - fix: P1: …» would be the fate. A point of
        // the bar may have one (`UI:1`), as `post_review` takes it.
        pattern: #"^- ([^\s:]+) (\S+) ([^\s:]+)(?: (critical|important|minor|P1|P2|Minor))?(?: (from-fix))?: (.+)$"#)
}
