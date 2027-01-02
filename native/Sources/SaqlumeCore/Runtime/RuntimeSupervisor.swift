import Foundation

struct RuntimeQueueCapacities: Equatable, Sendable {
    let persistence: Int
    let rules: Int

    init(persistence: Int = 256, rules: Int = 256) {
        self.persistence = max(persistence, 1)
        self.rules = max(rules, 1)
    }
}

/// The bounded handover between sampling and the workers that drain it. Sleep
/// ownership belongs to the daemon, which applies it directly; routing it through
/// here as well would give the policy two homes.
actor RuntimeSupervisor {
    private let capacities: RuntimeQueueCapacities
    private var latestHostSample: HostSample?
    private var persistenceQueue: [HostSample] = []
    private var rulesQueue: [RuleInput] = []
    private var isAccepting = true
    private var droppedCount = 0

    init(capacities: RuntimeQueueCapacities = RuntimeQueueCapacities()) {
        self.capacities = capacities
    }

    /// Every queue here drops its oldest entry under pressure and reports success.
    /// Without a count of that, a warning that never arrived leaves no trace at all.
    func droppedUnderPressure() -> Int { droppedCount }

    /// False once the helper stops: nothing is judged any more.
    @discardableResult
    func accept(sample: HostSample, ruleInput: RuleInput?) -> Bool {
        guard isAccepting else { return false }
        latestHostSample = sample
        droppedCount += Self.appendNewest(
            sample,
            to: &persistenceQueue,
            capacity: capacities.persistence
        )
        if let ruleInput {
            droppedCount += Self.appendNewest(
                ruleInput,
                to: &rulesQueue,
                capacity: capacities.rules
            )
        }
        return true
    }

    func stopAccepting() {
        isAccepting = false
    }

    func drainPersistence() -> [HostSample] {
        defer { persistenceQueue.removeAll(keepingCapacity: true) }
        return persistenceQueue
    }

    func drainRules() -> [RuleInput] {
        defer { rulesQueue.removeAll(keepingCapacity: true) }
        return rulesQueue
    }

    @discardableResult
    private static func appendNewest<Element>(
        _ element: Element,
        to queue: inout [Element],
        capacity: Int
    ) -> Int {
        var dropped = 0
        if queue.count >= capacity {
            dropped = queue.count - capacity + 1
            queue.removeFirst(dropped)
        }
        queue.append(element)
        return dropped
    }
}

public actor RuntimeTerminationSignal {
    private var requested = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func wait() async {
        guard !requested else { return }
        await withCheckedContinuation { continuation in
            if requested {
                continuation.resume()
            } else {
                waiters.append(continuation)
            }
        }
    }

    public func requestShutdown() {
        guard !requested else { return }
        requested = true
        let pending = waiters
        waiters.removeAll(keepingCapacity: false)
        for continuation in pending {
            continuation.resume()
        }
    }

    func wasRequested() -> Bool {
        requested
    }
}
