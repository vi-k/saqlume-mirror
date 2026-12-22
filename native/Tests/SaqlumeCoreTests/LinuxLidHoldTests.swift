#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The closed-lid hold on Linux (task 113), against a system the case
/// plays: the inhibitor is a pipe, so a case sees it open and closed.
final class LinuxLidHoldTests: XCTestCase {
    final class FakeSystem: LidHoldSystem, @unchecked Sendable {
        private let lock = NSLock()
        var present: Bool? = true
        var closed: Bool? = false
        var powerDevil = true
        var action: PlasmaLidAction? = .sleep
        var triggers: Bool? = true
        var inhibitError: Error?
        private(set) var inhibited: [(read: Int32, write: Int32)] = []
        private(set) var sleeps: [Bool] = []
        private var heard: (@Sendable (Bool) -> Void)?

        func lidPresent() -> Bool? { lock.withLock { present } }
        func lidClosed() -> Bool? { lock.withLock { closed } }
        func powerDevilRunning() -> Bool { lock.withLock { powerDevil } }
        func lidAction() -> PlasmaLidAction? { lock.withLock { action } }
        func lidActionTriggers() -> Bool? { lock.withLock { triggers } }

        func inhibit(why: String) throws -> Int32 {
            if let inhibitError { throw inhibitError }
            var ends: [Int32] = [-1, -1]
            XCTAssertEqual(pipe(&ends), 0)
            lock.withLock { inhibited.append((ends[0], ends[1])) }
            return ends[1]
        }

        func sleep(hibernating: Bool) throws { lock.withLock { sleeps.append(hibernating) } }

        func watchSleep(_ heard: @escaping @Sendable (Bool) -> Void) { lock.withLock { self.heard = heard } }

        /// logind announcing sleep, on the bus's own queue in life.
        func announceSleep() { lock.withLock { heard }?(true) }

        /// Whether the inhibitor's descriptor is still open in this process.
        func inhibitorOpen(_ index: Int = 0) -> Bool {
            let readEnd = lock.withLock { inhibited[index].read }
            var ready = pollfd(fd: readEnd, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, 0) == 1 else { return true }
            var byte: UInt8 = 0
            return read(readEnd, &byte, 1) != 0
        }

        deinit { for pair in inhibited { _ = close(pair.read) } }
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var moment = Date(timeIntervalSince1970: 1_800_000_000)
        var now: Date { lock.withLock { moment } }
        func advance(_ seconds: TimeInterval) { lock.withLock { moment += seconds } }
    }

    private var folder: URL!
    private let clock = Clock()

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lid-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private var marker: Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent("lid-held").path) }

    private func holder(_ system: FakeSystem) -> LogindLidHold {
        let clock = clock
        return LogindLidHold(
            system: system, markerDirectory: folder, displays: nil, now: { clock.now }, ticking: false)
    }

    func testAHoldTakesOneInhibitorHoweverOftenItIsAsked() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        try hold.hold()
        XCTAssertEqual(system.inhibited.count, 1)
        XCTAssertTrue(system.inhibitorOpen())
        XCTAssertTrue(marker)
        XCTAssertTrue(hold.isFirmAlone)
    }

    func testNoLidNoPowerDevilOrALidThatEndsTheSessionIsRefused() throws {
        for change in [
            { (s: FakeSystem) in s.present = false },
            { (s: FakeSystem) in s.present = nil },
            { (s: FakeSystem) in s.powerDevil = false },
            { (s: FakeSystem) in s.action = .endsTheSession },
        ] {
            let system = FakeSystem()
            change(system)
            XCTAssertThrowsError(try holder(system).hold()) { XCTAssertTrue($0 is LogindLidHold.Refused) }
            XCTAssertEqual(system.inhibited.count, 0)
            XCTAssertFalse(marker)
        }
    }

    /// PowerDevil that starts after the helper: the next cycle's hold
    /// stands, nothing has to restart.
    func testAPowerDevilThatComesLaterIsHeldBy() throws {
        let system = FakeSystem()
        system.powerDevil = false
        let hold = holder(system)
        XCTAssertThrowsError(try hold.hold())
        system.powerDevil = true
        try hold.hold()
        XCTAssertTrue(hold.isHolding)
    }

    /// Found on the stand: PowerDevil stopped under a standing hold, the
    /// helper said «not held», and logind's block stood on, the sleep key
    /// with it. A refused hold holds nothing.
    func testAHoldRefusedLaterPutsItsInhibitorDown() throws {
        for change in [
            { (s: FakeSystem) in s.powerDevil = false },
            { (s: FakeSystem) in s.action = .endsTheSession },
            { (s: FakeSystem) in s.present = false },
        ] {
            let system = FakeSystem()
            let hold = holder(system)
            try hold.hold()
            change(system)
            XCTAssertThrowsError(try hold.hold())
            XCTAssertFalse(system.inhibitorOpen(), "refused, and still blocking sleep")
            XCTAssertFalse(hold.isHolding)
            XCTAssertEqual(system.sleeps, [], "a refusal puts nothing to sleep")
        }
    }

    func testARefusedInhibitorLeavesNoMarker() {
        let system = FakeSystem()
        system.inhibitError = DBusError.remote(name: "org.freedesktop.DBus.Error.AccessDenied", message: "no")
        XCTAssertThrowsError(try holder(system).hold())
        XCTAssertFalse(marker)
    }

    func testAReleaseWithTheLidUpLetsGoAndPutsNothingToSleep() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        try hold.release()
        XCTAssertFalse(system.inhibitorOpen())
        XCTAssertEqual(system.sleeps, [])
        XCTAssertFalse(marker)
        XCTAssertNil(hold.releaseSleeps)
    }

    /// The lid shut and let go: Plasma acts only as it closes, so the
    /// holder does what it would have done then.
    func testAReleaseUnderAShutLidPutsTheMachineToSleepAsPlasmaWould() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        system.closed = true
        try hold.release()
        XCTAssertFalse(system.inhibitorOpen(), "the inhibitor goes before the sleep is asked for")
        XCTAssertEqual(system.sleeps, [false])
        XCTAssertEqual(hold.releaseSleeps, true)
        XCTAssertTrue(hold.owesSleep)
        XCTAssertTrue(marker)

        let hibernating = FakeSystem()
        hibernating.action = .hibernate
        let second = holder(hibernating)
        try second.hold()
        hibernating.closed = true
        try second.release()
        XCTAssertEqual(hibernating.sleeps, [true])
    }

    /// A laptop at an external screen: Plasma leaves the lid alone there,
    /// and so does the release.
    func testWherePlasmaWouldNotActNothingIsPutToSleep() throws {
        for change in [
            { (s: FakeSystem) in s.triggers = false },
            { (s: FakeSystem) in s.action = .nothing },
            { (s: FakeSystem) in s.action = .other },
        ] {
            let system = FakeSystem()
            let hold = holder(system)
            try hold.hold()
            system.closed = true
            change(system)
            try hold.release()
            XCTAssertEqual(system.sleeps, [])
            XCTAssertEqual(hold.releaseSleeps, false)
            XCTAssertFalse(hold.owesSleep)
            XCTAssertFalse(marker)
        }
    }

    /// Another program's inhibitor makes the sleep call do nothing: the
    /// debt is asked again every half minute, and the sleep pays it.
    func testTheDebtIsRetriedTillTheSleepComes() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        system.closed = true
        try hold.release()
        hold.tick()
        XCTAssertEqual(system.sleeps.count, 1, "not before the half minute")
        clock.advance(LogindLidHold.retry)
        hold.tick()
        XCTAssertEqual(system.sleeps.count, 2)

        system.announceSleep()
        XCTAssertFalse(hold.owesSleep)
        XCTAssertFalse(marker)
        clock.advance(LogindLidHold.retry)
        hold.tick()
        XCTAssertEqual(system.sleeps.count, 2)
    }

    func testAnOpenLidOrANewHoldEndsTheDebt() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        system.closed = true
        try hold.release()
        system.closed = false
        hold.tick()
        XCTAssertFalse(hold.owesSleep)
        XCTAssertFalse(marker)

        system.closed = true
        try hold.hold()
        try hold.release()
        XCTAssertTrue(hold.owesSleep)
        try hold.hold()
        XCTAssertFalse(hold.owesSleep)
        clock.advance(LogindLidHold.retry)
        hold.tick()
        XCTAssertEqual(system.sleeps.count, 2, "one sleep each release, none for the hold")
    }

    /// The helper stopping under a shut lid, an update: the next helper
    /// decides, and nothing is put to sleep now.
    func testAStopUnderAShutLidPutsNothingToSleepAndKeepsTheMarker() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        system.closed = true
        try hold.relinquish()
        XCTAssertFalse(system.inhibitorOpen())
        XCTAssertEqual(system.sleeps, [])
        XCTAssertTrue(marker)
    }

    /// A helper that died holding the lid: its successor's first release
    /// finds the marker and the lid shut, and owes the sleep.
    func testTheNextHelperTakesOverWhatADeadOneHeld() throws {
        let system = FakeSystem()
        try holder(system).hold()
        system.closed = true
        let next = holder(system)
        try next.release()
        XCTAssertEqual(system.sleeps, [false])
        XCTAssertTrue(next.owesSleep)

        let fresh = FakeSystem()
        fresh.closed = true
        try FileManager.default.removeItem(at: folder)
        try holder(fresh).release()
        XCTAssertEqual(fresh.sleeps, [], "no marker, nothing held before: nothing owed")
    }

    func testTheWitnessSaysWhetherTheHoldStoodAtSleep() throws {
        let system = FakeSystem()
        let hold = holder(system)
        let start = clock.now
        XCTAssertNil(hold.holdStoodAtSleep(since: start))
        try hold.hold()
        system.announceSleep()
        XCTAssertEqual(hold.holdStoodAtSleep(since: start), true)
        clock.advance(10)
        system.closed = true
        try hold.release()
        system.announceSleep()
        XCTAssertEqual(hold.holdStoodAtSleep(since: start), false, "its own sleep after the release")
        clock.advance(10)
        XCTAssertNil(hold.holdStoodAtSleep(since: clock.now))
    }

    func testTheLidIsShownWhereUPowerHasOneAndPowerDevilActsOnIt() {
        let system = FakeSystem()
        XCTAssertEqual(holder(system).lidPresent, true)
        system.powerDevil = false
        XCTAssertEqual(holder(system).lidPresent, false)
        system.present = false
        XCTAssertEqual(holder(system).lidPresent, false)
        system.present = nil
        XCTAssertNil(holder(system).lidPresent)
    }

    func testTheLidActionCodesArePlasmas() {
        XCTAssertEqual(PlasmaLidAction(code: 0), .nothing)
        XCTAssertEqual(PlasmaLidAction(code: 1), .sleep)
        XCTAssertEqual(PlasmaLidAction(code: 2), .hibernate)
        XCTAssertEqual(PlasmaLidAction(code: 8), .endsTheSession)
        XCTAssertEqual(PlasmaLidAction(code: 16), .endsTheSession)
        XCTAssertEqual(PlasmaLidAction(code: 32), .other)
        XCTAssertEqual(PlasmaLidAction(code: 64), .other)
    }

    /// A lid UPower would not read at the release is not a lid up: the
    /// debt waits for a reading, through the seconds after, rather than
    /// being let go and the safeguard with it (review of task 113).
    func testALidNotReadKeepsTheDebtUntilItIsRead() throws {
        let system = FakeSystem()
        let hold = holder(system)
        try hold.hold()
        system.closed = nil
        try hold.release()
        XCTAssertTrue(hold.owesSleep)
        XCTAssertTrue(marker)
        XCTAssertEqual(system.sleeps, [])
        hold.tick()
        XCTAssertTrue(hold.owesSleep, "an unread lid is no lid up")
        system.closed = true
        hold.tick()
        XCTAssertEqual(system.sleeps, [false])
    }

    /// Plasma that would not say what it does with the lid: the debt waits
    /// for its word rather than sleeping or forgetting.
    func testPlasmaNotReadKeepsTheDebtUntilItAnswers() throws {
        let system = FakeSystem()
        let hold = holder(system)
        system.closed = true
        try hold.hold()
        system.action = nil
        try hold.release()
        XCTAssertTrue(hold.owesSleep)
        XCTAssertEqual(system.sleeps, [])
        system.action = .sleep
        hold.tick()
        XCTAssertEqual(system.sleeps, [false])
    }

    /// The retry asks Plasma again: an outside screen plugged in, or «Do
    /// nothing» chosen, while a stranger's block stood, and the machine is
    /// not put to sleep (review of task 113).
    func testTheRetryAsksPlasmaAgain() throws {
        for change in [
            { (s: FakeSystem) in s.triggers = false },
            { (s: FakeSystem) in s.action = .nothing },
        ] {
            let system = FakeSystem()
            let hold = holder(system)
            system.closed = true
            try hold.hold()
            try hold.release()
            XCTAssertEqual(system.sleeps, [false], "the first try; a stranger's block keeps it from biting")
            change(system)
            clock.advance(LogindLidHold.retry)
            hold.tick()
            XCTAssertEqual(system.sleeps, [false], "no second try against Plasma's word now")
            XCTAssertFalse(hold.owesSleep)
            XCTAssertFalse(marker)
            XCTAssertEqual(hold.releaseSleeps, false)
        }
    }

    /// A helper started over a predecessor's marker releases before its
    /// first tick: the sleep it asks for is heard, and pays the debt, so a
    /// machine woken under the shut lid is not put back to sleep.
    func testAReleaseBeforeAnyTickHearsTheSleepItAsksFor() throws {
        let system = FakeSystem()
        system.closed = true
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder.appendingPathComponent("lid-held").path, contents: Data())
        let hold = holder(system)
        try hold.release()
        XCTAssertEqual(system.sleeps, [false])
        system.announceSleep()
        XCTAssertFalse(hold.owesSleep)
        clock.advance(LogindLidHold.retry)
        hold.tick()
        XCTAssertEqual(system.sleeps, [false], "woken under the lid, and left awake")
    }

    /// Whether a shut lid nobody holds sleeps, as the battery rule asks:
    /// Plasma's lid action, and not with an outside screen.
    func testAShutLidSleepsByPlasmasWord() {
        let system = FakeSystem()
        let hold = holder(system)
        XCTAssertEqual(hold.closedLidSleeps, true)
        system.triggers = false
        XCTAssertEqual(hold.closedLidSleeps, false)
        system.triggers = true
        system.action = .nothing
        XCTAssertEqual(hold.closedLidSleeps, false)
        system.action = nil
        XCTAssertNil(hold.closedLidSleeps)
    }
}
#endif
