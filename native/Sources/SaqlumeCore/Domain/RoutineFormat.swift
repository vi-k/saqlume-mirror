import Foundation

/// What a periodic task's folder holds besides its text (task 84, «Формат»
/// of `docs/records/2026-12-13-periodic-tasks-design.md`): the keys of its
/// header in `periodic.md`, a line of its history in `runs.jsonl`, its
/// memory `state.json` and the result file a command leaves.
enum RoutineFormat {
    /// The routine's file, as `task.md` is a task's.
    static let file = "routine.md"
    /// Its file before task 393, which the desk renames to [file] once the
    /// tracker can be written, and which a commit before it still holds.
    static let formerFile = "periodic.md"

    /// The routine's file in [folder]: [formerFile] while it is there, as a
    /// build before task 393 wrote it, and [file] else. With both there,
    /// [formerFile] is the header: a build before writes no other, and
    /// [file] beside it is a file it let a session put there, or the copy
    /// of a rename cut short (`TrackerDesk.renameFormerRoutineFiles`).
    static func file(in folder: String, fileManager: FileManager = .default) -> String {
        fileManager.fileExists(atPath: (folder as NSString).appendingPathComponent(formerFile)) ? formerFile : file
    }
    /// Its history, a line a run or a miss.
    static let runsFile = "runs.jsonl"
    /// Its memory, written by its runs alone.
    static let stateFile = "state.json"
    /// Its script, when a session gave one with `add_task`: the owner's
    /// Allow covers its text as it covers the command.
    static let scriptFile = "run.sh"
    /// The command a script given with no command of its own runs.
    /// A routine given its script before task 393 keeps
    /// `$SAQLUME_PERIODIC_FOLDER`, told it still.
    static let scriptCommand = #"sh "$SAQLUME_ROUTINE_FOLDER/run.sh""#
    /// How long a script may be, in bytes.
    static let scriptLimit = 64 * 1024

    /// How many lines of history the file keeps; the oldest go.
    static let keptRuns = 500
    /// The most memory a task keeps.
    static let stateLimit = 64 * 1024
    /// The most of a report one line of history keeps.
    static let reportLimit = 200
    /// The most of a reason for a shifted run.
    static let reasonLimit = 300

    /// The limit of a run when the header says none.
    static let defaultLimit = 2 * 3600
    /// The shortest and the longest limit the owner may set.
    static let limitRange = 60...(24 * 3600)

    /// The base of run [id], `<key>-<count>` (task 426) or `<number>-<count>`
    /// of a run that began before it: what comes before the last dash; nil
    /// for an id without a count.
    static func runBase(_ id: String) -> String? {
        guard runCount(id) != nil, let dash = id.lastIndex(of: "-"), dash > id.startIndex else { return nil }
        return String(id[..<dash])
    }

    /// The count of run [id], `<key>-<count>`; nil for anything else.
    static func runCount(_ id: String) -> Int? {
        guard let dash = id.lastIndex(of: "-"), let count = Int(id[id.index(after: dash)...]), count > 0
        else { return nil }
        return count
    }

    /// [history] with [line] after it, the oldest lines gone past
    /// [kept]; each line ends with a newline.
    static func appending(_ line: RoutineRunLine, to history: String, keeping kept: Int = keptRuns) -> String {
        var lines = history.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        lines.append(line.written)
        if lines.count > kept { lines.removeFirst(lines.count - kept) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The lines of [history] it can read, oldest first; a line it cannot
    /// is passed over, not the whole file.
    static func runs(in history: String) -> [RoutineRunLine] {
        history.split(separator: "\n").compactMap { RoutineRunLine(written: String($0)) }
    }

    /// Whether [data] may be a task's memory: JSON, at most [stateLimit].
    static func isState(_ data: Data) -> Bool {
        data.count <= stateLimit && (try? JSONSerialization.jsonObject(
            with: data, options: [.fragmentsAllowed])) != nil
    }

    /// [text] cut to [limit] characters on one line: what a report or a
    /// reason keeps.
    static func line(_ text: String, limit: Int) -> String {
        let one = oneLine(text)
        return one.count <= limit ? one : String(one.prefix(limit - 1)) + "…"
    }

    /// Whether [line] keeps less than all of [text].
    static func isCut(_ text: String, limit: Int) -> Bool { oneLine(text).count > limit }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// A moment as the tracker writes it, ISO 8601 with [zone]'s offset,
    /// as `TrackerDesk.stamp` writes `created`.
    static func stamp(_ date: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter.string(from: date)
    }

    static func moment(_ text: String) -> Date? {
        ISO8601DateFormatter().date(from: text)
    }

    /// A limit as the header writes it: `90m`, `2h`; nil for one it cannot
    /// read or outside [limitRange].
    static func limit(_ text: String) -> Int? {
        guard let unit = text.last, let count = Int(text.dropLast()), count > 0 else { return nil }
        let seconds: Int
        switch unit {
        case "m": seconds = count * 60
        case "h": seconds = count * 3600
        default: return nil
        }
        return limitRange.contains(seconds) ? seconds : nil
    }

    static func limitText(_ seconds: Int) -> String {
        seconds % 3600 == 0 ? "\(seconds / 3600)h" : "\(seconds / 60)m"
    }
}

/// Where a periodic task stands: open and running by its rule, paused by
/// the owner, stopped by a run that found its condition met, or closed.
enum RoutineStatus: String, Sendable, Codable, CaseIterable {
    case open, paused, stopped, done, dropped

    var isClosed: Bool { self == .done || self == .dropped }
}

/// Who does a run.
enum RoutineRunner: String, Sendable, Codable, CaseIterable {
    /// The owner's command, which the helper starts itself.
    case command
    /// A session of an agent, which the window starts.
    case agent
    /// The command; a session only when it found something.
    case commandThenAgent = "command_then_agent"
}

/// Where the command of a manual routine runs, the header's `place` (task
/// 522); none — in the background, started by the helper.
enum RoutinePlace: String, Sendable, Codable, CaseIterable {
    /// The terminal under the session in the centre.
    case bottom
    /// A terminal of its own.
    case terminal
}

/// The phase of the run going on.
enum RoutinePhase: String, Sendable, Codable, CaseIterable {
    /// The command runs.
    case command
    /// A session waits for the window, there being none to start it.
    case waiting
    /// The helper asked the window for a session, none took the run yet.
    case launching
    /// The session took the run.
    case agent
    /// The run is due and waits till the owner is away (`when: away`):
    /// nothing runs yet, and its due moment lives in `run`, not in `next`.
    case away
}

/// The condition over a task's rule, the header's `when`.
enum RoutineCondition: String, Sendable, Codable, CaseIterable {
    /// Only while the owner is not at the Mac.
    case away
}

/// Why a run for while the owner is away was interrupted: the `why` of its
/// quiet `nothing` line.
enum RoutineInterruption: String, Sendable, Codable, CaseIterable {
    case ownerBack = "owner back"
    /// It gave its place on the load desk to a run that cannot wait.
    case yielded
    case onBattery = "on battery"
    case hot

    /// What ends a run that cannot stand for [reasons]; nil when nothing but
    /// the owner's hand keeps it.
    init?(_ reasons: Set<LoadPauseBy>) {
        switch LoadPauseBy.told(reasons.subtracting([.owner])) {
        case .hot: self = .hot
        case .onBattery: self = .onBattery
        case .ownerBack: self = .ownerBack
        case .owner, .yield: return nil
        }
    }
}

/// The run going on, as the header's `run` writes it:
/// `<id> <by> <due> <started> <phase> <phase began>`.
struct RoutineRunState: Equatable, Sendable {
    let id: String
    /// What started it.
    let by: RoutineTrigger
    /// The moment the run was due.
    let due: Date
    /// When it started: its line of history says so, whatever phase it
    /// ends in.
    let started: Date
    let phase: RoutinePhase
    /// When [phase] began: a limit counts from the start of `command` or
    /// `launching`, never from [due].
    let phaseStarted: Date

    init(
        id: String, by: RoutineTrigger, due: Date, started: Date, phase: RoutinePhase,
        phaseStarted: Date
    ) {
        self.id = id
        self.by = by
        self.due = due
        self.started = started
        self.phase = phase
        self.phaseStarted = phaseStarted
    }

    /// The same run in [phase], begun at [at].
    func entering(_ phase: RoutinePhase, at: Date) -> RoutineRunState {
        RoutineRunState(id: id, by: by, due: due, started: started, phase: phase, phaseStarted: at)
    }

    func written(zone: TimeZone) -> String {
        [id, by.rawValue, RoutineFormat.stamp(due, zone: zone),
         RoutineFormat.stamp(started, zone: zone), phase.rawValue,
         RoutineFormat.stamp(phaseStarted, zone: zone)].joined(separator: " ")
    }

    init?(written: String) {
        let parts = written.split(separator: " ").map(String.init)
        guard parts.count == 6, !parts[0].isEmpty,
            let by = RoutineTrigger(rawValue: parts[1]),
            let due = RoutineFormat.moment(parts[2]),
            let started = RoutineFormat.moment(parts[3]),
            let phase = RoutinePhase(rawValue: parts[4]),
            let phaseStarted = RoutineFormat.moment(parts[5])
        else { return nil }
        self.init(
            id: parts[0], by: by, due: due, started: started, phase: phase,
            phaseStarted: phaseStarted)
    }
}

/// What a command of `command_then_agent` said before the session: its
/// report, and the next run it asked for, kept in the header's
/// `run_report` while the session runs (one line of JSON).
struct RoutineCommandReport: Equatable, Sendable, Codable {
    var report: String
    var next: String? = nil
    var reason: String? = nil

    var written: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    init(report: String, next: String? = nil, reason: String? = nil) {
        self.report = report
        self.next = next
        self.reason = reason
    }

    init?(written: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(written.utf8)) else {
            return nil
        }
        self = value
    }
}

/// How a run ended.
enum RoutineOutcome: String, Sendable, Codable, CaseIterable {
    /// Nothing found: the quiet end.
    case nothing
    /// Something found: the owner is called.
    case found
    /// The task's condition is met: its runs stop.
    case stopped
    /// The run could not be done.
    case failed
    /// Runs were due and none went: a line for all of them.
    case missed
}

/// What started a run.
enum RoutineTrigger: String, Sendable, Codable, CaseIterable {
    case schedule, owner, trigger
    /// The one run after runs were missed.
    case catchUp = "catch_up"
    /// Something its rule waits for happened (task 383).
    case event

    /// Begun by the routine's own rule, not by anybody's word: such a run
    /// gives way to the owner, waits for the Mac to stay awake, and goes on
    /// after an interruption.
    var isByRule: Bool {
        switch self {
        case .schedule, .catchUp, .event: true
        case .owner, .trigger: false
        }
    }
}

/// A line of `runs.jsonl`: a run, or the runs missed together.
struct RoutineRunLine: Equatable, Sendable, Codable {
    /// [place] of a run in the owner's terminal, whose output stayed there.
    static let terminalPlace = "terminal"

    var id: String
    var started: String
    var ended: String
    var by: RoutineTrigger
    var outcome: RoutineOutcome
    var report: String
    /// Why it failed or was missed: `exit 3`, `timeout`, `asleep`….
    var why: String? = nil
    /// The run's log, by id, outside the tracker.
    var log: String? = nil
    /// The session that ran it.
    var session: String? = nil
    /// The next run it set, and why when it shifted it.
    var next: String? = nil
    var nextReason: String? = nil
    /// Whether the window has shown the owner a banner of it.
    var announced: Bool = false
    /// How many lines in a row, this one included, were interrupted runs;
    /// nil on any other line (and on lines written before it).
    var interrupted: Int? = nil
    /// `terminal` for a command that ran in one (task 522): it has no log.
    var place: String? = nil
    /// What the run was for, when it was for events (task 383), and how many
    /// more there were.
    var events: [RoutineLineEvent]? = nil
    var eventsMore: Int? = nil

    enum CodingKeys: String, CodingKey {
        case id, started, ended, by, outcome, report, why, log, session, next
        case nextReason = "next_reason"
        case announced, interrupted, place, events
        case eventsMore = "events_more"
    }

    var written: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    init(
        id: String, started: String, ended: String, by: RoutineTrigger,
        outcome: RoutineOutcome, report: String, why: String? = nil, log: String? = nil,
        session: String? = nil, next: String? = nil, nextReason: String? = nil,
        announced: Bool = false, interrupted: Int? = nil, place: String? = nil
    ) {
        self.id = id
        self.started = started
        self.ended = ended
        self.by = by
        self.outcome = outcome
        self.report = report
        self.why = why
        self.log = log
        self.session = session
        self.next = next
        self.nextReason = nextReason
        self.announced = announced
        self.interrupted = interrupted
        self.place = place
    }

    init?(written: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(written.utf8)) else {
            return nil
        }
        self = value
    }
}

/// What a command said in its result file (`SAQLUME_ROUTINE_RESULT`),
/// lines of `key: value`: `outcome`, `report`, `next`, `reason`.
struct RoutineResult: Equatable, Sendable {
    var outcome: RoutineOutcome = .nothing
    var report: String? = nil
    var next: Date? = nil
    var reason: String? = nil

    /// [text] read, or nil when a key is unknown or a value wrong (the
    /// run fails `bad result`, so that a slip does not pass unseen). An
    /// empty file says nothing found.
    static func parse(_ text: String) -> RoutineResult? {
        var result = RoutineResult()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "outcome":
                guard let outcome = RoutineOutcome(rawValue: value),
                    [.nothing, .found, .stopped].contains(outcome)
                else { return nil }
                result.outcome = outcome
            case "report":
                result.report = RoutineFormat.line(value, limit: RoutineFormat.reportLimit)
            case "next":
                guard let next = RoutineFormat.moment(value) else { return nil }
                result.next = next
            case "reason":
                result.reason = RoutineFormat.line(value, limit: RoutineFormat.reasonLimit)
            default:
                return nil
            }
        }
        return result
    }
}

/// The keys of a periodic task's header, read from its document.
extension TrackerDocument {
    var routineStatus: RoutineStatus? {
        nonEmpty("status").flatMap(RoutineStatus.init(rawValue:))
    }

    /// The rule with its zone; nil when the header has none it can read.
    var routineRule: RoutineRule? {
        guard let text = nonEmpty("rule") else { return nil }
        return try? RoutineRule.parse(text, zone: nonEmpty("zone")).get()
    }

    /// The next run; `next` here is a moment, not a release's flag.
    var routineNext: Date? { nonEmpty("next").flatMap(RoutineFormat.moment) }
    var routineNextReason: String? { nonEmpty("next_reason") }
    /// The condition over the rule; nil for none or one it cannot read.
    var routineWhen: RoutineCondition? {
        nonEmpty("when").flatMap(RoutineCondition.init(rawValue:))
    }
    /// What the run does once the owner is back; nil for none or one it
    /// cannot read: as the settings say.
    var routineOnReturn: AwayReturn? {
        nonEmpty("on_return").flatMap(AwayReturn.init(rawValue:))
    }
    var routineRunner: RoutineRunner? {
        nonEmpty("runner").flatMap(RoutineRunner.init(rawValue:))
    }
    var routineCommand: String? { nonEmpty("command") }
    /// Where the command runs, as the header has it, a word this build does
    /// not know too: the print names it. Nil in the background.
    var routinePlace: String? { nonEmpty("place") }
    /// The terminal the command runs in, of a manual routine of a command;
    /// nil in the background, as for a word this build does not know.
    var routineTerminalPlace: RoutinePlace? {
        guard routineRule?.isManual == true, routineRunner == .command else { return nil }
        return routinePlace.flatMap(RoutinePlace.init(rawValue:))
    }
    /// What the helper's print of the command is taken over: the runner, the
    /// command, the text of the task's script and the command's place
    /// (`RoutineSettings.print`); nil without a runner.
    func routinePrint(script: Data?) -> String? {
        routineRunner.map {
            RoutineSettings.print(runner: $0, command: routineCommand, script: script, place: routinePlace)
        }
    }
    var routineAgent: String? { nonEmpty("agent") }
    var routineLogin: String? { nonEmpty("login") }
    var routineModel: String? { nonEmpty("model") }
    /// Nil when the header says none: `routines.run_limit` is.
    var routineLimit: Int? { nonEmpty("limit").flatMap(RoutineFormat.limit) }
    var routineRun: RoutineRunState? { nonEmpty("run").flatMap(RoutineRunState.init(written:)) }
    var routineRunProcess: ProcessIdentity? {
        nonEmpty("run_process").flatMap(ProcessIdentity.init(written:))
    }
    var routineRunReport: RoutineCommandReport? {
        nonEmpty("run_report").flatMap(RoutineCommandReport.init(written:))
    }
    /// The try a routine on events is at after a failed run: 2 for its second
    /// and last (task 383); nil otherwise.
    var routineAttempt: Int? { nonEmpty("attempt").flatMap { Int($0) } }
    /// How many runs the task has had: the counter of their ids.
    var routineRuns: Int { nonEmpty("runs").flatMap { Int($0) }.map { max(0, $0) } ?? 0 }
    /// A task added by a routine's run: that routine's key (task 426). A
    /// number, as a build before wrote it, reads as none: the move of
    /// routines apart rewrites it (`formerRoutineOrigin`).
    var routineOrigin: RoutineKey? { nonEmpty("routine").flatMap(RoutineKey.init) }
    /// The number of the routine whose run added the task, as a build
    /// before task 426 wrote it: `routine`, under `periodic` before task
    /// 393. Only the move reads it.
    var formerRoutineOrigin: Int? {
        (nonEmpty("routine") ?? nonEmpty("periodic")).flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
    }
}
