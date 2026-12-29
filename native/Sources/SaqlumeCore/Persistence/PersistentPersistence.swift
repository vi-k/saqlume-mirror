import Foundation

// The durable backend: one SQLite connection and the repositories that write
// through it. It knows nothing about failover — a caller that has one of these has
// a working database.

protocol PersistentPersistenceBackend: AnyObject, Sendable {
    func insert(host sample: HostSample) async throws
    func insert(agent sample: AgentSample) async throws
    func replay(hostSamples: [HostSample], agentSamples: [AgentSample]) async throws
    func upsert(session: SessionPersistenceRecord) async throws
    func replay(sessions: [SessionPersistenceRecord]) async throws
    func append(event: ImportantEvent) async throws
    func upsert(incident: Incident) async throws
    func commit(incident: Incident, transition: RuleTransition) async throws
    func loadRuleTransitions(limit: Int) async throws -> [RuleTransition]
    func acknowledgeRuleTransition(stableID: String) async throws
    func replayRuleTransitions(_ transitions: [RuleTransition]) async throws
    func replay(events: [ImportantEvent]) async throws
    func replay(incidents: [Incident]) async throws
    func runRetention(now: Date, keeping terms: RetentionTerms, batchSize: Int) async throws -> RetentionResult
    func query(from: Date, to: Date) async throws -> HistoryPage
    func hostSeries(from: Date, to: Date, bucketSeconds: Int) async throws -> [HostSeriesBucket]
    func incidents(from: Date, to: Date, limit: Int) async throws -> [Incident]
    func loadTelegramState() async throws -> TelegramPersistentState
    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws
    func commitTelegramNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) async throws
    func recordTelegramSecurityEvent(_ event: TelegramSecurityEvent) async throws
    func replayTelegram(
        state: TelegramPersistentState?,
        securityEvents: [TelegramSecurityEvent]
    ) async throws
    func insertStopAuditIntent(_ record: StopAuditRecord) async throws
    func finalizeStopAudit(_ record: StopAuditRecord) async throws
    func replayStopAudits(_ records: [StopAuditRecord]) async throws
    /// The address a phone answered at, replacing whatever that phone answered
    /// at before. Written only after a connect that worked.
    func rememberAdbAddress(_ remembered: RememberedAdbAddress) async throws
    /// Newest first: these rows are the last known place of each phone, not a
    /// history of places.
    func rememberedAdbAddresses() async throws -> [RememberedAdbAddress]
    /// Every row at that address, taken out by a press of the owner's. Nothing
    /// else ever prunes this table.
    func forgetAdbAddress(_ address: String) async throws
    /// What an iPhone said about itself, replacing whatever it said before.
    /// Written only off a cable — see `014_ios_device_names.sql`.
    func rememberIosDevice(_ remembered: RememberedIosDevice) async throws
    /// Newest first. These rows are what a row over Wi-Fi is drawn from.
    func rememberedIosDevices() async throws -> [RememberedIosDevice]
    /// The row of that phone, taken out by a press of the owner's. Nothing else
    /// ever prunes this table.
    func forgetIosDevice(_ udid: String) async throws
    /// Every phone's lease and queue on file. See `017_device_leases.sql`
    /// `027_device_lease_queue.sql`, `028_device_lease_any_of.sql` and
    /// `029_device_lease_furthest.sql`.
    func deviceLeaseRecords() async throws -> [DeviceLeaseRecord]
    /// The lease and the queue of that phone, replacing whatever was on file
    /// for it; an empty record leaves nothing.
    func writeDeviceLeaseRecord(_ record: DeviceLeaseRecord) async throws
    /// The lease journal, newest first. See `018_device_lease_journal.sql`.
    func deviceLeaseJournal() async throws -> [DeviceLeaseJournalRecord]
    func appendDeviceLeaseJournal(_ records: [DeviceLeaseJournalRecord]) async throws
    func pruneDeviceLeaseJournal(keep: Int, since: Date) async throws
    /// Every process some session once claimed. See `019_process_membership.sql`.
    func processMembership() async throws -> [MembershipClaim]
    /// The claims that changed since the last write, in one transaction.
    func applyProcessMembership(_ changes: MembershipChanges) async throws
    /// The conversation each Claude Code row last named. See
    /// `020_claude_row_conversations.sql`.
    func claudeRowConversations() async throws -> [String: String]
    /// The rows that changed since the last write, in one transaction.
    func applyClaudeRowConversations(_ changes: ClaudeRowConversationChanges) async throws
    /// The thread each Codex window last showed alone. See
    /// `022_codex_window_threads.sql`.
    func codexWindowThreads() async throws -> [ProcessIdentity: String]
    /// The windows that changed since the last write, in one transaction.
    func applyCodexWindowThreads(_ changes: CodexWindowThreadChanges) async throws
    /// The last limits heard for each Claude login. See `023_rate_limits.sql`.
    func rateLimits() async throws -> [LoginRateLimits]
    /// The limits of one login, replacing whatever was on file for it.
    func saveRateLimits(_ entry: LoginRateLimits) async throws
    /// The projects the helper has had a tracker desk for. See
    /// `024_tracker_projects.sql`.
    func trackerProjects() async throws -> Set<String>
    /// The projects that changed since the last write, in one transaction.
    func applyTrackerProjects(_ changes: TrackerProjectChanges) async throws
    func close() async
}

extension PersistentPersistenceBackend {
    // Refused rather than answered with nothing, for the reason given below:
    // a backend that cannot keep a lease must not look like one that kept it.
    func deviceLeaseRecords() async throws -> [DeviceLeaseRecord] {
        throw DeviceLeasePersistenceError.unsupported
    }

    func writeDeviceLeaseRecord(_: DeviceLeaseRecord) async throws {
        throw DeviceLeasePersistenceError.unsupported
    }

    func deviceLeaseJournal() async throws -> [DeviceLeaseJournalRecord] {
        throw DeviceLeasePersistenceError.unsupported
    }

    func appendDeviceLeaseJournal(_: [DeviceLeaseJournalRecord]) async throws {
        throw DeviceLeasePersistenceError.unsupported
    }

    func pruneDeviceLeaseJournal(keep _: Int, since _: Date) async throws {
        throw DeviceLeasePersistenceError.unsupported
    }

    func processMembership() async throws -> [MembershipClaim] {
        throw ProcessMembershipPersistenceError.unsupported
    }

    func applyProcessMembership(_: MembershipChanges) async throws {
        throw ProcessMembershipPersistenceError.unsupported
    }

    func claudeRowConversations() async throws -> [String: String] {
        throw ClaudeRowConversationPersistenceError.unsupported
    }

    func applyClaudeRowConversations(_: ClaudeRowConversationChanges) async throws {
        throw ClaudeRowConversationPersistenceError.unsupported
    }

    func codexWindowThreads() async throws -> [ProcessIdentity: String] {
        throw CodexWindowThreadPersistenceError.unsupported
    }

    func applyCodexWindowThreads(_: CodexWindowThreadChanges) async throws {
        throw CodexWindowThreadPersistenceError.unsupported
    }

    func rateLimits() async throws -> [LoginRateLimits] {
        throw RateLimitPersistenceError.unsupported
    }

    func saveRateLimits(_: LoginRateLimits) async throws {
        throw RateLimitPersistenceError.unsupported
    }

    func trackerProjects() async throws -> Set<String> {
        throw TrackerProjectPersistenceError.unsupported
    }

    func applyTrackerProjects(_: TrackerProjectChanges) async throws {
        throw TrackerProjectPersistenceError.unsupported
    }

    func replay(sessions: [SessionPersistenceRecord]) async throws {
        for session in sessions {
            try await upsert(session: session)
        }
    }

    // A default that quietly answers "nothing happened" cannot be told apart from a
    // backend that really did the work, and the difference only shows up in
    // production as lost data. Every default here refuses instead.
    func commit(incident _: Incident, transition _: RuleTransition) async throws {
        throw RuleTransitionPersistenceError.unsupported
    }

    func replay(events: [ImportantEvent]) async throws {
        for event in events {
            try await append(event: event)
        }
    }

    func replay(incidents: [Incident]) async throws {
        for incident in incidents {
            try await upsert(incident: incident)
        }
    }

    func replayRuleTransitions(_ transitions: [RuleTransition]) async throws {
        guard transitions.isEmpty else { throw RuleTransitionPersistenceError.unsupported }
    }

    func insertStopAuditIntent(_ record: StopAuditRecord) async throws {
        throw StopAuditPersistenceError.notDurable
    }

    func finalizeStopAudit(_ record: StopAuditRecord) async throws {
        throw StopAuditPersistenceError.notDurable
    }

    func replayStopAudits(_ records: [StopAuditRecord]) async throws {
        guard records.isEmpty else { throw StopAuditPersistenceError.notDurable }
    }
}

final class PersistentPersistence: PersistentPersistenceBackend, Sendable {
    let connection: SQLiteConnection
    let samples: SampleRepository
    let events: EventRepository
    private let telegramState: SQLiteTelegramStateStore
    private let telegramSecurityEvents: SQLiteTelegramSecurityEventStore
    private let stopAudits: SQLiteStopAuditStore
    private let adbAddresses: SQLiteAdbAddressStore
    private let iosNames: SQLiteIosNameStore
    private let deviceLeaseStore: SQLiteDeviceLeaseStore
    private let deviceLeaseJournalStore: SQLiteDeviceLeaseJournalStore
    private let membershipStore: SQLiteProcessMembershipStore
    private let conversationStore: SQLiteClaudeRowConversationStore
    private let windowThreadStore: SQLiteCodexWindowThreadStore
    private let rateLimitStore: SQLiteRateLimitStore
    private let trackerProjectStore: SQLiteTrackerProjectStore

    init(connection: SQLiteConnection) {
        self.connection = connection
        samples = SampleRepository(connection: connection)
        events = EventRepository(connection: connection)
        telegramState = SQLiteTelegramStateStore(connection: connection)
        telegramSecurityEvents = SQLiteTelegramSecurityEventStore(connection: connection)
        stopAudits = SQLiteStopAuditStore(connection: connection)
        adbAddresses = SQLiteAdbAddressStore(connection: connection)
        iosNames = SQLiteIosNameStore(connection: connection)
        deviceLeaseStore = SQLiteDeviceLeaseStore(connection: connection)
        deviceLeaseJournalStore = SQLiteDeviceLeaseJournalStore(connection: connection)
        membershipStore = SQLiteProcessMembershipStore(connection: connection)
        conversationStore = SQLiteClaudeRowConversationStore(connection: connection)
        windowThreadStore = SQLiteCodexWindowThreadStore(connection: connection)
        rateLimitStore = SQLiteRateLimitStore(connection: connection)
        trackerProjectStore = SQLiteTrackerProjectStore(connection: connection)
    }

    static func open(at url: URL) async throws -> PersistentPersistence {
        let connection = try SQLiteConnection(at: url)
        do {
            try await SchemaMigrator(connection: connection).migrate()
            let integrity = try await connection.textScalar("PRAGMA quick_check")
            guard integrity == "ok" else {
                throw DatabaseRecoveryError.integrityCheckFailed
            }
            try await Self.closeRecordsLeftOpenByAPreviousRun(connection)
            return PersistentPersistence(connection: connection)
        } catch {
            await connection.close()
            throw error
        }
    }

    /// Retention deletes only rows that carry a closing time, and a daemon that dies
    /// mid-session never writes one. Nothing can be active at the moment the database
    /// is opened, so whatever is still open here belongs to a run that is over.
    ///
    /// Closing one makes a claim, and both kinds are dated by the same moment: the
    /// last one the run is known to have been alive. Calling an incident recovered
    /// would say the condition ended, and nobody saw that — the run died — so its
    /// status says that instead. Dating either by its own opening would say it held
    /// no time at all, which is false by construction: it held at least until the
    /// run stopped sampling.
    ///
    /// A session is closed here on what is known about the **run**, which says
    /// nothing about the session. The owner works in one for days, and it outlives
    /// a dozen restarts of the helper; the sampling cycle that finds it alive opens
    /// the row again, and the gap belongs to the samples rather than to its life.
    /// Until that was true, every restart recorded a session he was working in as
    /// having ended in the second it began.
    private static func closeRecordsLeftOpenByAPreviousRun(
        _ connection: SQLiteConnection
    ) async throws {
        try await connection.execute(
            """
            UPDATE sessions
            SET state = 'ended',
                ended_at = MAX(
                    started_at,
                    COALESCE((SELECT MAX(captured_at) FROM host_samples), started_at)
                )
            WHERE ended_at IS NULL
            """
        )
        // `MAX` of two arguments is the scalar one, not the aggregate: it is what
        // keeps a sample older than the incident from dragging the closing before
        // the opening. `MAX(captured_at)` over an empty table is NULL, and a run
        // that died before its first sample leaves exactly that — the opening
        // moment is then the only moment known.
        try await connection.execute(
            """
            UPDATE incidents
            SET status = ?,
                closed_at = MAX(
                    opened_at,
                    COALESCE((SELECT MAX(captured_at) FROM host_samples), opened_at)
                )
            WHERE closed_at IS NULL
            """,
            parameters: [.text(IncidentStatus.interrupted.rawValue)]
        )
    }

    func insert(host sample: HostSample) async throws {
        try await samples.insert(host: sample)
    }

    func insert(agent sample: AgentSample) async throws {
        try await samples.insert(agent: sample)
    }

    func replay(hostSamples: [HostSample], agentSamples: [AgentSample]) async throws {
        try await samples.replay(hostSamples: hostSamples, agentSamples: agentSamples)
    }

    func upsert(session: SessionPersistenceRecord) async throws {
        try await samples.upsert(session: session)
    }

    func replay(sessions: [SessionPersistenceRecord]) async throws {
        try await samples.replay(sessions: sessions)
    }

    func append(event: ImportantEvent) async throws {
        try await events.append(event: event)
    }

    func upsert(incident: Incident) async throws {
        try await events.upsert(incident: incident)
    }

    func commit(incident: Incident, transition: RuleTransition) async throws {
        try await events.commit(incident: incident, transition: transition)
    }

    func loadRuleTransitions(limit: Int) async throws -> [RuleTransition] {
        try await events.loadRuleTransitions(limit: limit)
    }

    func acknowledgeRuleTransition(stableID: String) async throws {
        try await events.acknowledgeRuleTransition(stableID: stableID)
    }

    func replayRuleTransitions(_ transitions: [RuleTransition]) async throws {
        for transition in transitions {
            try await commit(
                incident: Self.incident(from: transition),
                transition: transition
            )
        }
    }

    private static func incident(from transition: RuleTransition) -> Incident {
        Incident(from: transition)
    }

    func runRetention(now: Date, keeping terms: RetentionTerms, batchSize: Int) async throws -> RetentionResult {
        try await RetentionService(connection: connection).run(now: now, keeping: terms, batchSize: batchSize)
    }

    func query(from: Date, to: Date) async throws -> HistoryPage {
        try await samples.query(from: from, to: to)
    }

    func hostSeries(
        from: Date,
        to: Date,
        bucketSeconds: Int
    ) async throws -> [HostSeriesBucket] {
        try await samples.hostSeries(from: from, to: to, bucketSeconds: bucketSeconds)
    }

    func incidents(from: Date, to: Date, limit: Int) async throws -> [Incident] {
        try await events.incidents(from: from, to: to, limit: limit)
    }

    func loadTelegramState() async throws -> TelegramPersistentState {
        try await telegramState.load()
    }

    func replaceTelegramDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws {
        try await telegramState.replaceDeliveryState(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func commitTelegramNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64]
    ) async throws {
        try await telegramState.commitNextOffset(
            offset,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func recordTelegramSecurityEvent(_ event: TelegramSecurityEvent) async throws {
        try await telegramSecurityEvents.record(event)
    }

    func replayTelegram(
        state: TelegramPersistentState?,
        securityEvents: [TelegramSecurityEvent]
    ) async throws {
        if let state {
            try await telegramState.replace(state)
        }
        for event in securityEvents {
            try await telegramSecurityEvents.record(event)
        }
    }

    func rememberAdbAddress(_ remembered: RememberedAdbAddress) async throws {
        try await adbAddresses.remember(remembered)
    }

    func rememberedAdbAddresses() async throws -> [RememberedAdbAddress] {
        try await adbAddresses.all()
    }

    func forgetAdbAddress(_ address: String) async throws {
        try await adbAddresses.forget(address: address)
    }

    func rememberIosDevice(_ remembered: RememberedIosDevice) async throws {
        try await iosNames.remember(remembered)
    }

    func rememberedIosDevices() async throws -> [RememberedIosDevice] {
        try await iosNames.all()
    }

    func forgetIosDevice(_ udid: String) async throws {
        try await iosNames.forget(udid: udid)
    }

    func deviceLeaseRecords() async throws -> [DeviceLeaseRecord] {
        try await deviceLeaseStore.records()
    }

    func writeDeviceLeaseRecord(_ record: DeviceLeaseRecord) async throws {
        try await deviceLeaseStore.write(record)
    }

    func deviceLeaseJournal() async throws -> [DeviceLeaseJournalRecord] {
        try await deviceLeaseJournalStore.journal()
    }

    func appendDeviceLeaseJournal(_ records: [DeviceLeaseJournalRecord]) async throws {
        try await deviceLeaseJournalStore.append(records)
    }

    func pruneDeviceLeaseJournal(keep: Int, since: Date) async throws {
        try await deviceLeaseJournalStore.prune(keep: keep, since: since)
    }

    func processMembership() async throws -> [MembershipClaim] {
        try await membershipStore.all()
    }

    func applyProcessMembership(_ changes: MembershipChanges) async throws {
        try await membershipStore.apply(changes)
    }

    func claudeRowConversations() async throws -> [String: String] {
        try await conversationStore.all()
    }

    func applyClaudeRowConversations(_ changes: ClaudeRowConversationChanges) async throws {
        try await conversationStore.apply(changes)
    }

    func codexWindowThreads() async throws -> [ProcessIdentity: String] {
        try await windowThreadStore.all()
    }

    func applyCodexWindowThreads(_ changes: CodexWindowThreadChanges) async throws {
        try await windowThreadStore.apply(changes)
    }

    func rateLimits() async throws -> [LoginRateLimits] {
        try await rateLimitStore.all()
    }

    func saveRateLimits(_ entry: LoginRateLimits) async throws {
        try await rateLimitStore.save(entry)
    }

    func trackerProjects() async throws -> Set<String> {
        try await trackerProjectStore.all()
    }

    func applyTrackerProjects(_ changes: TrackerProjectChanges) async throws {
        try await trackerProjectStore.apply(changes)
    }

    func insertStopAuditIntent(_ record: StopAuditRecord) async throws {
        try await stopAudits.insertIntent(record)
    }

    func finalizeStopAudit(_ record: StopAuditRecord) async throws {
        try await stopAudits.finalize(record)
    }

    func replayStopAudits(_ records: [StopAuditRecord]) async throws {
        try await stopAudits.replay(records)
    }

    func close() async {
        await connection.close()
    }
}
