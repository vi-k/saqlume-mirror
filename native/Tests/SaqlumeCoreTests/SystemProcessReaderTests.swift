#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The output being parsed is the one this machine actually printed — the lines
/// with a resident size in them on 2026-09-06, the rest on 2026-08-31 — kept
/// verbatim in the cases below rather than invented. Column widths shift with the
/// values, which is exactly why the parser must not count characters.
final class SystemProcessReaderTests: XCTestCase {
    func testReadsAProcessNobodyElseWouldShowUs() throws {
        let line = "  400     1    88 Thu Aug 20 03:29:05 2026     3813:22.95 118464 "
            + "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer"

        let samples = SystemProcessReader.parse(line)

        XCTAssertEqual(samples.count, 1)
        let windowServer = try XCTUnwrap(samples.first)
        XCTAssertEqual(windowServer.pid, 400)
        XCTAssertEqual(windowServer.parentPID, 1)
        XCTAssertEqual(windowServer.uid, 88)
        XCTAssertEqual(windowServer.startedAt, Self.date(month: 8, day: 20, hour: 3, minute: 29, second: 5))
        XCTAssertEqual(
            windowServer.programPath,
            "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer"
        )
        // 3813 minutes and 22.95 seconds, which is sixty-three hours: `ps` does not
        // roll minutes into hours, and a parser that assumed hours would read this as
        // two days of processor time.
        XCTAssertEqual(windowServer.cpuTimeNanoseconds, 228_802_950_000_000)
        // 118464 kibibytes, as `ps` prints it, in the bytes the panel speaks.
        XCTAssertEqual(windowServer.residentBytes, 121_307_136)
    }

    /// A program path can contain spaces, and `comm` is the last column precisely so
    /// that it may. Splitting the line on whitespace throws away half of such a path.
    func testAProgramPathKeepsItsSpaces() throws {
        let line = "  912   1  501 Thu Aug 20 03:29:05 2026 0:52.04 40960 "
            + "/Applications/My App.app/Contents/MacOS/My App"

        let sample = try XCTUnwrap(SystemProcessReader.parse(line).first)

        XCTAssertEqual(sample.programPath, "/Applications/My App.app/Contents/MacOS/My App")
        XCTAssertEqual(sample.cpuTimeNanoseconds, 52_040_000_000)
    }

    /// Three shapes of the same column. Which one `ps` prints depends on how long the
    /// process has been running, so a reader that knows only the common one starts
    /// lying on exactly the long-lived processes this rule is about.
    func testEveryShapeOfTheProcessorTimeColumnIsRead() throws {
        let cases: [(String, UInt64)] = [
            ("0:52.04", 52_040_000_000),
            ("197:38.69", 11_858_690_000_000),
            ("1-02:03:04", 93_784_000_000_000),
        ]

        for (printed, expected) in cases {
            let line = "  1     0     0 Thu Aug 20 03:28:44 2026 \(printed) 23024 /sbin/launchd"
            let sample = try XCTUnwrap(SystemProcessReader.parse(line).first, printed)
            XCTAssertEqual(sample.cpuTimeNanoseconds, expected, printed)
        }
    }

    /// A line this reader cannot make sense of is dropped rather than guessed at, and
    /// dropping it must not cost the lines around it: one unreadable process is not a
    /// reason to stop watching the machine.
    func testAnUnreadableLineIsDroppedAndItsNeighboursSurvive() {
        let output = """
          1     0     0 Thu Aug 20 03:28:44 2026 197:38.69 23024 /sbin/launchd
        ps: something went wrong

          400     1    88 Thu Aug 20 03:29:05 2026 3037:15.34 118464 /usr/bin/true
        """

        let samples = SystemProcessReader.parse(output)

        XCTAssertEqual(samples.map(\.pid), [1, 400])
    }

    func testNothingPrintedIsNoProcesses() {
        XCTAssertEqual(SystemProcessReader.parse(""), [])
    }

    #if os(macOS)
    /// The one case that talks to the real machine. Everything above proves the
    /// parser against a line written down by hand; this proves the line is the shape
    /// `ps` still prints, which no fixture can. `launchd` is pid 1 under uid 0 on
    /// every Mac, and it is the process most certain to be running.
    func testTheRealCallSeesTheProcessEveryMacIsRunning() throws {
        let printed = try DarwinSystemProcessListing().list()

        let samples = SystemProcessReader.parse(printed)

        let launchd = try XCTUnwrap(samples.first { $0.pid == 1 }, "\(samples.count) processes")
        XCTAssertEqual(launchd.uid, 0)
        XCTAssertEqual(launchd.basename, "launchd")
        XCTAssertGreaterThan(launchd.cpuTimeNanoseconds, 0)
        // The column that arrived last: a `ps` that stopped printing it, or printed
        // it somewhere else, would leave every process holding nothing.
        XCTAssertGreaterThan(launchd.residentBytes, 0)
        // And it sees more than our own user's processes, which is the entire reason
        // this exists: `libproc` refuses to describe anybody else's.
        XCTAssertTrue(samples.contains { $0.uid != getuid() })
    }
    #endif

    /// `ps` prints `lstart` in the language it is handed, and the shell the owner
    /// works in speaks Russian: «воскресенье,  6 сентября 2026 г. 22:14:30» is six
    /// words where the parser counts five, so every line shifts and the machine
    /// looks empty. Nothing showed in production — under `launchd` there is no
    /// locale — and the check was green only because it was run under `LC_ALL=C`.
    /// The call has to fix the child's language itself rather than hope for it.
    func testTheRealCallReadsTheMachineWhateverLanguageTheShellSpeaks() throws {
        let inherited = ProcessInfo.processInfo.environment["LC_ALL"]
        setenv("LC_ALL", "ru_RU.UTF-8", 1)
        defer {
            if let inherited { setenv("LC_ALL", inherited, 1) } else { unsetenv("LC_ALL") }
        }

        let printed = try DarwinSystemProcessListing().list()

        let samples = SystemProcessReader.parse(printed)
        XCTAssertNotNil(samples.first { $0.pid == 1 }, "\(samples.count) processes")
    }

    /// Both halves of the child's language, each measured on this machine on
    /// 2026-09-07. `LC_TIME` decides what `lstart` is printed in, and the parser
    /// reads the English form. `LC_CTYPE` decides what `ps` calls printable: with no
    /// locale at all — which is exactly what `launchd` hands the helper — a program
    /// path in Cyrillic arrives as `M-PM-:M-PM-0`, and the panel would name programs
    /// by their escapes. `LC_ALL` outranks both categories, so it has to go before
    /// either of them means anything.
    func testTheChildIsToldItsLanguageRatherThanInheritingIt() {
        let child = DarwinSystemProcessListing.childEnvironment(
            inheriting: ["LC_ALL": "ru_RU.UTF-8", "LANG": "ru_RU.UTF-8", "PATH": "/usr/bin"]
        )

        XCTAssertNil(child["LC_ALL"])
        XCTAssertEqual(child["LC_TIME"], "C")
        XCTAssertEqual(child["LC_CTYPE"], "UTF-8")
        // Everything else belongs to whoever started us and is handed on untouched.
        XCTAssertEqual(child["PATH"], "/usr/bin")
    }

    // MARK: - What the stuck-process rule is handed

    /// The divorce from the rule about forgotten descendants, in the only place it
    /// can be made: a process an agent left behind belongs to that rule, which knows
    /// the state of its session and waits accordingly. Judged by both, one process
    /// would give the owner two incidents about it.
    func testAProcessInsideAnAgentTreeIsLeftToTheRuleThatOwnsIt() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        let root = Self.ownProcess(pid: 100, cores: 0.5)
        let child = Self.ownProcess(pid: 101, parentPID: 100, cores: 1.5)
        let stranger = Self.ownProcess(pid: 900, cores: 1.5)
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child.identity])

        let carried = LiveHelperDaemon.stuckProcessRuleInputs(
            processes: [root, child, stranger],
            sessionRoots: [root.identity],
            membership: membership,
            measuredSystemProcesses: [],
            processorCount: 8,
            observedAt: now
        )

        XCTAssertEqual(carried.map(\.programName), ["dart"])
        XCTAssertEqual(carried.map(\.targetIdentity), ["owner-900-1000"])
        XCTAssertEqual(carried.map(\.origin), [.owner])
    }

    /// A process of another user has no accumulated share to read — `ps` gives total
    /// processor time and nothing else — so the first sighting can only be a
    /// beginning. Reading it as a share would report every long-lived daemon as
    /// burning the machine the moment the helper starts.
    func testAForeignProcessIsMeasuredByTheDifferenceBetweenTwoSightings() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var meter = SystemProcessCPUMeter()

        let first = meter.cores(
            of: [Self.systemProcess(cpuSeconds: 10_000)],
            at: now,
            processorCount: 8
        )
        // Five seconds later it has spent two and a half more: half a core.
        let second = meter.cores(
            of: [Self.systemProcess(cpuSeconds: 10_002.5)],
            at: now.addingTimeInterval(5),
            processorCount: 8
        )

        XCTAssertTrue(first.isEmpty, "a first sighting cannot be a share")
        XCTAssertEqual(second.map(\.cores), [CoreEquivalents(cores: 0.5)])
    }

    /// And what the meter measured reaches the rule as one of its candidates, whose
    /// process it is included.
    func testAMeasuredForeignProcessIsCarriedAsTheMachinesOwn() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)

        let carried = LiveHelperDaemon.stuckProcessRuleInputs(
            processes: [],
            sessionRoots: [],
            membership: DescendantMembership(),
            measuredSystemProcesses: [
                (Self.systemProcess(cpuSeconds: 10_000), CoreEquivalents(cores: 0.5)),
            ],
            processorCount: 8,
            observedAt: now
        )

        XCTAssertEqual(carried.map(\.origin), [.system])
        XCTAssertEqual(carried.first?.programName, "WindowServer")
        XCTAssertEqual(carried.first?.targetIdentity, "system-400-1776999000")
        XCTAssertEqual(carried.first?.cpuCores, CoreEquivalents(cores: 0.5))
    }

    /// Two bounds, as for the descendants input: a floor under the most sensitive
    /// band the rule has, and a cap on how many processes ride the queue each cycle.
    func testOnlyLoadedProcessesRideTheCycleAndNoMoreThanForty() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        let membership = DescendantMembership()
        let idle = Self.ownProcess(pid: 500, cores: 0.19)
        let busy = (0..<41).map { Self.ownProcess(pid: Int32(600 + $0), cores: 0.25 + Double($0) / 10) }

        let carried = LiveHelperDaemon.stuckProcessRuleInputs(
            processes: [idle] + busy,
            sessionRoots: [],
            membership: membership,
            measuredSystemProcesses: [],
            processorCount: 8,
            observedAt: now
        )

        XCTAssertEqual(carried.count, 40)
        XCTAssertEqual(carried.first?.cpuCores, CoreEquivalents(cores: 4.25))
        XCTAssertFalse(carried.contains { $0.targetIdentity == "owner-500-1000" })
    }

    private static func ownProcess(
        pid: Int32,
        parentPID: Int32 = 1,
        cores: Double,
        startTime: UInt64 = 1_000
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: getuid()),
            parentPID: parentPID,
            resolvedExecutablePath: "/opt/homebrew/bin/dart",
            cwd: "/Users/owner/probe",
            cpuPercent: MachineCPUShare(cores: CoreEquivalents(cores: cores), processorCount: 8),
            residentBytes: 1_024,
            basename: "dart"
        )
    }

    private static func systemProcess(cpuSeconds: Double) -> SystemProcessSample {
        SystemProcessSample(
            pid: 400,
            parentPID: 1,
            uid: 88,
            startedAt: Date(timeIntervalSince1970: 1_776_999_000),
            programPath: "/System/Library/PrivateFrameworks/SkyLight.framework/"
                + "Resources/WindowServer",
            cpuTimeNanoseconds: UInt64(cpuSeconds * 1_000_000_000),
            residentBytes: 121_307_136
        )
    }

    private static func date(
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int
    ) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        // The machine's own zone, because `lstart` is printed in it and the test
        // would otherwise pass only where it was written.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar.date(from: components)!
    }
}
