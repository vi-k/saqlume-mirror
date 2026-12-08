import Foundation
import XCTest

@testable import SaqlumeCore

/// One run of the product from end to end: a sampling cycle over a tree the size of
/// a runaway agent, the rule that reads it, the incident it opens, the notification
/// that leaves the machine, the stop the owner confirms, and what is still there
/// after the process is restarted.
///
/// `ProductPathTests` proves each shipped rule can travel the pipeline once. These
/// cases ask what the pipeline does when the same condition holds for cycle after
/// cycle, when the channel is down and comes back, when a stop is granted, and
/// across a restart — the four things a day on a real machine consists of.
final class EndToEndFixtureTests: XCTestCase {
    func testATreeThatStaysIsOneIncidentAndOneMessage() async throws {
        let fixture = try DaemonFixture(processes: [EndToEndProcesses.agentTree(children: 100)])
        defer { fixture.remove() }
        let running = try await fixture.start(token: EndToEndProcesses.token)
        fixture.events.reset()

        await openIncident(fixture, running)
        let opened = await fixture.waitForIncident(ruleID: EndToEndProcesses.ruleID)
        // The condition has not gone anywhere, and the owner should not hear about it
        // again on every cycle for as long as it holds.
        for _ in 0..<3 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
        }
        let drained = await fixture.drainedOutbox()
        let openedRules = try await fixture.openIncidentRuleIDs()
        let delivered = fixture.events.values().filter { $0.contains(":accept:") }
        await running.runtime.shutdown()

        XCTAssertTrue(opened, "a hundred identical descendants opened no incident")
        XCTAssertEqual(
            openedRules, [EndToEndProcesses.ruleID],
            "four cycles of one condition are one incident, not four"
        )
        XCTAssertEqual(
            delivered.count, 1,
            "the owner heard about the same condition more than once: \(delivered)"
        )
        XCTAssertTrue(drained, "the outbox kept a transition that was already delivered")
    }

    /// An unreachable channel must not wedge the pipeline behind it, and it must not
    /// keep a transition it cannot deliver: the outbox is acknowledged either way, so
    /// a notification sent during an outage is lost rather than replayed later. What
    /// the owner is owed is everything that happens once the channel is back.
    func testAnOutageIsLostRatherThanRepeatedAndTheNextTransitionArrives() async throws {
        let fixture = try DaemonFixture(processes: [
            // Twice, because the rule holds for five minutes: one crop of the tree
            // would age out of the hold before the hold was up, and the incident
            // this case is about would never open.
            EndToEndProcesses.agentTree(children: 100),
            EndToEndProcesses.agentTree(children: 100),
            EndToEndProcesses.agentTree(children: 0),
        ])
        defer { fixture.remove() }
        fixture.telegram.failAccept(token: EndToEndProcesses.token)
        let running = try await fixture.start(token: EndToEndProcesses.token)
        fixture.events.reset()

        await openIncident(fixture, running)
        let opened = await fixture.waitForIncident(ruleID: EndToEndProcesses.ruleID)
        let refused = await fixture.events.waitForContaining(":accept-failed:")
        let drainedWhileDown = await fixture.drainedOutbox()
        let deliveredWhileDown = fixture.events.values().filter { $0.contains(":accept:") }

        fixture.telegram.recoverAccept(token: EndToEndProcesses.token)
        // The tree is gone on this cycle, which is what the rule needs to recover;
        // the transition it writes is drained by the cycle after it.
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let deliveredAfter = await fixture.events.waitForContaining(":accept:recovered:")
        let drainedAfter = await fixture.drainedOutbox()
        await running.runtime.shutdown()

        XCTAssertTrue(opened, "the incident depended on the channel being up")
        XCTAssertTrue(refused, "the channel was supposed to refuse this transition")
        XCTAssertTrue(
            drainedWhileDown,
            "a transition the channel refused stayed in the outbox and blocked the rest"
        )
        XCTAssertEqual(
            deliveredWhileDown, [],
            "something reached a channel that was refusing everything"
        )
        XCTAssertTrue(
            deliveredAfter,
            "the channel came back and the owner still heard nothing"
        )
        XCTAssertTrue(drainedAfter, "the recovered channel left the outbox holding")
    }

    func testAConfirmedStopReachesTheGrantedTreeAndNothingElse() async throws {
        let fixture = try DaemonFixture(processes: [EndToEndProcesses.treeAndABystander()])
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        let session = try XCTUnwrap(snapshot.agents.first)

        let challenge = try await running.daemon.handle(.prepareStop(session.id))
        guard case let .string(challengeID)? = challenge.payload["id"] else {
            await running.runtime.shutdown()
            return XCTFail("preparing a stop returned no challenge: \(challenge.payload)")
        }
        let result = try await running.daemon.handle(.confirmStop(challengeID))
        let signalled = Set(fixture.stopSignals.signalledPIDs())
        await running.runtime.shutdown()

        XCTAssertEqual(challenge.type, "stop_challenge")
        XCTAssertEqual(result.type, "stop_result")
        XCTAssertFalse(signalled.isEmpty, "a confirmed stop signalled nothing at all")
        XCTAssertTrue(
            signalled.isSubset(of: EndToEndProcesses.treePIDs),
            "the stop reached something outside the tree it was granted: "
                + "\(signalled.subtracting(EndToEndProcesses.treePIDs).sorted())"
        )
        XCTAssertFalse(
            signalled.contains(EndToEndProcesses.bystanderPID),
            "a process that was never part of the session was signalled"
        )
    }

    /// Codex's shared server hangs under the window that started it — measured
    /// 2026-09-27, codex 0.157.1 — and runs the threads of every window. The row
    /// of that window counts the window alone, and stopping the window leaves
    /// the server and what it runs where they are.
    func testTheSharedServerIsInNoWindowsRowAndOutsideItsStop() async throws {
        let fixture = try DaemonFixture(processes: [EndToEndProcesses.windowAndItsServer()])
        defer { fixture.remove() }
        fixture.argumentClassifier = SharedServerClassifier(pid: EndToEndProcesses.serverPID)
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        let window = try XCTUnwrap(published?.agents.first)
        let challenge = try await running.daemon.handle(.prepareStop(window.id))
        guard case let .string(challengeID)? = challenge.payload["id"] else {
            await running.runtime.shutdown()
            return XCTFail("preparing a stop returned no challenge: \(challenge.payload)")
        }
        let planned = try ProtocolCodec.decodeDomain(StopChallenge.self, from: challenge.payload)
        _ = try await running.daemon.handle(.confirmStop(challengeID))
        let signalled = Set(fixture.stopSignals.signalledPIDs())
        await running.runtime.shutdown()

        XCTAssertEqual(published?.agents.map(\.pid), [EndToEndProcesses.rootPID], "the server is no session")
        XCTAssertEqual(window.processCount, 1, "the server and its work are not the window's")
        XCTAssertEqual(planned.summary?.processCount, 1, "the stop would have taken the server along")
        XCTAssertEqual(signalled, [EndToEndProcesses.rootPID], "the stop reached past the window")
    }

    func testWhatTheRunRecordedIsStillThereAfterARestart() async throws {
        let fixture = try DaemonFixture(processes: [EndToEndProcesses.agentTree(children: 100)])
        defer { fixture.remove() }
        let first = try await fixture.start(token: EndToEndProcesses.token)
        await openIncident(fixture, first)
        let opened = await fixture.waitForIncident(ruleID: EndToEndProcesses.ruleID)
        let drained = await fixture.drainedOutbox()
        let samplesBefore = try await fixture.rowCount(in: "host_samples")
        // Stopping the runtime is the whole point: what follows has to come off the
        // disk rather than out of anything the first daemon still holds.
        await first.runtime.shutdown()

        let second = try await fixture.start(token: EndToEndProcesses.token)
        let survivingRules = try await fixture.openIncidentRuleIDs()
        let samplesAfter = try await fixture.rowCount(in: "host_samples")
        await second.runtime.shutdown()

        XCTAssertTrue(opened)
        XCTAssertTrue(drained)
        XCTAssertGreaterThan(samplesBefore, 0, "the first run recorded no history to keep")
        XCTAssertEqual(
            survivingRules, [EndToEndProcesses.ruleID],
            "the incident did not survive the restart"
        )
        XCTAssertGreaterThanOrEqual(
            samplesAfter, samplesBefore,
            "the restart lost what the first run measured"
        )
    }
}

/// The tree this file drives: a recognised agent with a hundred interchangeable
/// children, which is what a runaway agent looks like from the outside, plus one
/// process of the owner's that has nothing to do with it.
/// The rule these cases use holds for five minutes before it opens anything, so a
/// single cycle proves nothing about it. Two, far enough apart on the fixture's
/// clock, are the shortest honest way to reach an incident.
private func openIncident(_ fixture: DaemonFixture, _ running: RunningDaemon) async {
    await running.daemon.runSamplingCycle()
    fixture.clock.advance(by: 301)
    await running.daemon.runSamplingCycle()
}

private enum EndToEndProcesses {
    static let token = "100000:token"
    static let ruleID = "identical_descendants"
    static let rootPID: pid_t = 42
    static let bystanderPID: pid_t = 77
    static let childCount = 100

    static var treePIDs: Set<pid_t> {
        Set([rootPID] + (0..<childCount).map { pid_t(1_000 + $0) })
    }

    private static let cwd = "/private/project"
    private static let codexPath =
        "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
    /// An hour old, so the tree is a working agent rather than a burst of new
    /// processes: a case should open the rule it names and no other.
    private static let startedAt = Date(timeIntervalSince1970: 1_999_996_400)

    static func agentTree(children: Int) -> [ProcessSnapshot] {
        let root = process(
            pid: rootPID,
            parent: 1,
            path: codexPath,
            basename: "codex",
            cwd: cwd
        )
        return [root] + (0..<children).map { offset in
            process(
                pid: pid_t(1_000 + offset),
                parent: rootPID,
                path: "/bin/zsh",
                basename: "zsh",
                cwd: cwd
            )
        }
    }

    static let serverPID: pid_t = 43

    /// A codex window, the shared server it started, and a command the server
    /// runs under it.
    static func windowAndItsServer() -> [ProcessSnapshot] {
        agentTree(children: 0) + [
            process(pid: serverPID, parent: rootPID, path: codexPath, basename: "codex", cwd: cwd),
            process(pid: 44, parent: serverPID, path: "/bin/zsh", basename: "zsh", cwd: cwd),
        ]
    }

    static func treeAndABystander() -> [ProcessSnapshot] {
        agentTree(children: childCount) + [
            process(
                pid: bystanderPID,
                parent: 1,
                path: "/bin/zsh",
                basename: "zsh",
                cwd: "/private/somewhere-else"
            ),
        ]
    }

    private static func process(
        pid: pid_t,
        parent: pid_t,
        path: String,
        basename: String,
        cwd: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(startedAt.timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: parent,
            resolvedExecutablePath: path,
            cwd: cwd,
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename
        )
    }
}

/// Codex's shared server at one pid, and a session at every other.
private struct SharedServerClassifier: EphemeralArgumentClassifying {
    let pid: pid_t

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(
            vendor: nil, invocation: identity.pid == pid ? .sharedServer : .session
        )
    }
}
