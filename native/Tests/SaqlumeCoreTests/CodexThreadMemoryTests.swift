import Foundation
import XCTest
@testable import SaqlumeCore

/// A codex thread the panel showed as a row stays a grey row once codex's
/// server lets it go, as a job of Claude Code does: the owner's word of
/// 2026-10-23, 00:44, «она должна остаться серым выгруженным рядом как у
/// Claude».
final class CodexThreadMemoryTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let thread = "01a164ad-82ff-7c60-b8ab-944bee4e580a"
    private static let other = "01a16502-0000-7000-8000-000000000000"
    private static let facts = CodexThreadTable.Facts(
        cwd: "/Users/owner/development/my/saqlume",
        archived: false,
        updatedAt: Date(timeIntervalSince1970: 1_999_999_000)
    )

    /// Gone from the rows for one cycle is a window late to be told apart;
    /// gone for two is a thread the server let go. Asked three times, so a
    /// row that stands only once would show.
    func testAThreadNoRowCarriesTwoCyclesRunningIsUnloaded() {
        var memory = CodexThreadMemory()
        let table = { (_: [String]) in [Self.thread: Self.facts] }

        let shown = memory.cycle(carried: [Self.thread], conversations: [Self.thread], now: Self.now, facts: table)
        XCTAssertEqual(shown.unloaded, [])
        XCTAssertTrue(shown.changed, "a thread the panel shows is remembered")

        let once = memory.cycle(carried: [], conversations: [], now: Self.now, facts: table)
        XCTAssertEqual(once.unloaded, [])

        let twice = memory.cycle(carried: [], conversations: [], now: Self.now, facts: table)
        XCTAssertEqual(twice.unloaded, [.init(id: Self.thread, facts: Self.facts)])
        XCTAssertFalse(twice.changed)

        let again = memory.cycle(carried: [], conversations: [], now: Self.now, facts: table)
        XCTAssertEqual(again.unloaded, [.init(id: Self.thread, facts: Self.facts)])

        let back = memory.cycle(carried: [Self.thread], conversations: [Self.thread], now: Self.now, facts: table)
        XCTAssertEqual(back.unloaded, [], "a row carries it again")
    }

    /// A conversation a live row carries is that row's, whoever carries it:
    /// `codex resume` in a window shows the same thread.
    func testAThreadALiveRowCarriesIsNoGreyRow() {
        var memory = CodexThreadMemory(threads: [.init(id: Self.thread, seenAt: Self.now)])
        let table = { (_: [String]) in [Self.thread: Self.facts] }

        for _ in 0..<3 {
            XCTAssertEqual(
                memory.cycle(carried: [], conversations: [Self.thread], now: Self.now, facts: table).unloaded,
                []
            )
        }
    }

    /// A thread the helper never saw as a row is nobody's grey row: codex's
    /// table holds two thousand.
    func testOnlyAThreadSeenAsARowIsRemembered() {
        var memory = CodexThreadMemory()
        var asked: [[String]] = []
        for _ in 0..<3 {
            let answer = memory.cycle(carried: [], conversations: [Self.other], now: Self.now) {
                asked.append($0)
                return [Self.other: Self.facts]
            }
            XCTAssertEqual(answer.unloaded, [])
        }
        XCTAssertEqual(memory.threads, [])
        XCTAssertEqual(asked, [], "nothing remembered, nothing read")
    }

    /// `codex delete` — the bin on the row — leaves no row in the table, and
    /// `codex archive` takes the thread out of codex's own list: either way
    /// the panel forgets it.
    func testADeletedOrArchivedThreadIsForgotten() {
        var memory = CodexThreadMemory(threads: [
            .init(id: Self.thread, seenAt: Self.now),
            .init(id: Self.other, seenAt: Self.now),
        ])
        let archived = CodexThreadTable.Facts(cwd: "/tmp", archived: true, updatedAt: nil)
        let table = { (_: [String]) in [Self.other: archived] }

        _ = memory.cycle(carried: [], conversations: [], now: Self.now, facts: table)
        let answer = memory.cycle(carried: [], conversations: [], now: Self.now, facts: table)

        XCTAssertEqual(answer.unloaded, [])
        XCTAssertTrue(answer.changed)
        XCTAssertEqual(memory.threads, [])
    }

    /// codex writing its table is a reason to say nothing new, not to forget:
    /// the last answer stands.
    func testATableThatCannotBeReadKeepsTheLastAnswer() {
        var memory = CodexThreadMemory(threads: [.init(id: Self.thread, seenAt: Self.now)])
        _ = memory.cycle(carried: [], conversations: [], now: Self.now) { _ in [Self.thread: Self.facts] }
        let read = memory.cycle(carried: [], conversations: [], now: Self.now) { _ in [Self.thread: Self.facts] }
        XCTAssertEqual(read.unloaded, [.init(id: Self.thread, facts: Self.facts)])

        let busy = memory.cycle(carried: [], conversations: [], now: Self.now) { _ in nil }

        XCTAssertEqual(busy.unloaded, [.init(id: Self.thread, facts: Self.facts)])
        XCTAssertFalse(busy.changed)
        XCTAssertEqual(memory.threads.map(\.id), [Self.thread])
    }

    /// A thread carried every cycle is written once a day, not every five
    /// seconds.
    func testACarriedThreadIsTouchedOnceADay() {
        var memory = CodexThreadMemory(threads: [.init(id: Self.thread, seenAt: Self.now)])
        let table = { (_: [String]) in [Self.thread: Self.facts] }

        XCTAssertFalse(memory.cycle(
            carried: [Self.thread], conversations: [], now: Self.now.addingTimeInterval(3_600), facts: table
        ).changed)
        XCTAssertTrue(memory.cycle(
            carried: [Self.thread], conversations: [], now: Self.now.addingTimeInterval(86_400), facts: table
        ).changed)
        XCTAssertEqual(memory.threads, [.init(id: Self.thread, seenAt: Self.now.addingTimeInterval(86_400))])
    }

    /// The list holds as many as the panel shows; the threads seen last stay.
    /// A name that is not codex's form of a thread is never kept.
    func testTheListIsCappedAndHoldsOnlyThreads() {
        let old = (0..<CodexThreadMemory.limit).map {
            CodexThreadMemory.Remembered(
                id: String(format: "00000000-0000-4000-8000-%012d", $0),
                seenAt: Self.now.addingTimeInterval(TimeInterval($0))
            )
        }
        var memory = CodexThreadMemory(threads: old)

        _ = memory.cycle(
            carried: [Self.thread, "not-a-thread"], conversations: [],
            now: Self.now.addingTimeInterval(1_000_000), facts: { _ in [:] }
        )

        XCTAssertEqual(memory.threads.count, CodexThreadMemory.limit)
        XCTAssertEqual(memory.threads.last?.id, Self.thread)
        XCTAssertFalse(memory.threads.contains { $0.id == old[0].id }, "the one seen first goes")
        XCTAssertFalse(memory.threads.contains { $0.id == "not-a-thread" })
    }

    /// The list outlives the helper: written beside the settings, read back
    /// as it was. A file this build does not read is a fresh start.
    func testTheListIsWrittenAndReadBack() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("codex-threads.json")
        let memory = CodexThreadMemory(threads: [.init(id: Self.thread, seenAt: Self.now)])

        try memory.save(to: url)

        XCTAssertEqual(CodexThreadMemory.load(from: url), memory.threads)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)

        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(CodexThreadMemory.load(from: url), [])
        XCTAssertEqual(CodexThreadMemory.load(from: directory.appendingPathComponent("missing.json")), [])
    }
}

/// The grey row of a codex thread as the helper publishes it, from the list it
/// kept before it was restarted.
final class LiveHelperDaemonCodexThreadTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let thread = "01a164ad-82ff-7c60-b8ab-944bee4e580a"
    private static var rowID: String { "thread-codex-\(getuid())-\(thread)" }
    private static let monitoring = Settings(sleepMode: .off, monitoringEnabled: true)

    private static func remember(_ threads: [String], in fixture: DaemonFixture) throws {
        try CodexThreadMemory(threads: threads.map { .init(id: $0, seenAt: now) })
            .save(to: LiveHelperDaemon.codexThreadsURL(in: fixture.root))
    }

    private static func table(in fixture: DaemonFixture, archived: Bool = false) {
        fixture.codexThreads.set([thread: CodexThreadTable.Facts(
            cwd: "/private/saqlume", archived: archived,
            updatedAt: Date(timeIntervalSince1970: 1_999_999_000)
        )])
        fixture.codexThreads.set(names: [thread: "myфф"])
    }

    func testARememberedThreadNoRowCarriesIsAGreyRowFromTheSecondCycle() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        try Self.remember([Self.thread], in: fixture)
        Self.table(in: fixture)
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let first = await running.daemon.shared.snapshot()
        XCTAssertEqual(first?.unloadedSessions, [])

        await running.daemon.runSamplingCycle()
        let second = await running.daemon.shared.snapshot()
        XCTAssertEqual(second?.unloadedSessions, [UnloadedSession(
            id: Self.rowID,
            vendor: .codex,
            jobId: nil,
            threadId: Self.thread,
            name: "myфф",
            cwd: "/private/saqlume",
            cwdBasename: "saqlume",
            jobState: nil,
            unloadedAt: Date(timeIntervalSince1970: 1_999_999_000),
            own: false
        )])
        XCTAssertEqual(second?.agents, [])
        await running.runtime.shutdown()
    }

    /// Archived in codex, the thread leaves the panel and the list on disk.
    func testAnArchivedThreadIsForgottenOnDisk() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        try Self.remember([Self.thread], in: fixture)
        Self.table(in: fixture, archived: true)
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.unloadedSessions, [])
        XCTAssertEqual(CodexThreadMemory.load(from: LiveHelperDaemon.codexThreadsURL(in: fixture.root)), [])
        await running.runtime.shutdown()
    }

    /// The window's press on the grey row marks its thread, the key the
    /// window that brings it back is known by, and the row says so at once.
    func testMarkingAGreyRowMarksItsThread() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        try Self.remember([Self.thread], in: fixture)
        Self.table(in: fixture)
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()

        _ = try await running.daemon.handle(.setSessionOwn(.session(Self.rowID), own: true), context: .inProcess)

        let kept = await running.daemon.shared.settings()
        XCTAssertEqual(kept.ownSessions.map(\.key), ["thread:\(Self.thread)"])
        let row = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(row?.own, true)

        await running.daemon.runSamplingCycle()
        let next = await running.daemon.shared.snapshot()?.unloadedSessions.first
        XCTAssertEqual(next?.own, true, "the next cycle says the same")
        await running.runtime.shutdown()
    }

    /// Reading codex's table lists `~/.codex` and opens a database: it ran on
    /// the daemon until 2026-11-18, once for 0.76 s, and every route waited
    /// behind it. What it reads still makes the grey row.
    func testASlowReadOfTheTableDoesNotHoldTheDaemon() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        try Self.remember([Self.thread], in: fixture)
        Self.table(in: fixture)
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let gate = fixture.codexThreads.holdNextRead()

        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { reading in
            DispatchQueue.global().async {
                gate.entered.wait()
                reading.resume()
            }
        }
        let daemon = running.daemon
        let answer = Task {
            _ = try await daemon.handle(.describeRules)
            return ContinuousClock.now
        }
        try await Task.sleep(for: .milliseconds(500))
        let opened = ContinuousClock.now
        gate.open.signal()
        let answered = try await answer.value
        await cycle.value

        XCTAssertLessThan(answered, opened, "the route waited for the read")
        let snapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(snapshot?.unloadedSessions.map(\.id), [Self.rowID])
        await running.runtime.shutdown()
    }

    /// The threads the rows carry are what is remembered: a thread row with no
    /// window and the thread a window shows, of codex only.
    func testTheThreadsTheRowsCarryAreRemembered() async throws {
        let fixture = try DaemonFixture(settings: Self.monitoring, processes: [[]])
        defer { fixture.remove() }
        let running = try await fixture.start()
        let shown = "01a16502-0000-7000-8000-000000000000"
        let claudeShown = "01a16503-0000-7000-8000-000000000000"
        func row(_ id: String, _ vendor: AgentVendor) -> TrackedAgentSession {
            TrackedAgentSession(
                id: id, agentSessionID: nil, vendor: vendor,
                rootIdentity: ProcessIdentity(pid: 4_100, startTime: 1, uid: getuid()),
                state: .waitingInput, stateSource: .hook, cwdBasename: "saqlume", lastSeenAt: Self.now
            )
        }
        let delta = SessionDelta(
            sessions: [row("thread-row", .codex), row("window", .codex), row("claude", .claude)],
            started: [], updated: [], ended: [],
            threads: ["thread-row": RowThread(id: Self.thread, cwd: "/private/saqlume")],
            shownThreads: ["window": shown, "claude": claudeShown]
        )

        _ = await running.daemon.unloadedCodexThreads(beside: delta)

        XCTAssertEqual(
            Set(CodexThreadMemory.load(from: LiveHelperDaemon.codexThreadsURL(in: fixture.root)).map(\.id)),
            [Self.thread, shown]
        )
        await running.runtime.shutdown()
    }
}
