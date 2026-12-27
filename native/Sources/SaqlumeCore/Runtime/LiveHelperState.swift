import Foundation

/// One stretch of a Mac that will not stay awake, as the helper sees it.
///
/// A Mac that has gone down under a held lid does not come back up: it dark
/// wakes for maintenance every quarter of an hour, runs for three-quarters of a
/// minute and goes down again. On 2026-09-13 that cycle ran from 07:24 until
/// the owner opened the lid at 10:13, and Saqlume sent him nine warnings —
/// one for each wake, all of them about the same thing, and none of them naming
/// the lid, because the kernel's word for the cause had been written over by
/// then. What is remembered here is what makes those nine one. See
/// `docs/records/2026-09-13-lid-hold-cleared-by-powerd-report.md`.
struct SleepEpisode: Equatable, Sendable {
    /// Monotonic time of the cycle that found the most recent sleep behind it.
    /// `nil` is a machine that has not slept since the helper started.
    var lastSleepEndedAt: TimeInterval?

    /// Whether the owner has already been told the hold broke in this episode.
    var breakWasTold = false

    /// Whether the kernel has named the shut lid for any sleep of this episode.
    ///
    /// Sticky on purpose. `"Last Sleep Reason"` holds one sleep, and the sleep
    /// the lid caused is the first of the episode and the shortest — two
    /// seconds on 2026-09-13 — so by the time a sleep long enough to report
    /// comes along, the registry has been saying `Maintenance Sleep` for
    /// minutes. Read once, held for the episode it explains.
    var kernelBlamedTheLid = false
}

struct LiveIncidentState: Sendable {
    private let capacity: Int
    private var incidents: [String: Incident] = [:]
    private var order: [String] = []

    init(capacity: Int = 256) {
        self.capacity = max(capacity, 1)
    }

    var snapshot: [Incident] {
        incidents.values.sorted { $0.id < $1.id }
    }

    mutating func apply(_ incident: Incident) {
        if incident.status == IncidentStatus.recovered.rawValue {
            incidents.removeValue(forKey: incident.id)
            order.removeAll { $0 == incident.id }
            return
        }
        if incidents[incident.id] == nil {
            order.append(incident.id)
        }
        // The same line the upsert holds: an incident opens once, and a later
        // observation carries the current measurement in both fields because that
        // is all it knows. What opened it is held here, so it is kept from here.
        incidents[incident.id] = incidents[incident.id].map { held in
            incident.remembering(
                openedMessage: held.openedMessage,
                openedMeasurements: held.openedMeasurements,
                openedReason: held.openedReason,
                heldSince: held.heldSince
            )
        } ?? incident
        while order.count > capacity {
            incidents.removeValue(forKey: order.removeFirst())
        }
    }
}

final class LiveHelperSharedState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedSettings = Settings(sleepMode: .agentsOnly)
    private var storedSnapshot: Snapshot?
    private var snapshotGeneration: UInt64 = 0
    private var storedIntegrity = DiagnosticIntegrityResult(status: .boundedMemory)
    private var storedTelegramChannel = TelegramChannelState()
    private var storedSleepState = SleepState.notHolding
    private var storedTuned = SettingValues.untouched

    /// The settings file's values in force, where nobody can wait for the
    /// settings desk (task 562).
    func tuned() -> SettingValues { lock.withLock { storedTuned } }
    func set(tuned: SettingValues) { lock.withLock { storedTuned = tuned } }
    func settings() -> Settings { lock.withLock { storedSettings } }
    func set(settings: Settings) { lock.withLock { storedSettings = settings } }
    func snapshot() -> Snapshot? { lock.withLock { storedSnapshot } }
    /// Keeps `snapshot` as the newest and numbers it: the number grows with
    /// each one kept, under the same lock, so that whoever hands it on can
    /// tell a later one from an earlier (`RequestRouter.updateSnapshot`).
    @discardableResult
    func set(snapshot: Snapshot) -> UInt64 {
        lock.withLock {
            snapshotGeneration += 1
            storedSnapshot = snapshot
            return snapshotGeneration
        }
    }
    /// The newest snapshot with the number `set(snapshot:)` gave it, read
    /// together.
    func numberedSnapshot() -> (snapshot: Snapshot, generation: UInt64)? {
        lock.withLock { storedSnapshot.map { ($0, snapshotGeneration) } }
    }
    func integrity() -> DiagnosticIntegrityResult { lock.withLock { storedIntegrity } }
    func set(integrity: DiagnosticIntegrityResult) { lock.withLock { storedIntegrity = integrity } }
    func sleepState() -> SleepState { lock.withLock { storedSleepState } }
    func set(sleepState: SleepState) { lock.withLock { storedSleepState = sleepState } }
    func telegramChannel() -> TelegramChannelState { lock.withLock { storedTelegramChannel } }
    func set(telegramChannel: TelegramChannelState) {
        lock.withLock { storedTelegramChannel = telegramChannel }
    }
    /// One half of the pair moves at a time, and the other half must survive it.
    /// Read-modify-write outside the lock would let a token saved in the panel and
    /// a chat bound in Telegram overwrite each other.
    func mutateTelegramChannel(_ body: (inout TelegramChannelState) -> Void) {
        lock.withLock { body(&storedTelegramChannel) }
    }
}

final class LiveTelegramDataProvider: TelegramCommandDataProviding, @unchecked Sendable {
    private let shared: LiveHelperSharedState
    /// Asked each time rather than held: the owner may move the setting between
    /// one command and the next, and the answer to the next one should be in the
    /// language he has just chosen.
    private let language: @Sendable () -> AppLanguage.Resolved

    init(
        shared: LiveHelperSharedState,
        language: @escaping @Sendable () -> AppLanguage.Resolved
    ) {
        self.shared = shared
        self.language = language
    }

    func status() async throws -> String {
        guard let snapshot = shared.snapshot()?.outward() else { return say(.starting) }
        return say(.summary(
            agents: snapshot.agents.count,
            incidents: snapshot.incidents.count
        ))
    }

    func agents() async throws -> String {
        guard let snapshot = shared.snapshot()?.outward(), !snapshot.agents.isEmpty else {
            return say(.noAgents)
        }
        // Left as it is on purpose: this is a table, not a sentence, and the state
        // in brackets is the technical word the owner also reads in the panel.
        return snapshot.agents.prefix(20).map {
            "\($0.vendor.rawValue): \($0.cwdBasename) [\($0.state)]"
        }.joined(separator: "\n")
    }

    func history() async throws -> String {
        guard let snapshot = shared.snapshot()?.outward() else { return say(.historyUnavailable) }
        // The timestamp stays ISO 8601. Localising dates belongs to the wave that
        // localises the panel; doing half of it here would leave two conventions.
        return say(.latestAggregate(
            timestamp: timestamp(snapshot.capturedAt),
            incidents: snapshot.incidents.count
        ))
    }

    func processes(sessionID: String) async throws -> String {
        guard let agent = shared.snapshot()?.outward().agents.first(where: { $0.id == sessionID }) else {
            return say(.sessionNotFound)
        }
        return "\(agent.vendor.rawValue): \(agent.cwdBasename) [\(agent.state)]"
    }

    private func say(_ phrase: BotPhrase) -> String {
        TelegramPhrasebook.say(phrase, in: language())
    }

    private func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

actor LiveTelegramProcessor: TelegramUpdateProcessing {
    private let router: TelegramCommandRouter
    private let binding: TelegramBindingCoordinator
    private let prepareStop: @Sendable (String, TelegramIdentity) async -> BotAction
    private let handleCallback: @Sendable (String, TelegramIdentity) async -> String?
    private let language: @Sendable () -> AppLanguage.Resolved

    init(
        router: TelegramCommandRouter,
        binding: TelegramBindingCoordinator,
        prepareStop: @escaping @Sendable (String, TelegramIdentity) async -> BotAction,
        handleCallback: @escaping @Sendable (String, TelegramIdentity) async -> String?,
        language: @escaping @Sendable () -> AppLanguage.Resolved = { .en }
    ) {
        self.router = router
        self.binding = binding
        self.prepareStop = prepareStop
        self.handleCallback = handleCallback
        self.language = language
    }

    /// The panel tells the owner to send `/bind <code>` — the Telegram idiom, and
    /// the only instruction they are given. The whole message text used to be
    /// handed to the code parser, which wants four groups of eight: the prefix made
    /// the first group fourteen characters long, so the message fell through to
    /// authorization, where a chat that is not bound yet is recorded as
    /// unauthorized and dropped. The owner saw nothing at all. Both forms carry the
    /// same intent, so both are read.
    static func bindingCode(in text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 2 else { return trimmed }
        // `/bind@saqlume_bot` is how Telegram addresses a command in a group, and
        // the bot sees it that way in a private chat too if the sender types it.
        let command = parts[0].split(separator: "@", maxSplits: 1)[0].lowercased()
        guard command == "/bind" else { return trimmed }
        return String(parts[1])
    }

    func process(update: TelegramUpdate) async throws -> TelegramUpdateOutcome {
        if let message = update.message,
           let sender = message.sender,
           let code = message.text.map(Self.bindingCode(in:)),
           try await binding.consume(
               displayCode: code,
               chatID: message.chat.id,
               senderUserID: sender.id,
               chatType: message.chat.type
           ) {
            return TelegramUpdateOutcome(
                action: .message(TelegramPhrasebook.say(.bindingCompleted, in: language()))
            )
        }
        guard let authorized = try await router.authorize(update) else {
            return TelegramUpdateOutcome(action: .none)
        }
        if case let .callback(callbackID, data) = authorized.content,
           let message = await handleCallback(data, authorized.identity) {
            return TelegramUpdateOutcome(
                action: .message(message),
                acceptedCallbackQueryID: callbackID
            )
        }
        let action = await router.handle(update: authorized)
        if case let .stop(sessionID, identity) = action {
            return TelegramUpdateOutcome(action: await prepareStop(sessionID, identity))
        }
        return TelegramUpdateOutcome(action: action)
    }
}
