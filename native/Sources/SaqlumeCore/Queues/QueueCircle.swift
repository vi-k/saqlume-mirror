import Foundation

/// Who waits for whom over all the queues, and those whose waiting would never
/// end (task 543): a command in a place of one queue waits for another, whose
/// place is held by a command that waits for the first.
///
/// A plain function of what the desks say, with no desk, file or process: a
/// case draws the world by hand.
struct QueueCircle: Equatable, Sendable {
    /// A place somebody has.
    struct Holder: Hashable, Sendable {
        let queue: QueueKey
        let place: Int
    }

    struct Waiter: Equatable, Sendable {
        let token: String
        let queue: QueueKey
        /// When it first stood in the queue: the last to come is turned away.
        let since: Date
        /// The places it stands inside.
        let inside: Set<Holder>
        /// Whether it can be turned away: a run that stands is not.
        var yields = true
    }

    /// One queue as it is now.
    struct Line: Equatable, Sendable {
        /// The places taken, with who has each, as its row says it.
        var held: [Int: String]
        /// Whether a place is free, whoever will have it.
        var free: Bool
    }

    /// The one to turn away, and the way round, for the words of its refusal:
    /// the queue waited for, who holds it, and so on back to the waiter.
    struct Victim: Equatable, Sendable {
        let token: String
        let queue: QueueKey
        let round: [Step]

        struct Step: Equatable, Sendable {
            let queue: QueueKey
            let holder: String
        }
    }

    let lines: [QueueKey: Line]
    let waiters: [Waiter]

    /// Whom to turn away; nil while every waiting ends by itself.
    ///
    /// A holder ends when every waiter inside it is served, one with none
    /// inside by itself; a waiter is served when its queue has a place free or
    /// a holder that ends. Whoever that leaves out waits for ever: for a place
    /// among themselves, or behind those who do. Only the first can be helped
    /// by a refusal, and it is the last of them to come.
    func victim() -> Victim? {
        let stuck = stuck()
        guard !stuck.isEmpty else { return nil }
        let circling = stuck.compactMap { waiter in round(from: waiter, among: stuck).map { (waiter, $0) } }
            .filter { $0.0.yields }
        guard let (last, round) = circling.max(by: { ($0.0.since, $0.0.token) < ($1.0.since, $1.0.token) })
        else { return nil }
        return Victim(token: last.token, queue: last.queue, round: round)
    }

    private func stuck() -> [Waiter] {
        var served: Set<String> = []
        while true {
            let left = waiters.filter { !served.contains($0.token) }
            let kept = left.reduce(into: Set<Holder>()) { $0.formUnion($1.inside) }
            let more = left.filter { waiter in
                guard let line = lines[waiter.queue] else { return true }
                return line.free || line.held.keys.contains { !kept.contains(Holder(queue: waiter.queue, place: $0)) }
            }
            if more.isEmpty { return left }
            served.formUnion(more.map(\.token))
        }
    }

    /// The shortest way from `waiter` through who holds what it waits for and
    /// what those wait for, back to a place `waiter` is inside.
    private func round(from waiter: Waiter, among stuck: [Waiter]) -> [Victim.Step]? {
        var seen: Set<String> = [waiter.token]
        var ways: [(at: Waiter, steps: [Victim.Step])] = [(waiter, [])]
        while !ways.isEmpty {
            let (at, steps) = ways.removeFirst()
            for (place, label) in (lines[at.queue]?.held ?? [:]).sorted(by: { $0.key < $1.key }) {
                let holder = Holder(queue: at.queue, place: place)
                let steps = steps + [Victim.Step(queue: at.queue, holder: label)]
                if waiter.inside.contains(holder) { return steps }
                for next in stuck where next.inside.contains(holder) && seen.insert(next.token).inserted {
                    ways.append((next, steps))
                }
            }
        }
        return nil
    }
}

extension QueueCircle.Victim {
    /// Why, for the one turned away: `the queue stand is held by «deploy»,
    /// which waits for the queue landing, held by «show», which this command
    /// is part of`.
    var reason: String {
        var words = "it would wait for ever: "
        for (index, step) in round.enumerated() {
            words += index == 0 ? "\(Self.name(step.queue)) is held by " : ", which waits for \(Self.name(step.queue)), held by "
            words += "«\(step.holder)»"
        }
        return words + ", which this command is part of"
    }

    private static func name(_ queue: QueueKey) -> String {
        switch queue {
        case let .project(_, name): "the queue \(name)"
        case .machine: "the queue of heavy runs"
        }
    }
}
