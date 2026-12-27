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

/// The pseudo-terminal pool: the gauge that counts it, the census that names
/// who holds it, and the rule that judges it. See
/// `docs/records/2026-11-03-orphan-reaper-design.md`.
final class PtyPoolTests: XCTestCase {
    // MARK: - Gauge

    /// `/dev` on this Mac, 2026-11-03, cut down: taken terminals, the six
    /// BSD names that are always there, and the neighbours a loose filter
    /// would let in.
    func testTheGaugeCountsOnlyTtysFollowedByDigits() {
        let names = [
            "ttys000", "ttys001", "ttys123",
            "ttys", "ttysa", "ttysf", "ttys00a", "ttys001 ", "xttys002",
            "tty", "ttyp0", "ttyv1", "ptmx", "console", "null", "ttys٣",
        ]
        let gauge = PtyPoolGauge(listDevices: { names }, readLimit: { 511 })

        XCTAssertEqual(gauge.read(), PtyPool(used: 3, limit: 511))
    }

    /// Nothing to say is not an empty pool: a rule handed `0 of 511` would
    /// close the incident about a pool it could not read.
    func testAHalfThatCannotBeReadIsNoPoolAtAll() {
        struct Unlisted: Error {}
        XCTAssertNil(PtyPoolGauge(listDevices: { ["ttys000"] }, readLimit: { nil }).read())
        XCTAssertNil(PtyPoolGauge(listDevices: { ["ttys000"] }, readLimit: { 0 }).read())
        XCTAssertNil(PtyPoolGauge(listDevices: { throw Unlisted() }, readLimit: { 511 }).read())
    }

    /// The real boundary, read-only: the limit is an `int` and the listing
    /// needs no privileges. A double could not say the wrong width.
    func testTheShippedGaugeReadsThisMachinesPool() throws {
        let pool = try XCTUnwrap(PtyPoolGauge.system().read())
        XCTAssertGreaterThan(pool.limit, 0)
        XCTAssertLessThanOrEqual(pool.used, pool.limit)
    }

    // MARK: - Census

    /// Distinct terminals per program: two `tmux` sharing one hold three
    /// between them, not four. The processes are those that hold any.
    func testTheCensusNamesTheProgramHoldingTheMostDistinctTerminals() {
        let files = FixtureOpenFiles()
        files.set([
            1: ["/dev/ttys001", "/dev/ttys002"],
            2: ["/dev/ttys002", "/dev/ttys003"],
            3: ["/usr/lib/dyld"],
            4: ["/dev/ttys004", "/dev/ttys005"],
        ])
        let processes = [
            process(1, "tmux"), process(2, "tmux"), process(3, "tmux"), process(4, "zsh"),
        ]

        XCTAssertEqual(
            PtyHolderCensus.top(of: processes, openFiles: files.paths),
            PtyHolders(program: "tmux", terminals: 3, processes: 2)
        )
    }

    /// The same names the gauge counts, and only under `/dev/`: the master
    /// side, the old BSD names and a file that merely ends like one are not
    /// terminals anyone took from the pool.
    func testTheCensusCountsOnlyPseudoTerminalPaths() {
        let files = FixtureOpenFiles()
        files.set([
            1: ["/dev/ptmx", "/dev/ttysa", "/dev/ttys", "/dev/tty", "/tmp/ttys001",
                "/dev/ttys001/x", "/dev/null"],
        ])

        XCTAssertNil(PtyHolderCensus.top(of: [process(1, "cmux")], openFiles: files.paths))
    }

    /// Ties go to more processes, then to the name that sorts first, so one
    /// machine names one program however the dictionary happens to order.
    func testATieIsBrokenTheSameWayEveryTime() {
        let files = FixtureOpenFiles()
        files.set([
            1: ["/dev/ttys001"], 2: ["/dev/ttys001"],
            3: ["/dev/ttys002"],
            4: ["/dev/ttys003"],
        ])
        let twoProcesses = [process(1, "zsh"), process(2, "zsh"), process(3, "bash")]
        XCTAssertEqual(
            PtyHolderCensus.top(of: twoProcesses, openFiles: files.paths)?.program,
            "zsh"
        )
        let byName = [process(4, "zsh"), process(3, "bash")]
        XCTAssertEqual(PtyHolderCensus.top(of: byName, openFiles: files.paths)?.program, "bash")
    }

    /// Somebody else's processes are not asked about: `libproc` would refuse,
    /// and a refusal reads the same as holding nothing.
    func testTheCensusAsksOnlyAboutTheMonitoredUser() {
        let files = FixtureOpenFiles()
        files.set([1: ["/dev/ttys001"], 2: ["/dev/ttys002"]])
        let clock = FixtureClock(Date(timeIntervalSince1970: 2_000_000_000))
        var census = PtyHolderCensus(
            monitoredUID: 501,
            openFiles: files.paths,
            clock: clock.monotonic
        )

        let top = census.top(of: [process(1, "cmux", uid: 501), process(2, "cmux", uid: 502)])

        XCTAssertEqual(top, PtyHolders(program: "cmux", terminals: 1, processes: 1))
        XCTAssertEqual(files.askedCount, 1)
    }

    /// The walk lists every descriptor of every process, so it happens at
    /// most once a minute. In between the last answer stands, even when the
    /// machine has moved: the leak the rule names does not change its name in
    /// a minute, and the walk costs the same each time.
    func testTheCensusWalksAtMostOnceAMinute() {
        let files = FixtureOpenFiles()
        files.set([1: ["/dev/ttys001"]])
        let clock = FixtureClock(Date(timeIntervalSince1970: 2_000_000_000))
        var census = PtyHolderCensus(openFiles: files.paths, clock: clock.monotonic)
        let processes = [process(1, "cmux"), process(2, "zsh")]

        let first = census.top(of: processes)
        XCTAssertEqual(first, PtyHolders(program: "cmux", terminals: 1, processes: 1))
        XCTAssertEqual(files.askedCount, 2)

        files.set([2: ["/dev/ttys002", "/dev/ttys003"]])
        clock.advance(by: 59.9)
        XCTAssertEqual(census.top(of: processes), first)
        XCTAssertEqual(files.askedCount, 2, "asked again inside the minute")

        clock.advance(by: 0.1)
        XCTAssertEqual(
            census.top(of: processes),
            PtyHolders(program: "zsh", terminals: 2, processes: 1)
        )
        XCTAssertEqual(files.askedCount, 4)
    }

    /// Nobody is an answer too, and it is kept as one.
    func testACensusThatFoundNobodyDoesNotWalkAgainAtOnce() {
        let files = FixtureOpenFiles()
        let clock = FixtureClock(Date(timeIntervalSince1970: 2_000_000_000))
        var census = PtyHolderCensus(openFiles: files.paths, clock: clock.monotonic)

        XCTAssertNil(census.top(of: [process(1, "cmux")]))
        files.set([1: ["/dev/ttys001"]])
        clock.advance(by: 30)
        XCTAssertNil(census.top(of: [process(1, "cmux")]))
        XCTAssertEqual(files.askedCount, 1)
    }

    // MARK: - Rule

    /// Every setting's three marks, walked up and back down on a pool of a
    /// hundred so that a count is its own percentage. The warning opens at its
    /// mark and not before, the critical escalates at its own, and the
    /// incident holds until the pool falls under the third.
    func testThePoolOpensEscalatesAndClosesAtEachSettingsMarks() throws {
        let marks: [(RuleSensitivity, warning: Int, critical: Int, retain: Int)] = [
            (.low, 90, 97, 85),
            (.medium, 80, 95, 75),
            (.high, 70, 90, 65),
        ]
        for (sensitivity, warning, critical, retain) in marks {
            let engine = RuleEngine(rules: [DefaultRules.ptyPoolLow])
            var step = 0.0
            func evaluate(_ used: Int) throws -> [RuleTransition] {
                step += 5
                let at = base.addingTimeInterval(step)
                return engine.evaluate(
                    input: try input(at: at, used: used, sensitivity: sensitivity),
                    at: at
                )
            }
            let name = "\(sensitivity)"

            XCTAssertEqual(try evaluate(warning - 1).map(\.kind), [], name)
            let opened = try evaluate(warning)
            XCTAssertEqual(opened.map(\.kind), [.opened], name)
            XCTAssertEqual(opened.first?.severity, .warning, name)
            XCTAssertEqual(try evaluate(critical - 1).first?.severity ?? .warning, .warning, name)
            let escalated = try evaluate(critical)
            XCTAssertEqual(escalated.map(\.kind), [.escalated], name)
            XCTAssertEqual(escalated.first?.severity, .critical, name)
            XCTAssertFalse(try evaluate(retain).map(\.kind).contains(.recovered), name)
            XCTAssertEqual(try evaluate(retain - 1).map(\.kind), [.recovered], name)
        }
    }

    /// A pool that jumped past the critical mark opens critical at once, and
    /// one that only reached the «stays open» mark opens nothing: that mark
    /// keeps an incident, it does not start one.
    func testThePoolOpensCriticalAtOnceAndNothingUnderTheWarning() throws {
        let critical = RuleEngine(rules: [DefaultRules.ptyPoolLow])
        let jumped = critical.evaluate(input: try input(at: base, used: 95), at: base)
        XCTAssertEqual(jumped.map(\.kind), [.opened])
        XCTAssertEqual(jumped.first?.severity, .critical)

        let quiet = RuleEngine(rules: [DefaultRules.ptyPoolLow])
        XCTAssertEqual(quiet.evaluate(input: try input(at: base, used: 79), at: base), [])
    }

    /// The incident says who holds the most: the name as the reason's
    /// program, the two numbers as measurements beside the pool's own.
    func testTheBiggestHolderGoesIntoTheIncident() throws {
        let engine = RuleEngine(rules: [DefaultRules.ptyPoolLow])
        let opened = try XCTUnwrap(engine.evaluate(
            input: try input(
                at: base,
                used: 511,
                limit: 511,
                holders: PtyHolders(program: "cmux", terminals: 503, processes: 503)
            ),
            at: base
        ).first)

        XCTAssertEqual(opened.reason?.code, .ptysInUse)
        XCTAssertEqual(opened.reason?.program, "cmux")
        XCTAssertEqual(opened.measurements, [
            RuleMeasurement(subject: .ptysInUse, unit: .count, number: 511),
            RuleMeasurement(subject: .ptysInUse, unit: .percentOfPtyPool, number: 100),
            RuleMeasurement(subject: .ptyLimit, unit: .count, number: 511),
            RuleMeasurement(subject: .ptysHeld, unit: .count, number: 503),
            RuleMeasurement(subject: .ptyHolderProcesses, unit: .count, number: 503),
        ])
        XCTAssertEqual(
            opened.message,
            "511 of 511 pseudo-terminals in use (100%); cmux holds the most: 503 in 503 processes"
        )
    }

    /// A cycle that could not read the pool says nothing — least of all that
    /// an open incident is over.
    func testAPoolThatCouldNotBeReadClosesNothing() throws {
        let engine = RuleEngine(rules: [DefaultRules.ptyPoolLow])
        XCTAssertEqual(
            engine.evaluate(input: try input(at: base, used: 90), at: base).map(\.kind),
            [.opened]
        )
        let later = base.addingTimeInterval(5)
        XCTAssertEqual(engine.evaluate(input: try input(at: later, used: nil), at: later), [])
    }

    /// What the panel is told the rule measures by is the band it judges by.
    func testTheThresholdsAreTheBandTheRuleJudgesBy() {
        XCTAssertEqual(
            DefaultRules.ptyPoolLow.thresholds(.medium, RuleSettings(Settings(sleepMode: .off))),
            [
                RuleThreshold(role: .opensCritical, unit: .percentOfPtyPool, number: 95),
                RuleThreshold(role: .opens, unit: .percentOfPtyPool, number: 80),
                RuleThreshold(role: .staysOpen, unit: .percentOfPtyPool, number: 75),
            ]
        )
    }

    /// The census is asked from the «stays open» mark up, by the setting in
    /// force, and never for a rule that is off.
    func testHoldersAreAskedForOnlyFromTheMarkAnIncidentStaysOpenAt() {
        let pool = { (used: Int) in PtyPool(used: used, limit: 100) }
        XCTAssertTrue(DefaultRules.ptyPoolNamesHolders(pool(75), sensitivity: .medium))
        XCTAssertFalse(DefaultRules.ptyPoolNamesHolders(pool(74), sensitivity: .medium))
        XCTAssertTrue(DefaultRules.ptyPoolNamesHolders(pool(85), sensitivity: .low))
        XCTAssertFalse(DefaultRules.ptyPoolNamesHolders(pool(84), sensitivity: .low))
        XCTAssertTrue(DefaultRules.ptyPoolNamesHolders(pool(65), sensitivity: .high))
        XCTAssertFalse(DefaultRules.ptyPoolNamesHolders(pool(100), sensitivity: .off))
    }

    // MARK: - Helpers

    private let base = Date(timeIntervalSince1970: 1_777_000_000)

    private func input(
        at date: Date,
        used: Int?,
        limit: Int = 100,
        holders: PtyHolders? = nil,
        sensitivity: RuleSensitivity = .medium
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: date,
                cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0,
                memoryTotalBytes: 1,
                diskFreeBytes: 20 * 1_073_741_824,
                diskFreePercent: 20
            ),
            swapGrowthBytesInLastFiveMinutes: nil,
            newProcessCountInLastTwoMinutes: nil,
            agents: [],
            ptyPool: used.map {
                PtyPoolRuleInput(pool: PtyPool(used: $0, limit: limit), holders: holders)
            },
            sensitivities: ["pty_pool_low": sensitivity]
        )
    }

    private func process(_ pid: Int32, _ name: String, uid: uid_t = getuid()) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: 1, uid: uid),
            parentPID: 1,
            resolvedExecutablePath: "/usr/bin/\(name)",
            cwd: nil,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 0,
            basename: name
        )
    }
}
