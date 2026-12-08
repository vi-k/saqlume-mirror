import Foundation

/// One rule, as the panel needs to know it.
///
/// Facts only: the identifier, the settings this rule can tell apart, the one it is
/// running at, and the two spans that govern it. The sentence explaining what the
/// rule watches is the panel's to write, because the panel is where the reader's
/// language is and the helper is a background daemon with no notion of one.
struct RuleDescription: Codable, Equatable, Sendable {
    let id: String
    /// In one fixed order, so the panel never has to decide how to sort settings it
    /// does not understand.
    let sensitivities: [RuleSensitivity]
    let sensitivity: RuleSensitivity
    /// How long the condition must hold before an incident opens; zero for a rule
    /// that opens on sight.
    let holdSeconds: TimeInterval
    let cooldownSeconds: TimeInterval

    /// What the rule is measuring by at the setting it is running at. Empty when
    /// it is off, because a rule that is off is measuring by nothing.
    let thresholds: [RuleThreshold]

    init(
        id: String,
        sensitivities: [RuleSensitivity],
        sensitivity: RuleSensitivity,
        holdSeconds: TimeInterval,
        cooldownSeconds: TimeInterval,
        thresholds: [RuleThreshold] = []
    ) {
        self.id = id
        self.sensitivities = sensitivities
        self.sensitivity = sensitivity
        self.holdSeconds = holdSeconds
        self.cooldownSeconds = cooldownSeconds
        self.thresholds = thresholds
    }
}

/// Every rule that actually runs, in the order they are evaluated.
struct RuleCatalogue: Codable, Equatable, Sendable {
    let rules: [RuleDescription]

    init(rules: [RuleDescription]) {
        self.rules = rules
    }
}
