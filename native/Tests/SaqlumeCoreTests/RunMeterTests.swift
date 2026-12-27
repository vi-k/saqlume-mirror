#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// `RunMeter` over made-up readings (task 150, design §2): a run's processor
/// time is its members' own time and the time of the children they reaped,
/// so a process shorter than a cycle is counted, a member that went is not
/// counted twice, and one that left the tree alive takes nothing away.
final class RunMeterTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)

    private static func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// A member started `seconds` after `start`.
    private static func member(_ pid: Int32, startedAt seconds: TimeInterval) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid, startTime: UInt64((start.timeIntervalSince1970 + seconds) * 1_000_000), uid: getuid())
    }

    private static let root = member(100, startedAt: -60)

    /// Eight loops of jobs of a second each: the jobs live and are reaped
    /// between two looks, and only the root's reaped time says they ran.
    func testProcessesShorterThanACycleAreCounted() {
        var meter = RunMeter(since: Self.at(0))
        meter.look(at: Self.at(0), members: [Self.root: RunTimes(own: 0.1, reaped: 0)], running: { _ in true })
        let child = Self.member(101, startedAt: 4.5)

        meter.look(
            at: Self.at(5),
            members: [Self.root: RunTimes(own: 0.2, reaped: 40), child: RunTimes(own: 0.4, reaped: 0)],
            running: { _ in true })

        XCTAssertEqual(meter.cores(over: 30, at: Self.at(5)) ?? 0, 8.1, accuracy: 0.001)
    }

    /// A member seen alive and then reaped comes back in its parent's reaped
    /// time: what it was last seen with goes away again.
    func testAMemberThatWentIsNotCountedTwice() {
        var meter = RunMeter(since: Self.at(0))
        meter.look(at: Self.at(0), members: [Self.root: RunTimes(own: 0, reaped: 0)], running: { _ in true })
        let child = Self.member(101, startedAt: 1)
        meter.look(
            at: Self.at(5),
            members: [Self.root: RunTimes(own: 0, reaped: 0), child: RunTimes(own: 3, reaped: 0)],
            running: { _ in true })

        meter.look(
            at: Self.at(10), members: [Self.root: RunTimes(own: 0, reaped: 5)], running: { $0 != child })

        XCTAssertEqual(meter.used, 5, accuracy: 0.001)
        XCTAssertEqual(meter.cores(over: 30, at: Self.at(10)) ?? 0, 0.5, accuracy: 0.001)
    }

    /// A member alive before the first look counts nothing of that time; when
    /// it goes, its parent's reaped time brings all of it, and all of what it
    /// was last seen with is taken away.
    func testAMemberOlderThanTheFirstLookIsTakenAwayWhole() {
        var meter = RunMeter()
        let child = Self.member(101, startedAt: -30)
        meter.look(
            at: Self.at(0),
            members: [Self.root: RunTimes(own: 0, reaped: 0), child: RunTimes(own: 100, reaped: 0)],
            running: { _ in true })

        meter.look(
            at: Self.at(5), members: [Self.root: RunTimes(own: 0, reaped: 104)], running: { $0 != child })

        XCTAssertEqual(meter.used, 4, accuracy: 0.001)
    }

    /// A member that left the tree alive, under launchd, is let go without a
    /// minus: its parent never reaps it.
    func testAMemberThatLeftTheTreeAliveTakesNothingAway() {
        var meter = RunMeter()
        let child = Self.member(101, startedAt: -30)
        meter.look(
            at: Self.at(0),
            members: [Self.root: RunTimes(own: 1, reaped: 0), child: RunTimes(own: 3, reaped: 0)],
            running: { _ in true })
        meter.look(
            at: Self.at(5),
            members: [Self.root: RunTimes(own: 1, reaped: 0), child: RunTimes(own: 5, reaped: 0)],
            running: { _ in true })

        meter.look(at: Self.at(10), members: [Self.root: RunTimes(own: 1.5, reaped: 0)], running: { _ in true })

        XCTAssertEqual(meter.used, 2.5, accuracy: 0.001)
    }

    /// On a busy machine a run gets one core and waits for four more: it
    /// used one and would have taken five (task 462).
    func testTheWaitingOfTheLivingIsWhatTheyWouldHaveTaken() {
        var meter = RunMeter(since: Self.at(0))
        meter.look(
            at: Self.at(0), members: [Self.root: RunTimes(own: 7, reaped: 0, waiting: 90)], running: { _ in true })
        let child = Self.member(101, startedAt: 1)

        meter.look(
            at: Self.at(5),
            members: [
                Self.root: RunTimes(own: 8, reaped: 0, waiting: 95),
                child: RunTimes(own: 4, reaped: 0, waiting: 15),
            ],
            running: { _ in true })

        XCTAssertEqual(meter.cores(over: 30, at: Self.at(5)) ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(meter.wantedCores(over: 30, at: Self.at(5)) ?? 0, 5, accuracy: 0.001)
    }

    /// The parent that reaps a member takes over its time, not its waiting:
    /// what it waited stays counted, and once.
    func testTheWaitingOfAMemberThatWentStays() {
        var meter = RunMeter(since: Self.at(0))
        meter.look(at: Self.at(0), members: [Self.root: RunTimes(own: 0, reaped: 0)], running: { _ in true })
        let child = Self.member(101, startedAt: 1)
        meter.look(
            at: Self.at(5),
            members: [Self.root: RunTimes(own: 0, reaped: 0), child: RunTimes(own: 3, reaped: 0, waiting: 12)],
            running: { _ in true })

        meter.look(at: Self.at(10), members: [Self.root: RunTimes(own: 0, reaped: 5)], running: { $0 != child })

        XCTAssertEqual(meter.used, 5, accuracy: 0.001)
        XCTAssertEqual(meter.wanted, 17, accuracy: 0.001)
    }

    /// A reading of the waiting that went down (a thread of Linux ended with
    /// its own) takes nothing from the time the run got.
    func testAWaitingThatWentDownTakesNothingAway() {
        var meter = RunMeter()
        meter.look(
            at: Self.at(0), members: [Self.root: RunTimes(own: 0, reaped: 0, waiting: 9)], running: { _ in true })
        meter.look(
            at: Self.at(5), members: [Self.root: RunTimes(own: 5, reaped: 0, waiting: 2)], running: { _ in true })

        XCTAssertEqual(meter.wanted, 5, accuracy: 0.001)
    }

    /// Nor from the others': on Linux a process whose threads ended says
    /// less than before, and what the rest of the run waited stays.
    func testAWaitingThatWentDownLeavesTheOthersTheirs() {
        let other = Self.member(101, startedAt: -30)
        var meter = RunMeter()
        meter.look(
            at: Self.at(0),
            members: [Self.root: RunTimes(own: 0, reaped: 0, waiting: 0), other: RunTimes(own: 0, reaped: 0, waiting: 16)],
            running: { _ in true })
        meter.look(
            at: Self.at(5),
            members: [Self.root: RunTimes(own: 5, reaped: 0, waiting: 16), other: RunTimes(own: 0, reaped: 0, waiting: 0)],
            running: { _ in true })

        XCTAssertEqual(meter.wanted, 21, accuracy: 0.001)
    }

    /// A cycle never takes time away: a reading that went down counts zero.
    func testACycleNeverCountsLessThanNothing() {
        var meter = RunMeter()
        meter.look(at: Self.at(0), members: [Self.root: RunTimes(own: 5, reaped: 0)], running: { _ in true })
        meter.look(at: Self.at(5), members: [Self.root: RunTimes(own: 4, reaped: 0)], running: { _ in true })

        XCTAssertEqual(meter.used, 0)
        XCTAssertTrue(meter.fellShort)
        meter.look(at: Self.at(10), members: [Self.root: RunTimes(own: 4, reaped: 0)], running: { _ in true })
        XCTAssertFalse(meter.fellShort)
    }

    /// The average is over the window asked, from the look nearest its
    /// start; a young run's is since its first look.
    func testTheAverageIsOverItsWindowAndAYoungRunsSinceItsStart() {
        var meter = RunMeter()
        var own: TimeInterval = 0
        for step in 0...12 {
            meter.look(
                at: Self.at(TimeInterval(step) * 5), members: [Self.root: RunTimes(own: own, reaped: 0)],
                running: { _ in true })
            // Two cores for the first half minute, then six.
            own += step < 6 ? 10 : 30
        }

        XCTAssertEqual(meter.cores(over: 30, at: Self.at(60)) ?? 0, 6, accuracy: 0.001)
        XCTAssertEqual(meter.cores(over: 120, at: Self.at(60)) ?? 0, 4, accuracy: 0.001)
        XCTAssertNil(RunMeter().cores(over: 30, at: Self.at(0)))
    }

    /// The ring keeps the last forty looks.
    func testTheRingKeepsFortyLooks() {
        var meter = RunMeter()
        for step in 0..<50 {
            meter.look(
                at: Self.at(TimeInterval(step) * 5), members: [Self.root: RunTimes(own: TimeInterval(step), reaped: 0)],
                running: { _ in true })
        }

        XCTAssertEqual(meter.looks, RunMeter.capacity)
        XCTAssertEqual(meter.cores(over: 1_000, at: Self.at(245)) ?? 0, 0.2, accuracy: 0.001)
    }

    /// The shipped reader says what a process waited for: twice as many busy
    /// threads as the machine has cores leave half of them in line, and a
    /// process asleep waits for nothing.
    func testTheReaderReadsWhatAProcessWaitedForACore() throws {
        let reader = SystemServices.runTimes()
        let found = try SystemServices.libprocSystem().processMetadata(pid: getpid())
        let me = try XCTUnwrap(found).identity
        let before = try XCTUnwrap(reader.times(of: me))
        let threads = LiveHelperDaemon.loadMachine().ncpu * 2
        let busy = Date().addingTimeInterval(0.6)
        let ended = DispatchGroup()
        for _ in 0..<threads {
            ended.enter()
            Thread.detachNewThread {
                while Date() < busy {}
                ended.leave()
            }
        }
        Thread.sleep(forTimeInterval: 0.5)
        // While they live: a thread of Linux takes its waiting along.
        let during = try XCTUnwrap(reader.times(of: me))
        ended.wait()
        XCTAssertGreaterThan(during.waiting - before.waiting, 0.25)

        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate(); sleeper.waitUntilExit() }
        Thread.sleep(forTimeInterval: 0.3)
        let asleep = try XCTUnwrap(try SystemServices.libprocSystem().processMetadata(pid: sleeper.processIdentifier))
        let first = try XCTUnwrap(reader.times(of: asleep.identity))
        Thread.sleep(forTimeInterval: 0.3)
        let second = try XCTUnwrap(reader.times(of: asleep.identity))
        XCTAssertLessThan(second.waiting - first.waiting, 0.05)
    }

    /// The shipped reader reads this very process, and nothing for an
    /// identity whose start time is not the one the pid has now.
    func testTheDarwinReaderReadsAProcessByItsIdentity() throws {
        let found = try SystemServices.libprocSystem().processMetadata(pid: getpid())
        let me = try XCTUnwrap(found).identity
        var spin = 0.0
        for index in 0..<2_000_000 { spin += Double(index).squareRoot() }
        XCTAssertGreaterThan(spin, 0)

        let times = SystemServices.runTimes().times(of: me)

        XCTAssertGreaterThan(try XCTUnwrap(times).own, 0)
        XCTAssertNil(SystemServices.runTimes().times(
            of: ProcessIdentity(pid: me.pid, startTime: me.startTime + 1, uid: me.uid)))
    }
}
