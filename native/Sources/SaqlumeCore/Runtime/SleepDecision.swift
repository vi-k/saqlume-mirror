import Foundation

/// Why the lid is not being held, when it is not.
///
/// The panel shows this rather than the mode the owner picked. A hold nobody
/// can see is the case where the Mac quietly cooks in a bag, so the reason has
/// to travel as far as the tile does.
enum LidRefusal: String, Codable, Equatable, Sendable {
    /// The owner never asked for it. Everything below assumes he did.
    case notEnabled = "not_enabled"
    /// Nothing to hold the Mac awake for.
    case noAgents = "no_agents"
    /// The Mac is too hot to be kept awake with its lid shut.
    case thermal
    /// The battery is too low to spend on it.
    case battery
    /// The closed lid has been held for as long as the owner allowed.
    case timeLimit = "time_limit"
    /// The kernel would not give us the door. Set by the executor rather than
    /// here: this one is not a decision, it is a failure.
    case unsupported
}

/// What the battery says right now.
///
/// Not part of the recorded host samples: those are written to storage for a
/// day, and the charge is only ever needed as of this moment. Widening the
/// stored schema for it is a separate piece of work.
struct BatteryReading: Equatable, Sendable {
    /// Remaining charge as a percentage, 0 to 100.
    let percent: Double
    /// Whether the charge is being put back.
    ///
    /// Charging rather than plugged in, and the difference is the whole point.
    /// «Plugged in» used to excuse any charge at all, which quietly disarmed the
    /// valve in the one case it was for: a charger that cannot keep up under
    /// load leaves the Mac on wall power while the charge falls, and the state
    /// says AC the whole way down. A Mac that is charging is a Mac whose charge
    /// is going up, and that is the only power fact this decision needs.
    let isCharging: Bool

    /// Whether the charger is in.
    ///
    /// The other half of the pair above, and the two are not interchangeable:
    /// a full battery on the mains is on wall power and not charging, and a
    /// charger that cannot keep up is on wall power while the charge falls.
    /// The sleep decision wants `isCharging` and nothing else. This one exists
    /// for a different question — whether the charger has just gone in, which
    /// is what breaks a held lid seventy seconds later. See
    /// `docs/records/2026-09-17-warning-before-the-lid-hold-breaks-design.md`.
    let isOnWallPower: Bool

    init(percent: Double, isCharging: Bool, isOnWallPower: Bool) {
        self.percent = min(max(percent, 0), 100)
        self.isCharging = isCharging
        self.isOnWallPower = isOnWallPower
    }
}

/// Everything the sleep decision is made from.
struct SleepInputs: Equatable, Sendable {
    let mode: SleepMode
    /// How many agents are working. A negative one is a caller whose snapshot is
    /// wrong; see `SleepDecision.decide` for the reading it is given.
    let activeAgentCount: Int
    let lidHoldEnabled: Bool
    let thermal: ThermalLevel
    /// `nil` is a Mac with no battery, or a source that would not answer. Either
    /// way it is not an argument against holding — unless `batteryUnreadable`.
    let battery: BatteryReading?
    /// A battery is there and its charge could not be read (Linux, task 113:
    /// the power supply lists one and its capacity will not open). The lid is
    /// not held on a charge nobody knows: the machine may be the one in the
    /// bag running out.
    let batteryUnreadable: Bool

    /// How long the lid has been shut. `nil` is a lid that is open, and it is
    /// the only thing that clears a spent budget.
    ///
    /// The closed lid rather than the hold: the hold also stands with the lid up
    /// while agents work, and there is nothing to limit there — the owner is
    /// sitting in front of the screen. A lid whose state cannot be read is
    /// counted from the moment the hold began; see `LiveHelperDaemon`.
    let closedLidFor: TimeInterval?

    /// How long a closed lid may be held. `nil` is the owner asking for no
    /// limit.
    let lidTimeLimit: TimeInterval?

    /// A run for while the owner is away goes or waits for its moment, on
    /// the wall and cool enough (task 152, choice 1A): the agents-only mode
    /// keeps the Mac from idle sleep for it as for a working agent.
    let awayRunWants: Bool

    /// The charge the lid is let go at and the one it is held from again
    /// (`sleep.lid_release_charge`, `sleep.lid_resume_charge`).
    let releasePercent: Double
    let resumePercent: Double

    init(
        mode: SleepMode,
        activeAgentCount: Int,
        lidHoldEnabled: Bool,
        thermal: ThermalLevel = .nominal,
        battery: BatteryReading? = nil,
        batteryUnreadable: Bool = false,
        closedLidFor: TimeInterval? = nil,
        lidTimeLimit: TimeInterval? = nil,
        awayRunWants: Bool = false,
        releasePercent: Double = SleepDecision.batteryReleasePercent,
        resumePercent: Double = SleepDecision.batteryResumePercent
    ) {
        self.mode = mode
        self.activeAgentCount = activeAgentCount
        self.lidHoldEnabled = lidHoldEnabled
        self.thermal = thermal
        self.battery = battery
        self.batteryUnreadable = batteryUnreadable
        self.closedLidFor = closedLidFor
        self.lidTimeLimit = lidTimeLimit
        self.awayRunWants = awayRunWants
        self.releasePercent = releasePercent
        self.resumePercent = resumePercent
    }
}

/// What the controller is asked to do. Two axes, not four modes.
struct SleepIntent: Equatable, Sendable {
    /// Hold the idle-sleep assertion, which is what Saqlume has always done.
    let holdIdle: Bool
    /// Hold the lid as well. Never true unless `holdIdle` is: the lid is a
    /// subordinate axis, and a Mac held awake with its lid shut but free to
    /// fall asleep with it open would be a promise nobody made.
    let holdLid: Bool
    /// Why `holdLid` is false. Absent exactly when it is true.
    let lidRefusal: LidRefusal?

    /// Whether a release this intent asks for may wait out the debounce.
    ///
    /// One release is worth waiting on: agents running out, because a momentary
    /// lull between them is common and dropping the hold for it would be noise.
    /// Every other release is an answer — the owner switching the mode off,
    /// unticking the lid, or a safety valve opening — and waiting five seconds
    /// while the Mac overheats with its lid shut is precisely the wrong thing.
    let releaseMayWait: Bool

    init(holdIdle: Bool, holdLid: Bool, lidRefusal: LidRefusal?, releaseMayWait: Bool = false) {
        self.holdIdle = holdIdle
        self.holdLid = holdLid
        self.lidRefusal = lidRefusal
        self.releaseMayWait = releaseMayWait
    }

    /// What the machine is before anything has been decided about it.
    static let none = SleepIntent(holdIdle: false, holdLid: false, lidRefusal: .notEnabled)
}

/// The mark the lid is let go at was raised above the charge of a lid held shut:
/// for `span` it is let go by the mark before, and the alert, which goes by the
/// new one, comes first (task 562).
struct LidReleaseGrace: Equatable, Sendable {
    static let span: TimeInterval = 120

    let until: Date
    let percent: Double
}

/// The decision, kept apart from the thing that carries it out.
///
/// Five inputs now go into it, and leaving them in `apply` — where the lock,
/// the debounce and the assertion's lifetime already live — would have made one
/// place where everything is settled by whoever happens to be looking. Here it
/// is a pure function, which is the only reason the table of cases in
/// `SleepDecisionTests` can exist at all.
enum SleepDecision {
    /// Thermal state at which the lid is let go.
    ///
    /// `.serious` rather than `.critical`: by the time macOS says critical it is
    /// already throttling hard, and the point of the release is to not get
    /// there with the lid shut.
    static let thermalRelease: ThermalLevel = .serious

    /// Charge below which the lid is let go, as a percentage.
    static let batteryReleasePercent: Double = 20

    /// Charge at which the lid may be held again after a battery release.
    ///
    /// Above the release threshold on purpose. Both safety valves sit on
    /// quantities that wander across their threshold, and a valve that opened
    /// and shut on every wander would be worse than none.
    static let batteryResumePercent: Double = 25

    /// Decide what to hold.
    ///
    /// - Parameter previous: the last intent, needed for hysteresis alone. The
    ///   thresholds are asymmetric, so the answer depends on which side the
    ///   machine came from — and keeping that in the argument rather than in a
    ///   field is what leaves this a function of its inputs.
    ///
    /// The numbers above were chosen as reasonable rather than measured, and the
    /// owner was told so.
    static func decide(_ inputs: SleepInputs, previous: SleepIntent) -> SleepIntent {
        // A count below zero is a caller whose snapshot is wrong, and the two
        // readings of it are not equally safe: "no agents" releases the hold
        // under a Mac that has agents on it, while "agents" only keeps a Mac
        // awake a little longer than it had to be. Nonsense is read the way that
        // cannot hurt.
        let holdIdle = switch inputs.mode {
        case .always: true
        case .off: false
        case .agentsOnly: inputs.activeAgentCount != 0 || inputs.awayRunWants
        }
        let mayWait = inputs.mode == .agentsOnly && inputs.activeAgentCount == 0 && !inputs.awayRunWants

        guard inputs.lidHoldEnabled else {
            return SleepIntent(
                holdIdle: holdIdle,
                holdLid: false,
                lidRefusal: .notEnabled,
                releaseMayWait: mayWait
            )
        }
        guard holdIdle else {
            return SleepIntent(
                holdIdle: holdIdle,
                holdLid: false,
                lidRefusal: .noAgents,
                releaseMayWait: mayWait
            )
        }
        guard thermalAllows(inputs.thermal, previous: previous) else {
            return SleepIntent(holdIdle: holdIdle, holdLid: false, lidRefusal: .thermal)
        }
        guard batteryAllows(inputs, previous: previous) else {
            return SleepIntent(holdIdle: holdIdle, holdLid: false, lidRefusal: .battery)
        }
        // Last, because the two above name a risk they measured and this one
        // names none: when both apply, the measured reason is the useful one.
        guard timeAllows(inputs, previous: previous) else {
            return SleepIntent(holdIdle: holdIdle, holdLid: false, lidRefusal: .timeLimit)
        }
        return SleepIntent(holdIdle: holdIdle, holdLid: true, lidRefusal: nil)
    }

    /// Warm enough to hold, cool enough to start holding again.
    ///
    /// Coming back from a thermal release takes `.nominal`: `.fair` is where a
    /// Mac under a working agent sits most of the time, and returning there
    /// would put the valve straight back on its threshold.
    private static func thermalAllows(_ thermal: ThermalLevel, previous: SleepIntent) -> Bool {
        thermalAllows(thermal, released: previous.lidRefusal == .thermal)
    }

    /// The same valve for anyone else who lets go on heat — the gate of runs
    /// for while the owner is away (`AwayGate`) — so the threshold and the way
    /// back are one rule. `released` is whether the last answer let go on it.
    static func thermalAllows(_ thermal: ThermalLevel, released: Bool) -> Bool {
        if released {
            return thermal == .nominal
        }
        return thermal.severity < thermalRelease.severity
    }

    /// Whether the closed lid has any budget left.
    ///
    /// Not a third measurement of risk. Heat and charge each measure the thing
    /// they guard against, which is their virtue and their weakness: both go
    /// quiet along with the reading they depend on — a power source that will
    /// not answer disarms one, and a thermal state describes a Mac rather than
    /// the bag it is in. The clock measures nothing and therefore cannot be
    /// disarmed by a measurement that lied.
    private static func timeAllows(_ inputs: SleepInputs, previous: SleepIntent) -> Bool {
        // An open lid ends the stretch, and is the only thing that gives the
        // budget back.
        guard let closedLidFor = inputs.closedLidFor else { return true }
        // Spent is spent. Without this the next sampling cycle hands the hold
        // straight back and the limit means nothing at all.
        if previous.lidRefusal == .timeLimit { return false }
        guard let limit = inputs.lidTimeLimit, limit > 0 else { return true }
        return closedLidFor < limit
    }

    private static func batteryAllows(_ inputs: SleepInputs, previous: SleepIntent) -> Bool {
        // A Mac that has no battery, or one whose source would not answer, is
        // not a Mac about to run out of charge in a bag. A battery that is
        // there and will not say its charge may be (task 113).
        guard let battery = inputs.battery else { return !inputs.batteryUnreadable }
        // A charge that is going up is not a charge about to run out, whatever
        // the number is right now.
        if battery.isCharging { return true }
        if previous.lidRefusal == .battery {
            return battery.percent >= inputs.resumePercent
        }
        return battery.percent >= inputs.releasePercent
    }
}

extension ThermalLevel {
    /// The order the levels actually stand in, which the raw values do not give.
    var severity: Int {
        switch self {
        // No reading holds nothing back, as `nominal` does not.
        case .unknown, .nominal: 0
        case .fair: 1
        case .serious: 2
        case .critical: 3
        }
    }
}
