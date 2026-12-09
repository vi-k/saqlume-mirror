import Foundation
import SQLite3

// What the helper does while the database is unavailable, and how it gets back onto
// one: the bounded in-memory store, the facade that switches between the two, and
// the promotion that moves everything the memory store holds into the reopened
// database.
//
// This is where to look for why something was not saved in bounded mode. The file
// was called DatabaseRecovery.swift, which described a different one of its eight
// jobs.

struct BoundedSampleCounts: Equatable, Sendable {
    let host: Int
    let agent: Int

    init(host: Int, agent: Int) {
        self.host = host
        self.agent = agent
    }
}

/// How much the bounded store keeps before it starts dropping. The defaults are
/// the shipped caps; a test asks for a smaller one so that a case about the
/// boundary costs what the boundary costs rather than what five hundred rows do.
struct BoundedMemoryCapacities: Equatable, Sendable {
    let hostSamples: Int
    let agentSamples: Int
    let events: Int
    let incidents: Int
    let sessions: Int
    let ruleTransitions: Int

    init(
        hostSamples: Int = 720,
        agentSamples: Int = 360,
        events: Int = 500,
        incidents: Int = 500,
        sessions: Int = 500,
        ruleTransitions: Int = 500
    ) {
        self.hostSamples = max(hostSamples, 1)
        self.agentSamples = max(agentSamples, 1)
        self.events = max(events, 1)
        self.incidents = max(incidents, 1)
        self.sessions = max(sessions, 1)
        self.ruleTransitions = max(ruleTransitions, 1)
    }
}

private struct BoundedSampleSnapshot: Sendable {
    let hostSamples: [HostSample]
    let agentSamples: [AgentSample]
}

private struct BoundedSessionSnapshot: Sendable {
    let records: [SessionPersistenceRecord]
}

private struct BoundedTelegramSnapshot: Sendable {
    let state: TelegramPersistentState?
    let securityEvents: [TelegramSecurityEvent]
    let mergesWithExistingState: Bool
}

private struct BoundedStopAuditSnapshot: Sendable {
    let records: [StopAuditRecord]
}

private struct BoundedRuleTransitionSnapshot: Sendable {
    let transitions: [RuleTransition]
}

actor BoundedMemoryPersistence {
    private let capacities: BoundedMemoryCapacities

    private var hostSamples: [HostSample] = []
    private var agentSamples: [AgentSample] = []
    private var events: [ImportantEvent] = []
    private var incidents: [String: Incident] = [:]
    private var incidentOrder: [String] = []
    private var sessions: [String: SessionPersistenceRecord] = [:]
    private var sessionOrder: [String] = []
    private var telegramState: TelegramPersistentState?
    private var telegramStateIsBasedOnPersistent = false
    private var telegramSecurityEvents: [String: TelegramSecurityEvent] = [:]
    /// One address per phone, the same shape the database holds. Bounded by
    /// the number of phones, so no capacity applies.
    private var adbAddresses: [String: RememberedAdbAddress] = [:]
    /// One row per iOS device, the same shape the database holds, and bounded
    /// the same way: by the number of phones the owner has.
    private var iosNames: [String: RememberedIosDevice] = [:]
    /// One lease per phone, the same shape the database holds, bounded by the
    /// number of phones.
    private var deviceLeaseRows: [String: DeviceLease] = [:]
    /// The lease journal, newest first, pruned as the table is: by phone and
    /// by age, so no capacity applies.
    private var deviceLeaseJournalRows: [DeviceLeaseJournalRecord] = []
    private var telegramSecurityEventOrder: [String] = []
    private var stopAudits: [String: StopAuditRecord] = [:]
    private var stopAuditOrder: [String] = []
    private var ruleTransitions: [RuleTransition] = []

    init(capacities: BoundedMemoryCapacities = BoundedMemoryCapacities()) {
        self.capacities = capacities
    }

    func insert(host sample: HostSample) {
        hostSamples.append(sample)
        trim(&hostSamples, to: capacities.hostSamples)
    }

    func insert(agent sample: AgentSample) {
        agentSamples.append(sample)
        trim(&agentSamples, to: capacities.agentSamples)
    }

    func upsert(session: SessionPersistenceRecord) {
        if sessions[session.id] == nil {
            sessionOrder.append(session.id)
        }
        sessions[session.id] = sessions[session.id]?.merging(session) ?? session
        while sessionOrder.count > capacities.sessions {
            sessions.removeValue(forKey: sessionOrder.removeFirst())
        }
    }

    func append(event: ImportantEvent) {
        events.append(event)
        trim(&events, to: capacities.events)
    }

    func upsert(incident: Incident) {
        if incidents[incident.id] == nil {
            incidentOrder.append(incident.id)
        }
        incidents[incident.id] = incident
        while incidentOrder.count > capacities.incidents {
            incidents.removeValue(forKey: incidentOrder.removeFirst())
        }
    }

    func commit(incident: Incident, transition: RuleTransition) throws {
        if ruleTransitions.contains(where: { $0.stableID == transition.stableID }) {
            upsert(incident: incident)
            return
        }
        if transition.kind == .updated,
           let matching = ruleTransitions.lastIndex(where: {
               $0.kind == .updated && $0.incidentID == transition.incidentID
           }) {
            ruleTransitions[matching] = transition
            upsert(incident: incident)
            return
        }
        if ruleTransitions.count >= capacities.ruleTransitions {
            if let routine = ruleTransitions.firstIndex(where: { $0.kind == .updated }) {
                ruleTransitions.remove(at: routine)
            } else if transition.kind == .updated {
                return
            } else {
                throw RuleTransitionPersistenceError.importantCapacityReached
            }
        }
        ruleTransitions.append(transition)
        upsert(incident: incident)
    }

    func loadRuleTransitions(limit: Int) -> [RuleTransition] {
        Array(ruleTransitions.prefix(min(max(limit, 1), 256)))
    }

    func acknowledgeRuleTransition(stableID: String) {
        ruleTransitions.removeAll { $0.stableID == stableID }
    }

    func query(from: Date, to: Date) -> HistoryPage {
        HistoryPage(
            hostSamples: hostSamples.filter { $0.capturedAt >= from && $0.capturedAt <= to },
            agentSamples: agentSamples.filter { $0.capturedAt >= from && $0.capturedAt <= to },
            incidents: incidentOrder.compactMap { incidents[$0] }.filter {
                $0.openedAt >= from && $0.openedAt <= to
            }
        )
    }

    /// The same buckets the durable store builds, over the samples this mode
    /// still holds. It keeps twelve minutes of them, so a day-wide question
    /// answers with twelve minutes rather than with nothing — and the gap says
    /// the rest was not recorded.
    func hostSeries(
        from: Date,
        to: Date,
        bucketSeconds: Int
    ) -> [HostSeriesBucket] {
        HostSeriesBuilder.buckets(
            from: hostSamples.filter { $0.capturedAt >= from && $0.capturedAt <= to },
            bucketSeconds: bucketSeconds
        )
    }

    /// Newest first, out of the incidents this mode still holds.
    func incidents(from: Date, to: Date, limit: Int) -> [Incident] {
        incidentOrder
            .compactMap { incidents[$0] }
            .filter { $0.openedAt >= from && $0.openedAt <= to }
            .sorted { left, right in
                left.openedAt == right.openedAt
                    ? left.id > right.id
                    : left.openedAt > right.openedAt
            }
            .prefix(max(limit, 1))
            .map { $0 }
    }

    func sampleCounts() -> BoundedSampleCounts {
        BoundedSampleCounts(host: hostSamples.count, agent: agentSamples.count)
    }

    func loadTelegramState() -> TelegramPersistentState {
        telegramState ?? TelegramPersistentState()
    }

    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) {
        telegramState = TelegramPersistentState(
            nextOffset: telegramState?.nextOffset ?? 0,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func commitTelegramNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) {
        telegramState = TelegramPersistentState(
            nextOffset: offset,
            outbox: telegramState?.outbox ?? [],
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func mirrorTelegramState(_ state: TelegramPersistentState) {
        telegramState = state
        telegramStateIsBasedOnPersistent = true
    }

    func rememberAdbAddress(_ remembered: RememberedAdbAddress) {
        // One row per place here as well as in the table, and for the same
        // reason: a phone that has started answering with the serial printed on
        // it must not go on keeping the row it had under an IP. See
        // `SQLiteAdbAddressStore.remember`.
        adbAddresses = adbAddresses.filter {
            $0.value.address != remembered.address || $0.key == remembered.serial
        }
        adbAddresses[remembered.serial] = remembered
    }

    func rememberedAdbAddresses() -> [RememberedAdbAddress] {
        adbAddresses.values.sorted { $0.rememberedAt > $1.rememberedAt }
    }

    /// By place, as in the table: a row can stand here under a name that is
    /// itself an address, and the owner presses a place rather than a name.
    func forgetAdbAddress(_ address: String) {
        adbAddresses = adbAddresses.filter { $0.value.address != address }
    }

    func saveDeviceLease(_ lease: DeviceLease) {
        deviceLeaseRows[lease.device] = lease
    }

    func deleteDeviceLease(_ device: String) {
        deviceLeaseRows[device] = nil
    }

    func deviceLeases() -> [DeviceLease] {
        deviceLeaseRows.values.sorted { ($0.takenAt, $0.device) < ($1.takenAt, $1.device) }
    }

    /// The table's order: by moment, and the last written first among records
    /// of one moment.
    func appendDeviceLeaseJournal(_ records: [DeviceLeaseJournalRecord]) {
        var rows = deviceLeaseJournalRows
        for record in records {
            let place = rows.firstIndex { $0.at <= record.at } ?? rows.endIndex
            rows.insert(record, at: place)
        }
        deviceLeaseJournalRows = rows
    }

    func pruneDeviceLeaseJournal(keep: Int, since: Date) {
        deviceLeaseJournalRows = DeviceLeaseJournalRecord.pruned(
            deviceLeaseJournalRows, keep: keep, since: since
        )
    }

    func deviceLeaseJournal() -> [DeviceLeaseJournalRecord] {
        deviceLeaseJournalRows
    }

    func rememberIosDevice(_ remembered: RememberedIosDevice) {
        iosNames[remembered.udid] = remembered
    }

    func rememberedIosDevices() -> [RememberedIosDevice] {
        iosNames.values.sorted { $0.rememberedAt > $1.rememberedAt }
    }

    func forgetIosDevice(_ udid: String) {
        iosNames[udid] = nil
    }

    func recordTelegramSecurityEvent(_ event: TelegramSecurityEvent) {
        if telegramSecurityEvents[event.id] == nil {
            telegramSecurityEventOrder.append(event.id)
        }
        telegramSecurityEvents[event.id] = event
        while telegramSecurityEventOrder.count > capacities.events {
            telegramSecurityEvents.removeValue(forKey: telegramSecurityEventOrder.removeFirst())
        }
    }

    func saveStopAudit(_ record: StopAuditRecord) {
        if let existing = stopAudits[record.resultID],
           existing.state != .intent,
           record.state == .intent {
            return
        }
        if stopAudits[record.resultID] == nil {
            stopAuditOrder.append(record.resultID)
        }
        stopAudits[record.resultID] = record
        while stopAuditOrder.count > StopResult.maximumRecordedEntries {
            stopAudits.removeValue(forKey: stopAuditOrder.removeFirst())
        }
    }

    fileprivate func sampleSnapshot() -> BoundedSampleSnapshot {
        BoundedSampleSnapshot(hostSamples: hostSamples, agentSamples: agentSamples)
    }

    fileprivate func sessionSnapshot() -> BoundedSessionSnapshot {
        BoundedSessionSnapshot(records: sessionOrder.compactMap { sessions[$0] })
    }

    fileprivate func telegramRecoverySnapshot() -> BoundedTelegramSnapshot {
        BoundedTelegramSnapshot(
            state: telegramState,
            securityEvents: telegramSecurityEventOrder.compactMap { telegramSecurityEvents[$0] },
            mergesWithExistingState: telegramState != nil && !telegramStateIsBasedOnPersistent
        )
    }

    fileprivate func stopAuditRecoverySnapshot() -> BoundedStopAuditSnapshot {
        BoundedStopAuditSnapshot(records: stopAuditOrder.compactMap { stopAudits[$0] })
    }

    fileprivate func ruleTransitionSnapshot() -> BoundedRuleTransitionSnapshot {
        BoundedRuleTransitionSnapshot(transitions: ruleTransitions)
    }

    /// Events and incidents written while the database was unavailable used to stay
    /// in memory for good: the promotion replayed five of the eight write domains.
    fileprivate func eventSnapshot() -> [ImportantEvent] { events }

    fileprivate func incidentSnapshot() -> [Incident] {
        incidentOrder.compactMap { incidents[$0] }
    }

    fileprivate func remove(_ snapshot: BoundedSampleSnapshot) {
        if hostSamples.starts(with: snapshot.hostSamples) {
            hostSamples.removeFirst(snapshot.hostSamples.count)
        }
        if agentSamples.starts(with: snapshot.agentSamples) {
            agentSamples.removeFirst(snapshot.agentSamples.count)
        }
    }

    fileprivate func remove(_ snapshot: BoundedSessionSnapshot) {
        for record in snapshot.records where sessions[record.id] == record {
            sessions.removeValue(forKey: record.id)
            sessionOrder.removeAll { $0 == record.id }
        }
    }

    fileprivate func remove(_ snapshot: BoundedStopAuditSnapshot) {
        for record in snapshot.records where stopAudits[record.resultID] == record {
            stopAudits.removeValue(forKey: record.resultID)
            stopAuditOrder.removeAll { $0 == record.resultID }
        }
    }

    fileprivate func remove(_ snapshot: BoundedRuleTransitionSnapshot) {
        let stableIDs = Set(snapshot.transitions.map(\.stableID))
        ruleTransitions.removeAll { stableIDs.contains($0.stableID) }
    }

    fileprivate func restore(_ snapshot: BoundedStopAuditSnapshot) {
        for record in snapshot.records where stopAudits[record.resultID] == nil {
            stopAuditOrder.insert(record.resultID, at: 0)
            stopAudits[record.resultID] = record
        }
        while stopAuditOrder.count > StopResult.maximumRecordedEntries {
            stopAudits.removeValue(forKey: stopAuditOrder.removeFirst())
        }
    }

    fileprivate func restore(_ snapshot: BoundedRuleTransitionSnapshot) {
        let currentIDs = Set(ruleTransitions.map(\.stableID))
        let missing = snapshot.transitions.filter { !currentIDs.contains($0.stableID) }
        ruleTransitions.insert(contentsOf: missing, at: 0)
        while ruleTransitions.count > capacities.ruleTransitions,
              let routine = ruleTransitions.firstIndex(where: { $0.kind == .updated }) {
            ruleTransitions.remove(at: routine)
        }
    }

    fileprivate func restore(_ snapshot: BoundedSampleSnapshot) {
        hostSamples.insert(contentsOf: snapshot.hostSamples, at: 0)
        agentSamples.insert(contentsOf: snapshot.agentSamples, at: 0)
        trim(&hostSamples, to: capacities.hostSamples)
        trim(&agentSamples, to: capacities.agentSamples)
    }

    fileprivate func restore(_ snapshot: BoundedSessionSnapshot) {
        let missing = snapshot.records.filter { sessions[$0.id] == nil }
        for record in missing {
            sessions[record.id] = record
        }
        sessionOrder.insert(contentsOf: missing.map(\.id), at: 0)
        while sessionOrder.count > capacities.sessions {
            sessions.removeValue(forKey: sessionOrder.removeFirst())
        }
    }

    private func trim<Element>(_ values: inout [Element], to capacity: Int) {
        let overflow = values.count - capacity
        if overflow > 0 {
            values.removeFirst(overflow)
        }
    }
}

enum PersistenceBackendKind: Equatable, Sendable {
    case persistent
    case boundedMemory
}

actor PersistenceMode {
    private enum Backend: Sendable {
        case persistent(any PersistentPersistenceBackend)
        case boundedMemory
        case installing(id: UInt64, task: Task<Bool, Never>)
    }

    private let memory: BoundedMemoryPersistence
    private let generation: UInt64
    private let clock: @Sendable () -> Date
    private var backend: Backend = .boundedMemory
    private var isValid = true
    private var nextInstallID: UInt64 = 0
    private var retryNotBefore: Date?
    private var cleanupTask: Task<Void, Never>?
    private var isFailoverPreparing = false
    private var telegramPersistenceGeneration: UInt64 = 0

    /// Every write through this facade has the same shape: try the persistent store,
    /// and if the failure means storage is gone, fall over to memory. What "fall over"
    /// means is not the same for every operation, so it is stated at the call site
    /// rather than repeated eighteen times where the differences read as identical.
    private func writingThrough(
        persistent: (any PersistentPersistenceBackend) async throws -> Void,
        orIntoMemory fallback: () async -> Void,
        mirrorOnFailover: Bool = true,
        retryingAfterInstall retry: () async throws -> Void
    ) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await persistent(store)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                if mirrorOnFailover { await fallback() }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await fallback()
        case let .installing(_, task):
            _ = await task.value
            try await retry()
        }
    }

    init(
        generation: UInt64,
        clock: @escaping @Sendable () -> Date,
        capacities: BoundedMemoryCapacities = BoundedMemoryCapacities()
    ) {
        self.generation = generation
        self.clock = clock
        self.memory = BoundedMemoryPersistence(capacities: capacities)
    }

    func backendKind() -> PersistenceBackendKind {
        switch backend {
        case .persistent: .persistent
        case .boundedMemory, .installing: .boundedMemory
        }
    }

    func insert(host sample: HostSample) async throws {
        try await writingThrough(
            persistent: { try await $0.insert(host: sample) },
            orIntoMemory: { await self.memory.insert(host: sample) },
            retryingAfterInstall: { try await self.insert(host: sample) }
        )
    }

    func insert(agent sample: AgentSample) async throws {
        try await writingThrough(
            persistent: { try await $0.insert(agent: sample) },
            orIntoMemory: { await self.memory.insert(agent: sample) },
            retryingAfterInstall: { try await self.insert(agent: sample) }
        )
    }

    func upsert(session: SessionPersistenceRecord) async throws {
        try await writingThrough(
            persistent: { try await $0.upsert(session: session) },
            orIntoMemory: { await self.memory.upsert(session: session) },
            retryingAfterInstall: { try await self.upsert(session: session) }
        )
    }

    func append(event: ImportantEvent) async throws {
        try await writingThrough(
            persistent: { try await $0.append(event: event) },
            orIntoMemory: { await self.memory.append(event: event) },
            retryingAfterInstall: { try await self.append(event: event) }
        )
    }

    func upsert(incident: Incident) async throws {
        try await writingThrough(
            persistent: { try await $0.upsert(incident: incident) },
            orIntoMemory: { await self.memory.upsert(incident: incident) },
            retryingAfterInstall: { try await self.upsert(incident: incident) }
        )
    }

    func commit(incident: Incident, transition: RuleTransition) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.commit(incident: incident, transition: transition)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                // Clearing the preparing flag must not depend on the in-memory write
                // succeeding: a rejected write would otherwise leave the flag raised
                // and forbid every later attempt to reopen the database.
                defer { startCleanupIfNeeded(disposition, store: store) }
                try await memory.commit(incident: incident, transition: transition)
            }
        case .boundedMemory:
            try await memory.commit(incident: incident, transition: transition)
        case let .installing(_, task):
            _ = await task.value
            try await commit(incident: incident, transition: transition)
        }
    }

    func loadRuleTransitions(limit: Int = 64) async throws -> [RuleTransition] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.loadRuleTransitions(limit: limit)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.loadRuleTransitions(limit: limit)
            }
        case .boundedMemory:
            return await memory.loadRuleTransitions(limit: limit)
        case let .installing(_, task):
            _ = await task.value
            return try await loadRuleTransitions(limit: limit)
        }
    }

    /// One of four failover behaviours in this facade, and the only place it is now
    /// stated instead of being hidden among identical-looking blocks: a failover
    /// mid-acknowledge drops the acknowledgement rather than mirroring it, because
    /// the row it names lives in the database that just went away. The transition is
    /// re-delivered after recovery, which is the safe direction for an outbox that
    /// promises at least once.
    func acknowledgeRuleTransition(stableID: String) async throws {
        try await writingThrough(
            persistent: { try await $0.acknowledgeRuleTransition(stableID: stableID) },
            orIntoMemory: { await self.memory.acknowledgeRuleTransition(stableID: stableID) },
            mirrorOnFailover: false,
            retryingAfterInstall: { try await self.acknowledgeRuleTransition(stableID: stableID) }
        )
    }

    func runRetention(now: Date, batchSize: Int = 500) async throws -> RetentionResult {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.runRetention(now: now, batchSize: batchSize)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return Self.emptyRetentionResult
            }
        case .boundedMemory:
            return Self.emptyRetentionResult
        case let .installing(_, task):
            _ = await task.value
            return try await runRetention(now: now, batchSize: batchSize)
        }
    }

    func hostSeries(from: Date, to: Date, bucketSeconds: Int) async throws -> [HostSeriesBucket] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.hostSeries(from: from, to: to, bucketSeconds: bucketSeconds)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.hostSeries(from: from, to: to, bucketSeconds: bucketSeconds)
            }
        case .boundedMemory:
            return await memory.hostSeries(from: from, to: to, bucketSeconds: bucketSeconds)
        case let .installing(_, task):
            _ = await task.value
            return try await hostSeries(from: from, to: to, bucketSeconds: bucketSeconds)
        }
    }

    func incidents(from: Date, to: Date, limit: Int) async throws -> [Incident] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.incidents(from: from, to: to, limit: limit)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.incidents(from: from, to: to, limit: limit)
            }
        case .boundedMemory:
            return await memory.incidents(from: from, to: to, limit: limit)
        case let .installing(_, task):
            _ = await task.value
            return try await incidents(from: from, to: to, limit: limit)
        }
    }

    func query(from: Date, to: Date) async throws -> HistoryPage {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.query(from: from, to: to)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.query(from: from, to: to)
            }
        case .boundedMemory:
            return await memory.query(from: from, to: to)
        case let .installing(_, task):
            _ = await task.value
            return try await query(from: from, to: to)
        }
    }

    func loadTelegramState() async throws -> TelegramPersistentState {
        switch backend {
        case let .persistent(store):
            do {
                let state = try await store.loadTelegramState()
                await memory.mirrorTelegramState(state)
                return state
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                let state = await memory.loadTelegramState()
                startCleanupIfNeeded(disposition, store: store)
                return state
            }
        case .boundedMemory:
            return await memory.loadTelegramState()
        case let .installing(_, task):
            _ = await task.value
            return try await loadTelegramState()
        }
    }

    func loadTelegramSnapshot() async throws -> TelegramPersistenceSnapshot {
        while true {
            let expectedGeneration = telegramPersistenceGeneration
            let state = try await loadTelegramState()
            guard expectedGeneration == telegramPersistenceGeneration else { continue }
            return TelegramPersistenceSnapshot(
                state: state,
                generation: expectedGeneration
            )
        }
    }

    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws {
        guard SQLiteTelegramStateStore.isValid(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        ) else { throw TelegramPersistenceError.invalidState }
        switch backend {
        case let .persistent(store):
            do {
                try await store.replaceTelegramDeliveryState(
                    outbox: outbox,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                await memory.replaceTelegramDeliveryState(
                    outbox: outbox,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.replaceTelegramDeliveryState(
                    outbox: outbox,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.replaceTelegramDeliveryState(
                outbox: outbox,
                deliveredUpdateIDs: deliveredUpdateIDs
            )
        case let .installing(_, task):
            _ = await task.value
            try await replaceTelegramDeliveryState(
                outbox: outbox,
                deliveredUpdateIDs: deliveredUpdateIDs
            )
        }
    }

    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool {
        guard SQLiteTelegramStateStore.isValid(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        ) else { throw TelegramPersistenceError.invalidState }
        guard expectedGeneration == telegramPersistenceGeneration else { return false }
        switch backend {
        case let .persistent(store):
            do {
                try await store.replaceTelegramDeliveryState(
                    outbox: outbox,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                guard expectedGeneration == telegramPersistenceGeneration else { return false }
                await memory.replaceTelegramDeliveryState(
                    outbox: outbox,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                return expectedGeneration == telegramPersistenceGeneration
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.replaceTelegramDeliveryState(
                    outbox: outbox,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                startCleanupIfNeeded(disposition, store: store)
                return false
            }
        case .boundedMemory:
            await memory.replaceTelegramDeliveryState(
                outbox: outbox,
                deliveredUpdateIDs: deliveredUpdateIDs
            )
            return expectedGeneration == telegramPersistenceGeneration
        case .installing:
            return false
        }
    }

    func commitTelegramNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64]
    ) async throws {
        guard offset >= 0,
              SQLiteTelegramStateStore.isValid(deliveredUpdateIDs: deliveredUpdateIDs) else {
            throw TelegramPersistenceError.invalidState
        }
        switch backend {
        case let .persistent(store):
            do {
                try await store.commitTelegramNextOffset(
                    offset,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                await memory.commitTelegramNextOffset(
                    offset,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.commitTelegramNextOffset(
                    offset,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.commitTelegramNextOffset(
                offset,
                deliveredUpdateIDs: deliveredUpdateIDs
            )
        case let .installing(_, task):
            _ = await task.value
            try await commitTelegramNextOffset(
                offset,
                deliveredUpdateIDs: deliveredUpdateIDs
            )
        }
    }

    func commitTelegramNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool {
        guard offset >= 0,
              SQLiteTelegramStateStore.isValid(deliveredUpdateIDs: deliveredUpdateIDs) else {
            throw TelegramPersistenceError.invalidState
        }
        guard expectedGeneration == telegramPersistenceGeneration else { return false }
        switch backend {
        case let .persistent(store):
            do {
                try await store.commitTelegramNextOffset(
                    offset,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                guard expectedGeneration == telegramPersistenceGeneration else { return false }
                await memory.commitTelegramNextOffset(
                    offset,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                return expectedGeneration == telegramPersistenceGeneration
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.commitTelegramNextOffset(
                    offset,
                    deliveredUpdateIDs: deliveredUpdateIDs
                )
                startCleanupIfNeeded(disposition, store: store)
                return false
            }
        case .boundedMemory:
            await memory.commitTelegramNextOffset(
                offset,
                deliveredUpdateIDs: deliveredUpdateIDs
            )
            return expectedGeneration == telegramPersistenceGeneration
        case .installing:
            return false
        }
    }

    /// An address learnt while the database is unavailable lives in memory
    /// until the mode promotes itself back, and promises nothing more: the
    /// phone is still listening either way, and a forgotten address costs one
    /// cable rather than a wrong connection.
    func rememberAdbAddress(_ remembered: RememberedAdbAddress) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.rememberAdbAddress(remembered)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.rememberAdbAddress(remembered)
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.rememberAdbAddress(remembered)
        case let .installing(_, task):
            _ = await task.value
            try await rememberAdbAddress(remembered)
        }
    }

    /// Forgotten in both places while a failover is under way: the memory is
    /// what answers the panel until the database comes back, and a row the
    /// owner has taken out must not return with it.
    func forgetAdbAddress(_ address: String) async throws {
        await memory.forgetAdbAddress(address)
        switch backend {
        case let .persistent(store):
            do {
                try await store.forgetAdbAddress(address)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await forgetAdbAddress(address)
        }
    }

    /// A name learnt while the database is unavailable lives in memory until
    /// the mode promotes itself back. What it costs to lose is one question
    /// down the next cable.
    func rememberIosDevice(_ remembered: RememberedIosDevice) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.rememberIosDevice(remembered)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.rememberIosDevice(remembered)
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.rememberIosDevice(remembered)
        case let .installing(_, task):
            _ = await task.value
            try await rememberIosDevice(remembered)
        }
    }

    func rememberedIosDevices() async throws -> [RememberedIosDevice] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.rememberedIosDevices()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.rememberedIosDevices()
            }
        case .boundedMemory:
            return await memory.rememberedIosDevices()
        case let .installing(_, task):
            _ = await task.value
            return try await rememberedIosDevices()
        }
    }

    /// Forgotten in both places, for the reason `forgetAdbAddress` gives: a name
    /// learnt during a failover lives in memory, and a phone the owner has taken
    /// out must not come back with it when the database does.
    func forgetIosDevice(_ udid: String) async throws {
        await memory.forgetIosDevice(udid)
        switch backend {
        case let .persistent(store):
            do {
                try await store.forgetIosDevice(udid)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await forgetIosDevice(udid)
        }
    }

    /// The claims on file, or none while the database is unavailable: memory
    /// keeps no copy of them, because the copy that matters is the helper's own,
    /// and a restart during a failover forgets both either way.
    func processMembership() async throws -> [MembershipClaim] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.processMembership()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return []
            }
        case .boundedMemory:
            return []
        case let .installing(_, task):
            _ = await task.value
            return try await processMembership()
        }
    }

    /// Written to the database or nowhere, for the reason `processMembership`
    /// gives. A write lost to a failover leaves rows of processes that ended,
    /// which match nothing alive and are dropped at the next start.
    func applyProcessMembership(_ changes: MembershipChanges) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.applyProcessMembership(changes)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await applyProcessMembership(changes)
        }
    }

    /// The conversations on file, or none while the database is unavailable,
    /// for the reason `processMembership` gives.
    func claudeRowConversations() async throws -> [String: String] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.claudeRowConversations()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return [:]
            }
        case .boundedMemory:
            return [:]
        case let .installing(_, task):
            _ = await task.value
            return try await claudeRowConversations()
        }
    }

    /// Written to the database or nowhere. A write lost to a failover leaves
    /// rows a start reads back: each moves nothing unless its process still
    /// runs under another conversation, which is a move.
    func applyClaudeRowConversations(_ changes: ClaudeRowConversationChanges) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.applyClaudeRowConversations(changes)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await applyClaudeRowConversations(changes)
        }
    }

    /// The threads of the windows on file, or none while the database is
    /// unavailable, for the reason `processMembership` gives.
    func codexWindowThreads() async throws -> [ProcessIdentity: String] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.codexWindowThreads()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return [:]
            }
        case .boundedMemory:
            return [:]
        case let .installing(_, task):
            _ = await task.value
            return try await codexWindowThreads()
        }
    }

    /// Written to the database or nowhere. A write lost to a failover leaves
    /// rows a start reads back: each moves nothing unless its window still
    /// runs and shows another thread alone, which is a move.
    func applyCodexWindowThreads(_ changes: CodexWindowThreadChanges) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.applyCodexWindowThreads(changes)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await applyCodexWindowThreads(changes)
        }
    }

    /// The limits of the logins on file, or none while the database is
    /// unavailable, for the reason `processMembership` gives.
    func rateLimits() async throws -> [LoginRateLimits] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.rateLimits()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return []
            }
        case .boundedMemory:
            return []
        case let .installing(_, task):
            _ = await task.value
            return try await rateLimits()
        }
    }

    /// Written to the database or nowhere. A write lost to a failover leaves
    /// the numbers before on file, which a start reads back until the next
    /// change of that login's numbers is written over them.
    func saveRateLimits(_ entry: LoginRateLimits) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.saveRateLimits(entry)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await saveRateLimits(entry)
        }
    }

    /// The projects of the trackers on file, or none while the database is
    /// unavailable, for the reason `processMembership` gives.
    func trackerProjects() async throws -> Set<String> {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.trackerProjects()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return []
            }
        case .boundedMemory:
            return []
        case let .installing(_, task):
            _ = await task.value
            return try await trackerProjects()
        }
    }

    /// Written to the database or nowhere: true when the database has them.
    /// The caller keeps what did not reach it and writes it again once the
    /// database is back (`writeTrackerProjects`): a project lost to a
    /// failover was gone from the list after the database came back, and a
    /// `/clear` after the next restart did not hand on in it (the third
    /// review of task 182, finding 4). The helper holds the whole list, so
    /// memory here keeps no copy of it.
    func applyTrackerProjects(_ changes: TrackerProjectChanges) async throws -> Bool {
        switch backend {
        case let .persistent(store):
            do {
                try await store.applyTrackerProjects(changes)
                return true
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return false
            }
        case .boundedMemory:
            return false
        case let .installing(_, task):
            _ = await task.value
            return try await applyTrackerProjects(changes)
        }
    }

    /// A lease taken while the database is unavailable lives in memory until
    /// the mode promotes itself back; the helper's restart forgets it either
    /// way, and a forgotten lease frees a phone rather than locking one.
    func saveDeviceLease(_ lease: DeviceLease) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.saveDeviceLease(lease)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.saveDeviceLease(lease)
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.saveDeviceLease(lease)
        case let .installing(_, task):
            _ = await task.value
            try await saveDeviceLease(lease)
        }
    }

    func deviceLeases() async throws -> [DeviceLease] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.deviceLeases()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.deviceLeases()
            }
        case .boundedMemory:
            return await memory.deviceLeases()
        case let .installing(_, task):
            _ = await task.value
            return try await deviceLeases()
        }
    }

    /// Dropped in both places, for the reason `forgetAdbAddress` gives.
    func deleteDeviceLease(device: String) async throws {
        await memory.deleteDeviceLease(device)
        switch backend {
        case let .persistent(store):
            do {
                try await store.deleteDeviceLease(device: device)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await deleteDeviceLease(device: device)
        }
    }

    /// A record written while the database is unavailable lives in memory, as
    /// a lease does: the journal is a week of hints, and losing a failover's
    /// worth of them to a restart costs less than replaying them.
    func appendDeviceLeaseJournal(_ records: [DeviceLeaseJournalRecord]) async throws {
        switch backend {
        case let .persistent(store):
            do {
                try await store.appendDeviceLeaseJournal(records)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.appendDeviceLeaseJournal(records)
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.appendDeviceLeaseJournal(records)
        case let .installing(_, task):
            _ = await task.value
            try await appendDeviceLeaseJournal(records)
        }
    }

    /// Pruned in both places, so memory left from a failover ages out too.
    func pruneDeviceLeaseJournal(keep: Int, since: Date) async throws {
        await memory.pruneDeviceLeaseJournal(keep: keep, since: since)
        switch backend {
        case let .persistent(store):
            do {
                try await store.pruneDeviceLeaseJournal(keep: keep, since: since)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            return
        case let .installing(_, task):
            _ = await task.value
            try await pruneDeviceLeaseJournal(keep: keep, since: since)
        }
    }

    func deviceLeaseJournal() async throws -> [DeviceLeaseJournalRecord] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.deviceLeaseJournal()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.deviceLeaseJournal()
            }
        case .boundedMemory:
            return await memory.deviceLeaseJournal()
        case let .installing(_, task):
            _ = await task.value
            return try await deviceLeaseJournal()
        }
    }

    func rememberedAdbAddresses() async throws -> [RememberedAdbAddress] {
        switch backend {
        case let .persistent(store):
            do {
                return try await store.rememberedAdbAddresses()
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                startCleanupIfNeeded(disposition, store: store)
                return await memory.rememberedAdbAddresses()
            }
        case .boundedMemory:
            return await memory.rememberedAdbAddresses()
        case let .installing(_, task):
            _ = await task.value
            return try await rememberedAdbAddresses()
        }
    }

    func recordTelegramSecurityEvent(_ event: TelegramSecurityEvent) async throws {
        guard SQLiteTelegramSecurityEventStore.isValid(event) else {
            throw TelegramPersistenceError.invalidState
        }
        switch backend {
        case let .persistent(store):
            do {
                try await store.recordTelegramSecurityEvent(event)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.recordTelegramSecurityEvent(event)
                startCleanupIfNeeded(disposition, store: store)
            }
        case .boundedMemory:
            await memory.recordTelegramSecurityEvent(event)
        case let .installing(_, task):
            _ = await task.value
            try await recordTelegramSecurityEvent(event)
        }
    }

    func insertStopAuditIntent(_ record: StopAuditRecord) async throws {
        guard record.state == .intent, SQLiteStopAuditStore.isValid(record) else {
            throw StopAuditPersistenceError.invalidRecord
        }
        switch backend {
        case let .persistent(store):
            do {
                try await store.insertStopAuditIntent(record)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.saveStopAudit(record)
                startCleanupIfNeeded(disposition, store: store)
                throw StopAuditPersistenceError.notDurable
            }
        case .boundedMemory:
            await memory.saveStopAudit(record)
            throw StopAuditPersistenceError.notDurable
        case let .installing(_, task):
            _ = await task.value
            try await insertStopAuditIntent(record)
        }
    }

    func finalizeStopAudit(_ record: StopAuditRecord) async throws {
        guard record.state != .intent, SQLiteStopAuditStore.isValid(record) else {
            throw StopAuditPersistenceError.invalidRecord
        }
        switch backend {
        case let .persistent(store):
            do {
                try await store.finalizeStopAudit(record)
            } catch {
                let disposition = beginFailoverIfUnavailable(error, from: store)
                guard disposition != .none else { throw error }
                await memory.saveStopAudit(record)
                startCleanupIfNeeded(disposition, store: store)
                throw StopAuditPersistenceError.notDurable
            }
        case .boundedMemory:
            await memory.saveStopAudit(record)
            throw StopAuditPersistenceError.notDurable
        case let .installing(_, task):
            _ = await task.value
            try await finalizeStopAudit(record)
        }
    }

    func sampleCounts() async -> BoundedSampleCounts {
        await memory.sampleCounts()
    }

    func deferRetry(until date: Date) {
        retryNotBefore = date
    }

    func retryAllowed(at date: Date) -> Bool {
        guard isValid, !isFailoverPreparing else { return false }
        guard let retryNotBefore else { return true }
        return date >= retryNotBefore
    }

    func waitForCleanup() async {
        guard let cleanupTask else { return }
        await cleanupTask.value
    }

    func persistentBackendForTesting() -> (any PersistentPersistenceBackend)? {
        guard case let .persistent(store) = backend else { return nil }
        return store
    }

    func installInFlightForTesting() -> Bool {
        if case .installing = backend { return true }
        return false
    }

    func install(
        _ store: any PersistentPersistenceBackend,
        generation expectedGeneration: UInt64
    ) async -> Bool {
        guard isValid, generation == expectedGeneration else {
            await store.close()
            return false
        }
        if case let .installing(_, task) = backend {
            _ = await task.value
            await store.close()
            return false
        }
        guard case .boundedMemory = backend else {
            await store.close()
            return false
        }
        nextInstallID &+= 1
        let installID = nextInstallID
        let task = Task {
            await self.performInstall(
                store,
                generation: expectedGeneration,
                installID: installID
            )
        }
        backend = .installing(id: installID, task: task)
        return await task.value
    }

    func invalidate() async {
        isValid = false
        switch backend {
        case let .persistent(store):
            backend = .boundedMemory
            await store.close()
        case .installing:
            return
        case .boundedMemory:
            return
        }
    }

    func shutdown() async {
        await invalidate()
    }

    private static var emptyRetentionResult: RetentionResult {
        RetentionResult(
            hostSamplesDeleted: 0,
            agentSamplesDeleted: 0,
            eventsDeleted: 0,
            sessionsDeleted: 0,
            incidentsDeleted: 0
        )
    }

    private func performInstall(
        _ store: any PersistentPersistenceBackend,
        generation expectedGeneration: UInt64,
        installID: UInt64
    ) async -> Bool {
        let snapshot = await memory.sampleSnapshot()
        let sessionSnapshot = await memory.sessionSnapshot()
        let telegramSnapshot = await memory.telegramRecoverySnapshot()
        let stopAuditSnapshot = await memory.stopAuditRecoverySnapshot()
        let transitionSnapshot = await memory.ruleTransitionSnapshot()
        let eventSnapshot = await memory.eventSnapshot()
        let incidentSnapshot = await memory.incidentSnapshot()
        guard isCurrentInstall(installID, generation: expectedGeneration) else {
            finishRejectedInstall(installID)
            await store.close()
            return false
        }
        let installedTelegramState: TelegramPersistentState
        do {
            let replayState: TelegramPersistentState?
            if telegramSnapshot.mergesWithExistingState,
               let boundedState = telegramSnapshot.state {
                let existingState = try await store.loadTelegramState()
                replayState = try Self.mergeTelegramState(
                    existing: existingState,
                    bounded: boundedState
                )
            } else {
                replayState = telegramSnapshot.state
            }
            try await store.replayTelegram(
                state: replayState,
                securityEvents: telegramSnapshot.securityEvents
            )
            try await store.replayStopAudits(stopAuditSnapshot.records)
            try await store.replay(sessions: sessionSnapshot.records)
            try await store.replayRuleTransitions(transitionSnapshot.transitions)
            try await store.replay(events: eventSnapshot)
            try await store.replay(incidents: incidentSnapshot)
            if let replayState {
                installedTelegramState = replayState
            } else {
                installedTelegramState = try await store.loadTelegramState()
            }
            try await store.replay(
                hostSamples: snapshot.hostSamples,
                agentSamples: snapshot.agentSamples
            )
        } catch {
            if isCurrentInstall(installID, generation: expectedGeneration) {
                backend = .boundedMemory
                if DatabaseRecovery.isStorageUnavailable(error) {
                    retryNotBefore = clock().addingTimeInterval(60)
                }
                cleanupTask = Task {
                    await store.close()
                }
            } else {
                finishRejectedInstall(installID)
                await store.close()
            }
            return false
        }
        guard isCurrentInstall(installID, generation: expectedGeneration) else {
            finishRejectedInstall(installID)
            await store.close()
            return false
        }
        await memory.mirrorTelegramState(installedTelegramState)
        guard isCurrentInstall(installID, generation: expectedGeneration) else {
            finishRejectedInstall(installID)
            await store.close()
            return false
        }
        await memory.remove(snapshot)
        await memory.remove(sessionSnapshot)
        await memory.remove(stopAuditSnapshot)
        await memory.remove(transitionSnapshot)
        guard isCurrentInstall(installID, generation: expectedGeneration) else {
            await memory.restore(snapshot)
            await memory.restore(sessionSnapshot)
            await memory.restore(stopAuditSnapshot)
            await memory.restore(transitionSnapshot)
            finishRejectedInstall(installID)
            await store.close()
            return false
        }
        backend = .persistent(store)
        telegramPersistenceGeneration &+= 1
        retryNotBefore = nil
        cleanupTask = nil
        return true
    }

    static func mergeTelegramState(
        existing: TelegramPersistentState,
        bounded: TelegramPersistentState
    ) throws -> TelegramPersistentState {
        guard existing.version == 1,
              bounded.version == 1,
              existing.nextOffset >= 0,
              bounded.nextOffset >= 0,
              SQLiteTelegramStateStore.isValid(
                  outbox: existing.outbox,
                  deliveredUpdateIDs: existing.deliveredUpdateIDs
              ),
              SQLiteTelegramStateStore.isValid(
                  outbox: bounded.outbox,
                  deliveredUpdateIDs: bounded.deliveredUpdateIDs
              ) else {
            throw TelegramPersistenceError.invalidState
        }
        let nextOffset = max(existing.nextOffset, bounded.nextOffset)
        let allDeliveredUpdateIDs = Set(existing.deliveredUpdateIDs)
            .union(bounded.deliveredUpdateIDs)
        // Each side was valid on its own, so the union can exceed the bound. The
        // outbox is compacted below; the acknowledgements need the same bound, and
        // the newest ones are the ones that still prevent reprocessing.
        let deliveredUpdateIDs = Array(
            allDeliveredUpdateIDs
                .filter { $0 >= nextOffset }
                .sorted()
                .suffix(TelegramDeliveryQueue.deliveredUpdateCapacity)
        )
        var stableIDs: Set<String> = []
        var outbox = (existing.outbox + bounded.outbox).filter { item in
            guard stableIDs.insert(item.stableID).inserted else { return false }
            if let sourceUpdateID = item.sourceUpdateID,
               allDeliveredUpdateIDs.contains(sourceUpdateID) {
                return false
            }
            return true
        }
        TelegramDeliveryQueue.compactToCapacity(&outbox)
        guard SQLiteTelegramStateStore.isValid(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        ) else {
            throw TelegramPersistenceError.invalidState
        }
        return TelegramPersistentState(
            nextOffset: nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    private func isCurrentInstall(_ installID: UInt64, generation expectedGeneration: UInt64) -> Bool {
        guard isValid, generation == expectedGeneration,
              case let .installing(id, _) = backend else { return false }
        return id == installID
    }

    private func finishRejectedInstall(_ installID: UInt64) {
        guard case let .installing(id, _) = backend, id == installID else { return }
        backend = .boundedMemory
    }

    private enum FailoverDisposition: Equatable {
        case none
        case retain
        case retainAndClose
    }

    private func beginFailoverIfUnavailable(
        _ error: Error,
        from failedStore: any PersistentPersistenceBackend
    ) -> FailoverDisposition {
        guard DatabaseRecovery.isStorageUnavailable(error) else { return .none }
        if case let .persistent(currentStore) = backend {
            guard Self.sameBackend(currentStore, failedStore) else { return .retain }
            retryNotBefore = clock().addingTimeInterval(60)
            isFailoverPreparing = true
            backend = .boundedMemory
            telegramPersistenceGeneration &+= 1
            return .retainAndClose
        }
        return retryNotBefore == nil ? .none : .retain
    }

    private func startCleanupIfNeeded(
        _ disposition: FailoverDisposition,
        store: any PersistentPersistenceBackend
    ) {
        guard disposition == .retainAndClose else { return }
        cleanupTask = Task {
            await store.close()
        }
        isFailoverPreparing = false
    }

    private static func sameBackend(
        _ lhs: any PersistentPersistenceBackend,
        _ rhs: any PersistentPersistenceBackend
    ) -> Bool {
        (lhs as AnyObject) === (rhs as AnyObject)
    }
}

// Persistence already depends on these modules for the types it stores, so the
// conformances belong here: declaring them from the protocol side pointed a second
// edge back and closed a dependency cycle.