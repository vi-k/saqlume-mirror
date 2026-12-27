import Foundation

/// How often the helper looks at the computer (`watch.every`), and what that
/// makes of what it counts in looks (task 562).
struct WatchPace: Equatable, Sendable {
    static let standard: TimeInterval = 5

    var every = WatchPace.standard

    /// In how many looks what a look no longer finds is gone: not in the first,
    /// and not sooner than the standard pace would say it. A live session can
    /// be late to be recognised, and Claude Code hands a conversation from one
    /// process to another in seconds.
    var looksToBeGone: Int { max(2, Int((Self.standard / max(every, 0.1)).rounded(.up)) + 1) }

    /// Counts in `counted` how many looks running each of `missing` was not found
    /// in, and says which of them are gone.
    func gone(_ missing: Set<String>, counted: inout [String: Int]) -> Set<String> {
        counted = Dictionary(uniqueKeysWithValues: missing.map { ($0, (counted[$0] ?? 0) + 1) })
        return Set(counted.filter { $0.value >= looksToBeGone }.keys)
    }

    /// How many looks there are in `span`.
    func looks(in span: TimeInterval) -> Int { max(1, Int((span / max(every, 0.1)).rounded(.up))) }
}
