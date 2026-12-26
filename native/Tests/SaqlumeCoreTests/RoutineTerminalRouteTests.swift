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

/// Run now of a routine whose command goes in the owner's terminal, over the
/// helper's routes (task 522): the real socket, one connection of the window
/// for its requests and one it hears the helper on.
final class RoutineTerminalRouteTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_777_000_000)
    private static let window = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 7_171, startTime: UInt64(now.addingTimeInterval(-600).timeIntervalSince1970 * 1_000_000),
            uid: getuid()),
        parentPID: 1, resolvedExecutablePath: DaemonFixture.windowPath, cwd: "/private/project",
        cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: "saqlume")
    private static let windowCaller = RequestContext(callerIdentity: window.identity)

    private var project = ""
    private var fixture: DaemonFixture!
    private var running: RunningDaemon!

    override func setUp() async throws {
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/rr-" + UUID().uuidString.prefix(8).lowercased() + "/app"
        try FileManager.default.createDirectory(atPath: project + "/.git", withIntermediateDirectories: true)
        let identity = Self.window.identity
        let credentials = PeerCredentials(
            uid: { _ in getuid() }, peer: { _ in PeerToken(pid: identity.pid, version: 7) },
            identity: { _ in identity }, version: { _ in 7 })
        fixture = try DaemonFixture(
            clock: FixtureClock(Self.now), settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.window]],
            makeIPCServer: { url, router in
                UnixSocketServer(socketURL: url, router: router, peerCredentials: credentials)
            })
        running = try await fixture.start()
        // Where the helper publishes it, which a case's helper does not.
        let bin = await running.daemon.baseDirectory.appendingPathComponent("bin/saqlume-run")
        try FileManager.default.createDirectory(
            at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: bin)
        try FileManager.default.copyItem(atPath: RoutineKeeperTests.keeper, toPath: bin.path)
        try await change(["kind": .string("create")])
        try await change([
            "kind": .string("add_periodic"), "key": .string("serve"), "title": .string("Сервер"),
            "settings": .object([
                "rule": .string("manual"), "runner": .string("command"), "command": .string("true"),
                "place": .string("terminal"),
            ]),
        ])
    }

    override func tearDown() async throws {
        await running?.runtime.shutdown()
        fixture?.remove()
        if !project.isEmpty {
            try? FileManager.default.removeItem(atPath: (project as NSString).deletingLastPathComponent)
        }
    }

    // MARK: - The world

    private func change(_ change: [String: JSONValue]) async throws {
        _ = try await running.daemon.handle(
            try HelperRouteRequest.decode(
                kind: .trackerChange, payload: ["project": .string(project), "change": .object(change)]),
            context: Self.windowCaller)
    }

    private var header: TrackerDocument {
        TrackerFormat.parse(
            (try? String(contentsOfFile: project + "/.tracker/routines/serve/routine.md", encoding: .utf8)) ?? "")
    }

    private var runs: [RoutineRunLine] {
        RoutineFormat.runs(
            in: (try? String(contentsOfFile: project + "/.tracker/routines/serve/runs.jsonl", encoding: .utf8)) ?? "")
    }

    private func connect() async throws -> Int32 {
        let path = try await running.daemon.requireFoundation().paths.socketURL.path
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw POSIXError(.ENAMETOOLONG) }
        path.withCString { path in
            withUnsafeMutablePointer(to: &address.sun_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strncpy($0, path, capacity - 1) }
            }
        }
        let descriptor = Libc.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EMFILE) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            Libc.close(descriptor)
            throw POSIXError(.ECONNREFUSED)
        }
        return descriptor
    }

    private func send(_ type: String, _ id: String, _ payload: [String: JSONValue], to descriptor: Int32) throws {
        let body: JSONValue = .object([
            "protocol_version": .number(1), "request_id": .string(id), "type": .string(type),
            "payload": .object(payload),
        ])
        let line = try JSONEncoder().encode(body) + Data("\n".utf8)
        let sent = line.withUnsafeBytes { Libc.write(descriptor, $0.baseAddress, $0.count) }
        guard sent == line.count else { throw POSIXError(.EIO) }
    }

    /// The next line, or ETIMEDOUT: an answer the helper holds back is what
    /// these cases are about.
    private func line(from descriptor: Int32, within seconds: Double = 5) throws -> Data {
        var bytes = Data()
        var byte: UInt8 = 0
        let end = Date().addingTimeInterval(seconds)
        while true {
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
            let left = Int32(max(0, end.timeIntervalSinceNow) * 1_000)
            guard Libc.poll(&ready, 1, left) > 0 else { throw POSIXError(.ETIMEDOUT) }
            guard Libc.read(descriptor, &byte, 1) == 1 else { throw POSIXError(.ECONNRESET) }
            if byte == 0x0A { return bytes }
            bytes.append(byte)
        }
    }

    /// The next call to the window, past the snapshots between.
    private func call(on descriptor: Int32) throws -> (name: String, id: String, arguments: [String: JSONValue]) {
        while true {
            let event = try ProtocolCodec.decodeEvent(try line(from: descriptor))
            guard event.type == "app_call" else { continue }
            guard case let .string(id)? = event.payload["call_id"], case let .string(name)? = event.payload["name"],
                case let .object(arguments)? = event.payload["arguments"]
            else { throw POSIXError(.EBADMSG) }
            return (name, id, arguments)
        }
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private var routine: [String: JSONValue] { ["project": .string(project), "routine": .string("serve")] }

    // MARK: - Cases

    /// The window answers the helper's call over the connection its own Run
    /// now went by, and a connection answers one request at a time: a run
    /// that waited for the window there would wait for itself.
    func testRunNowIsAnsweredBeforeTheWindowAnswersOnTheSameConnection() async throws {
        let events = try await connect()
        defer { Libc.close(events) }
        try send("subscribe_snapshots", "s", [:], to: events)
        XCTAssertEqual(try ProtocolCodec.decodeResponse(try line(from: events)).type, "subscribed")
        let requests = try await connect()
        defer { Libc.close(requests) }

        try send("routine_run", "run", routine, to: requests)
        let answer = try ProtocolCodec.decodeResponse(try line(from: requests))
        XCTAssertEqual(answer.requestID, "run")
        XCTAssertNil(answer.error)
        XCTAssertEqual(header.routineRun?.id, "serve-1")

        let asked = try call(on: events)
        XCTAssertEqual(asked.name, "routine_terminal")
        XCTAssertEqual(asked.arguments["routine"], .string("serve"))
        XCTAssertEqual(asked.arguments["title"], .string("Сервер"))
        XCTAssertEqual(asked.arguments["run"], .string("serve-1"))
        XCTAssertEqual(asked.arguments["place"], .string("terminal"))
        XCTAssertEqual(asked.arguments["by"], .string("owner"))
        guard case let .string(keeper)? = asked.arguments["keeper"],
            case let .string(address)? = asked.arguments["address"]
        else { return XCTFail("no line to type: \(asked.arguments)") }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: keeper), keeper)
        XCTAssertFalse(address.isEmpty)

        try send(
            "app_call_done", "done",
            ["call_id": .string(asked.id), "result": .object(["refused": .string("no terminal")])], to: requests)
        XCTAssertEqual(try ProtocolCodec.decodeResponse(try line(from: requests)).requestID, "done")
        let ended = await eventually { self.header.routineRun == nil && !self.runs.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertEqual(runs.last?.outcome, .failed)
        XCTAssertEqual(runs.last?.why, "terminal not started")
    }

    /// No window, no terminal: a refusal, and no run to its name.
    func testWithNoWindowItIsRefusedAndNothingBegins() async throws {
        do {
            _ = try await running.daemon.handle(
                try HelperRouteRequest.decode(kind: .routineRun, payload: routine), context: Self.windowCaller)
            XCTFail("it began")
        } catch let refusal as TrackerRefusal {
            XCTAssertEqual(refusal.routeFailureCode, "tracker_routine_needs_window")
        }
        XCTAssertNil(header.routineRun)
        XCTAssertEqual(runs, [])
    }

    /// What the window draws the row and the archive by.
    func testTheSnapshotNamesThePlaceAndTheArchiveKeepsThatItWasManual() async throws {
        let desk = await running.daemon.routineDesk()
        await desk?.refresh(project: project)
        let row = await desk?.summary.first
        XCTAssertEqual(row?.manual, true)
        XCTAssertEqual(row?.place, "terminal")

        try await change([
            "kind": .string("routine"), "routine": .string("serve"), "action": .string("close"),
            "status": .string("done"),
        ])
        let trackers = await running.daemon.trackerState.desks
        let tracker = try XCTUnwrap(trackers[project])
        let kept = await tracker.index().routineArchive
        XCTAssertEqual(kept?.row(.of("serve"))?.manual, true)
        XCTAssertEqual(kept.flatMap { RoutineArchive.parse($0.rendered()) }, kept)
    }
}
