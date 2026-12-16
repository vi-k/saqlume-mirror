#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

/// A periodic task's settings, as the owner sets them in the window (task
/// 84): only the owner writes them, and the helper keeps a print of the
/// runner and the command they saved.
struct PeriodicSettings: Equatable, Sendable {
    var rule: String
    var zone: String?
    var runner: PeriodicRunner
    var command: String?
    var agent: String?
    var login: String?
    var model: String?
    var limit: Int = PeriodicFormat.defaultLimit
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
        rule: String, zone: String? = nil, runner: PeriodicRunner, command: String? = nil,
        agent: String? = nil, login: String? = nil, model: String? = nil,
        limit: Int = PeriodicFormat.defaultLimit, when: String? = nil, setsWhen: Bool = false,
        onReturn: String? = nil, setsOnReturn: Bool = false
    ) {
        self.rule = rule
        // A time of day with no zone said is the Mac's: the window has no
        // name for its zone, the system has.
        let trimmed = rule.trimmingCharacters(in: .whitespaces)
        self.zone = zone ?? (trimmed.hasPrefix("at ") ? TimeZone.current.identifier : nil)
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
        if case let .failure(error) = PeriodicRule.parse(rule, zone: zone) { return error.rawValue }
        if !PeriodicFormat.limitRange.contains(limit) { return "periodic_limit_out_of_range" }
        if runner != .agent, (command ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            return "periodic_no_command"
        }
        if runner != .command, !Self.agents.contains(agent ?? "") { return "periodic_no_agent" }
        for value in [command, login, model] {
            if let value, value.contains(where: \.isNewline) { return "periodic_bad_value" }
        }
        if let when, PeriodicCondition(rawValue: when) == nil { return "periodic_bad_value" }
        if let onReturn, AwayReturn(rawValue: onReturn) == nil { return "periodic_bad_value" }
        return nil
    }

    /// The print of what a run executes: the runner, the command and the
    /// text of the task's script, `run.sh` in its folder, when it has one: a
    /// script changed past the window is a command changed (task 84, the
    /// owner's answer to question 20).
    static func print(runner: PeriodicRunner, command: String?, script: Data?) -> String {
        print(runner: runner, command: command, scriptPrint: script.map(scriptPrint))
    }

    /// The print as [print]'s with the script's own print [scriptPrint]
    /// (`scriptPrint(_:)`), as the window sends the one it showed.
    static func print(runner: PeriodicRunner, command: String?, scriptPrint: String?) -> String {
        runner.rawValue + "\n" + (command ?? "") + (scriptPrint.map { "\nscript " + $0 } ?? "")
    }

    /// The print of the text of a script: its SHA-256, in hex.
    static func scriptPrint(_ script: Data) -> String {
        SHA256.hash(data: script).map { String(format: "%02x", $0) }.joined()
    }

    /// The script of the task in [folder] of [project], nil when it has none.
    static func script(project: String, folder: String) -> Data? {
        FileManager.default.contents(
            atPath: project + "/" + TrackerScan.folderName + "/" + folder + "/" + PeriodicFormat.scriptFile)
    }

    /// What is wrong with [script] a session gives with these settings, nil
    /// when nothing is.
    func scriptRefusal(_ script: String) -> String? {
        if runner == .agent { return "periodic_script_needs_command" }
        if script.utf8.count > PeriodicFormat.scriptLimit { return "periodic_script_too_long" }
        if script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || script.contains("\0") {
            return "periodic_bad_value"
        }
        return nil
    }
}

/// A change of a periodic task (task 84, «Кто что пишет»): the owner's
/// from the window, the helper's from its schedule. Each is one commit.
enum PeriodicChange: Equatable, Sendable {
    // The owner's.
    /// The owner's settings; [allowing] is the print of the task's script
    /// the owner read and allowed (`PeriodicSettings.scriptPrint`), nil when
    /// they read none, and the script then waits for their Allow.
    case settings(PeriodicSettings, allowing: String? = nil)
    /// The next run once, and why.
    case nextOnce(Date, reason: String?)
    case pause
    /// Goes on from a pause or a stop, its next run [next].
    case resume(next: Date?)
    /// `done` or `dropped`: a run going on is stopped by the helper and
    /// ends `closed by owner`; the task goes into the archive after it.
    case close(PeriodicStatus)

    // The helper's.
    case arm(Date)
    /// A run begins, or enters another phase of its own.
    case begin(PeriodicBegin, process: ProcessIdentity?)
    /// A command of `command_then_agent` found something: its report, and
    /// the memory it leaves for the session ([state]).
    case handOver(PeriodicBegin, PeriodicCommandReport, state: Data? = nil)
    /// The session [holder] took run [run] (`take_task` in `launching`).
    case took(run: String, holder: String, process: ProcessIdentity?)
    /// Run [run] ended: its line, the header, the memory and a feed entry.
    /// [begun] is a run that fails as it begins (`command changed`): its
    /// counter and missed line come in the same commit, and no `run` is
    /// looked for.
    case finish(run: String, PeriodicFinish, state: Data?, note: PeriodicRunNote?, begun: PeriodicBegin? = nil)
    /// The window showed the banners of these lines, and of every line up
    /// to [through] (`<number>-<count>`): one banner says them all.
    case announced([String], through: String? = nil)
}

extension PeriodicChange {
    /// What the change did, for the tracker's commit.
    var summary: String {
        switch self {
        case .settings: "periodic settings saved"
        case let .nextOnce(next, _): "next run once at \(PeriodicFormat.stamp(next, zone: .current))"
        case .pause: "paused"
        case .resume: "resumed"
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
    func periodicDocument(_ number: Int) throws -> (item: TrackerItem, file: String, text: String, doc: TrackerDocument) {
        let item = try item(number)
        guard item.isPeriodic else { throw TrackerRefusal.notPeriodic(number) }
        let file = fileOf(item)
        let text = try read(file)
        let doc = TrackerFormat.parse(text)
        guard !doc.headerBroken else { throw TrackerRefusal.headerBroken(number) }
        return (item, file, text, doc)
    }

    /// The owner's new periodic task, after [after] among the items outside
    /// epics or last; its history begins empty, or with [firstNote] of a
    /// session's. No stage mark: it goes by no stages.
    func addPeriodic(
        title: String, body: String?, settings: PeriodicSettings, after: Int?, slug: String?,
        firstNote: TrackerNote? = nil, script: String? = nil
    ) throws {
        if let refusal = settings.refusal { throw TrackerRefusal.badPeriodic(refusal) }
        if let script, let refusal = settings.scriptRefusal(script) { throw TrackerRefusal.badPeriodic(refusal) }
        let number = try freshNumber()
        let place = try placement(in: siblings(epic: nil), after: after, atEnd: true)
        try renumber(place.renumber)
        var fields: [(String, String?)] = [("status", PeriodicStatus.open.rawValue)]
        // A new file names only what its runner uses.
        fields += Self.settingFields(settings).filter { $0.1 != nil }
        // Counted here and not by the first tick: a time of day that came
        // in between would be passed over until the next day or month.
        if let rule = try? PeriodicRule.parse(settings.rule, zone: settings.zone).get() {
            fields.append(("next", PeriodicFormat.stamp(rule.next(after: now), zone: writingZone)))
        }
        fields.append(("runs", "0"))
        let folder = try makeItem(
            number: number, title: title, body: body, parent: "", order: place.order, kind: .periodic,
            firstNote: firstNote ?? .created, slug: slug, fields: fields)
        try commit("", file: folder + "/" + PeriodicFormat.runsFile, folder: folder)
        if let script { try commit(script, file: folder + "/" + PeriodicFormat.scriptFile, folder: folder) }
    }

    static func settingFields(_ settings: PeriodicSettings) -> [(String, String?)] {
        let rule = (try? PeriodicRule.parse(settings.rule, zone: settings.zone).get())
        return [
            ("rule", rule?.text ?? settings.rule), ("zone", rule?.zone),
            ("runner", settings.runner.rawValue),
            ("command", settings.runner == .agent ? nil : settings.command),
            ("agent", settings.runner == .command ? nil : settings.agent),
            ("login", settings.runner == .command ? nil : settings.login),
            ("model", settings.runner == .command ? nil : settings.model),
            ("limit", PeriodicFormat.limitText(settings.limit)),
        ] + (settings.setsWhen ? [("when", settings.when)] : [])
            + (settings.setsOnReturn ? [("on_return", settings.onReturn)] : [])
    }

    /// Writes [settings] into the header [doc] of a periodic task in
    /// [status]: the owner's from the window, or an edit they accepted, at
    /// [now]; the next run is written in [zone].
    static func apply(
        _ settings: PeriodicSettings, to doc: inout TrackerDocument, status: PeriodicStatus, now: Date,
        zone: TimeZone
    ) {
        let before = (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
        for (key, value) in settingFields(settings) { doc.set(key, value) }
        // A new rule counts the next run from now, unless the owner set one
        // once with a reason; the same rule keeps the next run, one set once
        // with no reason too (review round 1). Counted here and not by the
        // next tick, as a new task's is.
        let ruleChanged = before != (doc.nonEmpty("rule"), doc.nonEmpty("zone"))
        if ruleChanged, status == .open, doc.periodicRun == nil, doc.periodicNextReason == nil {
            doc.set("next", doc.periodicRule.map { PeriodicFormat.stamp($0.next(after: now), zone: zone) })
        }
    }

    /// Makes [change] of periodic task [number]; false when nothing was to
    /// be written.
    func performPeriodic(_ number: Int, _ change: PeriodicChange) throws -> Bool {
        var (item, file, text, doc) = try periodicDocument(number)
        guard let status = doc.periodicStatus else { throw TrackerRefusal.headerBroken(number) }
        let zone = writingZone
        var entries: [TrackerEntry] = []
        var archive = false

        switch change {
        case let .settings(settings, _):
            guard !status.isClosed else { throw TrackerRefusal.periodicClosed(number) }
            if let refusal = settings.refusal { throw TrackerRefusal.badPeriodic(refusal) }
            Self.apply(settings, to: &doc, status: status, now: now, zone: zone)
        case let .nextOnce(next, reason):
            guard status == .open else { throw TrackerRefusal.periodicNotOpen(number) }
            // A run going on sets the next run as it ends: one set once now
            // would be lost.
            guard doc.periodicRun == nil else { throw TrackerRefusal.periodicRunning(number) }
            guard PeriodicRule.shiftAllowed(next, now: now) else { throw TrackerRefusal.badPeriodic("periodic_shift_out_of_range") }
            let line = reason.map { PeriodicFormat.line($0, limit: PeriodicFormat.reasonLimit) }
            let said = line?.isEmpty == false ? line : nil
            let stamp = PeriodicFormat.stamp(next, zone: zone)
            doc.set("next", stamp)
            doc.set("next_reason", said)
            entries.append(entry(note: .nextRunOnce(at: stamp, reason: said)))
        case .pause:
            guard status == .open else { throw TrackerRefusal.periodicNotOpen(number) }
            doc.set("status", PeriodicStatus.paused.rawValue)
            doc.set("next", nil)
            doc.set("next_reason", nil)
            // A run waiting till the owner is away has not begun: it goes
            // without a line (task 152).
            if doc.periodicRun?.phase == .away { doc.set("run", nil) }
        case let .resume(next):
            guard status == .paused || status == .stopped else { throw TrackerRefusal.periodicNotOpen(number) }
            doc.set("status", PeriodicStatus.open.rawValue)
            // By the rule from now: the pause is no missed run.
            let resumed = next ?? PeriodicTask(doc, number: number).flatMap { PeriodicBook.resume($0, now: now) }
            doc.set("next", resumed.map { PeriodicFormat.stamp($0, zone: zone) })
            doc.set("next_reason", nil)
        case let .close(closed):
            guard closed.isClosed else { throw TrackerRefusal.badPeriodic("periodic_bad_status") }
            guard !status.isClosed else { return false }
            // An edit waiting goes with the task: nobody decides it now
            // (task 334).
            if let open = doc.openEdit {
                var states = doc.offers
                states[open] = .lapsed
                doc.setOffers(states)
                entries.append(entry(note: .editEnded(PeriodicEditOutcome(edit: open, end: .lapsed))))
            }
            doc.set("status", closed.rawValue)
            doc.set("closed", TrackerDesk.stamp(now, zone: zone))
            doc.set("next", nil)
            doc.set("next_reason", nil)
            if doc.periodicRun?.phase == .away { doc.set("run", nil) }
            archive = doc.periodicRun == nil
        case let .arm(next):
            // A next time not yet set, or one passed while its command waits
            // for the owner's Allow; never one still ahead, which the owner
            // may have set meanwhile.
            guard status == .open, doc.periodicRun == nil, (doc.periodicNext.map { $0 <= now } ?? true)
            else { return false }
            doc.set("next", PeriodicFormat.stamp(next, zone: zone))
        case let .begin(begin, process):
            if let going = doc.periodicRun, going.id != begin.run.id {
                throw TrackerRefusal.periodicRunning(number)
            }
            guard !status.isClosed else { throw TrackerRefusal.periodicClosed(number) }
            doc.set("run", begin.run.written(zone: zone))
            doc.set("runs", String(begin.runs))
            doc.set("next_reason", nil)
            // A run waiting in phase `away` keeps its due in `run`: an old
            // window would show the next as overdue all day (task 152).
            if begin.run.phase == .away { doc.set("next", nil) }
            if begin.run.phase == .command { doc.set("run_process", process?.written) }
            if let missed = begin.missed { try appendRun(missed, item: item) }
        case let .handOver(begin, report, state):
            guard let going = doc.periodicRun, going.id == begin.run.id, going.phase == .command else {
                throw TrackerRefusal.periodicNotRunning(number)
            }
            doc.set("run", begin.run.written(zone: zone))
            doc.set("run_process", nil)
            doc.set("run_report", report.written)
            // The command's memory is the task's as at a run's end: the
            // session reads it, and what it finds is not found again.
            if let state, PeriodicFormat.isState(state) {
                try commit(String(decoding: state, as: UTF8.self), file: item.folder + "/" + PeriodicFormat.stateFile, folder: item.folder)
            }
        case let .took(run, holder, process):
            guard let going = doc.periodicRun, going.id == run, going.phase == .launching else {
                throw TrackerRefusal.periodicNotRunning(number)
            }
            doc.set("run", going.entering(.agent, at: now).written(zone: zone))
            doc.set("session", holder)
            doc.set("session_process", process?.written)
        case let .finish(run, finish, state, note, begun):
            if let begun {
                guard doc.periodicRun == nil else { throw TrackerRefusal.periodicRunning(number) }
                doc.set("runs", String(begun.runs))
                if let missed = begun.missed { try appendRun(missed, item: item) }
            } else {
                guard let going = doc.periodicRun, going.id == run else {
                    throw TrackerRefusal.periodicNotRunning(number)
                }
            }
            try appendRun(finish.line, item: item)
            let closedMeanwhile = status.isClosed
            // Paused since the end was decided (a command takes up to 30 s to
            // stop): the pause stands, with no next (task 152).
            let pausedMeanwhile = status == .paused && finish.status == .open
            if !closedMeanwhile, !pausedMeanwhile { doc.set("status", finish.status.rawValue) }
            doc.set("next", pausedMeanwhile ? nil : finish.next.map { PeriodicFormat.stamp($0, zone: zone) })
            doc.set("next_reason", pausedMeanwhile ? nil : finish.nextReason)
            for key in ["run", "run_process", "run_report", "session", "session_process"] { doc.set(key, nil) }
            // The next run of an interrupted one waits in phase `away`, only
            // while the task is still open as the commit reads it: a pause or
            // a close pressed during the stop wins (task 152).
            if let then = finish.then, status == .open {
                doc.set("run", then.run.written(zone: zone))
                doc.set("runs", String(then.runs))
            }
            if let state, PeriodicFormat.isState(state) {
                try commit(String(decoding: state, as: UTF8.self), file: item.folder + "/" + PeriodicFormat.stateFile, folder: item.folder)
            }
            if let note { entries.append(entry(note: .run(note))) }
            archive = closedMeanwhile
        case let .announced(ids, through):
            let wanted = Set(ids)
            let last = through.flatMap(PeriodicFormat.runCount)
            let path = item.folder + "/" + PeriodicFormat.runsFile
            let history = (try? read(path)) ?? ""
            var changed = false
            let lines = history.split(separator: "\n").map { raw -> String in
                guard var line = PeriodicRunLine(written: String(raw)), !line.announced,
                    wanted.contains(line.id)
                        || last.map { last in PeriodicFormat.runCount(line.id).map { $0 <= last } ?? false } == true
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
    private func appendRun(_ line: PeriodicRunLine, item: TrackerItem) throws {
        let path = item.folder + "/" + PeriodicFormat.runsFile
        let history = (try? read(path)) ?? ""
        try commit(PeriodicFormat.appending(line, to: history), file: path, folder: item.folder)
    }

    /// The history of periodic task [number], oldest first.
    func periodicRuns(_ number: Int) -> [PeriodicRunLine] {
        guard let item = current.item(number), item.isPeriodic,
            let history = try? read(item.folder + "/" + PeriodicFormat.runsFile)
        else { return [] }
        return PeriodicFormat.runs(in: history)
    }

    /// The memory of periodic task [number], nil for none.
    func periodicState(_ number: Int) -> Data? {
        guard let item = current.item(number), item.isPeriodic else { return nil }
        return FileManager.default.contents(atPath: absolute(item.folder + "/" + PeriodicFormat.stateFile))
    }

    /// The header of periodic task [number] as its file has it now.
    func periodicHeader(_ number: Int) -> TrackerDocument? {
        guard let item = current.item(number), item.isPeriodic, let text = try? read(fileOf(item)) else { return nil }
        let doc = TrackerFormat.parse(text)
        return doc.headerBroken ? nil : doc
    }
}
