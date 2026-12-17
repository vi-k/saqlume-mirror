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

/// What stands and what goes on (task 152, R17, R18): the one part that
/// stops a run's tree and wakes it, told what is to stand and settling the
/// difference with the process table.
final class RunFreezerTests: XCTestCase {
    /// A table the signals change: STOP stops a process, CONT lets it go.
    private final class World: @unchecked Sendable {
        let lock = NSLock()
        var processes: [Int32: ProcessSnapshot] = [:]
        var sent: [(pid: Int32, signal: Int32)] = []
        var refuses: Set<Int32> = []
        var holders: Set<Int32> = []
        /// Born as a process is stopped: between the table and the signal.
        var births: [Int32: ProcessSnapshot] = [:]
        var readable = true

        func add(_ pid: Int32, parent: Int32, stopped: Bool = false, group: Int32? = nil, bytes: UInt64 = 0) {
            processes[pid] = RunFreezerTests.process(pid, parent: parent, stopped: stopped, group: group, bytes: bytes)
        }

        func stopped() -> Set<Int32> { Set(processes.values.filter(\.stopped).map(\.identity.pid)) }

        func signals(_ signal: Int32) -> [Int32] { sent.filter { $0.signal == signal }.map(\.pid) }

        func send(_ identity: ProcessIdentity, _ signal: Int32) -> RunFreezer.Sent {
            lock.withLock {
                if refuses.contains(identity.pid) { return .refused }
                guard let process = processes[identity.pid], process.identity == identity else { return .gone }
                sent.append((identity.pid, signal))
                processes[identity.pid] = RunFreezerTests.process(
                    identity.pid, parent: process.parentPID, stopped: signal == SIGSTOP,
                    group: process.processGroupID, bytes: process.residentBytes)
                if signal == SIGSTOP, let child = births.removeValue(forKey: identity.pid) {
                    processes[child.identity.pid] = child
                }
                return .sent
            }
        }
    }

    private static func identity(_ pid: Int32) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: UInt64(pid), uid: 501)
    }

    private static func process(
        _ pid: Int32, parent: Int32, stopped: Bool = false, group: Int32? = nil, bytes: UInt64 = 0
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: identity(pid), parentPID: parent, resolvedExecutablePath: nil, cwd: nil,
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: bytes, basename: "x", stopped: stopped,
            processGroupID: group)
    }

    private func id(_ pid: Int32) -> ProcessIdentity { Self.identity(pid) }

    private func freezer(_ world: World) -> RunFreezer {
        RunFreezer(
            table: { world.lock.withLock { world.readable ? Array(world.processes.values) : nil } },
            signal: { world.send($0, $1) },
            holdsPlace: { process in world.lock.withLock { world.holders.contains(process.pid) } })
    }

    private func settle(_ freezer: RunFreezer, _ world: FreezeWorld) async -> FreezeOutcome {
        await freezer.settle { world }
    }

    /// Script 100 with its holder 101 (the wrapper), a child 102 and its
    /// child 103; 200 is nobody's.
    private func script() -> World {
        let world = World()
        world.add(100, parent: 1)
        world.add(101, parent: 100)
        world.add(102, parent: 100)
        world.add(103, parent: 102)
        world.add(200, parent: 1)
        return world
    }

    private func standing(_ root: Int32, token: String = "a", keepers: Set<Int32> = [101]) -> FreezeWorld {
        FreezeWorld(
            standing: [.init(want: .entry(token), root: id(root))], keepers: Set(keepers.map { id($0) }))
    }

    private static let nothing = FreezeWorld()

    /// A periodic command the helper before left standing (task 357): in the
    /// desk's grace it is touched neither way, its wrapper being on its way
    /// back; then it stands or goes on as its desk says.
    func testACommandTakenUpIsLeftAsItIsUntilItsWrappersAreBack() async {
        let key = RunKey(project: "/p", run: "1-1")
        let adopted = [key: AdoptedTree(root: id(100), lowered: false)]
        let whole = FreezeWorld.Standing(want: .run(key), root: id(100))
        let going = script()
        let freezer = freezer(going)
        var grace = FreezeWorld(keepers: [id(101)])
        grace.add([whole], adopted: adopted, pastGrace: false)
        _ = await settle(freezer, grace)
        XCTAssertEqual(going.sent.count, 0, "stopped before its wrapper was back")
        var after = FreezeWorld(keepers: [id(101)])
        after.add([whole], adopted: adopted, pastGrace: true)
        _ = await settle(freezer, after)
        XCTAssertEqual(going.stopped(), [100, 102, 103])

        // The other way: it stands from before and is to go on.
        let stands = World()
        for (pid, parent) in [(100, 1), (102, 100), (103, 102)] as [(Int32, Int32)] {
            stands.add(pid, parent: parent, stopped: true)
        }
        let next = self.freezer(stands)
        var early = FreezeWorld()
        early.add([], adopted: adopted, pastGrace: false)
        _ = await settle(next, early)
        XCTAssertEqual(stands.stopped(), [100, 102, 103])
        var late = FreezeWorld()
        late.add([], adopted: adopted, pastGrace: true)
        _ = await settle(next, late)
        XCTAssertEqual(stands.stopped(), [])
    }

    func testATreeStandsFromItsRootDownAndGoesOnFromItsLeavesUp() async {
        let world = script()
        let freezer = freezer(world)
        let outcome = await settle(freezer, standing(100))
        XCTAssertEqual(world.signals(SIGSTOP), [100, 102, 103], "the root first, or it starts more")
        XCTAssertEqual(world.stopped(), [100, 102, 103], "the wrapper goes on: it lets the lock go")
        XCTAssertTrue(outcome.refused.isEmpty)
        world.sent = []
        _ = await settle(freezer, FreezeWorld(keepers: [id(101)]))
        XCTAssertEqual(world.signals(SIGCONT), [103, 102, 100])
        XCTAssertTrue(world.stopped().isEmpty)
        let resting = await freezer.resting
        XCTAssertTrue(resting)
    }

    func testAChildBornBetweenTheTableAndTheSignalStandsToo() async {
        let world = script()
        world.births[102] = Self.process(104, parent: 102)
        _ = await settle(freezer(world), standing(100))
        XCTAssertEqual(world.stopped(), [100, 102, 103, 104])
    }

    func testAStandingTreeIsNotSignalledAgainAndALateChildIsStopped() async {
        let world = script()
        let freezer = freezer(world)
        _ = await settle(freezer, standing(100))
        world.sent = []
        _ = await settle(freezer, standing(100))
        XCTAssertTrue(world.sent.isEmpty)
        // The wrapper lived through the first pass and started its command.
        world.add(105, parent: 101)
        _ = await settle(freezer, standing(100))
        XCTAssertEqual(world.signals(SIGSTOP), [105])
    }

    func testARefusedSignalWakesAllThatWasStopped() async {
        let world = script()
        world.refuses = [103]
        let freezer = freezer(world)
        let outcome = await settle(freezer, standing(100))
        XCTAssertEqual(outcome.refused, [.entry("a")])
        XCTAssertTrue(world.stopped().isEmpty)
        let resting = await freezer.resting
        XCTAssertTrue(resting)
    }

    /// A run's request and its whole command hold the same processes.
    func testARefusedProcessRefusesTheRequestAndTheWholeRun() async {
        let world = script()
        world.refuses = [103]
        var both = standing(102)
        let key = RunKey(project: "/p", run: "1-1")
        both.standing.append(.init(want: .run(key), root: id(100)))
        let outcome = await settle(freezer(world), both)
        XCTAssertEqual(outcome.refused, [.entry("a"), .run(key)])
        XCTAssertEqual(world.stopped(), [])
    }

    func testAProcessHoldingAPlacesFileItselfIsNotStopped() async {
        let world = script()
        world.holders = [103]
        let outcome = await settle(freezer(world), standing(100))
        XCTAssertEqual(outcome.refused, [.entry("a")], "a perl holder frozen would keep its place")
        XCTAssertTrue(world.stopped().isEmpty)
    }

    func testARefusalLeavesTheOtherRunStanding() async {
        let world = script()
        world.add(300, parent: 1)
        world.refuses = [300]
        let outcome = await settle(freezer(world), FreezeWorld(
                standing: [
                    .init(want: .entry("a"), root: id(100)), .init(want: .entry("b"), root: id(300)),
                ], keepers: [id(101)]))
        XCTAssertEqual(outcome.refused, [.entry("b")])
        XCTAssertEqual(world.stopped(), [100, 102, 103])
    }

    func testAProcessGoneIsNoRefusal() async {
        let world = script()
        let freezer = RunFreezer(
            table: { Array(world.processes.values) },
            signal: { identity, signal in identity.pid == 103 ? .gone : world.send(identity, signal) },
            holdsPlace: { _ in false })
        let outcome = await settle(freezer, standing(100))
        XCTAssertTrue(outcome.refused.isEmpty)
        XCTAssertEqual(world.stopped(), [100, 102])
    }

    /// A command 10 with two wrappers' runs, 100 and 300: its reasons gone,
    /// all of it goes on but the run whose place is not given yet. Waiting
    /// for both places at once, two such commands would stand for ever.
    func testACommandGoesOnByParts() async {
        let world = World()
        world.add(10, parent: 1)
        world.add(100, parent: 10)
        world.add(101, parent: 100)
        world.add(300, parent: 10)
        world.add(301, parent: 300)
        let freezer = freezer(world)
        let run = FreezeWant.run(RunKey(project: "/p", run: "1-1"))
        let entries: [FreezeWorld.Standing] = [
            .init(want: .entry("a"), root: id(100)), .init(want: .entry("b"), root: id(300)),
        ]
        let keepers: Set<ProcessIdentity> = [id(100), id(300)]
        _ = await settle(freezer, FreezeWorld(standing: [.init(want: run, root: id(10))] + entries, keepers: keepers))
        XCTAssertEqual(world.stopped(), [10, 101, 301])
        _ = await settle(freezer, FreezeWorld(standing: entries, keepers: keepers))
        XCTAssertEqual(world.stopped(), [101, 301])
        _ = await settle(freezer, FreezeWorld(standing: [entries[1]], keepers: keepers))
        XCTAssertEqual(world.stopped(), [301])
    }

    /// The connection of a wrapper that lives is gone: the helper neither
    /// stops nor wakes its tree till it is back. The wrapper dead, what is
    /// left of the tree goes on rather than hold its memory for ever.
    func testARunWhoseWrapperLostTheHelperIsLeftAsItIs() async {
        let world = script()
        let freezer = freezer(world)
        _ = await settle(freezer, standing(100))
        world.sent = []
        let parted = PartedRun(root: id(100), keeper: id(101))
        var outcome = await settle(freezer, FreezeWorld(parted: [parted]))
        XCTAssertTrue(world.sent.isEmpty)
        XCTAssertTrue(outcome.gone.isEmpty)
        // It woke its tree itself: not stopped again either.
        world.add(102, parent: 100)
        outcome = await settle(freezer, FreezeWorld(standing: [.init(want: .run(RunKey(project: "/p", run: "1")), root: id(100))], parted: [parted]))
        XCTAssertTrue(world.sent.isEmpty)
        world.processes[101] = nil
        outcome = await settle(freezer, FreezeWorld(parted: [parted]))
        XCTAssertEqual(outcome.gone, [parted])
        XCTAssertTrue(world.stopped().isEmpty)
    }

    /// A helper started afresh remembers nothing: the stopped processes of
    /// a run that came back holding its place are woken, once.
    func testAfterARestartAHoldersStoppedTreeGoesOn() async {
        let world = script()
        for pid in [Int32(100), 102, 103] { world.add(pid, parent: pid == 100 ? 1 : pid == 102 ? 100 : 102, stopped: true) }
        world.add(200, parent: 1, stopped: true)
        let freezer = freezer(world)
        let back = FreezeWorld(keepers: [id(101)], back: ["a": id(100)])
        _ = await settle(freezer, back)
        XCTAssertEqual(world.stopped(), [200], "a process of no run is nobody's to wake")
        // Stopped by hand in its terminal later: not the helper's.
        world.add(102, parent: 100, stopped: true)
        _ = await settle(freezer, back)
        XCTAssertEqual(world.stopped(), [102, 200])
    }

    func testAfterARestartAStandingTreeStandsAndGoesOnLater() async {
        let world = script()
        for pid in [Int32(100), 102, 103] { world.add(pid, parent: pid == 100 ? 1 : pid == 102 ? 100 : 102, stopped: true) }
        let freezer = freezer(world)
        _ = await settle(freezer, standing(100))
        XCTAssertTrue(world.sent.isEmpty)
        _ = await settle(freezer, Self.nothing)
        XCTAssertTrue(world.stopped().isEmpty)
    }

    func testAnUnreadableTableChangesNothing() async {
        let world = script()
        let freezer = freezer(world)
        _ = await settle(freezer, standing(100))
        world.readable = false
        let parted = PartedRun(root: id(100), keeper: id(101))
        let outcome = await settle(freezer, FreezeWorld(parted: [parted]))
        XCTAssertTrue(outcome.gone.isEmpty)
        XCTAssertEqual(world.stopped(), [100, 102, 103])
    }

    /// A helper going away wakes nobody: its socket closes every connection,
    /// and runs let go would run without a place.
    func testAClosedFreezerSignalsNothing() async {
        let world = script()
        let freezer = freezer(world)
        _ = await settle(freezer, standing(100))
        world.sent = []
        await freezer.close()
        _ = await settle(freezer, Self.nothing)
        XCTAssertTrue(world.sent.isEmpty)
    }

    func testTheMemoryOfAStandingTreeIsMeasured() async {
        let world = World()
        world.add(100, parent: 1, bytes: 3 << 20)
        world.add(102, parent: 100, bytes: 5 << 20)
        let outcome = await settle(freezer(world), standing(100, keepers: []))
        XCTAssertEqual(outcome.memory[.entry("a")], 8 << 20)
    }

    // MARK: - A real tree

    func testARealTreeUnderSetMStopsAndGoesOn() async throws {
        let folder = NSTemporaryDirectory() + "freezer-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "set -m; sleep 300 & echo $! > '\(folder)/child'; wait"]
        try shell.run()
        var child: pid_t = 0
        defer {
            if child > 0 { kill(child, SIGKILL) }
            kill(shell.processIdentifier, SIGKILL)
            shell.waitUntilExit()
        }
        for _ in 0..<100 where child == 0 {
            child = (try? String(contentsOfFile: folder + "/child", encoding: .utf8))
                .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            if child == 0 { usleep(50_000) }
        }
        let root = try XCTUnwrap(ProcessIdentity.current(shell.processIdentifier))
        XCTAssertGreaterThan(child, 0)
        func stopped(_ pid: pid_t) -> Bool {
            (try? SystemServices.libprocSystem().processMetadata(pid: pid))??.stopped == true
        }
        let freezer = RunFreezer.live(holdsPlace: { _ in false })
        _ = await settle(freezer, FreezeWorld(standing: [.init(want: .entry("a"), root: root)]))
        XCTAssertTrue(stopped(child))
        XCTAssertTrue(stopped(shell.processIdentifier))
        _ = await settle(freezer, Self.nothing)
        XCTAssertFalse(stopped(child))
        XCTAssertFalse(stopped(shell.processIdentifier))
    }

    /// A STOP stops its process only once the kernel runs it, which under
    /// load is late. The child stopped while its shell still ran was a stop
    /// the shell heard: `wait` under `set -m` answered 147, and the paused
    /// run ended at it (task 109). The root's STOP is made late here. The
    /// bash of macOS (3.2) does not end `wait` at a stop: there the case
    /// passes either way, on Linux it fails without the wait for the root.
    func testAShellStoppedLateHearsNothingOfItsChildsStop() async throws {
        let folder = NSTemporaryDirectory() + "freezer-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let null = open("/dev/null", O_WRONLY | O_CLOEXEC)
        defer { close(null) }
        let shell = try XCTUnwrap(SpawnedProcess.spawn(
            "/bin/sh", ["-c", "set -m; sleep 300 & echo $! > '\(folder)/child'; wait $!; echo $? > '\(folder)/code'"],
            folder: folder, environment: ["PATH": "/usr/bin:/bin"], output: null, errors: null))
        var child: pid_t = 0
        defer {
            if child > 0 { kill(child, SIGKILL) }
            kill(shell, SIGKILL)
            _ = SpawnedProcess.wait(shell)
        }
        for _ in 0..<100 where child == 0 {
            child = (try? String(contentsOfFile: folder + "/child", encoding: .utf8))
                .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            if child == 0 { try await Task.sleep(for: .milliseconds(50)) }
        }
        XCTAssertGreaterThan(child, 0)
        let root = try XCTUnwrap(ProcessIdentity.current(shell))

        let live = RunHands.live
        var hands = RunHands(
            table: live.table,
            signal: { identity, signal in
                guard identity == root, signal == SIGSTOP else { return live.signal(identity, signal) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { _ = live.signal(identity, signal) }
                return .sent
            },
            later: live.later, lower: { _, _ in })
        hands.stopped = live.stopped
        let freezer = hands.freezer(holdsPlace: { _ in false })
        _ = await settle(freezer, FreezeWorld(standing: [.init(want: .entry("a"), root: root)]))
        _ = await settle(freezer, Self.nothing)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(
            try? String(contentsOfFile: folder + "/code", encoding: .utf8), "the shell's wait heard its job stop")
    }
}
