import Foundation
@testable import SaqlumeCore

/// The shipped host rules with their recovery window removed.
///
/// `RuleEngineTests` and `IncidentCoordinatorTests` are about the engine and the
/// coordinator — ordering, cooldown, batch retry, whose timestamp wins — and reached
/// for `DefaultRules.memoryPressure` only because it was the shortest rule that opens
/// and closes at once. When that rule gained a minute of quiet before its all-clear,
/// seven cases that never mentioned recovery timing failed. They borrow the shipped
/// evaluator here and set their own policy, so a policy change stays a policy change.
enum RuleDoubles {
    static let instantMemoryPressure = instant(DefaultRules.memoryPressure)
    static let instantThermalPressure = instant(DefaultRules.thermalPressure)

    /// The shipped rule with its hold removed.
    ///
    /// Several cases use `identical_descendants` as a convenient way to make an
    /// incident happen — they are about the coordinator, the engine or the outbox,
    /// not about that rule. The rule now holds for five minutes before it opens
    /// anything, which is right for the product and beside the point for them.
    static func withoutHold(_ rule: RuleDefinition) -> RuleDefinition {
        RuleDefinition(
            id: rule.id,
            duration: 0,
            recoveryDuration: rule.recoveryDuration,
            cooldown: rule.cooldown,
            isEnabled: rule.isEnabled,
            sensitivities: rule.sensitivities,
            thresholds: rule.thresholds,
            evaluator: rule.evaluator
        )
    }

    private static func instant(_ rule: RuleDefinition) -> RuleDefinition {
        RuleDefinition(
            id: rule.id,
            duration: rule.duration,
            cooldown: rule.cooldown,
            isEnabled: rule.isEnabled,
            // Carried over, not defaulted: a double that claimed settings the rule it
            // stands in for cannot offer would be a double of a different rule.
            sensitivities: rule.sensitivities,
            evaluator: rule.evaluator
        )
    }
}
