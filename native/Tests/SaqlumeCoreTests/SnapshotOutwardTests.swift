import Foundation
import XCTest
@testable import SaqlumeCore

/// What leaves the helper on Linux: the owner's own sessions alone (task
/// 109). `ownSessionsOnly()` is pure and runs on every platform; `outward()`
/// uses it on Linux only.
final class SnapshotOutwardTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_792_034_200)

    private func row(_ id: String, own: Bool) -> AgentSession {
        AgentSession(id: id, vendor: .claude, state: "working", cwdBasename: "p", startedAt: Self.now, pid: 10)
            .with(own: own)
    }

    private func grey(_ id: String, own: Bool) -> UnloadedSession {
        UnloadedSession(
            id: "job-claude-501-\(id)", vendor: .claude, jobId: "job-\(id)", threadId: nil, conversationId: id,
            name: "sleeper", cwd: "/p", cwdBasename: "p", jobState: "done", unloadedAt: Self.now, own: own)
    }

    private func consumer(_ session: String?) -> TopConsumer {
        TopConsumer(
            programName: "swift", cpuCores: CoreEquivalents(cores: 2), origin: .owner, pid: 42,
            startedAt: Self.now, residentBytes: 1, programPath: nil, parentName: nil,
            sessionID: session, sessionName: session.map { "name of \($0)" })
    }

    private func holder(_ row: String?) -> LeaseHolderView {
        LeaseHolderView(kind: "session", vendor: .claude, name: "a session", cwd: "/p", rowId: row, live: true)
    }

    private func desk(_ session: String) -> LoadDeskState {
        LoadDeskState(
            held: true, places: 1, share: LoadShare(cpus: 1, memoryMB: 1), files: false,
            holders: [LoadDeskHolder(
                token: "t", place: 1, session: session, cwd: "/p", label: "check", command: ["check"],
                since: Self.now, heldSince: nil, stopping: false, sessionName: "its name")],
            waiting: [], outside: [])
    }

    private func snapshot() throws -> Snapshot {
        let host = try HostSample(
            capturedAt: Self.now, cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2)
        let lease = DeviceLeaseEntry(
            device: "phone", platform: .android, holder: holder("foreign"), until: Self.now, apps: [],
            waiting: [LeaseWaiterEntry(holder: holder("mine"), until: Self.now)])
        return Snapshot(
            capturedAt: Self.now, host: host,
            agents: [row("mine", own: true), row("child-of-mine", own: true), row("foreign", own: false)],
            incidents: [], settings: Settings(sleepMode: .off),
            topConsumers: [consumer("mine"), consumer("foreign"), consumer(nil)],
            unloadedSessions: [grey("asleep-mine", own: true), grey("asleep-foreign", own: false)],
            viewers: [ViewerSession(
                id: "viewer", vendor: .claude, name: "claude agents", pid: 7, startedAt: Self.now, tty: "pts/3",
                cwd: "/p", cwdBasename: "p", inConversation: false, stopped: false)],
            deviceLeases: [lease],
            deviceQueues: [DeviceQueueEntry(
                device: "other", platform: .ios, off: true,
                waiting: [holder("mine"), holder("foreign")].map { LeaseWaiterEntry(holder: $0, until: Self.now) })],
            deviceLeaseJournal: [DeviceLeaseJournalEntry(
                device: "phone", platform: .android, at: Self.now, what: "took", app: nil, holder: holder("foreign"))],
            trackerWorkflowMark: 3, trackerDirectoryMark: 0)
            .naming(live: ["claude mine", "claude foreign", "claude asleep-mine"])
            .showing(loadDesk: desk("foreign"))
    }

    func testOnlyTheOwnersSessionsLeave() throws {
        let shown = try snapshot().ownSessionsOnly()

        XCTAssertEqual(shown.agents.map(\.id), ["mine", "child-of-mine"])
        XCTAssertEqual(shown.unloadedSessions.map(\.conversationId), ["asleep-mine"])
        XCTAssertEqual(shown.viewers, [])
        XCTAssertEqual(shown.liveSessions, ["claude mine", "claude asleep-mine"])
        XCTAssertEqual(shown.trackerWorkflowMark, 3)
    }

    /// The Conversation of one asleep has the way to its changes too.
    func testARowAsleepSaysHowItsChangesGrew() throws {
        let host = try HostSample(
            capturedAt: Self.now, cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2)
        let asleep = UnloadedSession(
            id: "job-claude-501-a", jobId: "a", name: nil, cwd: "/p", cwdBasename: "p", jobState: "done",
            unloadedAt: Self.now, own: false, conversation: ConversationMark(key: "claude:one", length: 2))
        let shown = Snapshot(
            capturedAt: Self.now, host: host, agents: [], incidents: [], settings: Settings(sleepMode: .off),
            topConsumers: [], unloadedSessions: [asleep], trackerWorkflowMark: 0, trackerDirectoryMark: 0
        ).marking(reviewing: [], changes: ["claude-one": 4, "claude-two": 7])
        XCTAssertEqual(shown.unloadedSessions.map(\.changes), [4])
        XCTAssertEqual(shown.unloadedSessions.map { $0.with(own: true).changes }, [4])
    }

    /// A live Claude row is named `process-claude-…` and holds by its
    /// conversation: the conversation is the owner's too, a foreign one's
    /// is not (task 109).
    func testAnOwnClaudeIsLiveByItsConversation() throws {
        func live(_ id: String, conversation: String, own: Bool) -> AgentSession {
            AgentSession(
                id: id, vendor: .claude, state: "working", cwdBasename: "p", startedAt: Self.now,
                conversationId: conversation, pid: 11
            ).with(own: own)
        }
        let host = try HostSample(
            capturedAt: Self.now, cpuPercent: MachineCPUShare(percent: 1), memoryUsedBytes: 1, memoryTotalBytes: 2)
        let shown = Snapshot(
            capturedAt: Self.now, host: host,
            agents: [
                live("process-claude-501-11", conversation: "conv-mine", own: true),
                live("process-claude-501-12", conversation: "conv-foreign", own: false),
            ],
            incidents: [], settings: Settings(sleepMode: .off), trackerWorkflowMark: 0, trackerDirectoryMark: 0)
            .naming(live: ["claude conv-mine", "claude conv-foreign"])
            .ownSessionsOnly()

        XCTAssertEqual(shown.liveSessions, ["claude conv-mine"])
    }

    /// A rule still judges a foreign session but does not name it or its
    /// folder: its sentence leaves the helper as it is, into the incident,
    /// the history and Telegram (task 109).
    func testARuleNamesOnlyTheOwnersSessions() {
        func descendant(of session: String) -> DescendantRuleInput {
            DescendantRuleInput(
                targetIdentity: "p-\(session)", programName: "node", directoryName: "folder of \(session)",
                cpuCores: CoreEquivalents(cores: 1), sessionID: session, sessionName: "name of \(session)",
                sessionPresence: .present, observedAt: Self.now)
        }
        func agent(_ session: String) -> AgentRuleInput {
            AgentRuleInput(
                targetIdentity: session, cpuCores: CoreEquivalents(cores: 1), identicalDescendantCount: 9,
                sessionName: "name of \(session)")
        }
        let named: Set<String>? = ["mine"]

        XCTAssertEqual(descendant(of: "mine").named(by: named), descendant(of: "mine"))
        let foreign = descendant(of: "foreign").named(by: named)
        XCTAssertNil(foreign.sessionName)
        XCTAssertNil(foreign.directoryName)
        XCTAssertEqual(foreign.programName, "node")
        XCTAssertEqual(foreign.cpuCores, CoreEquivalents(cores: 1))
        XCTAssertEqual(agent("mine").named(by: named), agent("mine"))
        XCTAssertNil(agent("foreign").named(by: named).sessionName)
        XCTAssertEqual(agent("foreign").named(by: named).identicalDescendantCount, 9)
        XCTAssertEqual(descendant(of: "foreign").named(by: nil), descendant(of: "foreign"))

        let rows = [row("mine", own: true), row("child-of-mine", own: true), row("foreign", own: false)]
        #if os(Linux)
        XCTAssertEqual(Snapshot.rulesMayName(rows), ["mine", "child-of-mine"])
        XCTAssertEqual(Snapshot.rulesMayName([]), [])
        #else
        XCTAssertNil(Snapshot.rulesMayName(rows))
        #endif
    }

    /// A foreign session's load is the machine's: it stays, unnamed.
    func testAForeignSessionsLoadStaysWithoutItsName() throws {
        let shown = try snapshot().ownSessionsOnly()

        XCTAssertEqual(shown.topConsumers.map(\.sessionID), ["mine", nil, nil])
        XCTAssertEqual(shown.topConsumers.map(\.sessionName), ["name of mine", nil, nil])
        XCTAssertEqual(shown.topConsumers.map(\.cpuCores), Array(repeating: CoreEquivalents(cores: 2), count: 3))
        let held = try XCTUnwrap(shown.loadDesk?.holders.first)
        XCTAssertNil(held.session)
        XCTAssertNil(held.sessionName)
        XCTAssertEqual(held.command, ["check"])
        let own = try snapshot().showing(loadDesk: desk("mine")).ownSessionsOnly()
        XCTAssertEqual(own.loadDesk?.holders.first?.session, "mine")
    }

    /// A project's queue goes by the desk's rule, and its card names no session
    /// that is not the owner's, nor one written before that was (task 544).
    func testAQueueNamesOnlyTheOwnersSessions() throws {
        func queue(_ holder: String, own: Bool?) throws -> ProjectQueueState {
            ProjectQueueState(
                try XCTUnwrap(QueueDescription(
                    project: "/p", name: "landing", places: 1, purpose: "Merges",
                    allowed: .init(words: "yes", at: Self.now, session: "its name", own: own))),
                desk: desk(holder))
        }
        func ask(_ session: String) -> QueueProposalShown {
            QueueProposalShown(
                id: session, kind: .make, project: "/p", name: "stand", places: 1, purpose: "Phone", session: session,
                sessionName: "its name", at: Self.now)
        }
        let shown = try snapshot()
            .showing(queues: [queue("mine", own: true), queue("foreign", own: nil)], proposals: [ask("mine"), ask("foreign")])
            .ownSessionsOnly()
        XCTAssertEqual(shown.queues?.map(\.allowed.sessionName), ["its name", nil])
        let outside = [true, nil].map { own in
            OutsideQueueShown(OutsideQueue(
                name: "ci", command: "a", allowed: .init(words: "", at: Self.now, session: "its name", own: own)))
        }
        let named = try snapshot().showing(outsideQueues: outside).ownSessionsOnly().outsideQueues
        XCTAssertEqual(named?.map(\.allowed.sessionName), ["its name", nil])
        XCTAssertEqual(named?.map(\.command), ["a", "a"])
        XCTAssertEqual(shown.queues?.map(\.desk.holders.first?.sessionName), ["its name", nil])
        XCTAssertEqual(shown.queues?.map(\.desk.holders.first?.foreign), [nil, true])
        XCTAssertEqual(shown.queueProposals?.map(\.id), ["mine", "foreign"])
        XCTAssertEqual(shown.queueProposals?.map(\.sessionName), ["its name", nil])
        XCTAssertEqual(shown.queueProposals?.map(\.session), ["mine", nil])
    }

    /// A phone a foreign session holds is still held; who holds it is not said.
    func testAForeignHolderIsNotNamed() throws {
        let shown = try snapshot().ownSessionsOnly()
        let lease = try XCTUnwrap(shown.deviceLeases.first)

        XCTAssertEqual(lease.holder.kind, "session")
        XCTAssertNil(lease.holder.name)
        XCTAssertNil(lease.holder.rowId)
        XCTAssertNil(lease.holder.cwd)
        XCTAssertEqual(lease.waiting.first?.holder.rowId, "mine")
        XCTAssertEqual(lease.waiting.first?.holder.name, "a session")
        XCTAssertNil(shown.deviceLeaseJournal.first?.holder.name)
        XCTAssertEqual(shown.deviceQueues.first?.waiting.map(\.holder.name), ["a session", nil])
        XCTAssertEqual(shown.deviceQueues.first?.waiting.map(\.holder.rowId), ["mine", nil])
        XCTAssertEqual(
            OwnSessionIdentities(agents: [], unloaded: []).shown(.owner), .owner)
    }

    /// Every field the snapshot has is named with what becomes of it: a new
    /// field fails here until someone says whether it points at a session.
    func testEveryFieldIsAccountedFor() throws {
        let fields = Set(Mirror(reflecting: try snapshot()).children.compactMap(\.label))
        XCTAssertEqual(fields, Set(Snapshot.outwardFields.keys))
    }

    /// On Linux the window itself lives by this snapshot: an ask that did not
    /// come through would wait for ever.
    func testAnAskAboutASettingReachesTheWindow() throws {
        let ask = SettingAskShown(
            SettingAsk(
                id: "f-1", key: "agents.watch", value: .flag(false), asker: .file, why: nil,
                at: Date(timeIntervalSince1970: 1)),
            now: .flag(true))
        let shown = try snapshot().showing(settingAsks: [ask], more: 3).ownSessionsOnly()
        XCTAssertEqual(shown.settingAsks, [ask])
        XCTAssertEqual(shown.settingAsksMore, 3)
    }

    func testTheMacShowsEverything() throws {
        #if os(Linux)
        XCTAssertEqual(try snapshot().outward(), try snapshot().ownSessionsOnly())
        #else
        XCTAssertEqual(try snapshot().outward(), try snapshot())
        #endif
    }
}
