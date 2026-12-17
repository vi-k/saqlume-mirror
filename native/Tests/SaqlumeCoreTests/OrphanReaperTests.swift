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

/// The helper's half of the `cmux events` orphans of 2026-11-03: see
/// `docs/records/2026-11-03-orphan-reaper-design.md`. No real process is read
/// or signalled; the journal is a real one in a temporary directory, so a
/// field the logger would drop fails here.
final class OrphanReaperTests: XCTestCase {
    private static let uid: uid_t = 501
    private static let subscription = [
        "/Applications/cmux.app/Contents/Resources/bin/cmux", "events",
        "--name", "window.keyed", "--name", "surface.focused",
        "--no-ack", "--no-heartbeat", "--reconnect",
    ]

    private var world: World!

    override func setUpWithError() throws {
        world = try World()
    }

    override func tearDown() {
        world.remove()
        world = nil
    }

    func testAMarkedOrphanIsTerminatedAndTheJournalNamesItsWindow() throws {
        let orphan = world.process(pid: 700, start: 1_762_200_000_123_456)
        world.read[orphan.identity] = procargs(
            Self.subscription, ["CMUX_QUIET=1", "SAQLUME_WINDOW_PID=58741"]
        )

        world.reap([orphan])

        XCTAssertEqual(world.sent, [.init(signal: .terminate, identity: orphan.identity)])
        let lines = try world.journal()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?["event"] as? String, "runtime.orphan.stopped")
        XCTAssertEqual((lines.first?["pid"] as? NSNumber)?.int32Value, 700)
        XCTAssertEqual(
            (lines.first?["start_time"] as? NSNumber)?.uint64Value, 1_762_200_000_123_456
        )
        XCTAssertEqual((lines.first?["window_pid"] as? NSNumber)?.int32Value, 58741)
        XCTAssertEqual(lines.first?["signal"] as? String, "SIGTERM")
    }

    /// The window before the marker gave its child `CMUX_QUIET=1` and nothing
    /// else; the orphan of window 58741 still runs like that.
    func testTheSignatureOfBuildsBeforeTheMarkerIsTerminatedAsLegacy() throws {
        let orphan = world.process(pid: 701)
        world.read[orphan.identity] = procargs(Self.subscription, ["CMUX_QUIET=1"])

        world.reap([orphan])

        XCTAssertEqual(world.sent, [.init(signal: .terminate, identity: orphan.identity)])
        XCTAssertEqual(try world.journal().first?["window_pid"] as? String, "legacy")
    }

    func testAMarkedSubscriptionWhoseWindowLivesIsLeftAlone() {
        let child = world.process(pid: 702, parent: 4242)
        world.read[child.identity] = procargs(
            Self.subscription, ["CMUX_QUIET=1", "SAQLUME_WINDOW_PID=4242"]
        )

        world.reap([child])

        XCTAssertEqual(world.sent, [])
        XCTAssertEqual(world.reads, [], "a process with a live parent is not read")
    }

    func testAnotherProgramOrAnotherSubcommandIsLeftAlone() {
        let other = world.process(pid: 703, basename: "sleep")
        world.read[other.identity] = procargs(
            ["/bin/sleep", "events", "--reconnect"], ["SAQLUME_WINDOW_PID=1"]
        )
        let cmuxApp = world.process(pid: 704)
        world.read[cmuxApp.identity] = procargs(
            ["/Applications/cmux.app/Contents/MacOS/cmux"], ["SAQLUME_WINDOW_PID=1"]
        )
        let otherSubcommand = world.process(pid: 705)
        world.read[otherSubcommand.identity] = procargs(
            ["/Applications/cmux.app/Contents/Resources/bin/cmux", "tree", "--reconnect"],
            ["CMUX_QUIET=1", "SAQLUME_WINDOW_PID=1"]
        )
        let foreign = world.process(pid: 706, uid: 0)
        world.read[foreign.identity] = procargs(Self.subscription, ["CMUX_QUIET=1"])

        world.reap([other, cmuxApp, otherSubcommand, foreign])

        XCTAssertEqual(world.sent, [])
        XCTAssertEqual(
            Set(world.reads), [cmuxApp.identity, otherSubcommand.identity],
            "only cmux of this user under launchd is read"
        )
    }

    /// The owner's own `cmux events --reconnect`, left to launchd when its
    /// shell went: a shell hands down the whole environment.
    func testAQuietEnvironmentAmongOthersIsTheOwnersAndLeftAlone() {
        let owners = world.process(pid: 707)
        world.read[owners.identity] = procargs(
            Self.subscription, ["PATH=/usr/bin:/bin", "CMUX_QUIET=1", "HOME=/Users/owner"]
        )
        let noReconnect = world.process(pid: 708)
        world.read[noReconnect.identity] = procargs(
            ["/Applications/cmux.app/Contents/Resources/bin/cmux", "events"], ["CMUX_QUIET=1"]
        )

        world.reap([owners, noReconnect])

        XCTAssertEqual(world.sent, [])
    }

    func testAPidTakenBySomethingElseBeforeTheSignalIsLeftAlone() throws {
        let orphan = world.process(pid: 709, start: 100)
        world.read[orphan.identity] = procargs(Self.subscription, ["SAQLUME_WINDOW_PID=1"])
        world.current[709] = ProcessIdentity(pid: 709, startTime: 200, uid: Self.uid)

        world.reap([orphan])

        XCTAssertEqual(world.sent, [])
        XCTAssertEqual(try world.journal().count, 0)
        XCTAssertEqual(world.reaper.rememberedCount, 0)
    }

    func testAnOrphanStillAliveThirtySecondsAfterTheTermIsKilled() throws {
        let orphan = world.process(pid: 710)
        world.read[orphan.identity] = procargs(Self.subscription, ["SAQLUME_WINDOW_PID=58741"])

        world.reap([orphan])
        world.now += 29.9
        world.reap([orphan])
        XCTAssertEqual(world.sent.map(\.signal), [.terminate], "nothing new before 30 s")

        world.now += 0.1
        world.reap([orphan])
        XCTAssertEqual(world.sent.map(\.signal), [.terminate, .kill])

        world.now += 60
        world.reap([orphan])
        XCTAssertEqual(world.sent.map(\.signal), [.terminate, .kill], "killed once")

        let lines = try world.journal()
        XCTAssertEqual(lines.map { $0["signal"] as? String }, ["SIGTERM", "SIGKILL"])
        XCTAssertEqual(lines.map { ($0["window_pid"] as? NSNumber)?.int32Value }, [58741, 58741])
        XCTAssertEqual(world.reads, [orphan.identity], "read once")
    }

    func testThePidTakenBeforeTheKillGetsNoKill() {
        let orphan = world.process(pid: 711, start: 100)
        world.read[orphan.identity] = procargs(Self.subscription, ["SAQLUME_WINDOW_PID=1"])
        world.reap([orphan])
        world.current[711] = ProcessIdentity(pid: 711, startTime: 300, uid: Self.uid)

        world.now += 30
        world.reap([orphan])

        XCTAssertEqual(world.sent.map(\.signal), [.terminate])
    }

    /// Hundreds of them on the day; what the reaper keeps must not be a
    /// record of every one it ever met.
    func testWhatIsGoneIsForgotten() {
        let orphan = world.process(pid: 712)
        world.read[orphan.identity] = procargs(Self.subscription, ["CMUX_QUIET=1"])
        let cmuxApp = world.process(pid: 713)
        world.read[cmuxApp.identity] = procargs(
            ["/Applications/cmux.app/Contents/MacOS/cmux"], ["PATH=/usr/bin"]
        )

        world.reap([orphan, cmuxApp])
        XCTAssertEqual(world.reaper.rememberedCount, 2)
        world.reap([cmuxApp])
        XCTAssertEqual(world.reaper.rememberedCount, 1)
        XCTAssertEqual(
            world.reads.filter { $0 == cmuxApp.identity }.count, 1,
            "cmux itself is read once, not every pass"
        )
        world.reap([])
        XCTAssertEqual(world.reaper.rememberedCount, 0)
    }

    /// The same pid back with another start time is another process, and is
    /// read and judged afresh.
    func testAPidBackWithAnotherStartIsAnotherProcess() {
        let first = world.process(pid: 714, start: 100)
        world.read[first.identity] = procargs(Self.subscription, ["SAQLUME_WINDOW_PID=1"])
        world.reap([first])
        world.reap([])

        let second = world.process(pid: 714, start: 900)
        world.read[second.identity] = procargs(Self.subscription, ["SAQLUME_WINDOW_PID=1"])
        world.now += 30
        world.reap([second])

        XCTAssertEqual(world.sent, [
            .init(signal: .terminate, identity: first.identity),
            .init(signal: .terminate, identity: second.identity),
        ])
    }

    func testAnOrphanGoneBeforeTheSignalWritesNoLine() throws {
        let orphan = world.process(pid: 715)
        world.read[orphan.identity] = procargs(Self.subscription, ["SAQLUME_WINDOW_PID=1"])
        world.outcome = .alreadyExited

        world.reap([orphan])

        XCTAssertEqual(try world.journal().count, 0)
        XCTAssertEqual(world.reaper.rememberedCount, 0)
    }

    /// What `KERN_PROCARGS2` gives is what the reaper is told: the marker and
    /// the old signature come out of the environment, and nothing else does.
    func testTheWindowMarkIsReadFromTheEnvironment() {
        func mark(_ environment: [String]) -> SaqlumeWindowMark {
            DarwinEphemeralArgumentReader.arguments(in: procargsBuffer(
                Self.subscription, environment
            )).windowMark
        }

        XCTAssertEqual(mark(["CMUX_QUIET=1", "SAQLUME_WINDOW_PID=58741"]), .marked(windowPID: 58741))
        XCTAssertEqual(mark(["SAQLUME_WINDOW_PID=1", "SAQLUME_WINDOW_PID=2"]), .marked(windowPID: 1))
        XCTAssertEqual(mark(["SAQLUME_WINDOW_PID=x"]), .marked(windowPID: nil))
        XCTAssertEqual(mark(["SAQLUME_WINDOW_PID=-3"]), .marked(windowPID: nil))
        XCTAssertEqual(mark(["CMUX_QUIET=1"]), .quietOnly)
        XCTAssertEqual(mark(["CMUX_QUIET=1", "PATH=/usr/bin"]), .none)
        XCTAssertEqual(mark(["CMUX_QUIET=0"]), .none)
        XCTAssertEqual(mark([]), .none)
        XCTAssertTrue(
            DarwinEphemeralArgumentReader.arguments(in: procargsBuffer(Self.subscription, []))
                .namesReconnect
        )
        XCTAssertFalse(
            DarwinEphemeralArgumentReader.arguments(in: procargsBuffer(
                ["--reconnect"], []
            )).namesReconnect,
            "argv[0] is not a flag"
        )
    }

    // MARK: - The world

    struct Sent: Equatable {
        let signal: StopSignal
        let identity: ProcessIdentity
    }

    private func procargs(_ arguments: [String], _ environment: [String]) -> EphemeralArguments {
        DarwinEphemeralArgumentReader.arguments(in: procargsBuffer(arguments, environment))
    }

    /// What `KERN_PROCARGS2` hands back: `argc`, the executable path, the zeros
    /// that pad it, the arguments, the environment, and a zero after it.
    private func procargsBuffer(_ arguments: [String], _ environment: [String]) -> [UInt8] {
        var buffer = withUnsafeBytes(of: Int32(arguments.count).littleEndian) { Array($0) }
        buffer += Array((arguments.first ?? "/x").utf8) + [0, 0, 0, 0]
        for string in arguments + environment {
            buffer += Array(string.utf8) + [0]
        }
        return buffer + [0]
    }

    private final class World: @unchecked Sendable {
        let directory: URL
        let logger: DiagnosticsLogger
        var read: [ProcessIdentity: EphemeralArguments] = [:]
        var reads: [ProcessIdentity] = []
        /// Who holds a pid now, when it is not what the snapshot said.
        var current: [Int32: ProcessIdentity] = [:]
        var snapshotIdentities: [Int32: ProcessIdentity] = [:]
        var sent: [Sent] = []
        var outcome: StopSignalOutcome = .sent
        var now: TimeInterval = 1_000
        lazy var reaper = OrphanReaper(
            monitoredUID: OrphanReaperTests.uid,
            arguments: Reader(world: self),
            signals: Signals(world: self),
            clock: { [unowned self] in now },
            currentIdentity: { [unowned self] pid in current[pid] ?? snapshotIdentities[pid] }
        )

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("orphans-\(UUID().uuidString.prefix(8))", isDirectory: true)
            logger = try DiagnosticsLogger(logsDirectory: directory)
        }

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }

        func process(
            pid: Int32,
            start: UInt64 = 1_762_200_000_000_000,
            uid: uid_t = OrphanReaperTests.uid,
            parent: Int32 = 1,
            basename: String = "cmux"
        ) -> ProcessSnapshot {
            let identity = ProcessIdentity(pid: pid, startTime: start, uid: uid)
            snapshotIdentities[pid] = identity
            return ProcessSnapshot(
                identity: identity,
                parentPID: parent,
                resolvedExecutablePath: nil,
                cwd: nil,
                cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: 0,
                basename: basename
            )
        }

        func reap(_ processes: [ProcessSnapshot]) {
            reaper.reap(processes, journal: logger)
        }

        func journal() throws -> [[String: Any]] {
            let url = directory.appendingPathComponent(DiagnosticsLogger.activeFilename)
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            return try String(contentsOf: url, encoding: .utf8)
                .split(separator: "\n")
                .map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        }
    }

    private struct Reader: EphemeralArgumentReading, @unchecked Sendable {
        unowned let world: World

        func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
            world.reads.append(identity)
            return world.read[identity] ?? EphemeralArguments()
        }
    }

    private struct Signals: StopSignalSending, @unchecked Sendable {
        unowned let world: World

        func send(_ signal: StopSignal, to target: StopSignalTarget) -> StopSignalOutcome {
            guard case let .process(identity) = target else { return .invalidTarget }
            world.sent.append(Sent(signal: signal, identity: identity))
            return world.outcome
        }
    }
}
