import Foundation
import XCTest
@testable import SaqlumeCore

final class TelegramCommandRouterTests: XCTestCase {
    private let identity = TelegramIdentity(chatID: -4_000_000_001, senderUserID: 5_000_000_001)

    func testRoutesEveryAllowedCommandAndStopRemainsAnIntent() async {
        let provider = FixtureTelegramProvider()
        let router = TelegramCommandRouter(provider: provider, expectedBotUsername: "saqlume_bot")
        let cases: [(String, BotAction)] = [
            ("/status", .message("Status fixture")),
            ("/agents@saqlume_bot", .message("Agents fixture")),
            ("/history", .message("History fixture")),
            ("/processes session-42", .message("Processes session-42")),
            ("/stop session-42", .stop(sessionID: "session-42", identity: identity)),
        ]

        for (text, expected) in cases {
            let update = AuthorizedUpdate.message(
                updateID: 40,
                identity: identity,
                text: text,
                commandUTF16Length: text.split(separator: " ")[0].utf16.count
            )
            let action = await router.handle(update: update)
            XCTAssertEqual(action, expected)
        }
        let stopCount = await provider.stopSideEffectCount()
        XCTAssertEqual(stopCount, 0)
    }

    func testRejectsUnknownCommandsArgumentsBadBotNamesAndNonTokenSessionsWithoutEcho() async {
        let router = TelegramCommandRouter(
            provider: FixtureTelegramProvider(),
            expectedBotUsername: "saqlume_bot"
        )
        let cases = [
            "/unknown",
            "/status extra",
            "/agents ",
            "/history@other_bot",
            "/processes",
            "/processes two args",
            "/processes ../private/path",
            "/stop",
            "/stop session-42 extra",
            " /status",
            "/STATUS",
        ]

        for text in cases {
            let update = AuthorizedUpdate.message(
                updateID: 41,
                identity: identity,
                text: text,
                commandUTF16Length: text.split(separator: " ").first?.utf16.count ?? 0
            )
            let action = await router.handle(update: update)
            XCTAssertEqual(action, .none)
            XCTAssertFalse(String(describing: action).contains(text))
        }
    }

    func testRejectsMalformedEntitiesAndTextWithoutRetainingIt() async {
        let router = TelegramCommandRouter(provider: FixtureTelegramProvider())
        let canary = "TAINT_MESSAGE_TEXT"
        let cases = [
            AuthorizedUpdate(
                updateID: 1,
                identity: identity,
                content: .message(text: "/status \(canary)", entities: [])
            ),
            AuthorizedUpdate(
                updateID: 2,
                identity: identity,
                content: .message(
                    text: "/status \(canary)",
                    entities: [.init(type: "bot_command", offset: 1, length: 7)]
                )
            ),
            AuthorizedUpdate(
                updateID: 3,
                identity: identity,
                content: .message(
                    text: "/status \(canary)",
                    entities: [.init(type: "bot_command", offset: 0, length: 6)]
                )
            ),
        ]

        for update in cases {
            let action = await router.handle(update: update)
            XCTAssertEqual(action, .none)
            XCTAssertFalse(String(describing: action).contains(canary))
        }
    }

    func testProviderFailuresProduceOnlyBoundedGenericEnglishResponse() async {
        let router = TelegramCommandRouter(provider: FixtureTelegramProvider(fails: true))
        let update = AuthorizedUpdate.message(
            updateID: 3,
            identity: identity,
            text: "/status",
            commandUTF16Length: 7
        )

        let action = await router.handle(update: update)

        XCTAssertEqual(action, .message("Unable to retrieve data right now."))
        XCTAssertLessThan(String(describing: action).utf8.count, 256)
    }

    func testUnauthorizedMessageAndCallbackAreNoOpWithContentFreeStableAudit() async throws {
        let bindingStore = RouterBindingStore(binding: TelegramBinding(
            chatID: identity.chatID,
            senderUserID: identity.senderUserID
        ))
        let audits = RecordingSecurityEvents()
        let router = TelegramCommandRouter(
            provider: FixtureTelegramProvider(),
            bindingStore: bindingStore,
            securityEvents: audits,
            clock: { Date(timeIntervalSince1970: 1_787_299_200) }
        )
        let message = TelegramUpdate.messageFixture(
            updateID: 70,
            chatID: identity.chatID,
            senderUserID: identity.senderUserID + 1,
            text: "/stop TAINT_SESSION"
        )
        let callback = TelegramUpdate.callbackFixture(
            updateID: 71,
            chatID: identity.chatID,
            senderUserID: identity.senderUserID + 1,
            data: "TAINT_CALLBACK_PAYLOAD"
        )

        let messageAction = try await router.handle(update: message)
        let callbackAction = try await router.handle(update: callback)
        XCTAssertEqual(messageAction, .none)
        XCTAssertEqual(callbackAction, .none)
        let recorded = await audits.values()

        XCTAssertEqual(recorded.map(\.id), [
            "telegram.security.unauthorized.70",
            "telegram.security.unauthorized.71",
        ])
        XCTAssertEqual(recorded.map(\.category), ["telegram_unauthorized", "telegram_unauthorized"])
        XCTAssertEqual(Set(recorded.map(\.occurredAt)), [Date(timeIntervalSince1970: 1_787_299_200)])
        let encoded = String(decoding: try JSONEncoder().encode(recorded), as: UTF8.self)
        for canary in ["TAINT_SESSION", "TAINT_CALLBACK_PAYLOAD", "/stop"] {
            XCTAssertFalse(encoded.contains(canary))
        }
    }

    func testCallbackRegistryUsesOpaqueBoundOneUseExpiryDataWithinTelegramLimit() async throws {
        let clock = MutableRouterClock(Date(timeIntervalSince1970: 1_787_299_200))
        let registry = TelegramCallbackRegistry(
            randomBytes: { _ in Array(UInt8(0)...UInt8(15)) },
            clock: clock.now
        )
        let expiresAt = clock.now().addingTimeInterval(120)
        let data = try await registry.issue(
            sessionID: "session-sensitive-42",
            identity: identity,
            expiresAt: expiresAt
        )

        XCTAssertTrue((1...64).contains(data.utf8.count))
        XCTAssertFalse(data.contains("session-sensitive-42"))
        XCTAssertFalse(data.contains("/"))
        let wrongIdentityResult = await registry.consume(data: data, identity: TelegramIdentity(
            chatID: identity.chatID,
            senderUserID: identity.senderUserID + 1
        ))
        let consumed = await registry.consume(data: data, identity: identity)
        let replayed = await registry.consume(data: data, identity: identity)
        XCTAssertNil(wrongIdentityResult)
        XCTAssertEqual(consumed, "session-sensitive-42")
        XCTAssertNil(replayed)

        let cancellation = try await registry.issueCancellation(
            sessionID: "challenge-sensitive-42",
            identity: identity,
            expiresAt: expiresAt
        )
        XCTAssertTrue(cancellation.hasPrefix("0."))
        XCTAssertFalse(cancellation.contains("challenge-sensitive-42"))
        let wrongAction = await registry.consume(data: cancellation, identity: identity)
        let cancelled = await registry.consumeCancellation(data: cancellation, identity: identity)
        XCTAssertNil(wrongAction)
        XCTAssertEqual(cancelled, "challenge-sensitive-42")

        let second = try await registry.issue(
            sessionID: "session-expired",
            identity: identity,
            expiresAt: expiresAt
        )
        clock.set(expiresAt)
        let expired = await registry.consume(data: second, identity: identity)
        XCTAssertNil(expired)
    }

    func testSQLiteSecurityAuditIsDurableAndIdempotentWithoutContent() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("telegram-audit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = try SQLiteConnection(at: root.appendingPathComponent("audit.sqlite3"))
        try await SchemaMigrator(connection: connection).migrate()
        let store = SQLiteTelegramSecurityEventStore(connection: connection)
        let event = TelegramSecurityEvent(
            id: "telegram.security.unauthorized.88",
            category: "telegram_unauthorized",
            occurredAt: Date(timeIntervalSince1970: 1_787_299_200)
        )

        try await store.record(event)
        try await store.record(event)
        let rows = try await connection.rows("SELECT id, type, occurred_at FROM events")

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["id"], .text("telegram.security.unauthorized.88"))
        XCTAssertEqual(rows.first?["type"], .text("telegram_unauthorized"))
        XCTAssertEqual(rows.first?["occurred_at"], .double(1_787_299_200))
        await connection.close()
    }

    func testRawUnauthorizedUpdateCannotSucceedWithoutDurableAuditSink() async {
        let router = TelegramCommandRouter(
            provider: FixtureTelegramProvider(),
            bindingStore: RouterBindingStore(binding: nil)
        )
        let update = TelegramUpdate.messageFixture(
            updateID: 89,
            chatID: identity.chatID,
            senderUserID: identity.senderUserID,
            text: "/status"
        )

        do {
            _ = try await router.handle(update: update)
            XCTFail("Expected missing durable audit to keep the update retryable")
        } catch {
            XCTAssertEqual(error as? TelegramRoutingError, .auditUnavailable)
        }
    }
}

private actor FixtureTelegramProvider: TelegramCommandDataProviding {
    private let fails: Bool
    private var stops = 0
    init(fails: Bool = false) { self.fails = fails }
    func status() throws -> String { if fails { throw FixtureRouterError.failed }; return "Status fixture" }
    func agents() throws -> String { if fails { throw FixtureRouterError.failed }; return "Agents fixture" }
    func history() throws -> String { if fails { throw FixtureRouterError.failed }; return "History fixture" }
    func processes(sessionID: String) throws -> String {
        if fails { throw FixtureRouterError.failed }
        return "Processes \(sessionID)"
    }
    func stopSideEffectCount() -> Int { stops }
}

private enum FixtureRouterError: Error { case failed }

private actor RouterBindingStore: TelegramBindingStoring {
    private var value: TelegramBinding?
    init(binding: TelegramBinding?) { value = binding }
    func setBinding(_ binding: TelegramBinding) throws { value = binding }
    func binding() throws -> TelegramBinding? { value }
    func removeBinding() throws { value = nil }
}

private actor RecordingSecurityEvents: TelegramSecurityEventPersisting {
    private var events: [TelegramSecurityEvent] = []
    func record(_ event: TelegramSecurityEvent) throws { events.append(event) }
    func values() -> [TelegramSecurityEvent] { events }
}

private final class MutableRouterClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { lock.withLock { value } }
    func set(_ value: Date) { lock.withLock { self.value = value } }
}

private extension TelegramUpdate {
    static func messageFixture(
        updateID: Int64,
        chatID: Int64,
        senderUserID: Int64,
        text: String
    ) -> TelegramUpdate {
        TelegramUpdate(
            updateID: updateID,
            message: TelegramMessage(
                messageID: 1,
                sender: TelegramUser(id: senderUserID),
                chat: TelegramChat(id: chatID, type: .private),
                text: text,
                entities: [.init(type: "bot_command", offset: 0, length: 5)]
            )
        )
    }

    static func callbackFixture(
        updateID: Int64,
        chatID: Int64,
        senderUserID: Int64,
        data: String
    ) -> TelegramUpdate {
        TelegramUpdate(
            updateID: updateID,
            callbackQuery: TelegramCallbackQuery(
                id: "callback-\(updateID)",
                sender: TelegramUser(id: senderUserID),
                message: TelegramMessage(
                    messageID: 1,
                    sender: nil,
                    chat: TelegramChat(id: chatID, type: .private)
                ),
                data: data
            )
        )
    }
}
