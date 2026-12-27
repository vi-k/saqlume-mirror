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

/// The load desk's routes from the socket's side (task 148): whose run is let
/// in, where a run inside a run goes, what the owner's window alone may do,
/// what a waiter hears on its connection, what the snapshot shows, and what
/// the owner's stop signals and in which order.
final class LoadDeskRouteTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// A Codex session, recognised by the fixture's signature provider.
    private static let agent = process(
        pid: 4_242, parent: 1, ago: 3_600,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex")
    /// `saqlume-run` in the session, its command, and the command's step.
    private static let wrapper = process(pid: 5_151, parent: 4_242, ago: 60, path: wrapperPath, basename: "saqlume-run")
    private static let command = process(pid: 5_252, parent: 5_151, ago: 50, path: "/bin/zsh", basename: "zsh")
    private static let step = process(pid: 5_353, parent: 5_252, ago: 40, path: "/usr/bin/swift", basename: "swift")
    /// `check.sh` in the session, its holder (`--hold --owner 8080`) and a step.
    private static let script = process(pid: 8_080, parent: 4_242, ago: 30, path: "/bin/bash", basename: "bash")
    private static let holder = process(pid: 8_181, parent: 8_080, ago: 20, path: wrapperPath, basename: "saqlume-run")
    private static let scriptStep = process(pid: 8_282, parent: 8_080, ago: 10, path: "/usr/bin/swift", basename: "swift")
    /// A program of the owner's in no session at all.
    private static let stranger = process(pid: 6_161, parent: 1, ago: 60, path: "/usr/bin/python3", basename: "python3")
    private static let window = process(pid: 7_070, parent: 1, ago: 600, path: DaemonFixture.windowPath, basename: "saqlume")
    private static let wrapperPath = "/Users/me/Library/Application Support/Saqlume/bin/saqlume-run"
    private static let table = [agent, wrapper, command, step, script, holder, scriptStep, stranger, window]

    private var nextConnection: UInt64 = 1_000

    // MARK: - Decoding

    func testARequestIsReadSoftlyAndCutShort() throws {
        let words: [JSONValue] = (1...25).map { .string("w\($0)") } + [.string(String(repeating: "x", count: 300))]
        let read = try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: [
            "label": .string("check\nall"), "command": .array([.string(String(repeating: "y", count: 250))] + words),
            "cwd": .string("/private/project"), "class": .string("urgent"),
            "since": .string("2026-12-13T10:00:00Z"), "field_from_a_newer_build": .number(1),
            "holding": .object([
                "place": .number(2), "token": .string("t"), "held_since": .string("2026-12-13T10:05:00Z"),
            ]),
            "owner": .number(8_080),
        ])
        guard case let .takeLoadPlace(place) = read else { return XCTFail("\(read)") }
        XCTAssertEqual(place.label, "check all")
        XCTAssertEqual(place.command.count, 20)
        XCTAssertEqual(place.command.first?.count, 200)
        XCTAssertEqual(place.loadClass, .default)
        XCTAssertEqual(place.since, ProtocolCodec.moment(from: "2026-12-13T10:00:00Z"))
        XCTAssertEqual(place.holding, LoadTake.Holding(
            place: 2, token: "t", heldSince: ProtocolCodec.moment(from: "2026-12-13T10:05:00Z")))
        XCTAssertEqual(place.owner, 8_080)
        for bad: [String: JSONValue] in [
            ["command": .array([]), "cwd": .string("/")],
            ["label": .string("l"), "command": .string("swift test"), "cwd": .string("/")],
            ["label": .string("l"), "command": .array([]), "cwd": .string("/"), "owner": .number(1)],
            ["label": .string("l"), "command": .array([]), "cwd": .string("/"),
             "holding": .object(["place": .number(0), "token": .string("t")])],
            ["label": .string("l"), "command": .array([]), "cwd": .string("/"),
             "holding": .object(["place": .number(1), "token": .string("t"), "share": .object(["cpus": .number(0)])])],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .takeLoadPlace, payload: bad), "\(bad)")
        }
        XCTAssertTrue(HelperRouteKind.takeLoadPlace.namesAThread)
        XCTAssertTrue(HelperRouteKind.stopLoadRun.leavesTheLine)
        XCTAssertThrowsError(try HelperRouteRequest.decode(
            kind: .stopLoadRun, payload: ["token": .string("t"), "kill": .bool(true)]))
        guard case .setLoadOrder(tokens: ["b", "a"], queue: nil) = try HelperRouteRequest.decode(
            kind: .setLoadOrder, payload: ["order": .array([.string("b"), .string("a")])])
        else { return XCTFail("the order is not read") }
        for bad: [String: JSONValue] in [
            [:], ["order": .string("a")], ["order": .array([.string("")])], ["order": .array([.number(1)])],
            ["order": .array([.string("a"), .string("a")])], ["order": .array([]), "token": .string("a")],
            ["order": .array((0...1_000).map { .string("t\($0)") })],
        ] {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .setLoadOrder, payload: bad), "\(bad)")
        }
    }

    // MARK: - Whose run

    func testTheFirstRequestIsLetInOnlyFromAnOwnSession() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }

        let foreign = try await running.daemon.handle(Self.place(), context: caller(Self.wrapper, running))
        let stranger = try await running.daemon.handle(Self.place(), context: caller(Self.stranger, running))
        let row = try await Self.makeTheSessionOwn(running.daemon)
        let own = try await running.daemon.handle(Self.place(), context: caller(Self.wrapper, running))

        XCTAssertEqual(foreign.type, "load_place")
        XCTAssertEqual(foreign.payload, ["outcome": .string("outside"), "reason": .string("not_own")])
        XCTAssertEqual(stranger.payload, ["outcome": .string("outside"), "reason": .string("not_own")])
        XCTAssertEqual(own.payload["outcome"], .string("granted"))
        XCTAssertEqual(own.payload["place"], .number(1))
        XCTAssertEqual(own.payload["places"], .number(2))
        let machine = LiveHelperDaemon.loadMachine()
        let share = LoadShare.of(ncpu: machine.ncpu, memsize: machine.memsize, places: 2)
        XCTAssertEqual(own.payload["share"], .object([
            "cpus": .number(Double(share.cpus)), "memory_mb": .number(Double(share.memoryMB)),
        ]))
        let state = await running.daemon.loadDeskWiring.desk?.state()
        let desk = try XCTUnwrap(state)
        XCTAssertEqual(desk.holders.map(\.session), [row.id])
        XCTAssertEqual(desk.holders.map(\.label), ["check"])
        await running.runtime.shutdown()
    }

    func testWithMonitoringOffAFirstRequestGoesOutsideAndAReturningOneIsTaken() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false)), context: .inProcess)

        let first = try await running.daemon.handle(Self.place(), context: caller(Self.wrapper, running))
        let back = try await running.daemon.handle(
            Self.place(since: Self.now), context: caller(Self.wrapper, running))

        XCTAssertEqual(first.payload, ["outcome": .string("outside"), "reason": .string("monitoring_off")])
        XCTAssertEqual(back.payload["outcome"], .string("granted"))
        await running.runtime.shutdown()
    }

    /// A run that holds its file came back after its connection broke: its
    /// command runs whatever the helper says, so its session is not asked.
    func testARunHoldingItsFileIsTakenBackWithoutItsSession() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let token = String(repeating: "ab", count: 16)

        let back = try await running.daemon.handle(
            Self.place(holding: LoadTake.Holding(place: 2, token: token)), context: caller(Self.stranger, running))

        XCTAssertEqual(back.payload["outcome"], .string("holding"))
        XCTAssertEqual(back.payload["token"], .string(token))
        XCTAssertEqual(back.payload["place"], .number(2))
        await running.runtime.shutdown()
    }

    /// The wrapper that came back says when it took its lock, and the desk
    /// shows it (task 461).
    func testARunBackIsShownHeldSinceItsWrapperSays() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let told = Self.now.addingTimeInterval(-1_200)

        _ = try await running.daemon.handle(
            Self.place(
                since: Self.now.addingTimeInterval(-1_800),
                holding: LoadTake.Holding(place: 1, token: String(repeating: "ab", count: 16), heldSince: told)),
            context: caller(Self.wrapper, running))

        let state = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(state?.holders.map(\.heldSince), [told])
        await running.runtime.shutdown()
    }

    /// The runs of the helper before find the new one ahead of its first
    /// cycle, when it knows no session yet. The cycle names them, one that
    /// holds a place, one that waits and one that stands alike, and their
    /// session reads them as its own (task 461).
    func testRunsBackBeforeTheFirstCycleAreNamedByIt() async throws {
        let (fixture, running) = try await startUncycled()
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        let tokens = ["ab", "cd"].map { String(repeating: $0, count: 16) }
        _ = try await running.daemon.handle(
            Self.place(since: Self.now, holding: LoadTake.Holding(place: 1, token: tokens[0])),
            context: caller(Self.wrapper, running))
        _ = try await running.daemon.handle(Self.place(since: Self.now), context: caller(Self.step, running))
        _ = try await running.daemon.handle(
            .takeLoadPlace(LoadPlaceRequest(
                label: "night", command: ["models"], cwd: "/private/project", since: Self.now,
                parked: LoadTake.Parked(token: tokens[1], by: .owner, since: Self.now), pauses: true)),
            context: caller(Self.holder, running))
        _ = try await running.daemon.handle(
            Self.place(since: Self.now), context: caller(Self.stranger, running))
        func sessions(_ state: LoadDeskState) -> [String?] {
            state.holders.map(\.session) + state.standing.map(\.session) + state.waiting.map(\.session)
        }
        let before = await desk.state()
        XCTAssertEqual(sessions(before), [nil, nil, nil, nil], "the case is of the time before the first cycle")

        await running.daemon.runSamplingCycle()

        let row = try await Self.makeTheSessionOwn(running.daemon)
        let after = await desk.state()
        XCTAssertEqual(sessions(after), [row.id, row.id, row.id, nil], "a run in no session stays nobody's")
        XCTAssertEqual(after.holders.first?.sessionName, after.waiting.first?.sessionName)
        XCTAssertNotNil(after.holders.first?.sessionName)
        XCTAssertEqual(after.holders.map(\.token), [tokens[0]])
        XCTAssertEqual(after.waiting.map(\.position), before.waiting.map(\.position), "naming moves nobody")
        let read = try await describeLoad(caller(Self.command, running), running)
        XCTAssertEqual(Self.objects(read.payload["holders"]).map { $0["yours"] }, [.bool(true)])
        await running.runtime.shutdown()
    }

    private static func host() throws -> HostSample {
        try HostSample(capturedAt: now, cpuPercent: MachineCPUShare(percent: 0), memoryUsedBytes: 0, memoryTotalBytes: 1)
    }

    /// A session no cycle has seen yet is looked for on the next ones; one
    /// found is not lost when its row goes.
    func testARunNotNamedByOneCycleIsNamedByALaterAndKeepsItsName() async throws {
        let (fixture, running) = try await startUncycled()
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        _ = try await running.daemon.handle(
            Self.place(since: Self.now, holding: LoadTake.Holding(place: 1, token: String(repeating: "ab", count: 16))),
            context: caller(Self.wrapper, running))
        func watch(_ sessions: [TrackedAgentSession], _ rows: [AgentSession]) async throws -> [String?] {
            await running.daemon.watchLoadRuns(
                sessions: sessions, rows: rows, processes: Self.table, shape: ProcessTreeShape(), buildDaemons: [:], host: try Self.host())
            return await desk.state().holders.map(\.session)
        }

        let unseen = try await watch([], [])
        await running.daemon.runSamplingCycle()
        let tracked = await running.daemon.sessionRegistry.sessionsAndShape().sessions
        let rows = await running.daemon.shared.snapshot()?.agents ?? []
        let seen = try await watch(tracked, rows)
        let gone = try await watch([], [])

        XCTAssertEqual(unseen, [nil])
        XCTAssertEqual(seen, rows.map(\.id))
        XCTAssertEqual(gone, rows.map(\.id))
        await running.runtime.shutdown()
    }

    /// A run of a Codex thread under the shared server is in no session by
    /// its process alone: it is found by the thread its wrapper named, as on
    /// its first request.
    func testARunBackOfACodexThreadIsNamedByItsThread() async throws {
        let (fixture, running) = try await startUncycled()
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        let server = Self.process(pid: 4_300, parent: 4_242, ago: 3_000, path: "/usr/bin/node", basename: "node")
        let run = Self.process(pid: 4_400, parent: 4_300, ago: 60, path: Self.wrapperPath, basename: "saqlume-run")
        let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
        _ = try await running.daemon.handle(
            Self.place(since: Self.now, holding: LoadTake.Holding(place: 1, token: String(repeating: "ab", count: 16))),
            context: caller(run, running).naming(thread: thread))
        await running.daemon.runSamplingCycle()
        let tracked = await running.daemon.sessionRegistry.sessionsAndShape().sessions
        let rows = await running.daemon.shared.snapshot()?.agents ?? []

        await running.daemon.watchLoadRuns(
            sessions: tracked, rows: rows, processes: Self.table + [server, run],
            shape: ProcessTreeShape(
                detached: [server.identity], threadServers: [server.identity],
                rootByThread: [thread: Self.agent.identity]),
            buildDaemons: [:], host: try Self.host())

        let named = await desk.state().holders.map(\.session)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(named, rows.map(\.id))
        await running.runtime.shutdown()
    }

    /// The window went on under another thread (`/new`), or another took the
    /// run's thread up (`codex resume`): the run goes with its thread, and
    /// stays where it was while nothing shows the thread (task 464).
    func testARunOfACodexThreadGoesWithItsThread() async throws {
        let (fixture, running) = try await startUncycled()
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        let server = Self.process(pid: 4_300, parent: 4_242, ago: 3_000, path: "/usr/bin/node", basename: "node")
        let run = Self.process(pid: 4_400, parent: 4_300, ago: 60, path: Self.wrapperPath, basename: "saqlume-run")
        let other = Self.process(pid: 4_500, parent: 1, ago: 500, path: "/usr/bin/codex", basename: "codex")
        let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
        _ = try await running.daemon.handle(
            Self.place(since: Self.now, holding: LoadTake.Holding(place: 1, token: String(repeating: "ab", count: 16))),
            context: caller(run, running).naming(thread: thread))
        await running.daemon.runSamplingCycle()
        let tracked = await running.daemon.sessionRegistry.sessionsAndShape().sessions
        let rows = await running.daemon.shared.snapshot()?.agents ?? []
        let window = try XCTUnwrap(tracked.first)
        let second = TrackedAgentSession(
            id: "codex-other", agentSessionID: nil, vendor: .codex, rootIdentity: other.identity,
            state: .working, stateSource: .process, cwdBasename: "project", lastSeenAt: Self.now)
        func shown(on shape: ProcessTreeShape) async throws -> String? {
            await running.daemon.watchLoadRuns(
                sessions: tracked + [second], rows: rows, processes: Self.table + [server, run, other],
                shape: shape, buildDaemons: [:], host: try Self.host())
            return await desk.state().holders.first?.session
        }
        func shape(
            window: [String: ProcessIdentity] = [:], row: [String: ProcessIdentity] = [:]
        ) -> ProcessTreeShape {
            ProcessTreeShape(
                detached: [server.identity], threadServers: [server.identity], rootByThread: window, rowByThread: row)
        }

        let first = try await shown(on: shape(window: [thread: Self.agent.identity]))
        let nowhere = try await shown(on: shape())
        // The window shows the next thread, and this one has no row.
        let left = try await shown(on: shape(window: ["019a1b2c-0000-7000-8000-000000000000": Self.agent.identity]))
        let apart = try await shown(on: shape(row: [thread: other.identity]))
        let back = try await shown(on: shape(window: [thread: Self.agent.identity]))

        XCTAssertEqual(first, window.id)
        XCTAssertEqual(nowhere, window.id)
        XCTAssertNil(left, "it read as the next thread's")
        XCTAssertEqual(apart, "codex-other")
        XCTAssertEqual(back, window.id)
        await running.runtime.shutdown()
    }

    /// A wrapper under a run that holds a place goes at once in its share; a
    /// caller showing the same token from outside the run's tree stands in
    /// the queue like anyone.
    func testARunInsideAHeldPlaceGoesAtOnceAndOnlyFromInsideItsTree() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let outer = caller(Self.wrapper, running)
        let granted = try await running.daemon.handle(Self.place(), context: outer)
        let token = try XCTUnwrap(Self.string(granted.payload["token"]))
        let locked = try await running.daemon.handle(.loadPlaceLocked(token: token), context: outer)

        let inner = try await running.daemon.handle(
            Self.place(inside: token), context: caller(Self.step, running))
        let outsider = try await running.daemon.handle(
            Self.place(since: Self.now, inside: token), context: caller(Self.stranger, running))

        XCTAssertEqual(locked.payload, ["counted": .bool(true)])
        XCTAssertEqual(inner.payload["outcome"], .string("nested"))
        XCTAssertNotNil(inner.payload["share"])
        XCTAssertEqual(outsider.payload["outcome"], .string("granted"))
        XCTAssertEqual(outsider.payload["place"], .number(2))
        await running.runtime.shutdown()
    }

    /// Just after a new helper began, a wrapper inside a run that has not
    /// come back yet is asked to ask again, not queued for a place its own
    /// outer run holds; once the run is back it goes at once. Past the
    /// grace, a token nobody holds is no reason to wait.
    func testARunInsideARunNotBackYetAsksAgainUntilTheRunIsBack() async throws {
        let (fixture, running) = try await start(graceOver: false)
        defer { fixture.remove() }
        let token = String(repeating: "cd", count: 16)

        var early: Error?
        do {
            _ = try await running.daemon.handle(
                Self.place(since: Self.now, inside: token), context: caller(Self.step, running))
        } catch {
            early = error
        }
        let back = try await running.daemon.handle(
            Self.place(holding: LoadTake.Holding(place: 1, token: token)), context: caller(Self.wrapper, running))
        let inner = try await running.daemon.handle(
            Self.place(since: Self.now, inside: token), context: caller(Self.step, running))
        fixture.clock.advance(by: LoadBook.grace + 1)
        let stranger = try await running.daemon.handle(
            Self.place(since: Self.now, inside: String(repeating: "ef", count: 16)),
            context: caller(Self.stranger, running))

        XCTAssertEqual(early as? LiveHelperDaemonError, .stageUnavailable)
        XCTAssertEqual(back.payload["outcome"], .string("holding"))
        XCTAssertEqual(inner.payload["outcome"], .string("nested"))
        XCTAssertEqual(stranger.payload["outcome"], .string("granted"))
        await running.runtime.shutdown()
    }

    func testAHolderNamesItsOwnerOnlyIfItIsItsParent() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)

        let wrong = await Self.failureCode {
            try await running.daemon.handle(Self.place(owner: Self.agent.identity.pid), context: self.caller(Self.holder, running))
        }
        let right = try await running.daemon.handle(
            Self.place(owner: Self.script.identity.pid), context: caller(Self.holder, running))

        XCTAssertEqual(wrong, "not_the_owner")
        XCTAssertEqual(right.payload["outcome"], .string("granted"))
        await running.runtime.shutdown()
    }

    func testTheOwnersRoutesAreTheWindowsAlone() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let granted = try await running.daemon.handle(Self.place(), context: caller(Self.wrapper, running))
        let token = try XCTUnwrap(Self.string(granted.payload["token"]))

        var refused: [String?] = []
        for context in [caller(Self.wrapper, running), caller(Self.stranger, running), .unknown] {
            for route: HelperRouteRequest in [
                .setLoadHold(held: true), .setLoadOrder(tokens: [token]), .stopLoadRun(token: token),
            ] {
                refused.append(await Self.failureCode { try await running.daemon.handle(route, context: context) })
            }
        }
        let held = try await running.daemon.handle(.setLoadHold(held: true), context: caller(Self.window, running))
        let order = try await running.daemon.handle(
            .setLoadOrder(tokens: [token, "nobody"]), context: caller(Self.window, running))
        XCTAssertEqual(order.type, "load_order")
        XCTAssertEqual(order.payload, ["changed": .bool(false), "saved": .bool(true), "orders": .number(0)],
            "a run with a place does not move")
        let unknown = await Self.failureCode {
            try await running.daemon.handle(.stopLoadRun(token: "nobody"), context: self.caller(Self.window, running))
        }

        XCTAssertEqual(refused, Array(repeating: "owner_only", count: 9))
        XCTAssertEqual(fixture.stopSignals.attempts(), [])
        XCTAssertEqual(held.payload, ["held": .bool(true), "changed": .bool(true), "saved": .bool(true)])
        let state = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(state?.held, true)
        XCTAssertEqual(unknown, "unknown_load_run")
        await running.runtime.shutdown()
    }

    // MARK: - Snapshot

    func testTheSnapshotShowsTheDeskAndReadsBack() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let row = try await Self.makeTheSessionOwn(running.daemon)
        let granted = try await running.daemon.handle(Self.place(), context: caller(Self.wrapper, running))
        let token = try XCTUnwrap(Self.string(granted.payload["token"]))
        // The name a waiter reads is the one the window shows, else the
        // vendor and process: the id is a key nobody reads.
        let drawn = try ProtocolCodec.encodeDomain(row)
        let name = try XCTUnwrap(
            Self.string(drawn["name"]).flatMap { $0.isEmpty ? nil : $0 }
                ?? row.pid.map { "\(row.vendor.rawValue) \($0)" })

        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.loadDesk?.holders.first?.token == token
        }
        XCTAssertTrue(shown, "the snapshot never showed the place")
        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        let payload = try ProtocolCodec.encodeDomain(snapshot)
        guard case let .object(desk)? = payload["load_desk"], case let .array(holders)? = desk["holders"],
              case let .object(first)? = holders.first, case let .object(share)? = desk["share"]
        else { return XCTFail("no load_desk in \(payload.keys.sorted())") }
        XCTAssertEqual(desk["places"], .number(2))
        XCTAssertEqual(desk["held"], .bool(false))
        XCTAssertNotNil(share["memory_mb"])
        XCTAssertEqual(first["token"], .string(token))
        XCTAssertEqual(first["command"], .array([.string("scripts/check.sh")]))
        XCTAssertEqual(first["session"], .string(row.id))
        XCTAssertEqual(first["session_name"], .string(name))
        XCTAssertEqual(try Snapshot(payload: payload), snapshot)
        await running.runtime.shutdown()
    }

    // MARK: - describe_load

    /// Two runs of other sessions hold both places and the caller's own run
    /// waits: the caller reads its run as its own, its place in the queue and
    /// the two it waits behind by their sessions' names, and nothing of the
    /// desk's keys — no token, no session id — nor the user's name (task 149,
    /// R5, R6, R8). Once its run holds a place, the answer says so.
    func testDescribeLoadTellsAWaiterItsPlaceAndWhomItWaitsBehind() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let row = try await Self.makeTheSessionOwn(running.daemon)
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for (index, name) in ["saqlume#139", "hisbible"].enumerated() {
            _ = await desk.take(LoadTake(ask: LoadAsk(
                label: "check \(index + 1)", command: ["scripts/check.sh"], cwd: home + "/development/\(name)",
                session: "other-session-\(index + 1)", sessionName: name)),
                connection: LoadConnection(UInt64(900 + index)))
        }
        let waiting = try await running.daemon.handle(
            Self.place(cwd: home + "/development/scopo"), context: caller(Self.wrapper, running))
        let drawn = try ProtocolCodec.encodeDomain(row)
        let name = try XCTUnwrap(
            Self.string(drawn["name"]).flatMap { $0.isEmpty ? nil : $0 }
                ?? row.pid.map { "\(row.vendor.rawValue) \($0)" })

        let read = try await describeLoad(caller(Self.command, running), running)

        XCTAssertEqual(waiting.payload["outcome"], .string("queued"))
        XCTAssertEqual(read.type, "load_desk")
        let answer = read.payload
        XCTAssertEqual(answer["places"], .number(2))
        XCTAssertEqual(answer["held_by_owner"], .bool(false))
        XCTAssertNotNil(answer["share"])
        XCTAssertNotNil(answer["files"])
        let holders = Self.objects(answer["holders"])
        XCTAssertEqual(holders.map { $0["session_name"] }, [.string("saqlume#139"), .string("hisbible")])
        XCTAssertEqual(holders.map { $0["place"] }, [.number(1), .number(2)])
        XCTAssertEqual(holders.map { $0["yours"] }, [.bool(false), .bool(false)])
        XCTAssertEqual(holders.first?["cwd"], .string("~/development/saqlume#139"))
        XCTAssertEqual(holders.first?["command"], .array([.string("scripts/check.sh")]))
        let waiters = Self.objects(answer["waiting"])
        XCTAssertEqual(waiters.count, 1)
        XCTAssertEqual(waiters.first?["position"], .number(1))
        XCTAssertEqual(waiters.first?["yours"], .bool(true))
        XCTAssertEqual(waiters.first?["session_name"], .string(name))
        XCTAssertEqual(waiters.first?["cwd"], .string("~/development/scopo"))
        XCTAssertEqual(waiters.first?["label"], .string("check"))
        guard case let .object(you)? = answer["you"] else { return XCTFail("no you in \(answer.keys.sorted())") }
        XCTAssertEqual(you["runs"], .string("queued"))
        XCTAssertNil(you["reason"])
        XCTAssertEqual(you["session_name"], .string(name))
        let mine = Self.objects(you["waiting"])
        XCTAssertEqual(mine.first?["position"], .number(1))
        XCTAssertEqual(mine.first?["label"], .string("check"))
        XCTAssertEqual(
            Self.objects(mine.first?["ahead"]).map { $0["session_name"] },
            [.string("saqlume#139"), .string("hisbible")])
        XCTAssertEqual(Self.objects(you["holding"]).count, 0)
        // Nothing an agent could stop a run with, nor whose session it is.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let text = String(decoding: try encoder.encode(JSONValue.object(answer)), as: UTF8.self)
        let state = await desk.state()
        for secret in state.holders.map(\.token) + state.waiting.map(\.token)
            + [row.id, "other-session-1", "other-session-2", home + "/"] {
            XCTAssertFalse(text.contains(secret), secret)
        }

        await desk.leave(LoadConnection(900))
        let after = try await describeLoad(caller(Self.command, running), running)
        guard case let .object(youAfter)? = after.payload["you"] else { return XCTFail("no you") }
        XCTAssertEqual(Self.objects(youAfter["waiting"]).count, 0)
        XCTAssertEqual(Self.objects(youAfter["holding"]).map { $0["label"] }, [.string("check")])
        XCTAssertEqual(Self.objects(youAfter["holding"]).map { $0["place"] }, [.number(1)])
        await running.runtime.shutdown()
    }

    /// A caller in a session not the owner's, and one in none, read the queue
    /// and that their runs go at once; with monitoring off the answer says
    /// so. A run of no known session is nobody's, the caller's of no session
    /// included (R6, R7).
    func testDescribeLoadSaysWhoseRunsGoAtOnceAndWhy() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        _ = await desk.take(
            LoadTake(ask: LoadAsk(label: "nobody's", command: ["swift", "test"], cwd: "/private/elsewhere")),
            connection: LoadConnection(900))

        let foreign = try await describeLoad(caller(Self.command, running), running)
        let stranger = try await describeLoad(caller(Self.stranger, running), running)
        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false)), context: .inProcess)
        let unwatched = try await describeLoad(caller(Self.command, running), running)

        for (read, reason) in [(foreign, "not_own"), (stranger, "not_own"), (unwatched, "monitoring_off")] {
            guard case let .object(you)? = read.payload["you"] else { return XCTFail("no you in \(read.payload)") }
            XCTAssertEqual(you["runs"], .string("at_once"))
            XCTAssertEqual(you["reason"], .string(reason))
            let holders = Self.objects(read.payload["holders"])
            XCTAssertEqual(holders.map { $0["label"] }, [.string("nobody's")])
            XCTAssertEqual(holders.map { $0["yours"] }, [.bool(false)])
            XCTAssertNil(holders.first?["session_name"])
        }
        guard case let .object(strangerYou)? = stranger.payload["you"] else { return XCTFail("no you") }
        XCTAssertNil(strangerYou["session_name"])
        await running.runtime.shutdown()
    }

    /// The machine is busy with others, and a run goes beyond the usual number
    /// (task 570).
    func testDescribeLoadSaysWhyAFreePlaceIsKeptAndWhoWentBeyond() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        func take(_ n: UInt64) async {
            _ = await desk.take(
                LoadTake(ask: LoadAsk(label: "r\(n)", command: ["x"], cwd: "/", session: nil)), connection: LoadConnection(900 + n))
        }
        func look(_ cores: Double, pressure: MemoryPressureLevel = .normal) async {
            for _ in 0..<40 {
                let since = fixture.clock.now()
                fixture.clock.advance(by: 5)
                let lineup = await desk.toMeasure().lineup
                await desk.look(
                    MachineLook(
                        at: fixture.clock.now(), cores: cores, runs: .init(since: since, used: 0), pressure: pressure,
                        availableMemory: 1 << 50),
                    of: lineup)
            }
        }
        await take(1)
        await take(2)
        await look(0)
        await take(3)
        var read = try await describeLoad(caller(Self.command, running), running).payload
        XCTAssertEqual(read["extra_places"], .number(1))
        XCTAssertNil(read["busy_elsewhere"])
        XCTAssertEqual(Self.objects(read["holders"]).map { $0["extra"] }, [nil, nil, .bool(true)])

        for n in [1, 2] as [UInt64] { await desk.leave(LoadConnection(900 + n)) }
        await look(0, pressure: .critical)
        await take(4)
        read = try await describeLoad(caller(Self.command, running), running).payload
        XCTAssertEqual(read["busy_elsewhere"], .object(["memory": .bool(true)]))
        XCTAssertEqual(Self.objects(read["holders"]).map { $0["extra"] }, [nil], "it is one of the usual now")
        await running.runtime.shutdown()
    }

    /// Before the first cycle the helper cannot say where the caller stands,
    /// and says so; the queue is read all the same.
    func testDescribeLoadBeforeTheFirstCycleShowsTheQueueAndKnowsNoCallerYet() async throws {
        let fixture = try DaemonFixture(
            clock: FixtureClock(Self.now),
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [Self.table],
            signalsRetireProcesses: false,
            makeIPCServer: { _, _ in FixtureNoopIPCServer() })
        defer { fixture.remove() }
        let running = try await fixture.start()
        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: true)), context: .inProcess)

        let read = try await describeLoad(caller(Self.command, running), running)

        guard case let .object(you)? = read.payload["you"] else { return XCTFail("no you in \(read.payload)") }
        XCTAssertEqual(you["runs"], .string("not_known_yet"))
        XCTAssertNil(you["reason"])
        XCTAssertEqual(read.payload["places"], .number(2))
        XCTAssertEqual(read.payload["holders"], .array([]))
        await running.runtime.shutdown()
    }

    /// A helper with no desk has no queue to read: the agent is told so and
    /// runs as usual (R9).
    func testDescribeLoadWithoutADeskSaysThereIsNoQueue() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        await running.daemon.stopLoadDesk()

        let refused = await Self.failureCode { try await self.describeLoad(self.caller(Self.command, running), running) }

        XCTAssertEqual(refused, "no_load_queue")
        await running.runtime.shutdown()
    }

    // MARK: - On the socket

    /// Two wrappers, one free place (the other file is locked by a run
    /// outside the desk): the second waits, and is granted the place the
    /// moment the first one's connection ends. A waiter whose connection
    /// ends leaves the queue. On macOS the kernel names the peers; Linux
    /// names no process yet (task 109), and a wrapper stands in for them.
    func testASecondWrapperWaitsAndIsGrantedWhenTheFirstLeaves() async throws {
        #if os(macOS)
        let peer: ProcessSnapshot? = nil
        #else
        let peer: ProcessSnapshot? = Self.wrapper
        #endif
        let (fixture, running) = try await start(socket: true, peer: peer)
        defer { fixture.remove() }
        let outsideRun = try Self.lockPlace(2, in: fixture)
        defer { Libc.close(outsideRun) }
        let socket = try ApplicationPaths(baseDirectory: fixture.root).socketURL.path

        let first = try Self.connect(socket)
        try Self.writeLine(Self.takeLine("take-1"), to: first)
        let firstAnswer = try ProtocolCodec.decodeResponse(Data(try Self.readLine(from: first).utf8))
        let second = try Self.connect(socket)
        defer { Libc.close(second) }
        try Self.writeLine(Self.takeLine("take-2"), to: second)
        let secondAnswer = try ProtocolCodec.decodeResponse(Data(try Self.readLine(from: second).utf8))
        Libc.close(first)
        let event = try ProtocolCodec.decodeEvent(Data(try Self.readLine(from: second).utf8))

        XCTAssertEqual(firstAnswer.requestID, "take-1")
        XCTAssertEqual(firstAnswer.payload?["outcome"], .string("granted"))
        XCTAssertEqual(firstAnswer.payload?["place"], .number(1))
        XCTAssertEqual(secondAnswer.payload?["outcome"], .string("queued"))
        XCTAssertEqual(secondAnswer.payload?["position"], .number(1))
        guard case let .array(holders)? = secondAnswer.payload?["holders"] else {
            return XCTFail("no holders in \(String(describing: secondAnswer.payload))")
        }
        XCTAssertEqual(holders.count, 2, "the first wrapper's place and the one outside the desk")
        XCTAssertEqual(event.type, "load_place")
        XCTAssertEqual(event.payload["outcome"], .string("granted"))
        XCTAssertEqual(event.payload["place"], .number(1))
        XCTAssertEqual(event.payload["token"], secondAnswer.payload?["token"])

        let third = try Self.connect(socket)
        try Self.writeLine(Self.takeLine("take-3"), to: third)
        let thirdAnswer = try ProtocolCodec.decodeResponse(Data(try Self.readLine(from: third).utf8))
        XCTAssertEqual(thirdAnswer.payload?["outcome"], .string("queued"))
        Libc.close(third)
        let left = await DaemonFixture.poll {
            await running.daemon.loadDeskWiring.desk?.state().waiting.isEmpty == true
        }
        XCTAssertTrue(left, "a waiter whose connection ended still stands in the queue")
        await running.runtime.shutdown()
    }

    /// The owner's edit of the settings file, on the wire (task 558): the run
    /// that waits is given its place in the next cycle, and one put back to
    /// fewer waits again.
    func testAnEditOfTheSettingsFileLetsAWaitingRunGo() async throws {
        #if os(macOS)
        let peer: ProcessSnapshot? = nil
        #else
        let peer: ProcessSnapshot? = Self.wrapper
        #endif
        let (fixture, running) = try await start(socket: true, peer: peer)
        defer { fixture.remove() }
        // The one more place is there on a machine of any number of cores.
        let cores = SettingHost.current.cores
        try XCTSkipIf(cores < 3, "three runs at once need three cores")
        let taken = try [1, 2].map { try Self.lockPlace($0, in: fixture) }
        defer { taken.forEach { Libc.close($0) } }
        let client = try Self.connect(try ApplicationPaths(baseDirectory: fixture.root).socketURL.path)
        defer { Libc.close(client) }
        try Self.writeLine(Self.takeLine("take"), to: client)
        let answer = try ProtocolCodec.decodeResponse(Data(try Self.readLine(from: client).utf8))
        XCTAssertEqual(answer.payload?["outcome"], .string("queued"))

        try Data("runs.at_once = 3\n".utf8).write(to: fixture.root.appendingPathComponent(SettingsFile.name))
        // A file this fresh by the case's clock may wait for a second look.
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let event = try ProtocolCodec.decodeEvent(Data(try Self.readLine(from: client).utf8))
        XCTAssertEqual(event.payload["outcome"], .string("granted"))
        XCTAssertEqual(event.payload["place"], .number(3))
        XCTAssertEqual(event.payload["places"], .number(3))
        let shown = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(shown?.places, 3)
        await running.runtime.shutdown()

        // The next helper begins with the number the file says.
        let next = try await fixture.start()
        let again = await next.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(again?.places, 3)
        await next.runtime.shutdown()
    }

    /// An event the desk told the stream before the socket wrote the answer
    /// goes after the answer: the wrapper reads its first answer first.
    func testAnEventBornBeforeTheAnswerIsWrittenComesAfterIt() async throws {
        let root = URL(fileURLWithPath: testTemporaryRoot).appendingPathComponent("ld-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try ApplicationPaths(baseDirectory: root)
        let handler = EarlyEventHandler()
        let server = UnixSocketServer(socketURL: paths.socketURL, router: RequestRouter(runtimeHandler: handler))
        try await server.start()
        let client = try Self.connect(paths.socketURL.path)
        defer { Libc.close(client) }

        try Self.writeLine(Self.takeLine("take-1"), to: client)
        let first = try Self.readLine(from: client)
        let second = try Self.readLine(from: client)

        let answer = try ProtocolCodec.decodeResponse(Data(first.utf8))
        XCTAssertEqual(answer.requestID, "take-1")
        XCTAssertEqual(answer.payload?["outcome"], .string("queued"))
        let event = try ProtocolCodec.decodeEvent(Data(second.utf8))
        XCTAssertEqual(event.payload["outcome"], .string("stop"))
        try await server.stop()
    }

    // MARK: - The owner's stop

    /// The wrapper's run: the stop's line is in the wrapper's socket before
    /// the first signal, every process of its command's tree is signalled
    /// and the wrapper itself is not; the second stop is KILL.
    func testTheStopIsWrittenBeforeTheSignalsAndSparesTheWrapper() async throws {
        let (fixture, running) = try await start(socket: true, peer: Self.wrapper)
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let client = try Self.connect(try ApplicationPaths(baseDirectory: fixture.root).socketURL.path)
        defer { Libc.close(client) }
        let token = try Self.takeAndLock(on: client, first: true)
        let seen = Seen()
        fixture.stopSignals.whenSent { _ in seen.note(Self.peek(client)) }

        let term = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))
        let termEvent = try ProtocolCodec.decodeEvent(Data(try Self.readLine(from: client).utf8))
        let termSignals = fixture.stopSignals.attempts()
        let kill = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))
        let killEvent = try ProtocolCodec.decodeEvent(Data(try Self.readLine(from: client).utf8))
        let killSignals = Array(fixture.stopSignals.attempts().dropFirst(termSignals.count))

        XCTAssertEqual(term.payload, ["kill": .bool(false), "told": .bool(true), "signalled": .number(2)])
        XCTAssertEqual(termEvent.payload, ["outcome": .string("stop"), "by": .string("owner"), "kill": .bool(false)])
        XCTAssertEqual(termSignals.map(\.target), [.process(Self.step.identity), .process(Self.command.identity)])
        XCTAssertEqual(termSignals.map(\.signal), [.terminate, .terminate])
        // At the first signal of each stop its line waits unread in the socket.
        let atFirstSignals = [seen.at(0), seen.at(termSignals.count)]
        XCTAssertEqual(atFirstSignals.map { $0?.contains(#""outcome":"stop""#) }, [true, true], "\(atFirstSignals)")
        XCTAssertEqual(kill.payload["kill"], .bool(true))
        XCTAssertEqual(killEvent.payload["kill"], .bool(true))
        XCTAssertEqual(killSignals.map(\.signal), [.kill, .kill])
        XCTAssertEqual(killSignals.map(\.target), termSignals.map(\.target))
        await running.runtime.shutdown()
    }

    /// A holder's run: the owner's script and its steps are signalled, the
    /// holder keeping the place is not.
    func testAHoldersStopReachesItsScriptAndStepsButNotTheHolder() async throws {
        let (fixture, running) = try await start(socket: true, peer: Self.holder)
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let client = try Self.connect(try ApplicationPaths(baseDirectory: fixture.root).socketURL.path)
        defer { Libc.close(client) }
        let token = try Self.takeAndLock(on: client, first: true, owner: Self.script.identity.pid)

        _ = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))

        XCTAssertEqual(
            fixture.stopSignals.attempts().map(\.target),
            [.process(Self.scriptStep.identity), .process(Self.script.identity)])
        await running.runtime.shutdown()
    }

    /// A request answered only after its connection ended stands nowhere:
    /// one that begins after the end is refused, and one the end came in the
    /// middle of is not kept.
    func testARequestOutlivingItsConnectionLeavesNothingAtTheDesk() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let wrapper = caller(Self.wrapper, running)
        await running.daemon.connectionClosed(try XCTUnwrap(wrapper.connection))

        let late = await Self.failureCode { try await running.daemon.handle(Self.place(), context: wrapper) }
        let wiring = LoadDeskWiring()
        wiring.opened(9)
        let began = wiring.begin(9, peer: nil)
        XCTAssertTrue(wiring.closed(9))
        let kept = wiring.keep(9, events: AsyncStream { $0.finish() })

        XCTAssertEqual(late, "no_connection")
        let state = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(state?.holders, [])
        XCTAssertEqual(state?.waiting, [])
        XCTAssertTrue(began)
        XCTAssertFalse(kept)
        XCTAssertNil(wiring.takeEvents(9))
        await running.runtime.shutdown()
    }

    /// A wrapper whose line is never written (here no socket writes it) is
    /// signalled all the same, once the stop has waited for the line.
    func testAStopWhoseLineIsNeverWrittenSignalsAfterItsWait() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let wrapper = caller(Self.wrapper, running)
        let granted = try await running.daemon.handle(Self.place(), context: wrapper)
        let token = try XCTUnwrap(Self.string(granted.payload["token"]))
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: wrapper)

        let began = ContinuousClock.now
        let stopped = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))

        XCTAssertGreaterThanOrEqual(ContinuousClock.now - began, LiveHelperDaemon.loadStopTold)
        XCTAssertEqual(stopped.payload, ["kill": .bool(false), "told": .bool(false), "signalled": .number(2)])
        await running.runtime.shutdown()
    }

    /// The wait the stop makes before its signals: it ends when the stop's
    /// line is written, not on another event, and gives up on a line never
    /// written and on a connection that ends.
    func testAStopWaitsForItsOwnLineToBeWritten() async throws {
        let wiring = LoadDeskWiring()
        wiring.opened(1)
        let done = Seen()
        let number = wiring.toldStop(1)
        let waiting = Task {
            let told = await wiring.waitForStop(1, number: number, timeout: .seconds(60))
            done.note("\(told)")
            return told
        }
        try await Task.sleep(for: .milliseconds(50))
        wiring.written(1, .granted(LoadGranted(
            token: "t", place: 1, places: 2, share: LoadShare(cpus: 1, memoryMB: 1))))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(done.at(0), "the stop went on before its line was written")
        wiring.written(1, .stop(kill: false))
        let told = await waiting.value
        let late = await wiring.waitForStop(1, number: wiring.toldStop(1), timeout: .milliseconds(20))
        let gone = Task { await wiring.waitForStop(1, number: wiring.toldStop(1), timeout: .seconds(60)) }
        try await Task.sleep(for: .milliseconds(50))
        _ = wiring.closed(1)
        let afterClose = await gone.value

        XCTAssertTrue(told)
        XCTAssertFalse(late)
        XCTAssertFalse(afterClose)
    }

    // MARK: - Routine runs and the idle class (task 152)

    /// A request from inside a periodic command's tree is the helper's own
    /// run, watched or not: named by its task, its class `idle` for a run
    /// while the owner is away and `default` for one the owner started,
    /// whatever its wrapper asked.
    func testARoutineCommandsRequestIsTakenAsItsTaskWatchedOrNot() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false)), context: .inProcess)
        let asked = Asked()
        func wire(by: RoutineTrigger) {
            running.daemon.loadDeskWiring.set(routine: RoutineOnLoadDesk(
                runs: { true },
                owning: { chain in
                    asked.note(chain)
                    return chain.contains(Self.agent.identity)
                        ? RoutineRunOwner(
                            project: "/p", routineKey: .of("models"), title: "Models", run: "152-3", by: by, whenAway: true)
                        : nil
                },
                interrupt: { _ in true }))
        }
        var request = LoadPlaceRequest(label: "check", command: ["scripts/check.sh"], cwd: "/private/project")

        wire(by: .schedule)
        let away = try await running.daemon.handle(.takeLoadPlace(request), context: caller(Self.wrapper, running))
        wire(by: .owner)
        request.loadClass = .idle
        let owners = try await running.daemon.handle(.takeLoadPlace(request), context: caller(Self.wrapper, running))
        let stranger = try await running.daemon.handle(.takeLoadPlace(request), context: caller(Self.stranger, running))

        XCTAssertEqual(away.payload["outcome"], .string("granted"))
        XCTAssertEqual(owners.payload["outcome"], .string("granted"))
        XCTAssertEqual(stranger.payload, ["outcome": .string("outside"), "reason": .string("monitoring_off")])
        XCTAssertEqual(asked.chains.first, [Self.wrapper.identity, Self.agent.identity])
        let state = await running.daemon.loadDeskWiring.desk?.state()
        let holders = try XCTUnwrap(state).holders
        XCTAssertEqual(holders.map(\.sessionName), ["@models Models", "@models Models"])
        XCTAssertEqual(holders.map(\.class), [.idle, nil])
        XCTAssertEqual(holders.map(\.routine?.run), ["152-3", "152-3"])
        XCTAssertEqual(holders.map(\.session), [nil, nil])
        // An agent reads the class and the task; the snapshot the same.
        let read = try await describeLoad(caller(Self.wrapper, running), running)
        let rows = Self.objects(read.payload["holders"])
        XCTAssertEqual(rows.map { $0["class"] }, [.string("idle"), nil])
        XCTAssertEqual(rows.first?["routine"], .object(["key": .string("models"), "title": .string("Models")]))
        let shown = await DaemonFixture.poll { await running.daemon.shared.snapshot()?.loadDesk?.holders.count == 2 }
        XCTAssertTrue(shown)
        let published = await running.daemon.shared.snapshot()
        let payload = try ProtocolCodec.encodeDomain(try XCTUnwrap(published))
        guard case let .object(desk)? = payload["load_desk"] else { return XCTFail("no load_desk") }
        let drawn = Self.objects(desk["holders"])
        XCTAssertEqual(drawn.first?["class"], .string("idle"))
        XCTAssertEqual(drawn.first?["routine"], .object([
            "project": .string("/p"), "key": .string("models"), "title": .string("Models"), "run": .string("152-3"),
            "away": .bool(true),
        ]))
        // The owner's run of the same task stops not as he comes back: the
        // window is told (review of task 152, round 2).
        guard case let .object(owners)? = drawn.last?["routine"] else { return XCTFail("no routine") }
        XCTAssertEqual(owners["away"], .bool(false))
        XCTAssertEqual(try Snapshot(payload: payload), published)
        await running.runtime.shutdown()
    }

    /// A run of the idle class giving its place up: a periodic one is left to
    /// its desk, which interrupts it; any other has its tree signalled as
    /// the owner's stop does it.
    func testARunGivingItsPlaceUpIsInterruptedOrSignalled() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let interrupted = Asked()
        running.daemon.loadDeskWiring.set(routine: RoutineOnLoadDesk(
            runs: { true }, owning: { _ in nil },
            interrupt: { key in
                interrupted.note([ProcessIdentity(pid: 0, startTime: 0, uid: 0)])
                return key == RunKey(project: "/p", run: "152-3")
            }))
        let run = LoadRoutine(project: "/p", key: .of("models"), title: "Models", run: "152-3")

        await running.daemon.giveUpPlace(LoadStopping(
            stop: .term, connection: LoadConnection(77), root: Self.wrapper.identity, by: .yield, routine: run))
        let afterRoutine = fixture.stopSignals.attempts()
        await running.daemon.giveUpPlace(LoadStopping(
            stop: .term, connection: LoadConnection(78), root: Self.wrapper.identity, by: .yield))

        XCTAssertEqual(interrupted.chains.count, 1)
        XCTAssertEqual(afterRoutine.count, 0)
        XCTAssertEqual(
            fixture.stopSignals.attempts().map(\.target),
            [.process(Self.step.identity), .process(Self.command.identity), .process(Self.wrapper.identity)])
        XCTAssertEqual(fixture.stopSignals.attempts().map(\.signal), [.terminate, .terminate, .terminate])
        await running.runtime.shutdown()
    }

    /// The desk's yield end to end in the daemon: two idle runs hold both
    /// places, a run of the default class waits, the later idle run's tree
    /// is sent TERM, and once the desk's patience is over on its clock and
    /// its poll looks again, KILL. No process lives: the signals are the
    /// fixture's, the clock the fixture's, and the poll is called.
    func testAnIdleRunGivingItsPlaceUpIsTermedThenKilledPastThePatience() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        var idle = LoadPlaceRequest(label: "night", command: ["scripts/models_full.sh"], cwd: "/private/project")
        idle.loadClass = .idle
        for process in [Self.wrapper, Self.script] {
            let context = caller(process, running)
            let granted = try await running.daemon.handle(.takeLoadPlace(idle), context: context)
            let token = try XCTUnwrap(Self.string(granted.payload["token"]), "\(granted.payload)")
            _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: context)
            fixture.clock.advance(by: 1)
        }

        let waits = try await running.daemon.handle(Self.place(), context: caller(Self.agent, running))
        XCTAssertEqual(waits.payload["outcome"], .string("queued"))
        // The line is never written here: the stop waits for it, then signals.
        let termed = await DaemonFixture.poll(timeout: 10) {
            fixture.stopSignals.attempts().contains { $0.signal == .terminate }
        }
        XCTAssertTrue(termed, "no TERM for the idle run")
        let terms = fixture.stopSignals.attempts().filter { $0.signal == .terminate }.map(\.target)
        XCTAssertFalse(terms.contains(.process(Self.wrapper.identity)), "the earlier idle run was stopped")
        XCTAssertFalse(fixture.stopSignals.attempts().contains { $0.signal == .kill })

        fixture.clock.advance(by: LoadBook.yieldPatience + 1)
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        await desk.poll()
        let killed = await DaemonFixture.poll(timeout: 10) {
            fixture.stopSignals.attempts().contains { $0.signal == .kill }
        }
        XCTAssertTrue(killed, "no KILL past the patience")
        let kills = fixture.stopSignals.attempts().filter { $0.signal == .kill }.map(\.target)
        XCTAssertEqual(Set(kills), Set(terms))
        await running.runtime.shutdown()
    }

    // MARK: - A run stands (task 152)

    func testThePausesFieldsAreRead() throws {
        let base: [String: JSONValue] = ["label": .string("l"), "command": .array([]), "cwd": .string("/")]
        func read(_ more: [String: JSONValue]) throws -> LoadPlaceRequest {
            let request = try HelperRouteRequest.decode(
                kind: .takeLoadPlace, payload: base.merging(more) { $1 })
            guard case let .takeLoadPlace(place) = request else { throw POSIXError(.EINVAL) }
            return place
        }
        XCTAssertFalse(try read([:]).pauses)
        func parked(_ by: String) -> [String: JSONValue] {
            ["pauses": .bool(true), "parked": .object([
                "token": .string("t"), "by": .string(by), "since": .string("2026-12-13T10:00:00Z"),
            ])]
        }
        let place = try read(parked("owner"))
        XCTAssertTrue(place.pauses)
        XCTAssertEqual(place.parked?.by, .owner)
        XCTAssertEqual(place.parked?.since, ProtocolCodec.moment(from: "2026-12-13T10:00:00Z"))
        XCTAssertEqual(try read(parked("a later word")).parked?.by, .yield)
        XCTAssertThrowsError(try read(parked("owner").merging([
            "holding": .object(["place": .number(1), "token": .string("t")]),
        ]) { $1 }), "it stands or it holds")
        XCTAssertTrue(HelperRouteKind.pauseLoadRun.leavesTheLine)
        XCTAssertFalse(HelperRouteKind.loadPlacePaused.leavesTheLine)
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .pauseLoadRun, payload: ["token": .string("t")]))
    }

    /// A run of the idle class whose wrapper lets its lock go, holding its
    /// place; the token and the wrapper's connection.
    private func night(
        _ running: RunningDaemon, pauses: Bool = true, loadClass: LoadClass = .idle
    ) async throws -> (String, RequestContext) {
        _ = try await Self.makeTheSessionOwn(running.daemon)
        var place = LoadPlaceRequest(label: "night", command: ["models"], cwd: "/private/project")
        place.loadClass = loadClass
        place.pauses = pauses
        let wrapper = caller(Self.wrapper, running)
        let given = try await running.daemon.handle(.takeLoadPlace(place), context: wrapper)
        let token = try XCTUnwrap(Self.string(given.payload["token"]), "\(given.payload)")
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: wrapper)
        return (token, wrapper)
    }

    private func pause(_ token: String, _ paused: Bool, _ running: RunningDaemon) async throws -> HelperRouteResponse {
        try await running.daemon.handle(
            .pauseLoadRun(token: token, paused: paused), context: caller(Self.window, running))
    }

    /// The owner's button there and back: the command's tree stands before
    /// the answer, the wrapper itself never does, and the tree goes on once
    /// the lock is taken again, not at the press.
    func testTheOwnersPauseStandsTheTreeAndWakesItWithItsPlace() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (token, wrapper) = try await night(running)
        let hands = fixture.runHands

        let paused = try await pause(token, true, running)
        XCTAssertEqual(paused.payload, ["paused": .bool(true)])
        XCTAssertEqual(hands.standing, [Self.command.identity, Self.step.identity])
        let counted = try await running.daemon.handle(.loadPlacePaused(token: token), context: wrapper)
        XCTAssertEqual(counted.payload, ["counted": .bool(true)])
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        var shown = await desk.state()
        XCTAssertEqual(shown.holders, [])
        XCTAssertEqual(shown.standing.map(\.by), [[.owner]])
        XCTAssertEqual(shown.standing.first?.memoryMB, 0)
        let read = try await describeLoad(wrapper, running)
        let rows = Self.objects(read.payload["standing"])
        XCTAssertEqual(rows.map { $0["by"] }, [.array([.string("owner")])])
        XCTAssertEqual(rows.first?["yours"], .bool(true))
        XCTAssertNil(rows.first?["token"], "the owner's key")

        _ = try await pause(token, false, running)
        shown = await desk.state()
        XCTAssertEqual(shown.holders.map(\.token), [token])
        XCTAssertEqual(hands.sent(SIGCONT), [], "woken without its lock")
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: wrapper)
        let woken = await DaemonFixture.poll { hands.standing.isEmpty }
        XCTAssertTrue(woken)
        XCTAssertEqual(hands.sent(SIGCONT), [Self.step.identity, Self.command.identity], "the leaves first")
        XCTAssertFalse(hands.sent.contains { $0.process == Self.wrapper.identity })
        await running.runtime.shutdown()
    }

    func testAPauseIsTheOwnersAndOnlyOfARunThatCanStand() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (token, wrapper) = try await night(running, loadClass: .default)

        let agents = await Self.failureCode {
            try await running.daemon.handle(.pauseLoadRun(token: token, paused: true), context: wrapper)
        }
        let usual = await Self.failureCode { try await pause(token, true, running) }
        let nobody = await Self.failureCode { try await pause("nobody", true, running) }

        XCTAssertEqual([agents, usual, nobody], ["owner_only", "cannot_pause", "unknown_load_run"])
        XCTAssertEqual(fixture.runHands.sent, [])
        await running.runtime.shutdown()
    }

    /// A process of the tree that cannot be stopped: all go on, and the
    /// press says no.
    func testAPauseThatCannotBeIsRefusedAndTheRunGoesOn() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (token, _) = try await night(running)
        fixture.runHands.refuse(Self.step.identity)

        let refused = await Self.failureCode { try await pause(token, true, running) }

        XCTAssertEqual(refused, "cannot_pause")
        XCTAssertEqual(fixture.runHands.standing, [])
        let shown = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(shown?.holders.map(\.token), [token])
        XCTAssertEqual(shown?.standing, [])
        await running.runtime.shutdown()
    }

    /// The stop of a standing run: TERM, then CONT for it to be heard, and
    /// KILL past the grace though the wrapper has long gone.
    func testAStandingRunToldToStopGoesOnToHearItAndIsKilledPastTheGrace() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (token, wrapper) = try await night(running)
        _ = try await pause(token, true, running)
        _ = try await running.daemon.handle(.loadPlacePaused(token: token), context: wrapper)
        let hands = fixture.runHands

        let stopped = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))
        XCTAssertEqual(stopped.payload["signalled"], .number(2))
        XCTAssertEqual(hands.sent(SIGTERM), [Self.step.identity, Self.command.identity])
        let woken = await DaemonFixture.poll { hands.standing.isEmpty }
        XCTAssertTrue(woken)
        // It cleans up for longer than a cycle: nothing stops it again.
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(hands.standing, [])

        await running.daemon.connectionClosed(try XCTUnwrap(wrapper.connection))
        hands.passGrace()
        XCTAssertEqual(hands.sent(SIGKILL), [Self.step.identity, Self.command.identity])
        await running.runtime.shutdown()
    }

    /// A periodic run's whole command is the agent's here, its request the
    /// wrapper's below it. Its desk's double holds one run.
    private final class RoutineDouble: @unchecked Sendable {
        static let key = RunKey(project: "/p", run: "152-3")
        private let lock = NSLock()
        private var word = LoadRunWord(idle: true)
        private var quiet = false
        private var can = true
        private var stops = 0
        private var steps = 0

        var stopped: Int { lock.withLock { stops } }
        var stoppedSteps: Int { lock.withLock { steps } }
        func say(_ reasons: Set<LoadPauseBy>, lowered: Bool = false) {
            lock.withLock {
                word.reasons = reasons
                quiet = lowered
            }
        }

        var wired: RoutineOnLoadDesk {
            RoutineOnLoadDesk(
                runs: { true },
                owning: { [self] chain in
                    guard chain.contains(LoadDeskRouteTests.agent.identity) else { return nil }
                    return RoutineRunOwner(
                        project: "/p", routineKey: .of("models"), title: "Models", run: "152-3", by: .schedule, whenAway: true,
                        word: lock.withLock { word })
                },
                interrupt: { _ in false },
                pause: { [self] key, paused in
                    guard key == Self.key else { return false }
                    say(paused ? [.owner] : [])
                    return true
                },
                canPause: { [self] _ in lock.withLock { can } },
                answer: { [self] key, answer in
                    guard key == Self.key else { return false }
                    say(answer == .pause ? [.ownerBack] : [], lowered: answer == .lower)
                    return true
                },
                stop: { [self] _ in
                    lock.withLock { stops += 1 }
                    say([])
                    return true
                },
                stoppedStep: { [self] key in
                    guard key == Self.key else { return }
                    lock.withLock { steps += 1 }
                },
                words: { [self] in [Self.key: lock.withLock { word }] },
                standing: { [self] in
                    lock.withLock {
                        word.reasons.isEmpty ? [] : [.init(want: .run(Self.key), root: LoadDeskRouteTests.agent.identity)]
                    }
                },
                lowered: { [self] in lock.withLock { quiet ? [LoadDeskRouteTests.agent.identity] : [] } },
                settled: { [self] outcome in
                    guard !outcome.refused.isEmpty else { return }
                    lock.withLock { can = false }
                    say([])
                })
        }
    }

    private func routineNight(_ running: RunningDaemon) async throws -> (RoutineDouble, String, RequestContext) {
        let routine = RoutineDouble()
        running.daemon.loadDeskWiring.set(routine: routine.wired)
        let (token, wrapper) = try await night(running)
        return (routine, token, wrapper)
    }

    /// The whole command of a periodic run stands but the wrapper, which is
    /// to let the lock go; it goes on by parts, the command's shell at once
    /// and the request's tree with its place.
    func testARoutineRunStandsWholeAndGoesOnByParts() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (_, token, wrapper) = try await routineNight(running)
        let hands = fixture.runHands

        _ = try await pause(token, true, running)
        XCTAssertTrue(hands.standing.isSuperset(of: [Self.agent.identity, Self.command.identity, Self.step.identity]))
        XCTAssertFalse(hands.standing.contains(Self.wrapper.identity))
        _ = try await running.daemon.handle(.loadPlacePaused(token: token), context: wrapper)

        _ = try await pause(token, false, running)
        XCTAssertEqual(hands.standing, [Self.command.identity, Self.step.identity])
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: wrapper)
        let woken = await DaemonFixture.poll { hands.standing.isEmpty }
        XCTAssertTrue(woken)
        await running.runtime.shutdown()
    }

    /// Its desk's own reason reaches the request in the next cycle, and so
    /// does the lower priority.
    func testARoutineRunsDeskIsHeardInTheCycle() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (routine, token, _) = try await routineNight(running)
        let hands = fixture.runHands

        routine.say([], lowered: true)
        await running.daemon.runSamplingCycle()
        XCTAssertTrue(hands.lowered.isSuperset(of: [Self.agent.identity, Self.command.identity, Self.step.identity]))
        routine.say([.hot])
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(hands.lowered, [])
        XCTAssertTrue(hands.standing.isSuperset(of: [Self.agent.identity, Self.command.identity, Self.step.identity]))
        XCTAssertFalse(hands.standing.contains(Self.wrapper.identity))
        let shown = await running.daemon.loadDeskWiring.desk?.state()
        XCTAssertEqual(shown?.holders.map(\.token), [token])
        XCTAssertEqual(shown?.holders.map(\.pausing), [true])
        await running.runtime.shutdown()
    }

    func testARoutineRunThatCannotStandRefusesThePress() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (_, token, _) = try await routineNight(running)
        fixture.runHands.refuse(Self.step.identity)

        let refused = await Self.failureCode { try await pause(token, true, running) }

        XCTAssertEqual(refused, "cannot_pause")
        let woken = await DaemonFixture.poll { fixture.runHands.standing.isEmpty }
        XCTAssertTrue(woken)
        await running.runtime.shutdown()
    }

    /// The task's own presses, from the owner's window alone.
    func testATasksRunIsPausedAndAnsweredByTheOwnersWindow() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (_, _, wrapper) = try await routineNight(running)
        let window = caller(Self.window, running)
        func press(_ paused: Bool, run: String = "152-3", as context: RequestContext) async throws {
            _ = try await running.daemon.handle(
                .routinePauseRun(project: "/p", routine: .of("models"), run: run, paused: paused), context: context)
        }
        func answer(_ answer: AwayReturn, run: String = "152-3", as context: RequestContext) async throws {
            _ = try await running.daemon.handle(
                .routineReturnAnswer(project: "/p", routine: .of("models"), run: run, answer: answer), context: context)
        }

        try await press(true, as: window)
        XCTAssertTrue(fixture.runHands.standing.contains(Self.agent.identity))
        try await press(false, as: window)
        XCTAssertFalse(fixture.runHands.standing.contains(Self.agent.identity))
        try await answer(.lower, as: window)
        XCTAssertTrue(fixture.runHands.lowered.contains(Self.agent.identity))
        let refused = [
            await Self.failureCode { try await press(true, as: wrapper); return HelperRouteResponse(type: "", payload: [:]) },
            await Self.failureCode { try await answer(.pause, as: wrapper); return HelperRouteResponse(type: "", payload: [:]) },
            await Self.failureCode { try await press(true, run: "152-2", as: window); return HelperRouteResponse(type: "", payload: [:]) },
            await Self.failureCode { try await answer(.pause, run: "152-2", as: window); return HelperRouteResponse(type: "", payload: [:]) },
        ]
        XCTAssertEqual(refused, ["owner_only", "owner_only", "cannot_pause", "unknown_load_run"])
        await running.runtime.shutdown()
    }

    func testARoutineRunsPressesAreDecodedWhole() throws {
        let payload: [String: JSONValue] = [
            "project": .string("/p"), "number": .number(152), "run": .string("152-3"), "answer": .string("ask"),
        ]
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .routineReturnAnswer, payload: payload), "no answer")
        var other = payload
        other["answer"] = .string("pause")
        other["run"] = .string("151-3")
        XCTAssertThrowsError(try HelperRouteRequest.decode(kind: .routineReturnAnswer, payload: other))
    }

    /// Stopped, a standing periodic run ends whole, through its desk: the
    /// shell around the request stands too.
    func testTheStopOfAStandingRoutineRunIsItsDesks() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (routine, token, wrapper) = try await routineNight(running)
        _ = try await pause(token, true, running)
        _ = try await running.daemon.handle(.loadPlacePaused(token: token), context: wrapper)

        _ = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))

        XCTAssertEqual(routine.stopped, 1)
        XCTAssertEqual(routine.stoppedSteps, 0)
        XCTAssertEqual(fixture.runHands.sent(SIGTERM), [], "the desk's own stop signals the tree")
        await running.runtime.shutdown()
    }

    /// Stopped while it goes, a periodic run's step hears TERM, and its desk
    /// is told: a failure the command ends with is the owner's stop.
    func testTheStopOfAGoingRoutineStepIsToldItsDesk() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (routine, token, _) = try await routineNight(running)

        _ = try await running.daemon.handle(.stopLoadRun(token: token), context: caller(Self.window, running))

        XCTAssertEqual(routine.stoppedSteps, 1)
        XCTAssertEqual(routine.stopped, 0, "a step's stop is no stop of the whole command")
        await running.runtime.shutdown()
    }

    /// The helper goes: what stands stays so, or it would run on without a
    /// place.
    func testAHelperGoingWakesNobody() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (token, wrapper) = try await night(running)
        _ = try await pause(token, true, running)
        _ = try await running.daemon.handle(.loadPlacePaused(token: token), context: wrapper)

        await running.runtime.shutdown()

        XCTAssertEqual(fixture.runHands.sent(SIGCONT), [])
        XCTAssertEqual(fixture.runHands.standing, [Self.command.identity, Self.step.identity])
    }

    /// The wrapper's connection ends. Alive, it may be back: its tree is
    /// left. Dead, the next cycle wakes what it left behind.
    func testATreeWhoseWrapperDiedIsWokenInTheNextCycle() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let (token, wrapper) = try await night(running)
        _ = try await pause(token, true, running)
        _ = try await running.daemon.handle(.loadPlacePaused(token: token), context: wrapper)
        let hands = fixture.runHands

        await running.daemon.connectionClosed(try XCTUnwrap(wrapper.connection))
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(hands.sent(SIGCONT), [])

        fixture.processProvider.list(Self.table.filter { $0.identity != Self.wrapper.identity })
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(hands.standing, [])
        await running.runtime.shutdown()
    }

    // MARK: - Helpers

    private func start(
        socket: Bool = false, peer: ProcessSnapshot? = nil, graceOver: Bool = true
    ) async throws -> (DaemonFixture, RunningDaemon) {
        let credentials: PeerCredentials = peer.map { peer in
            PeerCredentials(
                uid: { _ in getuid() },
                peer: { _ in PeerToken(pid: peer.identity.pid, version: 7) },
                identity: { _ in peer.identity },
                version: { _ in 7 })
        } ?? .system
        let server: LiveHelperDaemonDependencies.IPCServerFactory
        if socket {
            server = { url, router in UnixSocketServer(socketURL: url, router: router, peerCredentials: credentials) }
        } else {
            server = { _, _ in FixtureNoopIPCServer() }
        }
        let fixture = try DaemonFixture(
            clock: FixtureClock(Self.now),
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [Self.table],
            signalsRetireProcesses: false,
            makeIPCServer: server)
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        // The first cycle ran as the helper came up; its grace is over,
        // unless the case is about the grace.
        if graceOver { fixture.clock.advance(by: LoadBook.grace + 1) }
        return (fixture, running)
    }

    /// A helper that has not run its first cycle: what the runs of the one
    /// before come back to.
    private func startUncycled() async throws -> (DaemonFixture, RunningDaemon) {
        let fixture = try DaemonFixture(
            clock: FixtureClock(Self.now),
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            processes: [Self.table],
            signalsRetireProcesses: false,
            makeIPCServer: { _, _ in FixtureNoopIPCServer() })
        let running = try await fixture.start()
        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: true)), context: .inProcess)
        return (fixture, running)
    }

    private func caller(_ process: ProcessSnapshot, _ running: RunningDaemon) -> RequestContext {
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        return RequestContext(callerIdentity: process.identity, connection: nextConnection)
    }

    private static func place(
        since: Date? = nil, holding: LoadTake.Holding? = nil, inside: String? = nil, owner: Int32? = nil,
        cwd: String = "/private/project"
    ) -> HelperRouteRequest {
        .takeLoadPlace(LoadPlaceRequest(
            label: "check", command: ["scripts/check.sh"], cwd: cwd,
            since: since, holding: holding, inside: inside, owner: owner))
    }

    /// `describe_load` by its name on the wire, as the MCP server asks it.
    private func describeLoad(_ context: RequestContext, _ running: RunningDaemon) async throws -> HelperRouteResponse {
        let kind = try XCTUnwrap(HelperRouteKind(rawValue: "describe_load"), "the helper knows no describe_load")
        return try await running.daemon.handle(try HelperRouteRequest.decode(kind: kind, payload: [:]), context: context)
    }

    private static func objects(_ value: JSONValue?) -> [[String: JSONValue]] {
        guard case let .array(items)? = value else { return [] }
        return items.compactMap { if case let .object(fields) = $0 { fields } else { nil } }
    }

    private static func takeLine(_ id: String, first: Bool = false, owner: Int32? = nil) -> String {
        let since = first ? "" : #","since":"2033-05-18T03:33:20Z""#
        let owner = owner.map { #","owner":\#($0)"# } ?? ""
        return #"{"protocol_version":1,"request_id":"\#(id)","type":"take_load_place","payload":{"label":"check","command":["scripts/check.sh"],"cwd":"/private/project"\#(since)\#(owner)}}"#
    }

    /// Takes a place on `client` and locks it; the token.
    private static func takeAndLock(on client: Int32, first: Bool, owner: Int32? = nil) throws -> String {
        try writeLine(takeLine("take", first: first, owner: owner), to: client)
        let answer = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(answer.payload?["outcome"], .string("granted"), "\(String(describing: answer))")
        let token = try XCTUnwrap(string(answer.payload?["token"]))
        try writeLine(
            #"{"protocol_version":1,"request_id":"lock","type":"load_place_locked","payload":{"token":"\#(token)"}}"#,
            to: client)
        let locked = try ProtocolCodec.decodeResponse(Data(try readLine(from: client).utf8))
        XCTAssertEqual(locked.payload, ["counted": .bool(true)])
        return token
    }

    @discardableResult
    private static func makeTheSessionOwn(_ daemon: LiveHelperDaemon) async throws -> AgentSession {
        let drawn = await daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        return row
    }

    /// A run outside the desk holding the lock of place `place`: another open
    /// of the file, which the desk's own look cannot take.
    private static func lockPlace(_ place: Int, in fixture: DaemonFixture) throws -> Int32 {
        let folder = fixture.root.appendingPathComponent("check-slots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.appendingPathComponent("\(place)").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0, flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        _ = "perl check.sh\n".withCString { write(descriptor, $0, strlen($0)) }
        return descriptor
    }

    private static func string(_ value: JSONValue?) -> String? {
        if case let .string(text)? = value { return text }
        return nil
    }

    private static func failureCode(_ body: () async throws -> HelperRouteResponse) async -> String? {
        do {
            _ = try await body()
            return nil
        } catch {
            return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)"
        }
    }

    private static func process(
        pid: Int32, parent: Int32, ago: TimeInterval, path: String, basename: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-ago).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: parent, resolvedExecutablePath: path, cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: basename)
    }

    // MARK: - Socket

    private static func connect(_ path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        path.withCString { source in
            withUnsafeMutablePointer(to: &address.sun_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, source, capacity) }
            }
        }
        let length = socklen_t(MemoryLayout.offset(of: \sockaddr_un.sun_path)! + path.utf8.count + 1)
        address.sun_len = UInt8(length)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Libc.connect(descriptor, $0, length) }
        }
        guard result == 0 else {
            Libc.close(descriptor)
            throw POSIXError(.ECONNREFUSED)
        }
        keepTestSocketFromSigPipe(descriptor)
        return descriptor
    }

    private static func writeLine(_ line: String, to descriptor: Int32) throws {
        let bytes = Array("\(line)\n".utf8)
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { Libc.write(descriptor, $0.baseAddress, $0.count) }
            guard count > 0 else { throw POSIXError(.EPIPE) }
            offset += count
        }
    }

    /// One line, or a failure after ten seconds of nothing.
    private static func readLine(from descriptor: Int32) throws -> String {
        var bytes: [UInt8] = []
        while true {
            var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard Libc.poll(&ready, 1, 10_000) > 0 else { throw POSIXError(.ETIMEDOUT) }
            var byte: UInt8 = 0
            guard Libc.read(descriptor, &byte, 1) == 1 else { throw POSIXError(.ECONNRESET) }
            if byte == 0x0A { return String(decoding: bytes, as: UTF8.self) }
            bytes.append(byte)
        }
    }

    /// What waits unread in the socket, without reading it.
    private static func peek(_ descriptor: Int32) -> String {
        var buffer = [UInt8](repeating: 0, count: 4_096)
        let count = buffer.withUnsafeMutableBytes { recv(descriptor, $0.baseAddress, $0.count, MSG_PEEK | MSG_DONTWAIT) }
        return count > 0 ? String(decoding: buffer.prefix(count), as: UTF8.self) : ""
    }
}

/// What the socket held at the first signal.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String] = []

    func note(_ text: String) { lock.withLock { held.append(text) } }
    func at(_ index: Int) -> String? { lock.withLock { held.indices.contains(index) ? held[index] : nil } }
}

/// A runtime whose take tells its stream an event before its answer is
/// written: the socket must write the answer first.
private final class EarlyEventHandler: HelperRequestHandling, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [UInt64: AsyncStream<LoadEvent>] = [:]

    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse {
        let (events, continuation) = AsyncStream<LoadEvent>.makeStream()
        continuation.yield(.stop(kill: false))
        lock.withLock { pending[context.connection ?? 0] = events }
        return HelperRouteResponse(type: "load_place", payload: ["outcome": .string("queued")])
    }

    func loadEvents(connection: UInt64) -> LoadEventOutlet? {
        lock.withLock { pending.removeValue(forKey: connection) }.map { LoadEventOutlet(events: $0, written: { _ in }) }
    }
}

/// What a case's double of the periodic desk was asked.
private final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [[ProcessIdentity]] = []

    func note(_ chain: [ProcessIdentity]) { lock.withLock { seen.append(chain) } }

    var chains: [[ProcessIdentity]] { lock.withLock { seen } }
}
