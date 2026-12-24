import Foundation

/// What a threshold is for.
enum RuleThresholdRole: String, CaseIterable, Codable, Equatable, Sendable {
    /// Above this — or under it, for a rule watching something running out — an
    /// incident opens.
    case opens
    /// The same, but the incident opens as critical rather than as a warning.
    case opensCritical
    /// The owner is called once more at this, the incident being critical already.
    case callsAgain
    /// An open incident stays open until the value passes this. Every rule with a
    /// band has one: a value wandering around a single threshold would otherwise
    /// open and close an incident every cycle.
    case staysOpen
    /// How long the condition also has to have been silent. Only the loop rule has
    /// one, and it is what tells burning apart from waiting.
    case silence
    /// How long the condition has to hold before an incident opens. A rule with one
    /// wait states it as its own duration and never reports it here; these two exist
    /// for the rule whose wait depends on whether anyone is watching the process.
    case waitsWhileWorking
    case waitsWhileIdle
    /// How long the condition has to hold **without a break** before an incident
    /// opens. Its own role rather than one of the two above, because there is no
    /// session behind the process it describes and so no second wait to tell it
    /// apart from.
    case holdsFor
}

/// What a threshold is measured in.
///
/// The panel turns this into words. It is an enumeration rather than free text so
/// that a unit nobody has taught the panel to say is a compile error there, not a
/// sentence with a raw token in it.
enum RuleThresholdUnit: String, CaseIterable, Codable, Equatable, Sendable {
    case percentOfMachine
    case percentOfDisk
    /// A share of the battery, which `percentOfMachine` would have called a share
    /// of the processor.
    case percentOfCharge
    /// A share of the machine's pseudo-terminals, for the same reason: said as
    /// `percentOfMachine` it would read as a share of the processor.
    case percentOfPtyPool
    /// A share of a limit of a subscription.
    case percentOfLimit
    case bytes
    case count
    case cores
    case seconds
    /// The value is a name the kernel gives a state, not a number.
    case state
}

/// One number — or one state — a rule is measuring by right now.
///
/// Facts, not sentences: the helper has no notion of the reader's language, and
/// the panel has no business knowing what `medium` means for a given rule. What
/// travels is the role, the unit and the value.
struct RuleThreshold: Codable, Equatable, Sendable {
    let role: RuleThresholdRole
    let unit: RuleThresholdUnit
    /// Set for every unit but `state`.
    let number: Double?
    /// Set only for `state`.
    let state: String?

    init(role: RuleThresholdRole, unit: RuleThresholdUnit, number: Double) {
        self.role = role
        self.unit = unit
        self.number = number
        state = nil
    }

    init(role: RuleThresholdRole, state: String) {
        self.role = role
        unit = .state
        number = nil
        self.state = state
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decode(RuleThresholdRole.self, forKey: .role)
        unit = try container.decode(RuleThresholdUnit.self, forKey: .unit)
        number = try container.decodeIfPresent(Double.self, forKey: .number)
        state = try container.decodeIfPresent(String.self, forKey: .state)
    }
}
