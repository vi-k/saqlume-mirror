import Foundation
import XCTest

@testable import SaqlumeCore

/// The order in which one Telegram update is offered to the four things that
/// might want it.
///
/// The router and the binding are each covered closely on their own. What was
/// not covered is this composition, and the composition is where the rules live:
/// an unbound chat sending a code is served before anything is authorised, an
/// update nobody authorised produces no action at all, and a stop never happens
/// here — it is turned into something the owner still has to confirm.
final class LiveTelegramProcessorTests: XCTestCase {
    func testAnUpdateNobodyAuthorisedProducesNoActionButIsRecorded() async throws {
        let events = RecordedSecurityEvents()
        let processor = makeProcessor(securityEvents: events)

        let outcome = try await processor.process(update: message(text: "/status", from: 99))

        // Not an error and not a reply: a stranger learns nothing, not even that
        // they were refused. It is written down all the same.
        let categories = await events.categories()
        XCTAssertEqual(outcome.action, .none)
        XCTAssertNil(outcome.acceptedCallbackQueryID)
        XCTAssertEqual(categories, ["telegram_unauthorized"])
    }

    /// Refusing quietly and refusing without a trace are different things. With
    /// nowhere to write the attempt down the router fails closed rather than
    /// dropping it, and this is the case that says so.
    func testAnUnauthorisedUpdateIsRefusedRatherThanDroppedWhenItCannotBeRecorded() async throws {
        let processor = makeProcessor(securityEvents: nil)

        try await assertThrowsAsync {
            _ = try await processor.process(update: message(text: "/status", from: 99))
        }
    }

    func testTheBindingCodeIsServedBeforeAnythingIsAuthorised() async throws {
        let store = MemoryTelegramBindingStore()
        let coordinator = TelegramBindingCoordinator(
            store: store,
            randomBytes: { count in Array(repeating: 7, count: count) },
            clock: { Date(timeIntervalSince1970: 1_777_000_000) }
        )
        let challenge = try await coordinator.beginBinding()
        let processor = makeProcessor(binding: coordinator, store: store)

        // Nothing is bound yet, so authorisation would refuse this sender —
        // which is exactly why the code has to be read first.
        let outcome = try await processor.process(
            update: message(text: challenge.displayCode, from: 55, chat: 66)
        )

        XCTAssertEqual(outcome.action, .message("saqlume Telegram binding completed."))
        let bound = try await store.binding()
        XCTAssertEqual(bound?.chatID, 66)
        XCTAssertEqual(bound?.senderUserID, 55)
    }

    /// Stopping a tree is the one thing Saqlume does that cannot be taken back,
    /// and a message is not a confirmation. The processor hands the request to
    /// whatever prepares a challenge and returns that instead.
    func testAStopCommandBecomesAChallengeRatherThanAStop() async throws {
        let store = MemoryTelegramBindingStore()
        try await store.setBinding(TelegramBinding(chatID: 66, senderUserID: 55))
        let asked = AskedForStop()
        let processor = makeProcessor(
            store: store,
            prepareStop: { sessionID, identity in
                await asked.record(sessionID: sessionID, senderUserID: identity.senderUserID)
                return .message("Confirm stopping \(sessionID)?")
            }
        )

        let outcome = try await processor.process(
            update: message(text: "/stop session-7", from: 55, chat: 66)
        )

        XCTAssertEqual(outcome.action, .message("Confirm stopping session-7?"))
        let recorded = await asked.values()
        XCTAssertEqual(recorded?.sessionID, "session-7")
        XCTAssertEqual(
            recorded?.senderUserID, 55,
            "the challenge was prepared for someone other than the sender"
        )
    }

    private func makeProcessor(
        binding: TelegramBindingCoordinator? = nil,
        store: MemoryTelegramBindingStore = MemoryTelegramBindingStore(),
        securityEvents: (any TelegramSecurityEventPersisting)? = RecordedSecurityEvents(),
        prepareStop: @escaping @Sendable (String, TelegramIdentity) async -> BotAction = { _, _ in
            .none
        }
    ) -> LiveTelegramProcessor {
        let shared = LiveHelperSharedState()
        return LiveTelegramProcessor(
            router: TelegramCommandRouter(
                provider: LiveTelegramDataProvider(shared: shared, language: { .en }),
                bindingStore: store,
                securityEvents: securityEvents
            ),
            binding: binding ?? TelegramBindingCoordinator(
                store: store,
                randomBytes: { count in Array(repeating: 7, count: count) },
                clock: { Date(timeIntervalSince1970: 1_777_000_000) }
            ),
            prepareStop: prepareStop,
            handleCallback: { _, _ in nil }
        )
    }

    private func message(text: String, from senderUserID: Int64, chat chatID: Int64 = 66)
        -> TelegramUpdate {
        TelegramUpdate(
            updateID: 1,
            message: TelegramMessage(
                messageID: 1,
                sender: TelegramUser(id: senderUserID),
                chat: TelegramChat(id: chatID, type: .private),
                text: text,
                entities: [.init(type: "bot_command", offset: 0, length: 5)]
            )
        )
    }
}

private actor MemoryTelegramBindingStore: TelegramBindingStoring {
    private var value: TelegramBinding?
    func setBinding(_ binding: TelegramBinding) throws { value = binding }
    func binding() throws -> TelegramBinding? { value }
    func removeBinding() throws { value = nil }
}

private actor RecordedSecurityEvents: TelegramSecurityEventPersisting {
    private var recorded: [TelegramSecurityEvent] = []
    func record(_ event: TelegramSecurityEvent) throws { recorded.append(event) }
    func categories() -> [String] { recorded.map(\.category) }
}

private actor AskedForStop {
    private var recorded: (sessionID: String, senderUserID: Int64)?
    func record(sessionID: String, senderUserID: Int64) { recorded = (sessionID, senderUserID) }
    func values() -> (sessionID: String, senderUserID: Int64)? { recorded }
}
