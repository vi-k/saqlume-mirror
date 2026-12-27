import Foundation
import XCTest

@testable import SaqlumeCore

/// A project with queues, a home and a folder of places of its own, and the
/// built `saqlume-run` started in it (task 543).
final class QueueRunStand {
    let root: URL
    let project: URL
    let store: QueueStore
    private(set) var helpers: [Helper] = []
    /// How long the wrapper looks for a helper that is not there.
    var patience: Double = 0

    init() throws {
        // Short: the helper's socket under it has to fit `sun_path`.
        root = URL(fileURLWithPath: "/tmp/qr-\(UUID().uuidString.prefix(8))", isDirectory: true)
        project = root.appendingPathComponent("repo", isDirectory: true)
        for folder in [project.appendingPathComponent(".git"), testSocketFolder(in: root)] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        store = QueueStore(data: Self.data(in: root))
    }

    /// Where the wrapper finds its data under a home: `run`'s parent on
    /// macOS, `$XDG_DATA_HOME/saqlume` on Linux.
    private static func data(in home: URL) -> URL {
        #if os(macOS)
        testSocketFolder(in: home).deletingLastPathComponent()
        #else
        home.appendingPathComponent(".local/share/saqlume", isDirectory: true)
        #endif
    }

    /// The environment of a wrapper that finds the same queues and places and
    /// no helper, and does not look for one.
    func homeWithoutHelper() throws -> [String: String] {
        let home = root.appendingPathComponent("away", isDirectory: true)
        let away = QueueStore(data: Self.data(in: home))
        for queue in store.all() { try away.write(queue) }
        var environment: [String: String] = [SaqlumeRunMain.queuePatienceVariable: "0"]
        pointHome(of: &environment, at: home)
        return environment
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var key: String { QueueProject.root(of: project.path) }
    var placesRoot: String { root.appendingPathComponent("places").path }
    var socketPath: String { testSocketFolder(in: root).appendingPathComponent("helper.sock").path }
    func files(_ name: String) -> QueuePlaceFiles { QueuePlaceFiles(project: key, name: name, root: placesRoot) }
    func file(_ name: String) -> URL { root.appendingPathComponent(name) }
    func text(_ name: String) -> String { (try? String(contentsOf: file(name), encoding: .utf8)) ?? "" }

    func add(_ name: String, places: Int = 1) throws {
        try store.write(try XCTUnwrap(QueueDescription(
            project: key, name: name, places: places, purpose: "for the case",
            allowed: .init(words: "yes", at: Date(timeIntervalSince1970: 1_798_000_000), session: nil))))
    }

    /// The owner holds the queue or lets it go, by the helper's own desk of
    /// it, which is gone again after.
    func hold(_ name: String, _ held: Bool) async throws {
        try await LoadDesk(files: files(name), stateDirectory: store.folder(project: key, name: name), places: 1)
            .setHeld(held)
    }

    var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for name in environment.keys where name.hasPrefix("SAQLUME_") || name.hasPrefix("CODEX_") || name == "CHECK_QUEUE_OUTER" {
            environment[name] = nil
        }
        pointHome(of: &environment, at: root)
        environment[SaqlumeRunMain.queuePlacesVariable] = placesRoot
        environment[SaqlumeRunMain.queuePatienceVariable] = String(patience)
        environment["RUN"] = testProductsDirectory.appendingPathComponent("saqlume-run").path
        environment["T"] = root.path
        // For the runs a case starts through `check_queue.sh`.
        environment["SAQLUME_RUN_BIN"] = environment["RUN"]
        environment[SaqlumeRunMain.placesDirectoryVariable] = runPlaces
        environment["CHECK_QUEUE_DIR"] = runPlaces
        environment["TMPDIR"] = root.path
        environment["CHECK"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/check_queue.sh").path
        return environment
    }

    /// One run of the wrapper, its stderr kept.
    final class Run {
        let process = Process()
        fileprivate let errors: URL
        var said: String { (try? String(contentsOf: errors, encoding: .utf8)) ?? "" }

        fileprivate init(errors: URL) { self.errors = errors }

        /// Its exit code; -1 when it is still there after `seconds`.
        func finish(_ seconds: Double = 20) -> Int32 {
            let until = Date().addingTimeInterval(seconds)
            while process.isRunning, Date() < until { usleep(10_000) }
            guard !process.isRunning else {
                process.terminate()
                return -1
            }
            return process.terminationStatus
        }
    }

    /// `saqlume-run --queue <queue> -- sh -c <script>`, whose script finds the
    /// wrapper in `$RUN` and the stand's folder in `$T`.
    func run(
        _ script: String, in queue: String = "landing", at folder: URL? = nil, environment extra: [String: String] = [:]
    ) throws -> Run {
        try run(arguments: ["--queue", queue, "--label", queue, "--", "sh", "-c", script], at: folder, environment: extra)
    }

    /// `output` keeps its stdout beside its stderr.
    func run(
        arguments: [String], at folder: URL? = nil, environment extra: [String: String] = [:], output: Bool = false
    ) throws -> Run {
        try start(
            testProductsDirectory.appendingPathComponent("saqlume-run"), arguments, at: folder, environment: extra,
            output: output)
    }

    /// `script` in a bash of its own, in no queue.
    func shell(_ script: String, environment extra: [String: String] = [:]) throws -> Run {
        try start(URL(fileURLWithPath: "/bin/bash"), ["-c", script], at: nil, environment: extra)
    }

    private func start(
        _ program: URL, _ arguments: [String], at folder: URL?, environment extra: [String: String],
        output: Bool = false
    ) throws -> Run {
        let errors = file("err-\(UUID().uuidString.prefix(8))")
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        let run = Run(errors: errors)
        run.process.executableURL = program
        run.process.arguments = arguments
        run.process.currentDirectoryURL = folder ?? project
        run.process.environment = environment.merging(extra) { $1 }
        let kept = try FileHandle(forWritingTo: errors)
        run.process.standardError = kept
        if output { run.process.standardOutput = kept }
        try run.process.run()
        return run
    }

    // MARK: - The helper

    struct Helper {
        let fixture: DaemonFixture
        let running: RunningDaemon
    }

    /// The places of the machine's runs, as this stand's helper and
    /// `check_queue.sh` see them.
    var runPlaces: String { root.appendingPathComponent("check-slots").path }

    /// A helper at the stand's socket, over the stand's queues and places;
    /// `live` sees the processes there are, and what they have open.
    func startHelper(graceOver: Bool = true, live: Bool = false) async throws -> Helper {
        let socket = URL(fileURLWithPath: socketPath)
        let fixture = try DaemonFixture(
            clock: FixtureClock(Date(timeIntervalSince1970: 2_000_000_000)),
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            makeIPCServer: { _, router in UnixSocketServer(socketURL: socket, router: router) })
        fixture.queuePlacesRoot = placesRoot
        fixture.loadPlaceFiles = DirectoryLoadPlaceFiles(directory: runPlaces)
        if live {
            fixture.processProvider.goLive()
            fixture.openFileIDs = SystemServices.openFileIDs()
            fixture.liveRunHands = true
        }
        let queues = QueueStore(data: fixture.root)
        for queue in store.all() { try queues.write(queue) }
        let helper = Helper(fixture: fixture, running: try await fixture.start())
        helpers.append(helper)
        await helper.running.daemon.runSamplingCycle()
        if graceOver { fixture.clock.advance(by: LoadBook.grace + 1) }
        return helper
    }

    func stopHelpers() async {
        for helper in helpers {
            await helper.running.runtime.shutdown()
            helper.fixture.remove()
        }
        helpers = []
    }

    func state(_ helper: Helper, _ name: String = "landing") async -> LoadDeskState? {
        await helper.running.daemon.loadDeskWiring.hall?.desk(.project(root: key, name: name))?.state()
    }

    func waits(
        _ seconds: Double = 15, file: StaticString = #filePath, line: UInt = #line, until ready: () async -> Bool
    ) async throws {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("not within \(seconds) s", file: file, line: line)
    }

    func wait(_ seconds: Double = 10, until ready: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if ready() { return true }
            usleep(10_000)
        }
        return ready()
    }
}
