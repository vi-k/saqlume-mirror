import Foundation

enum RulePhase: String, Equatable, Sendable {
    case normal
    case pending
    case active
    case recovering
}

struct RuleState: Equatable, Sendable {
    var phase: RulePhase = .normal
    var phaseStartedAt: TimeInterval?
    var openedAt: Date?
    var severity: RuleSeverity?
    /// Why the rule last spoke, and why it spoke when the incident opened.
    ///
    /// The sentence is not held here: it is derived from these and the
    /// measurements, and holding both would be holding one piece of knowledge
    /// twice.
    var reason: RuleReason?
    var openedReason: RuleReason?

    var measurements: [RuleMeasurement] = []
    /// What the observation that opened the incident measured. Held apart from
    /// the current one for the same reason the opening sentence is.
    var openedMeasurements: [RuleMeasurement] = []
    /// When the trouble the incident is about actually began: the first bad
    /// reading of the streak, or the oldest sample that reading was built from
    /// when the rule names one.
    ///
    /// Held here because only the engine sees a streak. A rule sees one cycle and
    /// can state the window it requires; it cannot state how long the condition
    /// has gone on, and quoting the window on an update is how the owner came to
    /// read «has held … for over 15 min» half an hour into an incident.
    ///
    /// Not the opening less the wait, which is what this used to be. That dates a
    /// streak by the cycle that happened to look rather than by the reading that
    /// started it, and the two are five seconds apart on a working machine and
    /// minutes apart across a sleep.
    var heldSince: Date?
    var continuityToken: String?
    /// Taken from before a restart (`RuleMemory`) and seen by no reading since:
    /// its first `clear` is not believed at once.
    var isRestored = false
}

/// The incidents an engine has open, as it keeps them over a restart of the
/// helper (task 383). A wait not served out is not here, nor a moment of the
/// monotonic clock, which a restart of the Mac starts over.
struct RuleMemory: Codable, Equatable, Sendable {
    struct Target: Codable, Equatable, Sendable {
        let rule: String
        let target: String
        let openedAt: Date
        let severity: RuleSeverity
        var reason: RuleReason? = nil
        var openedReason: RuleReason? = nil
        var measurements: [RuleMeasurement] = []
        var openedMeasurements: [RuleMeasurement] = []
        var heldSince: Date? = nil
        var continuityToken: String? = nil
    }

    struct Group: Codable, Equatable, Sendable {
        let rule: String
        let group: String
        let target: String
        let openedAt: Date
        let severity: RuleSeverity
        var openedReason: RuleReason? = nil
        var openedMeasurements: [RuleMeasurement] = []
        var heldSince: Date? = nil
        let members: [RuleTransition]
    }

    var targets: [Target] = []
    var groups: [Group] = []
}

/// One incident that several targets of a rule share (`RuleIncidentFold`).
///
/// Beside the targets' own states rather than in them: each target keeps its
/// wait and its mark, and this only holds what the owner has been told about
/// them together. In memory like they are — a restarted helper closes what was
/// open as interrupted, and the group goes with it.
struct RuleGroupState: Equatable, Sendable {
    /// The target that opened the incident. Its name is the incident's name, so
    /// a group of one is exactly the incident that target would have had alone,
    /// and a group that gathers again after closing opens a new row rather than
    /// overwriting the last: the incidents table keeps one row per name.
    let targetIdentity: String
    let openedAt: Date
    let openedReason: RuleReason?
    let openedMeasurements: [RuleMeasurement]
    var severity: RuleSeverity
    /// The earliest streak of any target the group has held, kept after that
    /// target leaves: the trouble began then, whoever is left burning.
    var heldSince: Date?
    /// Each open target's latest transition, by target.
    var members: [String: RuleTransition]
}

struct RuleStateKey: Hashable, Sendable {
    let ruleID: String
    let targetIdentity: String

    var incidentID: String {
        "\(ruleID.utf8.count):\(ruleID)\(targetIdentity)"
    }
}
