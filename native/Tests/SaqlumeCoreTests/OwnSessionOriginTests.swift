import Foundation
import XCTest
@testable import SaqlumeCore

/// The owner's sessions on Linux by where they came from (task 111, design
/// §5): what the window's process is above is his, and the threads of codex
/// it started are kept in a list of their own.
final class OwnSessionOriginTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let window = "/opt/saqlume/saqlume"

    func testWhatTheWindowsProcessIsAboveIsHis() {
        let processes = [
            Self.process(10, parent: 1, path: Self.window),
            Self.process(11, parent: 10, path: "/bin/bash"),
            Self.process(12, parent: 11, path: "/usr/bin/claude"),
            Self.process(20, parent: 1, path: "/usr/bin/konsole"),
            Self.process(21, parent: 20, path: "/usr/bin/codex"),
        ]
        let roots = [(id: "mine", root: processes[2].identity), (id: "theirs", root: processes[4].identity)]

        XCTAssertEqual(
            OwnSessionOrigin.fromWindow(roots: roots, processes: processes, shape: .plain, window: Self.window),
            ["mine"])
        XCTAssertEqual(
            OwnSessionOrigin.fromWindow(roots: roots, processes: processes, shape: .plain, window: nil), [])
        XCTAssertEqual(
            OwnSessionOrigin.fromWindow(roots: roots, processes: processes, shape: .plain, window: "/other"), [])
    }

    /// Codex's shared server hangs under the window that started it and works
    /// for every window's conversations: a thread the tree shape gives to a
    /// window in another terminal is not this window's, though its bare
    /// parent climbs to it (finding 1 of the third review of the design).
    func testAThreadOfTheSharedServerGoesWithTheWindowShowingIt() {
        let processes = [
            Self.process(10, parent: 1, path: Self.window),
            Self.process(11, parent: 10, path: "/usr/bin/codex"),
            Self.process(12, parent: 11, path: "/usr/bin/codex"),
            Self.process(20, parent: 1, path: "/usr/bin/konsole"),
            Self.process(21, parent: 20, path: "/usr/bin/codex"),
        ]
        let shape = ProcessTreeShape(adoptions: [processes[2].identity: processes[4].identity])
        let roots = [(id: "thread", root: processes[2].identity)]

        XCTAssertEqual(
            OwnSessionOrigin.fromWindow(roots: roots, processes: processes, shape: shape, window: Self.window), [])
        XCTAssertEqual(
            OwnSessionOrigin.fromWindow(roots: roots, processes: processes, shape: .plain, window: Self.window),
            ["thread"], "by the bare parent it would be")
    }

    func testTheClimbStopsAtItsLimit() {
        var processes = [Self.process(10, parent: 1, path: Self.window)]
        for pid in Int32(11)...Int32(11 + SessionTracker.ancestorWalkLimit) {
            processes.append(Self.process(pid, parent: pid - 1, path: "/bin/sh"))
        }
        let deepest = processes.last!.identity
        XCTAssertEqual(
            OwnSessionOrigin.fromWindow(
                roots: [(id: "deep", root: deepest)], processes: processes, shape: .plain, window: Self.window),
            [])
    }

    /// Two hundred launches in a terminal of the window keep the newest of
    /// their threads in their own list, and the owner's list, with the job
    /// of a console the window marked once, is not touched (finding 3 of the
    /// third review of the design).
    func testLaunchesFromTheWindowNeverPushOutTheOwnersList() throws {
        let owners = [OwnSessionEntry(key: OwnSessionKey.job("0123abcd").raw, seenAt: Self.now.addingTimeInterval(-60))]
        let launches = (0..<200).map { index in
            Self.row("run\(index)", threadId: String(format: "00000000-0000-4000-8000-%012d", index))
        }

        XCTAssertNil(OwnSessionUpkeep.upkeep(owners, seen: launches, now: Self.now))
        let kept = try XCTUnwrap(OwnSessionOrigin.upkeep([], started: launches, seen: launches, now: Self.now))
        XCTAssertEqual(kept.count, OwnSessionUpkeep.limit)
        XCTAssertTrue(kept.allSatisfy { $0.key.hasPrefix("thread:") })
    }

    func testAThreadIsKeptOnceAndTheListStaysAsItWas() throws {
        let row = Self.row("codex", threadId: "00000000-0000-4000-8000-000000000001")
        let first = try XCTUnwrap(OwnSessionOrigin.upkeep([], started: [row], seen: [row], now: Self.now))
        XCTAssertEqual(first.map(\.key), ["thread:00000000-0000-4000-8000-000000000001"])

        XCTAssertNil(OwnSessionOrigin.upkeep(first, started: [row], seen: [row], now: Self.now.addingTimeInterval(60)))
        XCTAssertNil(OwnSessionOrigin.upkeep(first, started: [], seen: [], now: Self.now.addingTimeInterval(60)))
    }

    /// A conversation whose process is gone stays his by its thread, and a
    /// child of a row found by origin is his by its parent.
    func testRowsFoundByOriginAndTheirChildrenAreMarkedHis() {
        let marked = OwnSessionRule.marking(
            [Self.row("a"), Self.row("b", parent: "a"), Self.row("c"),
             Self.row("d", threadId: "00000000-0000-4000-8000-000000000001")],
            keys: [.thread("00000000-0000-4000-8000-000000000001")],
            ownIDs: ["a"])
        XCTAssertEqual(marked.map(\.own), [true, true, false, true])
    }

    func testTheFileReadsBackAndAnythingElseIsEmpty() throws {
        let folder = URL(fileURLWithPath: testTemporaryRoot)
            .appendingPathComponent("origin-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(OwnSessionOriginFile.name)
        let entries = [OwnSessionEntry(key: "thread:00000000-0000-4000-8000-000000000001", seenAt: Self.now)]

        XCTAssertEqual(OwnSessionOriginFile.read(url), [])
        try OwnSessionOriginFile.write(entries, to: url)
        XCTAssertEqual(OwnSessionOriginFile.read(url), entries)
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(OwnSessionOriginFile.read(url), [])
        try Data(repeating: 0x20, count: OwnSessionOriginFile.maximumBytes + 1).write(to: url)
        XCTAssertEqual(OwnSessionOriginFile.read(url), [])
    }

    // MARK: Fixtures

    private static func process(_ pid: Int32, parent: Int32, path: String) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: UInt64(pid) * 1_000, uid: 1000),
            parentPID: parent,
            resolvedExecutablePath: path,
            cwd: "/home/a",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 0,
            basename: (path as NSString).lastPathComponent)
    }

    private static func row(_ id: String, parent: String? = nil, threadId: String? = nil) -> AgentSession {
        AgentSession(
            id: id, vendor: .codex, state: "working", cwdBasename: "saqlume", startedAt: now, pid: 1,
            parentSessionId: parent, threadId: threadId)
    }
}
