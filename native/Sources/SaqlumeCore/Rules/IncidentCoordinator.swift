import Foundation

protocol IncidentPersisting: Sendable {
    func upsert(incident: Incident) async throws
}

protocol IncidentTransitionPersisting: IncidentPersisting {
    func commit(incident: Incident, transition: RuleTransition) async throws
}

struct IncidentNotificationCandidate: Equatable, Sendable {
    let kind: RuleTransitionKind
    let incident: Incident

    init(kind: RuleTransitionKind, incident: Incident) {
        self.kind = kind
        self.incident = incident
    }
}

struct IncidentCoordinationResult: Equatable, Sendable {
    let transitions: [RuleTransition]

    init(transitions: [RuleTransition]) {
        self.transitions = transitions
    }
}

actor IncidentCoordinator {
    private struct PendingDurableEvaluation {
        let evaluation: RuleEngine.PreparedEvaluation
        let incidents: [Incident]
        let publicationTime: TimeInterval
        var nextIndex: Int
    }

    private let engine: RuleEngine
    private let transitionRepository: any IncidentTransitionPersisting
    private let monotonicClock: @Sendable () -> TimeInterval
    private var lastMonotonicTime: TimeInterval?
    private var lastNotificationAt: [String: TimeInterval] = [:]
    /// The sentence the owner was last sent about each open incident.
    ///
    /// Not a second copy of what the transition holds: that says why the rule
    /// spoke, and this says what he was actually told. They come apart exactly
    /// where it matters — a reading that moved by something the sentence does
    /// not quote makes a new transition and the same words, and the same words
    /// twice are not news.
    ///
    /// In memory like the clock beside it: a restarted helper has not told him
    /// anything yet, and a first message after a restart is allowed through.
    private var lastNotificationMessage: [String: String] = [:]
    private var pendingDurableEvaluation: PendingDurableEvaluation?
    private var durablePersistenceTask: Task<Void, any Error>?
    private var completedDurableResults: [UInt64: IncidentCoordinationResult] = [:]
    private var isEvaluating = false
    private var evaluationWaiters: [CheckedContinuation<Void, Never>] = []

    /// The durable contract is required rather than sniffed with `as?`. While it was
    /// optional, the shape of a test double silently chose the branch under test, and
    /// production only ever ran the durable one — so the notification path had no
    /// coverage at all.
    init(
        rules: [RuleDefinition] = DefaultRules.all,
        repository: any IncidentTransitionPersisting,
        monotonicClock: @escaping @Sendable () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        }
    ) {
        engine = RuleEngine(rules: rules)
        transitionRepository = repository
        self.monotonicClock = monotonicClock
    }

    /// Compatibility initializer for callers that previously supplied a date clock.
    /// The adapter clamps backward jumps so elapsed time never decreases.
    init(
        rules: [RuleDefinition] = DefaultRules.all,
        repository: any IncidentTransitionPersisting,
        clock: @escaping @Sendable () -> Date
    ) {
        let adapter = NondecreasingDateClock(clock)
        engine = RuleEngine(rules: rules)
        transitionRepository = repository
        monotonicClock = adapter.now
    }

    /// Preserves the legacy clock label while making monotonic elapsed time authoritative.
    init(
        rules: [RuleDefinition] = DefaultRules.all,
        repository: any IncidentTransitionPersisting,
        clock _: @escaping @Sendable () -> Date,
        monotonicClock: @escaping @Sendable () -> TimeInterval
    ) {
        engine = RuleEngine(rules: rules)
        transitionRepository = repository
        self.monotonicClock = monotonicClock
    }

    deinit {
        durablePersistenceTask?.cancel()
    }

    func ruleDescriptions(settings: RuleSettings) -> [RuleDescription] {
        engine.descriptions(settings: settings)
    }

    func evaluate(input: RuleInput) async throws -> IncidentCoordinationResult {
        // The actor suspends inside the commit, so a second caller could prepare a new
        // evaluation on top of a pending one: the engine would then be committed out
        // of order and the process would die on a precondition. Evaluations run one
        // at a time; a second caller waits.
        await beginEvaluation()
        defer { endEvaluation() }
        let publicationTime = nextMonotonicTime(observedAt: input.monotonicTime)
        try await finishPendingDurableEvaluation()
        let evaluation = engine.prepare(input: input, monotonicTime: publicationTime)
        let incidents = evaluation.transitions.map(makeIncident)
        pendingDurableEvaluation = PendingDurableEvaluation(
            evaluation: evaluation,
            incidents: incidents,
            publicationTime: publicationTime,
            nextIndex: 0
        )
        try await finishPendingDurableEvaluation()
        guard let result = completedDurableResults.removeValue(
            forKey: evaluation.baseRevision
        ) else {
            preconditionFailure("A committed durable rule evaluation lost its result.")
        }
        return result
    }

    /// Waits for the current durable commit and lets shutdown and tests join it.
    func flushPendingPersistence() async throws {
        try await finishPendingDurableEvaluation()
    }

    private func finishPendingDurableEvaluation() async throws {
        if let durablePersistenceTask {
            try await durablePersistenceTask.value
            return
        }
        guard pendingDurableEvaluation != nil else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            try await self.drainPendingDurableEvaluation()
        }
        durablePersistenceTask = task
        do {
            try await task.value
            durablePersistenceTask = nil
        } catch {
            durablePersistenceTask = nil
            throw error
        }
    }

    private func drainPendingDurableEvaluation() async throws {
        while var pending = pendingDurableEvaluation,
              pending.nextIndex < pending.evaluation.transitions.count {
            let index = pending.nextIndex
            try await transitionRepository.commit(
                incident: pending.incidents[index],
                transition: pending.evaluation.transitions[index]
            )
            pending.nextIndex += 1
            pendingDurableEvaluation = pending
        }
        guard let completed = pendingDurableEvaluation else { return }
        let result = IncidentCoordinationResult(
            transitions: completed.evaluation.transitions
        )
        engine.commit(completed.evaluation)
        completedDurableResults[completed.evaluation.baseRevision] = result
        if completedDurableResults.count > 8,
           let oldest = completedDurableResults.keys.min() {
            completedDurableResults.removeValue(forKey: oldest)
        }
        pendingDurableEvaluation = nil
    }

    private func beginEvaluation() async {
        while isEvaluating {
            await withCheckedContinuation { continuation in
                evaluationWaiters.append(continuation)
            }
        }
        isEvaluating = true
    }

    private func endEvaluation() {
        isEvaluating = false
        let waiting = evaluationWaiters
        evaluationWaiters.removeAll(keepingCapacity: false)
        for continuation in waiting {
            continuation.resume()
        }
    }

    private func nextMonotonicTime(observedAt observed: TimeInterval? = nil) -> TimeInterval {
        let rawTime = observed ?? monotonicClock()
        let finiteTime = rawTime.isFinite ? rawTime : (lastMonotonicTime ?? 0)
        let time = max(lastMonotonicTime ?? finiteTime, finiteTime)
        lastMonotonicTime = time
        return time
    }

    private func makeIncident(_ transition: RuleTransition) -> Incident {
        Incident(from: transition)
    }

    /// Answers whether a transition still deserves a notification, without
    /// recording one. Delivery records the notification only after it succeeds,
    /// so a failed send is retried instead of being swallowed by the cooldown.
    ///
    /// The interval is the owner's setting rather than the rule's declared
    /// cooldown, and it is asked for here rather than carried on the transition on
    /// purpose: a transition that waited out a restart in the durable outbox is
    /// judged by what the owner wants now, not by what he wanted when it was
    /// written.
    func shouldNotify(transition: RuleTransition, repeatEvery interval: TimeInterval) -> Bool {
        shouldNotify(transition, every: interval, at: nextMonotonicTime())
    }

    func recordNotification(for transition: RuleTransition) {
        if transition.kind == .recovered {
            lastNotificationAt.removeValue(forKey: transition.incidentID)
            lastNotificationMessage.removeValue(forKey: transition.incidentID)
        } else {
            lastNotificationAt[transition.incidentID] = nextMonotonicTime()
            lastNotificationMessage[transition.incidentID] = transition.message
        }
    }

    private func shouldNotify(
        _ transition: RuleTransition,
        every interval: TimeInterval,
        at publicationTime: TimeInterval
    ) -> Bool {
        switch transition.kind {
        case .opened, .escalated, .recovered:
            return true
        case .updated:
            // Zero is the owner asking for no repeats, which includes the first one
            // after a restart: an unremembered notification is still a repetition
            // of something he was already told.
            guard interval > 0 else { return false }
            // Word for word what he was last told is not worth telling again,
            // however long the interval has been. His night of 2026-09-08: the
            // lid hold ended and the same sentence arrived five more times over
            // four hours, while the condition it described could not change
            // until he lifted the lid.
            //
            // Before the clock, not after: an update with nothing new must not
            // consume the interval either, or a reading that moved a second
            // later would wait out another one to be heard.
            if lastNotificationMessage[transition.incidentID] == transition.message {
                return false
            }
            guard let lastNotification = lastNotificationAt[transition.incidentID] else {
                return true
            }
            return publicationTime - lastNotification >= interval
        }
    }
}

private final class NondecreasingDateClock: @unchecked Sendable {
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var lastTime: TimeInterval?

    init(_ clock: @escaping @Sendable () -> Date) {
        self.clock = clock
    }

    func now() -> TimeInterval {
        lock.withLock {
            let currentTime = clock().timeIntervalSinceReferenceDate
            let time = max(lastTime ?? currentTime, currentTime)
            lastTime = time
            return time
        }
    }
}
