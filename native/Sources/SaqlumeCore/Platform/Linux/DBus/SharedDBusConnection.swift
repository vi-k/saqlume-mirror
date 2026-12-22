#if os(Linux)
import Foundation

/// One connection to a bus for every reader that shares it (task 113), made
/// when first asked for and made again after it ends: the system bus
/// restarts with an update, and a reader must not stay deaf after it.
final class SharedDBusConnection: @unchecked Sendable {
    private let connect: @Sendable () throws -> DBusConnection
    private let lock = NSLock()
    private var current: DBusConnection?

    init(connect: @escaping @Sendable () throws -> DBusConnection) {
        self.connect = connect
    }

    /// The system bus of this machine, one connection for the whole helper.
    static let system = SharedDBusConnection { try DBusConnection.system() }
    /// The session bus of this user, one connection for the whole helper.
    static let session = SharedDBusConnection { try DBusConnection.session() }

    /// The live connection, made now if there is none.
    func connection() throws -> DBusConnection {
        try lock.withLock {
            if let current, !current.isClosed { return current }
            let made = try connect()
            current = made
            return made
        }
    }

    /// One call on the live connection.
    func call(_ message: DBusMessage, timeout: TimeInterval = DBusConnection.callTimeout) throws -> DBusMessage {
        try connection().call(message, timeout: timeout)
    }

    /// A property of `interface` on `destination`'s object at `path`.
    func property(
        _ name: String, of interface: String, at path: String, on destination: String
    ) throws -> DBusValue? {
        try call(.call(
            destination: destination, path: path, interface: "org.freedesktop.DBus.Properties",
            member: "Get", body: [.string(interface), .string(name)])).body.first
    }

    deinit {
        current?.close()
    }
}
#endif
