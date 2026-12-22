#if os(Linux)
import Foundation

/// Sleep on Linux is held at Plasma's power management, PowerDevil (task
/// 109, the owner's choice of 2026-12-17): the screen still goes dark, the
/// machine does not sleep, as an idle assertion on macOS. The shut lid is
/// held by logind's block inhibitor (task 113), by the account's own helper
/// alone, as on the Mac: a copy that let go of it would let go of the
/// owner's.
func makeLinuxSleepController(holdsLid: Bool, markerDirectory: URL) -> SleepController {
    let lid = holdsLid
        ? LogindLidHold(
            system: LiveLidHoldSystem(), markerDirectory: markerDirectory,
            displays: ClosedLidDisplaySleep(lid: LinuxClamshellState(), displays: LinuxDisplaySleep()))
        : nil
    return SleepController(assertions: PowerDevilInhibitions(), clamshell: lid)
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

/// The lid, as UPower tells it on the system bus (task 113): `LidIsPresent`
/// and `LidIsClosed`, which anyone may read. A machine without a lid, and
/// one without UPower at all, answers «not shut», as a Mac without a lid
/// does: «unknown» is read as shut by the sleep cycle, and a machine whose
/// lid nobody can read would hold the battery rule's tongue for good, as it
/// did when this answered nothing (task 109). A UPower that is there and does
/// not answer in time is «unknown».
struct LinuxClamshellState: ClamshellStateReading {
    static let service = "org.freedesktop.UPower"
    static let path = "/org/freedesktop/UPower"

    let bus: SharedDBusConnection

    init(bus: SharedDBusConnection = .system) {
        self.bus = bus
    }

    func isClosed() -> Bool? {
        switch read() {
        case let .lid(present, closed): present && closed
        case .none: false
        case .unknown: nil
        }
    }

    /// Whether the machine has a lid UPower watches; `nil` when UPower did
    /// not answer.
    func isPresent() -> Bool? {
        switch read() {
        case let .lid(present, _): present
        case .none: false
        case .unknown: nil
        }
    }

    private enum Reading {
        case lid(present: Bool, closed: Bool)
        /// No UPower on this machine, or no bus to ask it on.
        case none
        case unknown
    }

    private func read() -> Reading {
        do {
            let reply = try bus.call(.call(
                destination: Self.service, path: Self.path, interface: "org.freedesktop.DBus.Properties",
                member: "GetAll", body: [.string(Self.service)]))
            var present: Bool?
            var closed: Bool?
            for entry in reply.body.first?.elements ?? [] {
                guard case let .dictEntry(key, value) = entry else { continue }
                switch key.string {
                case "LidIsPresent": present = value.bool
                case "LidIsClosed": closed = value.bool
                default: continue
                }
            }
            guard let present, let closed else { return .unknown }
            return .lid(present: present, closed: closed)
        } catch DBusError.noBus {
            return .none
        } catch let DBusError.remote(name, _) where name == "org.freedesktop.DBus.Error.ServiceUnknown" {
            return .none
        } catch {
            return .unknown
        }
    }
}

struct LinuxClamshellFacts: ClamshellFactsReading {
    func lastSleepWasClamshell() -> Bool? { nil }
    func clamshellWouldSleep() -> Bool? { nil }
}

/// The screens, from the kernel's DRM connectors (task 113): each
/// `/sys/class/drm/card<N>-<connector>` whose `status` is `connected`;
/// built in when the connector is a laptop panel's (`eDP`, `LVDS`, `DSI`),
/// asleep when its `dpms` is not `On`. They are put to sleep by Plasma's own
/// «Turn Off Screen», the shortcut its power management answers, on the
/// session bus: the screen goes dark and stays dark till the lid opens.
struct LinuxDisplaySleep: DisplaySleepManaging {
    static let builtInConnectors = ["eDP", "LVDS", "DSI"]

    let drm: URL
    let session: SharedDBusConnection

    init(drm: URL = URL(fileURLWithPath: "/sys/class/drm"), session: SharedDBusConnection = .session) {
        self.drm = drm
        self.session = session
    }

    func onlineDisplays() throws -> [DisplaySleepState] {
        let names = try FileManager.default.contentsOfDirectory(atPath: drm.path).sorted()
        return names.compactMap { name -> DisplaySleepState? in
            // `card0-eDP-1`; `card0` alone is the card, `renderD128` no screen.
            guard name.hasPrefix("card"), let dash = name.firstIndex(of: "-") else { return nil }
            let folder = drm.appendingPathComponent(name)
            guard Self.word(folder.appendingPathComponent("status")) == "connected" else { return nil }
            let connector = name[name.index(after: dash)...]
            return DisplaySleepState(
                isBuiltIn: Self.builtInConnectors.contains { connector.hasPrefix($0 + "-") },
                isAsleep: Self.word(folder.appendingPathComponent("dpms")) != "On")
        }
    }

    /// Whether the system turned every connected screen off (task 397):
    /// `nil` with no screen connected, a connector folder that would not
    /// read, or a screen whose `dpms` would not. Unlike `onlineDisplays`,
    /// which takes an unread screen for asleep so as not to put it to sleep
    /// every second, presence takes it for unknown: an unread fact sends
    /// nobody away.
    func screensOff() -> Bool? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: drm.path) else { return nil }
        var states: [String] = []
        for name in names where name.hasPrefix("card") && name.contains("-") {
            let folder = drm.appendingPathComponent(name)
            guard Self.word(folder.appendingPathComponent("status")) == "connected" else { continue }
            guard let dpms = Self.word(folder.appendingPathComponent("dpms")) else { return nil }
            states.append(dpms)
        }
        guard !states.isEmpty else { return nil }
        return !states.contains("On")
    }

    func sleepDisplays() throws {
        _ = try session.call(.call(
            destination: "org.kde.kglobalaccel", path: "/component/org_kde_powerdevil",
            interface: "org.kde.kglobalaccel.Component", member: "invokeShortcut",
            body: [.string("Turn Off Screen")]))
    }

    private static func word(_ file: URL) -> String? {
        (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
