import Foundation
import XCTest
@testable import SaqlumeCore

/// The incidents as events, and the memory they keep over a restart of the
/// helper (task 383).
final class RoutineIncidentsTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_798_884_000)
    private let gib: UInt64 = 1_073_741_824

    /// Through the file, as a restart has it.
    private func restarted(_ incidents: RoutineIncidents, rules: [RuleDefinition] = DefaultRules.all) throws
        -> RoutineIncidents
    {
        let data = try JSONEncoder().encode(incidents.memory)
        return RoutineIncidents(rules: rules, remembering: try JSONDecoder().decode(RuleMemory.self, from: data))
    }

    /// The monotonic clock starts over with [uptime].
    private func input(
        at seconds: TimeInterval, uptime: TimeInterval? = nil, freeGiB: UInt64 = 500, lowPower: Bool? = false,
        pressure: MemoryPressureLevel = .normal, swap: UInt64? = nil, windowComplete: Bool = true,
        descendants: [DescendantRuleInput]? = nil, stuck: [StuckProcessRuleInput]? = nil,
        stall: HelperStallRuleInput? = nil, off: Set<String> = [],
        numbers: [String: [RuleNumber.Name: Int]] = [:]
    ) throws -> RuleInput {
        RuleInput(
            host: try HostSample(
                capturedAt: base.addingTimeInterval(seconds), cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 0, memoryTotalBytes: 1, memoryPressure: pressure, diskFreeBytes: freeGiB * gib,
                diskFreePercent: 50),
            swapGrowthBytesInLastFiveMinutes: swap, isSwapWindowComplete: windowComplete,
            newProcessCountInLastTwoMinutes: nil, agents: nil, descendants: descendants, stuckCandidates: stuck,
            helperStall: stall, lowPowerMode: lowPower, monotonicTime: uptime ?? seconds,
            sensitivities: Dictionary(uniqueKeysWithValues: off.map { ($0, .off) }), numbers: numbers)
    }

    /// Opens under 100 GiB, critical under 50, as the owner set it.
    private func disk(_ warns: Int = 100, _ critical: Int = 50) -> [String: [RuleNumber.Name: Int]] {
        [
            "low_disk_space": [
                RuleNumbers.diskWarnsGiB.name: warns, RuleNumbers.diskCriticalGiB.name: critical,
                RuleNumbers.diskWarnsPercent.name: 0, RuleNumbers.diskCriticalPercent.name: 0,
            ]
        ]
    }

    private func take(_ incidents: RoutineIncidents, _ input: RuleInput) -> [RoutineEvent] {
        incidents.take(input).events
    }

    private func words(_ events: [RoutineEvent]) -> [String] { events.map(\.word) }

    func testAModeBeginsAndEnds() throws {
        let incidents = RoutineIncidents()
        XCTAssertEqual(words(take(incidents, try input(at: 0))), [])
        let began = take(incidents, try input(at: 5, lowPower: true))
        XCTAssertEqual(words(began), ["low_power_mode:began"])
        XCTAssertEqual(words(take(incidents, try input(at: 10, lowPower: true))), [], "a standing one is no event")
        let source = try XCTUnwrap(began.first?.source)
        XCTAssertEqual(incidents.standing, [source])
        let ended = take(incidents, try input(at: 65))
        XCTAssertEqual(words(ended), ["low_power_mode:ended"])
        XCTAssertEqual(ended.first?.source, source)
        XCTAssertEqual(ended.first?.data["seconds"], .number(60))
        XCTAssertEqual(ended.first?.at, base.addingTimeInterval(65))
        XCTAssertEqual(incidents.standing, [])
        let again = take(incidents, try input(at: 70, lowPower: true))
        XCTAssertNotEqual(again.first?.source, source, "the second one is another")
    }

    func testAWarningGrowsWorseOnce() throws {
        let incidents = RoutineIncidents()
        let began = take(incidents, try input(at: 0, freeGiB: 90, numbers: disk()))
        XCTAssertEqual(words(began), ["low_disk_space:began"])
        XCTAssertEqual(began.first?.data["severity"], .string("warning"))
        XCTAssertNil(began.first?.data["opened"])
        XCTAssertEqual(
            words(take(incidents, try input(at: 5, freeGiB: 40, numbers: disk()))), ["low_disk_space:worse"])
        XCTAssertEqual(words(take(incidents, try input(at: 10, freeGiB: 90, numbers: disk()))), [])
        XCTAssertEqual(words(take(incidents, try input(at: 15, freeGiB: 40, numbers: disk()))), [])
        let ended = take(incidents, try input(at: 20, freeGiB: 500, numbers: disk()))
        XCTAssertEqual(words(ended), ["low_disk_space:ended"])
        XCTAssertEqual(ended.first?.data["severity"], .string("critical"), "the worst it was")
    }

    func testARestartNeitherEndsNorBeginsWhatStands() throws {
        var incidents = RoutineIncidents()
        let began = take(incidents, try input(at: 1_000, lowPower: true))
        incidents = try restarted(incidents)
        XCTAssertEqual(incidents.standing, Set(began.compactMap(\.source)))
        // The Mac restarted too: its clock is behind.
        XCTAssertEqual(words(take(incidents, try input(at: 1_100, uptime: 3, lowPower: true))), [])
        let ended = take(incidents, try input(at: 1_105, uptime: 8))
        XCTAssertEqual(words(ended), ["low_power_mode:ended"])
        XCTAssertEqual(ended.first?.source, began.first?.source)
        XCTAssertEqual(ended.first?.data["seconds"], .number(105))
    }

    /// It ended while the helper was not there, and the first cycles are not
    /// believed.
    func testWhatEndedWhileNobodyLookedIsSaidAMinuteLater() throws {
        var incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, lowPower: true))
        incidents = try restarted(incidents)
        XCTAssertEqual(words(take(incidents, try input(at: 20, uptime: 0))), [])
        XCTAssertEqual(words(take(incidents, try input(at: 75, uptime: 55))), [])
        XCTAssertEqual(words(take(incidents, try input(at: 80, uptime: 60))), ["low_power_mode:ended"])
    }

    func testNoReadingLeavesItOpen() throws {
        var incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, lowPower: true))
        incidents = try restarted(incidents)
        for at in stride(from: 5.0, through: 300, by: 5) {
            XCTAssertEqual(words(take(incidents, try input(at: at, lowPower: nil))), [])
        }
        XCTAssertEqual(incidents.standing.count, 1)
    }

    /// Between the mark it opens at and the one it closes at.
    func testAValueThatKeepsItOpenKeepsItOverARestart() throws {
        var incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, freeGiB: 99, numbers: disk()))
        incidents = try restarted(incidents)
        let kept = take(incidents, try input(at: 5, freeGiB: 101, numbers: disk()))
        XCTAssertEqual(words(kept), [])
        // Known again, it ends at once.
        XCTAssertEqual(
            words(take(incidents, try input(at: 10, freeGiB: 400, numbers: disk()))), ["low_disk_space:ended"])
    }

    func testItGrewWorseWhileNobodyLooked() throws {
        var incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, freeGiB: 90, numbers: disk()))
        incidents = try restarted(incidents)
        XCTAssertEqual(
            words(take(incidents, try input(at: 5, freeGiB: 40, numbers: disk()))), ["low_disk_space:worse"])
    }

    /// The window of five minutes is empty after a restart, and its sum is
    /// honestly small.
    func testSwapThatGrowsThroughARestartNeitherEndsNorBegins() throws {
        var incidents = RoutineIncidents()
        let began = take(incidents, try input(at: 0, pressure: .warning, swap: 8 * gib))
        XCTAssertEqual(words(began).filter { $0.hasPrefix("swap") }, ["swap_growth:began"])
        incidents = try restarted(incidents)
        var said: [String] = []
        for at in stride(from: 5.0, through: 295, by: 5) {
            said += words(
                take(
                    incidents,
                    try input(
                        at: at, pressure: .warning, swap: UInt64(at) * gib / 100, windowComplete: false)))
        }
        XCTAssertEqual(said.filter { $0.hasPrefix("swap") }, [])
        XCTAssertTrue(incidents.standing.contains(try XCTUnwrap(began.last { $0.kind == "swap_growth" }?.source)))
    }

    func testSwapThatStoppedIsOverOnceTheWindowKnowsIt() throws {
        var incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, pressure: .warning, swap: 8 * gib))
        incidents = try restarted(incidents)
        var said: [(TimeInterval, String)] = []
        for at in stride(from: 5.0, through: 400, by: 5) {
            said += words(
                take(incidents, try input(at: at, pressure: .warning, swap: 0, windowComplete: at >= 305))
            ).map { (at, $0) }
        }
        XCTAssertEqual(said.map(\.1), ["swap_growth:ended"])
        XCTAssertEqual(said.first?.0, 365)
    }

    func testAGroupKeepsItsNameOverARestart() throws {
        func burning(_ names: [String], at seconds: TimeInterval) -> [DescendantRuleInput] {
            names.map { name in
                DescendantRuleInput(
                    targetIdentity: name, programName: "node", directoryName: nil,
                    cpuCores: CoreEquivalents(cores: 2), sessionID: "s", sessionPresence: .gone,
                    observedAt: base.addingTimeInterval(seconds))
            }
        }
        var incidents = RoutineIncidents()
        var began: [RoutineEvent] = []
        for at in stride(from: 0.0, through: 7_200, by: 300) {
            began += take(incidents, try input(at: at, descendants: burning(["a", "b"], at: at)))
        }
        XCTAssertEqual(words(began), ["forgotten_descendant:began"])
        incidents = try restarted(incidents)
        // The one that named the group is gone, the other burns on.
        for at in stride(from: 7_205.0, through: 7_400, by: 5) {
            XCTAssertEqual(words(take(incidents, try input(at: at, descendants: burning(["b"], at: at)))), [])
        }
        var ended: [RoutineEvent] = []
        for at in stride(from: 7_405.0, through: 7_600, by: 5) {
            ended += take(incidents, try input(at: at, descendants: []))
        }
        XCTAssertEqual(words(ended), ["forgotten_descendant:ended"])
        XCTAssertEqual(ended.first?.source, began.first?.source)
    }

    /// Who is in a group is to be written too: read without it, a restart
    /// waits for one that is long gone (review of task 383, finding 3).
    func testAGroupThatLostOneIsWrittenOnce() throws {
        func burning(_ names: [String], at seconds: TimeInterval) -> [DescendantRuleInput] {
            names.map { name in
                DescendantRuleInput(
                    targetIdentity: name, programName: "node", directoryName: nil,
                    cpuCores: CoreEquivalents(cores: 2), sessionID: "s", sessionPresence: .gone,
                    observedAt: base.addingTimeInterval(seconds))
            }
        }
        let incidents = RoutineIncidents()
        for at in stride(from: 0.0, through: 7_200, by: 300) {
            _ = take(incidents, try input(at: at, descendants: burning(["a", "b"], at: at)))
        }
        func members() -> Set<String> {
            Set(incidents.memory.groups.flatMap { $0.members.map(\.targetIdentity) })
        }
        XCTAssertEqual(members(), ["a", "b"])
        var written = 0
        for at in stride(from: 7_205.0, through: 7_400, by: 5) {
            let before = members()
            let taken = incidents.take(try input(at: at, descendants: burning(["b"], at: at)))
            XCTAssertEqual(taken.changed, members() != before, "at \(at)")
            written += taken.changed ? 1 : 0
        }
        XCTAssertEqual(members(), ["b"])
        XCTAssertEqual(written, 1)
    }

    /// The name is the opening's: the process is gone from every list.
    func testAnEndSaysWhatItWasTheEndOf() throws {
        let incidents = RoutineIncidents()
        for at in stride(from: 0.0, through: 7_200, by: 300) {
            _ = take(
                    incidents,
                try input(
                    at: at,
                    stuck: [
                        StuckProcessRuleInput(
                            targetIdentity: "p-1", programName: "dart", origin: .system,
                            cpuCores: CoreEquivalents(cores: 2), observedAt: base.addingTimeInterval(at))
                    ]))
        }
        let ended = take(incidents, try input(at: 7_205, stuck: []))
        XCTAssertEqual(words(ended), ["stuck_process:ended"])
        guard case .object(let opened)? = ended.first?.data["opened"] else { return XCTFail("no opening") }
        XCTAssertEqual(opened["program"], .string("dart"))
    }

    func testWatchingTurnedOffIsNoEnd() throws {
        let incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, lowPower: true))
        XCTAssertEqual(words(take(incidents, try input(at: 5, lowPower: true, off: ["low_power_mode"]))), [])
        XCTAssertEqual(incidents.standing, [])
        XCTAssertEqual(
            words(take(incidents, try input(at: 10, lowPower: true))), ["low_power_mode:began"], "watched again")
    }

    func testAllMarksAtZeroAreNoEnd() throws {
        let incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, freeGiB: 90, numbers: disk()))
        XCTAssertEqual(words(take(incidents, try input(at: 5, freeGiB: 90, numbers: disk(0, 0)))), [])
        XCTAssertEqual(incidents.standing, [])
    }

    func testWhatHappenedIsSaidOnceAndNotRemembered() throws {
        let stall = HelperStallRuleInput(seconds: 90, battery: nil)
        let incidents = RoutineIncidents()
        XCTAssertEqual(words(take(incidents, try input(at: 0, stall: stall))), ["helper_stalled:happened"])
        XCTAssertEqual(incidents.memory, RuleMemory())
        XCTAssertEqual(words(take(incidents, try input(at: 5))), [])
        XCTAssertEqual(words(take(incidents, try input(at: 10, stall: stall))), ["helper_stalled:happened"])
    }

    func testARuleGoneFromTheBuildIsForgotten() throws {
        let incidents = RoutineIncidents()
        _ = take(incidents, try input(at: 0, lowPower: true))
        XCTAssertEqual(try restarted(incidents, rules: [DefaultRules.lowDiskSpace]).standing, [])
    }

    /// Whether a rule may grow worse is read off its code, which the list of
    /// moments repeats.
    func testOnlyWhatHasTwoDegreesGrowsWorse() throws {
        let code = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Sources/SaqlumeCore/Rules/DefaultRules.swift"),
            encoding: .utf8)
        let parts = code.components(separatedBy: "        id: \"").dropFirst()
        XCTAssertEqual(parts.count, RoutineEventKind.all.count)
        for part in parts {
            let name = String(part.prefix { $0 != "\"" })
            let body = part.components(separatedBy: "\n    }\n")[0]
            // The limits hand the degree on from their own book, which has two.
            let graded = name == "limit_low"
                || body.contains("critical") && (body.contains(".triggered(.critical)") || body.contains("? .critical"))
            XCTAssertEqual(RoutineEventKind.named(name)?.moments.contains(.worse), graded, name)
        }
    }
}
