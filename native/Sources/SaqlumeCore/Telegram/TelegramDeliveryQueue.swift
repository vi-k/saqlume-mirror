#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(os)
import os
#endif

enum TelegramDeliveryKind: String, Codable, Equatable, Sendable {
    case opening
    case escalation
    case recovery
    case message
}

struct TelegramDeliveryItem: Codable, Equatable, Sendable {
    let stableID: String
    let kind: TelegramDeliveryKind
    let incidentID: String?
    let chatID: Int64
    let text: String
    let sourceUpdateID: Int64?
    let confirmCallbackData: String?
    let cancelCallbackData: String?
    /// The words on the two buttons, in the language the question was asked in.
    ///
    /// Optional so an item written before this existed still decodes; such an
    /// item falls back to the English the build that wrote it used.
    let confirmLabel: String?
    let cancelLabel: String?
    /// How Telegram should read the text. `nil` means plain, which is what every
    /// item written before this existed was.
    let parseMode: String?

    init(
        stableID: String,
        kind: TelegramDeliveryKind,
        incidentID: String?,
        chatID: Int64,
        text: String,
        sourceUpdateID: Int64? = nil,
        confirmCallbackData: String? = nil,
        cancelCallbackData: String? = nil,
        confirmLabel: String? = nil,
        cancelLabel: String? = nil,
        parseMode: String? = nil
    ) {
        self.stableID = stableID
        self.kind = kind
        self.incidentID = incidentID
        self.chatID = chatID
        self.text = text
        self.sourceUpdateID = sourceUpdateID
        self.confirmCallbackData = confirmCallbackData
        self.cancelCallbackData = cancelCallbackData
        self.confirmLabel = confirmLabel
        self.cancelLabel = cancelLabel
        self.parseMode = parseMode
    }

    static func lifecycle(
        candidate: IncidentNotificationCandidate,
        chatID: Int64,
        language: AppLanguage.Resolved,
        /// How long the condition held, for the message that says it is over.
        /// Absent on anything that is not an all-clear, and absent on a
        /// transition reloaded from an outbox written before this existed.
        heldFor: TimeInterval? = nil
    ) throws -> TelegramDeliveryItem {
        let kind: TelegramDeliveryKind
        switch candidate.kind {
        case .opened:
            kind = .opening
        case .updated, .escalated:
            kind = .escalation
        case .recovered:
            kind = .recovery
        }
        let incident = candidate.incident
        // An incident from a build that only spelled sentences has no reason and
        // never will, so it keeps the one it was written with. Saying it in
        // another language is impossible; losing it would be worse.
        let sentence = incident.reason.map {
            RulePhrasebook.sentence(
                $0,
                measurements: incident.measurements,
                language: language,
                style: .telegramHTML
            )
        } ?? incident.message
        let header = TelegramPhrasebook.header(
            kind: candidate.kind,
            severity: RuleSeverity(rawValue: incident.severity) ?? .warning,
            language: language
        )
        // How long it lasted belongs to the message that ends it and to no other:
        // an opening has lasted nothing yet, and an update says how long the
        // condition has held, which is a different quantity.
        let lasted = candidate.kind == .recovered
            ? heldFor.map { " · " + TelegramPhrasebook.lasted($0, language: language) } ?? ""
            : ""
        let item = TelegramDeliveryItem(
            stableID: stableLifecycleID(candidate),
            kind: kind,
            incidentID: incident.id,
            chatID: chatID,
            text: "\(header) \(sentence)\(lasted)",
            // Only a lifecycle notification is marked up. The bot's own answers
            // quote directory names it does not escape, and a parse mode there
            // would turn one of them into markup.
            parseMode: incident.reason == nil ? nil : "HTML"
        )
        guard SQLiteTelegramStateStore.isValid(item) else {
            throw TelegramPersistenceError.invalidState
        }
        return item
    }

    /// A call about the limits of Claude or codex (task 446): the mark and
    /// the heading, then a line for each limit. Named by the call, so a call
    /// queued twice — the helper fell between the queue and its book — is one
    /// message.
    static func limitCall(
        _ call: LimitCall,
        chatID: Int64,
        language: AppLanguage.Resolved,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> TelegramDeliveryItem {
        let mark = switch call.kind {
        case .low: "🟠"
        case .critical: "🔴"
        case .reset: "🟢"
        }
        let lines = call.facts.map {
            RuleReason.escapedForHTML(RulePhrasebook.sentence(
                $0.reason, measurements: $0.measurements, language: language, now: now, calendar: calendar))
        }
        let digest = SHA256.hash(data: Data(call.id.utf8)).prefix(16)
        let item = TelegramDeliveryItem(
            stableID: "telegram.limit.v1." + digest.map { String(format: "%02x", $0) }.joined(),
            kind: .message,
            incidentID: nil,
            chatID: chatID,
            text: (["\(mark) <b>\(LimitPhrases.title(call, language: language))</b>"] + lines).joined(separator: "\n"),
            parseMode: "HTML"
        )
        guard SQLiteTelegramStateStore.isValid(item) else { throw TelegramPersistenceError.invalidState }
        return item
    }

    /// Deliberately built from the English sentence and not from the text that is
    /// sent: an owner who switches language would otherwise rename every
    /// transition still in the outbox and be sent all of them again.
    private static func stableLifecycleID(_ candidate: IncidentNotificationCandidate) -> String {
        let incident = candidate.incident
        let components = [
            candidate.kind.rawValue,
            incident.id,
            incident.ruleID,
            incident.severity,
            incident.status,
            incident.message,
            String(incident.openedAt.timeIntervalSince1970.bitPattern),
        ]
        let material = components.map { "\($0.utf8.count):\($0)" }.joined()
        let digest = SHA256.hash(data: Data(material.utf8)).prefix(16)
        return "telegram.incident.v1." + digest.map { String(format: "%02x", $0) }.joined()
    }
}

struct TelegramPersistentState: Codable, Equatable, Sendable {
    let version: Int
    let nextOffset: Int64
    let outbox: [TelegramDeliveryItem]
    let deliveredUpdateIDs: [Int64]

    init(
        version: Int = 1,
        nextOffset: Int64 = 0,
        outbox: [TelegramDeliveryItem] = [],
        deliveredUpdateIDs: [Int64] = []
    ) {
        self.version = version
        self.nextOffset = nextOffset
        self.outbox = outbox
        self.deliveredUpdateIDs = deliveredUpdateIDs
    }
}

protocol TelegramStatePersisting: Sendable {
    func load() async throws -> TelegramPersistentState
    func loadSnapshot() async throws -> TelegramPersistenceSnapshot
    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws
    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool
    func commitNextOffset(_ offset: Int64, deliveredUpdateIDs: [Int64]) async throws
    func commitNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool
}

struct TelegramPersistenceSnapshot: Equatable, Sendable {
    let state: TelegramPersistentState
    let generation: UInt64

    init(state: TelegramPersistentState, generation: UInt64) {
        self.state = state
        self.generation = generation
    }
}

extension TelegramStatePersisting {
    func loadSnapshot() async throws -> TelegramPersistenceSnapshot {
        TelegramPersistenceSnapshot(state: try await load(), generation: 0)
    }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool {
        try await replaceDeliveryState(
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
        return true
    }

    func commitNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64],
        ifGenerationMatches expectedGeneration: UInt64
    ) async throws -> Bool {
        try await commitNextOffset(offset, deliveredUpdateIDs: deliveredUpdateIDs)
        return true
    }
}


enum TelegramPersistenceError: Error, Equatable, LocalizedError, Sendable {
    case invalidState
    case droppedUnderPressure

    var errorDescription: String? {
        switch self {
        case .invalidState:
            "The Telegram delivery state is invalid."
        case .droppedUnderPressure:
            "The Telegram delivery queue is full and dropped this notification."
        }
    }
}

actor SQLiteTelegramStateStore: TelegramStatePersisting {
    static let offsetSettingsKey = "telegram.offset.v1"
    static let outboxSettingsKey = "telegram.outbox.v1"
    static let deliveredSettingsKey = "telegram.delivered-updates.v1"

    private struct OffsetMetadata: Codable {
        let version: Int
        let nextOffset: Int64
    }

    private struct OutboxMetadata: Codable {
        let version: Int
        let items: [TelegramDeliveryItem]
    }

    private struct DeliveredMetadata: Codable {
        let version: Int
        let updateIDs: [Int64]
    }

    private let connection: SQLiteConnection
    private let clock: @Sendable () -> Date

    init(
        connection: SQLiteConnection,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.connection = connection
        self.clock = clock
    }

    func load() async throws -> TelegramPersistentState {
        // Writes are atomic, so the read must be too: three separate statements can
        // straddle a commit and pair an old cursor with new acknowledgements, which
        // makes the poller replay updates it already handled.
        let rows = try await connection.rows(
            "SELECT key, value FROM settings WHERE key IN (?, ?, ?)",
            parameters: [
                .text(Self.offsetSettingsKey),
                .text(Self.outboxSettingsKey),
                .text(Self.deliveredSettingsKey),
            ]
        )
        var values: [String: String] = [:]
        for row in rows {
            guard case let .text(key)? = row["key"], case let .text(value)? = row["value"] else {
                continue
            }
            values[key] = value
        }
        let encodedOffset = values[Self.offsetSettingsKey]
        let encodedOutbox = values[Self.outboxSettingsKey]
        let encodedDelivered = values[Self.deliveredSettingsKey]
        let nextOffset: Int64
        if let encodedOffset {
            guard encodedOffset.utf8.count <= 1_024,
                  let data = encodedOffset.data(using: .utf8),
                  let metadata = try? JSONDecoder().decode(OffsetMetadata.self, from: data),
                  metadata.version == 1,
                  metadata.nextOffset >= 0 else {
                throw TelegramPersistenceError.invalidState
            }
            nextOffset = metadata.nextOffset
        } else {
            nextOffset = 0
        }
        let outbox: [TelegramDeliveryItem]
        if let encodedOutbox {
            guard encodedOutbox.utf8.count <= 512_000,
                  let data = encodedOutbox.data(using: .utf8),
                  let metadata = try? JSONDecoder().decode(OutboxMetadata.self, from: data),
                  metadata.version == 1,
                  metadata.items.count <= TelegramDeliveryQueue.capacity,
                  metadata.items.allSatisfy(Self.isValid) else {
                throw TelegramPersistenceError.invalidState
            }
            outbox = metadata.items
        } else {
            outbox = []
        }
        let deliveredUpdateIDs: [Int64]
        if let encodedDelivered {
            guard encodedDelivered.utf8.count <= 8_192,
                  let data = encodedDelivered.data(using: .utf8),
                  let metadata = try? JSONDecoder().decode(DeliveredMetadata.self, from: data),
                  metadata.version == 1,
                  Self.isValid(deliveredUpdateIDs: metadata.updateIDs) else {
                throw TelegramPersistenceError.invalidState
            }
            deliveredUpdateIDs = metadata.updateIDs
        } else {
            deliveredUpdateIDs = []
        }
        return TelegramPersistentState(
            nextOffset: nextOffset,
            outbox: outbox,
            deliveredUpdateIDs: deliveredUpdateIDs
        )
    }

    func replaceDeliveryState(
        outbox: [TelegramDeliveryItem],
        deliveredUpdateIDs: [Int64]
    ) async throws {
        guard outbox.count <= TelegramDeliveryQueue.capacity,
              outbox.allSatisfy(Self.isValid),
              Self.isValid(deliveredUpdateIDs: deliveredUpdateIDs) else {
            throw TelegramPersistenceError.invalidState
        }
        let outboxData = try JSONEncoder().encode(OutboxMetadata(version: 1, items: outbox))
        let deliveredData = try JSONEncoder().encode(DeliveredMetadata(
            version: 1,
            updateIDs: deliveredUpdateIDs
        ))
        try await write([
            try upsert(outboxData, key: Self.outboxSettingsKey),
            try upsert(deliveredData, key: Self.deliveredSettingsKey),
        ])
    }

    func commitNextOffset(
        _ offset: Int64,
        deliveredUpdateIDs: [Int64]
    ) async throws {
        guard offset >= 0, Self.isValid(deliveredUpdateIDs: deliveredUpdateIDs) else {
            throw TelegramPersistenceError.invalidState
        }
        let offsetData = try JSONEncoder().encode(OffsetMetadata(version: 1, nextOffset: offset))
        let deliveredData = try JSONEncoder().encode(DeliveredMetadata(
            version: 1,
            updateIDs: deliveredUpdateIDs
        ))
        try await write([
            try upsert(offsetData, key: Self.offsetSettingsKey),
            try upsert(deliveredData, key: Self.deliveredSettingsKey),
        ])
    }

    func replace(_ state: TelegramPersistentState) async throws {
        guard state.version == 1,
              state.nextOffset >= 0,
              Self.isValid(
                  outbox: state.outbox,
                  deliveredUpdateIDs: state.deliveredUpdateIDs
              ) else {
            throw TelegramPersistenceError.invalidState
        }
        let offsetData = try JSONEncoder().encode(OffsetMetadata(
            version: 1,
            nextOffset: state.nextOffset
        ))
        let outboxData = try JSONEncoder().encode(OutboxMetadata(
            version: 1,
            items: state.outbox
        ))
        let deliveredData = try JSONEncoder().encode(DeliveredMetadata(
            version: 1,
            updateIDs: state.deliveredUpdateIDs
        ))
        try await write([
            try upsert(offsetData, key: Self.offsetSettingsKey),
            try upsert(outboxData, key: Self.outboxSettingsKey),
            try upsert(deliveredData, key: Self.deliveredSettingsKey),
        ])
    }

    private func upsert(_ data: Data, key: String) throws -> SQLiteStatement {
        guard data.count <= 512_000, let encoded = String(data: data, encoding: .utf8) else {
            throw TelegramPersistenceError.invalidState
        }
        return SQLiteStatement(
            """
            INSERT INTO settings (key, value, updated_at) VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
            """,
            parameters: [
                .text(key),
                .text(encoded),
                .double(clock().timeIntervalSince1970),
            ]
        )
    }

    private func write(_ statements: [SQLiteStatement]) async throws {
        try await connection.executeTransaction(statements)
    }

    fileprivate static func isValid(_ item: TelegramDeliveryItem) -> Bool {
        let callbackValues = [item.confirmCallbackData, item.cancelCallbackData].compactMap { $0 }
        return !item.stableID.isEmpty && item.stableID.utf8.count <= 128
            && !item.text.isEmpty && item.text.utf8.count <= 4_096
            && item.incidentID?.utf8.count ?? 0 <= 128
            && (item.sourceUpdateID.map { $0 >= 0 } ?? true)
            && (callbackValues.isEmpty || callbackValues.count == 2)
            && callbackValues.allSatisfy {
                (1...64).contains($0.utf8.count)
                    && $0.unicodeScalars.allSatisfy {
                        $0.isASCII && (0x21...0x7E).contains($0.value)
                    }
            }
    }

    static func isValid(deliveredUpdateIDs: [Int64]) -> Bool {
        deliveredUpdateIDs.count <= TelegramDeliveryQueue.deliveredUpdateCapacity
            && deliveredUpdateIDs.allSatisfy { $0 >= 0 }
            && Set(deliveredUpdateIDs).count == deliveredUpdateIDs.count
    }

    static func isValid(outbox: [TelegramDeliveryItem], deliveredUpdateIDs: [Int64]) -> Bool {
        outbox.count <= TelegramDeliveryQueue.capacity
            && outbox.allSatisfy(Self.isValid)
            && Self.isValid(deliveredUpdateIDs: deliveredUpdateIDs)
    }
}

protocol TelegramDeliverySending: Sendable {
    func send(_ item: TelegramDeliveryItem) async throws
}

actor TelegramDeliveryQueue {
    static let capacity = 100
    /// A head the API keeps rejecting — a blocked bot, a chat the new bot cannot
    /// reach — would otherwise be retried forever and hold everything behind it.
    /// Only a refusal counts: while there is no word from Telegram
    /// (`TelegramAPIError.unavailable`) the head waits, however long it takes.
    static let maximumDeliveryAttempts = 5
    // Recovery can safely union one full persistent set with one full bounded-memory set.
    // Tombstones are never evicted before their update offset commits.
    static let deliveredUpdateCapacity = capacity * 2

    private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "telegram")

    private let persistence: any TelegramStatePersisting
    private var outbox: [TelegramDeliveryItem] = []
    private var nextOffset: Int64 = 0
    private var deliveredUpdateIDs: Set<Int64> = []
    private var isLoaded = false
    /// Failures of either sort since a send last got through; the pause before
    /// the next one grows with it.
    private var consecutiveDeliveryFailures = 0
    /// How many times Telegram refused the item `failingHeadID` names.
    private var headRefusals = 0
    private var droppedCount = 0
    private var failingHeadID: String?
    private var loadedPersistenceGeneration: UInt64?
    private var persistenceGateHeld = false
    private var persistenceWaiters: [CheckedContinuation<Void, Never>] = []
    private var offsetCommitGateHeld = false
    private var offsetCommitWaiters: [CheckedContinuation<Void, Never>] = []
    private var isDelivering = false

    init(persistence: any TelegramStatePersisting) {
        self.persistence = persistence
    }

    @discardableResult
    func enqueue(_ item: TelegramDeliveryItem) async throws -> Bool {
        await acquirePersistenceGate()
        defer { releasePersistenceGate() }
        while true {
            try Task.checkCancellation()
            try await ensureLoadedWhileHoldingGate()
            guard SQLiteTelegramStateStore.isValid(item),
                  let persistenceGeneration = loadedPersistenceGeneration else {
                throw TelegramPersistenceError.invalidState
            }
            if outbox.contains(where: { $0.stableID == item.stableID }) { return false }
            if let sourceUpdateID = item.sourceUpdateID,
               deliveredUpdateIDs.contains(sourceUpdateID) { return false }
            // The same words again are a repeat only right after themselves: an
            // incident that ended and came back says what it said the first
            // time, and the all-clear between them must not be the last word.
            if item.kind != .message,
               let latest = outbox.last(where: {
                   $0.kind != .message
                       && $0.incidentID == item.incidentID
                       && $0.chatID == item.chatID
               }),
               latest.kind == item.kind, latest.text == item.text {
                return false
            }
            var candidate = outbox
            candidate.append(item)
            let beforeCompaction = candidate.count
            Self.compactToCapacity(&candidate)
            let evicted = beforeCompaction - candidate.count
            droppedCount += evicted
            let persisted = try await persistence.replaceDeliveryState(
                outbox: candidate,
                deliveredUpdateIDs: deliveredUpdateIDs.sorted(),
                ifGenerationMatches: persistenceGeneration
            )
            guard persisted else {
                isLoaded = false
                continue
            }
            outbox = candidate
            if evicted > 0 {
                Self.log.error("queue full, dropped \(evicted, privacy: .public) unsent")
            }
            guard candidate.contains(where: { $0.stableID == item.stableID }) else {
                // Compaction can evict the very item just appended, together with the
                // rest of its incident chain. Saying "accepted" would let the caller
                // retire the durable copy of a notification nobody will ever send.
                throw TelegramPersistenceError.droppedUnderPressure
            }
            return true
        }
    }

    func deliveryFailureStreak() -> Int {
        consecutiveDeliveryFailures
    }

    /// Notifications discarded by capacity compaction or by the attempt limit.
    func droppedUnderPressure() -> Int { droppedCount }

    private func recordRefusal(of head: TelegramDeliveryItem) async {
        if failingHeadID == head.stableID {
            headRefusals += 1
        } else {
            failingHeadID = head.stableID
            headRefusals = 1
        }
        // Telegram answers, so an outage before this no longer sets the pause.
        consecutiveDeliveryFailures = headRefusals
        guard headRefusals >= Self.maximumDeliveryAttempts else { return }
        await acquirePersistenceGate()
        defer { releasePersistenceGate() }
        guard let generation = loadedPersistenceGeneration,
              let index = outbox.firstIndex(where: { $0.stableID == head.stableID }) else {
            return
        }
        var remaining = outbox
        remaining.remove(at: index)
        guard let persisted = try? await persistence.replaceDeliveryState(
            outbox: remaining,
            deliveredUpdateIDs: deliveredUpdateIDs.sorted(),
            ifGenerationMatches: generation
        ), persisted else {
            isLoaded = false
            return
        }
        outbox = remaining
        droppedCount += 1
        failingHeadID = nil
        headRefusals = 0
        consecutiveDeliveryFailures = 0
        Self.log.error(
            "dropped \(head.kind.rawValue, privacy: .public): refused \(Self.maximumDeliveryAttempts, privacy: .public) times"
        )
    }

    func requestedOffset() async throws -> Int64 {
        await acquirePersistenceGate()
        defer { releasePersistenceGate() }
        try Task.checkCancellation()
        try await ensureLoadedWhileHoldingGate()
        return nextOffset
    }

    func commitNextOffset(_ offset: Int64) async throws {
        await acquireOffsetCommitGate()
        defer { releaseOffsetCommitGate() }
        var reconciledGeneration = false
        while true {
            try Task.checkCancellation()
            await acquirePersistenceGate()
            let persistenceGeneration: UInt64
            let retained: [Int64]
            do {
                try await ensureLoadedWhileHoldingGate()
                if offset < nextOffset {
                    if reconciledGeneration {
                        releasePersistenceGate()
                        return
                    }
                    throw TelegramPersistenceError.invalidState
                }
                guard let generation = loadedPersistenceGeneration else {
                    throw TelegramPersistenceError.invalidState
                }
                persistenceGeneration = generation
                retained = deliveredUpdateIDs.filter { $0 >= offset }.sorted()
            } catch {
                releasePersistenceGate()
                throw error
            }
            releasePersistenceGate()

            let persisted = try await persistence.commitNextOffset(
                offset,
                deliveredUpdateIDs: retained,
                ifGenerationMatches: persistenceGeneration
            )

            await acquirePersistenceGate()
            do {
                isLoaded = false
                try await ensureLoadedWhileHoldingGate()
                if persisted {
                    guard nextOffset >= offset else {
                        throw TelegramPersistenceError.invalidState
                    }
                    releasePersistenceGate()
                    return
                }
                reconciledGeneration = true
            } catch {
                releasePersistenceGate()
                throw error
            }
            releasePersistenceGate()
        }
    }

    func pending() async throws -> [TelegramDeliveryItem] {
        await acquirePersistenceGate()
        defer { releasePersistenceGate() }
        try Task.checkCancellation()
        try await ensureLoadedWhileHoldingGate()
        return outbox
    }

    func deliver(using sender: any TelegramDeliverySending) async throws {
        guard !isDelivering else { return }
        isDelivering = true
        defer { isDelivering = false }

        await acquirePersistenceGate()
        do {
            try Task.checkCancellation()
            try await ensureLoadedWhileHoldingGate()
        } catch {
            releasePersistenceGate()
            throw error
        }
        releasePersistenceGate()

        while true {
            await acquirePersistenceGate()
            let head: TelegramDeliveryItem?
            do {
                try Task.checkCancellation()
                try await ensureLoadedWhileHoldingGate()
                head = outbox.first
            } catch {
                releasePersistenceGate()
                throw error
            }
            releasePersistenceGate()
            guard let head else { return }
            do {
                try await sender.send(head)
                consecutiveDeliveryFailures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch TelegramAPIError.unavailable {
                consecutiveDeliveryFailures += 1
                return
            } catch {
                await recordRefusal(of: head)
                return
            }
            var reconciledGeneration = false
            while true {
                await acquirePersistenceGate()
                do {
                    try Task.checkCancellation()
                    let priorGeneration = loadedPersistenceGeneration
                    try await ensureLoadedWhileHoldingGate()
                    if priorGeneration != loadedPersistenceGeneration {
                        reconciledGeneration = true
                    }
                    guard let sentIndex = outbox.firstIndex(where: {
                        $0 == head
                    }) else {
                        let sourceWasReconciled = head.sourceUpdateID.map {
                            $0 < nextOffset || deliveredUpdateIDs.contains($0)
                        } ?? false
                        if reconciledGeneration || sourceWasReconciled {
                            releasePersistenceGate()
                            break
                        }
                        throw TelegramPersistenceError.invalidState
                    }
                    guard let persistenceGeneration = loadedPersistenceGeneration else {
                        throw TelegramPersistenceError.invalidState
                    }
                    var remaining = outbox
                    remaining.remove(at: sentIndex)
                    var completed = deliveredUpdateIDs
                    if let sourceUpdateID = head.sourceUpdateID,
                       sourceUpdateID >= nextOffset {
                        completed.insert(sourceUpdateID)
                    }
                    let persisted = try await persistence.replaceDeliveryState(
                        outbox: remaining,
                        deliveredUpdateIDs: completed.sorted(),
                        ifGenerationMatches: persistenceGeneration
                    )
                    guard persisted else {
                        isLoaded = false
                        reconciledGeneration = true
                        releasePersistenceGate()
                        continue
                    }
                    outbox = remaining
                    deliveredUpdateIDs = completed
                } catch {
                    releasePersistenceGate()
                    throw error
                }
                releasePersistenceGate()
                break
            }
        }
    }

    private func ensureLoadedWhileHoldingGate() async throws {
        let snapshot = try await persistence.loadSnapshot()
        if isLoaded, loadedPersistenceGeneration == snapshot.generation { return }
        let state = snapshot.state
        guard state.version == 1,
              state.nextOffset >= 0,
              SQLiteTelegramStateStore.isValid(
                  outbox: state.outbox,
                  deliveredUpdateIDs: state.deliveredUpdateIDs
              ) else {
            throw TelegramPersistenceError.invalidState
        }
        outbox = state.outbox
        nextOffset = state.nextOffset
        deliveredUpdateIDs = Set(state.deliveredUpdateIDs)
        isLoaded = true
        loadedPersistenceGeneration = snapshot.generation
    }

    private func acquirePersistenceGate() async {
        if !persistenceGateHeld {
            persistenceGateHeld = true
            return
        }
        await withCheckedContinuation { continuation in
            persistenceWaiters.append(continuation)
        }
    }

    private func releasePersistenceGate() {
        if persistenceWaiters.isEmpty {
            persistenceGateHeld = false
        } else {
            persistenceWaiters.removeFirst().resume()
        }
    }

    private func acquireOffsetCommitGate() async {
        if !offsetCommitGateHeld {
            offsetCommitGateHeld = true
            return
        }
        await withCheckedContinuation { continuation in
            offsetCommitWaiters.append(continuation)
        }
    }

    private func releaseOffsetCommitGate() {
        if offsetCommitWaiters.isEmpty {
            offsetCommitGateHeld = false
        } else {
            offsetCommitWaiters.removeFirst().resume()
        }
    }

    static func compactToCapacity(_ items: inout [TelegramDeliveryItem]) {
        while items.count > capacity {
            guard let oldest = items.first else { return }
            if oldest.kind != .message,
               let incidentID = oldest.incidentID,
               oldest.kind == .opening {
                items.removeAll { $0.incidentID == incidentID && $0.kind != .message }
            } else {
                items.removeFirst()
            }
        }
    }
}
