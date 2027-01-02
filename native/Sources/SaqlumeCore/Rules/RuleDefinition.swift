#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation

enum RuleSeverity: String, CaseIterable, Codable, Equatable, Sendable {
    case warning
    case critical

    var rank: Int {
        switch self {
        case .warning: 0
        case .critical: 1
        }
    }
}

struct HookProgressEvidence: Equatable, Sendable {
    let lastProgressAt: Date?
    let observedAt: Date

    init(lastProgressAt: Date?, observedAt: Date) {
        self.lastProgressAt = lastProgressAt
        self.observedAt = observedAt
    }
}

struct AgentRuleInput: Equatable, Sendable {
    let targetIdentity: String
    /// Fully busy cores across the agent's process tree, not a share of the machine.
    /// A loop is one core spinning whatever the machine has, so a threshold that
    /// moves with the core count is the wrong one.
    ///
    /// Less the descendants `forgotten_descendant` judges one by one: a process
    /// has one judge, and the agent is not accused of a load already reported as
    /// somebody else's (`LiveHelperDaemon.coresLeftToTheAgent`).
    let cpuCores: CoreEquivalents
    let identicalDescendantCount: Int
    let observedAt: Date?
    let hookProgress: HookProgressEvidence?
    /// The name the session's row in the panel goes by, for the sentence that
    /// accuses it.
    let sessionName: String?

    init(
        targetIdentity: String,
        cpuCores: CoreEquivalents,
        identicalDescendantCount: Int,
        observedAt: Date? = nil,
        hookProgress: HookProgressEvidence? = nil,
        sessionName: String? = nil
    ) {
        self.targetIdentity = targetIdentity
        self.cpuCores = cpuCores
        self.identicalDescendantCount = identicalDescendantCount
        self.observedAt = observedAt
        self.hookProgress = hookProgress
        self.sessionName = sessionName
    }

    /// The same agent without its name, unless `named` holds it
    /// (`Snapshot.rulesMayName`).
    func named(by named: Set<String>?) -> AgentRuleInput {
        guard let named, !named.contains(targetIdentity) else { return self }
        return AgentRuleInput(
            targetIdentity: targetIdentity, cpuCores: cpuCores,
            identicalDescendantCount: identicalDescendantCount, observedAt: observedAt,
            hookProgress: hookProgress, sessionName: nil)
    }
}

/// Whether the session a process came from is still running.
///
/// Two values rather than the three the design speaks of: whether a live session has
/// gone quiet is a threshold, and a threshold belongs to the rule that owns it. The
/// sampler reports what it can see — the session is there or it is not — and the
/// rule reads the hook evidence beside it.
enum AgentSessionPresence: String, Equatable, Sendable {
    case present
    case gone
}

/// One process inside an agent's tree, with enough of its story to judge it.
///
/// The agent itself never appears here: there is a rule for the root of a tree, and
/// this is about what the root left behind. The session it came from is named even
/// after that session has ended, which is the whole point — a process is worth
/// reporting exactly when nobody is waiting for it any more.
struct DescendantRuleInput: Equatable, Sendable {
    /// The process, not the session: a restarted script is a new target and starts
    /// its own incident rather than continuing the old one.
    let targetIdentity: String
    /// The basename of the executable. Never the arguments — a command line carries
    /// paths, tokens and prompts, and this travels to Telegram.
    let programName: String
    /// The basename of the working directory, when it is known.
    let directoryName: String?
    let cpuCores: CoreEquivalents
    let sessionID: String
    /// The name the session's row in the panel went by, remembered past the end
    /// of the session like the claim itself.
    let sessionName: String?
    let sessionPresence: AgentSessionPresence
    /// The session's own hook evidence, and `nil` once the session is gone.
    let hookProgress: HookProgressEvidence?
    let observedAt: Date

    init(
        targetIdentity: String,
        programName: String,
        directoryName: String?,
        cpuCores: CoreEquivalents,
        sessionID: String,
        sessionName: String? = nil,
        sessionPresence: AgentSessionPresence,
        hookProgress: HookProgressEvidence? = nil,
        observedAt: Date
    ) {
        self.targetIdentity = targetIdentity
        self.programName = programName
        self.directoryName = directoryName
        self.cpuCores = cpuCores
        self.sessionID = sessionID
        self.sessionName = sessionName
        self.sessionPresence = sessionPresence
        self.hookProgress = hookProgress
        self.observedAt = observedAt
    }

    /// The same process with its session's name and its folder left out,
    /// unless `named` holds its session (`Snapshot.rulesMayName`).
    func named(by named: Set<String>?) -> DescendantRuleInput {
        guard let named, !named.contains(sessionID) else { return self }
        return DescendantRuleInput(
            targetIdentity: targetIdentity, programName: programName, directoryName: nil,
            cpuCores: cpuCores, sessionID: sessionID, sessionName: nil,
            sessionPresence: sessionPresence, hookProgress: hookProgress, observedAt: observedAt)
    }
}

/// Whose process this is: the owner's, or one of the machine's own.
///
/// It changes nothing about how the process is judged — a daemon holding a core is
/// a daemon holding a core — and everything about what the owner can do next, which
/// is why it travels rather than being dropped after the reading.
enum ProcessOrigin: String, Codable, Equatable, Sendable {
    case owner
    case system
}

/// One process the stuck-process rule may judge.
///
/// Deliberately thinner than `DescendantRuleInput`: there is no session behind a
/// system daemon, no working directory that may be read, and nothing to say about
/// who is waiting for it. What is left is the load and how long it has held.
struct StuckProcessRuleInput: Equatable, Sendable {
    let targetIdentity: String
    let programName: String
    let origin: ProcessOrigin
    let cpuCores: CoreEquivalents
    let observedAt: Date

    init(
        targetIdentity: String,
        programName: String,
        origin: ProcessOrigin,
        cpuCores: CoreEquivalents,
        observedAt: Date
    ) {
        self.targetIdentity = targetIdentity
        self.programName = programName
        self.origin = origin
        self.cpuCores = cpuCores
        self.observedAt = observedAt
    }
}

/// What the lid-hold rule judges, gathered by the same reading the sleep decision
/// was made from.
///
/// Not part of `HostSample`: that one is written to the database every cycle, and
/// none of this belongs in a record of what the machine was doing — it is what
/// Saqlume was doing to the machine. Reading it a second time beside the sample
/// would also give the rule different numbers than the decision acted on, which is
/// the quiet kind of disagreement this project has already paid for.
/// A stretch the machine spent asleep, seen from the cycle that came back.
///
/// The sampling loop notices it by holding two clocks against each other: the
/// wall clock runs through a sleep and `systemUptime` does not, so the gap
/// between their two deltas is the sleep. Measured on the owner's Mac on
/// 2026-09-09: 235 578 wall seconds since boot against 199 482 of uptime, which
/// is ten hours of sleep that no single clock could have shown.
struct SleepGapRuleInput: Equatable, Sendable {
    let seconds: TimeInterval

    /// Whether Saqlume meant to be holding the lid when the machine went down.
    ///
    /// Taken from the cycle before the sleep and not from this one: waking is
    /// what puts the hold back, so by the time anyone can ask, the answer is
    /// always yes and always useless.
    let holdWasStanding: Bool

    /// Whether the kernel named the shut lid as the cause — `Clamshell Sleep` in
    /// `IOPMrootDomain`. It decides which sentence the owner reads, never whether
    /// he reads one: a cause we did not expect is not a reason to keep quiet.
    let kernelBlamedTheLid: Bool

    var minutes: Int { SpokenSpan.minutes(seconds: seconds) }
}

struct LidHoldRuleInput: Equatable, Sendable {
    /// Whether the lid is being held shut right now.
    let isHoldingLid: Bool
    /// Why it is not. Absent exactly when it is.
    let refusal: LidRefusal?
    /// Whether the lid is actually shut. The hold also stands with the lid up while
    /// agents work, and there is nothing to warn about there: the owner is looking
    /// at the screen.
    let lidIsClosed: Bool
    /// `nil` is a Mac with no battery, or a source that would not answer. Either
    /// way it is not a Mac about to run out of charge.
    let battery: BatteryReading?
    /// How long the lid has been shut, and how long it may be. The rule subtracts
    /// them itself: the threshold belongs to the rule.
    let closedLidFor: TimeInterval?
    let lidTimeLimit: TimeInterval?

    /// Whether the charger went in between the previous cycle and this one.
    ///
    /// Stated by the sampling loop for the same reason `sleepGap` is: a change
    /// lives between two cycles, and the loop is the only place that holds both.
    /// A rule keeping its own memory of the last reading would be a second place
    /// where that state lives, and the first reopened incident would part them.
    ///
    /// False on a cycle that could not read the power source, and on the first
    /// cycle of all: «not known to have changed» is the honest reading of both,
    /// and it is the one that keeps quiet.
    let wallPowerJustAttached: Bool

    /// Whether the hold is backed by the privileged flag rather than the kernel
    /// bit alone.
    ///
    /// A firm hold does not end when the charger goes in — the bit is wiped just
    /// the same and the machine stays awake, measured 2026-09-19 — so the one
    /// warning about that break has nothing to warn about. Defaults to the
    /// fragile reading: a field somebody forgets should leave the warning in
    /// place rather than silence it.
    let holdIsFirm: Bool

    /// Whether the last release under the shut lid put the machine to sleep
    /// (`SleepState.lidReleaseSleeps`, task 113); `nil` on the Mac.
    let releaseSleeps: Bool?

    /// Whether a shut lid nobody holds puts the machine to sleep: always on
    /// the Mac; on Linux not with an outside screen or Plasma's «Do nothing»
    /// (task 113), and a machine awake under its lid is one to warn about.
    let closedLidSleeps: Bool

    /// The charge the lid is let go at: the rule warns that much above it.
    let releasePercent: Double

    /// The only state anything here is worth saying anything about: a lid that is
    /// shut and being kept that way.
    var holdingShut: Bool { isHoldingLid && lidIsClosed }

    init(
        isHoldingLid: Bool,
        refusal: LidRefusal?,
        lidIsClosed: Bool,
        battery: BatteryReading?,
        closedLidFor: TimeInterval?,
        lidTimeLimit: TimeInterval?,
        holdIsFirm: Bool = false,
        wallPowerJustAttached: Bool = false,
        releaseSleeps: Bool? = nil,
        closedLidSleeps: Bool = true,
        releasePercent: Double = SleepDecision.batteryReleasePercent
    ) {
        self.isHoldingLid = isHoldingLid
        self.refusal = refusal
        self.lidIsClosed = lidIsClosed
        self.battery = battery
        self.closedLidFor = closedLidFor
        self.lidTimeLimit = lidTimeLimit
        self.holdIsFirm = holdIsFirm
        self.wallPowerJustAttached = wallPowerJustAttached
        self.releaseSleeps = releaseSleeps
        self.closedLidSleeps = closedLidSleeps
        self.releasePercent = releasePercent
    }
}

/// The pool `pty_pool_low` judges, and the name it gives.
///
/// Carried through the rule input rather than stored with the host sample:
/// nothing reads its history, and a column the database keeps for nobody is a
/// migration for nothing. The rule judges this cycle's reading and no other.
struct PtyPoolRuleInput: Equatable, Sendable {
    let pool: PtyPool
    /// Asked only while the pool is at or above the rule's «stays open» mark
    /// (`DefaultRules.ptyPoolNamesHolders`), so `nil` both below it and when
    /// none of the monitored user's processes holds a terminal.
    let holders: PtyHolders?
}

/// A stretch the helper stood still, seen from the cycle that came back.
///
/// The time between two turns of the sampling loop on the clock that stops
/// while the machine sleeps, so a sleep is not a stall. The battery is the
/// reading of the turn before the stretch, when the trouble began: the turn
/// that comes back is often the one after the charger went in.
struct HelperStallRuleInput: Equatable, Sendable {
    let seconds: TimeInterval
    let battery: BatteryReading?
}

struct RuleInput: Equatable, Sendable {
    let host: HostSample
    let swapGrowthBytesInLastFiveMinutes: UInt64?
    /// When the growth in that sum started arriving. A window reaches back further
    /// than the cycle reading it, and this is how far: the rule hands it on so an
    /// incident is dated by the samples it is about rather than by the cycle that
    /// noticed them. `nil` when nothing grew, or when the window is not kept.
    let swapGrowthSince: Date?
    /// Whether the samples of that sum reach the whole window back.
    let isSwapWindowComplete: Bool
    let newProcessCountInLastTwoMinutes: Int?
    /// When the oldest process in that count started, with the same meaning.
    let newProcessesSince: Date?
    /// `nil` means the process scan did not run this cycle, which is different from
    /// "no agents": agent rules stay silent instead of reporting every known target
    /// as recovered, and the host rules still run.
    let agents: [AgentRuleInput]?
    /// The processes agents left running, with the same meaning of `nil` as
    /// `agents`: the scan did not happen, which is not the same as nothing to
    /// report.
    let descendants: [DescendantRuleInput]?
    /// Every process that may be judged for holding a share steadily, the machine's
    /// own included. `nil` has the same meaning as it does above.
    let stuckCandidates: [StuckProcessRuleInput]?
    /// What Saqlume is holding the lid with, and what stands against it. `nil` is a
    /// cycle that could not read it, which is not the same as nothing to report:
    /// the rule stays silent rather than calling an open incident recovered.
    let lidHold: LidHoldRuleInput?

    /// Whether the machine can turn a name into an address. `nil` is a cycle that
    /// could not read it, and it means the same as it does above: nothing to say,
    /// not «no network».
    ///
    /// One flag rather than a structure of its own, because there is exactly one
    /// fact and a structure holding one would say there were more. What is
    /// measured is the name service — `State:/Network/Global/DNS` — and not a
    /// route or an interface: on 2026-09-07 the path was there the whole time and
    /// every agent still died, because names had stopped resolving.
    let hasNameService: Bool?
    /// The machine's pseudo-terminals, and who holds the most of them once
    /// that was worth asking. `nil` is a cycle that could not read the pool,
    /// with the same meaning as above: nothing to say, not an empty pool.
    let ptyPool: PtyPoolRuleInput?
    /// What the machine did between the previous cycle and this one, when what it
    /// did was sleep. `nil` on a cycle with no sleep behind it — and on one that
    /// could not tell, which is not the same as a cycle in which nothing
    /// happened.
    ///
    /// Measured by the sampling loop rather than by the rule, because it is the
    /// only place that holds both clocks and both cycles. The loop states the
    /// fact; the rule judges it.
    let sleepGap: SleepGapRuleInput?
    /// How long the helper stood still before this cycle, when it did. `nil`
    /// on a cycle that came on time and on the first one, which has nothing to
    /// measure from.
    let helperStall: HelperStallRuleInput?
    /// Whether macOS has Low Power Mode on. `nil` is a cycle that could not
    /// tell, and it means what it means above: nothing to say.
    let lowPowerMode: Bool?
    /// The warnings about the limits of Claude and codex that stand, and the
    /// ones this cycle ended. `nil` is a cycle that did not step the book.
    let limits: LimitStandings?
    /// Monotonic reading taken when the sample was captured. Rule durations are
    /// measured against it, and reading it at drain time instead would compress a
    /// backlog into a few milliseconds — a five-minute rule would never open while
    /// the queue was catching up.
    let monotonicTime: TimeInterval?
    /// What each rule was asked to measure at this cycle. Configuration rather than
    /// machine state, and it rides here for the same reason `monotonicTime` does:
    /// it belongs to the evaluation, and reading it anywhere else would read it at a
    /// different moment than the sample it is judging.
    let sensitivities: [String: RuleSensitivity]
    /// The numbers the owner named, by rule, taken at the same moment
    /// (`RuleSettings.numbers`).
    let numbers: [String: [RuleNumber.Name: Int]]

    init(
        host: HostSample,
        swapGrowthBytesInLastFiveMinutes: UInt64?,
        swapGrowthSince: Date? = nil,
        isSwapWindowComplete: Bool = true,
        newProcessCountInLastTwoMinutes: Int?,
        newProcessesSince: Date? = nil,
        agents: [AgentRuleInput]?,
        descendants: [DescendantRuleInput]? = nil,
        stuckCandidates: [StuckProcessRuleInput]? = nil,
        lidHold: LidHoldRuleInput? = nil,
        hasNameService: Bool? = nil,
        ptyPool: PtyPoolRuleInput? = nil,
        sleepGap: SleepGapRuleInput? = nil,
        helperStall: HelperStallRuleInput? = nil,
        lowPowerMode: Bool? = nil,
        limits: LimitStandings? = nil,
        monotonicTime: TimeInterval? = nil,
        sensitivities: [String: RuleSensitivity] = [:],
        numbers: [String: [RuleNumber.Name: Int]] = [:]
    ) {
        self.host = host
        self.swapGrowthBytesInLastFiveMinutes = swapGrowthBytesInLastFiveMinutes
        self.swapGrowthSince = swapGrowthSince
        self.isSwapWindowComplete = isSwapWindowComplete
        self.newProcessCountInLastTwoMinutes = newProcessCountInLastTwoMinutes
        self.newProcessesSince = newProcessesSince
        self.agents = agents
        self.descendants = descendants
        self.stuckCandidates = stuckCandidates
        self.lidHold = lidHold
        self.hasNameService = hasNameService
        self.ptyPool = ptyPool
        self.sleepGap = sleepGap
        self.helperStall = helperStall
        self.lowPowerMode = lowPowerMode
        self.limits = limits
        self.monotonicTime = monotonicTime
        self.sensitivities = sensitivities
        self.numbers = numbers
    }
}

enum RuleTransitionKind: String, Codable, Equatable, Sendable {
    case opened
    case updated
    case escalated
    case recovered
}

struct RuleTransition: Codable, Equatable, Sendable {
    let kind: RuleTransitionKind
    let incidentID: String
    let ruleID: String
    let targetIdentity: String
    let severity: RuleSeverity
    /// The English sentence, built from the reason when the transition was made.
    ///
    /// Kept rather than dropped, and kept English: this is the canonical record —
    /// it is what `incidents.message` stores, what the panel shows, and what
    /// `stableID` hashes. A notification is phrased for its reader at delivery
    /// time; the record does not move when the reader changes his mind.
    let message: String
    let occurredAt: Date
    let openedAt: Date

    /// When the condition became true, which is earlier than the opening by
    /// however long the rule waited before it spoke.
    ///
    /// Optional because a transition reloaded from an outbox written before this
    /// existed has no such moment, and the opening is then the only start there
    /// is. Left out of `stableID` like every other fact: it would rename every
    /// transition already queued.
    let heldSince: Date?
    let cooldown: TimeInterval

    /// What the observation behind this transition measured, and what the
    /// observation that opened the incident measured. Facts rather than a
    /// sentence, so the panel can render them beside a threshold in the same
    /// units.
    let measurements: [RuleMeasurement]
    let openedMeasurements: [RuleMeasurement]

    /// Why the rule spoke, and why it spoke when the incident opened. What the
    /// sentence was built from, so a reader in another language can build his own
    /// out of the same reason and the same facts.
    ///
    /// Optional because a transition reloaded from a database written before this
    /// existed has no reason and never will: it cannot be recovered after the
    /// fact, and guessing it from the text would be lying.
    let reason: RuleReason?
    let openedReason: RuleReason?

    /// Whether this one goes any further than the database. Decided by the rule
    /// and carried here because the place that writes the outbox is a repository
    /// and has no business knowing rules by name. See `RuleAnnouncement`.
    let isAnnounced: Bool

    init(
        kind: RuleTransitionKind,
        incidentID: String,
        ruleID: String,
        targetIdentity: String,
        severity: RuleSeverity,
        message: String,
        occurredAt: Date,
        openedAt: Date,
        heldSince: Date? = nil,
        cooldown: TimeInterval,
        measurements: [RuleMeasurement] = [],
        openedMeasurements: [RuleMeasurement] = [],
        reason: RuleReason? = nil,
        openedReason: RuleReason? = nil,
        isAnnounced: Bool = true
    ) {
        self.kind = kind
        self.incidentID = incidentID
        self.ruleID = ruleID
        self.targetIdentity = targetIdentity
        self.severity = severity
        self.message = message
        self.occurredAt = occurredAt
        self.openedAt = openedAt
        self.heldSince = heldSince
        self.cooldown = cooldown
        self.measurements = measurements
        self.openedMeasurements = openedMeasurements
        self.reason = reason
        self.openedReason = openedReason
        self.isAnnounced = isAnnounced
    }

    /// Deliberately unchanged by the measurements or the reason: the identity of a transition is
    /// what it says and when, and adding facts to it would give every transition
    /// already in the outbox a new name. The reason is left out for the same
    /// reason and one more: the sentence is derived from it, so it would
    /// distinguish nothing that the sentence does not already distinguish.
    var stableID: String {
        let components = [
            kind.rawValue,
            incidentID,
            ruleID,
            targetIdentity,
            severity.rawValue,
            message,
            String(occurredAt.timeIntervalSince1970.bitPattern),
            String(openedAt.timeIntervalSince1970.bitPattern),
            String(cooldown.bitPattern),
        ]
        let material = components.map { "\($0.utf8.count):\($0)" }.joined()
        let digest = SHA256.hash(data: Data(material.utf8)).prefix(16)
        return "rule.transition.v1." + digest.map { String(format: "%02x", $0) }.joined()
    }
}

enum RuleDisposition: Equatable, Sendable {
    case triggered(RuleSeverity)
    case retained
    case clear
    case unavailable
}

struct RuleObservation: Equatable, Sendable {
    let targetIdentity: String
    let observedAt: Date
    let disposition: RuleDisposition
    /// Why the rule spoke, rather than what to say about it.
    ///
    /// A rule used to build its own English sentence, which meant translating one
    /// was an exercise in finding every place a sentence was spelled, and meant
    /// the English and any other language would be two copies of one piece of
    /// knowledge that drift apart at the first change of a threshold. The rule
    /// reports the reason; `RulePhrasebook` says it, once per language.
    let reason: RuleReason
    let continuityToken: String?

    /// What the rule actually measured, as facts. The sentence is built out of
    /// these, so the sentence and the numbers cannot say different things — and
    /// the panel can render a measurement in the same units it renders a
    /// threshold, which reading raw bytes beside a formatted limit did not allow.
    ///
    /// Empty for an observation that measured nothing: evidence that was
    /// unavailable, or a target that has gone away.
    let measurements: [RuleMeasurement]

    /// How long the engine holds this before opening an incident, instead of the
    /// rule's own duration. Set only by a rule whose wait depends on what it just
    /// saw: a process burning while nobody watches it deserves a shorter wait than
    /// the same process burning while its session works.
    let hold: TimeInterval?

    /// When the trouble this observation reports actually began, for a rule that
    /// knows something the engine cannot see.
    ///
    /// A rule that reads an instant has nothing to add here: the trouble began
    /// with the first bad reading, and the engine watches those go by. A rule that
    /// reads a window is the exception — its number is a sum over samples, and the
    /// oldest sample in that sum is older than the cycle that crossed the band. On
    /// 2026-09-11 that gap was two minutes, and the owner was told an incident
    /// lasted two minutes when the trouble had run five.
    let troubleSince: Date?

    /// Which targets share one incident, for a rule that says several of them
    /// together (`RuleDefinition.foldsIncidents`).
    ///
    /// Each target is still judged alone — its own wait, its own mark — and the
    /// group only decides what the owner reads once it has been. Stated on the
    /// observations of targets that are there; one that has gone is found in the
    /// group it was open in.
    let incidentGroup: String?

    /// Judged on less than the rule looks back at, as a window is until it has
    /// filled: a `clear` of it says nothing of an incident from before a
    /// restart.
    let isPartial: Bool

    init(
        targetIdentity: String,
        observedAt: Date,
        disposition: RuleDisposition,
        reason: RuleReason,
        continuityToken: String?,
        measurements: [RuleMeasurement] = [],
        hold: TimeInterval? = nil,
        troubleSince: Date? = nil,
        incidentGroup: String? = nil,
        isPartial: Bool = false
    ) {
        self.targetIdentity = targetIdentity
        self.observedAt = observedAt
        self.disposition = disposition
        self.reason = reason
        self.continuityToken = continuityToken
        self.measurements = measurements
        self.hold = hold
        self.troubleSince = troubleSince
        self.incidentGroup = incidentGroup
        self.isPartial = isPartial
    }
}

/// How a rule says several open targets of one group as one incident.
///
/// Only the facts are the rule's to state: which reason speaks, when the
/// incident opened and closed, and how long it has held are the engine's, as
/// they are for a target alone. Asked only when the group holds more than one:
/// a group of one is exactly the incident its only target would have had.
struct RuleIncidentFold: Sendable {
    let measurements: @Sendable ([RuleTransition]) -> [RuleMeasurement]
}

/// How readily a rule is willing to open an incident.
///
/// Higher means more readily: `high` fires on values `medium` would let pass. The
/// word matters in the panel, because `low` on its own is ambiguous — it could as
/// easily mean a low threshold, which is the opposite.
///
/// Not every rule can offer all four. Two of them read a state the kernel names
/// rather than a number crossing a band, and there is nothing more eager than
/// reporting every state the kernel calls abnormal — so each definition declares
/// the settings it can actually tell apart.
enum RuleSensitivity: String, Codable, Equatable, Sendable, CaseIterable {
    case off
    case low
    case medium
    case high

    /// The settings at which a rule actually measures.
    ///
    /// `off` is missing on purpose. A rule that is off is never evaluated, so
    /// handing the evaluators a case they can never receive would put a branch in
    /// every one of them that no test could reach.
    enum Active: String, Codable, Equatable, Sendable, CaseIterable {
        case low
        case medium
        case high
    }

    var active: Active? {
        switch self {
        case .off: nil
        case .low: .low
        case .medium: .medium
        case .high: .high
        }
    }
}

/// What a rule is measuring by at a given setting, as facts the panel can phrase.
///
/// A projection of the same band the evaluation reads, never a second copy of the
/// numbers: an explanation that could drift from the behaviour it explains is
/// worse than none.
/// The settings ride along because one rule's threshold is not a number of its
/// own: how long a shut lid may be held is the owner's choice, and a rule that
/// reported its mark without knowing it could only report a share of something the
/// reader would then have to work out. Rules whose marks are theirs alone ignore it.
typealias RuleThresholdReporter = @Sendable (
    RuleGrade,
    RuleSettings
) -> [RuleThreshold]

/// The owner's settings the rules measure by.
struct RuleSettings: Sendable {
    let settings: Settings
    let values: SettingValues

    init(_ settings: Settings, _ values: SettingValues = .untouched) {
        self.settings = settings
        self.values = values
    }

    var lidHoldTimeLimitSeconds: TimeInterval { settings.lidHoldTimeLimitSeconds }
    var lidReleasePercent: Double { Double(values[.lidReleaseCharge]) }
}

typealias RuleEvaluator = @Sendable (
    RuleInput,
    Date?,
    [String: RulePhase],
    RuleGrade
) -> [RuleObservation]

/// Which of a rule's transitions are worth putting in front of the owner.
///
/// Almost every rule wants all of them, and that is the default. The exception is
/// a rule whose condition is that the notification cannot be delivered: while the
/// machine has no name service, nothing leaves it, and the opening would arrive
/// only once the trouble was over — «the network is gone», twenty minutes after
/// it came back, is not a late message but an untrue one. See
/// `docs/records/2026-09-09-network-gone-rule-design.md`.
///
/// A property of the rule rather than a list of rule identifiers held by the
/// thing that delivers: «I say only the all-clear» is something a rule knows
/// about itself.
enum RuleAnnouncement: Sendable {
    case everyTransition
    case recoveryOnly
    /// The mirror of `recoveryOnly`, and for the opposite reason. That one has
    /// nothing true to say at the opening; this one has nothing to say at the
    /// close. A rule that reports something which has already finished happening
    /// — the Mac slept — is repaired before the news arrives, and «it is over»
    /// a second later tells the owner nothing he did not just read. See
    /// `docs/records/2026-09-09-lid-hold-break-design.md`.
    case openingOnly
    /// None of them: another speaks for the rule, once for each thing it has
    /// to say, and repeats nothing (`LimitCallBook`, task 446).
    case nothing

    func carries(_ kind: RuleTransitionKind) -> Bool {
        switch self {
        case .everyTransition: true
        case .recoveryOnly: kind == .recovered
        case .openingOnly: kind == .opened
        case .nothing: false
        }
    }
}

struct RuleDefinition: Sendable {
    let id: String
    let duration: TimeInterval
    let recoveryDuration: TimeInterval
    let cooldown: TimeInterval
    let isEnabled: Bool

    /// The settings the owner may choose between, in one fixed order, so the panel
    /// never has to decide how to sort settings it does not understand.
    let sensitivities: [RuleSensitivity]

    /// Which of this rule's transitions reach the owner's phone. The incident is
    /// written either way — the panel and the history are local and lose nothing.
    let announces: RuleAnnouncement

    /// What the owner may name instead of the grade's.
    let numbers: [RuleNumber]

    let thresholds: RuleThresholdReporter

    /// Whether the rule measures the same at every setting but off: it reports
    /// an event, which there is no more or less of.
    let gradesAlike: Bool

    /// Set by a rule whose observations name an `incidentGroup`; `nil` is one
    /// incident per target, which is every rule but one.
    let foldsIncidents: RuleIncidentFold?

    let evaluator: RuleEvaluator

    init(
        id: String,
        duration: TimeInterval,
        recoveryDuration: TimeInterval = 0,
        cooldown: TimeInterval,
        isEnabled: Bool = true,
        sensitivities: [RuleSensitivity] = RuleSensitivity.allCases,
        announces: RuleAnnouncement = .everyTransition,
        numbers: [RuleNumber] = [],
        thresholds: @escaping RuleThresholdReporter = { _, _ in [] },
        gradesAlike: Bool = false,
        foldsIncidents: RuleIncidentFold? = nil,
        evaluator: @escaping RuleEvaluator
    ) {
        self.id = id
        self.duration = max(duration, 0)
        self.recoveryDuration = max(recoveryDuration, 0)
        self.cooldown = max(cooldown, 0)
        self.isEnabled = isEnabled
        self.sensitivities = RuleSensitivity.allCases.filter(sensitivities.contains)
        self.announces = announces
        self.numbers = numbers
        self.thresholds = thresholds
        self.gradesAlike = gradesAlike
        self.foldsIncidents = foldsIncidents
        self.evaluator = evaluator
    }

    /// How long its condition has to hold where the observation says no wait of
    /// its own.
    func wait(at grade: RuleGrade) -> TimeInterval {
        numbers.first { $0.name == .holdsFor }.map(grade.seconds) ?? duration
    }
}
