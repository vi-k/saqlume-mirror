import Foundation
import XCTest

@testable import SaqlumeCore

/// The session that stands between a rule transition and the owner's phone.
///
/// Everything around it is covered closely — the delivery queue, the poller, the
/// binding, the command router — and it was not: eight percent of its lines, and
/// the only ones a test had ever run were the backoff arithmetic. What it does
/// is not plumbing. It decides what an incident looks like by the time it is
/// queued, and how hard to push when the far end keeps saying no.
final class LiveTelegramRuntimeTests: XCTestCase {
    func testATransitionWithNoBoundChatIsRefusedRatherThanQueued() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue, binding: { nil as TelegramBinding? })

        try await assertThrowsAsync {
            try await session.accept(transition: transition(kind: .opened), language: .en)
        }

        let pending = try await queue.pending()
        XCTAssertEqual(pending, [], "a transition with nowhere to go was queued anyway")
    }

    /// The status is not decoration: it goes into the stable identity the queue
    /// deduplicates on, so a recovery that called itself active would collide
    /// with the opening it was recovering from.
    func testARecoveryIsQueuedAsRecoveredAndAnOpeningAsActive() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue)

        try await session.accept(transition: transition(kind: .opened), language: .en)
        try await session.accept(transition: transition(kind: .recovered), language: .en)

        let pending = try await queue.pending()
        XCTAssertEqual(pending.count, 2)
        XCTAssertEqual(pending.map(\.kind), [.opening, .recovery])
        XCTAssertNotEqual(
            pending[0].stableID, pending[1].stableID,
            "the recovery took the identity of the opening it recovered from"
        )
    }

    /// While nothing goes out, all that happens to an incident stands in one
    /// queue. One that came back with the same words was taken for a repeat of
    /// its first opening, and the all-clear between them was the last word the
    /// owner got (task 460).
    func testAnIncidentThatComesBackWhileNothingGoesOutIsAnnouncedAgain() async throws {
        let queue = TelegramDeliveryQueue(persistence: MemoryTelegramStateStore())
        let session = makeSession(queue: queue)
        let again = transition(kind: .opened, openedAfter: 600)

        try await session.accept(transition: transition(kind: .opened), language: .en)
        try await session.accept(transition: transition(kind: .recovered), language: .en)
        try await session.accept(transition: again, language: .en)
        try await session.accept(transition: again, language: .en)

        let pending = try await queue.pending()
        XCTAssertEqual(pending.map(\.kind), [.opening, .recovery, .opening])
    }

    /// Found on the live machine: `yes` held a whole core for fifteen minutes and
    /// the owner was sent «yes держит 0 ядер». The reason travelled and the numbers
    /// did not — this rebuilt the incident field by field and forgot the
    /// measurements, so the composer looked up a reading that was not there and
    /// printed the zero it falls back to.
    /// The owner read «длилось 10 минут» under an all-clear whose own opening
    /// alert had said the condition held fifteen. A rule opens at the end of its
    /// wait, so how long the incident was open and how long the trouble lasted
    /// differ by exactly that wait — and the second is what the reader is being
    /// told.
    func testAnAllClearCountsFromWhenTheConditionBeganNotFromTheOpening() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue)
        let openedAt = Date(timeIntervalSince1970: 1_777_000_000)

        try await session.accept(
            transition: RuleTransition(
                kind: .recovered,
                incidentID: "incident-3",
                ruleID: "stuck_process",
                targetIdentity: "system-400",
                severity: .warning,
                message: "WindowServer is no longer running",
                occurredAt: openedAt.addingTimeInterval(10 * 60),
                openedAt: openedAt,
                heldSince: openedAt.addingTimeInterval(-15 * 60),
                cooldown: 900,
                reason: .processGone.naming("WindowServer")
            ),
            language: .ru
        )

        let text = try await queue.pending().first?.text ?? ""
        XCTAssertTrue(text.contains("длилось 25 минут"), text)
    }

    /// The swap pair the owner read on 2026-09-11, replayed with the machine's own
    /// numbers: growth began at 21:52:27.030, the alarm went out at 21:54:37.759
    /// when memory pressure turned, and the all-clear came at 21:57:36.005. He was
    /// told «длилось 2 минуты» — the incident's own life, floored — for a trouble
    /// that had run five minutes and nine seconds.
    func testTheSwapPairOfTheEleventhSaysTheWholeStretch() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue)

        try await session.accept(
            transition: RuleTransition(
                kind: .recovered,
                incidentID: "11:swap_growthhost",
                ruleID: "swap_growth",
                targetIdentity: "host",
                severity: .warning,
                message: "Swap growth slowed to 42.0 MB in five minutes",
                occurredAt: Date(timeIntervalSince1970: 1_789_145_856.00455),
                openedAt: Date(timeIntervalSince1970: 1_789_145_677.75911),
                heldSince: Date(timeIntervalSince1970: 1_789_145_547.03012),
                cooldown: 900,
                measurements: [RuleMeasurement(
                    subject: .swapGrowth,
                    unit: .bytes,
                    number: 44_040_192
                )],
                reason: .swapGrowthSlowed
            ),
            language: .ru
        )

        let text = try await queue.pending().first?.text ?? ""
        XCTAssertTrue(text.contains("длилось 5 минут"), text)
    }

    func testAQueuedNotificationKeepsTheNumbersTheSentenceQuotes() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue)
        let measurement = RuleMeasurement(subject: .processCPU, unit: .cores, number: 1)

        try await session.accept(
            transition: RuleTransition(
                kind: .opened,
                incidentID: "incident-2",
                ruleID: "stuck_process",
                targetIdentity: "owner-24529",
                severity: .warning,
                message: "yes has held 100% of a core without a break for over 15 min.",
                occurredAt: Date(timeIntervalSince1970: 1_777_000_000),
                openedAt: Date(timeIntervalSince1970: 1_777_000_000),
                cooldown: 900,
                measurements: [measurement],
                openedMeasurements: [measurement],
                reason: .stuckProcessHolding(program: "yes", minutes: 15),
                openedReason: .stuckProcessHolding(program: "yes", minutes: 15)
            ),
            language: .ru
        )

        let pending = try await queue.pending()
        XCTAssertEqual(
            try XCTUnwrap(pending.first).text,
            "🟠 [открыто] <b>yes</b> держит 100% ядра без перерыва уже 15 минут"
        )
    }

    func testAQueuedTransitionCarriesTheOwnersChatAndTheIncidentItIsAbout() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue, binding: {
            TelegramBinding(chatID: 4_242, senderUserID: 7)
        })

        try await session.accept(transition: transition(kind: .opened), language: .en)

        let pending = try await queue.pending()
        let item = try XCTUnwrap(pending.first)
        XCTAssertEqual(item.chatID, 4_242)
        XCTAssertEqual(item.incidentID, "incident-1")
        XCTAssertEqual(item.text, "🟠 [opened] Agent tree has 21 identical descendants")
    }

    /// A rejected head keeps its place in the queue, so a fixed cadence would ask
    /// the same refusing API again every two seconds for as long as the refusal
    /// lasts. The streak is read after the attempt, so the very first refusal
    /// already waits four seconds rather than two — and the moment one gets
    /// through, the loop is back to its resting cadence.
    func testTheDeliveryLoopBacksOffWhileRefusedAndReturnsWhenItGetsThrough() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let sender = ScriptedDeliverySender(results: [.failure, .failure, .success])
        let sleeps = RecordedSleeps()
        let session = makeSession(queue: queue, sender: sender, sleep: sleeps.record)

        try await session.accept(transition: transition(kind: .opened), language: .en)
        try await session.start()
        let observed = await sleeps.waitForCount(3)
        await session.shutdown()

        XCTAssertEqual(
            observed, [4, 8, 2],
            "the loop either hammered the refusing API or stayed slow after it recovered"
        )
    }

    func testStartingTwiceRunsOneLoopRatherThanTwo() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let sender = ScriptedDeliverySender(results: [])
        let sleeps = RecordedSleeps()
        let session = makeSession(queue: queue, sender: sender, sleep: sleeps.record)

        try await session.start()
        try await session.start()
        _ = await sleeps.waitForCount(2)
        await session.shutdown()

        // Two loops would deliver the same queue twice over and double every
        // request the far end sees.
        let delays = await sleeps.values()
        XCTAssertEqual(
            Set(delays), [2],
            "a second start added a loop of its own: \(delays)"
        )
    }

    func testShutdownLeavesNothingStillDelivering() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let sleeps = RecordedSleeps()
        let session = makeSession(queue: queue, sleep: sleeps.record)

        try await session.start()
        _ = await sleeps.waitForCount(1)
        await session.shutdown()
        let afterShutdown = await sleeps.values().count

        // Nothing may run after shutdown returns: the process is on its way out
        // and the database is being checkpointed behind it.
        try await Task.sleep(for: .milliseconds(50))
        let later = await sleeps.values().count
        XCTAssertEqual(later, afterShutdown)
    }

    /// Flushing is the stage between "stop listening" and "stop existing", and it
    /// delivers what the loop accepted but never sent. Until it did, the stage was
    /// word for word the stop below it: nothing was lost, because the outbox is
    /// durable, but an all-clear could wait in it until the next start hours later.
    func testFlushDeliversWhatWasAcceptedButNeverSent() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(
            queue: queue,
            sender: ScriptedDeliverySender(results: [.success])
        )
        try await session.accept(transition: transition(kind: .opened), language: .en)
        let accepted = try await queue.pending().count
        XCTAssertEqual(accepted, 1)

        try await session.flushAccepted()

        let pending = try await queue.pending()
        XCTAssertTrue(pending.isEmpty, "the flush left work it could have delivered")
    }

    /// A far end saying no ends the flush rather than being waited out. The deadline
    /// is there for a slow channel, not a broken one, and the refused transition is
    /// not dropped: it keeps its place for the next start.
    func testFlushEndsAtARefusalAndLeavesTheTransitionForTheNextStart() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let sleeps = RecordedSleeps()
        let session = makeSession(
            queue: queue,
            sender: ScriptedDeliverySender(results: Array(repeating: .failure, count: 20)),
            sleep: sleeps.record
        )
        try await session.accept(transition: transition(kind: .opened), language: .en)

        try await session.flushAccepted()

        let pending = try await queue.pending().count
        XCTAssertEqual(pending, 1, "the flush dropped a transition the far end had refused")
        // The loop's backoff belongs to the loop. A flush that waited it out would
        // hold up the stop behind it for no gain.
        let waits = await sleeps.values()
        XCTAssertTrue(waits.isEmpty, "\(waits)")
    }

    /// And a channel that answers neither yes nor no is bounded rather than waited
    /// on: the deadline expires, the flush returns, and the outbox keeps the work.
    func testFlushGivesUpAtItsDeadlineRatherThanHoldingTheStop() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(
            queue: queue,
            sender: StalledDeliverySender(),
            deadlineSleep: { _ in }
        )
        try await session.accept(transition: transition(kind: .opened), language: .en)

        try await session.flushAccepted()

        let stranded = try await queue.pending().count
        XCTAssertEqual(stranded, 1)
    }

    /// A far end saying no and a database that cannot be read are different
    /// failures, and the loop waits differently for them: a refusal keeps its place
    /// in a backoff that starts at two seconds, while storage being unreadable is a
    /// five-second hold before anything is attempted again.
    func testStorageThatCannotBeReadHoldsTheLoopLongerThanARefusalDoes() async throws {
        let store = MemoryTelegramStateStore()
        await store.failLoadsUntilReleased()
        let queue = TelegramDeliveryQueue(persistence: store)
        let sleeps = RecordedSleeps()
        // The store becomes readable during the hold. Releasing it from the case
        // instead would race the loop, which does not really wait: its sleep is
        // recorded rather than spent, so it is back for another load at once.
        let session = makeSession(queue: queue, sleep: { seconds in
            await sleeps.record(seconds)
            await store.releaseLoads()
        })

        try await session.start()
        let observed = await sleeps.waitForCount(2)
        await session.shutdown()

        XCTAssertEqual(observed, [5, 2])
    }

    /// A stop that comes before the polling task gets into the poller still
    /// stops it. The case puts the stop there on purpose: the task waits
    /// until the poller has seen it. Before task 438 the task let itself in
    /// after that stop and polled on, and the stop waited for it for ever;
    /// so the case waits on its own deadline and, past it, stops the poller
    /// once more so as to return.
    func testAShutdownRightAfterStartStopsAPollerNotYetIn() async throws {
        let queue = TelegramDeliveryQueue(persistence: MemoryTelegramStateStore())
        let api = CountingPollingAPI()
        let poller = Self.poller(api: api, queue: queue)
        let session = makeSession(queue: queue, poller: poller, beforePolling: {
            await Self.waitUntil { await poller.stopsForTesting > 0 }
        })

        try await session.start()
        let shutdown = Finished()
        let stopping = Task {
            await session.shutdown()
            await shutdown.set()
        }
        if await !shutdown.within(seconds: 5) {
            XCTFail("shutdown did not return: the poller's stop was lost")
            await poller.stop()
        }
        await stopping.value

        let polls = await api.calls()
        XCTAssertEqual(polls, 0, "the poller polled after the stop that came for it")
    }

    /// A stop that comes while `start` itself waits leaves nothing polling,
    /// and a second `start` after that one stop starts nothing either: the
    /// session is still delivering. After a whole `shutdown` it polls again.
    func testAStopWhileStartingLeavesNothingPollingTillTheNextStart() async throws {
        let queue = TelegramDeliveryQueue(persistence: MemoryTelegramStateStore())
        let api = CountingPollingAPI()
        let poller = Self.poller(api: api, queue: queue)
        let entered = Finished()
        let session = makeSession(queue: queue, poller: poller, beforeBegin: {
            await entered.set()
            await Self.waitUntil { await poller.stopsForTesting > 0 }
        })

        let starting = Task { try await session.start() }
        _ = await entered.within(seconds: 5)
        await session.stopAccepting()
        try await starting.value
        try await session.start()
        try await Task.sleep(for: .milliseconds(50))

        let polling = await poller.runsInForTesting
        let polls = await api.calls()
        XCTAssertEqual(polling, 0, "a run was left going after the stop")
        XCTAssertEqual(polls, 0, "the poller polled after a stop that came while starting")

        await session.shutdown()
        try await session.start()
        await Self.waitUntil { await api.calls() > 0 }
        let again = await api.calls()
        XCTAssertGreaterThan(again, 0, "a start after a whole shutdown polled nothing")
        await session.shutdown()
    }

    private static func poller(
        api: any TelegramPollingAPI = SilentPollingAPI(),
        queue: TelegramDeliveryQueue
    ) -> TelegramPoller {
        TelegramPoller(
            api: api,
            queue: queue,
            processor: SilentUpdateProcessor(),
            sleep: { _ in throw CancellationError() }
        )
    }

    /// Waits for [condition], two seconds at most: a case whose condition
    /// never comes fails on its own assertions rather than hanging.
    private static func waitUntil(_ condition: @Sendable () async -> Bool) async {
        let deadline = Date().addingTimeInterval(2)
        while await !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private func makeSession(
        queue: TelegramDeliveryQueue,
        poller: TelegramPoller? = nil,
        sender: any TelegramDeliverySending = ScriptedDeliverySender(results: []),
        binding: @escaping DefaultLiveTelegramRuntimeSession.Binding = {
            TelegramBinding(chatID: 1, senderUserID: 2)
        },
        sleep: @escaping DefaultLiveTelegramRuntimeSession.Sleep = { _ in },
        deadlineSleep: @escaping DefaultLiveTelegramRuntimeSession.Sleep = { seconds in
            try? await Task.sleep(for: .seconds(seconds))
        },
        beforeBegin: @escaping @Sendable () async -> Void = {},
        beforePolling: @escaping @Sendable () async -> Void = {}
    ) -> DefaultLiveTelegramRuntimeSession {
        DefaultLiveTelegramRuntimeSession(
            poller: poller ?? Self.poller(queue: queue),
            queue: queue,
            sender: sender,
            binding: binding,
            sleep: sleep,
            deadlineSleep: deadlineSleep,
            beforeBegin: beforeBegin,
            beforePolling: beforePolling
        )
    }

    /// The all-clear counts from the moment the condition began, not from the
    /// moment the incident opened — those differ by the wait the rule makes
    /// before opening, and the owner reads both numbers in the same thread. He
    /// read «held for 55 minutes» in an update and «lasted 47 minutes» in the
    /// all-clear two minutes later, and both were right, which is what made the
    /// pair wrong.
    func testTheAllClearCountsFromWhenTheConditionBeganNotFromTheOpening() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue)
        let began = Date(timeIntervalSince1970: 1_777_000_000)
        let recovery = RuleTransition(
            kind: .recovered,
            incidentID: "incident-1",
            ruleID: "forgotten_descendant",
            targetIdentity: "tree-42",
            severity: .warning,
            message: "qemu is no longer running",
            occurredAt: began.addingTimeInterval(57 * 60),
            // The rule waited ten minutes before it opened anything.
            openedAt: began.addingTimeInterval(10 * 60),
            heldSince: began,
            cooldown: 900,
            reason: RuleReason.processGone.naming("qemu")
        )

        try await session.accept(transition: recovery, language: .en)

        let pending = try await queue.pending()
        XCTAssertEqual(pending.count, 1)
        let sent = try XCTUnwrap(pending.first).text
        XCTAssertTrue(sent.contains("lasted 57 min"), sent)
    }

    /// A transition from a row written before the moment was stored has only the
    /// opening to count from, and says so rather than saying nothing.
    func testAnAllClearWithoutThatMomentFallsBackToTheOpening() async throws {
        let store = MemoryTelegramStateStore()
        let queue = TelegramDeliveryQueue(persistence: store)
        let session = makeSession(queue: queue)
        let opened = Date(timeIntervalSince1970: 1_777_000_000)
        let recovery = RuleTransition(
            kind: .recovered,
            incidentID: "incident-1",
            ruleID: "forgotten_descendant",
            targetIdentity: "tree-42",
            severity: .warning,
            message: "qemu is no longer running",
            occurredAt: opened.addingTimeInterval(47 * 60),
            openedAt: opened,
            cooldown: 900,
            reason: RuleReason.processGone.naming("qemu")
        )

        try await session.accept(transition: recovery, language: .en)

        let pending = try await queue.pending()
        let sent = try XCTUnwrap(pending.first).text
        XCTAssertTrue(sent.contains("lasted 47 min"), sent)
    }

    private func transition(
        kind: RuleTransitionKind,
        openedAfter delay: TimeInterval = 0
    ) -> RuleTransition {
        RuleTransition(
            kind: kind,
            incidentID: "incident-1",
            ruleID: "identical_descendants",
            targetIdentity: "tree-42",
            severity: .warning,
            message: "Agent tree has 21 identical descendants",
            occurredAt: Date(timeIntervalSince1970: 1_777_000_000 + delay),
            openedAt: Date(timeIntervalSince1970: 1_777_000_000 + delay),
            cooldown: 900
        )
    }
}

/// Records what the loop asked to wait for instead of waiting it out. A case
/// that spent the real delays would take a minute to prove eight seconds.
private actor RecordedSleeps {
    private var recorded: [Double] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func record(_ seconds: Double) async {
        recorded.append(seconds)
        let ready = waiters.filter { recorded.count >= $0.count }
        waiters.removeAll { recorded.count >= $0.count }
        for waiter in ready { waiter.continuation.resume() }
    }

    func values() -> [Double] { recorded }

    func waitForCount(_ count: Int) async -> [Double] {
        if recorded.count < count {
            await withCheckedContinuation { continuation in
                waiters.append((count, continuation))
            }
        }
        return Array(recorded.prefix(count))
    }
}

/// The poller is not what these cases are about; it is here because the session
/// owns one. It is told to stop before it asks anything.
private actor SilentPollingAPI: TelegramPollingAPI {
    func getUpdates(offset _: Int64) async throws -> [TelegramUpdate] { [] }
    func answerCallbackQuery(id _: String) async throws {}
}

/// Counts what the poller asked: the cases about a stop prove by it that
/// nothing polled after the stop.
private actor CountingPollingAPI: TelegramPollingAPI {
    private var asked = 0

    func calls() -> Int { asked }

    func getUpdates(offset _: Int64) async throws -> [TelegramUpdate] {
        asked += 1
        return []
    }

    func answerCallbackQuery(id _: String) async throws {}
}

/// A one-way flag a case waits on with a deadline of its own, so a case
/// about something that may never come returns instead of holding the run.
private actor Finished {
    private var done = false

    func set() { done = true }

    func within(seconds: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return done
    }
}

private actor SilentUpdateProcessor: TelegramUpdateProcessing {
    func process(update _: TelegramUpdate) async throws -> TelegramUpdateOutcome { TelegramUpdateOutcome(action: .none) }
}
