#if os(Linux)
import Foundation

/// Whether the machine has a name server configured (task 433), asked once a
/// cycle as the Mac asks `SCDynamicStore`, with nothing sent to the network.
///
/// First systemd-resolved, on the system bus: the `DNS` property of its
/// manager, the global servers and those of each link. Its `FallbackDNS` is
/// not read: those are built in, there with any network or none. When the bus
/// gives no answer — no bus, no resolved, a call that timed out or came back
/// in another shape — `/etc/resolv.conf` (`ResolvConf`).
///
/// One connection for the helper's life. An error reply leaves it standing:
/// on a machine without resolved that is the answer of every cycle. One that
/// timed out or answered nonsense is shut with `close()` before it is let
/// go: the reader thread holds the connection, and a reference merely dropped
/// would leave the thread and its descriptor behind each time.
final class LinuxNameService: NameServiceReading, @unchecked Sendable {
    /// A cycle of the helper must not stand behind a stuck resolved.
    static let callLimit: TimeInterval = 1

    private let lock = NSLock()
    private let connect: @Sendable () throws -> DBusConnection
    private let resolvConf: @Sendable () -> String?
    private var connection: DBusConnection?

    init(
        connect: @escaping @Sendable () throws -> DBusConnection = { try DBusConnection.system() },
        resolvConf: @escaping @Sendable () -> String? = {
            try? String(contentsOfFile: ResolvConf.path, encoding: .utf8)
        }
    ) {
        self.connect = connect
        self.resolvConf = resolvConf
    }

    func hasNameService() -> Bool? {
        if let answer = lock.withLock({ askResolved() }) { return answer }
        return ResolvConf.hasServers(resolvConf())
    }

    /// What resolved says; `nil` when it said nothing.
    private func askResolved() -> Bool? {
        let bus: DBusConnection
        if let standing = connection, !standing.isClosed {
            bus = standing
        } else {
            connection = nil
            guard let made = try? connect() else { return nil }
            connection = made
            bus = made
        }
        var message = DBusMessage.call(
            destination: "org.freedesktop.resolve1", path: "/org/freedesktop/resolve1",
            interface: "org.freedesktop.DBus.Properties", member: "Get",
            body: [.string("org.freedesktop.resolve1.Manager"), .string("DNS")])
        // A resolved the owner stopped stays stopped, and a disabled one does
        // not write its refusal into the journal every cycle.
        message.flags |= DBusMessage.noAutoStart
        do {
            let reply = try bus.call(message, timeout: Self.callLimit)
            guard let answer = Self.servers(in: reply) else {
                drop(bus)
                return nil
            }
            return answer
        } catch DBusError.remote {
            return nil
        } catch {
            drop(bus)
            return nil
        }
    }

    private func drop(_ bus: DBusConnection) {
        bus.close()
        connection = nil
    }

    /// The reply of `Get` for `DNS`: a variant of `a(iiay)` — link (0 for
    /// the global ones), address family, the address's bytes. A server is
    /// IPv4 with four bytes or IPv6 with sixteen. `nil` for another shape.
    static func servers(in reply: DBusMessage) -> Bool? {
        guard reply.body.count == 1, case let .variant(value) = reply.body[0],
              case let .array(element, entries) = value, element == "(iiay)" else { return nil }
        return entries.contains { entry in
            guard case let .structure(fields) = entry, fields.count == 3,
                  case let .int32(family) = fields[1], let address = fields[2].bytes else { return false }
            return (family == 2 && address.count == 4) || (family == 10 && address.count == 16)
        }
    }
}
#endif
