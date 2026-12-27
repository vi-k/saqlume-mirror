import XCTest

@testable import SaqlumeCore

/// When the machine has room for one more heavy run (task 570).
final class MachineRoomTests: XCTestCase {
    private static let start = Date(timeIntervalSince1970: 2_000_000_000)
    private static let gigabyte: UInt64 = 1 << 30
    private let usual = LoadShare(cpus: 7, memoryMB: 9216)

    private var room = MachineRoom(ncpu: 14)
    private var now = MachineRoomTests.start

    /// Looks every five seconds for `seconds`: the runs use `runs` cores and
    /// everybody else `others`.
    private func go(
        _ seconds: Int, runs: Double = 2, others: Double, pressure: MemoryPressureLevel = .normal,
        available: UInt64? = 30 * gigabyte, measured: Bool = true
    ) {
        for _ in 0..<(seconds / 5) {
            let since = now
            now += 5
            room.look(MachineLook(
                at: now, cores: runs + others, runs: measured ? .init(since: since, used: runs * 5) : nil,
                pressure: pressure, availableMemory: available))
        }
    }

    private var answer: MachineRoom.Answer { room.answer(at: now, usual: usual) }

    private func begin(others: Double = 1) {
        room = MachineRoom(ncpu: 14)
        room.look(MachineLook(at: now, cores: others, runs: nil, pressure: .normal, availableMemory: nil))
    }

    func testTheCoresSayNothingBeforeThreeMinutes() {
        begin()
        go(175, others: 10)
        XCTAssertEqual(answer, .usual)
        go(5, others: 10)
        XCTAssertEqual(answer, .busy(.cores(10)))
    }

    func testOthersAtHalfTheCoresAreNotMoreThanHalf() {
        begin()
        go(180, runs: 5, others: 7)
        XCTAssertEqual(answer, .usual)
        go(180, runs: 5, others: 7.5)
        XCTAssertEqual(answer, .busy(.cores(8)))
    }

    /// The runs themselves may take every core.
    func testTheRunsDoNotMakeTheMachineBusy() {
        begin()
        go(180, runs: 13, others: 1)
        XCTAssertEqual(answer, .usual)
    }

    func testBusyLastsTillOthersAreDownToFortyFivePercent() {
        begin()
        go(180, runs: 5, others: 8)
        go(180, runs: 5, others: 6.5)
        XCTAssertEqual(answer, .busy(.cores(7)), "6.3 of 14 is the line")
        go(180, runs: 5, others: 6.2)
        XCTAssertEqual(answer, .usual)
    }

    /// Others at eight cores and light runs leave a third free too.
    func testBusyIsStrongerThanFree() {
        begin()
        go(180, runs: 0.5, others: 8)
        XCTAssertEqual(answer, .busy(.cores(8)))
        go(180, runs: 0.5, others: 6.5)
        XCTAssertEqual(answer, .busy(.cores(7)), "not yet down to 45%")
        go(180, runs: 0.5, others: 6)
        XCTAssertEqual(answer, .free(LoadShare(cpus: 7, memoryMB: 9216)))
    }

    func testAThirdOfTheCoresFreeIsRoomForOneMore() {
        begin()
        go(180, runs: 6, others: 3.5)
        XCTAssertEqual(answer, .usual)
        go(180, runs: 6, others: 3)
        XCTAssertEqual(answer, .free(LoadShare(cpus: 5, memoryMB: 9216)))
    }

    // MARK: - Memory

    func testCriticalMemoryKeepsAPlaceBackAtTheFirstLookAndForAMinute() {
        room.look(MachineLook(at: now, cores: 0, runs: nil, pressure: .critical, availableMemory: nil))
        XCTAssertEqual(answer, .busy(.memory))
        go(60, others: 1, measured: false)
        XCTAssertEqual(answer, .busy(.memory))
        go(5, others: 1)
        XCTAssertEqual(answer, .usual)
    }

    func testCriticalMemoryIsHeardAfterTheMachineSlept() {
        begin()
        go(180, others: 1)
        now += 3_600
        room.look(MachineLook(at: now, cores: 0, runs: nil, pressure: .critical, availableMemory: nil))
        XCTAssertEqual(answer, .busy(.memory))
    }

    func testAWarningAtTheStartOfTheWindowIsNoRoomForMore() {
        begin()
        go(5, others: 1, pressure: .warning, measured: false)
        go(180, others: 1)
        XCTAssertEqual(answer, .usual)
        go(5, others: 1)
        XCTAssertEqual(answer, .free(usual))
    }

    func testAKernelThatSaysNothingOfPressureGoesByTheCores() {
        begin()
        go(180, others: 1, pressure: .unknown)
        XCTAssertEqual(answer, .free(usual))
    }

    /// Half of what is free, and no run on less than half a usual share.
    func testTheShareIsHalfTheFreeMemory() {
        begin()
        go(180, others: 1, available: 12 * Self.gigabyte)
        XCTAssertEqual(answer, .free(LoadShare(cpus: 7, memoryMB: 6144)))
        go(5, others: 1, available: 9 * Self.gigabyte)
        XCTAssertEqual(answer, .free(LoadShare(cpus: 7, memoryMB: 4608)))
        go(5, others: 1, available: 9 * Self.gigabyte - (4 << 20))
        XCTAssertEqual(answer, .usual)
        go(5, others: 1, available: nil)
        XCTAssertEqual(answer, .usual)
    }

    func testAMachineOfOneCoreGivesOne() {
        room = MachineRoom(ncpu: 1)
        room.look(MachineLook(at: now, cores: 0, runs: nil, pressure: .normal, availableMemory: nil))
        go(180, runs: 0.1, others: 0.2)
        XCTAssertEqual(
            room.answer(at: now, usual: LoadShare(cpus: 1, memoryMB: 1024)), .free(LoadShare(cpus: 1, memoryMB: 1024)))
    }

    // MARK: - What the looks are worth

    func testAnOldAnswerIsNone() {
        begin()
        go(180, others: 10)
        XCTAssertEqual(room.answer(at: now + 30, usual: usual), .busy(.cores(10)))
        XCTAssertEqual(room.answer(at: now + 31, usual: usual), .usual)
        XCTAssertEqual(room.answer(at: now - 1, usual: usual), .usual, "the clock was set back")
    }

    func testAGapEmptiesTheWindow() {
        begin()
        go(180, others: 10)
        now += 31
        room.look(MachineLook(
            at: now, cores: 12, runs: .init(since: now - 31, used: 62), pressure: .normal, availableMemory: nil))
        XCTAssertEqual(answer, .usual)
        go(175, others: 10)
        XCTAssertEqual(answer, .usual)
        go(5, others: 10)
        XCTAssertEqual(answer, .busy(.cores(10)))
    }

    /// One look not measured leaves the window as it is, half a minute of them
    /// is a gap.
    func testLooksNotMeasured() {
        begin()
        go(180, others: 10)
        go(5, others: 0, measured: false)
        XCTAssertEqual(answer, .busy(.cores(10)))
        go(5, others: 10)
        XCTAssertEqual(answer, .busy(.cores(10)))
        go(35, others: 10, measured: false)
        XCTAssertEqual(answer, .usual)
        go(5, others: 10)
        XCTAssertEqual(answer, .usual)
    }

    /// The runs' time since an earlier look is not of this stretch.
    func testRunsCountedSinceAnotherLookAreNotMeasured() {
        begin()
        go(175, others: 10)
        now += 5
        room.look(MachineLook(
            at: now, cores: 12, runs: .init(since: now - 10, used: 20), pressure: .normal, availableMemory: nil))
        XCTAssertEqual(answer, .usual)
    }

    func testAfterARunBeganTheMachineIsWatchedAnew() {
        begin()
        go(180, others: 1)
        XCTAssertEqual(answer, .free(usual))
        room.began(at: now)
        XCTAssertEqual(answer, .usual)
        go(175, others: 1)
        XCTAssertEqual(answer, .usual)
        go(5, others: 1)
        XCTAssertEqual(answer, .free(usual))
    }

    func testAfterARunBeganTheMachineIsStillBusy() {
        begin()
        go(180, others: 10)
        room.began(at: now)
        XCTAssertEqual(answer, .busy(.cores(10)))
    }
}
