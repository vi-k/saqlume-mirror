import Foundation

/// Which limit of a login: one of the two windows every number of the
/// subscription comes with, or the weekly limit of one model, which only a
/// poll says (`PolledLimits.models`).
enum LimitKind: Hashable, Sendable {
    case fiveHour
    case sevenDay
    case model(String)

    private static let modelPrefix = "model:"

    /// The word it travels and is kept by, `RuleReason.limit`.
    var wire: String {
        switch self {
        case .fiveHour: "five_hour"
        case .sevenDay: "seven_day"
        case let .model(name): Self.modelPrefix + name
        }
    }

    init?(wire: String) {
        switch wire {
        case "five_hour": self = .fiveHour
        case "seven_day": self = .sevenDay
        default:
            guard wire.hasPrefix(Self.modelPrefix), wire.count > Self.modelPrefix.count else { return nil }
            self = .model(String(wire.dropFirst(Self.modelPrefix.count)))
        }
    }

    init(_ kind: RateLimitWindowKind) {
        switch kind {
        case .fiveHour: self = .fiveHour
        case .sevenDay: self = .sevenDay
        }
    }

    /// The order the limits of a login are said in: the short window, the
    /// week, then the models by name.
    static func precedes(_ lhs: LimitKind, _ rhs: LimitKind) -> Bool {
        lhs.place == rhs.place ? lhs.wire < rhs.wire : lhs.place < rhs.place
    }

    private var place: Int {
        switch self {
        case .fiveHour: 0
        case .sevenDay: 1
        case .model: 2
        }
    }
}
