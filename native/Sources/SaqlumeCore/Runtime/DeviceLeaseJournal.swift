import Foundation

/// The installs and uninstalls the guard let through for sessions holding no
/// lease on the phone, kept beside the desk. See
/// `docs/records/2026-11-05-lease-journal-design.md`.
///
/// An actor of its own rather than part of the desk: the guard writes here
/// without waiting, and a write must never stand between a take and its
/// answer. The journal holds its records in memory, newest first, for the
/// snapshot, and writes them to the store behind a chain of its own, as the
/// desk does, so the store sees them in the order they were recorded.
///
/// At most `keptPerPhone` records per phone and none older than `keptFor`;
/// the rest is pruned, in memory and in the store, at every write and at the
/// load.
actor DeviceLeaseJournal {
    /// As many as the card may show: the most of `panel.lease_rows`.
    static let keptPerPhone = 30
    static let keptFor: TimeInterval = 7 * 24 * 3_600

    private var keptFor: TimeInterval

    private let store: any DeviceLeaseJournalStore
    private let clock: @Sendable () -> Date

    /// Newest first.
    private var records: [DeviceLeaseJournalRecord] = []
    private var changeContinuation: AsyncStream<Void>.Continuation?
    /// The last queued batch of store writes; each waits for the one before.
    private var writeTail: Task<Void, Error>?

    init(
        store: any DeviceLeaseJournalStore, keptFor: TimeInterval = DeviceLeaseJournal.keptFor,
        clock: @escaping @Sendable () -> Date
    ) {
        self.keptFor = keptFor
        self.store = store
        self.clock = clock
    }

    deinit {
        changeContinuation?.finish()
    }

    /// Reads what the last run left, pruned, and prunes the store to match.
    /// Called once, before the guard can record anything.
    func load() async throws {
        let since = clock().addingTimeInterval(-keptFor)
        records = DeviceLeaseJournalRecord.pruned(
            try await store.journal(), keep: Self.keptPerPhone, since: since
        )
        changeContinuation?.yield()
        try await chain { store in
            try await store.prune(keep: Self.keptPerPhone, since: since)
        }
    }

    /// How long the owner has the records kept (task 562): what is older goes
    /// from the store at the next write.
    func keep(for span: TimeInterval) {
        guard keptFor != span else { return }
        keptFor = span
        changeContinuation?.yield()
    }

    /// Adds `new`, in the order given, so the last of them is the newest.
    ///
    /// Memory and the subscriber learn of them before the store does, and
    /// keep them when the write fails: the snapshot shows what the guard let
    /// through whatever the database does.
    ///
    /// Memory is kept in the store's order, `at` descending and, at the same
    /// moment, the later recorded first, so that both prune the same records.
    /// A clock stepped back gives a record an `at` older than those before
    /// it, and it takes its place by `at`, not at the top.
    ///
    /// Returns once the store has the records too. The guard does not wait
    /// for that (`LiveHelperDaemon.record(_:)` hands them over), but the
    /// records it hands over later wait their turn behind this call: a slow
    /// store delays when they reach the snapshot, never the guard's answer.
    func record(_ new: [DeviceLeaseJournalRecord]) async throws {
        guard !new.isEmpty else { return }
        let since = clock().addingTimeInterval(-keptFor)
        records = DeviceLeaseJournalRecord.pruned(
            Self.newestFirst(new.reversed() + records), keep: Self.keptPerPhone, since: since
        )
        changeContinuation?.yield()
        try await chain { store in
            try await store.append(new)
            try await store.prune(keep: Self.keptPerPhone, since: since)
        }
    }

    /// The records as they stand, newest first; one that aged past
    /// `keptFor` since the last write is not shown.
    func snapshot() -> [DeviceLeaseJournalRecord] {
        let since = clock().addingTimeInterval(-keptFor)
        return records.filter { $0.at >= since }
    }

    /// A stream that yields after every change, as the desk's does. It serves
    /// one subscriber: asking again ends the earlier stream.
    func changes() -> AsyncStream<Void> {
        changeContinuation?.finish()
        let (stream, continuation) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        changeContinuation = continuation
        return stream
    }

    /// Returns once every store write queued so far has ended, written or not.
    func drained() async {
        _ = await writeTail?.result
    }

    /// `records` sorted by `at`, newest first, keeping their order where two
    /// share a moment.
    private static func newestFirst(
        _ records: [DeviceLeaseJournalRecord]
    ) -> [DeviceLeaseJournalRecord] {
        records.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset < $1.offset }
            .map(\.element)
    }

    private func chain(
        _ write: @escaping @Sendable (any DeviceLeaseJournalStore) async throws -> Void
    ) async throws {
        let previous = writeTail
        let store = self.store
        let next = Task<Void, Error> {
            _ = await previous?.result
            try await write(store)
        }
        writeTail = next
        try await next.value
    }
}
