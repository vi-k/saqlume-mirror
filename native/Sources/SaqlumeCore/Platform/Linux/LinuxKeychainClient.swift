#if os(Linux)
import Foundation

/// Secrets in the Secret Service of the session (task 109): KWallet on
/// Plasma, the same items any `secret-tool` sees.
///
/// An item is found by its attributes — `xdg:schema`, `service` and
/// `account`, the strings the macOS Keychain names it by — in the collection
/// the `default` alias points at. The session is `plain`: the bus is open to
/// this user alone, and encrypting what crosses it adds nothing. No prompt is
/// ever opened: a helper in the background must not throw a password window
/// at the owner, so a locked store is `KeychainStoreError.locked`, and no
/// service at all is `.unavailable`.
final class LinuxKeychainClient: KeychainAccessing, @unchecked Sendable {
    static let service = "org.freedesktop.secrets"
    static let servicePath = "/org/freedesktop/secrets"
    static let schema = "com.saqlume.Saqlume.Secret"
    private static let serviceInterface = "org.freedesktop.Secret.Service"
    private static let collectionInterface = "org.freedesktop.Secret.Collection"
    private static let itemInterface = "org.freedesktop.Secret.Item"
    private static let noPrompt = "/"

    private let connect: @Sendable () throws -> DBusConnection
    private let lock = NSLock()
    private var connection: DBusConnection?
    private var session: String?

    init(connect: @escaping @Sendable () throws -> DBusConnection = { try DBusConnection.session() }) {
        self.connect = connect
    }

    deinit { connection?.close() }

    /// The `default` collection there and open: a KWallet with no wallet
    /// yet is `.unavailable`, a closed one `.locked`.
    func checkWritable() throws {
        try lock.withLock { try translated { _ = try defaultCollection() } }
    }

    func set(_ item: KeychainItem) throws {
        try lock.withLock {
            try translated {
                let collection = try defaultCollection()
                let secret = try secretValue(item.value)
                let properties = DBusValue.dictionary([
                    ("org.freedesktop.Secret.Item.Label", .variant(.string("Saqlume: \(item.account)"))),
                    ("org.freedesktop.Secret.Item.Attributes", .variant(attributes(item.service, item.account))),
                ])
                let reply = try call(
                    path: collection, interface: Self.collectionInterface, member: "CreateItem",
                    body: [properties, secret, .boolean(true)])
                guard reply.body.count == 2 else { throw KeychainStoreError.operationFailed }
                // A prompt is the store asking the owner to unlock it first.
                guard reply.body[1].string == Self.noPrompt else { throw KeychainStoreError.locked }
            }
        }
    }

    func data(service: String, account: String) throws -> Data? {
        try lock.withLock {
            try translated { () throws -> Data? in
                let (unlocked, locked) = try search(service, account)
                guard let item = unlocked.first else {
                    if locked.isEmpty { return nil }
                    throw KeychainStoreError.locked
                }
                let reply = try call(
                    path: Self.servicePath, interface: Self.serviceInterface, member: "GetSecrets",
                    body: [.array(element: "o", [.objectPath(item)]), .objectPath(try openSession())])
                guard let entries = reply.body.first?.elements,
                      case let .dictEntry(_, secret)? = entries.first,
                      let fields = secret.elements, fields.count == 4,
                      let value = fields[2].bytes
                else { throw KeychainStoreError.operationFailed }
                return Data(value)
            }
        }
    }

    func remove(service: String, account: String) throws {
        try lock.withLock {
            try translated {
                let (unlocked, locked) = try search(service, account)
                guard locked.isEmpty else { throw KeychainStoreError.locked }
                for item in unlocked {
                    let reply = try call(path: item, interface: Self.itemInterface, member: "Delete")
                    guard reply.body.first?.string == Self.noPrompt else { throw KeychainStoreError.locked }
                }
            }
        }
    }

    // MARK: - Under the lock

    /// The bus's refusals in the store's words: no service is `.unavailable`,
    /// a locked object is `.locked`, the rest failed.
    private func translated<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as KeychainStoreError {
            throw error
        } catch DBusError.noBus {
            throw KeychainStoreError.unavailable
        } catch let DBusError.remote(name, _) {
            switch name {
            case "org.freedesktop.DBus.Error.ServiceUnknown", "org.freedesktop.DBus.Error.NameHasNoOwner":
                throw KeychainStoreError.unavailable
            case "org.freedesktop.Secret.Error.IsLocked":
                throw KeychainStoreError.locked
            default:
                throw KeychainStoreError.operationFailed
            }
        } catch {
            // The connection broke or stalled: the next call makes a new one.
            connection?.close()
            connection = nil
            session = nil
            throw KeychainStoreError.operationFailed
        }
    }

    private func bus() throws -> DBusConnection {
        if let connection, !connection.isClosed { return connection }
        session = nil
        let made = try connect()
        connection = made
        return made
    }

    private func call(path: String, interface: String, member: String, body: [DBusValue] = []) throws -> DBusMessage {
        try bus().call(.call(destination: Self.service, path: path, interface: interface, member: member, body: body))
    }

    /// One session for the connection's life; it ends with the connection.
    private func openSession() throws -> String {
        if let session, connection?.isClosed == false { return session }
        let reply = try call(
            path: Self.servicePath, interface: Self.serviceInterface, member: "OpenSession",
            body: [.string("plain"), .variant(.string(""))])
        guard reply.body.count == 2, let path = reply.body[1].string else { throw KeychainStoreError.operationFailed }
        session = path
        return path
    }

    private func secretValue(_ value: Data) throws -> DBusValue {
        .structure([
            .objectPath(try openSession()), .bytes([]), .bytes(value), .string("text/plain"),
        ])
    }

    private func attributes(_ service: String, _ account: String) -> DBusValue {
        .dictionary(
            [("xdg:schema", .string(Self.schema)), ("service", .string(service)), ("account", .string(account))],
            value: "s")
    }

    private func search(_ service: String, _ account: String) throws -> (unlocked: [String], locked: [String]) {
        let reply = try call(
            path: Self.servicePath, interface: Self.serviceInterface, member: "SearchItems",
            body: [attributes(service, account)])
        guard reply.body.count == 2 else { throw KeychainStoreError.operationFailed }
        return (
            reply.body[0].elements?.compactMap(\.string) ?? [],
            reply.body[1].elements?.compactMap(\.string) ?? [])
    }

    /// The collection `default` names; a locked one is said before a write
    /// that would only open a prompt. None — a KWallet with no wallet yet —
    /// is `.unavailable`: making one asks for a password in a dialog.
    private func defaultCollection() throws -> String {
        let reply = try call(
            path: Self.servicePath, interface: Self.serviceInterface, member: "ReadAlias",
            body: [.string("default")])
        guard let path = reply.body.first?.string, path != "/" else { throw KeychainStoreError.unavailable }
        let locked = try bus().call(.call(
            destination: Self.service, path: path, interface: "org.freedesktop.DBus.Properties", member: "Get",
            body: [.string(Self.collectionInterface), .string("Locked")]))
        if locked.body.first?.bool == true { throw KeychainStoreError.locked }
        return path
    }
}
#endif
