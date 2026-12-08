import Foundation

// Which persistence types satisfy which domain ports. Kept together so the answer
// to "who can store an incident" is one list rather than a search.

extension EventRepository: IncidentPersisting {}
extension PersistentPersistence: IncidentPersisting {}
extension PersistenceMode: IncidentPersisting {}
extension EventRepository: IncidentTransitionPersisting {}
extension PersistentPersistence: IncidentTransitionPersisting {}
extension PersistenceMode: IncidentTransitionPersisting {}
extension PersistenceMode: StopAuditPersisting {}

extension PersistenceMode: TelegramStatePersisting {
    func load() async throws -> TelegramPersistentState {
        try await loadTelegramState()
    }

    func loadSnapshot() async throws -> TelegramPersistenceSnapshot {
        try await loadTelegramSnapshot()
    }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws {
        try await replaceTelegramDeliveryState(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool {
        try await replaceTelegramDeliveryState(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs,
            ifGenerationMatches: expectedGeneration
        )
    }

    func commitNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64]
    ) async throws {
        try await commitTelegramNextOffset(offset, deliveredUpdateIDs: deliveredUpdateIDs)
    }

    func commitNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool {
        try await commitTelegramNextOffset(
            offset,
            deliveredUpdateIDs: deliveredUpdateIDs,
            ifGenerationMatches: expectedGeneration
        )
    }
}

/// The desk keeps its leases where everything else is kept, so that a database
/// that fails over to memory takes the leases with it rather than leaving the
/// desk writing to a file nobody reads.
extension PersistenceMode: DeviceLeaseStore {
    func all() async throws -> [DeviceLease] {
        try await deviceLeases()
    }

    func save(_ lease: DeviceLease) async throws {
        try await saveDeviceLease(lease)
    }

    func delete(device: String) async throws {
        try await deleteDeviceLease(device: device)
    }
}

/// The lease journal beside the leases, for the same reason.
extension PersistenceMode: DeviceLeaseJournalStore {
    func journal() async throws -> [DeviceLeaseJournalRecord] {
        try await deviceLeaseJournal()
    }

    func append(_ records: [DeviceLeaseJournalRecord]) async throws {
        try await appendDeviceLeaseJournal(records)
    }

    func prune(keep: Int, since: Date) async throws {
        try await pruneDeviceLeaseJournal(keep: keep, since: since)
    }
}

extension PersistenceMode: TelegramSecurityEventPersisting {
    func record(_ event: TelegramSecurityEvent) async throws {
        try await recordTelegramSecurityEvent(event)
    }
}

