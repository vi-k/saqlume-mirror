import Foundation
import XCTest

@testable import SaqlumeCore

/// Stopping a tree from a phone.
///
/// It is the one destructive thing Saqlume does, reached over the one channel
/// that leaves the machine, and it had no coverage at all: what the owner is
/// shown before confirming, what happens to a challenge whose confirmation
/// could not be issued, and what each ending is called back on the phone.
final class LiveHelperDaemonTelegramStopTests: XCTestCase {
    private let owner = TelegramIdentity(chatID: 66, senderUserID: 55)

    /// The one destructive thing Saqlume does, asked in the owner's own language —
    /// buttons included. A question in Russian under a `Confirm` button would be
    /// exactly the half-translated bot this wave exists to avoid.
    func testTheStopQuestionAndItsButtonsSpeakTheSameLanguage() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                telegramEnabled: true,
                language: .ru
            ),
            processes: [StopFixtureProcesses.tree()]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)

        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        await running.runtime.shutdown()

        guard case let .confirmation(message, _, _, confirmLabel, cancelLabel) = action else {
            return XCTFail("the owner was asked to confirm nothing: \(action)")
        }
        XCTAssertTrue(message.hasPrefix("Остановить 4 процесса, занимающих "), message)
        XCTAssertEqual(confirmLabel, "Подтвердить")
        XCTAssertEqual(cancelLabel, "Отмена")
    }

    func testTheOwnerIsToldWhatWouldBeStoppedBeforeBeingAskedToConfirm() async throws {
        let fixture = try DaemonFixture(processes: [StopFixtureProcesses.tree()])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)

        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        await running.runtime.shutdown()

        guard case let .confirmation(message, confirm, cancel, confirmLabel, _) = action else {
            return XCTFail("the owner was asked to confirm nothing: \(action)")
        }
        // The count and the size are the whole point of asking: "stop this
        // session?" is not a question anyone can answer.
        XCTAssertTrue(message.hasPrefix("Stop 4 processes using "), message)
        XCTAssertEqual(confirmLabel, "Confirm")
        XCTAssertNotEqual(confirm, cancel, "one token would confirm a cancellation")
    }

    func testAStopAskedForByAStrangerIsRejectedRatherThanPrepared() async throws {
        let fixture = try DaemonFixture(processes: [StopFixtureProcesses.tree()])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()

        let action = await running.daemon.prepareTelegramStop(
            sessionID: "no-such-session",
            identity: owner
        )
        await running.runtime.shutdown()

        XCTAssertEqual(action, .message("Stop request rejected."))
    }

    /// The cancel button is not decoration: it has to release the grant, not
    /// merely say something reassuring. A second press proves it is gone.
    func testCancellingReleasesTheGrantRatherThanOnlySayingSo() async throws {
        let fixture = try DaemonFixture(processes: [StopFixtureProcesses.tree()])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)
        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        guard case let .confirmation(_, confirm, cancel, _, _) = action else {
            await running.runtime.shutdown()
            return XCTFail("nothing was offered to cancel: \(action)")
        }

        let cancelled = await running.daemon.handleTelegramStopCallback(
            data: cancel,
            identity: owner
        )
        let cancelledTwice = await running.daemon.handleTelegramStopCallback(
            data: cancel,
            identity: owner
        )
        let confirmedAfterCancelling = await running.daemon.handleTelegramStopCallback(
            data: confirm,
            identity: owner
        )
        let signalled = fixture.stopSignals.signalledPIDs()
        await running.runtime.shutdown()

        XCTAssertEqual(cancelled, "Stop cancelled.")
        XCTAssertNil(cancelledTwice, "the cancel token worked twice")
        XCTAssertNotEqual(
            confirmedAfterCancelling, "Stop completed: 4 processes exited.",
            "a cancelled stop was still confirmable"
        )
        XCTAssertEqual(signalled, [], "a cancelled stop signalled something anyway")
    }

    func testConfirmingFromThePhoneStopsTheTreeAndSaysHowManyLeft() async throws {
        let fixture = try DaemonFixture(processes: [StopFixtureProcesses.tree()])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)
        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        guard case let .confirmation(_, confirm, _, _, _) = action else {
            await running.runtime.shutdown()
            return XCTFail("nothing was offered to confirm: \(action)")
        }

        let answer = await running.daemon.handleTelegramStopCallback(
            data: confirm,
            identity: owner
        )
        let reused = await running.daemon.handleTelegramStopCallback(
            data: confirm,
            identity: owner
        )
        let signalled = fixture.stopSignals.signalledPIDs()
        await running.runtime.shutdown()

        XCTAssertEqual(answer, "Stop completed: 4 processes exited.")
        // One grant, one stop. A token that still works is a second stop nobody
        // asked for.
        XCTAssertNil(reused, "the confirmation token stopped the tree twice")
        // One signal, not four: the tree shares the root's process group, and
        // taking the group takes all of it. Signalling each PID as well would be
        // four chances to hit something that had already gone and been replaced.
        XCTAssertEqual(signalled, [42])
    }

    /// The token is bound to who it was issued for. Another chat holding it is
    /// not the owner.
    func testAConfirmationIssuedForTheOwnerDoesNothingForAnotherChat() async throws {
        let fixture = try DaemonFixture(processes: [StopFixtureProcesses.tree()])
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)
        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        guard case let .confirmation(_, confirm, _, _, _) = action else {
            await running.runtime.shutdown()
            return XCTFail("nothing was offered to confirm: \(action)")
        }

        let answer = await running.daemon.handleTelegramStopCallback(
            data: confirm,
            identity: TelegramIdentity(chatID: 999, senderUserID: 111)
        )
        let signalled = fixture.stopSignals.signalledPIDs()
        await running.runtime.shutdown()

        XCTAssertNil(answer)
        XCTAssertEqual(signalled, [], "someone else's confirmation stopped the tree")
    }

    /// A stop reports what happened, not what was asked for. A tree that outlives
    /// every signal is the case where those two differ, and calling it completed
    /// would tell the owner from their phone that a runaway agent is gone when it
    /// is still running.
    func testATreeThatOutlivesEverySignalIsReportedAsPartial() async throws {
        let fixture = try DaemonFixture(
            processes: [StopFixtureProcesses.tree()],
            signalsRetireProcesses: false
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)
        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        guard case let .confirmation(_, confirm, _, _, _) = action else {
            await running.runtime.shutdown()
            return XCTFail("nothing was offered to confirm: \(action)")
        }

        let answer = await running.daemon.handleTelegramStopCallback(
            data: confirm,
            identity: owner
        )
        await running.runtime.shutdown()

        XCTAssertEqual(answer, "Stop partial: 0 exited, 4 remain.")
    }

    /// A grant that cannot be turned into buttons must be handed back. Left
    /// reserved, it would hold the session against every later attempt while the
    /// owner has nothing to press.
    ///
    /// The reachable way in: the buttons are stamped against the real clock, so a
    /// daemon whose own clock is behind it offers a grant that has already run out.
    func testAConfirmationThatCannotBeIssuedGivesTheGrantBack() async throws {
        let past = Date(timeIntervalSince1970: 1_600_000_000)
        let fixture = try DaemonFixture(
            clock: FixtureClock(past),
            processes: [StopFixtureProcesses.tree(startedAt: past.addingTimeInterval(-3_600))]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let sessionID = try await firstSessionID(of: running)

        let action = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        let again = await running.daemon.prepareTelegramStop(
            sessionID: sessionID,
            identity: owner
        )
        let signalled = fixture.stopSignals.signalledPIDs()
        await running.runtime.shutdown()

        XCTAssertEqual(action, .message("Unable to prepare a stop confirmation."))
        XCTAssertEqual(
            again,
            .message("Unable to prepare a stop confirmation."),
            "the first grant was still holding the session"
        )
        XCTAssertEqual(signalled, [], "a stop nobody could confirm signalled something")
    }

    private func firstSessionID(of running: RunningDaemon) async throws -> String {
        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        return try XCTUnwrap(snapshot.agents.first).id
    }

}

private enum StopFixtureProcesses {
    static func tree(
        startedAt started: Date = Date(timeIntervalSince1970: 1_999_996_400)
    ) -> [ProcessSnapshot] {
        let root = process(pid: 42, parent: 1, path: codexPath, basename: "codex", at: started)
        let children = (0..<3).map { offset in
            process(
                pid: pid_t(1_000 + offset),
                parent: 42,
                path: "/bin/zsh",
                basename: "zsh",
                at: started
            )
        }
        return [root] + children
    }

    private static let codexPath =
        "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"

    private static func process(
        pid: pid_t,
        parent: pid_t,
        path: String,
        basename: String,
        at started: Date
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(started.timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: parent,
            resolvedExecutablePath: path,
            cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename
        )
    }
}
