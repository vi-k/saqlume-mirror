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

/// A pause from end to end over real processes (task 152): the built
/// `saqlume-run`, the desk behind the real socket, and the hand that stops
/// and wakes trees with the kernel's signals. What each side does alone its
/// own cases say; here is that they agree.
final class LoadPauseLiveTests: XCTestCase {
    private var root: URL!
    private var runs: [Process] = []
    private var server: UnixSocketServer!
    private var handler: LiveDesk!

    override func setUp() async throws {
        root = URL(fileURLWithPath: "/tmp/lp-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockets = testApplicationSupport(in: root).appendingPathComponent("Saqlume/run", isDirectory: true)
        for folder in [sockets, places, root.appendingPathComponent("tmp")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // The grace of a helper just started is over once the desk has begun.
        let clock = ClockPastGrace()
        handler = await LiveDesk(
            desk: LoadDesk(
                files: DirectoryLoadPlaceFiles(directory: places.path), stateDirectory: root, ncpu: 8,
                memsize: 16 << 30, clock: { clock.now }))
        clock.pass()
        server = UnixSocketServer(
            socketURL: sockets.appendingPathComponent("helper.sock"), router: RequestRouter(runtimeHandler: handler))
        try await server.start()
    }

    override func tearDown() async throws {
        for run in runs where run.isRunning { kill(run.processIdentifier, SIGKILL) }
        for name in ["first", "second"] {
            for pid in pids(name) { kill(pid, SIGKILL) }
        }
        try await server?.stop()
        try? FileManager.default.removeItem(at: root)
    }

    private var places: URL { root.appendingPathComponent("places") }

    /// Two places, one taken outside; the night run is paused by hand, the
    /// next one goes through its place, and the night run goes on from the
    /// step it stood at, its child in a group of its own with it.
    func testAPausedRunGivesItsPlaceAndGoesOnFromWhereItStood() async throws {
        let outside = open(places.appendingPathComponent("2").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        XCTAssertEqual(flock(outside, LOCK_EX | LOCK_NB), 0)
        defer { close(outside) }

        let first = try launch("first", ["--class", "idle"])
        let began = await eventually { self.steps("first") > 2 }
        XCTAssertTrue(began)
        let desk = handler.desk
        let holders = await desk.state().holders
        let token = try XCTUnwrap(holders.first?.token)

        let paused = await desk.pause(token, true)
        XCTAssertEqual(paused, .done)
        let parked = await eventually { await desk.state().standing.map(\.by) == [[.owner]] }
        XCTAssertTrue(parked)
        let stood = steps("first")
        let second = try launch("second", [])
        let passed = await eventually { self.steps("second") > 2 }
        XCTAssertTrue(passed, "the next run was not given the place")
        XCTAssertEqual(steps("first"), stood, "it went on without a place")

        _ = await desk.pause(token, false)
        let waits = await desk.state().standing.map(\.position)
        XCTAssertEqual(waits, [1])
        try finish("second", second)
        let goesOn = await eventually { self.steps("first") > stood + 2 }
        XCTAssertTrue(goesOn, "it was not woken")
        try finish("first", first)
        let empty = await eventually { await desk.state().holders.isEmpty }
        XCTAssertTrue(empty)
    }

    /// The run ends while it stands — its task closed: its command hears
    /// TERM and cleans up whole, whatever settles meanwhile.
    func testAStandingRunThatIsEndedCleansUpWhole() async throws {
        handler.label(LoadRoutine(project: "/p", number: 1, title: "t", run: "1-1", away: true))
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/bash")
        let trap = "trap 'for i in 1 2 3 4 5 6 7 8 9 10; do echo >> \(root.path)/steps-cleaned; sleep 0.1; done; exit 0' TERM"
        try "echo $$ >> '\(root.path)/pids-first'\n\(trap)\nwhile :; do echo >> '\(root.path)/steps-first'; sleep 0.02; done\n"
            .write(to: root.appendingPathComponent("clean.sh"), atomically: true, encoding: .utf8)
        shell.arguments = ["-c", "'\(wrapper.path)' --class idle -- bash '\(root.path)/clean.sh'; true"]
        shell.environment = environment
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        runs.append(shell)
        let began = await eventually { self.steps("first") > 2 }
        XCTAssertTrue(began)
        let desk = handler.desk
        await desk.setRuns([RunKey(project: "/p", run: "1-1"): LoadRunWord(reasons: [.hot], idle: true)])
        let parked = await eventually { await desk.state().standing.map(\.by) == [[.hot]] }
        XCTAssertTrue(parked)

        let identity = try XCTUnwrap(ProcessIdentity.current(shell.processIdentifier))
        RunTreeStop.live.stop(identity)
        await desk.setRuns([:])
        let cleaned = await eventually {
            await self.handler.settle()
            return self.steps("cleaned") == 10
        }
        XCTAssertTrue(cleaned, "stopped at \(steps("cleaned"))")
    }

    // MARK: - Parts

    private var wrapper: URL {
        testProductsDirectory.appendingPathComponent("saqlume-run")
    }

    private var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in environment.keys where key.hasPrefix("SAQLUME_RUN_") || key == "CODEX_THREAD_ID"
            || key == "CODEX_SANDBOX" {
            environment[key] = nil
        }
        pointHome(of: &environment, at: root)
        environment[SaqlumeRunMain.placesDirectoryVariable] = places.path
        environment["TMPDIR"] = root.appendingPathComponent("tmp").path
        return environment
    }

    /// A command whose steps are made by a child with a group of its own,
    /// till the file `end-<name>` is there.
    private func launch(_ name: String, _ options: [String]) throws -> Process {
        let process = Process()
        process.executableURL = wrapper
        process.arguments = options + ["--label", name, "--", "bash", "-c", """
            set -m
            echo $$ >> '\(root.path)/pids-\(name)'
            ( echo $BASHPID >> '\(root.path)/pids-\(name)'
              while [ ! -e '\(root.path)/end-\(name)' ]; do echo >> '\(root.path)/steps-\(name)'; sleep 0.02; done ) &
            wait $!
            """]
        process.environment = environment
        process.standardError = FileHandle.nullDevice
        try process.run()
        runs.append(process)
        return process
    }

    private func finish(_ name: String, _ process: Process) throws {
        try Data().write(to: root.appendingPathComponent("end-\(name)"))
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, name)
    }

    private func steps(_ name: String) -> Int {
        (try? Data(contentsOf: root.appendingPathComponent("steps-\(name)")).count) ?? 0
    }

    private func pids(_ name: String) -> [pid_t] {
        let text = (try? String(contentsOf: root.appendingPathComponent("pids-\(name)"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { pid_t($0) }.filter { $0 > 1 }
    }

    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await condition()
    }
}

private final class ClockPastGrace: @unchecked Sendable {
    private let lock = NSLock()
    private var ahead: TimeInterval = 0

    var now: Date { lock.withLock { Date().addingTimeInterval(ahead) } }

    func pass() { lock.withLock { ahead = LoadBook.grace } }
}

/// The desk's routes as the daemon wires them, for any caller.
private final class LiveDesk: HelperRequestHandling, @unchecked Sendable {
    let desk: LoadDesk
    private let freezer = RunFreezer.live(holdsPlace: { _ in false })
    private let lock = NSLock()
    private var pending: [UInt64: AsyncStream<LoadEvent>] = [:]
    private var watch: Task<Void, Never>?
    private var routine: LoadRoutine?

    init(desk: LoadDesk) async {
        self.desk = desk
        await desk.cycle()
        let freezings = await desk.freezings()
        watch = Task { [freezer] in
            for await _ in freezings {
                await desk.settled(await freezer.settle { await desk.freezeWorld() })
            }
        }
    }

    /// A settling nobody's change asked for, as the cycle makes it.
    func settle() async { await desk.settled(await freezer.settle { [desk] in await desk.freezeWorld() }) }

    /// The periodic run every request is of from now on.
    func label(_ run: LoadRoutine) { lock.withLock { routine = run } }

    deinit { watch?.cancel() }

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        let connection = LoadConnection(context.connection ?? 0)
        func counted(_ type: String, _ yes: Bool) -> HelperRouteResponse {
            HelperRouteResponse(type: type, payload: ["counted": .bool(yes)])
        }
        switch request {
        case let .takeLoadPlace(place):
            let ask = LoadAsk(
                label: place.label, command: place.command, cwd: place.cwd, root: context.callerIdentity,
                loadClass: place.loadClass, routine: lock.withLock { routine }, pauses: place.pauses, keeper: context.callerIdentity)
            let (answer, events) = await desk.take(LoadTake(ask: ask), connection: connection)
            lock.withLock { pending[connection.raw] = events }
            return HelperRouteResponse(type: LoadPlaceWire.type, payload: LoadPlaceWire.payload(answer))
        case let .loadPlaceLocked(token):
            return counted("load_place_locked", await desk.locked(token, connection: connection))
        case let .loadPlaceMissed(token):
            return counted("load_place_missed", await desk.missed(token, connection: connection))
        case let .loadPlacePaused(token):
            return counted("load_place_paused", await desk.parked(token, connection: connection))
        default:
            throw LiveHelperDaemonError.stageUnavailable
        }
    }

    func loadEvents(connection: UInt64) -> LoadEventOutlet? {
        lock.withLock { pending.removeValue(forKey: connection) }.map { LoadEventOutlet(events: $0, written: { _ in }) }
    }

    func connectionClosed(_ connection: UInt64) async { await desk.leave(LoadConnection(connection)) }
}
