#if os(Linux)
import Foundation
import SystemLibC

/// What PowerDevil does when the lid shuts (`HandleButtonEvents.lidAction`,
/// `PowerDevil::PowerButtonAction`), as far as the lid hold cares.
enum PlasmaLidAction: Equatable, Sendable {
    case nothing
    case sleep
    case hibernate
    /// Shutting down or logging out: a hold of sleep alone would let it
    /// happen under the agents' feet.
    case endsTheSession
    /// Locking the screen or turning it off: no sleep, nothing lost.
    case other

    init(code: Int32) {
        switch code {
        case 0: self = .nothing
        case 1: self = .sleep
        case 2: self = .hibernate
        case 8, 16: self = .endsTheSession
        default: self = .other
        }
    }
}

/// The parts of the system the lid hold talks to, apart so a case can play
/// them (task 113).
protocol LidHoldSystem: AnyObject, Sendable {
    /// UPower's `LidIsPresent`; `nil` when it did not answer.
    func lidPresent() -> Bool?
    /// UPower's `LidIsClosed`; `nil` when it did not answer.
    func lidClosed() -> Bool?
    /// Whether PowerDevil is on the session bus: without it logind handles
    /// the lid itself, and by default heeds no inhibitor for it.
    func powerDevilRunning() -> Bool
    /// What PowerDevil does on closing the lid; `nil` unread.
    func lidAction() -> PlasmaLidAction?
    /// Whether PowerDevil would act on the lid now: not with an external
    /// screen, unless the owner asked for it there too; `nil` unread.
    func lidActionTriggers() -> Bool?
    /// logind's block inhibitor of sleep: the descriptor that holds it.
    func inhibit(why: String) throws -> Int32
    /// Puts the machine to sleep or hibernation the way the owner's sleep
    /// key does, PowerDevil's own shortcut, with the profile's sleep mode.
    func sleep(hibernating: Bool) throws
    /// Hears logind's `PrepareForSleep`, asking the bus again if the
    /// connection it heard on has ended; called on every tick.
    func watchSleep(_ heard: @escaping @Sendable (_ goingToSleep: Bool) -> Void)
}

/// Holds a shut lid awake with logind's block inhibitor of sleep (task 113,
/// the owner's choice of 2026-12-21). PowerDevil, which acts on the lid in
/// Plasma, heeds it; the inhibitor is a descriptor, and the kernel closing it
/// when the helper dies lets the lid go without anyone's help.
///
/// Letting go of a lid already shut does not put the machine to sleep by
/// itself: PowerDevil acts at the moment the lid closes. So a release with
/// the lid shut owes the machine its sleep, done as PowerDevil would have
/// done it then: nothing when it would not act (an external screen), sleep or
/// hibernation by the owner's sleep key, never a shutdown or a logout. The
/// debt is retried till the machine sleeps, the lid opens or a hold comes
/// back: another program's inhibitor makes the call do nothing.
///
/// A marker (`run/lid-held`) stands while the lid is held or the debt is
/// owed: a helper that died holding it leaves it, and the next one's first
/// release, with the lid shut, takes the debt over. A stop is no release
/// (`relinquish`): an update under a shut lid leaves the next helper to
/// decide.
final class LogindLidHold: ClamshellHolding, @unchecked Sendable {
    static let reason = "Agents are working under the closed lid"
    /// How often a debt of sleep is tried again.
    static let retry: TimeInterval = 30

    struct Refused: Error, LocalizedError, Equatable {
        let detail: String
        var errorDescription: String? { "The closed lid cannot be held: \(detail)." }
    }

    private let system: any LidHoldSystem
    private let marker: URL
    private let displays: ClosedLidDisplaySleep?
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "saqlume.lid-hold")
    private var timer: (any DispatchSourceTimer)?
    private var inhibitor: Int32?
    private var sleepOwed = false
    private var nextTry = Date.distantPast
    private var lastRelease: Bool?
    private var lastSleepEntry: (at: Date, holdStood: Bool)?

    /// - Parameters:
    ///   - displays: puts the built-in screen to sleep under the shut lid,
    ///     asked every second while the lid is held; `nil` leaves it lit.
    ///   - ticking: whether a timer drives `tick`; a case calls it itself.
    init(
        system: any LidHoldSystem,
        markerDirectory: URL,
        displays: ClosedLidDisplaySleep?,
        now: @escaping @Sendable () -> Date = { Date() },
        ticking: Bool = true
    ) {
        self.system = system
        marker = markerDirectory.appendingPathComponent("lid-held")
        self.displays = displays
        self.now = now
        if ticking {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    deinit {
        timer?.cancel()
        if let inhibitor { _ = SystemLibC.close(inhibitor) }
    }

    var isFirmAlone: Bool { true }

    /// A lid UPower watches and PowerDevil to act on it: what the window
    /// shows the hold for. `nil` when UPower did not answer.
    var lidPresent: Bool? {
        guard let present = system.lidPresent() else { return nil }
        return present && system.powerDevilRunning()
    }

    func hold() throws {
        try lock.withLock {
            system.watchSleep { [weak self] going in self?.heardSleep(going) }
            // A refused hold holds nothing: an inhibitor left standing would
            // keep the sleep key from working while the window says the lid
            // is not held (found on the stand, PowerDevil stopped). Not a
            // release: nothing is put to sleep, and the marker stays for the
            // release that comes.
            func refuse(_ detail: String) -> Refused {
                closeInhibitor()
                return Refused(detail: detail)
            }
            guard system.lidPresent() == true else { throw refuse("UPower knows of no lid") }
            guard system.powerDevilRunning() else {
                throw refuse("Plasma's power management (PowerDevil) is not running")
            }
            if system.lidAction() == .endsTheSession {
                throw refuse("Plasma shuts down or logs out when the lid closes")
            }
            // A hold back is the debt's end: the machine is wanted awake.
            sleepOwed = false
            guard inhibitor == nil else { return }
            // Before the inhibitor: a helper that dies between the two leaves
            // a marker for a hold that never stood, which at worst puts a shut
            // machine to sleep as Plasma would have.
            try? FileManager.default.createDirectory(
                at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: marker.path, contents: Data())
            do {
                inhibitor = try system.inhibit(why: Self.reason)
            } catch {
                removeMarker()
                throw Refused(detail: error.localizedDescription)
            }
        }
    }

    func release() throws {
        lock.withLock {
            // Before any sleep is asked for: the announcement of the sleep
            // this release brings has to find the debt to pay.
            system.watchSleep { [weak self] going in self?.heardSleep(going) }
            let held = inhibitor != nil || FileManager.default.fileExists(atPath: marker.path)
            closeInhibitor()
            guard held else { return }
            // A lid read up is the owner back; one not read is not known up,
            // and the debt waits for a reading rather than being let go.
            let shut = system.lidClosed()
            guard shut != false else {
                lastRelease = nil
                return removeMarker()
            }
            lastRelease = shut == true ? plasmaWouldSleep() : nil
            sleepOwed = true
            nextTry = .distantPast
            trySleep()
        }
    }

    func relinquish() throws {
        lock.withLock { closeInhibitor() }
    }

    /// Whether the last release with the lid shut was to put the machine to
    /// sleep; `nil` for none, or one with the lid up.
    var releaseSleeps: Bool? { lock.withLock { lastRelease } }

    /// Whether this helper's inhibitor stood when logind last announced
    /// sleep since `moment`; `nil` when it announced none.
    func holdStoodAtSleep(since moment: Date) -> Bool? {
        lock.withLock {
            guard let lastSleepEntry, lastSleepEntry.at >= moment else { return nil }
            return lastSleepEntry.holdStood
        }
    }

    /// Whether Plasma puts the machine to sleep when the lid shuts and
    /// nobody holds it: not with an outside screen by default, nor with
    /// «Do nothing» (task 113). `nil` when Plasma would not say.
    var closedLidSleeps: Bool? { lock.withLock { plasmaWouldSleep() } }

    var isHolding: Bool { lock.withLock { inhibitor != nil } }
    var owesSleep: Bool { lock.withLock { sleepOwed } }

    /// Once a second: the screen under the shut lid, the debt of sleep.
    func tick() {
        lock.withLock {
            system.watchSleep { [weak self] going in self?.heardSleep(going) }
            if inhibitor != nil {
                _ = try? displays?.update()
            } else {
                displays?.reset()
            }
            guard sleepOwed else { return }
            trySleep()
        }
    }

    // MARK: - Under the lock

    /// What PowerDevil would do had the lid closed now: sleep or hibernate
    /// when it acts on the lid at all; `nil` when it would not say.
    private func plasmaWouldSleep() -> Bool? {
        let triggers = system.lidActionTriggers()
        let action = system.lidAction()
        if triggers == false { return false }
        guard let action else { return nil }
        if ![.sleep, .hibernate].contains(action) { return false }
        return triggers == nil ? nil : true
    }

    /// The debt, asked anew each time: the lid and Plasma's settings may
    /// have changed since the release (an outside screen plugged in, «Do
    /// nothing» chosen), and what they say now is what the owner wants.
    /// What cannot be read is waited for, not taken for an answer.
    private func trySleep() {
        // The lid first, every second: the owner back ends the debt at once,
        // not at the next try.
        switch system.lidClosed() {
        case false?:
            // The lid up is the owner back: nothing is owed then.
            sleepOwed = false
            return removeMarker()
        case nil:
            return
        case true?:
            break
        }
        let moment = now()
        guard moment >= nextTry else { return }
        switch plasmaWouldSleep() {
        case false?:
            sleepOwed = false
            lastRelease = false
            removeMarker()
        case nil:
            return
        case true?:
            nextTry = moment.addingTimeInterval(Self.retry)
            try? system.sleep(hibernating: system.lidAction() == .hibernate)
        }
    }

    private func closeInhibitor() {
        guard let inhibitor else { return }
        _ = SystemLibC.close(inhibitor)
        self.inhibitor = nil
    }

    private func removeMarker() {
        try? FileManager.default.removeItem(at: marker)
    }

    private func heardSleep(_ goingToSleep: Bool) {
        guard goingToSleep else { return }
        lock.withLock {
            lastSleepEntry = (now(), inhibitor != nil)
            // The sleep came: the debt is paid, whoever asked for it.
            if sleepOwed {
                sleepOwed = false
                removeMarker()
            }
        }
    }
}

/// The real system: UPower and logind on the system bus, PowerDevil and its
/// shortcuts on the session bus.
final class LiveLidHoldSystem: LidHoldSystem, @unchecked Sendable {
    private let system: SharedDBusConnection
    private let session: SharedDBusConnection
    private let lid: LinuxClamshellState
    private let lock = NSLock()
    private weak var watched: DBusConnection?

    init(system: SharedDBusConnection = .system, session: SharedDBusConnection = .session) {
        self.system = system
        self.session = session
        lid = LinuxClamshellState(bus: system)
    }

    func lidPresent() -> Bool? { lid.isPresent() }
    func lidClosed() -> Bool? { lid.isClosed() }

    func powerDevilRunning() -> Bool {
        (try? session.call(.call(
            destination: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
            interface: "org.freedesktop.DBus", member: "NameHasOwner",
            body: [.string("org.kde.Solid.PowerManagement")])).body.first?.bool) == true
    }

    private func buttonEvents(_ member: String) -> DBusValue? {
        try? session.call(.call(
            destination: "org.kde.Solid.PowerManagement",
            path: "/org/kde/Solid/PowerManagement/Actions/HandleButtonEvents",
            interface: "org.kde.Solid.PowerManagement.Actions.HandleButtonEvents",
            member: member)).body.first
    }

    func lidAction() -> PlasmaLidAction? {
        guard case let .int32(code)? = buttonEvents("lidAction") else { return nil }
        return PlasmaLidAction(code: code)
    }

    func lidActionTriggers() -> Bool? { buttonEvents("triggersLidAction")?.bool }

    func inhibit(why: String) throws -> Int32 {
        try system.connection().callTakingDescriptor(.call(
            destination: "org.freedesktop.login1", path: "/org/freedesktop/login1",
            interface: "org.freedesktop.login1.Manager", member: "Inhibit",
            body: [.string("sleep"), .string("Saqlume"), .string(why), .string("block")])).descriptor
    }

    func sleep(hibernating: Bool) throws {
        _ = try session.call(.call(
            destination: "org.kde.kglobalaccel", path: "/component/org_kde_powerdevil",
            interface: "org.kde.kglobalaccel.Component", member: "invokeShortcut",
            body: [.string(hibernating ? "Hibernate" : "Sleep")]))
    }

    func watchSleep(_ heard: @escaping @Sendable (Bool) -> Void) {
        lock.withLock {
            guard let connection = try? system.connection() else { return }
            if let watched, watched === connection, !connection.isClosed { return }
            let rule = DBusMatch(
                sender: "org.freedesktop.login1", interface: "org.freedesktop.login1.Manager",
                member: "PrepareForSleep", path: "/org/freedesktop/login1")
            if (try? connection.subscribe(rule, handler: { message in
                if let going = message.body.first?.bool { heard(going) }
            })) != nil {
                watched = connection
            }
        }
    }
}
#endif
