import Foundation

/// The values that stood in the helper's code alone (task 562). The constants
/// stay where the rules are and are the defaults here; the code reads the
/// value in force by its handle.
extension Setting where Value == Int {
    static let memoryShare = whole("runs.memory_share")
    static let yieldPatience = whole("runs.yield_patience")
    static let restartGrace = whole("runs.restart_grace")
    static let heavyShare = whole("runs.heavy_share")
    static let heavyAfter = whole("runs.heavy_after")
    static let lightAfter = whole("runs.light_after")
    static let heavyMemory = whole("runs.heavy_memory")
    static let idleAfter = whole("runs.idle_after")
    static let busyShare = whole("runs.busy_share")
    static let freeShare = whole("runs.free_share")

    static let leaseTerm = whole("devices.default_term")
    static let leaseLongest = whole("devices.longest_term")
    static let leaseClaim = whole("devices.claim_time")
    static let leaseHandover = whole("devices.handover_time")
    static let leaseGone = whole("devices.gone_after")
    static let leaseJournal = whole("devices.journal_days")

    static let routineLimit = whole("routines.run_limit")
    static let routineInterval = whole("routines.min_interval")
    static let routineMissed = whole("routines.missed_after")
    static let routineHistory = whole("routines.history_runs")
    static let routineLogs = whole("routines.logs")

    static let reviewPatience = whole("reviews.patience")
    static let moreTime = whole("tracker.more_time")
    static let snapshotsKept = whole("tracker.snapshots_kept")

    static let remindAfter = whole("sessions.remind_after")
    static let summaryKept = whole("sessions.summary_kept")
    static let languageLetters = whole("sessions.language_letters")
    static let languageShare = whole("sessions.language_share")
    static let ownKept = whole("sessions.own_kept")
    static let stopPatience = whole("sessions.stop_patience")

    static let lidReleaseCharge = whole("sleep.lid_release_charge")
    static let lidResumeCharge = whole("sleep.lid_resume_charge")
    static let tellSleepFrom = whole("sleep.tell_from")
    static let limitStepBack = whole("limits.step_back")
    static let watchEvery = whole("watch.every")
    static let samplesHours = whole("history.samples_hours")
    static let historyDays = whole("history.days")

    static let pictureWait = whole("agents.picture_wait")

    private static func whole(_ key: String) -> Setting {
        Setting(key: key) { value in if case let .integer(number) = value { number } else { nil } }
    }
}

extension SettingCatalog {
    /// The numbers the window says in its own words, and is told of.
    static let saidByWindow: [Setting<Int>] = [
        .leaseHandover, .lidReleaseCharge, .moreTime, .routineInterval, .routineLimit, .summaryKept, .historyDays,
        .samplesHours,
    ]
}

extension SettingValues {
    /// A setting of minutes, hours or days in seconds.
    func seconds(_ setting: Setting<Int>, per unit: TimeInterval = 60) -> TimeInterval {
        TimeInterval(self[setting]) * unit
    }

    /// A setting of percents as a share of one.
    func share(_ setting: Setting<Int>) -> Double { Double(self[setting]) / 100 }

    static let day: TimeInterval = 86_400

    /// A stretch of time as an agent gives one: 90m, 24h.
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes % 60 == 0 && minutes > 0 ? "\(minutes / 60)h" : "\(minutes)m"
    }
}

/// Two settings that make sense only together: `lower` is below `upper`, or no
/// more than it. One the owner did not name goes by the other: «надо
/// автоматически рассчитывать вторую величину, если она не указана» (the owner,
/// 2026-12-27).
struct SettingPair: Equatable, Sendable {
    /// What a setting of a pair has to be against the other.
    enum Side: String, Equatable, Sendable {
        case below, above
        case atMost = "at_most"
        case atLeast = "at_least"

        var words: String {
            switch self {
            case .below: "below"
            case .above: "above"
            case .atMost: "at most"
            case .atLeast: "at least"
            }
        }
    }

    /// How far from the other the half nobody named stands, by where the two
    /// stand while neither is named.
    enum Apart: Equatable, Sendable {
        /// No distance: the two may be the same.
        case none
        case difference
        case share
        /// By the difference or by the share, whichever is nearer.
        case nearest
    }

    let lower: String
    let upper: String
    /// Never the same.
    let strict: Bool
    /// The half that tells the other, whatever that was: the two are one
    /// choice, and the distance is what the owner did not name. With none each
    /// stays where it is while it goes with the other.
    let leader: String?
    let apart: Apart
    /// Either half may be turned off with 0, which is no number to stand
    /// beside: it moves the other nowhere.
    var noughtIsOff = false

    func other(than key: String) -> String? { key == lower ? upper : key == upper ? lower : nil }

    func side(of key: String) -> Side { key == lower ? (strict ? .below : .atMost) : (strict ? .above : .atLeast) }

    func leads(_ key: String) -> Bool { key == leader }

    /// What `key` is beside `value` of the other half: `current` where that
    /// goes with it and is not told by it, else the nearest that does. With
    /// neither named, the two stand at `own` and `others`.
    func fitted(_ key: String, _ current: Int, beside value: Int, standing own: Int, against others: Int) -> Int {
        if noughtIsOff, current == 0 || value == 0 { return current }
        let least = strict ? 1 : 0
        func goes(_ found: Int) -> Bool { key == lower ? found <= value - least : found >= value + least }
        if leader == nil || leads(key), goes(current) { return current }
        let difference = value + own - others
        let share = others == 0 ? difference : Int((Double(value) * Double(own) / Double(others)).rounded())
        let found = switch apart {
        case .none: value
        case .difference: difference
        case .share: share
        case .nearest: abs(share - value) < abs(difference - value) ? share : difference
        }
        let fitting = goes(found) ? found : key == lower ? value - least : value + least
        // Counted, it is a number: only the owner turns a half off.
        return noughtIsOff ? max(fitting, 1) : fitting
    }

    func stands(in values: SettingValues) -> Bool {
        guard case let .integer(low)? = values.value(of: lower), case let .integer(high)? = values.value(of: upper)
        else { return true }
        if noughtIsOff, low == 0 || high == 0 { return true }
        return strict ? low < high : low <= high
    }
}

extension SettingCatalog {
    static let allPairs = [
        SettingPair(
            lower: Setting.lidReleaseCharge.key, upper: Setting.lidResumeCharge.key, strict: true,
            leader: Setting.lidReleaseCharge.key, apart: .difference),
        SettingPair(
            lower: Setting.leaseTerm.key, upper: Setting.leaseLongest.key, strict: false, leader: nil, apart: .none),
    ] + rulePairs + windowPairs

    static let ofHelper: [SettingSpec] = heavyRuns + devices + routines + reviews + sessions + watching

    private static func minutes(_ seconds: TimeInterval) -> Int { Int(seconds / 60) }
    private static func days(_ seconds: TimeInterval) -> Int { Int(seconds / SettingValues.day) }

    private static func value(
        _ setting: Setting<Int>, brief: String, _ what: String, unit: String, _ range: ClosedRange<Int>,
        byDefault: Int, applies: SettingApplies = .atOnce, loses: String? = nil,
        effect: (@Sendable (SettingValue, SettingValues) -> String)? = nil,
        idle: (@Sendable (SettingValues, SettingSurroundings) -> String?)? = nil, folded: Bool = false
    ) -> SettingSpec {
        SettingSpec(
            key: setting.key, brief: brief, what: what, unit: unit, applies: applies,
            kind: { _ in .integer(range) }, byDefault: { _ in .integer(byDefault) }, effect: effect, loses: loses,
            idle: idle, folded: folded)
    }

    private static let heavyRuns: [SettingSpec] = [
        value(
            .memoryShare, brief: "the share of memory the usual heavy runs divide",
            "How much of the computer's memory the usual number of heavy runs (runs.at_once) divide among them; the "
                + "rest stays for everything else. A larger share lets a run start more at once inside itself.",
            unit: "percent", 25...75, byDefault: LoadShare.memoryPercent, applies: .toNewOnes("runs that start after it"),
            effect: { value, values in
                var values = values
                values.changed[Setting.memoryShare.key] = value
                return LoadShare.words(values)
            }),
        value(
            .yieldPatience, brief: "how long a stopped run may take to end itself",
            "How long a heavy run told to stop, or to give its place back, may take to end by itself before Saqlume "
                + "ends its processes.",
            unit: "seconds", 5...300, byDefault: Int(LoadBook.yieldPatience), folded: true),
        value(
            .restartGrace, brief: "how long the queue waits after the helper restarts",
            "How long after its own restart Saqlume's helper gives heavy runs no new places, so that those that held "
                + "one or waited come back first.",
            unit: "seconds", 5...60, byDefault: Int(LoadBook.grace), applies: .afterHelperRestart, folded: true),
        value(
            .heavyShare, brief: "how many cores make a run heavy",
            "How much of one place's cores a command outside the queue has to use for Saqlume to call it a heavy run "
                + "and tell its session of the queue.",
            unit: "percent", 25...100, byDefault: Int(LoadRunWatch.heavyShare * 100), folded: true),
        value(
            .heavyAfter, brief: "how long a run is busy before it counts as heavy",
            "How long a command has to keep that many cores busy (runs.heavy_share) before it counts as heavy. One "
                + "that was over sooner is remembered as light.",
            unit: "minutes", 1...30, byDefault: minutes(LoadRunWatch.noticeWindow), folded: true),
        value(
            .lightAfter, brief: "how long a heavy run is quiet before it is light",
            "How long a run noticed as heavy has to stay well below runs.heavy_share before it no longer counts as "
                + "one.",
            unit: "minutes", 1...30, byDefault: minutes(LoadRunWatch.releaseAfter), folded: true),
        value(
            .heavyMemory, brief: "how long it is remembered which commands are heavy",
            "How long Saqlume remembers whether a command was heavy or light. By that it tells a session, before the "
                + "command starts, to run it through the queue.",
            unit: "days", 1...365, byDefault: HeavyRunMemory.keptDays,
            loses: "which commands were heavy or light, where that was learnt earlier than that", folded: true),
        value(
            .idleAfter, brief: "how long a place in a queue may be held idle",
            "How long a session may hold a place in a project's queue without using it, while others wait, before it "
                + "is asked whether it still needs it.",
            unit: "minutes", 10...240, byDefault: minutes(PlaceWatch.patience)),
        value(
            .busyShare, brief: "how busy other programs are for a run to wait",
            "How much of the computer's cores programs other than heavy runs have to keep busy for one place fewer "
                + "to be given; it is given again once they are five percent below that.",
            unit: "percent", 20...90, byDefault: Int(MachineRoom.busyShare * 100), folded: true),
        value(
            .freeShare, brief: "how many cores are free for a run beyond the usual",
            "How much of the computer's cores has to have been free for some minutes for a heavy run beyond the usual "
                + "number (runs.extra).",
            unit: "percent", 10...90, byDefault: Int(MachineRoom.freeShare * 100),
            idle: { values, _ in values[.runsExtra] == 0 ? "runs.extra is 0" : nil }, folded: true),
    ]

    private static let devices: [SettingSpec] = [
        value(
            .leaseTerm, brief: "how long a phone is lent when nobody says",
            "For how long a session gets a phone, an emulator or a simulator when it names no time, and the owner "
                + "when they take one in the window. No more than devices.longest_term, which grows with it.",
            unit: "minutes", 5...1_440, byDefault: minutes(DeviceLeaseTerms.standard.term),
            applies: .toNewOnes("phones taken after it")),
        value(
            .leaseLongest, brief: "the longest a session may take a phone for",
            "The longest a session may take a phone, an emulator or a simulator for at once. No less than "
                + "devices.default_term, which shrinks with it.",
            unit: "minutes", 5...10_080, byDefault: minutes(DeviceLeaseTerms.standard.longest),
            applies: .toNewOnes("phones taken after it")),
        value(
            .leaseClaim, brief: "how long a phone waits for the next in its queue",
            "How long a phone that came to the next session in its queue waits for that session to take it before it "
                + "goes on to the one after.",
            unit: "minutes", 1...60, byDefault: minutes(DeviceLeaseTerms.standard.claim),
            applies: .toNewOnes("phones handed on after it"), folded: true),
        value(
            .leaseHandover, brief: "how long a session has to finish with a phone",
            "How long a session has to finish with a phone the owner asked it to hand over, before the phone is taken "
                + "from it.",
            unit: "minutes", 1...60, byDefault: minutes(DeviceLeaseTerms.standard.handover),
            applies: .toNewOnes("requests made after it")),
        value(
            .leaseGone, brief: "how long a gone session keeps its phone",
            "How long the phone of a session that has gone still counts as its, in case the session comes back.",
            unit: "minutes", 1...60, byDefault: minutes(DeviceLeaseTerms.standard.gone), folded: true),
        value(
            .leaseJournal, brief: "how long it is kept who had a phone",
            "How long Saqlume keeps who had which phone and when. It keeps no more than the last 20 times of each "
                + "phone, however long this is.",
            unit: "days", 1...90, byDefault: days(DeviceLeaseJournal.keptFor),
            loses: "who had which phone longer ago than that", folded: true),
    ]

    private static let routines: [SettingSpec] = [
        value(
            .routineLimit, brief: "how long a routine's run may take when not said",
            "How long a run of a routine may take when the routine names no limit of its own; then it is stopped.",
            unit: "minutes", 1...1_440, byDefault: RoutineFormat.defaultLimit / 60,
            applies: .toNewOnes("routines saved after it")),
        value(
            .routineInterval, brief: "how often a routine may run at most",
            "The shortest time between two runs a routine's rule may ask for.",
            unit: "minutes", 1...1_440, byDefault: RoutineRule.leastInterval / 60,
            applies: .toNewOnes("rules written after it; a routine that runs more often goes on")),
        value(
            .routineMissed, brief: "how late a routine's run counts as missed",
            "How late a run of a routine may begin before its history says it was missed.",
            unit: "minutes", 2...60, byDefault: minutes(RoutineBook.missedAfter)),
        value(
            .routineHistory, brief: "how many runs a routine's history keeps",
            "How many of its last runs the history of each routine keeps.",
            unit: "runs", 10...500, byDefault: RoutineFormat.keptRuns,
            loses: "the earlier runs in the history of every routine", folded: true),
        value(
            .routineLogs, brief: "how many logs a routine keeps",
            "How many logs of its last runs each routine keeps.",
            unit: "logs", 1...500, byDefault: RoutineCommandRunner.keptLogs,
            loses: "the earlier logs of every routine", folded: true),
    ]

    private static let reviews: [SettingSpec] = [
        value(
            .reviewPatience, brief: "how long a reviewer may take to answer",
            "How long a reviewer or a judge that Saqlume runs for the tracker may take before it is stopped and "
                + "another one is asked.",
            unit: "minutes", 10...360, byDefault: minutes(ReviewBook.patience)),
        value(
            .moreTime, brief: "how much time Continue adds to a stage",
            "How much time the owner's Continue adds to a stage of a task whose time ran out.",
            unit: "minutes", 5...240, byDefault: TrackerStageLimits.moreTime / 60,
            applies: .toNewOnes("the next time a stage is prolonged")),
        value(
            .snapshotsKept, brief: "how long an unpacked old tracker is kept",
            "How long an unpacked copy of an earlier state of the tracker, opened from its archive, stays on the disk "
                + "after it was last looked at. It is unpacked again when it is asked for.",
            unit: "days", 1...365, byDefault: days(TrackerSnapshots.kept)),
    ]

    private static let sessions: [SettingSpec] = [
        value(
            .remindAfter, brief: "how old a session's line is before it is reminded",
            "How long a session that works may leave its line of what it is doing now as it is before it is reminded "
                + "to renew it.",
            unit: "minutes", 2...240, byDefault: minutes(SessionSummaryBook.staleAfter)),
        value(
            .summaryKept, brief: "how long a quiet session's words are kept",
            "How long Saqlume keeps, of a session nothing was heard from, its lines of what it does and waits for and "
                + "its Conversation in the window. The session itself is not touched.",
            unit: "days", 1...30, byDefault: days(SessionSummaryBook.keptFor),
            loses: "the lines and the Conversation in Saqlume of sessions quiet for longer than that"),
        value(
            .languageLetters, brief: "the shortest answer whose language is checked",
            "How many letters an answer of a session has to have for Saqlume to look whether it is written in the "
                + "owner's language.",
            unit: "letters", 10...1_000, byDefault: SummaryStopGuard.fewestAnswerLetters, folded: true),
        value(
            .languageShare, brief: "how much of an answer is in the owner's alphabet",
            "How much of an answer has to be in the alphabet of the owner's language; with less, the session is asked "
                + "to write it in that language.",
            unit: "percent", 5...90, byDefault: Int(SummaryStopGuard.leastShare * 100), folded: true),
        value(
            .ownKept, brief: "how long a session is remembered as the owner's",
            "How long Saqlume remembers that a session was started by the owner after it last saw it.",
            unit: "days", 1...365, byDefault: days(OwnSessionUpkeep.forgetAfter),
            loses: "that sessions not seen for longer than that are the owner's"),
        value(
            .stopPatience, brief: "how long a stopped process may take to end",
            "How long Saqlume waits for a process the owner stops to end by itself before it asks whether to end it "
                + "by force.",
            unit: "seconds", 1...20, byDefault: Int(StopCoordinator.gracefulWait),
            applies: .toNewOnes("processes stopped after it")),
    ]

    private static let watching: [SettingSpec] = [
        value(
            .lidReleaseCharge, brief: "the charge a shut lid is let go at",
            "At what charge of the battery Saqlume stops holding the computer awake with its lid shut. The alert "
                + "comes earlier, that much above this. sleep.lid_resume_charge goes with it: when the owner names "
                + "both, set this one first.",
            unit: "percent", 5...90, byDefault: Int(SleepDecision.batteryReleasePercent), idle: lidIdle),
        value(
            .lidResumeCharge, brief: "the charge a shut lid is held from again",
            "From what charge Saqlume holds the computer awake with its lid shut again, after it let go for a low "
                + "one. Five percent above sleep.lid_release_charge unless the owner names another; that one stays "
                + "while it is below.",
            unit: "percent", 6...95, byDefault: Int(SleepDecision.batteryResumePercent), idle: lidIdle),
        value(
            .tellSleepFrom, brief: "the shortest sleep of the computer that is told",
            "The shortest sleep of the computer Saqlume tells the owner of in its window.",
            unit: "seconds", 2...3_600, byDefault: Int(LiveHelperDaemon.shortestSleepWorthTelling)),
        value(
            .limitStepBack, brief: "how far a limit goes back to be told anew",
            "How far the use of a login's limit has to fall before an alert of it may come again.",
            unit: "percent", 1...20, byDefault: LimitCallBook.slack, folded: true),
        value(
            .watchEvery, brief: "how often Saqlume measures the computer",
            "How often Saqlume looks at the computer and its sessions. More often, its window is fresher and it uses "
                + "more of the processor and the disk; less often, a session that ended may stand that much longer.",
            unit: "seconds", 2...15, byDefault: Int(WatchPace.standard)),
        value(
            .samplesHours, brief: "how long the measurements of charts are kept",
            "How long the measurements of the computer are kept, up to a week; its charts go back no further "
                + "(panel.charts_span). Those of the sessions are kept as long, but for a day at most.",
            unit: "hours", 1...168, byDefault: RetentionTerms.standard.samplesHours,
            loses: "the measurements older than that, and the charts of them"),
        value(
            .historyDays, brief: "how long incidents and events are kept",
            "How long Saqlume keeps past incidents, events and ended sessions in its history.",
            unit: "days", 1...365, byDefault: RetentionTerms.standard.days,
            loses: "the incidents, events and ended sessions older than that"),
    ]

    private static let lidIdle: @Sendable (SettingValues, SettingSurroundings) -> String? = { values, around in
        around.noLid ?? values.sleepAllowed ?? values.lidLetGo
    }
}
