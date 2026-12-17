#if os(Linux)
import Foundation
import XCTest
@testable import SaqlumeCore

/// The Telegram token in the Secret Service (task 109): KWallet on Plasma,
/// played by the case; and once against the stand's own store, with a value
/// made up for the case and only its presence looked at.
final class SecretServiceTests: XCTestCase {
    /// A Secret Service as small as the client needs: one collection behind
    /// `default`, items by attributes, a lock the case turns.
    private final class Store: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String: (attributes: [String: String], secret: [UInt8])] = [:]
        private var next = 0
        var locked = false
        var present = true
        var wallet = true

        func set(locked value: Bool) { lock.withLock { locked = value } }
        func set(wallet value: Bool) { lock.withLock { wallet = value } }
        func set(present value: Bool) { lock.withLock { present = value } }
        var count: Int { lock.withLock { items.count } }
        func secrets() -> [[UInt8]] { lock.withLock { items.values.map(\.secret) } }

        func answer(_ message: DBusMessage) -> [DBusMessage] {
            lock.withLock {
                guard present else {
                    return [DBusMessage(
                        kind: .error, errorName: "org.freedesktop.DBus.Error.ServiceUnknown",
                        body: [.string("The name org.freedesktop.secrets was not provided")])]
                }
                return [reply(message)]
            }
        }

        private func reply(_ message: DBusMessage) -> DBusMessage {
            let collection = "/org/freedesktop/secrets/collection/kdewallet"
            switch message.member {
            case "OpenSession":
                return DBusMessage(kind: .reply, body: [.variant(.string("")), .objectPath("/session/1")])
            case "ReadAlias":
                return DBusMessage(kind: .reply, body: [.objectPath(wallet ? collection : "/")])
            case "Get":
                return DBusMessage(kind: .reply, body: [.variant(.boolean(locked))])
            case "CreateItem":
                guard !locked else {
                    return DBusMessage(kind: .reply, body: [.objectPath("/"), .objectPath("/prompt/1")])
                }
                let wanted = Self.attributes(of: message.body[0])
                let secret = message.body[1].elements?[2].bytes ?? []
                // Replace: the client asks for it.
                let path = items.first { $0.value.attributes == wanted }?.key ?? {
                    next += 1
                    return "\(collection)/\(next)"
                }()
                items[path] = (wanted, secret)
                return DBusMessage(kind: .reply, body: [.objectPath(path), .objectPath("/")])
            case "SearchItems":
                let wanted = Self.strings(message.body[0])
                let found = items.filter { $0.value.attributes == wanted }.keys.sorted().map(DBusValue.objectPath)
                let none = DBusValue.array(element: "o", [])
                let list = DBusValue.array(element: "o", found)
                return DBusMessage(kind: .reply, body: locked ? [none, list] : [list, none])
            case "GetSecrets":
                guard !locked else {
                    return DBusMessage(kind: .error, errorName: "org.freedesktop.Secret.Error.IsLocked")
                }
                let paths = message.body[0].elements?.compactMap(\.string) ?? []
                let entries = paths.compactMap { path -> DBusValue? in
                    guard let item = items[path] else { return nil }
                    return .dictEntry(.objectPath(path), .structure([
                        .objectPath("/session/1"), .bytes([]), .bytes(item.secret), .string("text/plain"),
                    ]))
                }
                return DBusMessage(kind: .reply, body: [.array(element: "{o(oayays)}", entries)])
            case "Delete":
                guard let path = message.path else { return DBusMessage(kind: .reply) }
                items[path] = nil
                return DBusMessage(kind: .reply, body: [.objectPath("/")])
            default:
                return DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.UnknownMethod")
            }
        }

        private static func strings(_ value: DBusValue) -> [String: String] {
            var result: [String: String] = [:]
            for entry in value.elements ?? [] {
                if case let .dictEntry(key, value) = entry, let key = key.string, let value = value.string {
                    result[key] = value
                }
            }
            return result
        }

        private static func attributes(of properties: DBusValue) -> [String: String] {
            for entry in properties.elements ?? [] {
                if case let .dictEntry(key, value) = entry, key.string == "org.freedesktop.Secret.Item.Attributes",
                   case let .variant(inner) = value {
                    return strings(inner)
                }
            }
            return [:]
        }
    }

    private final class Buses: @unchecked Sendable {
        let store: Store
        private let lock = NSLock()
        private var made: [StubDBus] = []
        init(_ store: Store) { self.store = store }

        func connect() throws -> DBusConnection {
            let bus = StubDBus { [store] in store.answer($0) }
            lock.withLock { made.append(bus) }
            return try DBusConnection(descriptor: bus.client, uid: 1000)
        }

        var calls: [DBusMessage] { lock.withLock { made.flatMap(\.messages) } }
    }

    private func keychain(_ store: Store) -> (LinuxKeychainClient, Buses) {
        let buses = Buses(store)
        return (LinuxKeychainClient(connect: { try buses.connect() }), buses)
    }

    private func item(_ value: String) -> KeychainItem {
        KeychainItem(
            service: "com.saqlume.test", account: "telegram.bot-token.v1", value: Data(value.utf8),
            accessibility: .afterFirstUnlockThisDeviceOnly, synchronizable: false)
    }

    func testATokenIsKeptReadAndRemoved() throws {
        let store = Store()
        let (client, buses) = keychain(store)
        XCTAssertNil(try client.data(service: "com.saqlume.test", account: "telegram.bot-token.v1"))

        try client.set(item("first"))
        try client.set(item("second"))
        XCTAssertEqual(store.count, 1, "a second write replaces the first")
        XCTAssertEqual(
            try client.data(service: "com.saqlume.test", account: "telegram.bot-token.v1"), Data("second".utf8))

        let create = try XCTUnwrap(buses.calls.first { $0.member == "CreateItem" })
        XCTAssertEqual(create.body.last, .boolean(true))
        let open = try XCTUnwrap(buses.calls.first { $0.member == "OpenSession" })
        XCTAssertEqual(open.body.first, .string("plain"))
        XCTAssertFalse(buses.calls.contains { $0.member == "Prompt" || $0.member == "Unlock" })

        try client.remove(service: "com.saqlume.test", account: "telegram.bot-token.v1")
        XCTAssertEqual(store.count, 0)
        XCTAssertNil(try client.data(service: "com.saqlume.test", account: "telegram.bot-token.v1"))
    }

    /// A locked KWallet is said, and no prompt is opened to unlock it.
    func testALockedStoreIsSaidWithoutAPrompt() throws {
        let store = Store()
        let (client, buses) = keychain(store)
        try client.set(item("kept"))
        store.set(locked: true)

        XCTAssertThrowsError(try client.data(service: "com.saqlume.test", account: "telegram.bot-token.v1")) {
            XCTAssertEqual($0 as? KeychainStoreError, .locked)
        }
        XCTAssertThrowsError(try client.set(item("new"))) { XCTAssertEqual($0 as? KeychainStoreError, .locked) }
        XCTAssertThrowsError(try client.remove(service: "com.saqlume.test", account: "telegram.bot-token.v1")) {
            XCTAssertEqual($0 as? KeychainStoreError, .locked)
        }
        XCTAssertFalse(buses.calls.contains { $0.member == "Prompt" || $0.member == "Unlock" })
        XCTAssertEqual(store.secrets(), [Array("kept".utf8)])
        XCTAssertEqual((KeychainStoreError.locked as any HelperRouteFailure).routeFailureCode, "secret_store_locked")

        store.set(locked: false)
        XCTAssertEqual(try client.data(service: "com.saqlume.test", account: "telegram.bot-token.v1"), Data("kept".utf8))
    }

    func testNoSecretServiceIsUnavailable() {
        let store = Store()
        store.set(present: false)
        let (client, _) = keychain(store)
        XCTAssertThrowsError(try client.data(service: "com.saqlume.test", account: "telegram.bot-token.v1")) {
            XCTAssertEqual($0 as? KeychainStoreError, .unavailable)
        }
        XCTAssertEqual(
            (KeychainStoreError.unavailable as any HelperRouteFailure).routeFailureCode, "secret_store_unavailable")
        let noBus = LinuxKeychainClient(connect: { throw DBusError.noBus })
        XCTAssertThrowsError(try noBus.set(item("x"))) { XCTAssertEqual($0 as? KeychainStoreError, .unavailable) }
    }

    /// A binding asks first whether it could be written: a KWallet with no
    /// wallet yet, whose search finds nothing and refuses nothing, says
    /// `.unavailable`, a closed one `.locked` (task 109).
    func testAStoreWithNoWalletOrAClosedOneIsNotWritable() throws {
        let store = Store()
        let (client, _) = keychain(store)
        XCTAssertNoThrow(try client.checkWritable())
        store.set(wallet: false)
        XCTAssertNil(try client.data(service: "com.saqlume.test", account: "telegram.owner-binding.v1"))
        XCTAssertThrowsError(try client.checkWritable()) { XCTAssertEqual($0 as? KeychainStoreError, .unavailable) }
        store.set(wallet: true)
        store.set(locked: true)
        XCTAssertThrowsError(try client.checkWritable()) { XCTAssertEqual($0 as? KeychainStoreError, .locked) }
        let wrapped = ObservedTelegramCredentialStore(
            wrapping: KeychainStore(client: client, service: "com.saqlume.test"), shared: LiveHelperSharedState())
        XCTAssertThrowsError(try wrapped.checkWritable()) { XCTAssertEqual($0 as? KeychainStoreError, .locked) }
    }

    /// The helper's own store, wrapped as the daemon wraps it: a locked
    /// store is said to the window as a fact of its own, not «no token».
    func testALockedStoreIsPublishedAsLocked() async throws {
        let store = Store()
        let (client, _) = keychain(store)
        try client.set(item("kept"))
        store.set(locked: true)
        let shared = LiveHelperSharedState()
        let observed = ObservedTelegramCredentialStore(
            wrapping: KeychainStore(client: client, service: "com.saqlume.test"), shared: shared)

        await observed.publishChannelState()
        XCTAssertEqual(shared.telegramChannel(), TelegramChannelState(hasToken: false, storeLocked: true))

        store.set(locked: false)
        await observed.publishChannelState()
        XCTAssertEqual(shared.telegramChannel(), TelegramChannelState(hasToken: true))
    }

    /// The stand's own store: a value made up here, written, found, removed.
    /// Only whether it is there is looked at; it is printed nowhere.
    func testTheRealSecretServiceKeepsAndForgets() throws {
        let client = LinuxKeychainClient()
        let service = "com.saqlume.test.\(UUID().uuidString)"
        let probe = KeychainItem(
            service: service, account: "probe", value: Data(UUID().uuidString.utf8),
            accessibility: .afterFirstUnlockThisDeviceOnly, synchronizable: false)
        do {
            try client.set(probe)
        } catch KeychainStoreError.unavailable {
            throw XCTSkip("no Secret Service on this machine's session bus, or no default collection in it")
        } catch KeychainStoreError.locked {
            throw XCTSkip("the Secret Service is locked")
        }
        defer { try? client.remove(service: service, account: "probe") }
        XCTAssertTrue(try client.data(service: service, account: "probe") == probe.value)
        try client.remove(service: service, account: "probe")
        XCTAssertNil(try client.data(service: service, account: "probe"))
    }
}
#endif
