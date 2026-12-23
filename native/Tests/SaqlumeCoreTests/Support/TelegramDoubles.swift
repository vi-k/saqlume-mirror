import Foundation
@testable import SaqlumeCore

/// Doubles for the Telegram side, shared rather than copied.
///
/// The queue cases grew these first; the runtime session needs the same two, and
/// a second copy is how a fixture starts drifting from the one it was cloned
/// from.

actor MemoryTelegramStateStore: TelegramStatePersisting {
    private var state = TelegramPersistentState()
    private var replaceCount = 0
    private var loadCount = 0
    private let failReplaceAttempts: Set<Int>
    private let failLoadAttempts: Set<Int>
    init(
        failReplaceAttempts: Set<Int> = [],
        failLoadAttempts: Set<Int> = []
    ) {
        self.failReplaceAttempts = failReplaceAttempts
        self.failLoadAttempts = failLoadAttempts
    }
    /// Fails every load until a case releases it.
    ///
    /// Failing the *n*-th load cannot be aimed: the poller and the delivery loop both
    /// read this store and start together, so whichever wins the race takes the
    /// armed attempt. A case that wants the delivery loop to meet an unreadable
    /// store arms this, waits for the wait it is about, and then releases.
    private var loadsFailUntilReleased = false

    func failLoadsUntilReleased() { loadsFailUntilReleased = true }
    func releaseLoads() { loadsFailUntilReleased = false }

    func load() throws -> TelegramPersistentState {
        loadCount += 1
        if loadsFailUntilReleased { throw QueueFixtureError.persistence }
        if failLoadAttempts.contains(loadCount) { throw QueueFixtureError.persistence }
        return state
    }
    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) throws {
        replaceCount += 1
        if failReplaceAttempts.contains(replaceCount) { throw QueueFixtureError.persistence }
        state = TelegramPersistentState(
            nextOffset: state.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }
    func commitNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) throws {
        state = TelegramPersistentState(
            nextOffset: offset,
            outbox: state.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }
}

/// A far end that answers neither yes nor no, and stops only when cancelled. What a
/// flush deadline exists for.
actor StalledDeliverySender: TelegramDeliverySending {
    func send(_ item: TelegramDeliveryItem) async throws {
        try await Task.sleep(for: .seconds(3_600))
    }
}

actor ScriptedDeliverySender: TelegramDeliverySending {
    /// `failure` is Telegram's own no; `unavailable` is no answer from it.
    enum Result { case success, failure, unavailable }
    private var results: [Result]
    private var sent: [String] = []
    init(results: [Result]) { self.results = results }
    func send(_ item: TelegramDeliveryItem) throws {
        sent.append(item.stableID)
        guard !results.isEmpty else { return }
        switch results.removeFirst() {
        case .success: return
        case .failure: throw TelegramAPIError.httpFailure
        case .unavailable: throw TelegramAPIError.unavailable
        }
    }
    func sentIDs() -> [String] { sent }
}

enum QueueFixtureError: Error { case persistence, network }
