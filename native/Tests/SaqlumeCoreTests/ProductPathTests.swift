import Foundation
import XCTest
@testable import SaqlumeCore

/// The path the product exists for: a real sampling cycle, the rule that reads it,
/// the incident it opens, the durable outbox, and the notification that leaves the
/// machine.
///
/// The suite was thick at the unit and component layers and thin exactly here — the
/// end-to-end cases did not cover the product path, and four rules could not fire at
/// all while every test was green. The completeness assertion below is the guard
/// against that recurring: a rule shipped without an end-to-end scenario fails this
/// test rather than waiting for a review to notice.
final class ProductPathTests: XCTestCase {
    func testEveryShippedRuleReachesTelegramThroughTheWholePipeline() async throws {
        XCTAssertEqual(
            Set(ProductPathScenario.all.map(\.ruleID)),
            Set(DefaultRules.all.map(\.id)),
            "every shipped rule needs an end-to-end scenario here"
        )

        for scenario in ProductPathScenario.all {
            let fixture = try scenario.makeFixture()
            defer { fixture.remove() }
            let running = try await fixture.start(token: "100000:token")
            fixture.events.reset()

            try await scenario.drive(fixture, running)
            let opened = await fixture.waitForIncident(ruleID: scenario.ruleID)
            let delivered = await fixture.events.waitForContaining(":accept:opened:")
            let drained = await fixture.drainedOutbox()
            let allOpened = try await fixture.openIncidentRuleIDs()
            await running.runtime.shutdown()

            XCTAssertTrue(
                opened,
                "\(scenario.ruleID) opened no incident; opened: \(allOpened)"
            )
            if scenario.announcesItsOpening {
                XCTAssertTrue(delivered, "\(scenario.ruleID) never reached Telegram")
            } else {
                // The one rule whose opening must not travel: while its condition
                // holds, nothing can leave the machine at all, and a message
                // delivered after the trouble is over would be untrue rather than
                // late. Its all-clear is driven end to end by the case below.
                XCTAssertFalse(
                    delivered,
                    "\(scenario.ruleID) announced an opening it must keep to itself"
                )
            }
            XCTAssertTrue(drained, scenario.ruleID)
            XCTAssertEqual(
                allOpened.sorted(), ([scenario.ruleID] + scenario.alsoOpens).sorted(),
                "a scenario must trigger its own rule and only the companions it declares"
            )
        }
    }
}

extension ProductPathTests {
    /// The whole point of the network rule, driven end to end: while the names
    /// are gone nothing leaves the machine, and the one message the owner ever
    /// gets is the all-clear, after the network is back to carry it.
    ///
    /// It also proves the half that cannot be seen from inside the rule: by the
    /// time the network returns the lid is open — opening it is what brought the
    /// network back — so the cause in the sentence can only have come from the
    /// observation that opened the incident.
    func testTheNetworkRuleAnnouncesOnlyItsAllClear() async throws {
        let fixture = try DaemonFixture(
            processes: [ProductPathProcesses.agentTree(identicalChildren: 0)],
            clamshell: FixtureClamshell(closed: true),
            nameService: FixtureNameService(present: false)
        )
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")
        fixture.events.reset()

        await running.daemon.runSamplingCycle()
        let disconnectedSnapshot = await running.daemon.shared.snapshot()
        XCTAssertEqual(disconnectedSnapshot?.host.hasNameService, false)
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()
        let opened = await fixture.waitForIncident(ruleID: "network_gone")
        let announcedTheOpening = await fixture.events.waitForContaining(":accept:opened:")

        // The lid comes up, and the network with it — which is exactly the order
        // it happened in on 2026-09-07.
        fixture.clamshell.set(closed: false)
        fixture.nameService.set(present: true)
        fixture.clock.advance(by: 61)
        await running.daemon.runSamplingCycle()
        let announcedTheAllClear = await fixture.events.waitForContaining(":accept:recovered:")
        let samplingReadCount = fixture.nameService.readCount
        await running.runtime.shutdown()

        XCTAssertTrue(opened, "the incident has to exist for the panel to show it")
        XCTAssertFalse(announcedTheOpening, "the opening must never leave the machine")
        XCTAssertTrue(announcedTheAllClear, "the all-clear is the one message there is")
        XCTAssertEqual(samplingReadCount, 3)
    }

    /// A rule that keeps its all-clear off the owner's phone still has to take
    /// the row off his screen.
    ///
    /// The two are separate promises, and on 2026-09-13 they were one flag:
    /// `lid_hold_broken` closed itself in the database five seconds after
    /// opening, and the panel went on showing it for the next four hours,
    /// because the panel's list was fed from the queue for Telegram and a
    /// transition nobody announces never enters that queue. See
    /// `docs/records/2026-09-13-lid-hold-cleared-by-powerd-report.md`.
    func testAnUnannouncedAllClearStillTakesTheRowOffThePanel() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .always,
                lidHoldEnabled: true,
                monitoringEnabled: true,
                telegramEnabled: true
            ),
            processes: [ProductPathProcesses.agentTree(identicalChildren: 0)],
            clamshell: FixtureClamshell(closed: true),
            clamshellFacts: FixtureClamshellFacts(lastSleepWasClamshell: true)
        )
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")

        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        fixture.clock.sleep(for: 840)
        await running.daemon.runSamplingCycle()
        // The rule drain runs on a task of its own, so the snapshot straight
        // after a cycle is the one from before the evaluation.
        let showedTheBreak = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.incidents
                .contains { $0.ruleID == "lid_hold_broken" } ?? false
        }

        // A cycle with no sleep behind it: the hold is standing again, and the
        // rule says so in a transition it does not announce.
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: 5)
        await running.daemon.runSamplingCycle()
        let tookItBack = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.incidents.isEmpty ?? false
        }
        let leftOver = await running.daemon.shared.snapshot()?.incidents.map(\.ruleID)
        await running.runtime.shutdown()

        XCTAssertTrue(
            showedTheBreak, "the break has to show before its clearing means anything"
        )
        XCTAssertTrue(
            tookItBack,
            "the panel shows what is open, and this is not open any more: \(leftOver ?? [])"
        )
    }

    /// The charger going in survives sleep being decided again before the rules
    /// look at it.
    ///
    /// `applySleep` runs twice on every cycle — the loop decides sleep before
    /// the pass, and the pass decides it again — and the first version of this
    /// rule compared the reading with the previous one on the spot. True on the
    /// first call, false on the second, and the second is the one the rules
    /// read: the warning shipped unable to fire, and every case stayed green
    /// because `runSamplingCycle` drove `sampleOnce` alone. It drives both now,
    /// and this case adds a third decision on top for good measure.
    func testAChargerGoingInSurvivesSleepBeingDecidedAgainFirst() async throws {
        let fixture = try DaemonFixture(
            settings: Settings(
                sleepMode: .always,
                lidHoldEnabled: true,
                monitoringEnabled: true,
                telegramEnabled: true
            ),
            processes: [ProductPathProcesses.agentTree(identicalChildren: 0)],
            clamshell: FixtureClamshell(closed: true),
            battery: FixtureBattery(percent: 100, isCharging: false)
        )
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:token")

        await running.daemon.runSamplingCycle()
        fixture.battery.set(BatteryReading(
            percent: 100, isCharging: true, isOnWallPower: true
        ))
        fixture.clock.advance(by: 5)
        // The extra decisions the loop makes around a pass, before anything has
        // looked at what they derived.
        await running.daemon.applySleep(activeAgentCount: 1)
        await running.daemon.applySleep(activeAgentCount: 1)
        await running.daemon.runSamplingCycle()
        let warned = await fixture.waitForIncident(ruleID: "lid_hold_at_risk")
        await running.runtime.shutdown()

        XCTAssertTrue(
            warned,
            "the attach was derived and thrown away before the rules could read it"
        )
    }

    /// Three sessions of one project differ by nothing else the helper may look
    /// at: same vendor, same directory, often the same state. When each of them
    /// started is the one honest way to tell them apart.
    func testASnapshotSaysWhenEachSessionStarted() async throws {
        let fixture = try DaemonFixture(
            processes: [ProductPathProcesses.agentTree(identicalChildren: 0)]
        )
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        // The runtime keeps a sampling loop that sleeps for an hour between
        // cycles. A test that walks away from it leaves the whole test process
        // waiting out that hour.
        await running.runtime.shutdown()

        let snapshot = try XCTUnwrap(published)
        let session = try XCTUnwrap(snapshot.agents.first)
        XCTAssertEqual(
            session.startedAt.timeIntervalSince1970,
            ProductPathProcesses.agentStartedAt.timeIntervalSince1970,
            accuracy: 0.001,
            "the session starts when its root process did"
        )
    }

    /// The card says what a session runs on: the version the path of its root
    /// process names, and none for a path that names none.
    func testASnapshotSaysWhichVersionEachSessionRuns() async throws {
        let fixture = try DaemonFixture(processes: [ProductPathProcesses.agentTree(
            identicalChildren: 0,
            rootPath: "/Users/owner/.codex/packages/standalone/releases/0.165.0-aarch64-apple-darwin/bin/codex"
        )])
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        await running.runtime.shutdown()

        let session = try XCTUnwrap(published?.agents.first)
        XCTAssertEqual(session.cliVersion, "0.165.0")
        let wire = try ProtocolCodec.encodeDomain(session)
        XCTAssertEqual(wire["cli_version"], .string("0.165.0"))
    }

    /// A codex from npm names its version in its package's `package.json`
    /// only, and the snapshot carries that one.
    func testASnapshotSaysWhichVersionACodexFromNpmRuns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("npm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent(
            "lib/node_modules/@openai/codex/node_modules/@openai/codex-darwin-arm64"
        )
        let bin = package.appendingPathComponent("vendor/aarch64-apple-darwin/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data(#"{"version": "0.166.0-darwin-arm64"}"#.utf8)
            .write(to: package.appendingPathComponent("package.json"))
        let fixture = try DaemonFixture(processes: [ProductPathProcesses.agentTree(
            identicalChildren: 0,
            rootPath: bin.appendingPathComponent("codex").path
        )])
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        await running.runtime.shutdown()

        XCTAssertEqual(try XCTUnwrap(published?.agents.first).cliVersion, "0.166.0")
    }

    /// Nor a package that names one: the fixture's own npm path would read the
    /// `package.json` of a codex this Mac has installed.
    func testASessionWhosePathNamesNoVersionHasNone() async throws {
        let fixture = try DaemonFixture(processes: [ProductPathProcesses.agentTree(
            identicalChildren: 0,
            rootPath: FileManager.default.temporaryDirectory
                .appendingPathComponent("npm-\(UUID().uuidString)/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex")
                .path
        )])
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        let published = await running.daemon.shared.snapshot()
        await running.runtime.shutdown()

        XCTAssertNil(try XCTUnwrap(published?.agents.first).cliVersion)
    }


    /// The threshold the loop rule uses is one fully busy core, not a share of the
    /// machine, so the same spinning process must be reported on a small machine and
    /// a large one alike. Expressed as a share it was seventy percent, which on a
    /// fourteen-core machine is ten busy cores: unreachable by one looping process.
    func testALoopingAgentIsReportedWhateverTheMachineHasCores() async throws {
        for cores in [4, 14] {
            let fixture = try DaemonFixture(
                processes: [ProductPathProcesses.agentTree(
                    identicalChildren: 0,
                    rootCPUPercent: MachineCPUShare(
                        cores: CoreEquivalents(cores: 1.2),
                        processorCount: cores
                    )
                )],
                processorCount: cores
            )
            defer { fixture.remove() }
            let running = try await fixture.start(token: "100000:token")

            try await ProductPathScenario.loop.drive(fixture, running)
            let opened = await fixture.waitForIncident(ruleID: "suspected_agent_loop")
            await running.runtime.shutdown()

            XCTAssertTrue(opened, "\(cores) cores: one busy core went unreported")
        }
    }

    /// The sentence the pool's incident is recorded with names the program
    /// the census found, by distinct terminals: the two `tmux` share one, so
    /// three terminals in two processes, and `zsh` with one is not named.
    func testThePoolIncidentNamesTheProgramHoldingTheMostTerminals() async throws {
        let fixture = try ProductPathScenario.ptyPool.makeFixture()
        defer { fixture.remove() }
        let running = try await fixture.start()

        try await ProductPathScenario.ptyPool.drive(fixture, running)
        let opened = await fixture.waitForIncident(ruleID: "pty_pool_low")
        await running.runtime.shutdown()

        let connection = try SQLiteConnection(at: fixture.databaseURL)
        let messages = try await connection.rows(
            "SELECT message, severity FROM incidents WHERE rule_id = 'pty_pool_low'"
        ).compactMap { row -> String? in
            guard case let .text(message)? = row["message"],
                  case let .text(severity)? = row["severity"] else { return nil }
            return "\(severity): \(message)"
        }
        await connection.close()

        XCTAssertTrue(opened)
        XCTAssertEqual(messages, [
            "critical: 500 of 511 pseudo-terminals in use (98%); "
                + "tmux holds the most: 3 in 2 processes",
        ])
    }

    /// The census lists every descriptor of every process, so an ordinary
    /// pool — far under the mark an incident stays open at — never asks it.
    /// The same processes and descriptors as the case above; only the pool
    /// is the machine's usual one.
    func testAnOrdinaryPoolIsNeverWalkedForItsHolders() async throws {
        let fixture = try DaemonFixture(
            processes: [ProductPathProcesses.terminalHolders()]
        )
        fixture.openFiles.set(ProductPathProcesses.terminalsByPID)
        defer { fixture.remove() }
        let running = try await fixture.start()

        await running.daemon.runSamplingCycle()
        await running.daemon.runSamplingCycle()
        await running.runtime.shutdown()

        let opened = try await fixture.openIncidentRuleIDs()
        XCTAssertEqual(fixture.openFiles.askedCount, 0)
        XCTAssertFalse(opened.contains("pty_pool_low"), "\(opened)")
    }

    /// The language is decided in three places that never meet: the setting the
    /// owner moved, the preference the machine reports, and the fan-out that
    /// composes the notification. Every part is covered on its own; this is the
    /// only case that watches a choice travel the whole way and come out at the
    /// far end of a real sampling cycle.
    func testTheOwnersLanguageReachesTheFarEndOfThePipeline() async throws {
        let cases: [(chosen: AppLanguage, machine: [String], expected: String)] = [
            (.ru, ["en-US"], "ru"),
            (.en, ["ru-RU"], "en"),
            (.system, ["ru-RU"], "ru"),
            (.system, ["ja-JP"], "en"),
        ]

        for (chosen, machine, expected) in cases {
            let fixture = try DaemonFixture(
                settings: Settings(
                    sleepMode: .off,
                    monitoringEnabled: true,
                    telegramEnabled: true,
                    language: chosen
                ),
                host: FixtureHostConditions(memoryPressure: .warning),
                preferredLanguages: machine
            )
            defer { fixture.remove() }
            let running = try await fixture.start(token: "100000:token")
            fixture.events.reset()

            await running.daemon.runSamplingCycle()
            let delivered = await fixture.events.waitForContaining(
                ":accept:opened:\(expected):"
            )
            await running.runtime.shutdown()

            XCTAssertTrue(
                delivered,
                "chose \(chosen.rawValue) on a machine reading \(machine): expected \(expected)"
            )
        }
    }
}

/// One rule, the machine state that triggers it, and how many cycles it takes.
///
/// Rules with a duration cannot be reached by a single cycle, which is why the clock
/// is part of the scenario rather than something the fixture hides.
private struct ProductPathScenario: Sendable {
    let ruleID: String
    /// Rules this scenario cannot avoid opening, because the condition it needs is
    /// also their condition. Declaring them keeps the exclusivity assertion strict:
    /// anything else opening is a leak in the fixture, not a property of the rule.
    var alsoOpens: [String] = []
    /// Whether this rule's opening is meant to reach the owner's phone. False for
    /// a rule that speaks only its all-clear — see `RuleAnnouncement`.
    var announcesItsOpening = true
    let makeFixture: @Sendable () throws -> DaemonFixture
    let drive: @Sendable (DaemonFixture, RunningDaemon) async throws -> Void

    static var all: [ProductPathScenario] { [
        instant("memory_pressure") { FixtureHostConditions(memoryPressure: .warning) },
        instant("thermal_pressure") { FixtureHostConditions(thermalState: .serious) },
        instant("low_disk_space") { FixtureHostConditions(diskFreePercent: 1) },
        ptyPool,
        // The one rule about what Saqlume is doing to the machine rather than what
        // the machine is doing. It needs a lid that is shut, a hold the owner asked
        // for, and a charge walking towards the mark the hold is dropped at.
        ProductPathScenario(
            ruleID: "lid_hold_ending",
            makeFixture: {
                try DaemonFixture(
                    settings: Settings(
                        sleepMode: .always,
                        lidHoldEnabled: true,
                        monitoringEnabled: true,
                        telegramEnabled: true
                    ),
                    clamshell: FixtureClamshell(closed: true),
                    battery: FixtureBattery(percent: 24, isCharging: false)
                )
            },
            drive: { _, running in
                await running.daemon.runSamplingCycle()
            }
        ),
        // Swap growth is only a signal under memory pressure, so the rule reads both
        // and this scenario necessarily opens the memory rule as well.
        instant("swap_growth", alsoOpens: ["memory_pressure"]) {
            FixtureHostConditions(
                memoryPressure: .critical,
                swapDeltaBytes: 2 * 1_024 * 1_024 * 1_024
            )
        },
        ProductPathScenario(
            ruleID: "process_burst",
            makeFixture: {
                // Two crops rather than one: the rule holds for five minutes before
                // it opens anything, and it counts only processes younger than two,
                // so a single crop would age out of its own window before the hold
                // was up. Boot runs with monitoring off, so the pass inside `start()`
                // takes neither of these — the first cycle below takes the first.
                let early = ProductPathProcesses.burst(count: 61)
                let late = ProductPathProcesses.burst(
                    count: 61,
                    startedAt: Date(timeIntervalSince1970: 2_000_000_291),
                    firstPID: 2_000
                )
                return try DaemonFixture(
                    host: FixtureHostConditions(userProcessCount: early.count),
                    processes: [early, late]
                )
            },
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 301)
                await running.daemon.runSamplingCycle()
            }
        ),
        ProductPathScenario(
            ruleID: "host_cpu_sustained",
            makeFixture: {
                try DaemonFixture(host: FixtureHostConditions(
                    cpuPercent: MachineCPUShare(percent: 90)
                ))
            },
            // The rule holds for five minutes before it opens anything, so one cycle
            // proves nothing: the second one has to be far enough away on the clock.
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 301)
                await running.daemon.runSamplingCycle()
            }
        ),
        ProductPathScenario(
            ruleID: "identical_descendants",
            makeFixture: {
                try DaemonFixture(processes: [ProductPathProcesses.agentTree(identicalChildren: 22)])
            },
            // Holds for five minutes now, for the same reason the burst rule does:
            // a crowd of identical processes is what a build looks like, and only
            // one that does not disperse is worth a word.
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 301)
                await running.daemon.runSamplingCycle()
            }
        ),
        // Names stop resolving while an agent works. The lid is shut here too,
        // because that is how it happened: the Wi-Fi aerials are in the lid.
        ProductPathScenario(
            ruleID: "network_gone",
            announcesItsOpening: false,
            makeFixture: {
                try DaemonFixture(
                    processes: [ProductPathProcesses.agentTree(identicalChildren: 0)],
                    nameService: FixtureNameService(present: false)
                )
            },
            // A minute apart: the rule waits that long before it calls a blip an
            // outage.
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 61)
                await running.daemon.runSamplingCycle()
            }
        ),
        // The Mac sleeps under a shut lid with the hold standing — the harm the
        // hold exists to prevent, happening anyway, and what happened on
        // 2026-09-09. The first cycle establishes the hold; then the wall clock
        // runs on without uptime, which is what a sleep is from in here.
        ProductPathScenario(
            ruleID: "lid_hold_broken",
            makeFixture: {
                try DaemonFixture(
                    settings: Settings(
                        sleepMode: .always,
                        lidHoldEnabled: true,
                        monitoringEnabled: true,
                        telegramEnabled: true
                    ),
                    processes: [ProductPathProcesses.agentTree(identicalChildren: 0)],
                    clamshell: FixtureClamshell(closed: true),
                    clamshellFacts: FixtureClamshellFacts(lastSleepWasClamshell: true)
                )
            },
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 5)
                await running.daemon.runSamplingCycle()
                fixture.clock.sleep(for: 840)
                await running.daemon.runSamplingCycle()
            }
        ),
        // The helper itself standing still, on a battery all but spent, which is
        // what happened on 2026-11-04. One turn of the loop took eleven minutes
        // of uptime — not of sleep, which the scenario above is.
        // The charge low enough to be read, the lid up and nothing to hold it:
        // what happened on 2026-11-04 before the helper stood still.
        ProductPathScenario(
            ruleID: "battery_low",
            makeFixture: {
                try DaemonFixture(battery: FixtureBattery(percent: 9, isCharging: false))
            },
            drive: { _, running in
                await running.daemon.runSamplingCycle()
            }
        ),
        // Low Power Mode on, read by the cycle like the charge.
        ProductPathScenario(
            ruleID: "low_power_mode",
            makeFixture: { try DaemonFixture(lowPowerMode: true) },
            drive: { _, running in
                await running.daemon.runSamplingCycle()
            }
        ),
        // A week of codex at 92%. The rule sends nothing: the book of calls
        // tells of it (`LiveHelperDaemonLimitCallTests`).
        ProductPathScenario(
            ruleID: "limit_low",
            announcesItsOpening: false,
            makeFixture: { try DaemonFixture() },
            drive: { fixture, running in
                fixture.limits.say(.limits(LimitsNumbers(
                    windows: [.sevenDay: RateLimitWindow(
                        usedPercentage: 92, resetsAt: fixture.clock.now().addingTimeInterval(86_400))],
                    models: [])))
                _ = try await running.daemon.handle(.pollLimits(.codex), context: .inProcess)
                await running.daemon.runSamplingCycle()
            }
        ),
        // The low charge opens beside it, as it did that day.
        ProductPathScenario(
            ruleID: "helper_stalled",
            alsoOpens: ["battery_low"],
            makeFixture: {
                try DaemonFixture(
                    battery: FixtureBattery(percent: 4, isCharging: false),
                    helperStallThreshold: LiveHelperDaemon.longestTurnNotWorthTelling
                )
            },
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 698)
                await running.daemon.runSamplingCycle()
            }
        ),
        // The charger goes in while the lid is shut — the hold's seventy-second
        // notice, and the only warning about it that can reach the owner while
        // he can still do something. The first cycle establishes the hold on
        // battery; then the charger goes in and the next cycle sees the change.
        ProductPathScenario(
            ruleID: "lid_hold_at_risk",
            makeFixture: {
                try DaemonFixture(
                    settings: Settings(
                        sleepMode: .always,
                        lidHoldEnabled: true,
                        monitoringEnabled: true,
                        telegramEnabled: true
                    ),
                    processes: [ProductPathProcesses.agentTree(identicalChildren: 0)],
                    clamshell: FixtureClamshell(closed: true),
                    battery: FixtureBattery(percent: 100, isCharging: false)
                )
            },
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.battery.set(BatteryReading(
                    percent: 100, isCharging: true, isOnWallPower: true
                ))
                fixture.clock.advance(by: 5)
                await running.daemon.runSamplingCycle()
            }
        ),
        loop,
        ProductPathScenario(
            ruleID: "stuck_process",
            makeFixture: {
                try DaemonFixture(processes: [ProductPathProcesses.steadyStranger()])
            },
            // Nobody's tree, nobody's session: this process is judged only by having
            // held the same share of a processor for half an hour without letting go.
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 1_801)
                await running.daemon.runSamplingCycle()
            }
        ),
        ProductPathScenario(
            ruleID: "forgotten_descendant",
            makeFixture: {
                try DaemonFixture(processes: ProductPathProcesses.forgottenChildCrops())
            },
            // Three cycles, and each one is a step of the story: the agent and its
            // process; the agent gone from the scan, which on its own is not yet an
            // ended session; and, ten minutes later, the process still burning with
            // nobody left to want it.
            drive: { fixture, running in
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 5)
                await running.daemon.runSamplingCycle()
                fixture.clock.advance(by: 601)
                await running.daemon.runSamplingCycle()
            }
        ),
    ] }

    /// A pool all but spent, and processes holding terminals for the census to
    /// name: the rule's input crosses the daemon's own seam — the gauge, the
    /// census, the sensitivity it asks under — rather than arriving built.
    /// Named because the case after the suite reads the sentence it produced.
    static var ptyPool: ProductPathScenario {
        ProductPathScenario(
            ruleID: "pty_pool_low",
            makeFixture: {
                let fixture = try DaemonFixture(
                    host: FixtureHostConditions(ptyPool: PtyPool(used: 500, limit: 511)),
                    processes: [ProductPathProcesses.terminalHolders()]
                )
                fixture.openFiles.set(ProductPathProcesses.terminalsByPID)
                return fixture
            },
            drive: { _, running in await running.daemon.runSamplingCycle() }
        )
    }

    /// Named because the machine-independence case drives it on two different core
    /// counts, which is the whole reason its threshold is in cores.
    static var loop: ProductPathScenario {
ProductPathScenario(
        ruleID: "suspected_agent_loop",
        makeFixture: {
            try DaemonFixture(
                host: FixtureHostConditions(cpuPercent: MachineCPUShare(percent: 0)),
                processes: [ProductPathProcesses.agentTree(
                    identicalChildren: 0,
                    // A loop is one core spinning. On a machine with more cores
                    // that is a small share of the whole, which is the point:
                    // the threshold must not move with the core count.
                    rootCPUPercent: MachineCPUShare(
                        cores: CoreEquivalents(cores: 1.2),
                        processorCount: 8
                    )
                )]
            )
        },
        // A loop is an agent burning processor with no hook progress behind it, so
        // the scenario has to supply progress first and then let it go stale.
        drive: { fixture, running in
            _ = try await running.daemon.handle(.hookEvent(HookEvent(
                vendor: .codex,
                event: "PostToolUse",
                sessionID: "loop-session",
                cwdBasename: ProductPathProcesses.cwdBasename,
                timestamp: fixture.clock.now()
            )))
            await running.daemon.runSamplingCycle()
            fixture.clock.advance(by: 601)
            await running.daemon.runSamplingCycle()
            fixture.clock.advance(by: 301)
            await running.daemon.runSamplingCycle()
        }
    )
    }

    private static func instant(
        _ ruleID: String,
        alsoOpens: [String] = [],
        host: @escaping @Sendable () -> FixtureHostConditions
    ) -> ProductPathScenario {
        ProductPathScenario(
            ruleID: ruleID,
            alsoOpens: alsoOpens,
            makeFixture: { try DaemonFixture(host: host()) },
            drive: { _, running in await running.daemon.runSamplingCycle() }
        )
    }
}

private enum ProductPathProcesses {
    static let cwdBasename = "project"
    private static let cwd = "/private/\(cwdBasename)"
    private static let codexPath =
        "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex"
    /// Ten seconds old: young enough for the burst rule to count them.
    private static let burstStartedAt = Date(timeIntervalSince1970: 1_999_999_990)
    /// An hour old: an agent that has been running is not a burst of new processes,
    /// and a scenario should open the rule it names rather than two.
    static let agentStartedAt = Date(timeIntervalSince1970: 1_999_996_400)

    /// Processes young enough to count as newly appeared, which is what the burst rule
    /// looks for. They are not agents: the rule counts everything the user runs.
    /// - Parameters:
    ///   - startedAt: when these processes came up. The rule counts only what is
    ///     younger than two minutes, and the rule now needs the condition held
    ///     across five, so a case has to hand it a second, later crop rather than
    ///     the same one aged past the window.
    ///   - firstPID: kept apart between crops so a later one reads as new
    ///     processes rather than as recycled pids.
    static func burst(
        count: Int,
        startedAt: Date = burstStartedAt,
        firstPID: Int32 = 900
    ) -> [ProcessSnapshot] {
        (0..<count).map { offset in
            ProcessSnapshot(
                identity: ProcessIdentity(
                    pid: firstPID + Int32(offset),
                    startTime: UInt64(startedAt.timeIntervalSince1970 * 1_000_000),
                    uid: getuid()
                ),
                parentPID: 1,
                resolvedExecutablePath: "/usr/bin/true",
                cwd: cwd,
                cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: 1_024,
                basename: "true"
            )
        }
    }

    /// Two `tmux` sharing one of the three terminals they hold, and a `zsh`
    /// with one of its own. Neither name is one the orphan reaper looks at.
    static func terminalHolders() -> [ProcessSnapshot] {
        [(801, "tmux"), (802, "tmux"), (803, "zsh")].map { pid, name in
            ProcessSnapshot(
                identity: ProcessIdentity(
                    pid: pid,
                    startTime: UInt64(agentStartedAt.timeIntervalSince1970 * 1_000_000),
                    uid: getuid()
                ),
                parentPID: 1,
                resolvedExecutablePath: "/opt/homebrew/bin/\(name)",
                cwd: cwd,
                cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: 1_024,
                basename: name
            )
        }
    }

    static let terminalsByPID: [Int32: [String]] = [
        801: ["/dev/ttys001", "/dev/ttys002", "/dev/null"],
        802: ["/dev/ttys002", "/dev/ttys003"],
        803: ["/dev/ttys004"],
    ]

    /// One process that belongs to no agent and holds half a core. Nothing recognises
    /// it and nothing owns it — which is exactly the case the stuck-process rule was
    /// written for, and the case no other rule here can see.
    static func steadyStranger(cores: Double = 0.5) -> [ProcessSnapshot] {
        [ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 777,
                startTime: UInt64(agentStartedAt.timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath: "/usr/local/bin/renderd",
            cwd: cwd,
            cpuPercent: MachineCPUShare(
                cores: CoreEquivalents(cores: cores),
                processorCount: 8
            ),
            residentBytes: 1_024,
            basename: "renderd"
        )]
    }

    /// Two successive scans: a recognised session with one process it started, and
    /// then that process alone.
    ///
    /// The child is nothing anything recognises — that is the point of it. What makes
    /// it reportable is whose tree it was in and that the tree is gone, not what
    /// program it happens to be.
    static func forgottenChildCrops(
        childCores: Double = 1.5
    ) -> [[ProcessSnapshot]] {
        let root = agentTree(identicalChildren: 0)[0]
        let child = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 43,
                startTime: UInt64(agentStartedAt.timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: 42,
            resolvedExecutablePath: "/opt/homebrew/bin/dart",
            cwd: cwd,
            cpuPercent: MachineCPUShare(
                cores: CoreEquivalents(cores: childCores),
                processorCount: 8
            ),
            residentBytes: 1_024,
            basename: "dart"
        )
        return [[root, child], [child]]
    }

    /// A recognised Codex session with a given number of interchangeable children.
    /// The descendant rule reads the largest bucket of the executable histogram, so
    /// the children share one basename and the root contributes its own.
    static func agentTree(
        identicalChildren: Int,
        rootCPUPercent: MachineCPUShare = MachineCPUShare(percent: 0),
        rootPath: String = codexPath
    ) -> [ProcessSnapshot] {
        let root = ProcessSnapshot(
            identity: ProcessIdentity(
                pid: 42,
                startTime: UInt64(agentStartedAt.timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: 1,
            resolvedExecutablePath: rootPath,
            cwd: cwd,
            cpuPercent: rootCPUPercent,
            residentBytes: 1_024,
            basename: "codex"
        )
        let children = (0..<identicalChildren).map { offset in
            ProcessSnapshot(
                identity: ProcessIdentity(
                    pid: Int32(1_000 + offset),
                    startTime: UInt64(agentStartedAt.timeIntervalSince1970 * 1_000_000),
                    uid: getuid()
                ),
                parentPID: 42,
                resolvedExecutablePath: "/usr/local/bin/node",
                cwd: cwd,
                cpuPercent: MachineCPUShare(percent: 0),
                residentBytes: 1_024,
                basename: "node"
            )
        }
        return [root] + children
    }
}
