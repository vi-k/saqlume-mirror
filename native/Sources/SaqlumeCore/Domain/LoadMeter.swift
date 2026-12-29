import Foundation

/// The cores every process of the owner used since the last look, for the
/// load block (task 606, design «Процессор»).
///
/// As `RunMeter` does for one run, it counts what a process's own and reaped
/// time grew, so that a compiler or a tester shorter than a cycle is counted
/// with the parent that reaped it. `RunMeter` takes the time of a process
/// that went away from the same look; here every process is by itself, and a
/// parent may reap a child a cycle after it went from the table. So the
/// nearest living ancestor owes that time, and what its reaped time grows by
/// pays the debt first. A parent that never waits for its children gets none
/// of their time, and the debt is let go after `patience` looks.
///
/// Pure: the reading is the caller's (`RunTimeReading`), off the daemon's
/// actor.
struct LoadMeter: Equatable, Sendable {
    /// How many looks a debt waits to be paid.
    static let patience = 3

    private struct Debt: Equatable, Sendable {
        var seconds: TimeInterval
        var looks = 0
    }

    private struct Member: Equatable, Sendable {
        let times: RunTimes
        let parent: ProcessIdentity?
    }

    private var members: [ProcessIdentity: Member] = [:]
    private var debts: [ProcessIdentity: [Debt]] = [:]
    private(set) var lastLook: Date?

    /// One look at every process. [parents] names the parent of each in this
    /// cycle's table; [slept] is how much of the time since the last look the
    /// machine was asleep. The cores by process, or nil at the first look and
    /// with no time between two.
    mutating func look(
        at now: Date, times: [ProcessIdentity: RunTimes], parents: [ProcessIdentity: ProcessIdentity],
        running: Set<ProcessIdentity>, slept: TimeInterval = 0
    ) -> [ProcessIdentity: Double]? {
        let since = lastLook
        for (gone, member) in members where !running.contains(gone) {
            debts[gone] = nil
            guard let heir = heir(of: member, running: running) else { continue }
            debts[heir, default: []].append(Debt(seconds: member.times.total))
        }

        var grown: [ProcessIdentity: TimeInterval] = [:]
        for (identity, now) in times {
            if let before = members[identity]?.times {
                let reaped = pay(identity, from: max(0, now.reaped - before.reaped))
                grown[identity] = max(0, now.own - before.own) + reaped
            } else if let since, Self.started(identity) > since {
                grown[identity] = now.total
            } else {
                grown[identity] = 0
            }
        }

        debts = debts.compactMapValues { owed in
            let left = owed.compactMap { debt in
                debt.looks + 1 < Self.patience ? Debt(seconds: debt.seconds, looks: debt.looks + 1) : nil
            }
            return left.isEmpty ? nil : left
        }
        // One that runs and could not be read this time keeps what it had.
        members = members.filter { running.contains($0.key) && times[$0.key] == nil }
        for (identity, read) in times {
            members[identity] = Member(times: read, parent: parents[identity])
        }
        lastLook = now
        guard let since else { return nil }
        let span = now.timeIntervalSince(since) - slept
        guard span > 0 else { return nil }
        return grown.mapValues { $0 / span }
    }

    /// The nearest ancestor still running, by the parents as last seen.
    private func heir(of member: Member, running: Set<ProcessIdentity>) -> ProcessIdentity? {
        var seen: Set<ProcessIdentity> = []
        var above = member.parent
        while let ancestor = above, seen.insert(ancestor).inserted {
            if running.contains(ancestor) { return ancestor }
            above = members[ancestor]?.parent
        }
        return nil
    }

    /// What is left of [reaped] once the debts of [identity] are paid from
    /// it, the oldest first.
    private mutating func pay(_ identity: ProcessIdentity, from reaped: TimeInterval) -> TimeInterval {
        guard var owed = debts[identity] else { return reaped }
        var left = reaped
        for index in owed.indices {
            let paid = min(left, owed[index].seconds)
            owed[index].seconds -= paid
            left -= paid
        }
        owed.removeAll { $0.seconds <= 0 }
        debts[identity] = owed.isEmpty ? nil : owed
        return left
    }

    private static func started(_ identity: ProcessIdentity) -> Date {
        Date(timeIntervalSince1970: TimeInterval(identity.startTime) / 1_000_000)
    }
}
