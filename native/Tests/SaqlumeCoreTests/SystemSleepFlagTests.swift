import Foundation
import XCTest
@testable import SaqlumeCore

/// Owning a flag that belongs to the machine.
///
/// `SleepDisabled` has no reference count, no owner and no expiry: it survives
/// the process that raised it and the reboot after that. So the only thing that
/// keeps a Mac from staying awake forever is this bookkeeping — a marker beside
/// the socket saying the standing flag may be ours, and a rule never to lower
/// anything else.
final class SystemSleepFlagTests: XCTestCase {
    func testRaisingWritesTheFlagAndClaimsItBeforeTheWrite() throws {
        let fixture = FlagFixture()

        try fixture.flag.raise()

        XCTAssertEqual(fixture.writer.writes, [true])
        XCTAssertTrue(fixture.markerExists)
        // The marker goes down before the write, so a helper killed between the
        // two still knows the flag may be its own.
        XCTAssertEqual(fixture.writer.markerAtFirstWrite, true)
    }

    func testRaisingAnAlreadyStandingOwnFlagWritesNothing() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.writes = []

        try fixture.flag.raise()

        XCTAssertEqual(fixture.writer.writes, [])
        XCTAssertTrue(fixture.markerExists)
    }

    func testAForeignFlagIsNeitherRaisedNorLowered() throws {
        let fixture = FlagFixture()
        fixture.reader.disabled = true   // someone else's: no marker of ours

        try fixture.flag.raise()
        try fixture.flag.lower()

        XCTAssertEqual(fixture.writer.writes, [])
        XCTAssertFalse(fixture.markerExists)
        XCTAssertEqual(fixture.flag.isRaised(), true)
        XCTAssertFalse(fixture.flag.isOurs())
    }

    func testLoweringClearsTheFlagAndTheMarker() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.writes = []

        try fixture.flag.lower()

        XCTAssertEqual(fixture.writer.writes, [false])
        XCTAssertFalse(fixture.markerExists)
    }

    /// The case a killed helper leaves behind: the flag stands, the marker says
    /// it is ours, and the next run is the only thing that can put it down.
    func testAnInheritedMarkerLetsTheNextRunLowerTheFlag() throws {
        let fixture = FlagFixture()
        fixture.writeMarkerByHand()
        fixture.reader.disabled = true

        try fixture.flag.lower()

        XCTAssertEqual(fixture.writer.writes, [false])
        XCTAssertFalse(fixture.markerExists)
    }

    /// The flag cannot be lowered without the grant either, and this is why
    /// `scripts/install-lid-grant.sh --remove` lowers it itself: a grant taken
    /// away while the flag stands would leave the Mac awake forever, with the
    /// marker naming an owner who has lost the right to act on it.
    func testLoweringWithoutTheGrantSaysSoAndKeepsTheMarker() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.writes = []
        fixture.writer.granted = false   // the grant went away under us

        XCTAssertThrowsError(try fixture.flag.lower()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .notGranted)
        }
        XCTAssertEqual(fixture.writer.writes, [])
        XCTAssertEqual(fixture.reader.disabled, true)
        // Kept on purpose: when the grant comes back, this marker is the only
        // thing that lets the next run put the flag down.
        XCTAssertTrue(fixture.markerExists)
    }

    /// The flag outlives us, so raising one we cannot record as ours would leave
    /// the machine awake with nobody allowed to lower it.
    func testAFlagThatCannotBeClaimedIsNotRaised() throws {
        let fixture = FlagFixture(marker: URL(fileURLWithPath: "/dev/null/nope/marker"))

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .markerUnwritable)
        }
        XCTAssertEqual(fixture.writer.writes, [])
    }

    func testAMissingGrantIsItsOwnFailure() throws {
        let fixture = FlagFixture()
        fixture.writer.granted = false

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .notGranted)
        }
        XCTAssertEqual(fixture.writer.writes, [])
        XCTAssertFalse(fixture.markerExists)
    }

    /// A command that exits zero without the property moving is a refusal
    /// wearing a success, and the hold it reports would be imaginary.
    func testAWriteTheKernelDidNotTakeIsAFailure() throws {
        let fixture = FlagFixture()
        fixture.writer.ignoresWrites = true

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .readbackDisagrees)
        }
        // The command said yes: the kernel may yet move, and the marker stays
        // for that.
        XCTAssertTrue(fixture.markerExists)
    }

    func testAnUnreadableKernelIsNotTakenForAnEmptyOne() throws {
        let fixture = FlagFixture()
        fixture.reader.disabled = nil

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .unreadable)
        }
        XCTAssertEqual(fixture.writer.writes, [])
    }

    // MARK: - A marker with no flag of ours under it

    /// A write the command refused leaves nothing of ours to raise the flag: it
    /// lay down before the write, and the command is over. A marker kept now
    /// would claim whatever flag stands next — the owner's own `pmset`, or
    /// another app's — and the first release would lower it.
    func testARefusedRaiseTakesItsMarkerBack() {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandRejected("a password is required")

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(
                error as? SystemSleepFlagError,
                .commandRejected("a password is required")
            )
        }
        XCTAssertFalse(fixture.markerExists)
        XCTAssertEqual(fixture.reader.disabled, false)
    }

    /// The case the model found: `tool/sleep_model/`, world `stale_marker`.
    func testTheOwnersFlagRaisedAfterARefusedRaiseIsLeftStanding() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandFailed(1)
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil
        // The owner's own `pmset -a disablesleep 1`.
        fixture.reader.disabled = true

        try fixture.flag.lower()

        XCTAssertEqual(fixture.writer.writes, [true])
        XCTAssertEqual(fixture.reader.disabled, true)
        XCTAssertFalse(fixture.flag.isOurs())
    }

    /// A command past its limit is not over: it runs on, and may raise the
    /// flag after this. The marker stays for it: a flag of ours without one
    /// is a Mac nobody may put to sleep.
    func testATimedOutRaiseKeepsItsMarker() {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .commandTimedOut)
        }
        XCTAssertTrue(fixture.markerExists)
    }

    /// Down already: nothing to write, and no grant needed to say so. An owner
    /// who took the grant away and lowered the flag by hand leaves a marker
    /// that only this puts away.
    func testLoweringAFlagAlreadyDownPutsTheMarkerAwayWithoutAWrite() throws {
        let fixture = FlagFixture()
        fixture.writeMarkerByHand()
        fixture.writer.granted = false

        try fixture.flag.lower()

        XCTAssertEqual(fixture.writer.writes, [])
        XCTAssertFalse(fixture.markerExists)
    }

    // MARK: - A write that outgrew its limit

    /// One write at a time: the one still running decides where the flag
    /// lands, and a second one under it would only race it.
    func testARaiseWritesNothingWhileAnEarlierOneRuns() {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .writeInFlight)
        }

        XCTAssertEqual(fixture.writer.writes, [true])
        XCTAssertTrue(fixture.markerExists)
    }

    /// Lowering under a raise still running would be undone when the raise
    /// lands, with the marker gone by then: a Mac nobody may put to sleep.
    func testALoweringWritesNothingWhileARaiseRuns() {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil

        XCTAssertThrowsError(try fixture.flag.lower()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .writeInFlight)
        }

        XCTAssertEqual(fixture.writer.writes, [true])
        XCTAssertTrue(fixture.markerExists)
    }

    /// A flag standing while a lowering of ours runs is no firm hold: the
    /// lowering may land any moment.
    func testAStandingFlagIsNoFirmHoldWhileALoweringRuns() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.lower())
        fixture.writer.failure = nil

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .writeInFlight)
        }

        XCTAssertEqual(fixture.writer.writes, [true, false])
    }

    // MARK: - How it ended

    /// Landed: the flag is ours, as if the raise had answered in time.
    func testALateRaiseThatLandedIsOursToLower() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil

        fixture.writer.end(.landed)

        XCTAssertTrue(fixture.markerExists)
        try fixture.flag.raise()
        try fixture.flag.lower()
        XCTAssertEqual(fixture.writer.writes, [true, false])
        XCTAssertEqual(fixture.reader.disabled, false)
        XCTAssertFalse(fixture.markerExists)
    }

    /// Refused: nothing of ours is left to raise the flag, and the owner's
    /// own flag raised after it is the owner's.
    func testALateRaiseRefusedTakesItsMarkerBack() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil

        fixture.writer.end(.refused)
        fixture.reader.disabled = true   // the owner's own `pmset`

        XCTAssertFalse(fixture.markerExists)
        try fixture.flag.lower()
        XCTAssertEqual(fixture.writer.writes, [true])
        XCTAssertEqual(fixture.reader.disabled, true)
    }

    /// The case the model found: a lowering that landed late, the owner's
    /// flag raised after it, and the next release lowering that flag
    /// because the marker was still there (`tool/sleep_model/`, world
    /// `hung_write`).
    func testALateLoweringThatLandedTakesTheMarker() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.lower())
        fixture.writer.failure = nil

        fixture.writer.end(.landed)
        fixture.reader.disabled = true   // the owner's own `pmset`

        XCTAssertFalse(fixture.markerExists)
        try fixture.flag.lower()
        XCTAssertEqual(fixture.writer.writes, [true, false])
        XCTAssertEqual(fixture.reader.disabled, true)
    }

    /// Refused: the flag still stands and is still ours, and the lowering
    /// the controller owes puts it down.
    func testALateLoweringRefusedLeavesTheFlagOursToLower() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.lower())
        fixture.writer.failure = nil

        fixture.writer.end(.refused)

        XCTAssertTrue(fixture.markerExists)
        try fixture.flag.lower()
        XCTAssertEqual(fixture.writer.writes, [true, false, false])
        XCTAssertEqual(fixture.reader.disabled, false)
        XCTAssertFalse(fixture.markerExists)
    }

    /// An end that cannot be told is a raise that may still land: the flag
    /// found down is written down rather than taken at its word.
    func testALateRaiseOfUnknownEndIsStillWrittenDown() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil

        fixture.writer.end(.unknown)

        XCTAssertTrue(fixture.markerExists)
        try fixture.flag.lower()
        XCTAssertEqual(fixture.writer.writes, [true, false])
        XCTAssertFalse(fixture.markerExists)
    }

    /// The end may be heard before the write has even returned its timeout,
    /// and must not be undone by it.
    func testAnEndHeardBeforeTheTimeoutReturnsStands() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        fixture.writer.endsAtOnce = .refused

        XCTAssertThrowsError(try fixture.flag.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .commandTimedOut)
        }

        XCTAssertFalse(fixture.markerExists)
        fixture.writer.failure = nil
        fixture.writer.endsAtOnce = nil
        try fixture.flag.raise()
        XCTAssertEqual(fixture.writer.writes, [true, true])
    }

    // MARK: - A write the run before left running

    /// The trace names the process writing, and it is on disk while that
    /// process runs and only then.
    func testATraceIsOnDiskOnlyWhileItsWriteRuns() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()

        XCTAssertEqual(fixture.writer.traceAtWrite, [true])
        XCTAssertFalse(fixture.traceExists)

        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.lower())
        XCTAssertTrue(fixture.traceExists)
        fixture.writer.end(.landed)
        XCTAssertFalse(fixture.traceExists)
    }

    func testARefusedWriteTakesItsTraceAway() {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandFailed(1)

        XCTAssertThrowsError(try fixture.flag.raise())

        XCTAssertEqual(fixture.writer.traceAtWrite, [true])
        XCTAssertFalse(fixture.traceExists)
    }

    /// The case the model found: the helper gone while its raise runs, and
    /// the next one taking the marker away under a flag still down, before
    /// the raise lands (`tool/sleep_model/`, world `hung_gone`). Seen by its
    /// trace, the write is waited for as if it were the next one's own.
    func testTheNextRunWaitsForAWriteTheRunBeforeLeftRunning() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil
        let next = fixture.nextRun()

        XCTAssertThrowsError(try next.lower()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .writeInFlight)
        }
        XCTAssertThrowsError(try next.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .writeInFlight)
        }
        XCTAssertTrue(fixture.markerExists)
        XCTAssertEqual(fixture.writer.writes, [true])

        // It lands after all, with nobody left to hear it.
        fixture.writer.end(.landed, heard: false)

        try next.lower()
        XCTAssertEqual(fixture.writer.writes, [true, false])
        XCTAssertEqual(fixture.reader.disabled, false)
        XCTAssertFalse(fixture.markerExists)
        XCTAssertFalse(fixture.traceExists)
    }

    /// A flag standing while a lowering of the run before goes on is no
    /// firm hold, as with a lowering of this run's own.
    func testNoFirmHoldWhileALoweringOfTheRunBeforeRuns() throws {
        let fixture = FlagFixture()
        try fixture.flag.raise()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.lower())
        fixture.writer.failure = nil
        let next = fixture.nextRun()

        XCTAssertThrowsError(try next.raise()) { error in
            XCTAssertEqual(error as? SystemSleepFlagError, .writeInFlight)
        }
        XCTAssertEqual(fixture.writer.writes, [true, false])
    }

    /// Its process gone, the write is over, and the flag is read as it is.
    func testATraceWhoseProcessIsGoneIsPutAway() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil
        let next = fixture.nextRun()
        fixture.writer.end(.refused, heard: false)

        try next.lower()

        XCTAssertEqual(fixture.writer.writes, [true])
        XCTAssertFalse(fixture.markerExists)
        XCTAssertFalse(fixture.traceExists)
    }

    /// A pid comes back as somebody else's process once its own is gone,
    /// and the start tells the two apart.
    func testATraceWhosePidCameBackAsAnotherProcessIsPutAway() throws {
        let fixture = FlagFixture()
        fixture.writer.failure = .commandTimedOut
        XCTAssertThrowsError(try fixture.flag.raise())
        fixture.writer.failure = nil
        let next = fixture.nextRun()
        fixture.writer.end(.refused, heard: false)
        fixture.processes.starts[fixture.writer.pid] =
            ProcessStart(seconds: 1_900_000_000, microseconds: 0)

        try next.raise()

        XCTAssertEqual(fixture.writer.writes, [true, true])
        XCTAssertEqual(fixture.reader.disabled, true)
    }

    /// A trace that cannot be read names nothing to wait for.
    func testABrokenTraceIsPutAway() throws {
        let fixture = FlagFixture()
        fixture.writeMarkerByHand()
        FileManager.default.createFile(
            atPath: fixture.trace.path, contents: Data("{".utf8)
        )

        try fixture.flag.lower()

        XCTAssertFalse(fixture.traceExists)
        XCTAssertFalse(fixture.markerExists)
    }

    /// Without its start the pid alone could name another process by the
    /// time the next run looks, and a write waited for that never ends is
    /// a hold never firm again. No trace is the code before it.
    func testAWriteWhoseStartCannotBeReadLeavesNoTrace() {
        let fixture = FlagFixture()
        fixture.processes.unreadable = true
        fixture.writer.failure = .commandTimedOut

        XCTAssertThrowsError(try fixture.flag.raise())

        XCTAssertEqual(fixture.writer.traceAtWrite, [false])
    }
}

private final class FlagFixture {
    let reader = FakeSleepDisabledReader()
    let processes = FakeProcessStarts()
    let writer: FakeSleepDisableWriter
    let marker: URL
    let trace: URL
    let flag: SystemSleepFlag

    init(marker: URL? = nil) {
        let directory = FileManager.default.temporaryDirectory
        self.marker = marker ?? directory
            .appendingPathComponent("saqlume-flag-\(UUID().uuidString)")
        trace = directory
            .appendingPathComponent("saqlume-flag-trace-\(UUID().uuidString)")
        writer = FakeSleepDisableWriter(
            reader: reader, processes: processes,
            marker: self.marker, trace: trace
        )
        flag = SystemSleepFlag(
            reader: reader, writer: writer, marker: self.marker, trace: trace,
            processes: processes
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: marker)
        try? FileManager.default.removeItem(at: trace)
    }

    var markerExists: Bool { FileManager.default.fileExists(atPath: marker.path) }
    var traceExists: Bool { FileManager.default.fileExists(atPath: trace.path) }

    /// The helper started after this one is gone: the same disk, the same
    /// machine, and nothing of what this one kept in memory.
    func nextRun() -> SystemSleepFlag {
        SystemSleepFlag(
            reader: reader, writer: writer, marker: marker, trace: trace,
            processes: processes
        )
    }

    func writeMarkerByHand() {
        FileManager.default.createFile(atPath: marker.path, contents: Data())
    }
}

private final class FakeSleepDisabledReader: SleepDisabledReading, @unchecked Sendable {
    var disabled: Bool? = false

    func isDisabled() -> Bool? { disabled }
}

/// The processes of the machine: a write's own while it runs.
private final class FakeProcessStarts:
    ProcessStartReading, @unchecked Sendable
{
    var starts: [Int32: ProcessStart] = [:]
    var unreadable = false

    func startTime(of pid: Int32) -> ProcessStart? {
        unreadable ? nil : starts[pid]
    }
}

private final class FakeSleepDisableWriter: SleepDisableWriting, @unchecked Sendable {
    var granted = true
    var ignoresWrites = false
    /// Thrown after the write is counted, with the flag left where it was.
    /// `.commandTimedOut` leaves the write running, for `end(_:)` to end.
    var failure: SystemSleepFlagError?
    /// Ends a write that timed out before it throws, as a command that ends
    /// right past its limit may.
    var endsAtOnce: LateSleepWrite?
    var writes: [Bool] = []
    var markerAtFirstWrite: Bool?
    /// Whether the trace was on disk while each write ran.
    var traceAtWrite: [Bool] = []
    /// Every write runs as this pid, each with a start of its own.
    let pid: Int32 = 4242
    private var running:
        (disabled: Bool, ended: @Sendable (LateSleepWrite) -> Void)?
    private let reader: FakeSleepDisabledReader
    private let processes: FakeProcessStarts
    private let marker: URL
    private let trace: URL

    init(
        reader: FakeSleepDisabledReader,
        processes: FakeProcessStarts,
        marker: URL,
        trace: URL
    ) {
        self.reader = reader
        self.processes = processes
        self.marker = marker
        self.trace = trace
    }

    func isGranted() -> Bool { granted }

    func write(
        disabled: Bool,
        started: (Int32) -> Void,
        ended: @escaping @Sendable (LateSleepWrite) -> Void
    ) throws {
        if writes.isEmpty {
            markerAtFirstWrite = FileManager.default.fileExists(atPath: marker.path)
        }
        writes.append(disabled)
        processes.starts[pid] = ProcessStart(
            seconds: 1_800_000_000, microseconds: writes.count
        )
        started(pid)
        traceAtWrite.append(FileManager.default.fileExists(atPath: trace.path))
        if let failure {
            if failure == .commandTimedOut {
                running = (disabled, ended)
                if let endsAtOnce { end(endsAtOnce) }
            } else {
                processes.starts[pid] = nil
            }
            throw failure
        }
        processes.starts[pid] = nil
        guard !ignoresWrites else { return }
        reader.disabled = disabled
    }

    /// Ends the write left running, as its command would; one that landed
    /// has moved the flag by then. Not `heard` is the helper that started
    /// it gone by then: nobody is told.
    func end(_ how: LateSleepWrite, heard: Bool = true) {
        guard let running else { return XCTFail("no write is running") }
        self.running = nil
        processes.starts[pid] = nil
        if how == .landed { reader.disabled = running.disabled }
        if heard { running.ended(how) }
    }
}
