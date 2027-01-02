import Foundation

/// The fields of the tracker's tools that came with task 322, which a
/// session's server of MCP shows only when the helper says it knows them.
///
/// The server `saqlume-mcp` and the helper are updated apart: a helper still
/// running after the app was replaced publishes the new server, and its
/// route refuses every key it does not know (`invalidPayload`). So the
/// helper names these fields in its answer to `describe_caller`
/// (`tracker_fields`); the server shows them in the schemas of `set_stage`,
/// `set_task` and `post_review` only then, sends `tracker_fields_known` with
/// those calls, and drops the fields from a call otherwise. The desk asks a
/// stage's outcome and a defect's severity only of a call that carries the
/// mark: a session whose schema lacks them is not stopped
/// (`docs/records/` of task 322, the design's «Смешанные версии»).
enum TrackerFields {
    /// What the helper says it knows.
    static let known = ["outcome", "severity", "from_fix"]

    /// The key of `describe_caller`'s answer that names them.
    static let callerKey = "tracker_fields"

    /// The mark the server adds to a call of a tool that carries them.
    static let markKey = "tracker_fields_known"

    /// The tools whose calls carry the mark.
    static let tools: Set<String> = ["set_stage", "set_task", "post_review"]

    /// The second group (task 388), told apart from the first: a helper
    /// may know task 322's fields and not these. The tool `review_brief`,
    /// `files` of `set_task` and `set_stage`, `brief` of `post_review`;
    /// a server shows them, the tool too, only when the helper names them.
    static let briefs = ["review_brief", "files", "brief"]

    /// The tools whose calls carry a field of the second group, by field.
    static let briefFields: [String: Set<String>] = [
        "files": ["set_task", "set_stage"], "brief": ["post_review"],
    ]

    /// The third group (task 389), told apart from the second: the tool
    /// `judge_brief` and the field `judge_brief` of `post_review`.
    static let judges = ["judge_brief"]

    /// The tools whose calls carry a field of the third group, by field.
    static let judgeFields: [String: Set<String>] = ["judge_brief": ["post_review"]]

    /// The fourth group (task 390), the review the app runs: the tool
    /// `start_review`, `fates` of `post_review` and `finding` of
    /// `offer_task`. A server shows them only when the helper names them,
    /// and then neither `review_brief` nor `judge_brief` nor the verdicts of
    /// `post_review`, which such a helper writes itself.
    static let reviews = ["start_review", "fates", "finding"]

    /// The tools whose calls carry a field of the fourth group, by field.
    static let reviewFields: [String: Set<String>] = ["fates": ["post_review"], "finding": ["offer_task"]]

    /// The fifth group (task 419), a session's releases: the tool
    /// `add_release`, `release` of `move_task` and `composition` of
    /// `set_task`. A server shows them only when the helper names them:
    /// an older helper refuses the keys and knows no such route.
    static let releases = ["add_release", "release_moves", "composition"]

    /// The tools whose calls carry a field of the fifth group, by field.
    static let releaseFields: [String: Set<String>] = ["release": ["move_task"], "composition": ["set_task"]]

    /// The seventh group (task 420), a task in several releases: `from` and
    /// `add` of `move_task`. A server shows them only when the helper names
    /// them, and refuses a call that carries them when it does not: an older
    /// helper's move would take the task out of its first release.
    static let releaseSets = ["release_sets"]

    /// The tools whose calls carry a field of the seventh group, by field.
    static let releaseSetFields: [String: Set<String>] = ["from": ["move_task"], "add": ["move_task"]]

    /// The sixth group (task 426), routines by key: `routine` of the tracker's
    /// tools as a key, `routine_archive` of `describe_tracker` and
    /// `schedule.key` of `add_task`. A server shows them only when the
    /// helper names them; an older helper names routines by number.
    static let routines = ["routine_key"]

    /// The eighth group (task 425), the fields of a task's type: the tool
    /// `set_fields` and `fields` of `add_task`. A server shows them only
    /// when the helper names them, and refuses a call of `set_fields` when
    /// it does not: an older helper knows no such route.
    static let typeFields = ["type_fields"]

    /// The tools whose calls carry a field of the eighth group, by field.
    static let typeFieldFields: [String: Set<String>] = ["fields": ["add_task"]]

    /// The ninth group (task 447), the owner's words the feed does not show:
    /// `words` of `describe_tracker`. A server shows it only when the helper
    /// names it, and drops it otherwise: an older helper refuses the key, and
    /// gives those words with the others.
    static let ownersWords = ["owner_words"]

    /// The tools whose calls carry a field of the ninth group, by field.
    static let ownersWordsFields: [String: Set<String>] = ["words": ["describe_tracker"]]

    /// The tenth group (task 452), the working copy a session names for a
    /// task: `folder` of `take_task` and `set_stage`. A server shows it only
    /// when the helper names it, and then marks the calls that would be
    /// refused for want of it (`folderMarkKey`): a session whose schema
    /// lacks the field is not stopped.
    static let taskFolders = ["task_folder"]

    /// The tools whose calls carry a field of the tenth group, by field.
    static let taskFolderFields: [String: Set<String>] = ["folder": ["take_task", "set_stage"]]

    /// The mark of the tenth group, and the tools whose calls carry it.
    static let folderMarkKey = "folder_known"
    static let folderMarked: Set<String> = ["set_task", "set_stage"]

    /// The eleventh group (task 382), the owner's comments on the changes: the
    /// tool `answer_comments`. A server shows it only when the helper names
    /// it: an older helper knows no such route, and has no such comments.
    static let lineComments = ["line_comments"]

    /// The twelfth group (task 453), the changes of a session: its working
    /// copy, `folder` of `set_summary`, and `changes` of `answer_comments`
    /// with the owner's comments on them. A server shows it only when the helper names it, and
    /// drops it otherwise: an older helper refuses the key.
    static let sessionFolders = ["session_folder"]

    /// The tools whose calls carry a field of the twelfth group, by field.
    static let sessionFolderFields: [String: Set<String>] = [
        "folder": ["set_summary"], "changes": ["answer_comments"],
    ]

    /// The thirteenth group (task 529): what a session waits for when its
    /// turn ends, `waiting` of `set_summary`. A server shows it only when
    /// the helper names it, and then marks its calls (`waitingMarkKey`): a
    /// session whose schema lacks the field is not asked for it.
    static let waits = ["session_waiting"]

    /// The tools whose calls carry a field of the thirteenth group, by field.
    static let waitFields: [String: Set<String>] = ["waiting": ["set_summary"]]

    /// The mark of the thirteenth group.
    static let waitingMarkKey = "knows_waiting"

    /// The eighteenth group (task 666): `limit` of `waiting`'s `for`. Shown
    /// and marked by the same rule.
    static let limitWaits = ["limit_waiting"]

    /// The mark of the eighteenth group.
    static let limitWaitMarkKey = "knows_limit_waiting"

    /// The fourteenth group (task 543): the project's queues, the tools
    /// `set_queue` and `describe_queues`. A server shows them only when the
    /// helper names it: an older helper knows no such routes.
    static let queues = ["project_queues"]

    /// The fifteenth group (task 558): Saqlume's settings, the tools
    /// `describe_settings` and `set_setting`, shown by the same rule.
    static let settings = ["owner_settings"]

    /// The sixteenth group (task 492), the fields of an epic: `epic` of
    /// `set_fields`. A server shows it only when the helper names it, and
    /// refuses a call that carries it when it does not: an older helper
    /// refuses the key.
    static let epicFields = ["epic_fields"]

    /// The tools whose calls carry a field of the sixteenth group, by field.
    static let epicFieldFields: [String: Set<String>] = ["epic": ["set_fields"]]

    /// The seventeenth group (task 624): the help on Saqlume, the route
    /// `describe_help`. A server offers it — a resource to Claude Code, a
    /// tool to Codex — and speaks of it only when the helper names it.
    static let help = ["saqlume_help"]

    /// The longest outcome of a stage, in characters.
    static let longestOutcome = 500
}

/// The outcome of the stage a session leaves or hands over (task 322): the
/// line it wrote, and whether it was [asked] for one — its server of MCP
/// showed it the field (`TrackerFields.markKey`). A session not asked goes
/// on without one.
struct TrackerStageOutcome: Equatable, Sendable {
    var text: String?
    var asked: Bool

    static let unasked = TrackerStageOutcome(text: nil, asked: false)

    /// The line written, nil when none was or it is empty.
    var line: String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

extension TrackerFormat {
    /// The note of the outcome of stage [stage]: `outcome of stage <k> by
    /// <name>: <text>`. A `: ` in the session's name becomes ` - `, as in an
    /// offer's: the text begins after the first. Not `stage …` and not
    /// `ready for review by …`, which the desk reads as a step and a call.
    static func outcomeNote(stage: String, by: String, text: String) -> String {
        let name = by.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: ": ", with: " - ")
        return "outcome of stage \(stage) by \(name): \(text)"
    }

    /// The outcome a note of the feed says: the stage and the text, nil for
    /// any other entry.
    static func outcome(in entry: TrackerEntry) -> (stage: String, by: String, text: String)? {
        guard entry.author == "note" else { return nil }
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains("\n"),
            let match = outcomePattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let stage = Range(match.range(at: 1), in: text),
            let by = Range(match.range(at: 2), in: text),
            let said = Range(match.range(at: 3), in: text)
        else { return nil }
        return (String(text[stage]), String(text[by]), String(text[said]))
    }

    private static let outcomePattern = try! NSRegularExpression(
        pattern: #"^outcome of stage (\S+) by (.+?): (.+)$"#)
}
