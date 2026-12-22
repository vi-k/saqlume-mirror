#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The owner's graphical session as logind tells it on the system bus
/// (task 397): whether its screen is locked (`LockedHint`) and whether it is
/// the active one of its seat (`Active`, not switched away to another
/// user). Anyone may read both of their own sessions.
///
/// The session is looked up anew each reading: the user's `Display` names
/// the graphical one, and a log out and in again gives a new one. What
/// would not be read is `nil`, both facts unknown: an unread fact sends
/// nobody away.
struct LogindSession: Sendable {
    static let service = "org.freedesktop.login1"

    let bus: SharedDBusConnection
    let uid: UInt32

    init(bus: SharedDBusConnection = .system, uid: UInt32 = UInt32(getuid())) {
        self.bus = bus
        self.uid = uid
    }

    /// The session in the form `SessionPresence` reads, both keys there or
    /// none: a lock key missing would read as unlocked.
    func dictionary() -> [String: Any]? {
        guard let (locked, active) = read() else { return nil }
        return [SessionPresence.lockedKey: locked, SessionPresence.onConsoleKey: active]
    }

    func read() -> (locked: Bool, active: Bool)? {
        do {
            let user = try bus.call(.call(
                destination: Self.service, path: "/org/freedesktop/login1",
                interface: "org.freedesktop.login1.Manager", member: "GetUser", body: [.uint32(uid)]))
            guard let userPath = user.body.first?.string else { return nil }
            let display = try bus.call(.call(
                destination: Self.service, path: userPath, interface: "org.freedesktop.DBus.Properties",
                member: "Get", body: [.string("org.freedesktop.login1.User"), .string("Display")]))
            // `(so)`: the session's id and path; no graphical session is an
            // empty id and the path `/`.
            guard let fields = display.body.first?.elements, fields.count == 2,
                  let id = fields[0].string, !id.isEmpty,
                  let sessionPath = fields[1].string, sessionPath != "/"
            else { return nil }
            let session = try bus.call(.call(
                destination: Self.service, path: sessionPath, interface: "org.freedesktop.DBus.Properties",
                member: "GetAll", body: [.string("org.freedesktop.login1.Session")]))
            var locked: Bool?
            var active: Bool?
            for entry in session.body.first?.elements ?? [] {
                guard case let .dictEntry(key, value) = entry else { continue }
                switch key.string {
                case "LockedHint": locked = value.bool
                case "Active": active = value.bool
                default: continue
                }
            }
            guard let locked, let active else { return nil }
            return (locked, active)
        } catch {
            return nil
        }
    }
}
#endif
