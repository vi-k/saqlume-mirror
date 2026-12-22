import Foundation

/// What a run for while the owner is away does once the owner is back: the
/// `away_return` setting, and a task's own `on_return`.
enum AwayReturn: String, Codable, Equatable, Sendable, CaseIterable {
    case goOn = "go_on"
    case lower
    case pause
    case ask
}

/// What is so now, each fact apart from the others: `AwayGate` names one
/// reason for a start, and a run going needs them all.
struct AwayFacts: Equatable, Sendable {
    var ownerHere: Bool
    var onBattery: Bool
    /// `serious` and above, with no hysteresis: a run going stops for heat
    /// and goes on at `fair`, or it would never end on a Mac it warms itself.
    var hot: Bool

    init(ownerHere: Bool, onBattery: Bool = false, hot: Bool = false) {
        self.ownerHere = ownerHere
        self.onBattery = onBattery
        self.hot = hot
    }

    /// Presence not read is the owner here, as for the gate.
    init(_ presence: PresenceReading?, thermal: ThermalLevel, battery: BatteryReading?) {
        ownerHere = presence?.away != true
        onBattery = !AwayGate.powerAllows(battery)
        hot = !SleepDecision.thermalAllows(thermal, released: false)
    }

    /// Whether what [reason] stands for is so.
    func holds(_ reason: LoadPauseBy) -> Bool {
        switch reason {
        case .ownerBack: ownerHere
        case .onBattery: onBattery
        case .hot: hot
        case .owner, .yield: false
        }
    }
}

/// What the sampling cycle found for the runs for while the owner is away.
struct AwayWorld: Equatable, Sendable {
    /// Why such a run may not begin; nil — it may.
    var hold: AwayHold?
    var facts: AwayFacts
    /// The setting: what a run going does once the owner is back.
    var way: AwayReturn
    /// Power and heat allow the Mac to be kept awake for such a run.
    var mayHold: Bool

    /// Till the first cycle says: no start, and nothing stops a run.
    static let unread = AwayWorld(hold: .ownerHere, facts: AwayFacts(ownerHere: false), way: .goOn, mayHold: false)
}

/// What the owner said of one run: their hand on it, the reasons they sent
/// it on past, and their answer to the question of this return.
struct AwayRunSay: Codable, Equatable, Sendable {
    /// The owner paused it.
    private(set) var paused = false
    /// The reasons «Continue» put aside: each is back in force once it has
    /// passed.
    private(set) var lifted: Set<LoadPauseBy> = []
    /// The answer, till the owner leaves.
    private(set) var answer: AwayReturn?

    /// The world is now as [facts] say.
    mutating func see(_ facts: AwayFacts) {
        lifted = lifted.filter(facts.holds)
        if !facts.ownerHere { answer = nil }
    }

    mutating func pause() { paused = true }

    /// «Continue» on a run standing for [reasons]: without putting them
    /// aside a run the heat stopped would stop again in five seconds.
    mutating func goOn(past reasons: Set<LoadPauseBy>) {
        paused = false
        lifted.formUnion(reasons.subtracting([.owner, .yield]))
    }

    /// The owner's answer; `ask` is none.
    mutating func reply(_ answer: AwayReturn) {
        if answer != .ask { self.answer = answer }
    }
}

/// What a run does now (task 152, R19 and R20).
struct AwayPlan: Codable, Equatable, Sendable {
    /// Why it stands; empty — it goes.
    var reasons: Set<LoadPauseBy> = []
    /// Its processes have the lowered priority.
    var lowered = false
    /// The owner is asked what to do with it.
    var asks = false

    /// The plan of a run the schedule began of a task with `when: away`:
    /// [way] is the task's own word or the setting's. A run that cannot be
    /// lowered ([canLower] false: on Linux, one outside its own scope, task
    /// 397) is paused where it would be lowered, rather than going on as if
    /// nobody were back.
    static func away(
        _ way: AwayReturn, _ facts: AwayFacts, _ say: AwayRunSay, canLower: Bool = true
    ) -> AwayPlan {
        var plan = AwayPlan()
        var heat = true
        if facts.ownerHere {
            switch way == .ask ? say.answer ?? .ask : way {
            case .goOn:
                heat = false
            case .ask:
                heat = false
                plan.asks = true
            case .lower where canLower:
                plan.lowered = true
            case .lower, .pause:
                heat = false
                plan.reasons.insert(.ownerBack)
            }
        }
        if facts.onBattery { plan.reasons.insert(.onBattery) }
        if heat, facts.hot { plan.reasons.insert(.hot) }
        plan.reasons.subtract(say.lifted)
        if say.paused { plan.reasons.insert(.owner) }
        // «The run goes, you are back» is said of one that goes.
        if !plan.reasons.isEmpty { plan.asks = false }
        return plan
    }

    /// The plan of any other run: only the owner's hand stops it.
    static func hand(_ say: AwayRunSay) -> AwayPlan {
        AwayPlan(reasons: say.paused ? [.owner] : [])
    }
}
