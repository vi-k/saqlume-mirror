import Foundation

protocol LiveTelegramRuntimeSession: Sendable {
    func start() async throws
    /// The language is named by the caller rather than read here: only the daemon
    /// holds the settings, and reading them at delivery time instead would phrase
    /// a queued notification in whatever language the owner had moved to since.
    func accept(transition: RuleTransition, language: AppLanguage.Resolved) async throws
    /// Queues a call about a limit. With no chat bound there is nobody to
    /// tell, now or later, and it returns as if told.
    func accept(limitCall: LimitCall, language: AppLanguage.Resolved) async throws
    func stopAccepting() async
    func flushAccepted() async throws
    func shutdown() async
}

actor DefaultLiveTelegramRuntimeSession: LiveTelegramRuntimeSession {
    typealias Binding = @Sendable () async throws -> TelegramBinding?
    /// What the loop does between deliveries. Named so a case can watch the
    /// backoff instead of waiting it out: proving that a refused item is retried
    /// after eight seconds should not take eight seconds.
    typealias Sleep = @Sendable (Double) async -> Void

    private let poller: TelegramPoller
    private let queue: TelegramDeliveryQueue
    /// The protocol rather than the one implementation of it. The queue this is
    /// handed to already takes the protocol, so holding the concrete type here
    /// bought nothing and put the loop out of reach of every case.
    private let sender: any TelegramDeliverySending
    private let binding: Binding
    private let sleep: Sleep
    /// The flush deadline waits on its own clock. The loop's `sleep` is stubbed out
    /// in cases so a backoff can be proved without spending it, and a deadline on
    /// that clock would expire before the drain it is supposed to bound.
    private let deadlineSleep: Sleep
    private var pollingTask: Task<Void, Never>?
    private var deliveryTask: Task<Void, Never>?
    /// Every `stopAccepting` counts here first, before it waits on anything:
    /// a `start` that sees the count moved across its own wait was stopped
    /// while it started, and polls nothing.
    private var stopsSeen: UInt64 = 0
    /// Where a case puts its stop on purpose: before the poller lets this
    /// session in, and between that and the polling task's own run. Empty
    /// outside the cases.
    private let beforeBegin: @Sendable () async -> Void
    private let beforePolling: @Sendable () async -> Void

    init(
        poller: TelegramPoller,
        queue: TelegramDeliveryQueue,
        sender: any TelegramDeliverySending,
        binding: @escaping Binding,
        sleep: @escaping Sleep = DefaultLiveTelegramRuntimeSession.defaultSleep,
        deadlineSleep: @escaping Sleep = DefaultLiveTelegramRuntimeSession.defaultSleep,
        beforeBegin: @escaping @Sendable () async -> Void = {},
        beforePolling: @escaping @Sendable () async -> Void = {}
    ) {
        self.poller = poller
        self.queue = queue
        self.sender = sender
        self.binding = binding
        self.sleep = sleep
        self.deadlineSleep = deadlineSleep
        self.beforeBegin = beforeBegin
        self.beforePolling = beforePolling
    }

    static let defaultSleep: Sleep = { seconds in
        try? await Task.sleep(for: .seconds(seconds))
    }

    /// Starts delivering and polling. The poller lets the session in before
    /// the polling task runs: a task that let itself in could do it after a
    /// stop that came for it, and poll on with nobody left to stop it, the
    /// stop waiting on it for ever (task 438).
    func start() async throws {
        guard pollingTask == nil, deliveryTask == nil else { return }
        // Before the first wait: a second `start` arriving in it finds this
        // and leaves.
        deliveryTask = Task { [weak self] in await self?.deliveryLoop() }
        let before = stopsSeen
        await beforeBegin()
        let ticket = await poller.begin()
        // Stopped while starting. That stop either spent the ticket or came
        // before it; then nothing polls, and a later run sets itself going.
        guard stopsSeen == before else { return }
        pollingTask = Task { [poller, beforePolling] in
            await beforePolling()
            await poller.run(ticket)
        }
    }

    func stopAccepting() async {
        stopsSeen &+= 1
        await poller.stop()
        await pollingTask?.value
        pollingTask = nil
    }

    func accept(transition: RuleTransition, language: AppLanguage.Resolved) async throws {
        guard let owner = try await binding() else {
            throw LiveHelperDaemonError.telegramTransitionFailed
        }
        let incident = Incident(from: transition)
        _ = try await queue.enqueue(.lifecycle(
            candidate: IncidentNotificationCandidate(
                kind: transition.kind,
                incident: incident
            ),
            chatID: owner.chatID,
            language: language,
            // How long the condition held, not how long the incident was open.
            // A rule opens at the end of its wait, so the two differ by exactly
            // that wait: the owner read «длилось 10 минут» under an all-clear
            // whose own opening alert had said the condition held fifteen. A
            // transition from an outbox written before this has only the opening
            // to count from.
            heldFor: transition.occurredAt.timeIntervalSince(
                transition.heldSince ?? transition.openedAt
            )
        ))
    }

    func accept(limitCall: LimitCall, language: AppLanguage.Resolved) async throws {
        guard let owner = try await binding() else { return }
        _ = try await queue.enqueue(.limitCall(limitCall, chatID: owner.chatID, language: language))
    }

    /// The stage between "stop listening" and "stop existing", and it delivers what
    /// the loop accepted but never sent. Once, and without the loop's backoff: the
    /// first refusal ends the flush, because the deadline is there for a slow channel
    /// rather than a broken one. Anything still queued when it expires is not lost —
    /// the outbox is durable and the next start picks it up — it is only late.
    func flushAccepted() async throws {
        await stopAccepting()
        await stopDelivering()
        let drain = Task { [queue, sender] in
            try await queue.deliver(using: sender)
        }
        let deadline = Task { [deadlineSleep] in
            await deadlineSleep(Self.flushDeadline)
            drain.cancel()
        }
        _ = try? await drain.value
        deadline.cancel()
    }

    /// Stopping delivers nothing. A stop can be a machine going to sleep under an
    /// unreachable network, and the outbox is what makes that safe.
    func shutdown() async {
        await stopAccepting()
        await stopDelivering()
    }

    private func stopDelivering() async {
        deliveryTask?.cancel()
        await deliveryTask?.value
        deliveryTask = nil
    }

    static let flushDeadline: Double = 5

    static func deliveryDelay(afterFailures streak: Int) -> Double {
        guard streak > 0 else { return 2 }
        return min(2 * pow(2, Double(streak)), 60)
    }

    private func deliveryLoop() async {
        while !Task.isCancelled {
            do {
                try await queue.deliver(using: sender)
                // A rejected head keeps its place, so a fixed two-second cadence
                // would hammer the API for as long as the rejection lasts.
                let streak = await queue.deliveryFailureStreak()
                await sleep(Self.deliveryDelay(afterFailures: streak))
                if Task.isCancelled { return }
            } catch is CancellationError {
                return
            } catch {
                await sleep(5)
                if Task.isCancelled { return }
            }
        }
    }

}
