#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
@testable import SaqlumeCore
import XCTest

/// The end of the owner's `/compact` read from Claude Code's file of the
/// conversation, for a compaction no hook ends: «Not enough messages to
/// compact» says `PreCompact` and never `PostCompact` (the review of task
/// 318, round 2; the owner's choice of 2026-12-14, «Кончать сжатие по
/// строке результата /compact»).
final class CompactionEndsTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let conversation = "b487ff2d-f2c9-4d20-b3aa-7c3209cf2045"

    /// A line as Claude Code writes it: JSON, its slashes not escaped.
    private static func line(_ object: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        return String(data: data, encoding: .utf8)! + "\n"
    }

    private static func stamp(_ at: Date) -> String {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.string(from: at)
    }

    /// The command as Claude Code 2.1.346 writes it.
    private static func command(_ at: Date, name: String = "/compact", sidechain: Bool = false) -> String {
        line([
            "type": "user", "isSidechain": sidechain, "timestamp": stamp(at),
            "message": ["role": "user", "content": "<command-name>\(name)</command-name>\n<command-message>compact</command-message>\n<command-args></command-args>"],
        ])
    }

    /// A refusal, as a line of its own.
    private static func refused(_ at: Date) -> String {
        line([
            "type": "system", "subtype": "local_command", "timestamp": stamp(at),
            "content": "<local-command-stdout>Not enough messages to compact.</local-command-stdout>",
        ])
    }

    /// A compaction gone through, as the owner's message.
    private static func compacted(_ at: Date) -> String {
        line([
            "type": "user", "isSidechain": false, "timestamp": stamp(at),
            "message": ["role": "user", "content": "<local-command-stdout>\u{1b}[2mCompacted (ctrl+o to see full summary)\u{1b}[22m</local-command-stdout>"],
        ])
    }

    private func folder() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("compaction-ends-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("-private-project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        return (root, project.appendingPathComponent(Self.conversation + ".jsonl"))
    }

    private func append(_ text: String, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data().write(to: url)
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func testTheResultOfACompactIsItsEndWhateverItSays() throws {
        let (root, url) = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = DarwinCompactionEnds(folders: { [url.deletingLastPathComponent()] })
        let at = Self.now
        try append(Self.command(at) + Self.refused(at.addingTimeInterval(0.003)), to: url)
        XCTAssertEqual(reader.newEnds(sessionID: Self.conversation), [CompactionEnd(at: at.addingTimeInterval(0.003))])
        XCTAssertEqual(reader.newEnds(sessionID: Self.conversation), [], "each said once")

        // Gone through: the command and its result written at its end, the
        // command in one reading, its result in the next.
        try append(Self.command(at.addingTimeInterval(60)), to: url)
        XCTAssertEqual(reader.newEnds(sessionID: Self.conversation), [])
        try append(Self.compacted(at.addingTimeInterval(60.3)), to: url)
        XCTAssertEqual(reader.newEnds(sessionID: Self.conversation), [CompactionEnd(at: at.addingTimeInterval(60.3))])
    }

    func testAnotherCommandsResultOrASubagentsIsNoEnd() throws {
        let (root, url) = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = DarwinCompactionEnds(folders: { [url.deletingLastPathComponent()] })
        let at = Self.now
        try append(
            Self.command(at, name: "/effort") + Self.refused(at)
                + Self.command(at, sidechain: true) + Self.refused(at.addingTimeInterval(1))
                // A result with no command before it, the file's past cut.
                + Self.compacted(at.addingTimeInterval(2)),
            to: url
        )
        XCTAssertEqual(reader.newEnds(sessionID: Self.conversation), [])
        XCTAssertEqual(reader.newEnds(sessionID: "not a conversation"), [])
    }

    // MARK: - Through the helper

    private static let claude = ProcessSnapshot(
        identity: ProcessIdentity(
            pid: 4_242,
            startTime: UInt64(now.addingTimeInterval(-3_600).timeIntervalSince1970 * 1_000_000),
            uid: getuid()
        ),
        parentPID: 1,
        resolvedExecutablePath: "/private/home/.local/share/claude/versions/2.1.346",
        cwd: "/private/project",
        cpuPercent: MachineCPUShare(percent: 0),
        residentBytes: 1_024,
        basename: "claude"
    )

    /// A `/compact` Claude Code refused ends at the next cycle after its
    /// result is read: the row says no compaction, waits for the owner as
    /// it did before it, and the span ends at the result. Before, it stood
    /// «сжимает контекст» for the ten minutes of its word's freshness.
    func testARefusedCompactEndsAtTheNextCycle() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.claude]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ name: String, compaction: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: name, sessionID: Self.conversation, cwdBasename: "project",
                timestamp: fixture.clock.now(), compaction: compaction
            )), context: .unknown)
        }
        func row() async -> AgentSession? {
            await running.daemon.shared.snapshot()?.agents.first { $0.pid == Self.claude.identity.pid }
        }
        try await hook("Stop")
        fixture.clock.advance(by: 5)
        let start = fixture.clock.now()
        try await hook("PreCompact", compaction: "manual")
        await running.daemon.runSamplingCycle()
        let compacting = await row()
        XCTAssertEqual(compacting?.compactingSince, start)

        // Its result, written a moment before the bridge stamped the hook.
        fixture.compactionEnds.ended(at: start.addingTimeInterval(-0.05), sessionID: Self.conversation)
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let ended = await row()
        XCTAssertNil(ended?.compactingSince)
        XCTAssertEqual(
            ended?.lastCompaction, CompactionSpan(startedAt: start, endedAt: start.addingTimeInterval(0.001))
        )
        XCTAssertEqual(ended?.state, AgentSessionState.waitingInput.rawValue)
        await running.runtime.shutdown()
    }

    /// A background subagent's hook taken in the cycle before the result
    /// is read does not keep the end out: the tracker takes a session's
    /// events in their order, and the end stamped at the result came
    /// before it (the review of task 318, round 3, finding 2).
    func testASubagentsHookBeforeTheReadingDoesNotKeepTheEndOut() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.claude]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        func hook(_ name: String, compaction: String? = nil, subagent: String? = nil) async throws {
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .claude, event: name, sessionID: Self.conversation, cwdBasename: "project",
                timestamp: fixture.clock.now(), subagentID: subagent, compaction: compaction
            )), context: .unknown)
        }
        try await hook("UserPromptSubmit")
        fixture.clock.advance(by: 1)
        try await hook("SubagentStart", subagent: "a1")
        fixture.clock.advance(by: 1)
        try await hook("Stop")
        fixture.clock.advance(by: 1)
        let start = fixture.clock.now()
        try await hook("PreCompact", compaction: "manual")
        await running.daemon.runSamplingCycle()

        fixture.compactionEnds.ended(at: start.addingTimeInterval(0.05), sessionID: Self.conversation)
        fixture.clock.advance(by: 2)
        try await hook("PostToolUse", subagent: "a1")
        fixture.clock.advance(by: 3)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let row = await running.daemon.shared.snapshot()?.agents.first { $0.pid == Self.claude.identity.pid }
        XCTAssertNil(row?.compactingSince)
        XCTAssertEqual(row?.lastCompaction?.startedAt, start)
        await running.runtime.shutdown()
    }

    /// The result of a `/compact` that ended before this compaction began
    /// ends nothing.
    func testAnEarlierCompactsResultEndsNothing() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: true),
            processes: [[Self.claude]]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        let start = fixture.clock.now()
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .claude, event: "PreCompact", sessionID: Self.conversation, cwdBasename: "project",
            timestamp: start, compaction: "manual"
        )), context: .unknown)
        fixture.compactionEnds.ended(
            at: start.addingTimeInterval(-LiveHelperDaemon.resultSlack - 1), sessionID: Self.conversation
        )
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        let row = await running.daemon.shared.snapshot()?.agents.first { $0.pid == Self.claude.identity.pid }
        XCTAssertEqual(row?.compactingSince, start)
        await running.runtime.shutdown()
    }
}
