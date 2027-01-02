import Foundation

/// The decisions of a periodic task's schedule (task 84, «Расписание
/// в helper» of `docs/records/2026-12-13-periodic-tasks-design.md`): what
/// a tick does with a task, how a run ends, what the owner's buttons do.
/// No clock, no disk: `RoutineDesk` brings the facts and writes what it
/// is told.
enum RoutineBook {
    /// A due moment further back than this is missed, not late: a tick
    /// comes every minute.
    static let missedAfter: TimeInterval = 120
    /// The longest a session may take to take its run, the Mac awake: sleep
    /// starts it anew (task 399).
    static let launchPatience: TimeInterval = 120
    /// How long the Mac has to be awake, without a moment of sleep, before a
    /// run's session is started or told to go on. Shut, its lid wakes it for
    /// three-quarters of a minute at a time, and a session started then is
    /// cut by the next sleep (task 399, the morning of 2026-12-17).
    static let awakeForASession: TimeInterval = 60
    /// How long after the Mac woke an error of a session's turn is taken for
    /// the sleep's: a request cut by it is repeated for minutes before it
    /// fails, and the error names no sleep. Counted to the error, not to now:
    /// the sleep's error stays the sleep's till the session is told to go on.
    static let sleepCutsTurns: TimeInterval = 300
    /// How long after a run an event may still be of its making (task 383).
    static let runMakesEvents: TimeInterval = 300
    /// How many runs in a row may begin by something of the one before: the
    /// next is a circle the routine goes round by itself.
    static let longestStreak = 10

    /// What a tick does with [task] in [world].
    static func tick(_ task: RoutineTask, _ world: RoutineWorld) -> RoutineStep {
        if let run = task.run { return going(run, task, world) }
        // A manual one has no moment, whatever `next` its file names.
        guard task.status == .open, let rule = task.rule, !rule.isManual else { return .none }
        if rule.events != nil, task.next.map({ $0 > world.now }) ?? true { return happened(task, world) }
        guard let next = task.next else {
            // A rule of one run whose moment has passed has no next.
            guard let armed = rule.next(after: world.now) else { return .none }
            return .arm(armed)
        }
        guard next <= world.now else { return .none }
        // A command a session set waits for the owner's Allow: its time
        // passes, as if it were paused, and no run fails for it each time.
        // A rule of one run keeps its moment: once allowed, its run goes at
        // once, late (task 393).
        if world.awaitsAllow, !world.printMatches, task.runner != .agent {
            guard !rule.isOnce, let armed = rule.next(after: world.now) else { return .none }
            return .arm(armed)
        }
        var runs = task.runs
        var missed: RoutineRunLine? = nil
        // Its gate shut, the run opens and waits in phase `away`, whatever
        // the Mac did.
        let opensAway = task.whenAway && world.away != nil
        if task.runner == .agent, !opensAway, !world.awakeForASession { return .none }
        var by = RoutineTrigger.schedule
        var late = world.now.timeIntervalSince(next)
        // The wait for the Mac to stay awake is no lateness of its own.
        if task.runner == .agent { late -= world.heldBySleep(since: next) }
        if late > world.missedAfter {
            // A moment of one run passed while its command waited for the
            // owner's Allow: late, and no run was missed.
            if !(rule.isOnce && world.allowedAfterWaiting), task.attempt == nil {
                runs += 1
                missed = missedLine(
                    task, counter: runs, from: next, world,
                    why: world.slept(since: next) ? .asleep : .helperDown)
            }
            if task.attempt == nil { by = .catchUp }
        }
        if opensAway {
            // The gate is shut: the run opens now and waits, so that it is
            // seen, no missed line piles up, and sleep or a new helper
            // cannot lose it.
            return openAway(task, by: by, due: next, runs: runs, missed: missed, world)
        }
        return begin(task, by: by, due: next, runs: runs, missed: missed, world)
    }

    /// What a tick, or an event as it comes, does with a routine on events
    /// whose next run is not due (task 383).
    private static func happened(_ task: RoutineTask, _ world: RoutineWorld) -> RoutineStep {
        guard let events = task.events, let first = events.first else { return .none }
        if world.awaitsAllow, !world.printMatches, task.runner != .agent { return .none }
        if let until = events.apartUntil(now: world.now), until > world.now { return .none }
        if events.isLinked, events.streak >= longestStreak { return .halt(halt(task, world)) }
        if task.whenAway, world.away != nil {
            return openAway(task, by: .event, due: first, runs: task.runs, missed: nil, world)
        }
        if task.runner == .agent, !world.awakeForASession { return .none }
        return begin(task, by: .event, due: first, runs: task.runs, missed: nil, world)
    }

    private static func openAway(
        _ task: RoutineTask, by: RoutineTrigger, due: Date, runs: Int, missed: RoutineRunLine?, _ world: RoutineWorld
    ) -> RoutineStep {
        let run = RoutineRunState(
            id: "\(task.key)-\(runs + 1)", by: by, due: due, started: world.now, phase: .away,
            phaseStarted: world.now)
        return .begin(RoutineBegin(run: run, runs: runs + 1, missed: missed))
    }

    /// The pause of a routine that goes round in a circle: a line that says
    /// so in place of the run.
    private static func halt(_ task: RoutineTask, _ world: RoutineWorld) -> RoutineHalt {
        let run = RoutineRunState(
            id: "\(task.key)-\(task.runs + 1)", by: .event, due: world.now, started: world.now, phase: .away,
            phaseStarted: world.now)
        let now = RoutineFormat.stamp(world.now, zone: world.zone)
        let line = RoutineRunLine(
            id: run.id, started: now, ended: now, by: .event, outcome: .stopped, report: "",
            why: RoutineWhy.eventLoop.rawValue)
        return RoutineHalt(
            begin: RoutineBegin(run: run, runs: task.runs + 1, missed: nil),
            finish: RoutineFinish(
                line: line, status: .paused, next: nil, nextReason: nil, lapsedShift: false, noted: true))
    }

    /// What the owner's Run now, or an outer trigger, does: nil when a run
    /// is going (`periodic_running`) or the task is closed
    /// (`periodic_not_open`). A paused or stopped task runs once and stays
    /// as it was.
    ///
    /// A run waiting in phase `away` is a run not begun yet: Run now
    /// starts it under its own id, and the gate no longer interrupts it —
    /// the owner's word is no wait for an idle spell (R1).
    static func startNow(_ task: RoutineTask, by: RoutineTrigger, _ world: RoutineWorld) -> RoutineStep? {
        guard !task.status.isClosed else { return nil }
        if let waiting = task.run {
            guard waiting.phase == .away else { return nil }
            return execute(waiting, task, by: by, due: world.now, world)
        }
        return begin(task, by: by, due: world.now, runs: task.runs, missed: nil, world)
    }

    /// How [task]'s run for while the owner is away ends, interrupted for
    /// [why]: a quiet `nothing` counting the interruptions in a row of
    /// [history], and — for a run of the schedule of a task still open —
    /// the next run waiting in phase `away` with the same due, so that the
    /// next idle spell goes on with it. A run by the owner's word opens no
    /// wait: its next is by the rule. Nil when no run is going.
    static func interrupted(
        _ task: RoutineTask, why: RoutineInterruption, history: [RoutineRunLine], at: Date, zone: TimeZone
    ) -> RoutineFinish? {
        guard let run = task.run else { return nil }
        let before = history.last { $0.outcome != .missed }?.interrupted ?? 0
        let end = RoutineEnd(outcome: .nothing, report: "", why: why.rawValue, log: run.id, at: at)
        guard var finish = finish(task, end, zone: zone) else { return nil }
        finish.line.interrupted = before + 1
        // No outcome: a routine of one run stays as it was, and one run by
        // the owner's word waits for its moment again (task 393).
        if task.rule?.isOnce == true {
            finish.status = task.status
            finish.next = task.status == .open && !run.by.isByRule ? task.next : nil
            finish.nextReason = nil
            finish.line.next = nil
            finish.line.nextReason = nil
        }
        if run.by.isByRule, task.status == .open {
            finish.next = nil
            finish.nextReason = nil
            finish.line.next = nil
            finish.line.nextReason = nil
            finish.attempt = task.attempt
            finish.then = RoutineBegin(
                run: RoutineRunState(
                    id: "\(task.key)-\(task.runs + 1)", by: run.by, due: run.due, started: at,
                    phase: .away, phaseStarted: at),
                runs: task.runs + 1, missed: nil)
        }
        return finish
    }

    /// How [task]'s run ends as [end] says; nil when no run is going.
    static func finish(_ task: RoutineTask, _ end: RoutineEnd, zone: TimeZone) -> RoutineFinish? {
        guard let run = task.run else { return nil }
        if let rule = task.rule, rule.isOnce || rule.isManual {
            return finishWithoutNext(task, run, end, manual: rule.isManual, zone: zone)
        }
        var status = task.status
        var next: Date? = nil
        var reason: String? = nil
        var lapsed = false
        if end.outcome == .stopped, status == .open || status == .paused {
            status = .stopped
        } else if status == .open {
            if let shift = end.next, RoutineRule.shiftAllowed(shift, now: end.now) {
                next = shift
                reason = end.nextReason
            } else if let report = task.runReport, let text = report.next,
                let shift = RoutineFormat.moment(text)
            {
                if RoutineRule.shiftAllowed(shift, now: end.now) {
                    next = shift
                    reason = report.reason
                } else {
                    // The session ran past the command's shift: the rule
                    // counts from the end, a note says so.
                    lapsed = true
                }
            }
            // Asked for in time, and passed while no helper was there.
            if let shift = end.next, next == nil, RoutineRule.shiftAllowed(shift, now: end.at) { lapsed = true }
            if next == nil { next = task.rule?.next(after: end.now) }
        }
        // It failed twice: only a new event runs it again, whatever moment the
        // failed run asked for (task 383).
        if task.rule?.events != nil, task.attempt != nil, end.outcome == .failed {
            next = nil
            reason = nil
            lapsed = false
        }
        var attempt: Int? = nil
        if status == .open, let events = task.events, hasSecondTry(task, run, end) {
            attempt = 2
            next = next ?? end.now.addingTimeInterval(TimeInterval(events.apart))
        }
        var line = RoutineRunLine(
            id: run.id, started: RoutineFormat.stamp(run.started, zone: zone),
            ended: RoutineFormat.stamp(end.at, zone: zone), by: run.by,
            outcome: end.outcome, report: end.report, why: end.why, log: end.log,
            session: end.session, next: next.map { RoutineFormat.stamp($0, zone: zone) },
            nextReason: reason, place: end.place)
        line.tell(task.taken, zone: zone)
        return RoutineFinish(
            line: line, status: status, next: next, nextReason: reason, lapsedShift: lapsed,
            noted: [.found, .failed, .stopped].contains(end.outcome), attempt: attempt)
    }

    /// Whether a run of a routine on events that failed has a second try: one,
    /// for nobody would run it again before the next event (task 383).
    private static func hasSecondTry(
        _ task: RoutineTask, _ run: RoutineRunState, _ end: RoutineEnd
    ) -> Bool {
        guard end.outcome == .failed, task.attempt == nil else { return false }
        if end.why == RoutineWhy.commandChanged.rawValue || end.why == RoutineWhy.closedByOwner.rawValue { return false }
        return run.by.isByRule || task.taken != nil
    }

    /// How the run of a routine with no next run ends. One of one run (task
    /// 393): nothing found closes it, any other end leaves it stopped for the
    /// owner; a pause pressed during the run gives way to the outcome. A
    /// [manual] one stays as it was, whatever the outcome (task 522). A next
    /// the run asked for is not taken — another run is the owner's word — and
    /// goes only into its line, for the owner to see.
    private static func finishWithoutNext(
        _ task: RoutineTask, _ run: RoutineRunState, _ end: RoutineEnd, manual: Bool, zone: TimeZone
    ) -> RoutineFinish {
        var status = task.status
        if !manual, status == .open || status == .paused || status == .stopped {
            status = end.outcome == .nothing && end.why == nil ? .done : .stopped
        }
        let asked = end.next.map { RoutineFormat.stamp($0, zone: zone) } ?? task.runReport?.next
        let reason = end.next != nil ? end.nextReason : task.runReport?.reason
        var line = RoutineRunLine(
            id: run.id, started: RoutineFormat.stamp(run.started, zone: zone),
            ended: RoutineFormat.stamp(end.at, zone: zone), by: run.by,
            outcome: end.outcome, report: end.report, why: end.why, log: end.log,
            session: end.session, next: asked, nextReason: asked == nil ? nil : reason, place: end.place)
        line.tell(task.taken, zone: zone)
        return RoutineFinish(
            line: line, status: status, next: nil, nextReason: nil, lapsedShift: false,
            noted: [.found, .failed, .stopped].contains(end.outcome), askedOnce: asked != nil)
    }

    /// What a command's end does: a run of `command` ends; a found of
    /// `command_then_agent` hands the run to a session, its report waiting
    /// in `run_report`.
    static func commandEnded(
        _ task: RoutineTask, _ end: RoutineEnd, _ world: RoutineWorld
    ) -> RoutineCommandStep? {
        guard let run = task.run, run.phase == .command else { return nil }
        if task.runner == .commandThenAgent, end.outcome == .found {
            let report = RoutineCommandReport(
                report: end.report,
                next: end.next.map { RoutineFormat.stamp($0, zone: world.zone) },
                reason: end.nextReason)
            // Not awake for long enough, it waits as for a closed window.
            let phase: RoutinePhase = world.windowOpen && world.mayStartSession(run.by) ? .launching : .waiting
            return .handOver(
                RoutineBegin(run: run.entering(phase, at: world.now), runs: task.runs, missed: nil),
                report)
        }
        return finish(task, end, zone: world.zone).map(RoutineCommandStep.finish)
    }

    /// The next run once the owner lets a paused or stopped task go on:
    /// by the rule from now, so that the pause is no missed run. A paused
    /// routine of one run runs at its moment, or now if it has passed: its
    /// pause put the run off, not passed it over (task 393). A stopped one
    /// has run and goes on only at a new moment: none.
    static func resume(_ task: RoutineTask, now: Date) -> Date? {
        guard let rule = task.rule else { return nil }
        if let moment = rule.onceMoment {
            guard task.status == .paused else { return nil }
            return max(moment, now)
        }
        return rule.next(after: now)
    }

    // MARK: - A run going on

    private static func going(_ run: RoutineRunState, _ task: RoutineTask, _ world: RoutineWorld) -> RoutineStep {
        let inSession = run.phase == .agent || run.phase == .launching
        func fail(_ why: RoutineWhy, kill: Bool = false, end: Bool = false) -> RoutineStep {
            .fail(RoutineFailure(
                begin: RoutineBegin(run: run, runs: task.runs, missed: nil), why: why.rawValue,
                killCommand: kill, endSession: end))
        }
        if task.status.isClosed {
            return fail(.closedByOwner, kill: run.phase == .command, end: inSession)
        }
        let inPhase = world.now.timeIntervalSince(run.phaseStarted)
        switch run.phase {
        case .command:
            if !world.ownsCommand { return fail(.helperRestarted, kill: true) }
            // The gate is for a start: what a run going does once it shuts
            // is `AwayPlan`'s. Working time when the desk counts it: no
            // sleep, no pause, no wait for a place on the load desk (R7).
            // A command in the owner's terminal has none: `flutter run` goes
            // all day (task 522).
            if world.unlimited { return .none }
            let worked = world.commandSeconds.map(TimeInterval.init) ?? inPhase
            if worked > TimeInterval(task.limit) { return fail(.timeout, kill: true) }
            return .none
        case .waiting:
            guard world.windowOpen, world.mayStartSession(run.by) else { return .none }
            // Whoever opened the window is likely back: a session for while
            // they are away waits for them to go again. One whose command did
            // its part goes on, as a run begun does (task 383).
            if task.runner == .agent, task.whenAway, world.away != nil, run.by.isByRule {
                return .begin(RoutineBegin(run: run.entering(.away, at: world.now), runs: task.runs, missed: nil))
            }
            var entered = run.entering(.launching, at: world.now)
            var runs = task.runs
            var missed: RoutineRunLine? = nil
            // From its start, not its due: a run that waited in phase `away`
            // started when it left it. A manual one was due at no moment:
            // nothing is missed or caught up.
            // Nor was one on events, nor its second try.
            if task.runner == .agent, task.rule?.isManual != true, run.by != .catchUp, run.by != .event,
                task.attempt == nil,
                world.now.timeIntervalSince(run.started) - world.heldBySleep(since: run.started) > world.missedAfter
            {
                runs += 1
                missed = missedLine(task, counter: runs, from: run.due, world, why: .windowClosed)
                entered = RoutineRunState(
                    id: run.id, by: .catchUp, due: run.due, started: run.started,
                    phase: .launching, phaseStarted: world.now)
            }
            return .begin(RoutineBegin(run: entered, runs: runs, missed: missed))
        case .launching:
            // Its session is there and its first turn ended with an error:
            // it will not take the run (task 366), unless the Mac's sleep
            // cut the turn (task 399).
            if let turn = world.session?.turnFailure, !world.cutBySleep(turn, of: run) {
                return fail(turn.why, end: true)
            }
            // A session at rest with its words still to hear gets one tick
            // more: its turn may have ended just before the two minutes were
            // out (review round 2). Words that do not go move its time no
            // further: the run would stand for good, and those after it.
            let toHear = world.session.map { !$0.busy && $0.started != nil } == true && world.nudgeIsDue
            let patience = toHear ? launchPatience + RoutineDesk.step : launchPatience
            let since = [run.phaseStarted, world.wokeAt, world.nudgedAt].compactMap { $0 }.max() ?? run.phaseStarted
            if world.now.timeIntervalSince(since) > patience {
                return fail(world.session == nil ? .sessionNotStarted : .runNotTaken, end: true)
            }
            // Its turn over and the run not taken, it hears its first words
            // again: once, and once more after each sleep.
            if let session = world.session, let started = session.started, !session.busy, inPhase >= awakeForASession,
                world.awakeForASession, world.nudgeIsDue
            {
                return .nudge(RoutineNudge(run: run.id, session: started, kind: .take))
            }
            return .none
        case .agent:
            // A helper just started has looked at no session yet: its run's
            // is not gone for that (task 321).
            guard world.sessionsSeen else { return .none }
            guard let session = world.session, session.alive else { return fail(.sessionGone) }
            if let turn = session.turnFailure {
                // Cut by the Mac's sleep, the turn goes on once it stays
                // awake (task 399).
                guard world.cutBySleep(turn, of: run) else { return fail(turn.why, end: true) }
                if let started = session.started, world.awakeForASession {
                    return .nudge(RoutineNudge(run: run.id, session: started, kind: .goOn))
                }
            }
            if session.busySeconds > task.limit { return fail(.timeout, end: true) }
            return .none
        case .away:
            guard !task.whenAway || world.away == nil else { return .none }
            return execute(run, task, by: run.by, due: run.due, world) ?? .none
        }
    }

    /// The run waiting in phase `away` enters its runner's phase, through
    /// the same check of the command as any start: the same id and count,
    /// started now. A command a session set waits for the owner's Allow.
    private static func execute(
        _ run: RoutineRunState, _ task: RoutineTask, by: RoutineTrigger, due: Date, _ world: RoutineWorld
    ) -> RoutineStep? {
        if world.awaitsAllow, !world.printMatches, task.runner != .agent { return nil }
        if task.runner == .agent, !world.mayStartSession(by) { return nil }
        let phase: RoutinePhase
        switch task.runner {
        case .command, .commandThenAgent: phase = .command
        case .agent: phase = world.windowOpen ? .launching : .waiting
        }
        let entered = RoutineRunState(
            id: run.id, by: by, due: due, started: world.now, phase: phase, phaseStarted: world.now)
        let begin = RoutineBegin(run: entered, runs: task.runs, missed: nil)
        if phase == .command, !world.printMatches {
            return .fail(RoutineFailure(
                begin: begin, why: RoutineWhy.commandChanged.rawValue, killCommand: false, endSession: false))
        }
        return .begin(begin)
    }

    private static func begin(
        _ task: RoutineTask, by: RoutineTrigger, due: Date, runs before: Int,
        missed: RoutineRunLine?, _ world: RoutineWorld
    ) -> RoutineStep {
        let runs = before + 1
        let id = "\(task.key)-\(runs)"
        let phase: RoutinePhase
        switch task.runner {
        case .command, .commandThenAgent: phase = .command
        case .agent: phase = world.windowOpen ? .launching : .waiting
        }
        let run = RoutineRunState(
            id: id, by: by, due: due, started: world.now, phase: phase, phaseStarted: world.now)
        let begin = RoutineBegin(run: run, runs: runs, missed: missed)
        if phase == .command, !world.printMatches {
            return .fail(RoutineFailure(
                begin: begin, why: RoutineWhy.commandChanged.rawValue,
                killCommand: false, endSession: false))
        }
        return .begin(begin)
    }

    private static func missedLine(
        _ task: RoutineTask, counter: Int, from: Date, _ world: RoutineWorld, why: RoutineWhy
    ) -> RoutineRunLine {
        RoutineRunLine(
            id: "\(task.key)-\(counter)", started: RoutineFormat.stamp(from, zone: world.zone),
            ended: RoutineFormat.stamp(world.now, zone: world.zone), by: .schedule,
            outcome: .missed, report: "", why: why.rawValue)
    }
}

extension RoutineRunLine {
    /// Says what the run was for.
    fileprivate mutating func tell(_ taken: RoutineRunEvents?, zone: TimeZone) {
        guard let taken, !taken.events.isEmpty else { return }
        // The newest: of many, they say best how things were.
        events = taken.events.suffix(RoutineLineEvent.most).map {
            RoutineLineEvent(kind: $0.kind, moment: $0.moment, at: RoutineFormat.stamp($0.at, zone: zone))
        }
        let more = taken.events.count + taken.dropped - (events?.count ?? 0)
        eventsMore = more > 0 ? more : nil
    }
}

/// What the book reads of a periodic task: its header.
struct RoutineTask: Equatable, Sendable {
    /// The routine's key (task 426): the base of its runs' ids.
    var key: RoutineKey
    var status: RoutineStatus
    var rule: RoutineRule?
    var next: Date?
    var runner: RoutineRunner
    var limit: Int = RoutineFormat.defaultLimit
    var run: RoutineRunState? = nil
    var runReport: RoutineCommandReport? = nil
    var runs: Int = 0
    /// `when: away`: its runs of the schedule wait till the owner is away.
    var whenAway: Bool = false
    /// The try a routine on events is at: 2 for its second (task 383).
    var attempt: Int? = nil
    /// What waits for a routine on events; nil for any other.
    var events: RoutineEventFacts? = nil
    /// What the run going, or the one to be tried again, is for.
    var taken: RoutineRunEvents? = nil

    init(
        key: RoutineKey, status: RoutineStatus, rule: RoutineRule?, next: Date?,
        runner: RoutineRunner, limit: Int = RoutineFormat.defaultLimit,
        run: RoutineRunState? = nil, runReport: RoutineCommandReport? = nil, runs: Int = 0
    ) {
        self.key = key
        self.status = status
        self.rule = rule
        self.next = next
        self.runner = runner
        self.limit = limit
        self.run = run
        self.runReport = runReport
        self.runs = runs
    }

    /// [doc]'s header as routine [key]; nil without a status or a runner
    /// it can read; [limit] is for a header that says none.
    init?(_ doc: TrackerDocument, key: RoutineKey, limit: Int = RoutineFormat.defaultLimit) {
        guard let status = doc.routineStatus, let runner = doc.routineRunner else { return nil }
        self.init(
            key: key, status: status, rule: doc.routineRule, next: doc.routineNext,
            runner: runner, limit: doc.routineLimit ?? limit, run: doc.routineRun,
            runReport: doc.routineRunReport, runs: doc.routineRuns)
        whenAway = doc.routineWhen == .away
        attempt = doc.routineAttempt
    }
}

/// What the book reads of the events of a routine on them (task 383).
struct RoutineEventFacts: Equatable, Sendable {
    /// Seconds between the end of a run and the start of the next, in force.
    var apart: Int
    /// When the first that waits happened; nil when none waits.
    var first: Date? = nil
    /// Whether one that waits may be the last run's doing.
    var isLinked = false
    /// How many runs in a row began by something of the one before.
    var streak = 0
    /// When the last run ended.
    var lastEnded: Date? = nil

    /// Till when the next run keeps apart from the last; nil without one. An
    /// end ahead of [now] is a clock set back, and counts for nothing.
    func apartUntil(now: Date) -> Date? {
        guard let lastEnded, lastEnded <= now else { return nil }
        return lastEnded.addingTimeInterval(TimeInterval(apart))
    }
}

/// What a tick knows of the world beyond the task.
struct RoutineWorld: Equatable, Sendable {
    var now: Date
    /// The zone moments are written in.
    var zone: TimeZone
    /// How late a run is missed (`routines.missed_after`).
    var missedAfter = RoutineBook.missedAfter
    /// The app runs and takes snapshots: a session can be started.
    var windowOpen: Bool
    /// When the helper last saw the Mac back from sleep, however short; nil
    /// when it saw none.
    var wokeAt: Date? = nil
    /// When the session of the run going on was last told to go on.
    var nudgedAt: Date? = nil
    /// The command and runner in the header are the ones the owner saved.
    var printMatches: Bool = true
    /// The command is one a session set, which the owner has not allowed
    /// yet (task 84): its runs wait for the Allow, without a failed run.
    var awaitsAllow: Bool = false
    /// The owner allowed that command since it waited: a routine of one run
    /// whose moment passed meanwhile runs late, and no missed line says the
    /// helper was down (the review of task 393).
    var allowedAfterWaiting: Bool = false
    /// This helper started the command going on and watches it.
    var ownsCommand: Bool = false
    /// The session of a run in phase `agent`, or in `launching` the one
    /// started for it that has not taken it yet; nil when none is known.
    var session: RoutineSessionFacts? = nil
    /// Whether the helper has looked at the sessions since it started.
    var sessionsSeen: Bool = true
    /// The gate of runs for while the owner is away (`AwayGate`); nil — it
    /// is open. Shut unless the desk says otherwise: a false start is worse
    /// than an idle spell missed.
    var away: AwayHold? = .ownerHere
    /// The seconds the command going on has worked: no sleep, no wait for a
    /// place. Nil — the limit counts from the start of the phase.
    var commandSeconds: Int? = nil
    /// The command going on is in the owner's terminal: no limit ends it.
    var unlimited: Bool = false

    init(
        now: Date, zone: TimeZone, windowOpen: Bool, wokeAt: Date? = nil,
        printMatches: Bool = true, ownsCommand: Bool = false,
        session: RoutineSessionFacts? = nil
    ) {
        self.now = now
        self.zone = zone
        self.windowOpen = windowOpen
        self.wokeAt = wokeAt
        self.printMatches = printMatches
        self.ownsCommand = ownsCommand
        self.session = session
    }

    /// The Mac has been awake long enough for a run's session.
    var awakeForASession: Bool {
        wokeAt.map { now.timeIntervalSince($0) >= RoutineBook.awakeForASession } ?? true
    }

    /// Whether a session of a run begun [by] may start now: one by the
    /// owner's word or a trigger goes at once, whatever the Mac did.
    func mayStartSession(_ by: RoutineTrigger) -> Bool {
        !by.isByRule || awakeForASession
    }

    /// Whether the Mac slept after [moment].
    func slept(since moment: Date) -> Bool { wokeAt.map { $0 > moment } ?? false }

    /// How much of the time since [moment] a session waited for the Mac to
    /// stay awake: the minute itself and the one to the next tick.
    func heldBySleep(since moment: Date) -> TimeInterval {
        guard let wokeAt else { return 0 }
        let until = min(now, wokeAt + RoutineBook.awakeForASession + RoutineDesk.step)
        return max(0, until.timeIntervalSince(max(moment, wokeAt)))
    }

    /// Whether [turn]'s error is the Mac's sleep cutting it: the Mac slept
    /// in this phase of [run], the error came soon after it woke, and no one
    /// was told to go on since. An error after that is one of its own.
    func cutBySleep(_ turn: RoutineTurnFailure, of run: RoutineRunState) -> Bool {
        guard turn == .failed, let wokeAt, wokeAt > run.phaseStarted, nudgeIsDue else { return false }
        // The tick sees the error up to a step after it came.
        return (session?.failedAt ?? now).timeIntervalSince(wokeAt) <= RoutineBook.sleepCutsTurns + RoutineDesk.step
    }

    /// Whether the session has not been told to go on since the Mac woke.
    var nudgeIsDue: Bool {
        guard let nudgedAt else { return true }
        return wokeAt.map { $0 > nudgedAt } ?? false
    }
}

/// The session of a run, as the helper sees it.
struct RoutineSessionFacts: Equatable, Sendable {
    var alive: Bool
    /// How long it has been busy in this run, by the helper's busy clock.
    var busySeconds: Int
    /// A turn of it goes now.
    var busy = false
    /// Its last turn ended with an error (Claude's `StopFailure`); Codex
    /// sends none.
    var turnFailure: RoutineTurnFailure? = nil
    /// When the helper first saw that error; nil for now.
    var failedAt: Date? = nil
    /// Who it is: for a session that has not taken its run the tracker
    /// names no holder yet.
    var started: RoutineStartedSession? = nil
}

/// The session the window started for a run, found by its name before it
/// takes the run (task 366).
struct RoutineStartedSession: Equatable, Sendable {
    /// As the tracker writes a holder: `claude <id>`, `codex <thread>`.
    var holder: String
    var process: ProcessIdentity?
    /// The kind of the error its last turn ended with.
    var turnFailure: String?
}

enum RoutineTurnFailure: Equatable, Sendable {
    /// The agent's usage limit.
    case limit
    /// The account does not let the session in: its login ran out, or is
    /// not there.
    case login
    /// Any other error of the turn.
    case failed

    /// Why the run failed with it.
    var why: RoutineWhy {
        switch self {
        case .limit: .agentLimit
        case .login: .loginFailed
        case .failed: .turnFailed
        }
    }
}

/// What a tick tells the desk to do.
enum RoutineStep: Equatable, Sendable {
    case none
    /// Write the first `next`: a task with none, open.
    case arm(Date)
    /// Write `run` as [RoutineBegin.run] says, the counter, and the missed
    /// line before it; clear `next_reason`. A run in phase `command` starts
    /// the command, `launching` asks the window for a session, `waiting`
    /// waits.
    case begin(RoutineBegin)
    /// End the run as failed: stop what runs, then `RoutineBook.finish`.
    case fail(RoutineFailure)
    /// Pause the routine: it goes round in a circle (task 383).
    case halt(RoutineHalt)
    /// Type to the run's session, whose turn is over (task 399).
    case nudge(RoutineNudge)
}

/// What a run's session is told after its turn ended or was cut.
struct RoutineNudge: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Its first words again: it has not taken the run.
        case take
        /// To go on with the run it took.
        case goOn
    }

    var run: String
    var session: RoutineStartedSession
    var kind: Kind
}

/// A run that does not begin, and the pause its line says instead.
struct RoutineHalt: Equatable, Sendable {
    var begin: RoutineBegin
    var finish: RoutineFinish
}

struct RoutineBegin: Equatable, Sendable {
    var run: RoutineRunState
    var runs: Int
    var missed: RoutineRunLine?
}

struct RoutineFailure: Equatable, Sendable {
    /// The run that fails, begun for the failure when none was going.
    var begin: RoutineBegin
    var why: String
    /// Kill the command's process group.
    var killCommand: Bool
    /// End the run's session.
    var endSession: Bool
}

/// How a run ended, as its runner says.
struct RoutineEnd: Equatable, Sendable {
    var outcome: RoutineOutcome
    var report: String
    var why: String? = nil
    var session: String? = nil
    var log: String? = nil
    /// `terminal` for a command that ran in the owner's terminal, where its
    /// output stayed (task 522).
    var place: String? = nil
    /// The next run the run asked for, and why.
    var next: Date? = nil
    var nextReason: String? = nil
    var at: Date
    /// When the end is written: later than [at] for a command that ended
    /// while no helper was there (task 357). The next run counts from here,
    /// or the time without a helper would be missed runs.
    var now: Date

    init(
        outcome: RoutineOutcome, report: String, why: String? = nil, session: String? = nil,
        log: String? = nil, next: Date? = nil, nextReason: String? = nil, at: Date, now: Date? = nil,
        inTerminal: Bool = false
    ) {
        if inTerminal {
            place = RoutineRunLine.terminalPlace
            self.log = nil
        } else {
            self.log = log
        }
        self.outcome = outcome
        self.report = report
        self.why = why
        self.session = session
        self.next = next
        self.nextReason = nextReason
        self.at = at
        self.now = now ?? at
    }
}

/// What the end of a run writes, in one commit.
struct RoutineFinish: Equatable, Sendable {
    var line: RoutineRunLine
    var status: RoutineStatus
    var next: Date?
    var nextReason: String?
    /// The command's shift had passed by the end: a note in the feed.
    var lapsedShift: Bool
    /// The outcome goes into the feed: found, failed or stopped.
    var noted: Bool
    /// A run of a routine with no next run, of one run or manual, asked for
    /// another at its line's next, which is not taken: the feed says it, for
    /// the owner to see (the review of task 393).
    var askedOnce: Bool = false
    /// The run that begins in the same commit: an interrupted run's next,
    /// waiting in phase `away`. Written only if the header is still open
    /// at the commit — a pause or a close meanwhile wins.
    var then: RoutineBegin? = nil
    /// 2 when the run at [next] is the second try of one that failed, or the
    /// one that goes on is (task 383).
    var attempt: Int? = nil
}

enum RoutineCommandStep: Equatable, Sendable {
    case finish(RoutineFinish)
    /// The command found something: the session takes the run on.
    case handOver(RoutineBegin, RoutineCommandReport)
}

/// Why a run failed or was missed, as its line writes it; a command's
/// exit is `exit N`.
enum RoutineWhy: String, Sendable, CaseIterable {
    case timeout
    case sessionGone = "session gone"
    case sessionNotStarted = "session not started"
    /// Its session is there and did not take the run (task 399).
    case runNotTaken = "run not taken"
    /// Claude does not trust the project's folder yet: `claude --bg` asks
    /// there whether to trust it before the session starts (Claude Code
    /// 2.1.341 and later; before it, the session started and would not wake
    /// once unloaded), and a periodic run has no one to answer.
    case folderNotTrusted = "folder not trusted"
    case asleep
    case windowClosed = "window closed"
    case helperDown = "helper down"
    /// A helper before this one, of a build without keepers, left its
    /// command behind (task 357).
    case helperRestarted = "helper restarted"
    /// The Mac restarted under the command.
    case macRestarted = "mac restarted"
    /// The command's keeper was killed from outside: how the command would
    /// have ended nobody knows.
    case commandGone = "command gone"
    case commandChanged = "command changed"
    case closedByOwner = "closed by owner"
    /// The owner pressed Stop on its run (task 152): a quiet end.
    case stoppedByOwner = "stopped by owner"
    case agentLimit = "agent limit"
    /// The session could not sign in to its account (task 366).
    case loginFailed = "login failed"
    case turnFailed = "turn failed"
    case badResult = "bad result"
    /// Its terminal or the window was closed under the command (task 522): a
    /// quiet end.
    case terminalClosed = "terminal closed"
    /// The line typed into the owner's terminal began nothing in time, or the
    /// window had no terminal for it.
    case terminalNotStarted = "terminal not started"
    /// A routine on events began ten runs in a row by what the run before did
    /// (task 383): it is paused.
    case eventLoop = "event loop"

    static func exit(_ code: Int32) -> String { "exit \(code)" }
    static func signal(_ number: Int32) -> String { "signal \(number)" }
}
