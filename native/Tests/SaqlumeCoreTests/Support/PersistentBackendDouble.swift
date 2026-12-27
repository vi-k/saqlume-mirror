import Foundation
@testable import SaqlumeCore

// The stand-in for a database, shared by the two suites that need one.
//
// `DatabaseRecoveryTests` drives it through recovery — blocked closes, blocked
// replays, an opener that hands out one backend after another. `PersistenceModeTests`
// drives it through the facade, where the subject is not the choreography but what a
// single route does when the store under it fails mid-call. Both need a backend that
// answers like a real one and fails when told to, which is why this lives here rather
// than in either file.

actor RecoveryTransitionEvents {
    enum Event: Equatable, Sendable {
        case replayStarted
        case replacementOpenStarted
        case retryCompleted
        case racingWriteStarted
    }

    private var buffered: [Event] = []
    private var waiters: [CheckedContinuation<Event, Never>] = []

    func record(_ event: Event) {
        if waiters.isEmpty {
            buffered.append(event)
        } else {
            waiters.removeFirst().resume(returning: event)
        }
    }

    func next() async -> Event {
        if !buffered.isEmpty {
            return buffered.removeFirst()
        }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}

actor RecordingPersistentBackend: PersistentPersistenceBackend {
    private var replayedEventValues: [ImportantEvent] = []
    private var replayedIncidentValues: [Incident] = []
    private var closes = 0
    private var hostSamples: [HostSample] = []
    private var agentSamples: [AgentSample] = []
    private var armedFailures: [Route: any Error] = [:]
    private var shouldBlockClose = false
    private var blockedClose: CheckedContinuation<Void, Never>?
    private var closeObservers: [(Int, CheckedContinuation<Void, Never>)] = []
    private var replayCalls = 0
    private var shouldBlockReplay = false
    private var blockedReplay: CheckedContinuation<Void, Never>?
    private var replayEvents: RecoveryTransitionEvents?
    private var replayError: SQLiteConnectionError?
    private var telegramState = TelegramPersistentState()
    private var telegramSecurityEvents: [TelegramSecurityEvent] = []
    private var adbAddresses: [String: RememberedAdbAddress] = [:]
    private var iosNames: [String: RememberedIosDevice] = [:]
    private var stopAudits: [String: StopAuditRecord] = [:]
    private var sessions: [String: SessionPersistenceRecord] = [:]
    private var ruleTransitions: [RuleTransition] = []
    private var shouldBlockCommit = false
    private var blockedCommit: CheckedContinuation<Void, Never>?
    /// Every rule whose transition reached `commit`, in order, kept even after the
    /// daemon acknowledges the transition and it leaves `ruleTransitions`. A case
    /// about a lost evaluation needs to know the rule got this far at all.
    private var rulesReachingCommit: [String] = []

    /// A route this backend can be told to fail once.
    ///
    /// Named rather than handed in as a closure so a case says which route the
    /// database went away under, in the same words the facade uses for it — and so
    /// that adding a route to the facade without a way to fail it is visible here.
    enum Route: Sendable, Hashable {
        case insertHost
        case insertAgent
        case upsertSession
        case appendEvent
        case upsertIncident
        case commitTransition
        case loadRuleTransitions
        case acknowledgeRuleTransition
        case runRetention
        case query
        case hostSeries
        case incidents
        case loadTelegramState
        case replaceTelegramDeliveryState
        case commitTelegramNextOffset
        case recordTelegramSecurityEvent
        case insertStopAuditIntent
        case finalizeStopAudit
        case rememberAdbAddress
        case forgetAdbAddress
        case rememberedAdbAddresses
        case rememberIosDevice
        case rememberedIosDevices
        case forgetIosDevice
    }

    /// Arms one route to throw on its next call and behave normally after it. One
    /// call rather than a permanent break: the facade is expected to carry on with
    /// the store it has until the failure says storage itself is gone.
    func fail(_ route: Route, with error: any Error) {
        armedFailures[route] = error
    }

    private func failIfArmed(_ route: Route) throws {
        guard let error = armedFailures.removeValue(forKey: route) else { return }
        throw error
    }


    func replay(events: [ImportantEvent]) async throws {
        replayedEventValues.append(contentsOf: events)
    }

    func replay(incidents: [Incident]) async throws {
        replayedIncidentValues.append(contentsOf: incidents)
    }

    func replayedEvents() -> [ImportantEvent] { replayedEventValues }

    func replayedIncidents() -> [Incident] { replayedIncidentValues }

    func runRetention(now _: Date, keeping _: RetentionTerms, batchSize _: Int) async throws -> RetentionResult {
        try failIfArmed(.runRetention)
        return RetentionResult(
            hostSamplesDeleted: 0,
            agentSamplesDeleted: 0,
            eventsDeleted: 0,
            sessionsDeleted: 0,
            incidentsDeleted: 0
        )
    }

    func commit(incident: Incident, transition: RuleTransition) async throws {
        try failIfArmed(.commitTransition)
        rulesReachingCommit.append(transition.ruleID)
        if shouldBlockCommit {
            shouldBlockCommit = false
            await withCheckedContinuation { continuation in
                blockedCommit = continuation
            }
        }
        replayedIncidentValues.append(incident)
        guard !ruleTransitions.contains(where: { $0.stableID == transition.stableID }) else { return }
        ruleTransitions.append(transition)
    }

    func loadRuleTransitions(limit: Int) async throws -> [RuleTransition] {
        try failIfArmed(.loadRuleTransitions)
        return Array(ruleTransitions.prefix(max(limit, 0)))
    }

    func acknowledgeRuleTransition(stableID: String) async throws {
        try failIfArmed(.acknowledgeRuleTransition)
        ruleTransitions.removeAll { $0.stableID == stableID }
    }

    func replayRuleTransitions(_ transitions: [RuleTransition]) async throws {
        ruleTransitions.append(contentsOf: transitions)
    }

    func insert(host sample: HostSample) async throws {
        try failIfArmed(.insertHost)
        hostSamples.append(sample)
    }

    func insert(agent sample: AgentSample) async throws {
        try failIfArmed(.insertAgent)
        agentSamples.append(sample)
    }

    func replay(hostSamples: [HostSample], agentSamples: [AgentSample]) async throws {
        replayCalls += 1
        if let replayEvents {
            await replayEvents.record(.replayStarted)
        }
        if shouldBlockReplay {
            await withCheckedContinuation { continuation in
                blockedReplay = continuation
            }
        }
        if let replayError {
            self.replayError = nil
            throw replayError
        }
        self.hostSamples.append(contentsOf: hostSamples)
        self.agentSamples.append(contentsOf: agentSamples)
    }

    func upsert(session: SessionPersistenceRecord) async throws {
        try failIfArmed(.upsertSession)
        sessions[session.id] = session
    }

    func sessionRecord(id: String) -> SessionPersistenceRecord? {
        sessions[id]
    }

    func append(event: ImportantEvent) async throws {
        try failIfArmed(.appendEvent)
    }

    func upsert(incident: Incident) async throws {
        try failIfArmed(.upsertIncident)
    }

    func incidents(from: Date, to: Date, limit: Int) async throws -> [Incident] {
        try failIfArmed(.incidents)
        return replayedIncidentValues
            .filter { $0.openedAt >= from && $0.openedAt <= to }
            .sorted { $0.openedAt > $1.openedAt }
            .prefix(limit)
            .map { $0 }
    }

    func hostSeries(
        from: Date,
        to: Date,
        bucketSeconds: Int
    ) async throws -> [HostSeriesBucket] {
        try failIfArmed(.hostSeries)
        return HostSeriesBuilder.buckets(
            from: hostSamples.filter { $0.capturedAt >= from && $0.capturedAt <= to },
            bucketSeconds: bucketSeconds
        )
    }

    func query(from: Date, to: Date) async throws -> HistoryPage {
        try failIfArmed(.query)
        return HistoryPage(
            hostSamples: hostSamples.filter { $0.capturedAt >= from && $0.capturedAt <= to },
            agentSamples: agentSamples.filter { $0.capturedAt >= from && $0.capturedAt <= to },
            incidents: []
        )
    }

    func loadTelegramState() throws -> TelegramPersistentState {
        try failIfArmed(.loadTelegramState)
        return telegramState
    }

    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) throws {
        try failIfArmed(.replaceTelegramDeliveryState)
        telegramState = TelegramPersistentState(
            nextOffset: telegramState.nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func commitTelegramNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) throws {
        try failIfArmed(.commitTelegramNextOffset)
        telegramState = TelegramPersistentState(
            nextOffset: offset,
            outbox: telegramState.outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func rememberAdbAddress(_ remembered: RememberedAdbAddress) throws {
        try failIfArmed(.rememberAdbAddress)
        adbAddresses[remembered.serial] = remembered
    }

    func forgetAdbAddress(_ address: String) throws {
        try failIfArmed(.forgetAdbAddress)
        adbAddresses = adbAddresses.filter { $0.value.address != address }
    }

    func rememberedAdbAddresses() throws -> [RememberedAdbAddress] {
        try failIfArmed(.rememberedAdbAddresses)
        return adbAddresses.values.sorted { $0.rememberedAt > $1.rememberedAt }
    }

    func rememberIosDevice(_ remembered: RememberedIosDevice) throws {
        try failIfArmed(.rememberIosDevice)
        iosNames[remembered.udid] = remembered
    }

    func rememberedIosDevices() throws -> [RememberedIosDevice] {
        try failIfArmed(.rememberedIosDevices)
        return iosNames.values.sorted { $0.rememberedAt > $1.rememberedAt }
    }

    func forgetIosDevice(_ udid: String) throws {
        try failIfArmed(.forgetIosDevice)
        iosNames[udid] = nil
    }

    func recordTelegramSecurityEvent(_ event: TelegramSecurityEvent) throws {
        try failIfArmed(.recordTelegramSecurityEvent)
        if !telegramSecurityEvents.contains(where: { $0.id == event.id }) {
            telegramSecurityEvents.append(event)
        }
    }

    func replayTelegram(
        state: TelegramPersistentState?,
        securityEvents: [TelegramSecurityEvent]
    ) {
        if let state { telegramState = state }
        for event in securityEvents where !telegramSecurityEvents.contains(where: { $0.id == event.id }) {
            telegramSecurityEvents.append(event)
        }
    }

    func insertStopAuditIntent(_ record: StopAuditRecord) async throws {
        try failIfArmed(.insertStopAuditIntent)
        stopAudits[record.resultID] = record
    }

    func finalizeStopAudit(_ record: StopAuditRecord) async throws {
        try failIfArmed(.finalizeStopAudit)
        stopAudits[record.resultID] = record
    }

    func replayStopAudits(_ records: [StopAuditRecord]) async throws {
        for record in records { stopAudits[record.resultID] = record }
    }

    func stopAuditRecords() -> [StopAuditRecord] {
        stopAudits.values.sorted { $0.resultID < $1.resultID }
    }

    func close() async {
        closes += 1
        let ready = closeObservers.filter { closes >= $0.0 }
        closeObservers.removeAll { closes >= $0.0 }
        for (_, continuation) in ready {
            continuation.resume()
        }
        if shouldBlockClose {
            await withCheckedContinuation { continuation in
                blockedClose = continuation
            }
        }
    }

    func closeCount() -> Int {
        closes
    }

    func hostInsertCount() -> Int {
        hostSamples.count
    }

    func replayCallCount() -> Int {
        replayCalls
    }

    func failNextHostWrite(with error: SQLiteConnectionError) {
        fail(.insertHost, with: error)
    }

    func failNextAgentWrite(with error: SQLiteConnectionError) {
        fail(.insertAgent, with: error)
    }

    func blockClose() {
        shouldBlockClose = true
    }

    func waitForCloseCount(_ count: Int) async {
        guard closes < count else { return }
        await withCheckedContinuation { continuation in
            closeObservers.append((count, continuation))
        }
    }

    func releaseClose() {
        shouldBlockClose = false
        blockedClose?.resume()
        blockedClose = nil
    }

    func blockReplay(reportingTo events: RecoveryTransitionEvents? = nil) {
        shouldBlockReplay = true
        replayEvents = events
    }

    /// Holds the next `commit` until it is released, so a case can keep one rule
    /// drain in flight while it makes the daemon accept another input.
    func blockCommit() {
        shouldBlockCommit = true
    }

    func releaseCommit() {
        shouldBlockCommit = false
        blockedCommit?.resume()
        blockedCommit = nil
    }

    func rulesThatReachedCommit() -> [String] {
        rulesReachingCommit
    }

    func releaseReplay() {
        shouldBlockReplay = false
        blockedReplay?.resume()
        blockedReplay = nil
    }

    func failNextReplay(
        with error: SQLiteConnectionError,
        reportingTo events: RecoveryTransitionEvents? = nil
    ) {
        replayError = error
        shouldBlockReplay = true
        replayEvents = events
    }
}
