#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// A periodic task's settings, as the owner sets them in the window (task
/// 84): only the owner writes them, and the helper keeps a print of the
/// runner and the command they saved.
struct RoutineSettings: Equatable, Sendable {
    var rule: String
    var zone: String?
    var runner: RoutineRunner
    var command: String?
    var agent: String?
    var login: String?
    var model: String?
    /// In seconds; nil says none.
    var limit: Int?
    /// The condition over the rule (task 152), as given: `away`, or nil
    /// for none. No part of the command's print.
    var when: String?
    /// Whether the settings say the condition at all: the window's that do
    /// not leave it as it is, so an older window's save never takes it
    /// away; an explicit null does.
    var setsWhen = false
    /// What its run does once the owner is back, as given: a word of
    /// `AwayReturn`, nil for the setting's. Said as `when` is.
    var onReturn: String?
    var setsOnReturn = false
    /// Where the command of a manual routine runs (task 522), as given: a
    /// word of `RoutinePlace`, nil for the background. Said as `when` is.
    var place: String?
    var setsPlace = false

    init(
        rule: String, zone: String? = nil, runner: RoutineRunner, command: String? = nil,
        agent: String? = nil, login: String? = nil, model: String? = nil,
        limit: Int? = nil, when: String? = nil, setsWhen: Bool = false,
        onReturn: String? = nil, setsOnReturn: Bool = false,
        place: String? = nil, setsPlace: Bool = false
    ) {
        self.rule = rule
        // A time of day, or a moment of a routine of one run, with no zone
        // said is the Mac's: the window has no
        // name for its zone, the system has.
        let trimmed = rule.trimmingCharacters(in: .whitespaces)
        self.zone = zone ?? (trimmed.hasPrefix("at ") || trimmed.hasPrefix("once ") ? TimeZone.current.identifier : nil)
        self.runner = runner
        self.command = command
        self.agent = agent
        self.login = login
        self.model = model
        self.limit = limit
        self.when = when
        self.setsWhen = setsWhen || when != nil
        self.onReturn = onReturn
        self.setsOnReturn = setsOnReturn || onReturn != nil
        self.place = place
        self.setsPlace = setsPlace || place != nil
    }

    /// Whether the command may run in a terminal: that of a manual routine
    /// with no session after it.
    var takesPlace: Bool {
        runner == .command && (try? RoutineRule.parse(rule, zone: zone).get())?.isManual == true
    }

    /// The place a routine has with these settings, [kept] the one its
    /// header had.
    func place(keeping kept: String?) -> String? {
        guard takesPlace else { return nil }
        return setsPlace ? place : kept
    }

    /// The agents a run may be: Claude Code and Codex.
    static let agents: Set<String> = ["claude", "codex"]

    /// What is wrong with these settings, nil when nothing is.
    var refusal: String? {
        if case let .failure(error) = RoutineRule.parse(rule, zone: zone) { return error.rawValue }
        if let limit, !RoutineFormat.limitRange.contains(limit) { return "routine_limit_out_of_range" }
        if runner != .agent, (command ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            return "routine_no_command"
        }
        if runner != .command, !Self.agents.contains(agent ?? "") { return "routine_no_agent" }
        for value in [command, login, model] {
            if let value, value.contains(where: \.isNewline) { return "routine_bad_value" }
        }
        if let when, RoutineCondition(rawValue: when) == nil { return "routine_bad_value" }
        if let onReturn, AwayReturn(rawValue: onReturn) == nil { return "routine_bad_value" }
        if let place {
            if RoutinePlace(rawValue: place) == nil { return "routine_bad_value" }
            if !takesPlace { return "routine_place_needs_manual_command" }
        }
        return nil
    }

    /// The print of what a run executes: the runner, the command, the text
    /// of the task's script, `run.sh` in its folder, when it has one: a
    /// script changed past the window is a command changed (task 84, the
    /// owner's answer to question 20); and the command's place.
    static func print(runner: RoutineRunner, command: String?, script: Data?, place: String?) -> String {
        print(runner: runner, command: command, scriptPrint: script.map(scriptPrint), place: place)
    }

    /// The print as [print]'s with the script's own print [scriptPrint]
    /// (`scriptPrint(_:)`), as the window sends the one it showed. With no
    /// [place] it is what it was before task 522, so that an Allow given
    /// then stays. The two terminals are one to it: a terminal has the
    /// owner's network and folders, whichever it is. A word this build does
    /// not know stands as it is and waits for the Allow.
    static func print(runner: RoutineRunner, command: String?, scriptPrint: String?, place: String?) -> String {
        let placed = place.map { RoutinePlace(rawValue: $0) == nil ? "\nplace " + $0 : "\nterminal" }
        return runner.rawValue + "\n" + (command ?? "") + (scriptPrint.map { "\nscript " + $0 } ?? "")
            + (placed ?? "")
    }

    /// The print of the text of a script: its SHA-256, in hex.
    static func scriptPrint(_ script: Data) -> String {
        SHA256.hash(data: script).map { String(format: "%02x", $0) }.joined()
    }

    /// The script of the task in [folder] of [project], nil when it has none.
    static func script(project: String, folder: String) -> Data? {
        FileManager.default.contents(
            atPath: SaqlumeFolder.path(of: folder, in: project) + "/" + RoutineFormat.scriptFile)
    }

    /// Why a new rule of these may not be set at [now]: its moment has passed,
    /// or it runs more often than every [least] seconds. A rule a routine has
    /// already is not asked.
    func newRuleRefusal(now: Date, least: Int) -> TrackerRefusal? {
        if let rule = try? RoutineRule.parse(rule, zone: zone).get(), rule.isMoreOften(than: least) {
            return .routineTooOften(least: least)
        }
        return pastRefusal(now: now).map(TrackerRefusal.badRoutine)
    }

    /// Why these settings may not be set at [now]: a rule of one run whose
    /// moment is not after it (task 393); nil when they may.
    func pastRefusal(now: Date) -> String? {
        guard let rule = try? RoutineRule.parse(self.rule, zone: zone).get(), rule.isPast(now: now) else {
            return nil
        }
        return RoutineRuleError.past.rawValue
    }

    /// What is wrong with [script] a session gives with these settings, nil
    /// when nothing is.
    func scriptRefusal(_ script: String) -> String? {
        if runner == .agent { return "routine_script_needs_command" }
        if script.utf8.count > RoutineFormat.scriptLimit { return "routine_script_too_long" }
        if script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || script.contains("\0") {
            return "routine_bad_value"
        }
        return nil
    }
}

/// A change of a periodic task (task 84, «Кто что пишет»): the owner's
/// from the window, the helper's from its schedule. Each is one commit.
enum RoutineChange: Equatable, Sendable {
    // The owner's.
    /// The owner's settings; [allowing] is the print of the task's script
    /// the owner read and allowed (`RoutineSettings.scriptPrint`), nil when
    /// they read none, and the script then waits for their Allow.
    case settings(RoutineSettings, allowing: String? = nil)
    /// The next run once, and why.
    case nextOnce(Date, reason: String?)
    case pause
    /// Goes on from a pause or a stop, its next run [next].
    case resume(next: Date?)
    /// A routine of one run gets a new moment (task 393): the rule
    /// [rule] (`once YYYY-MM-DD HH:MM`) in [zone], its next run at it, a
    /// stopped one open again. Its command's print is not touched.
    case onceAt(rule: String, zone: String?)
    /// `done` or `dropped`: a run going on is stopped by the helper and
    /// ends `closed by owner`; the task goes into the archive after it.
    case close(RoutineStatus)

    // The helper's.
    case arm(Date)
    /// A run begins, or enters another phase of its own.
    case begin(RoutineBegin, process: ProcessIdentity?)
    /// A command of `command_then_agent` found something: its report, and
    /// the memory it leaves for the session ([state]).
    case handOver(RoutineBegin, RoutineCommandReport, state: Data? = nil)
    /// The session [holder] took run [run] (`take_task` in `launching`).
    case took(run: String, holder: String, process: ProcessIdentity?)
    /// Run [run] ended: its line, the header, the memory and a feed entry.
    /// [begun] is a run that fails as it begins (`command changed`): its
    /// counter and missed line come in the same commit, and no `run` is
    /// looked for.
    case finish(run: String, RoutineFinish, state: Data?, note: RoutineRunNote?, begun: RoutineBegin? = nil)
    /// The window showed the banners of these lines, and of every line up
    /// to [through] (`<number>-<count>`): one banner says them all.
    case announced([String], through: String? = nil)
}

extension RoutineChange {
    /// What the change did, for the tracker's commit.
    var summary: String {
        switch self {
        case .settings: "routine settings saved"
        case let .nextOnce(next, _): "next run once at \(RoutineFormat.stamp(next, zone: .current))"
        case .pause: "paused"
        case .resume: "resumed"
        case let .onceAt(rule, _): "set to run \(rule)"
        case let .close(status): "is \(status.rawValue)"
        case .arm: "next run set"
        case let .begin(begin, _): "run \(begin.run.id) \(begin.run.phase.rawValue)"
        case let .handOver(begin, _, _): "run \(begin.run.id) handed to a session"
        case let .took(run, _, _): "run \(run) taken"
        case let .finish(run, finish, _, _, _): "run \(run) \(finish.line.outcome.rawValue)"
        case .announced: "runs announced"
        }
    }
}

extension TrackerDesk {
    /// Live routine [key]'s item, refused when there is none.
    func routineItem(_ key: RoutineKey) throws -> TrackerItem {
        guard let item = current.routine(key) else { throw TrackerRefusal.notRoutine(key) }
        return item
    }

    /// A routine's file and header, refused when there is no such live one.
    func routineDocument(_ key: RoutineKey) throws -> (item: TrackerItem, file: String, text: String, doc: TrackerDocument) {
        let item = try routineItem(key)
        let file = fileOf(item)
        let text = try read(file)
        let doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.routineHeaderBroken(key) }
        return (item, file, text, doc)
    }

    /// [text] as a new routine's key: one by the rules (`RoutineKey`) no
    /// live or closed routine has (task 426), nor a task, open or closed,
    /// names as the routine whose run added it: one forgotten leaves its
    /// tasks, and they would read as the new one's (Т2).
    func freshRoutineKey(_ text: String) throws -> RoutineKey {
        switch RoutineKey.problem(text) {
        case .bad: throw TrackerRefusal.routineBadKey(text)
        case .reserved: throw TrackerRefusal.routineKeyReserved(text)
        case nil: break
        }
        let key = RoutineKey(text)!
        if current.routine(key) != nil || current.routineArchive?.row(key) != nil
            || exists(absolute(RoutineScan.folder(of: key)))
            || current.items.contains(where: { $0.routineOrigin == key })
            || current.archive?.rows.contains(where: { $0.routine == key }) == true
        {
            throw TrackerRefusal.routineKeyTaken(key)
        }
        return key
    }

    /// The owner's new routine under [key], in `.saqlume/routines/<key>/`;
    /// its history begins empty, or with [firstNote] of a session's. It takes
    /// no number and no place among the tasks (task 426), and no stage mark:
    /// it goes by no stages.
    func addRoutine(
        key wanted: String, title: String, body: String?, settings: RoutineSettings,
        firstNote: TrackerNote? = nil, script: String? = nil
    ) throws {
        let key = try freshRoutineKey(wanted)
        let settings = limited(settings)
        if let refusal = settings.refusal { throw TrackerRefusal.badRoutine(refusal) }
        if let refusal = settings.newRuleRefusal(now: now, least: leastInterval) {
            throw refusal
        }
        if let script, let refusal = settings.scriptRefusal(script) { throw TrackerRefusal.badRoutine(refusal) }
        try beginHome()
        var fields: [(String, String?)] = [("status", RoutineStatus.open.rawValue)]
        // A new file names only what its runner uses.
        fields += Self.settingFields(settings).filter { $0.1 != nil }
        // Counted here and not by the first tick: a time of day that came
        // in between would be passed over until the next day or month.
        if let rule = try? RoutineRule.parse(settings.rule, zone: settings.zone).get(),
            let next = rule.next(after: now)
        {
            fields.append(("next", RoutineFormat.stamp(next, zone: writingZone)))
        }
        fields.append(("runs", "0"))
        let folder = try makeRoutineFolder(
            key: key, title: title, body: body, firstNote: firstNote ?? .created, fields: fields)
        try commit("", file: folder + "/" + RoutineFormat.runsFile, folder: folder)
        if let script { try commit(script, file: folder + "/" + RoutineFormat.scriptFile, folder: folder) }
    }

    /// `.saqlume` with its history, for a routine or the queues that are the
    /// first thing in it (task 616); no tracker is made for them. What it makes
    /// a refusal of the change takes back (`madeHome`).
    func beginHome() throws {
        guard !current.exists else { return }
        // A link by that name may lead to a history, and is refused all the
        // same (`makeHome`): it is somebody else's.
        if SaqlumeFolder.isThere(project), TrackerHistory.hasCommits(history) { return }
        madeHome = try makeHome()
        try startTrackerHistory()
        homePrepared = true
        current = scanned()
    }

    /// `settings` with the limit they do not name.
    private func limited(_ settings: RoutineSettings) -> RoutineSettings {
        var settings = settings
        settings.limit = settings.limit ?? tuned()[.routineLimit] * 60
        return settings
    }

    /// The shortest interval a new rule may have, in seconds.
    var leastInterval: Int { tuned()[.routineInterval] * 60 }

    static func settingFields(_ settings: RoutineSettings) -> [(String, String?)] {
        let rule = (try? RoutineRule.parse(settings.rule, zone: settings.zone).get())
        // A manual one waits for no absence: the condition and the way of a
        // return go, said or not (task 522).
        let manual = rule?.isManual == true
        // Added one by one: Swift 6.1 gives up on the sum as one expression.
        var fields: [(String, String?)] = [
            ("rule", rule?.text ?? settings.rule), ("zone", rule?.zone),
            ("runner", settings.runner.rawValue),
            ("command", settings.runner == .agent ? nil : settings.command),
            ("agent", settings.runner == .command ? nil : settings.agent),
            ("login", settings.runner == .command ? nil : settings.login),
            ("model", settings.runner == .command ? nil : settings.model),
            ("limit", settings.limit.map(RoutineFormat.limitText)),
        ]
        if settings.setsWhen || manual { fields.append(("when", manual ? nil : settings.when)) }
        if settings.setsOnReturn || manual { fields.append(("on_return", manual ? nil : settings.onReturn)) }
        // A schedule and a session run in no terminal (task 522).
        let takesPlace = settings.takesPlace
        if settings.setsPlace || !takesPlace { fields.append(("place", takesPlace ? settings.place : nil)) }
        return fields
    }

    /// Writes [settings] into the header [doc] of a periodic task in
    /// [status]: the owner's from the window, or an edit they accepted, at
    /// [now]; the next run is written in [zone].
    static func apply(
        _ settings: RoutineSettings, to doc: inout TrackerDocument, status: RoutineStatus, now: Date,
        zone: TimeZone
    ) {
        let before = (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
        let wasOnEvents = doc.routineRule?.events != nil
        for (key, value) in settingFields(settings) { doc.set(key, value) }
        // A new rule counts the next run from now, unless the owner set one
        // once with a reason; the same rule keeps the next run, one set once
        // with no reason too (review round 1). Counted here and not by the
        // next tick, as a new task's is.
        let ruleChanged = before != (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
        // The second try was of the rule before (task 383).
        if ruleChanged { doc.set("attempt", nil) }
        // Run by hand from now on: no next run, and nothing to pause or stop
        // it for (task 522).
        if ruleChanged, doc.routineRule?.isManual == true {
            if status == .paused || status == .stopped { doc.set("status", RoutineStatus.open.rawValue) }
            doc.set("next", nil)
            doc.set("next_reason", nil)
            return
        }
        // A new rule of one run: its moment is the next run, whatever was
        // set once for the rule before, and a stopped one waits for it again
        // (task 393).
        if ruleChanged, let rule = doc.routineRule, rule.isOnce {
            if status == .stopped { doc.set("status", RoutineStatus.open.rawValue) }
            let waits = status == .open || status == .stopped
            doc.set("next", waits ? rule.next(after: now).map { RoutineFormat.stamp($0, zone: zone) } : nil)
            doc.set("next_reason", nil)
            return
        }
        // On events from now on: a moment asked for by the rule before is none
        // of this one's, with a reason or without.
        if ruleChanged, doc.routineRule?.events != nil {
            doc.set("next", nil)
            doc.set("next_reason", nil)
            return
        }
        // And a moment asked for about an event is none of a schedule's.
        if ruleChanged, wasOnEvents {
            doc.set("next", nil)
            doc.set("next_reason", nil)
        }
        if ruleChanged, status == .open, doc.routineRun == nil, doc.routineNextReason == nil {
            doc.set("next", doc.routineRule.flatMap { $0.next(after: now) }.map { RoutineFormat.stamp($0, zone: zone) })
        }
    }

    /// Takes from [doc] a run that has done nothing yet: one waiting till the
    /// owner is away, or for a window to start its session, no command before
    /// it having handed anything over. It goes without a line.
    static func dropUnbegunRun(_ doc: inout TrackerDocument) {
        switch doc.routineRun?.phase {
        case .away: doc.set("run", nil)
        case .waiting where doc.routineRunReport == nil: doc.set("run", nil)
        default: break
        }
    }

    /// Whether [settings] change the rule or zone of [doc]: a rule of one
    /// run in the past is refused only then, so that the owner's Allow and
    /// an edit of a run that has passed its moment still save (task 393).
    static func changesRule(_ settings: RoutineSettings, of doc: TrackerDocument) -> Bool {
        let rule = (try? RoutineRule.parse(settings.rule, zone: settings.zone).get())
        return (rule?.text ?? settings.rule, rule?.zone) != (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
    }

    /// What a change of the rule or zone to [settings] needs of [doc], of
    /// the owner's or an edit they accept (task 393): no rule of one run in
    /// the past, and no run going — the run's end reads the rule, and a new
    /// one under it would decide by it. A run that has done nothing yet
    /// goes, as a pause takes it ([dropUnbegunRun]). Settings that keep
    /// the rule need nothing: the owner's Allow of a routine that has passed
    /// its moment saves.
    func checkRuleChange(_ settings: RoutineSettings, of doc: inout TrackerDocument, key number: RoutineKey) throws {
        guard Self.changesRule(settings, of: doc) else { return }
        if let refusal = settings.newRuleRefusal(now: now, least: leastInterval) {
            throw refusal
        }
        Self.dropUnbegunRun(&doc)
        guard doc.routineRun == nil else { throw TrackerRefusal.routineRunning(number) }
    }

    /// Refuses a change of the schedule of a manual routine [doc]: it has
    /// none (task 522).
    private static func refuseManual(_ doc: TrackerDocument) throws {
        if doc.routineRule?.isManual == true { throw TrackerRefusal.badRoutine("routine_manual") }
    }

    /// Closes the header [doc] as [closed] at [now]: an edit waiting goes
    /// with it (task 334), no next run is left. The owner's Close and a
    /// routine of one run that found nothing (task 393) close alike.
    private func close(_ doc: inout TrackerDocument, as closed: RoutineStatus, entries: inout [TrackerEntry]) {
        if let open = doc.openEdit {
            var states = doc.offers
            states[open] = .lapsed
            doc.setOffers(states)
            entries.append(entry(note: .editEnded(RoutineEditOutcome(edit: open, end: .lapsed))))
        }
        doc.set("status", closed.rawValue)
        doc.set("closed", TrackerDesk.stamp(now, zone: writingZone))
        doc.set("next", nil)
        doc.set("next_reason", nil)
    }

    /// Makes [change] of routine [key]; false when nothing was to be
    /// written.
    func performRoutine(_ number: RoutineKey, _ change: RoutineChange) throws -> Bool {
        var (item, file, text, doc) = try routineDocument(number)
        guard let status = doc.routineStatus else { throw TrackerRefusal.routineHeaderBroken(number) }
        let zone = writingZone
        var entries: [TrackerEntry] = []
        var archive = false

        switch change {
        case let .settings(settings, _):
            guard !status.isClosed else { throw TrackerRefusal.routineClosed(number) }
            if let refusal = settings.refusal { throw TrackerRefusal.badRoutine(refusal) }
            try checkRuleChange(settings, of: &doc, key: number)
            Self.apply(limited(settings), to: &doc, status: status, now: now, zone: zone)
        case let .nextOnce(next, reason):
            guard status == .open else { throw TrackerRefusal.routineNotOpen(number) }
            try Self.refuseManual(doc)
            // Its moment is its rule: a new one is a new rule (task 393).
            if doc.routineRule?.isOnce == true { throw TrackerRefusal.badRoutine("routine_once_is_rule") }
            // A run going on sets the next run as it ends: one set once now
            // would be lost.
            guard doc.routineRun == nil else { throw TrackerRefusal.routineRunning(number) }
            guard RoutineRule.shiftAllowed(next, now: now) else { throw TrackerRefusal.badRoutine("routine_shift_out_of_range") }
            let line = reason.map { RoutineFormat.line($0, limit: RoutineFormat.reasonLimit) }
            let said = line?.isEmpty == false ? line : nil
            let stamp = RoutineFormat.stamp(next, zone: zone)
            doc.set("next", stamp)
            doc.set("next_reason", said)
            entries.append(entry(note: .nextRunOnce(at: stamp, reason: said)))
        case .pause:
            guard status == .open else { throw TrackerRefusal.routineNotOpen(number) }
            try Self.refuseManual(doc)
            doc.set("status", RoutineStatus.paused.rawValue)
            doc.set("next", nil)
            doc.set("next_reason", nil)
            doc.set("attempt", nil)
            // A run waiting till the owner is away, or for a window, has not
            // begun: paused, it would start all the same (tasks 152 and 383).
            Self.dropUnbegunRun(&doc)
        case let .resume(next):
            guard status == .paused || status == .stopped else { throw TrackerRefusal.routineNotOpen(number) }
            try Self.refuseManual(doc)
            // A routine of one run that ran goes on only at a new moment.
            if status == .stopped, doc.routineRule?.isOnce == true {
                throw TrackerRefusal.badRoutine("routine_once_needs_time")
            }
            // By the rule from now: the pause is no missed run. Counted from
            // the header as it stands, paused or stopped.
            let resumed = next ?? RoutineTask(doc, key: number).flatMap { RoutineBook.resume($0, now: now) }
            doc.set("status", RoutineStatus.open.rawValue)
            doc.set("next", resumed.map { RoutineFormat.stamp($0, zone: zone) })
            doc.set("next_reason", nil)
        case let .onceAt(rule, ruleZone):
            guard !status.isClosed else { throw TrackerRefusal.routineClosed(number) }
            guard doc.routineRun == nil else { throw TrackerRefusal.routineRunning(number) }
            guard doc.routineRule?.isOnce == true else { throw TrackerRefusal.badRoutine("routine_not_once") }
            let read: RoutineRule
            switch RoutineRule.parse(rule, zone: ruleZone ?? TimeZone.current.identifier) {
            case .success(let parsed): read = parsed
            case .failure(let error): throw TrackerRefusal.badRoutine(error.rawValue)
            }
            guard read.isOnce else { throw TrackerRefusal.badRoutine("routine_not_once") }
            guard !read.isPast(now: now), let moment = read.onceMoment else {
                throw TrackerRefusal.badRoutine(RoutineRuleError.past.rawValue)
            }
            doc.set("rule", read.text)
            doc.set("zone", read.zone)
            if status == .stopped { doc.set("status", RoutineStatus.open.rawValue) }
            doc.set("next", status == .paused ? nil : RoutineFormat.stamp(moment, zone: zone))
            doc.set("next_reason", nil)
        case let .close(closed):
            guard closed.isClosed else { throw TrackerRefusal.badRoutine("routine_bad_status") }
            guard !status.isClosed else { return false }
            close(&doc, as: closed, entries: &entries)
            if doc.routineRun?.phase == .away { doc.set("run", nil) }
            archive = doc.routineRun == nil
        case let .arm(next):
            // A next time not yet set, or one passed while its command waits
            // for the owner's Allow; never one still ahead, which the owner
            // may have set meanwhile.
            guard status == .open, doc.routineRun == nil, (doc.routineNext.map { $0 <= now } ?? true)
            else { return false }
            doc.set("next", RoutineFormat.stamp(next, zone: zone))
        case let .begin(begin, process):
            if let going = doc.routineRun, going.id != begin.run.id {
                throw TrackerRefusal.routineRunning(number)
            }
            guard !status.isClosed else { throw TrackerRefusal.routineClosed(number) }
            doc.set("run", begin.run.written(zone: zone))
            doc.set("runs", String(begin.runs))
            doc.set("next_reason", nil)
            // A run waiting in phase `away` keeps its due in `run`: an old
            // window would show the next as overdue all day (task 152).
            if begin.run.phase == .away { doc.set("next", nil) }
            if begin.run.phase == .command { doc.set("run_process", process?.written) }
            if let missed = begin.missed { try appendRun(missed, item: item) }
        case let .handOver(begin, report, state):
            guard let going = doc.routineRun, going.id == begin.run.id, going.phase == .command else {
                throw TrackerRefusal.routineNotRunning(number)
            }
            doc.set("run", begin.run.written(zone: zone))
            doc.set("run_process", nil)
            doc.set("run_report", report.written)
            // The command's memory is the task's as at a run's end: the
            // session reads it, and what it finds is not found again.
            if let state, RoutineFormat.isState(state) {
                try commit(String(decoding: state, as: UTF8.self), file: item.folder + "/" + RoutineFormat.stateFile, folder: item.folder)
            }
        case let .took(run, holder, process):
            guard let going = doc.routineRun, going.id == run, going.phase == .launching else {
                throw TrackerRefusal.routineNotRunning(number)
            }
            doc.set("run", going.entering(.agent, at: now).written(zone: zone))
            doc.set("session", holder)
            doc.set("session_process", process?.written)
        case let .finish(run, finish, state, note, begun):
            if let begun {
                guard doc.routineRun == nil else { throw TrackerRefusal.routineRunning(number) }
                doc.set("runs", String(begun.runs))
                if let missed = begun.missed { try appendRun(missed, item: item) }
            } else {
                guard let going = doc.routineRun, going.id == run else {
                    throw TrackerRefusal.routineNotRunning(number)
                }
            }
            try appendRun(finish.line, item: item)
            // The link the move apart left at its old place for this run's
            // command goes with the run (task 426).
            dropRoutineSwapLinks(ending: item.routineKey)
            let closedMeanwhile = status.isClosed
            // Paused since the end was decided (a command takes up to 30 s to
            // stop): the pause stands, with no next (task 152).
            let pausedMeanwhile = status == .paused && finish.status == .open
            // A routine of one run that found nothing closes as the owner's
            // Close does, then goes into the archive (task 393).
            let closesNow = !closedMeanwhile && finish.status.isClosed
            if !closedMeanwhile, !pausedMeanwhile { doc.set("status", finish.status.rawValue) }
            doc.set("next", pausedMeanwhile ? nil : finish.next.map { RoutineFormat.stamp($0, zone: zone) })
            doc.set("next_reason", pausedMeanwhile ? nil : finish.nextReason)
            doc.set("attempt", status == .open && finish.status == .open ? finish.attempt.map(String.init) : nil)
            for key in ["run", "run_process", "run_report", "session", "session_process"] { doc.set(key, nil) }
            if closesNow { close(&doc, as: finish.status, entries: &entries) }
            // The next run of an interrupted one waits in phase `away`, only
            // while the task is still open as the commit reads it: a pause or
            // a close pressed during the stop wins (task 152).
            if let then = finish.then, status == .open {
                doc.set("run", then.run.written(zone: zone))
                doc.set("runs", String(then.runs))
            }
            if let state, RoutineFormat.isState(state) {
                try commit(String(decoding: state, as: UTF8.self), file: item.folder + "/" + RoutineFormat.stateFile, folder: item.folder)
            }
            if let note { entries.append(entry(note: .run(note))) }
            archive = closedMeanwhile || closesNow
        case let .announced(ids, through):
            let wanted = Set(ids)
            let last = through.flatMap(RoutineFormat.runCount)
            let path = item.folder + "/" + RoutineFormat.runsFile
            let history = (try? read(path)) ?? ""
            var changed = false
            let lines = history.split(separator: "\n").map { raw -> String in
                guard var line = RoutineRunLine(written: String(raw)), !line.announced,
                    wanted.contains(line.id)
                        || last.map { last in RoutineFormat.runCount(line.id).map { $0 <= last } ?? false } == true
                else { return String(raw) }
                line.announced = true
                changed = true
                return line.written
            }
            guard changed else { return false }
            try commit(lines.joined(separator: "\n") + "\n", file: path, folder: item.folder)
            return true
        }

        var out = TrackerFormat.replacingHeader(in: text, with: doc)
        for one in entries { out = TrackerFormat.appending(one, to: out) }
        guard out != text else { return false }
        try commit(out, file: file, folder: item.folder)
        if archive {
            current = scanned()
            item = try routineItem(number)
            try archiveClosedRoutine(item)
        }
        return true
    }

    /// Writes [line] after the history of [item], the oldest lines gone past
    /// the history's length.
    private func appendRun(_ line: RoutineRunLine, item: TrackerItem) throws {
        let path = item.folder + "/" + RoutineFormat.runsFile
        let history = (try? read(path)) ?? ""
        try commit(RoutineFormat.appending(line, to: history, keeping: tuned()[.routineHistory]), file: path, folder: item.folder)
    }

    /// The history of routine [key], oldest first.
    func routineRuns(_ key: RoutineKey) -> [RoutineRunLine] {
        guard let item = current.routine(key),
            let history = try? read(item.folder + "/" + RoutineFormat.runsFile)
        else { return [] }
        return RoutineFormat.runs(in: history)
    }

    /// The memory of routine [key], nil for none.
    func routineState(_ key: RoutineKey) -> Data? {
        guard let item = current.routine(key) else { return nil }
        return FileManager.default.contents(atPath: absolute(item.folder + "/" + RoutineFormat.stateFile))
    }

    /// The header of routine [key] as its file has it now.
    func routineHeader(_ key: RoutineKey) -> TrackerDocument? {
        guard let item = current.routine(key), let text = try? read(fileOf(item)) else { return nil }
        let doc = TrackerFormat.parse(text)
        return doc.headerBroken ? nil : doc
    }
}
