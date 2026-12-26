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

final class DescendantMembershipTests: XCTestCase {
    private let child = ProcessIdentity(pid: 4_242, startTime: 1_777_000_000, uid: 502)

    /// The orphan is the case this type exists for. A process is interesting exactly
    /// when its session is gone, so membership cannot be re-derived from the tree at
    /// that moment — it has to have been remembered before.
    func testAProcessKeepsItsSessionAfterTheSessionIsGone() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])

        membership.forgetProcessesThatAreGone(alive: [child])

        XCTAssertEqual(membership.sessionID(of: child), "session-a")
    }

    /// And it is forgotten when the process itself goes, or the map grows for as long
    /// as the helper runs.
    func testAProcessThatExitedIsForgotten() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])

        membership.forgetProcessesThatAreGone(alive: [])

        XCTAssertNil(membership.sessionID(of: child))
        XCTAssertEqual(membership.count, 0)
    }

    /// The first session to claim a process keeps it. A tree rebuilt after the
    /// session that started the process is gone can show it under whatever adopted
    /// it, and letting that overwrite the record would hand the orphan to the very
    /// session that is still working — where its load looks like work rather than
    /// like something nobody is waiting for.
    func testAProcessAlreadyClaimedDoesNotMoveToAnotherSession() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])

        membership.remember(sessionID: "session-b", label: "arch", descendants: [child])

        XCTAssertEqual(membership.sessionID(of: child), "session-a")
        XCTAssertEqual(membership.count, 1)
    }

    // MARK: - The name the card says

    /// The claim alone cannot be shown: it is an identifier, and the session that
    /// could translate it is exactly the one that is gone by the time an orphan is
    /// worth looking at. So the label is kept beside the claim.
    func testAClaimCarriesTheNameTheSessionWentBy() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])

        membership.forgetProcessesThatAreGone(alive: [child])

        XCTAssertEqual(membership.label(of: "session-a"), "solo")
    }

    /// Renaming a session is the owner typing `/rename`, and the card has to say
    /// what he typed. The claim does not move — only the name it answers with.
    func testALabelFollowsTheNameTheSessionGoesByNow() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])

        membership.remember(sessionID: "session-a", label: "the rename", descendants: [child])

        XCTAssertEqual(membership.sessionID(of: child), "session-a")
        XCTAssertEqual(membership.label(of: "session-a"), "the rename")
    }

    /// And the labels are bounded the way the claims are: a label outlives the
    /// session that wrote it, but not the last process still pointing at it.
    func testALabelGoesWithTheLastProcessThatClaimedIt() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])

        membership.forgetProcessesThatAreGone(alive: [])

        XCTAssertNil(membership.label(of: "session-a"))
    }

    // MARK: - What reaches the rules

    /// Two bounds on what one cycle carries: nothing under a third of a core, and no
    /// more than twenty of them. The input rides the rule queue every five seconds,
    /// and hundreds of idle processes would ride it for the sake of the few that
    /// matter. The floor sits under the most sensitive band the rule has, so it
    /// cannot hide a process the rule would have spoken about; both numbers are
    /// argued in `docs/records/2026-08-30-forgotten-descendant-design.md`.
    func testACycleCarriesOnlyLoadedDescendantsAndNoMoreThanTwenty() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        let root = Self.process(pid: 100, cores: 0.1)
        let quiet = Self.process(pid: 101, parentPID: 100, cores: 0.2)
        let loaded = (0..<21).map { index in
            Self.process(pid: Int32(200 + index), parentPID: 100, cores: 0.4 + Double(index) / 10)
        }
        let processes = [root, quiet] + loaded

        let inputs = LiveHelperDaemon.descendantRuleInputs(
            processes: processes,
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: processes),
            membership: &membership,
            processorCount: 8,
            observedAt: now
        )

        XCTAssertEqual(inputs.count, 20)
        // The busiest first, and the one just over the floor is what fell off.
        XCTAssertEqual(inputs.first?.cpuCores, CoreEquivalents(cores: 2.4))
        XCTAssertEqual(inputs.last?.cpuCores, CoreEquivalents(cores: 0.5))
        XCTAssertFalse(inputs.contains { $0.targetIdentity == "101-1000" })
        // Nor is the agent itself carried: there is a rule for the root of a tree,
        // and this input is about what the root left behind.
        XCTAssertFalse(inputs.contains { $0.targetIdentity == "100-1000" })
    }

    /// What the loop rule holds against the agent is what nobody else is judging:
    /// the agent itself, what is too light to be judged alone, and what fell past
    /// the cap. A process judged in another tree is not this one's to give back.
    func testTheAgentKeepsTheLoadNoOtherRuleIsJudging() throws {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        let root = Self.process(pid: 100, cores: 0.1)
        let quiet = Self.process(pid: 101, parentPID: 100, cores: 0.2)
        let loaded = (0..<21).map { index in
            Self.process(pid: Int32(200 + index), parentPID: 100, cores: 0.4 + Double(index) / 10)
        }
        let processes = [root, quiet] + loaded
        let aggregates = Self.aggregate(session: "session-a", processes: processes)
        let judged = LiveHelperDaemon.descendantRuleInputs(
            processes: processes,
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: aggregates,
            membership: &membership,
            processorCount: 8,
            observedAt: now
        )
        var elsewhere = DescendantMembership()
        let otherRoot = Self.process(pid: 300, cores: 0)
        let other = Self.process(pid: 301, parentPID: 300, cores: 3)
        let judgedElsewhere = LiveHelperDaemon.descendantRuleInputs(
            processes: [otherRoot, other],
            sessions: [Self.session(root: otherRoot.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [otherRoot, other]),
            membership: &elsewhere,
            processorCount: 8,
            observedAt: now
        )

        let left = LiveHelperDaemon.coresLeftToTheAgent(
            of: try XCTUnwrap(aggregates["session-a"]),
            judgedOnTheirOwn: judged + judgedElsewhere,
            processorCount: 8
        )

        XCTAssertEqual(left.cores, 0.1 + 0.2 + 0.4, accuracy: 1e-9)
    }

    /// The orphan the whole rule is for, as the sampler hands it over: the session is
    /// gone from this cycle, the process is still running, and it still knows whose
    /// it was.
    func testAProcessWhoseSessionEndedIsCarriedAsGone() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        let root = Self.process(pid: 100, cores: 0.1)
        let child = Self.process(pid: 101, parentPID: 100, cores: 1.5)
        _ = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, child],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, child]),
            membership: &membership,
            processorCount: 8,
            observedAt: now
        )

        let orphaned = LiveHelperDaemon.descendantRuleInputs(
            processes: [child],
            sessions: [],
            aggregatesBySession: [:],
            membership: &membership,
            processorCount: 8,
            observedAt: now.addingTimeInterval(5)
        )

        XCTAssertEqual(orphaned.count, 1)
        XCTAssertEqual(orphaned.first?.sessionID, "session-a")
        XCTAssertEqual(orphaned.first?.sessionPresence, .gone)
        XCTAssertNil(orphaned.first?.hookProgress)
        XCTAssertEqual(orphaned.first?.programName, "dart")
        XCTAssertEqual(orphaned.first?.directoryName, "probe")
        // The name its session's row went by, still known with the row gone.
        XCTAssertEqual(orphaned.first?.sessionName, "project")
    }

    /// A process is named by when it started as well as by its number, so a script
    /// restarted under the same pid is a new target. Without this the second run
    /// would carry on the first one's incident and its wait.
    func testTheSamePIDStartedAgainIsADifferentTarget() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        let root = Self.process(pid: 100, cores: 0.1)
        let first = Self.process(pid: 101, parentPID: 100, cores: 1.5)
        let second = Self.process(pid: 101, parentPID: 100, cores: 1.5, startTime: 2_000)

        let before = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, first],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, first]),
            membership: &membership,
            processorCount: 8,
            observedAt: now
        )
        let after = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, second],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, second]),
            membership: &membership,
            processorCount: 8,
            observedAt: now.addingTimeInterval(5)
        )

        XCTAssertEqual(before.map(\.targetIdentity), ["101-1000"])
        XCTAssertEqual(after.map(\.targetIdentity), ["101-2000"])
    }

    // MARK: - Strays: adopted before any cycle saw them

    /// The case this exists for (2026-11-17): eight `flutter_tester` under
    /// launchd for up to four days, none in the orphans. Seven were the child
    /// a tester had just forked in `Process.start` when the run killed it —
    /// one thread, waiting for a word from a parent that was gone the moment
    /// it was born; the eighth was a tester its run left a second after
    /// starting it, the run cut by `grep -m1`. No cycle saw either under its
    /// parent, so none was claimed, and only a claimed process is an orphan.
    /// The group of the command that ran them was seen, and it is still theirs.
    func testAProcessAdoptedAtBirthIsClaimedByTheGroupOfItsCommand() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        let root = Self.process(pid: 100, cores: 0.1, group: 100)
        let command = Self.process(pid: 101, parentPID: 100, cores: 0, group: 101)
        let run = Self.process(pid: 102, parentPID: 101, cores: 1, group: 101)
        _ = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, command, run],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, command, run]),
            membership: &membership,
            processorCount: 8,
            observedAt: now
        )
        // The command and its run are gone by the next cycle; the stray was
        // born and adopted between the two.
        let stray = Self.process(pid: 103, cores: 0, startTime: 1_500, group: 101)

        _ = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, stray],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, stray]),
            membership: &membership,
            processorCount: 8,
            observedAt: now.addingTimeInterval(5)
        )

        XCTAssertEqual(membership.sessionID(of: stray.identity), "session-a")
        // And it is an orphan of the list, as the panel groups them.
        let composition = LiveHelperDaemon.consumerComposition(
            processes: [root, stray],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 8,
            home: "/Users/owner",
            invocations: NoInvocations(),
            membership: membership,
            sessionRoots: [root.identity: (id: "session-a", name: "project")]
        )
        XCTAssertEqual(composition.orphanRows.flatMap { $0 }.map(\.pid), [103])
        XCTAssertEqual(composition.orphanRows.first?.first?.sessionName, "project")
    }

    /// On Linux the stray goes to the user's `systemd`, not to process 1
    /// (task 428): claimed by its group all the same, and an orphan of the
    /// list.
    func testAProcessTheUsersManagerAdoptedAtBirthIsClaimedByItsGroup() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        var membership = DescendantMembership()
        // The manager is no row of ours: only a parent, by its name.
        let adopters = ProcessAdopters(pids: [1, 1051])
        let root = Self.process(pid: 100, parentPID: 1051, cores: 0.1, group: 100)
        let command = Self.process(pid: 101, parentPID: 100, cores: 0, group: 101)
        _ = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, command],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, command]),
            membership: &membership,
            processorCount: 8,
            observedAt: now,
            adopters: adopters
        )
        let stray = Self.process(pid: 103, parentPID: 1051, cores: 0, startTime: 1_500, group: 101)

        _ = LiveHelperDaemon.descendantRuleInputs(
            processes: [root, stray],
            sessions: [Self.session(root: root.identity)],
            aggregatesBySession: Self.aggregate(session: "session-a", processes: [root, stray]),
            membership: &membership,
            processorCount: 8,
            observedAt: now.addingTimeInterval(5),
            adopters: adopters
        )

        XCTAssertEqual(membership.sessionID(of: stray.identity), "session-a")
        let composition = LiveHelperDaemon.consumerComposition(
            processes: [root, stray],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 8,
            home: "/Users/owner",
            invocations: NoInvocations(),
            membership: membership,
            sessionRoots: [root.identity: (id: "session-a", name: "project")],
            adopters: adopters
        )
        XCTAssertEqual(composition.orphanRows.flatMap { $0 }.map(\.pid), [103])
        // The session's root hangs under the manager too, started by it, and
        // is no orphan.
        XCTAssertFalse(composition.orphanRows.flatMap { $0 }.map(\.pid).contains(100))
    }

    /// Codex's shared server belongs to no session, whichever window started it
    /// (task 535). One claimed before it was known for a server — or by a helper
    /// before this one, and read back from the disk — is let go, with the group
    /// it leads, and is no orphan; what the window left behind still is.
    func testASharedServerASessionClaimedIsLetGoAndIsNoOrphan() {
        let now = Date(timeIntervalSince1970: 1_777_000_000)
        let server = Self.process(pid: 90_168, cores: 0, group: 90_168, basename: "codex")
        let orphan = Self.process(pid: 103, cores: 0, group: 101)
        var disk = DescendantMembership()
        disk.remember(sessionID: "session-a", label: "codex", descendants: [server.identity, orphan.identity])
        var membership = DescendantMembership(claims: disk.claims)
        // The group is learned from the claim on a cycle that did not know the
        // server yet, and must not claim it back on the next.
        membership.claimStrays(among: [server, orphan], roots: [])

        for _ in 0..<3 {
            _ = LiveHelperDaemon.descendantRuleInputs(
                processes: [server, orphan],
                sessions: [],
                aggregatesBySession: [:],
                membership: &membership,
                processorCount: 8,
                observedAt: now,
                sharedServers: [server.identity]
            )
            XCTAssertNil(membership.sessionID(of: server.identity))
            XCTAssertEqual(membership.sessionID(of: orphan.identity), "session-a")
        }
        XCTAssertEqual(membership.changes(since: disk).released, [server.identity])
        let composition = LiveHelperDaemon.consumerComposition(
            processes: [server, orphan],
            measuredSystemProcesses: [],
            systemProcesses: [],
            processorCount: 8,
            home: "/Users/owner",
            invocations: NoInvocations(),
            membership: membership,
            sharedServers: [server.identity]
        )
        XCTAssertEqual(composition.orphanRows.flatMap { $0 }.map(\.pid), [103])
        XCTAssertEqual(composition.plainRows.flatMap { $0 }.map(\.pid), [], "idle, it is not in the list")
    }

    /// A group nobody claimed says nothing: an application launchd started is
    /// in its own group, under launchd, and belongs to no session.
    func testAProcessUnderLaunchdInAGroupNobodyClaimedIsNobodys() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])
        let claimed = Self.process(pid: child.pid, parentPID: 500, cores: 0, startTime: child.startTime, group: 101)
        let app = Self.process(pid: 600, cores: 0, group: 600)

        membership.claimStrays(among: [claimed, app], roots: [])

        XCTAssertNil(membership.sessionID(of: app.identity))
    }

    /// A group is known while anything runs in it. Once the command and all it
    /// left are gone its number is free, and a process given it later is
    /// someone else's.
    func testAGroupWithNothingRunningInItIsForgotten() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])
        let claimed = Self.process(pid: child.pid, parentPID: 500, cores: 0, startTime: child.startTime, group: 101)
        membership.claimStrays(among: [claimed], roots: [])
        membership.forgetProcessesThatAreGone(alive: [])
        membership.claimStrays(among: [], roots: [])

        let later = Self.process(pid: 101, cores: 0, startTime: 9_000, group: 101)
        membership.claimStrays(among: [later], roots: [])

        XCTAssertNil(membership.sessionID(of: later.identity))
    }

    /// An agent started from a command and left under launchd is a session of
    /// its own, not a stray of the one whose command started it.
    func testARootOfASessionIsNoStray() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])
        let claimed = Self.process(pid: child.pid, parentPID: 500, cores: 0, startTime: child.startTime, group: 101)
        let agent = Self.process(pid: 700, cores: 0, group: 101)

        membership.claimStrays(among: [claimed, agent], roots: [agent.identity])

        XCTAssertNil(membership.sessionID(of: agent.identity))
    }

    /// A process that still has its parent is the tree's to place, not the
    /// group's: the first claim keeps it, and the group only speaks for one
    /// nobody saw.
    func testAProcessWithAParentIsLeftToTheTree() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-a", label: "solo", descendants: [child])
        let claimed = Self.process(pid: child.pid, parentPID: 500, cores: 0, startTime: child.startTime, group: 101)
        let sibling = Self.process(pid: 800, parentPID: 900, cores: 0, group: 101)

        membership.claimStrays(among: [claimed, sibling], roots: [])

        XCTAssertNil(membership.sessionID(of: sibling.identity))
    }

    private struct NoInvocations: EphemeralArgumentReading {
        func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
            EphemeralArguments(invocation: nil, first: nil, second: nil)
        }
    }

    private static func process(
        pid: Int32,
        parentPID: Int32 = 1,
        cores: Double,
        startTime: UInt64 = 1_000,
        group: Int32? = nil,
        basename: String = "dart"
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: startTime, uid: 502),
            parentPID: parentPID,
            resolvedExecutablePath: "/opt/homebrew/bin/dart",
            cwd: "/Users/owner/probe",
            cpuPercent: MachineCPUShare(cores: CoreEquivalents(cores: cores), processorCount: 8),
            residentBytes: 1_024,
            basename: basename,
            processGroupID: group
        )
    }

    private static func session(root: ProcessIdentity) -> TrackedAgentSession {
        TrackedAgentSession(
            id: "session-a",
            vendor: .claude,
            rootIdentity: root,
            state: .working,
            stateSource: .process,
            cwdBasename: "project",
            lastSeenAt: Date(timeIntervalSince1970: 1_777_000_000)
        )
    }

    // MARK: - On disk

    /// The case this exists for (2026-11-05): a `dart analyze` server sat under
    /// launchd for four days, nobody's, because the helper had restarted since
    /// its session claimed it. Claims read back after a restart answer as they did
    /// before it.
    func testClaimsReadBackAnswerAsTheyDidBeforeTheRestart() {
        var before = DescendantMembership()
        before.remember(sessionID: "session-a", label: "solo", descendants: [child])

        let after = DescendantMembership(claims: before.claims)

        XCTAssertEqual(after.sessionID(of: child), "session-a")
        XCTAssertEqual(after.label(of: "session-a"), "solo")
        XCTAssertEqual(after, before)
    }

    /// A claim on disk was made before the restart, so it is the first claim and
    /// keeps the process even when this run claimed it first in memory; a label
    /// this run heard is newer than the one on disk and stays.
    func testAClaimOnDiskWinsAndALabelHeardSinceStays() {
        var membership = DescendantMembership()
        membership.remember(sessionID: "session-b", label: "later", descendants: [child])
        membership.remember(sessionID: "session-a", label: "renamed", descendants: [])

        membership.restore([MembershipClaim(identity: child, sessionID: "session-a", label: "solo")])

        XCTAssertEqual(membership.sessionID(of: child), "session-a")
        XCTAssertEqual(membership.label(of: "session-a"), "renamed")
    }

    /// The writes that bring the disk up: a new claim whole, a gone process out,
    /// and a renamed session once rather than once per process it claimed.
    func testTheChangesSinceTheDiskAreTheClaimsTheReleasesAndTheRenames() {
        let other = ProcessIdentity(pid: 4_343, startTime: 1_777_000_100, uid: 502)
        let third = ProcessIdentity(pid: 4_444, startTime: 1_777_000_200, uid: 502)
        var disk = DescendantMembership()
        disk.remember(sessionID: "session-a", label: "solo", descendants: [child, other])
        var now = disk
        now.remember(sessionID: "session-a", label: "solo-2", descendants: [third])
        now.forgetProcessesThatAreGone(alive: [child, third])

        let changes = now.changes(since: disk)

        XCTAssertEqual(changes.claimed, [MembershipClaim(identity: third, sessionID: "session-a", label: "solo-2")])
        XCTAssertEqual(changes.released, [other])
        XCTAssertEqual(changes.relabeled, ["session-a": "solo-2"])
        XCTAssertTrue(now.changes(since: now).isEmpty)
    }

    /// A pid used again by another process is another process: the start time is
    /// part of the claim, so the claim of the old one does not land on the new.
    func testAPidUsedAgainIsNotTheClaimedProcess() {
        let reused = ProcessIdentity(pid: child.pid, startTime: child.startTime + 1, uid: child.uid)
        let membership = DescendantMembership(
            claims: [MembershipClaim(identity: child, sessionID: "session-a", label: "solo")]
        )

        XCTAssertNil(membership.sessionID(of: reused))
    }

    private static func aggregate(
        session: String,
        processes: [ProcessSnapshot]
    ) -> [String: ProcessTreeAggregate] {
        let tree = ProcessTreeBuilder(processes: processes)
        guard let root = processes.first,
              let aggregate = tree.aggregate(root: root.identity) else { return [:] }
        return [session: aggregate]
    }
}
