import Foundation
#if canImport(Security)
import Security
#endif
import XCTest
@testable import SaqlumeCore

final class TelegramBindingTests: XCTestCase {
    func testKeychainTokenRoundTripUsesDeviceLocalAfterLoginAccessibility() throws {
        let client = RecordingKeychainClient()
        let store = KeychainStore(client: client, service: "app.saqlume.tests")

        try store.setToken("123456:fixture-token-value_ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let read = try store.token()
        try store.removeToken()

        XCTAssertEqual(read, "123456:fixture-token-value_ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        XCTAssertNil(try store.token())
        XCTAssertEqual(client.lastSet?.account, "telegram.bot-token.v1")
        XCTAssertEqual(client.lastSet?.accessibility, .afterFirstUnlockThisDeviceOnly)
        XCTAssertEqual(client.lastSet?.synchronizable, false)
    }

    func testKeychainErrorsAreSanitizedAndNeverContainSecret() {
        let canary = "123456:TAINT_SECRET_CANARY_ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        let client = RecordingKeychainClient(failure: .operationFailed)
        let store = KeychainStore(client: client, service: "app.saqlume.tests")

        XCTAssertThrowsError(try store.setToken(canary)) { error in
            XCTAssertEqual(error as? KeychainStoreError, .operationFailed)
            XCTAssertFalse(String(describing: error).contains(canary))
            XCTAssertFalse((error as? LocalizedError)?.errorDescription?.contains(canary) ?? false)
        }
    }

    func testKeychainBindingRoundTripAndRemovalUseTheSameDeviceLocalPolicy() async throws {
        let client = RecordingKeychainClient()
        let store = KeychainStore(client: client, service: "app.saqlume.tests")
        let binding = TelegramBinding(chatID: Int64.min + 20, senderUserID: Int64.max - 20)

        try await store.setBinding(binding)
        let read = try await store.binding()
        try await store.removeBinding()
        let removed = try await store.binding()

        XCTAssertEqual(read, binding)
        XCTAssertNil(removed)
        XCTAssertEqual(client.lastSet?.account, "telegram.owner-binding.v1")
        XCTAssertEqual(client.lastSet?.accessibility, .afterFirstUnlockThisDeviceOnly)
        XCTAssertEqual(client.lastSet?.synchronizable, false)
    }

    func testBindingCodeUsesExactly128BitsAndReadableCanonicalGroups() async throws {
        let store = MemoryBindingStore()
        let bytes = Array(UInt8(0)...UInt8(15))
        let generator = RecordingRandomGenerator(bytes: bytes)
        let now = Date(timeIntervalSince1970: 1_787_299_200)
        let coordinator = TelegramBindingCoordinator(
            store: store,
            randomBytes: generator.bytes,
            clock: { now }
        )

        let challenge = try await coordinator.beginBinding()

        XCTAssertEqual(generator.requestedCounts, [16])
        XCTAssertEqual(challenge.displayCode, "00010203-04050607-08090A0B-0C0D0E0F")
        XCTAssertEqual(challenge.expiresAt, now.addingTimeInterval(600))
    }

    func testBindingIsPrivateChatOnlyOneUseAndExpiresAtExactBoundary() async throws {
        let clock = MutableBindingClock(Date(timeIntervalSince1970: 1_787_299_200))
        let store = MemoryBindingStore()
        let coordinator = TelegramBindingCoordinator(
            store: store,
            randomBytes: { _ in Array(repeating: 0xAB, count: 16) },
            clock: clock.now
        )
        let challenge = try await coordinator.beginBinding()

        let groupAttempt = try await coordinator.consume(
            displayCode: challenge.displayCode,
            chatID: -4_000_000_001,
            senderUserID: 5_000_000_001,
            chatType: .group
        )
        let accepted = try await coordinator.consume(
            displayCode: challenge.displayCode.lowercased(),
            chatID: -4_000_000_001,
            senderUserID: 5_000_000_001,
            chatType: .private
        )
        let replay = try await coordinator.consume(
            displayCode: challenge.displayCode,
            chatID: -4_000_000_001,
            senderUserID: 5_000_000_001,
            chatType: .private
        )
        XCTAssertFalse(groupAttempt)
        XCTAssertTrue(accepted)
        XCTAssertFalse(replay)

        _ = try await coordinator.beginBinding()
        clock.set(challenge.expiresAt)
        let expired = try await coordinator.consume(
            displayCode: challenge.displayCode,
            chatID: 1,
            senderUserID: 2,
            chatType: .private
        )
        XCTAssertFalse(expired)
    }

    func testMalformedAndNonASCIILookalikeCodesNeverBind() async throws {
        let store = MemoryBindingStore()
        let coordinator = TelegramBindingCoordinator(
            store: store,
            randomBytes: { _ in Array(UInt8(0)...UInt8(15)) },
            clock: { Date(timeIntervalSince1970: 1_787_299_200) }
        )
        let challenge = try await coordinator.beginBinding()
        let cases = [
            challenge.displayCode.dropLast().description,
            challenge.displayCode + "0",
            challenge.displayCode.replacingOccurrences(of: "-", with: " "),
            challenge.displayCode.replacingOccurrences(of: "A", with: "А"),
            "00010203-04050607-08090A0B-0C0D0E0G",
        ]

        for value in cases {
            let accepted = try await coordinator.consume(
                displayCode: value,
                chatID: 11,
                senderUserID: 12,
                chatType: .private
            )
            XCTAssertFalse(accepted)
        }
        let binding = try await store.binding()
        XCTAssertNil(binding)
    }

    func testConcurrentConsumptionCanCommitBindingOnlyOnce() async throws {
        let store = MemoryBindingStore()
        let coordinator = TelegramBindingCoordinator(
            store: store,
            randomBytes: { _ in Array(repeating: 0xCD, count: 16) },
            clock: { Date(timeIntervalSince1970: 1_787_299_200) }
        )
        let challenge = try await coordinator.beginBinding()

        let results = try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<24 {
                group.addTask {
                    try await coordinator.consume(
                        displayCode: challenge.displayCode,
                        chatID: Int64.max - 4,
                        senderUserID: Int64.max - 3,
                        chatType: .private
                    )
                }
            }
            var values: [Bool] = []
            for try await value in group { values.append(value) }
            return values
        }

        XCTAssertEqual(results.filter { $0 }.count, 1)
        let binding = try await store.binding()
        XCTAssertEqual(binding, TelegramBinding(
            chatID: Int64.max - 4,
            senderUserID: Int64.max - 3
        ))
    }

    func testAuthorizationRequiresBothSigned64BitIdentifiersAndPrivateChat() async throws {
        let binding = TelegramBinding(chatID: Int64.min + 10, senderUserID: Int64.max - 10)
        let store = MemoryBindingStore(binding: binding)
        let authorizer = TelegramBindingAuthorizer(store: store)

        let exact = try await authorizer.isAuthorized(
            chatID: binding.chatID,
            senderUserID: binding.senderUserID,
            chatType: .private
        )
        let wrongChat = try await authorizer.isAuthorized(
            chatID: binding.chatID + 1,
            senderUserID: binding.senderUserID,
            chatType: .private
        )
        let wrongSender = try await authorizer.isAuthorized(
            chatID: binding.chatID,
            senderUserID: binding.senderUserID - 1,
            chatType: .private
        )
        let wrongType = try await authorizer.isAuthorized(
            chatID: binding.chatID,
            senderUserID: binding.senderUserID,
            chatType: .supergroup
        )
        XCTAssertTrue(exact)
        XCTAssertFalse(wrongChat)
        XCTAssertFalse(wrongSender)
        XCTAssertFalse(wrongType)
    }
}

private final class RecordingKeychainClient: KeychainAccessing, @unchecked Sendable {
    private(set) var lastSet: KeychainItem?
    private var values: [String: Data] = [:]
    private let failure: KeychainStoreError?

    init(failure: KeychainStoreError? = nil) { self.failure = failure }

    func set(_ item: KeychainItem) throws {
        if let failure { throw failure }
        lastSet = item
        values[item.account] = item.value
    }

    func data(service: String, account: String) throws -> Data? {
        if let failure { throw failure }
        return values[account]
    }

    func remove(service: String, account: String) throws {
        if let failure { throw failure }
        values.removeValue(forKey: account)
    }
}

private actor MemoryBindingStore: TelegramBindingStoring {
    private var value: TelegramBinding?
    init(binding: TelegramBinding? = nil) { value = binding }
    func setBinding(_ binding: TelegramBinding) throws { value = binding }
    func binding() throws -> TelegramBinding? { value }
    func removeBinding() throws { value = nil }
}

private final class RecordingRandomGenerator: @unchecked Sendable {
    private let value: [UInt8]
    private(set) var requestedCounts: [Int] = []
    init(bytes: [UInt8]) { value = bytes }
    func bytes(count: Int) throws -> [UInt8] {
        requestedCounts.append(count)
        return value
    }
}

private final class MutableBindingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { lock.withLock { value } }
    func set(_ value: Date) { lock.withLock { self.value = value } }
}

extension TelegramBindingTests {
    /// The panel gives one instruction — send `/bind <code>` — and that was the one
    /// form the helper did not read. The message fell through to authorization,
    /// where a chat with no binding yet is recorded as unauthorized and dropped, so
    /// the owner saw nothing happen at all. Two events in the owner's own database
    /// are what this case was written from.
    func testTheBindCommandIsReadTheWayThePanelTellsTheOwnerToSendIt() {
        let code = "A1B2C3D4-E5F60718-293A4B5C-6D7E8F90"

        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: "/bind \(code)"), code)
        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: "  /bind \(code)  "), code)
        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: "/bind@saqlume_bot \(code)"), code)
        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: "/BIND \(code)"), code)
        // The bare code was the only form that ever worked, and it keeps working.
        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: code), code)
        // Anything else is left alone to fail the code parser rather than being
        // guessed at: a wrong guess here binds the channel to the wrong chat.
        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: "/status"), "/status")
        XCTAssertEqual(LiveTelegramProcessor.bindingCode(in: "/stop session-1"), "/stop session-1")
    }
}
