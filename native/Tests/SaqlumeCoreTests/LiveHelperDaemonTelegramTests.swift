import Foundation
import XCTest
@testable import SaqlumeCore

final class LiveHelperDaemonTelegramTests: XCTestCase {
    /// Telegram configured, monitoring off: these cases are about ownership of the
    /// channel, and a rule firing underneath them would only add noise. The cases
    /// that need rules turn monitoring on themselves.
    private static let settings = Settings(
        sleepMode: .off,
        monitoringEnabled: false,
        telegramEnabled: true
    )

    /// Turning the channel off is not a licence to forget everything else.
    ///
    /// This rebuilt the settings from the four flags it could name and dropped the
    /// rest on the floor — and it writes the result to disk. The path runs when a
    /// token change fails and the old ownership cannot be restored, so an owner who
    /// had moved a rule to `high` would silently find every rule back at `medium`.
    func testDisablingTelegramKeepsEverySettingItDidNotTouch() {
        let settings = Settings(
            sleepMode: .always,
            monitoringEnabled: false,
            telegramEnabled: true,
            updateChecksEnabled: true,
            language: .ru,
            ruleSensitivities: ["stuck_process": .high]
        )

        let disabled = LiveHelperDaemon.withTelegramEnabled(false, from: settings)

        XCTAssertFalse(disabled.telegramEnabled)
        XCTAssertEqual(disabled.sleepMode, .always)
        XCTAssertFalse(disabled.monitoringEnabled)
        XCTAssertTrue(disabled.updateChecksEnabled)
        XCTAssertEqual(disabled.language, .ru)
        XCTAssertEqual(disabled.ruleSensitivities, ["stuck_process": .high])
    }

    func testDurableRuleTransitionIsAcknowledgedOnlyAfterLiveTelegramOwnershipAcceptsIt() async throws {
        let fixture = try DaemonFixture(
            settings: Self.settings,
            host: FixtureHostConditions(memoryPressure: .warning)
        )
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        _ = try await runtime.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            telegramEnabled: true
        )), context: .inProcess)
        fixture.events.reset()

        await runtime.daemon.runSamplingCycle()
        let accepted = await fixture.events.waitForPrefix("session:100000:old-token:accept:opened")

        XCTAssertTrue(accepted)
        // The delivery event is recorded inside accept, and the acknowledgement is
        // written after it returns, so reading the table right away is a race.
        let drained = await fixture.drainedOutbox()
        XCTAssertTrue(drained)
        await runtime.runtime.shutdown()
    }

    func testSustainedIncidentNotifiesOnceWhileItsCooldownHolds() async throws {
        let fixture = try DaemonFixture(
            settings: Self.settings,
            host: FixtureHostConditions(memoryPressure: .warning)
        )
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:token")
        _ = try await runtime.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            telegramEnabled: true
        )), context: .inProcess)
        fixture.events.reset()

        // The rule drain runs on its own task after the cycle, so an empty outbox
        // straight after the first cycle means «not evaluated yet» as readily as
        // «delivered». The incident and its delivery are what say the first cycle
        // has been heard; only then do the cycles that must add nothing begin.
        await runtime.daemon.runSamplingCycle()
        let opened = await fixture.waitForIncident(ruleID: "memory_pressure")
        let delivered = await fixture.events.waitForContaining(":accept:opened:")
        for _ in 0..<4 {
            await runtime.daemon.runSamplingCycle()
        }
        let drained = await fixture.drainedOutbox()

        let deliveries = fixture.events.values().filter { $0.contains(":accept:") }
        let openings = deliveries.filter { $0.contains(":accept:opened:") }
        let repeats = deliveries.filter { $0.contains(":accept:updated:") }
        XCTAssertTrue(opened)
        XCTAssertTrue(delivered)
        XCTAssertTrue(drained)
        // One condition holds across five cycles, so it is announced once. This
        // expected two while the fixture also left a gibibyte of disk free, which
        // opened the disk rule underneath the one the case is about.
        XCTAssertEqual(openings.count, 1)
        XCTAssertEqual(repeats, [])
        XCTAssertEqual(deliveries.count, openings.count)
        await runtime.runtime.shutdown()
    }

    func testOutboxDrainsWhileTelegramRefusesEveryTransition() async throws {
        let fixture = try DaemonFixture(
            settings: Self.settings,
            host: FixtureHostConditions(memoryPressure: .warning)
        )
        defer { fixture.remove() }
        fixture.telegram.failAccept(token: "100000:token")
        let runtime = try await fixture.start(token: "100000:token")
        _ = try await runtime.daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            telegramEnabled: true
        )), context: .inProcess)
        fixture.events.reset()

        for _ in 0..<3 {
            await runtime.daemon.runSamplingCycle()
        }
        // An empty outbox before the channel has refused anything is a drain that
        // has not run yet, not one that let go: wait for the refusal first.
        let opened = await fixture.waitForIncident(ruleID: "memory_pressure")
        let refused = await fixture.events.waitForContaining(":accept-failed:")
        let drained = await fixture.drainedOutbox()

        let pending = await fixture.outboxCount()
        let delivered = fixture.events.values().filter { $0.contains(":accept:") }
        let refusals = fixture.events.values().filter { $0.contains(":accept-failed:") }
        XCTAssertTrue(opened)
        XCTAssertTrue(refused)
        XCTAssertTrue(drained)
        XCTAssertEqual(pending, 0)
        XCTAssertEqual(delivered, [])
        XCTAssertGreaterThan(refusals.count, 0)
        await runtime.runtime.shutdown()
    }

    func testOutboxDrainsWhileTelegramOwnershipNeverStarted() async throws {
        let fixture = try DaemonFixture(
            settings: Self.settings,
            host: FixtureHostConditions(memoryPressure: .warning)
        )
        defer { fixture.remove() }
        fixture.telegram.failStart(token: "100000:token")
        try JSONEncoder().encode(Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            telegramEnabled: true
        )).write(to: fixture.root.appendingPathComponent("settings.json"), options: [.atomic])
        let runtime = try await fixture.start(token: "100000:token")
        fixture.events.reset()

        for _ in 0..<3 {
            await runtime.daemon.runSamplingCycle()
        }
        // No channel means no delivery event to wait for; the incident row is the
        // one sign that the drain has evaluated and had something to let go of.
        let opened = await fixture.waitForIncident(ruleID: "memory_pressure")
        let drained = await fixture.drainedOutbox()

        XCTAssertTrue(opened)
        XCTAssertTrue(drained)
        XCTAssertEqual(fixture.events.values().filter { $0.contains(":accept:") }, [])
        await runtime.runtime.shutdown()
    }

    func testSessionStartedAfterTheStageFailedIsStillStoppedOnShutdown() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        fixture.telegram.failStart(token: "100000:unusable-token")
        let runtime = try await fixture.start(token: "100000:unusable-token")
        _ = try await runtime.daemon.handle(.setTelegramToken("200000:working-token"))
        fixture.events.reset()

        await runtime.runtime.shutdown()

        XCTAssertEqual(
            fixture.events.values().filter { $0.hasPrefix("session:") },
            [
                "session:200000:working-token:stop-input",
                "session:200000:working-token:flush",
                "session:200000:working-token:shutdown",
            ]
        )
    }

    /// A channel waiting for the wallet to open stays on when another
    /// setting changes, and starts once the wallet opens (task 109).
    func testAChannelWaitingForALockedStoreStaysOnThroughAnotherSetting() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        fixture.credentials.refuse(.locked)
        let runtime = try await fixture.start(token: "100000:token")
        XCTAssertTrue(try savedTelegramEnabled(fixture))

        _ = try await runtime.daemon.handle(
            .updateSettings(Settings(sleepMode: .always, monitoringEnabled: false, telegramEnabled: true)),
            context: .inProcess)

        XCTAssertTrue(try savedTelegramEnabled(fixture))
        fixture.credentials.refuse(nil)
        await runtime.daemon.retryTelegramWhileStoreLocked()
        XCTAssertEqual(
            fixture.events.values().filter { $0.hasPrefix("factory:") }, ["factory:100000:token"])
        await runtime.runtime.shutdown()
    }

    /// Switching the channel on while the wallet is locked says so, and
    /// leaves it on for the wallet to open.
    func testTurningTheChannelOnWithALockedStoreSaysSoAndStaysOn() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        try JSONEncoder().encode(Settings(sleepMode: .off, monitoringEnabled: false, telegramEnabled: false))
            .write(to: fixture.root.appendingPathComponent("settings.json"), options: [.atomic])
        let runtime = try await fixture.start(token: "100000:token")
        fixture.credentials.refuse(.locked)

        do {
            _ = try await runtime.daemon.handle(
                .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false, telegramEnabled: true)),
                context: .inProcess)
            XCTFail("a locked store is said")
        } catch {
            XCTAssertEqual(error as? KeychainStoreError, .locked)
        }
        XCTAssertTrue(try savedTelegramEnabled(fixture))
        await runtime.runtime.shutdown()
    }

    private func savedTelegramEnabled(_ fixture: DaemonFixture) throws -> Bool {
        let data = try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        return try JSONDecoder().decode(Settings.self, from: data).telegramEnabled
    }

    /// No code is handed out for a chat the store could not keep.
    func testBindingWithALockedStoreIsRefused() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:token")
        for refusal in [KeychainStoreError.locked, .unavailable] {
            fixture.credentials.refuse(refusal)
            do {
                _ = try await runtime.daemon.handle(.beginBinding, context: .inProcess)
                XCTFail("no code with the store \(refusal)")
            } catch {
                XCTAssertEqual(error as? KeychainStoreError, refusal)
            }
        }
        await runtime.runtime.shutdown()
    }

    func testConcurrentTelegramEnablesCreateOnlyOneSession() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        try JSONEncoder().encode(Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            telegramEnabled: false
        )).write(to: fixture.root.appendingPathComponent("settings.json"), options: [.atomic])
        let runtime = try await fixture.start(token: "100000:token")
        fixture.events.reset()
        let enable = Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            telegramEnabled: true
        )

        async let first = runtime.daemon.handle(.updateSettings(enable), context: .inProcess)
        async let second = runtime.daemon.handle(.updateSettings(enable), context: .inProcess)
        _ = try await (first, second)

        XCTAssertEqual(
            fixture.events.values().filter { $0.hasPrefix("factory:") },
            ["factory:100000:token"]
        )
        await runtime.runtime.shutdown()
    }

    /// A stop that comes while the session starts finds it: the daemon puts
    /// the session in place before the start, not after, and does not put
    /// back one stopped meanwhile (task 438).
    func testAStopWhileTheSessionStartsStopsIt() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        try JSONEncoder().encode(Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            telegramEnabled: false
        )).write(to: fixture.root.appendingPathComponent("settings.json"), options: [.atomic])
        let runtime = try await fixture.start(token: "100000:token")
        fixture.telegram.duringStart(token: "100000:token") { [daemon = runtime.daemon] in
            await daemon.shutdownTelegramOwnership()
        }
        fixture.events.reset()

        _ = try await runtime.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false, telegramEnabled: true)),
            context: .inProcess
        )

        XCTAssertEqual(
            fixture.events.values().filter { $0.hasPrefix("session:") },
            ["session:100000:token:shutdown", "session:100000:token:start"],
            "the stop that came while the session started did not find it"
        )
        let left = await runtime.daemon.telegramSession
        XCTAssertNil(left, "a session stopped while it started was put back")
        await runtime.runtime.shutdown()
    }

    func testReplacingTheBotResetsTheUpdateOffsetOfTheOldOne() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        let connection = try SQLiteConnection(
            at: fixture.root.appendingPathComponent("saqlume.sqlite3")
        )
        try await connection.execute(
            """
            INSERT INTO settings (key, value, updated_at) VALUES (?, ?, 0)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """,
            parameters: [
                .text(SQLiteTelegramStateStore.offsetSettingsKey),
                .text(#"{"version":1,"nextOffset":900500}"#),
            ]
        )

        _ = try await runtime.daemon.handle(.setTelegramToken("200000:new-token"))

        let stored = try await connection.textScalar(
            "SELECT value FROM settings WHERE key = ?",
            parameters: [.text(SQLiteTelegramStateStore.offsetSettingsKey)]
        )
        await connection.close()
        XCTAssertFalse(stored?.contains("900500") ?? true, "\(stored ?? "nil")")
        await runtime.runtime.shutdown()
    }

    func testTokenReplacementStopsOldOwnershipAndStartsValidatedNewOwnership() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")

        _ = try await runtime.daemon.handle(.setTelegramToken("200000:new-token"))

        XCTAssertEqual(try fixture.credentials.token(), "200000:new-token")
        XCTAssertEqual(fixture.telegram.activeTokens(), ["200000:new-token"])
        // The sampling loop drives the sleep controller on its own schedule, so a
        // "sleep:off" can land anywhere in this log. The subject here is the order
        // of the ownership transition, not what else the daemon was doing.
        XCTAssertEqual(fixture.events.values().filter { !$0.hasPrefix("sleep:") }, [
            "factory:100000:old-token",
            "session:100000:old-token:start",
            "factory:200000:new-token",
            "session:100000:old-token:stop-input",
            "session:100000:old-token:flush",
            "session:100000:old-token:shutdown",
            "credential:set:200000:new-token",
            "session:200000:new-token:start",
        ])
        await runtime.runtime.shutdown()
    }

    func testFailedTokenReplacementRestoresOldLiveOwnershipAndSecret() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        fixture.telegram.failStart(token: "200000:rejected-token")
        let runtime = try await fixture.start(token: "100000:old-token")

        try await assertThrowsAsync {
            _ = try await runtime.daemon.handle(.setTelegramToken("200000:rejected-token"))
        }

        XCTAssertEqual(try fixture.credentials.token(), "100000:old-token")
        XCTAssertEqual(fixture.telegram.activeTokens(), ["100000:old-token"])
        let events = fixture.events.values()
        let failedStart = try XCTUnwrap(events.lastIndex {
            $0 == "session:200000:rejected-token:start-failed"
        })
        XCTAssertTrue(events[..<failedStart].contains("session:100000:old-token:shutdown"))
        XCTAssertTrue(events[failedStart...].contains("credential:set:100000:old-token"))
        XCTAssertTrue(events[failedStart...].contains("session:100000:old-token:start"))
        await runtime.runtime.shutdown()
    }

    /// The hooks go first (task 110): a secret store that refuses must not
    /// leave them standing.
    func testRemoveIntegrationsStopsTelegramBeforeRemovingSecretsAndDisablesSetting() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        fixture.events.reset()

        _ = try await runtime.daemon.handle(.removeIntegrations)

        XCTAssertNil(try fixture.credentials.token())
        let remainingBinding = try await fixture.credentials.binding()
        XCTAssertNil(remainingBinding)
        XCTAssertEqual(fixture.telegram.activeTokens(), [])
        let settingsData = try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        XCTAssertFalse(try JSONDecoder().decode(Settings.self, from: settingsData).telegramEnabled)
        // The sleep controller reconciles on its own schedule; this test is about the
        // order of the removal steps, not about when sleep was applied.
        XCTAssertEqual(fixture.events.values().filter { !$0.hasPrefix("sleep:") }, [
            "hook:remove:codex",
            "hook:remove:claude",
            "hook:remove:agy",
            "session:100000:old-token:stop-input",
            "session:100000:old-token:flush",
            "session:100000:old-token:shutdown",
            "credential:remove-token",
            "credential:remove-binding",
        ])
        await runtime.runtime.shutdown()
    }

    /// A locked store (task 110): the hooks come off, the channel is written
    /// off unread, and the answer says a token may be left — whether or not
    /// the channel was on, as a locked store tells nothing of what is in it.
    func testALockedStoreLeavesNoHookAndSaysATokenMayBeLeft() async throws {
        for settings in [Self.settings, Settings(sleepMode: .off, monitoringEnabled: true, telegramEnabled: false)] {
            let fixture = try DaemonFixture(settings: settings, installedVendors: [.codex, .claude])
            defer { fixture.remove() }
            let runtime = try await fixture.start(token: "100000:old-token")
            fixture.credentials.refuse(.locked)

            let response = try await runtime.daemon.handle(.removeIntegrations)

            XCTAssertEqual(response.payload["telegram_left"], .string("locked"))
            XCTAssertEqual(fixture.hookEditor.installed(), [])
            fixture.credentials.refuse(nil)
            let settingsData = try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
            XCTAssertFalse(try JSONDecoder().decode(Settings.self, from: settingsData).telegramEnabled)
            await runtime.runtime.shutdown()
        }
    }

    /// No store at all: said only when the channel was on.
    func testNoStoreIsSaidOnlyWhenTheChannelWasOn() async throws {
        for (settings, said): (Settings, JSONValue?) in [(Self.settings, .string("unavailable")), (Settings(sleepMode: .off, monitoringEnabled: true, telegramEnabled: false), nil)] {
            let fixture = try DaemonFixture(settings: settings, installedVendors: [.codex])
            defer { fixture.remove() }
            let runtime = try await fixture.start()
            fixture.credentials.refuse(.unavailable)

            let response = try await runtime.daemon.handle(.removeIntegrations)

            XCTAssertEqual(response.payload["telegram_left"], said)
            XCTAssertEqual(fixture.hookEditor.installed(), [])
            await runtime.runtime.shutdown()
        }
    }

    func testAnOpenStoreLeavesNothingToSay() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")

        let response = try await runtime.daemon.handle(.removeIntegrations)

        XCTAssertNil(response.payload["telegram_left"])
        await runtime.runtime.shutdown()
    }

    func testDisablePersistenceFailureRestoresOldLiveTelegramOwnership() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        try FileManager.default.removeItem(
            at: fixture.root.appendingPathComponent("settings.json")
        )
        try FileManager.default.createDirectory(
            at: fixture.root.appendingPathComponent("settings.json"),
            withIntermediateDirectories: false
        )
        fixture.events.reset()

        try await assertThrowsAsync {
            _ = try await runtime.daemon.handle(.updateSettings(Settings(
                sleepMode: .off,
                monitoringEnabled: false,
                telegramEnabled: false
            )), context: .inProcess)
        }

        XCTAssertEqual(try fixture.credentials.token(), "100000:old-token")
        XCTAssertEqual(fixture.telegram.activeTokens(), ["100000:old-token"])
        XCTAssertEqual(fixture.events.values(), [
            "session:100000:old-token:stop-input",
            "session:100000:old-token:flush",
            "session:100000:old-token:shutdown",
            "credential:set:100000:old-token",
            "factory:100000:old-token",
            "session:100000:old-token:start",
        ])
        await runtime.runtime.shutdown()
    }

    /// The owner's sections are written on their own routes, and a whole write
    /// carries them as the helper has them. Turning the channel off waits for
    /// the bot to let go, and a section made in the panel in that wait has to
    /// outlive the write that began before it.
    func testASectionMadeWhileTheChannelIsGivenUpOutlivesTheDisable() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        let daemon = runtime.daemon
        let regress = AgentSectionChoice(id: "s1", folder: "~/d/tez", name: "регресс")
        fixture.telegram.duringFlush(token: "100000:old-token") {
            _ = try? await daemon.handle(.setAgentSection(regress))
            _ = try? await daemon.handle(.setSectionOrder(names: ["agents_section:s1"]))
        }

        _ = try await daemon.handle(.updateSettings(Settings(
            sleepMode: .off,
            monitoringEnabled: false,
            telegramEnabled: false
        )), context: .inProcess)

        let stored = try JSONDecoder().decode(
            Settings.self,
            from: try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertFalse(stored.telegramEnabled)
        XCTAssertEqual(stored.agentSections, [regress])
        XCTAssertEqual(stored.sectionOrder, ["agents_section:s1"])
        await runtime.runtime.shutdown()
    }

    /// Giving up the channel flushes what the session already accepted. When that
    /// flush fails there is nothing left to flush it with, so ownership is dropped
    /// and the failure travels — the settings on disk must not say the channel is
    /// off while a live session is still holding it.
    func testAFlushThatFailsWhileGivingUpTheChannelPutsTheOldSessionBack() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        fixture.telegram.failFlush(token: "100000:old-token")
        fixture.events.reset()

        try await assertThrowsAsync {
            _ = try await runtime.daemon.handle(.updateSettings(Settings(
                sleepMode: .off,
                monitoringEnabled: false,
                telegramEnabled: false
            )), context: .inProcess)
        }

        XCTAssertEqual(fixture.telegram.activeTokens(), ["100000:old-token"])
        let stored = try JSONDecoder().decode(
            Settings.self,
            from: try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertTrue(stored.telegramEnabled, "the channel was written off while still held")
        let events = fixture.events.values()
        XCTAssertTrue(events.contains("session:100000:old-token:flush-failed"))
        XCTAssertTrue(events.contains("session:100000:old-token:shutdown"))
        XCTAssertTrue(events.contains("session:100000:old-token:start"))
        await runtime.runtime.shutdown()
    }

    /// Both halves failing is the case with nowhere to hide: the channel cannot be
    /// given up and cannot be put back. Leaving the setting on would promise
    /// delivery through a session that does not exist, so it is turned off and the
    /// owner is told the transition itself failed.
    func testAChannelThatCanNeitherBeGivenUpNorRestoredIsTurnedOff() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        fixture.telegram.failFlush(token: "100000:old-token")
        fixture.telegram.failStart(token: "100000:old-token")
        fixture.events.reset()

        do {
            _ = try await runtime.daemon.handle(.updateSettings(Settings(
                sleepMode: .off,
                monitoringEnabled: false,
                telegramEnabled: false
            )), context: .inProcess)
            XCTFail("Expected the transition to be reported as failed")
        } catch {
            XCTAssertEqual(error as? LiveHelperDaemonError, .telegramTransitionFailed)
        }

        XCTAssertEqual(fixture.telegram.activeTokens(), [])
        let stored = try JSONDecoder().decode(
            Settings.self,
            from: try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertFalse(stored.telegramEnabled)
        await runtime.runtime.shutdown()
    }

    /// The secret can be gone before the replacement is tried — the owner can delete
    /// it in Keychain Access, and nothing tells Saqlume. With no old token to go back
    /// to and a new one that will not start, there is no working channel to leave the
    /// setting on for.
    func testANewTokenThatFailsWithNoOldOneToReturnToTurnsTheChannelOff() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        fixture.telegram.failStart(token: "200000:rejected-token")
        try fixture.credentials.removeToken()
        fixture.events.reset()

        do {
            _ = try await runtime.daemon.handle(.setTelegramToken("200000:rejected-token"))
            XCTFail("Expected the replacement to be reported as failed")
        } catch {
            XCTAssertEqual(error as? LiveHelperDaemonError, .telegramTransitionFailed)
        }

        XCTAssertNil(
            try fixture.credentials.token(),
            "a token that never started was left behind as the live one"
        )
        XCTAssertEqual(fixture.telegram.activeTokens(), [])
        let stored = try JSONDecoder().decode(
            Settings.self,
            from: try Data(contentsOf: fixture.root.appendingPathComponent("settings.json"))
        )
        XCTAssertFalse(stored.telegramEnabled)
        await runtime.runtime.shutdown()
    }

    /// A settings write whose channel fails to start still republishes: the window
    /// sees the channel off and the rest of what it sent, and the tracker's workflow
    /// mark noticed on the way, now rather than on the next publish (the deferred
    /// item of task 9 of the tracker stages plan).
    func testASettingsWriteWhoseChannelFailsToStartStillRepublishes() async throws {
        // Monitoring on: a cycle publishes the snapshot the write republishes.
        let fixture = try DaemonFixture(settings: Settings(sleepMode: .off))
        defer { fixture.remove() }
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        let before = await running.daemon.shared.snapshot()
        XCTAssertEqual(before?.settings.theme, .system)

        do {
            _ = try await running.daemon.handle(
                .updateSettings(Settings(sleepMode: .off, telegramEnabled: true, theme: .dark)),
                context: .inProcess)
            XCTFail("the channel started with no token")
        } catch {
            XCTAssertEqual(error as? LiveHelperDaemonError, .telegramTokenMissing)
        }

        let published = await running.daemon.shared.snapshot()?.settings
        XCTAssertEqual(published?.theme, .dark)
        XCTAssertEqual(published?.telegramEnabled, false)
        await running.runtime.shutdown()
    }

    /// Every other case hands the daemon a session rather than letting it build one,
    /// so the composition that actually runs in production — API, delivery queue,
    /// command router, poller, and the stop coordinator the buttons need — is only
    /// exercised here. Nothing reaches the network: building a session is not
    /// starting one.
    func testTheDaemonComposesAWorkingSessionOutOfNothingButAToken() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: false),
            composesItsOwnTelegramSessions: true
        )
        defer { fixture.remove() }
        let runtime = try await fixture.start()
        let persistence = try await runtime.daemon.requireStore().persistence

        let session = try await runtime.daemon.makeTelegramSession(
            token: "123456:fixture-token-for-the-composed-session",
            persistence: persistence
        )

        XCTAssertTrue(
            session is DefaultLiveTelegramRuntimeSession,
            "the daemon handed back something other than the session it runs in production"
        )
        // Throws if the stop buttons a composed session draws would have had nothing
        // behind them.
        _ = try await runtime.daemon.requireStopCoordinator()
        await runtime.runtime.shutdown()
    }

    func testAnEnabledChannelWithNoSessionKeepsTheTransitionAndSaysSo() async throws {
        // Enabled with nothing to announce through is a failure to report, not a
        // reason to stay quiet: the outbox row must survive for the next attempt.
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .off,
                monitoringEnabled: true,
                telegramEnabled: true
            ),
            host: FixtureHostConditions(memoryPressure: .warning)
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let opened = await fixture.waitForIncident(ruleID: "memory_pressure")
        await running.runtime.shutdown()

        XCTAssertTrue(opened)
        XCTAssertEqual(fixture.events.values().filter { $0.contains(":accept:") }, [])
        let log = try String(
            contentsOf: fixture.root.appendingPathComponent("logs/saqlume.log"),
            encoding: .utf8
        )
        XCTAssertTrue(log.contains("outbox_fanout"), log)
    }

    func testProductionComponentsStopTelegramInputAndFlushBeforeSleepRelease() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let runtime = try await fixture.start(token: "100000:old-token")
        fixture.events.reset()

        await runtime.runtime.shutdown()

        // The order between these events is the case; the whole log is not. A
        // sampling cycle applies the sleep mode too, and on a machine where one
        // lands during shutdown it writes a second `sleep:off` that says nothing
        // about whether Telegram flushed first. Asserting the entire log made
        // this case pass on the machine it was written on and fail on the runner.
        let events = fixture.events.values()
        let channel = events.filter { $0.hasPrefix("session:100000:old-token:") }
        XCTAssertEqual(channel, [
            "session:100000:old-token:stop-input",
            "session:100000:old-token:flush",
            "session:100000:old-token:shutdown",
        ])
        guard let flushed = events.lastIndex(of: "session:100000:old-token:shutdown"),
              let released = events.lastIndex(of: "sleep:off") else {
            return XCTFail("shutdown neither flushed the channel nor released sleep: \(events)")
        }
        XCTAssertLessThan(
            flushed, released,
            "sleep was released before the channel had finished: \(events)"
        )
    }
}
