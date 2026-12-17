#if os(Linux)
import Foundation

/// Sleep on Linux is held at Plasma's power management, PowerDevil (task
/// 109, the owner's choice of 2026-12-17): the screen still goes dark, the
/// machine does not sleep, as an idle assertion on macOS. The lid is task
/// 113's: none is held.
func makeLinuxSleepController() -> SleepController {
    SleepController(assertions: PowerDevilInhibitions())
}

/// Inhibitions at PowerDevil's policy agent, by the session bus.
///
/// `AddInhibition(InterruptSession, "Saqlume", why)` answers a cookie, and
/// PowerDevil drops it itself when this connection to the bus ends, crash
/// included. A PowerDevil that restarts has forgotten every cookie: the
/// owner of its name changing says so, and what is held is asked for again;
/// a connection that breaks is made again, and so is what it held. The
/// numbers `create` hands back are this object's, so a cookie that changed
/// underneath is nothing the sleep controller has to know of.
final class PowerDevilInhibitions: SleepAssertionManaging, @unchecked Sendable {
    static let service = "org.kde.Solid.PowerManagement.PolicyAgent"
    static let path = "/org/kde/Solid/PowerManagement/PolicyAgent"
    /// `PolicyAgent::InterruptSession`: sleep and the session's end.
    static let interruptSession: UInt32 = 1

    struct Unavailable: Error, LocalizedError, Equatable {
        let detail: String
        var errorDescription: String? {
            "Sleep cannot be held: Plasma's power management (PowerDevil) is not on the session bus (\(detail))."
        }
    }

    private let connect: @Sendable () throws -> DBusConnection
    private let retry: TimeInterval
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "saqlume.powerdevil")
    private var connection: DBusConnection?
    private var held: [UInt32: (reason: String, cookie: UInt32?)] = [:]
    private var nextHandle: UInt32 = 0
    private var retryScheduled = false

    init(
        connect: @escaping @Sendable () throws -> DBusConnection = { try DBusConnection.session() },
        retry: TimeInterval = 10
    ) {
        self.connect = connect
        self.retry = retry
    }

    deinit {
        connection?.close()
    }

    func create(kind: SleepAssertionKind, reason: String) throws -> UInt32 {
        try lock.withLock {
            let cookie = try inhibit(reason)
            nextHandle = nextHandle &+ 1
            held[nextHandle] = (reason, cookie)
            return nextHandle
        }
    }

    func release(id: UInt32) throws {
        try lock.withLock {
            guard let entry = held.removeValue(forKey: id), let cookie = entry.cookie,
                  let connection, !connection.isClosed
            else { return }
            do {
                _ = try connection.call(.call(
                    destination: Self.service, path: Self.path, interface: Self.service,
                    member: "ReleaseInhibition", body: [.uint32(cookie)]))
            } catch DBusError.remote {
                // PowerDevil no longer knows the cookie: nothing is held.
            }
        }
    }

    /// Held, by cookie, for a case to look at.
    var cookies: [UInt32?] { lock.withLock { held.keys.sorted().map { held[$0]?.cookie ?? nil } } }

    // MARK: - Under the lock

    private func bus() throws -> DBusConnection {
        if let connection, !connection.isClosed { return connection }
        let made = try connect()
        connection = made
        made.onClose { [weak self] in self?.lost(made) }
        try made.subscribe(DBusMatch(
            sender: "org.freedesktop.DBus", interface: "org.freedesktop.DBus",
            member: "NameOwnerChanged", firstArgument: Self.service
        )) { [weak self] message in
            let owner = message.body.count == 3 ? message.body[2].string ?? "" : ""
            self?.ownerChanged(to: owner)
        }
        return made
    }

    private func inhibit(_ reason: String) throws -> UInt32 {
        let reply: DBusMessage
        do {
            reply = try bus().call(.call(
                destination: Self.service, path: Self.path, interface: Self.service,
                member: "AddInhibition",
                body: [.uint32(Self.interruptSession), .string("Saqlume"), .string(reason)]))
        } catch let DBusError.remote(name, message) {
            throw Unavailable(detail: message ?? name)
        } catch DBusError.noBus {
            throw Unavailable(detail: "no session bus")
        }
        guard let cookie = reply.body.first?.uint32 else {
            throw Unavailable(detail: "AddInhibition answered no cookie")
        }
        return cookie
    }

    /// Asks again for every hold without a live cookie; what fails is
    /// tried again later.
    private func reacquire() {
        var failed = false
        for handle in held.keys.sorted() where held[handle]?.cookie == nil {
            guard let reason = held[handle]?.reason else { continue }
            if let cookie = try? inhibit(reason) {
                held[handle]?.cookie = cookie
            } else {
                failed = true
            }
        }
        if failed { scheduleRetry() }
    }

    private func scheduleRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        queue.asyncAfter(deadline: .now() + retry) { [weak self] in
            guard let self else { return }
            lock.withLock {
                retryScheduled = false
                reacquire()
            }
        }
    }

    private func forgetCookies() {
        for handle in held.keys { held[handle]?.cookie = nil }
    }

    // MARK: - From the bus

    private func ownerChanged(to owner: String) {
        lock.withLock {
            forgetCookies()
            if !owner.isEmpty { reacquire() }
        }
    }

    private func lost(_ ended: DBusConnection) {
        queue.async { [weak self] in
            guard let self else { return }
            lock.withLock {
                guard connection === ended else { return }
                connection = nil
                forgetCookies()
                if !held.isEmpty { reacquire() }
            }
        }
    }
}

/// No lid is read yet (task 113): the machine is taken for one without a
/// lid, as a Mac without one answers. «Unknown» is read as shut by the sleep
/// cycle, which on a Mac means its power manager could not be reached: every
/// sample said the lid was shut, and the battery rule, which holds its
/// tongue under a shut lid, never spoke (task 109).
struct LinuxClamshellState: ClamshellStateReading {
    func isClosed() -> Bool? { false }
}

struct LinuxClamshellFacts: ClamshellFactsReading {
    func lastSleepWasClamshell() -> Bool? { nil }
    func clamshellWouldSleep() -> Bool? { nil }
}

/// No displays are read or put to sleep yet (task 113).
struct LinuxDisplaySleep: DisplaySleepManaging {
    func onlineDisplays() throws -> [DisplaySleepState] { throw SystemServiceUnavailable(service: "display sleep") }
    func sleepDisplays() throws { throw SystemServiceUnavailable(service: "display sleep") }
}
#endif
