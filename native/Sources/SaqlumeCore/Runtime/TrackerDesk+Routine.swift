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
    var limit: Int = RoutineFormat.defaultLimit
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

    init(
        rule: String, zone: String? = nil, runner: RoutineRunner, command: String? = nil,
        agent: String? = nil, login: String? = nil, model: String? = nil,
        limit: Int = RoutineFormat.defaultLimit, when: String? = nil, setsWhen: Bool = false,
        onReturn: String? = nil, setsOnReturn: Bool = false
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
    }

    /// The agents a run may be: Claude Code and Codex.
    static let agents: Set<String> = ["claude", "codex"]

    /// What is wrong with these settings, nil when nothing is.
    var refusal: String? {
        if case let .failure(error) = RoutineRule.parse(rule, zone: zone) { return error.rawValue }
        if !RoutineFormat.limitRange.contains(limit) { return "routine_limit_out_of_range" }
        if runner != .agent, (command ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            return "routine_no_command"
        }
        if runner != .command, !Self.agents.contains(agent ?? "") { return "routine_no_agent" }
        for value in [command, login, model] {
            if let value, value.contains(where: \.isNewline) { return "routine_bad_value" }
        }
        if let when, RoutineCondition(rawValue: when) == nil { return "routine_bad_value" }
        if let onReturn, AwayReturn(rawValue: onReturn) == nil { return "routine_bad_value" }
        return nil
    }

    /// The print of what a run executes: the runner, the command and the
    /// text of the task's script, `run.sh` in its folder, when it has one: a
    /// script changed past the window is a command changed (task 84, the
    /// owner's answer to question 20).
    static func print(runner: RoutineRunner, command: String?, script: Data?) -> String {
        print(runner: runner, command: command, scriptPrint: script.map(scriptPrint))
    }

    /// The print as [print]'s with the script's own print [scriptPrint]
    /// (`scriptPrint(_:)`), as the window sends the one it showed.
    static func print(runner: RoutineRunner, command: String?, scriptPrint: String?) -> String {
        runner.rawValue + "\n" + (command ?? "") + (scriptPrint.map { "\nscript " + $0 } ?? "")
    }

    /// The print of the text of a script: its SHA-256, in hex.
    static func scriptPrint(_ script: Data) -> String {
        SHA256.hash(data: script).map { String(format: "%02x", $0) }.joined()
    }

    /// The script of the task in [folder] of [project], nil when it has none.
    static func script(project: String, folder: String) -> Data? {
        FileManager.default.contents(
            atPath: project + "/" + TrackerScan.folderName + "/" + folder + "/" + RoutineFormat.scriptFile)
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
    /// A periodic task's file and header, refused for any other item.
    func routineDocument(_ number: Int) throws -> (item: TrackerItem, file: String, text: String, doc: TrackerDocument) {
        let item = try item(number)
        guard item.isRoutine else { throw TrackerRefusal.notRoutine(number) }
        let file = fileOf(item)
        let text = try read(file)
        let doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(number) }
        return (item, file, text, doc)
    }

    /// The owner's new periodic task, after [after] among the items outside
    /// epics or last; its history begins empty, or with [firstNote] of a
    /// session's. No stage mark: it goes by no stages.
    func addRoutine(
        title: String, body: String?, settings: RoutineSettings, after: Int?, slug: String?,
        firstNote: TrackerNote? = nil, script: String? = nil
    ) throws {
        if let refusal = settings.refusal { throw TrackerRefusal.badRoutine(refusal) }
        if let refusal = settings.pastRefusal(now: now) { throw TrackerRefusal.badRoutine(refusal) }
        if let script, let refusal = settings.scriptRefusal(script) { throw TrackerRefusal.badRoutine(refusal) }
        let number = try freshNumber()
        let place = try placement(in: siblings(epic: nil), after: after, atEnd: true)
        try renumber(place.renumber)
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
        let folder = try makeItem(
            number: number, title: title, body: body, parent: "", order: place.order, kind: .routine,
            firstNote: firstNote ?? .created, slug: slug, fields: fields)
        try commit("", file: folder + "/" + RoutineFormat.runsFile, folder: folder)
        if let script { try commit(script, file: folder + "/" + RoutineFormat.scriptFile, folder: folder) }
    }

    static func settingFields(_ settings: RoutineSettings) -> [(String, String?)] {
        let rule = (try? RoutineRule.parse(settings.rule, zone: settings.zone).get())
        return [
            ("rule", rule?.text ?? settings.rule), ("zone", rule?.zone),
            ("runner", settings.runner.rawValue),
            ("command", settings.runner == .agent ? nil : settings.command),
            ("agent", settings.runner == .command ? nil : settings.agent),
            ("login", settings.runner == .command ? nil : settings.login),
            ("model", settings.runner == .command ? nil : settings.model),
            ("limit", RoutineFormat.limitText(settings.limit)),
        ] + (settings.setsWhen ? [("when", settings.when)] : [])
            + (settings.setsOnReturn ? [("on_return", settings.onReturn)] : [])
    }

    /// Writes [settings] into the header [doc] of a periodic task in
    /// [status]: the owner's from the window, or an edit they accepted, at
    /// [now]; the next run is written in [zone].
    static func apply(
        _ settings: RoutineSettings, to doc: inout TrackerDocument, status: RoutineStatus, now: Date,
        zone: TimeZone
    ) {
        let before = (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
        for (key, value) in settingFields(settings) { doc.set(key, value) }
        // A new rule counts the next run from now, unless the owner set one
        // once with a reason; the same rule keeps the next run, one set once
        // with no reason too (review round 1). Counted here and not by the
        // next tick, as a new task's is.
        let ruleChanged = before != (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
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
        if ruleChanged, status == .open, doc.routineRun == nil, doc.routineNextReason == nil {
            doc.set("next", doc.routineRule.flatMap { $0.next(after: now) }.map { RoutineFormat.stamp($0, zone: zone) })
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
    /// one under it would decide by it. A run waiting till the owner is
    /// away has not begun and goes, as a pause takes it. Settings that keep
    /// the rule need nothing: the owner's Allow of a routine that has passed
    /// its moment saves.
    func checkRuleChange(_ settings: RoutineSettings, of doc: inout TrackerDocument, number: Int) throws {
        guard Self.changesRule(settings, of: doc) else { return }
        if let refusal = settings.pastRefusal(now: now) { throw TrackerRefusal.badRoutine(refusal) }
        if let going = doc.routineRun {
            guard going.phase == .away else { throw TrackerRefusal.routineRunning(number) }
            doc.set("run", nil)
        }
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

    /// Makes [change] of periodic task [number]; false when nothing was to
    /// be written.
    func performRoutine(_ number: Int, _ change: RoutineChange) throws -> Bool {
        var (item, file, text, doc) = try routineDocument(number)
        guard let status = doc.routineStatus else { throw TrackerRefusal.headerBroken(number) }
        let zone = writingZone
        var entries: [TrackerEntry] = []
        var archive = false

        switch change {
        case let .settings(settings, _):
            guard !status.isClosed else { throw TrackerRefusal.routineClosed(number) }
            if let refusal = settings.refusal { throw TrackerRefusal.badRoutine(refusal) }
            try checkRuleChange(settings, of: &doc, number: number)
            Self.apply(settings, to: &doc, status: status, now: now, zone: zone)
        case let .nextOnce(next, reason):
            guard status == .open else { throw TrackerRefusal.routineNotOpen(number) }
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
            doc.set("status", RoutineStatus.paused.rawValue)
            doc.set("next", nil)
            doc.set("next_reason", nil)
            // A run waiting till the owner is away has not begun: it goes
            // without a line (task 152).
            if doc.routineRun?.phase == .away { doc.set("run", nil) }
        case let .resume(next):
            guard status == .paused || status == .stopped else { throw TrackerRefusal.routineNotOpen(number) }
            // A routine of one run that ran goes on only at a new moment.
            if status == .stopped, doc.routineRule?.isOnce == true {
                throw TrackerRefusal.badRoutine("routine_once_needs_time")
            }
            // By the rule from now: the pause is no missed run. Counted from
            // the header as it stands, paused or stopped.
            let resumed = next ?? RoutineTask(doc, number: number).flatMap { RoutineBook.resume($0, now: now) }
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
            item = try self.item(number)
            lastArchived = try archiveClosed([item], workflow: nil)
        }
        return true
    }

    /// Writes [line] after the history of [item], the oldest lines gone past
    /// the history's length.
    private func appendRun(_ line: RoutineRunLine, item: TrackerItem) throws {
        let path = item.folder + "/" + RoutineFormat.runsFile
        let history = (try? read(path)) ?? ""
        try commit(RoutineFormat.appending(line, to: history), file: path, folder: item.folder)
    }

    /// The history of periodic task [number], oldest first.
    func routineRuns(_ number: Int) -> [RoutineRunLine] {
        guard let item = current.item(number), item.isRoutine,
            let history = try? read(item.folder + "/" + RoutineFormat.runsFile)
        else { return [] }
        return RoutineFormat.runs(in: history)
    }

    /// The memory of periodic task [number], nil for none.
    func routineState(_ number: Int) -> Data? {
        guard let item = current.item(number), item.isRoutine else { return nil }
        return FileManager.default.contents(atPath: absolute(item.folder + "/" + RoutineFormat.stateFile))
    }

    /// The header of periodic task [number] as its file has it now.
    func routineHeader(_ number: Int) -> TrackerDocument? {
        guard let item = current.item(number), item.isRoutine, let text = try? read(fileOf(item)) else { return nil }
        let doc = TrackerFormat.parse(text)
        return doc.headerBroken ? nil : doc
    }
}

// MARK: - Routines' files renamed (task 393)

extension TrackerDesk {
    /// The commit that renames routines' files.
    static let routineFilesRenamed = "Rename periodic tasks to routines"

    /// A live routine whose file is still `periodic.md`.
    func hasFormerRoutineFiles() -> Bool {
        current.items.contains { $0.isRoutine && $0.formerFile }
    }

    /// Renames each live routine's `periodic.md` to `routine.md`, in one
    /// commit of the tracker; a run going is no matter, for it lives in the
    /// header and not in the file's name. With `routine.md` there already,
    /// `periodic.md` goes only when the two are the same routine's (title
    /// and `created`): a rename cut short. Else `routine.md` is a file a
    /// build before let a session put there, and moves aside to
    /// `routine-2.md` (or the next free number) in the same commit. A
    /// rename that fails is logged and leaves the folder as it was: its old
    /// name reads as before, and the next preparation tries again. A commit
    /// git refuses is owed, as any.
    func renameFormerRoutineFiles() {
        let items = current.items.filter { $0.isRoutine && $0.formerFile }
        guard !items.isEmpty else { return }
        var renamed = false
        for item in items {
            let folder = absolute(item.folder)
            let former = folder + "/" + RoutineFormat.formerFile
            let file = folder + "/" + RoutineFormat.file
            if exists(file) {
                if Self.sameRoutine(former, file) {
                    if unlink(former) == 0 || errno == ENOENT { renamed = true } else { logRenameFailure(item) }
                    continue
                }
                guard let aside = Self.freeAsideName(in: folder), renameRoutineFile(file, aside) else {
                    logRenameFailure(item)
                    continue
                }
                renamed = true
            }
            if renameRoutineFile(former, file) { renamed = true } else { logRenameFailure(item) }
        }
        guard renamed else { return }
        do {
            try historyCommit(Self.routineFilesRenamed)
        } catch {
            unsaved = unsaved ?? Self.routineFilesRenamed
            Self.log.error(
                "The tracker's history could not commit: \(String(describing: error), privacy: .public)")
        }
        current = scanned()
    }

    private func renameRoutineFile(_ from: String, _ to: String) -> Bool {
        if let rename = hooks.renameRoutineFile { return rename(from, to) }
        return Self.renameExclusively(from, to)
    }

    private func logRenameFailure(_ item: TrackerItem) {
        Self.log.error(
            "The file of routine \(item.number, privacy: .public) could not be renamed: errno \(errno, privacy: .public)")
    }

    /// Whether the two files are the header of one routine: a title and a
    /// `created`, both the same.
    private static func sameRoutine(_ one: String, _ other: String) -> Bool {
        func header(_ path: String) -> TrackerDocument? {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                let text = try? String(contentsOfFile: path, encoding: .utf8)
            else { return nil }
            return TrackerFormat.parse(text)
        }
        guard let a = header(one), let b = header(other), let title = a.title, let created = a.created else {
            return false
        }
        return b.title == title && b.created == created
    }

    /// `routine-2.md`, or the first `routine-N.md` above it not in [folder].
    private static func freeAsideName(in folder: String) -> String? {
        for number in 2...1000 {
            let path = folder + "/routine-\(number).md"
            var info = stat()
            if lstat(path, &info) != 0, errno == ENOENT { return path }
        }
        return nil
    }
}
