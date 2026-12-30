import XCTest

@testable import SaqlumeCore

/// The numbers of the rules of incidents as settings (task 563): what the
/// grades always gave, and what one of the owner's own changes.
final class RuleNumberTests: XCTestCase {
    private typealias N = RuleNumbers
    private let base = Date(timeIntervalSince1970: 1_777_000_000)
    private let catalog = SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30))
    private static let gibibyte = 1_073_741_824.0

    private func settings(
        _ rule: RuleDefinition, _ level: RuleSensitivity = .medium, _ numbers: [RuleNumber: Int] = [:],
        lidLimit: TimeInterval = 14_400
    ) -> RuleSettings {
        var changed = Dictionary(uniqueKeysWithValues: numbers.map { ($0.key.key, SettingValue.integer($0.value)) })
        changed[SettingCatalog.incidentKey(rule.id)] = .text(level.rawValue)
        return RuleSettings(
            Settings(sleepMode: .off, lidHoldTimeLimitSeconds: lidLimit, ruleSensitivities: [rule.id: level]),
            SettingValues(catalog: catalog, changed: changed))
    }

    // MARK: - The grades

    /// The marks as they stood in the code before they were settings, the ones
    /// that are counted from another too; those of `identical_descendants` as
    /// they were raised since (#630).
    func testTheGradesMeasureByWhatTheyAlwaysDid() throws {
        let gib = Self.gibibyte
        let table: [(RuleDefinition, [[Double]])] = [
            (DefaultRules.sustainedHostCPU, [[95, 85], [85, 75], [70, 60]]),
            (DefaultRules.swapGrowth, [[1.5 * gib, 0.75 * gib], [gib, gib / 2], [gib / 2, gib / 4]]),
            (DefaultRules.processBurst, [[120, 80], [60, 40], [30, 20]]),
            (DefaultRules.identicalDescendants, [[80, 40], [60, 30], [20, 10]]),
            (DefaultRules.suspectedLoop, [[2, 1.5, 1_200], [1, 0.7, 600], [0.7, 0.5, 300]]),
            (DefaultRules.forgottenDescendant,
             [[1, 0.8, 10_800, 1_800], [0.7, 0.5, 3_600, 600], [0.5, 0.35, 1_800, 300]]),
            (DefaultRules.stuckProcess, [[0.8, 3_600], [0.4, 1_800], [0.25, 900]]),
            (DefaultRules.lowDiskSpace, [
                [2 * gib, 2, 5 * gib, 5, 6 * gib, 6], [3 * gib, 3, 10 * gib, 10, 12 * gib, 12],
                [5 * gib, 5, 20 * gib, 20, 24 * gib, 24],
            ]),
            (DefaultRules.ptyPoolLow, [[97, 90, 85], [95, 80, 75], [90, 70, 65]]),
            (DefaultRules.lidHoldEnding, [[25, 600, 20], [30, 1_200, 20], [40, 2_400, 20]]),
            (DefaultRules.networkGone, [[120], [60], [30]]),
            (DefaultRules.batteryLow, [[5, 15, 18], [10, 20, 23], [15, 30, 33]]),
            (DefaultRules.limitLow, [[100, 95], [100, 90], [95, 80, 100]]),
        ]
        XCTAssertEqual(Set(table.map(\.0.id)), Set(DefaultRules.all.filter { !$0.numbers.isEmpty }.map(\.id)))
        for (rule, grades) in table {
            for (level, said) in zip([RuleSensitivity.low, .medium, .high], grades) {
                let settings = settings(rule, level)
                let grade = try XCTUnwrap(settings.grade(of: rule))
                XCTAssertEqual(grade.numbers, [:], "\(rule.id) at \(level): nobody named any")
                XCTAssertEqual(rule.thresholds(grade, settings).compactMap(\.number), said, "\(rule.id) at \(level)")
            }
        }
        let held = [DefaultRules.sustainedHostCPU, .processBurst, .identicalDescendants, .suspectedLoop]
        for rule in held { for grade in [RuleGrade.low, .medium, .high] { XCTAssertEqual(rule.wait(at: grade), 300, rule.id) } }
    }

    /// The engine judges by the same, so a grade says one thing in both places.
    func testEveryNumberHasAKeyARangeAndItsGradesWithinIt() {
        XCTAssertEqual(SettingCatalog.ruleNumbers.count, 31)
        for number in SettingCatalog.ruleNumbers {
            XCTAssertTrue(SettingSpec.isKey(number.key), number.key)
            for grade in [number.low, number.medium, number.high] {
                XCTAssertTrue(number.range.contains(grade), "\(number.key): \(grade)")
            }
        }
    }

    // MARK: - The owner's

    private struct Step {
        var after: TimeInterval = 0
        var cpu: Double = 0
        var swap: UInt64 = 0
        var disk: (gib: Double, percent: Double) = (500, 90)
        var fresh: Int = 0
        var copies: Int = 0
        var agent: (cores: Double, silent: TimeInterval) = (0, 0)
        var left: (cores: Double, working: Bool)?
        var stuck: Double?
        var terminals: Int = 0
        var lid: Double?
        var charge: Double?
        var offline = false
    }

    /// What the rule said over `steps`: each transition and how grave it is.
    private func said(_ rule: RuleDefinition, _ settings: RuleSettings, _ steps: [Step]) throws -> [String] {
        let engine = RuleEngine(rules: [rule])
        var found: [String] = []
        for step in steps {
            let now = base.addingTimeInterval(step.after)
            let input = RuleInput(
                host: try HostSample(
                    capturedAt: now, cpuPercent: MachineCPUShare(percent: step.cpu), memoryUsedBytes: 0,
                    memoryTotalBytes: 1, memoryPressure: .warning,
                    diskFreeBytes: UInt64(step.disk.gib * Self.gibibyte), diskFreePercent: step.disk.percent),
                swapGrowthBytesInLastFiveMinutes: step.swap, newProcessCountInLastTwoMinutes: step.fresh,
                agents: [AgentRuleInput(
                    targetIdentity: "agent", cpuCores: CoreEquivalents(cores: step.agent.cores),
                    identicalDescendantCount: step.copies,
                    hookProgress: HookProgressEvidence(
                        lastProgressAt: base.addingTimeInterval(-step.agent.silent), observedAt: now))],
                descendants: step.left.map { left in
                    [DescendantRuleInput(
                        targetIdentity: "left", programName: "dart", directoryName: "probe",
                        cpuCores: CoreEquivalents(cores: left.cores), sessionID: "session", sessionName: nil,
                        sessionPresence: left.working ? .present : .gone,
                        hookProgress: left.working ? HookProgressEvidence(lastProgressAt: now, observedAt: now) : nil,
                        observedAt: now)]
                } ?? [],
                stuckCandidates: step.stuck.map { cores in
                    [StuckProcessRuleInput(
                        targetIdentity: "stuck", programName: "WindowServer", origin: .system,
                        cpuCores: CoreEquivalents(cores: cores), observedAt: now)]
                } ?? [],
                lidHold: (step.lid ?? step.charge).map { charge in
                    LidHoldRuleInput(
                        isHoldingLid: step.lid != nil, refusal: step.lid == nil ? .notEnabled : nil,
                        lidIsClosed: step.lid != nil,
                        battery: BatteryReading(percent: charge, isCharging: false, isOnWallPower: false),
                        closedLidFor: nil, lidTimeLimit: nil)
                },
                hasNameService: !step.offline,
                ptyPool: PtyPoolRuleInput(pool: PtyPool(used: step.terminals, limit: 100), holders: nil),
                sensitivities: settings.settings.ruleSensitivities, numbers: settings.numbers)
            found += engine.evaluate(input: input, at: now).filter { $0.kind != .updated }
                .map { "\($0.kind) \($0.severity)" }
        }
        return found
    }

    /// Each of the thirty-one changes what its own rule says of the same
    /// minutes.
    func testEachNumberMovesTheDecisionOfItsRule() throws {
        let long = [0, 301.0]
        let cases: [(RuleDefinition, RuleNumber, Int, [Step])] = [
            (.sustainedHostCPU, N.hostCPUOpens, 95, long.map { Step(after: $0, cpu: 90) }),
            (.sustainedHostCPU, N.hostCPUCloses, 80, long.map { Step(after: $0, cpu: 90) } + [Step(after: 310, cpu: 78)]),
            (.sustainedHostCPU, N.hostCPUHolds, 10, long.map { Step(after: $0, cpu: 90) }),
            (.swapGrowth, N.swapOpens, 2_048, [Step(swap: 1_200 << 20)]),
            (.swapGrowth, N.swapCloses, 700, [Step(swap: 1_200 << 20), Step(after: 5, swap: 600 << 20)]),
            (.processBurst, N.burstOpens, 100, long.map { Step(after: $0, fresh: 70) }),
            (.processBurst, N.burstCloses, 55, long.map { Step(after: $0, fresh: 70) } + [Step(after: 310, fresh: 50)]),
            (.processBurst, N.burstHolds, 10, long.map { Step(after: $0, fresh: 70) }),
            (.identicalDescendants, N.copiesOpen, 70, long.map { Step(after: $0, copies: 65) }),
            (.identicalDescendants, N.copiesClose, 50,
             long.map { Step(after: $0, copies: 65) } + [Step(after: 310, copies: 40)]),
            (.identicalDescendants, N.copiesHold, 10, long.map { Step(after: $0, copies: 65) }),
            (.suspectedLoop, N.loopOpens, 200, long.map { Step(after: $0, agent: (1.5, 700)) }),
            (.suspectedLoop, N.loopSilent, 20, long.map { Step(after: $0, agent: (1.5, 700)) }),
            (.suspectedLoop, N.loopHolds, 10, long.map { Step(after: $0, agent: (1.5, 700)) }),
            (.forgottenDescendant, N.forgottenOpens, 80, [0, 601].map { Step(after: $0, left: (0.75, false)) }),
            (.forgottenDescendant, N.forgottenIdle, 20, [0, 601].map { Step(after: $0, left: (0.75, false)) }),
            (.forgottenDescendant, N.forgottenWorking, 120, [0, 3_601].map { Step(after: $0, left: (0.75, true)) }),
            (.stuckProcess, N.stuckOpens, 60, [0, 1_801].map { Step(after: $0, stuck: 0.5) }),
            (.stuckProcess, N.stuckHolds, 40, [0, 1_801].map { Step(after: $0, stuck: 0.5) }),
            (.lowDiskSpace, N.diskWarnsGiB, 5, [Step(disk: (9, 50))]),
            (.lowDiskSpace, N.diskWarnsPercent, 5, [Step(disk: (100, 9))]),
            (.lowDiskSpace, N.diskCriticalGiB, 1, [Step(disk: (2.5, 50))]),
            (.lowDiskSpace, N.diskCriticalPercent, 1, [Step(disk: (100, 2.5))]),
            (.ptyPoolLow, N.terminalsWarn, 90, [Step(terminals: 85)]),
            (.ptyPoolLow, N.terminalsCritical, 99, [Step(terminals: 96)]),
            (.lidHoldEnding, N.lidWarnsAhead, 5, [Step(lid: 28)]),
            (.networkGone, N.networkHolds, 120, [0, 61].map { Step(after: $0, agent: (0.1, 0), offline: true) }),
            (.batteryLow, N.batteryWarns, 15, [Step(charge: 18)]),
            (.batteryLow, N.batteryCritical, 5, [Step(charge: 8)]),
        ]
        for (rule, number, value, steps) in cases {
            let shipped = try said(rule, settings(rule), steps)
            XCTAssertEqual(shipped.isEmpty, false, "\(number.key): the case is one the rule speaks in")
            XCTAssertNotEqual(try said(rule, settings(rule, .medium, [number: value]), steps), shipped, number.key)
        }
        // The two of the limits are judged by a book of their own.
        for (number, value) in [(N.limitWarns, 50), (N.limitCritical, 97)] {
            let own = try XCTUnwrap(settings(DefaultRules.limitLow, .medium, [number: value]).grade(of: DefaultRules.limitLow))
            let band = DefaultRules.limitBand(own)
            XCTAssertEqual([band.low, band.critical], number == N.limitWarns ? [50, 100] : [90, 97])
        }
        XCTAssertEqual(
            Set(cases.map(\.1.key) + [N.limitWarns.key, N.limitCritical.key]), Set(SettingCatalog.ruleNumbers.map(\.key)))
    }

    /// What has no number of its own is counted as the grade counts it.
    func testWhereAnIncidentStaysOpenGoesByTheOwnersMark() throws {
        func closes(_ rule: RuleDefinition, _ numbers: [RuleNumber: Int], _ level: RuleSensitivity = .medium) throws -> [Double] {
            let settings = settings(rule, level, numbers)
            return rule.thresholds(try XCTUnwrap(settings.grade(of: rule)), settings)
                .filter { $0.role == .staysOpen }.compactMap(\.number)
        }
        XCTAssertEqual(try closes(DefaultRules.suspectedLoop, [N.loopOpens: 200]), [1.4])
        XCTAssertEqual(try closes(DefaultRules.forgottenDescendant, [N.forgottenOpens: 50], .low), [0.4])
        XCTAssertEqual(
            try closes(DefaultRules.lowDiskSpace, [N.diskWarnsGiB: 50, N.diskWarnsPercent: 80]),
            [60 * Self.gibibyte, 96], "never more than the whole disk")
        XCTAssertEqual(try closes(DefaultRules.ptyPoolLow, [N.terminalsWarn: 50]), [45])
        XCTAssertEqual(try closes(DefaultRules.batteryLow, [N.batteryWarns: 50]), [53])
        XCTAssertEqual(try closes(DefaultRules.stuckProcess, [N.stuckOpens: 60]), [], "it has none on purpose")
    }

    func testAMeasureOfTheDiskAtNoughtJudgesNothing() throws {
        let rule = DefaultRules.lowDiskSpace
        let gibibytes = settings(rule, .medium, [N.diskWarnsGiB: 50, N.diskWarnsPercent: 0])
        let grade = try XCTUnwrap(gibibytes.grade(of: rule))
        XCTAssertFalse(rule.thresholds(grade, gibibytes).contains { $0.unit == .percentOfDisk && $0.role != .opensCritical })
        XCTAssertEqual(try said(rule, gibibytes, [Step(disk: (60, 2))]), [])
        XCTAssertEqual(try said(rule, gibibytes, [Step(disk: (49, 5))]), ["opened warning"])
        let none = settings(
            rule, .medium,
            [N.diskWarnsGiB: 0, N.diskWarnsPercent: 0, N.diskCriticalGiB: 0, N.diskCriticalPercent: 0])
        XCTAssertEqual(try said(rule, none, [Step(disk: (0.1, 0.1))]), [])
        let around = SettingSurroundings()
        XCTAssertNotNil(catalog[N.diskWarnsGiB.key]?.idle?(none.values, around))
        XCTAssertNotNil(catalog[SettingCatalog.incidentKey(rule.id)]?.idle?(none.values, around))
        XCTAssertNil(catalog[N.diskWarnsGiB.key]?.idle?(gibibytes.values, around))
        XCTAssertEqual(catalog[N.diskWarnsGiB.key]?.effect?(.integer(0), none.values), "no alert")
        XCTAssertEqual(
            catalog[N.diskWarnsGiB.key]?.effect?(.integer(50), gibibytes.values),
            "an alert with less than 50 GiB free, a critical one under 3 GiB or 3% of the disk, never before the first")
    }

    /// The owner asked for an earlier warning by GiB alone, and the critical
    /// alert fell from 28 GiB to 3 (2026-12-28).
    func testAWarningMovedLeavesTheCriticalMarkOfTheDisk() throws {
        let rule = DefaultRules.lowDiskSpace
        let own = settings(rule, .medium, [N.diskWarnsGiB: 50, N.diskWarnsPercent: 0])
        XCTAssertEqual(own.values.value(of: N.diskCriticalPercent.key), .integer(3))
        XCTAssertEqual(own.values.value(of: N.diskCriticalGiB.key), .integer(3))
        // 926 GiB: 3% of it are 27.8.
        XCTAssertEqual(try said(rule, own, [Step(disk: (28, 3.02))]), ["opened warning"])
        XCTAssertEqual(try said(rule, own, [Step(disk: (27, 2.9))]), ["opened critical"])
        // 4 TiB: 3% are 122.9, and the warning is not to be outrun.
        XCTAssertEqual(try said(rule, own, [Step(disk: (100, 2.4))]), [])
        XCTAssertEqual(try said(rule, own, [Step(disk: (49, 1.2))]), ["opened critical"])
        // The same by the other measure.
        let percents = settings(rule, .medium, [N.diskWarnsGiB: 0])
        XCTAssertEqual(percents.values.value(of: N.diskCriticalGiB.key), .integer(3))
        XCTAssertEqual(try said(rule, percents, [Step(disk: (2.5, 12))]), [])
        XCTAssertEqual(try said(rule, percents, [Step(disk: (2.5, 9))]), ["opened critical"])
    }

    func testOnlyTheCriticalAlertOfTheDiskIsLeft() throws {
        let rule = DefaultRules.lowDiskSpace
        let own = settings(rule, .medium, [N.diskWarnsGiB: 0, N.diskWarnsPercent: 0])
        XCTAssertNil(catalog[SettingCatalog.incidentKey(rule.id)]?.idle?(own.values, SettingSurroundings()))
        XCTAssertEqual(
            catalog[N.diskWarnsGiB.key]?.effect?(.integer(0), own.values),
            "only a critical alert, with less than 3 GiB or 3% of the disk free")
        XCTAssertEqual(try said(rule, own, [Step(disk: (4, 4))]), [])
        XCTAssertEqual(try said(rule, own, [Step(disk: (2.5, 4))]), ["opened critical"])
        let stays = rule.thresholds(try XCTUnwrap(own.grade(of: rule)), own).filter { $0.role == .staysOpen }
        XCTAssertEqual(stays.map(\.unit), [.bytes, .percentOfDisk], "or a few files open and close it by turns")
    }

    /// The wait the owner named is the one the engine keeps and the window
    /// says, at each rule whose wait was one for every grade.
    func testAWaitOfTheOwnersIsWhatTheRuleIsDescribedBy() {
        for (rule, number) in [
            (DefaultRules.sustainedHostCPU, N.hostCPUHolds), (.processBurst, N.burstHolds),
            (.identicalDescendants, N.copiesHold), (.suspectedLoop, N.loopHolds),
        ] {
            let engine = RuleEngine(rules: [rule])
            XCTAssertEqual(engine.descriptions(settings: settings(rule)).first?.holdSeconds, 300)
            XCTAssertNil(engine.descriptions(settings: settings(rule)).first?.ownNumbers)
            let own = engine.descriptions(settings: settings(rule, .high, [number: 15])).first
            XCTAssertEqual(own?.holdSeconds, 900, rule.id)
            XCTAssertEqual(own?.ownNumbers, true)
            XCTAssertEqual(own?.ownGrade, .high)
            let off = engine.descriptions(settings: settings(rule, .off, [number: 15])).first
            XCTAssertEqual(off?.thresholds, [])
            XCTAssertEqual(off?.ownNumbers, true, "the numbers wait for it to be turned on")
        }
    }

    /// A process under the floor of what is looked at never reaches the rule.
    func testWhatIsLookedAtReachesTheOwnersMark() {
        XCTAssertLessThanOrEqual(DefaultRules.stuckProcessFloor(RuleGrade(.medium, [.opensAt: 10])).cores, 0.1)
        XCTAssertLessThanOrEqual(DefaultRules.forgottenDescendantFloor(RuleGrade(.medium, [.opensAt: 10])).cores, 0.1)
    }

    // MARK: - Two that go together

    /// Either half of every pair, at the ends of what it may be and between,
    /// over each grade: the other stays in its range and in its place.
    func testTheOtherHalfAlwaysStandsWhereItMay() {
        for pair in SettingCatalog.rulePairs {
            let numbers = [pair.lower, pair.upper].map { key in SettingCatalog.ruleNumbers.first { $0.key == key }! }
            let rule = SettingCatalog.incidentKey(numbers[0].rule)
            for level in [RuleSensitivity.low, .medium, .high] {
                for number in numbers {
                    let (low, high) = (number.range.lowerBound, number.range.upperBound)
                    for value in Set([low, low + 1, (low + high) / 2, high - 1, high, number.low, number.high]) {
                        let values = SettingValues(
                            catalog: catalog, changed: [rule: .text(level.rawValue), number.key: .integer(value)])
                        XCTAssertTrue(pair.stands(in: values), "\(number.key) = \(value) at \(level)")
                        for half in numbers {
                            guard case let .integer(found)? = values.value(of: half.key) else { return XCTFail(half.key) }
                            XCTAssertTrue(half.range.contains(found), "\(half.key) = \(found) by \(number.key) = \(value)")
                        }
                        XCTAssertEqual(values.value(of: number.key), .integer(value), "the named one is the owner's")
                    }
                }
            }
        }
    }

    func testHowFarTheOtherHalfStands() {
        func other(_ number: RuleNumber, _ value: Int, _ half: RuleNumber, _ level: RuleSensitivity = .medium) -> SettingValue? {
            SettingValues(catalog: catalog, changed: [
                SettingCatalog.incidentKey(number.rule): .text(level.rawValue), number.key: .integer(value),
            ]).value(of: half.key)
        }
        XCTAssertEqual(other(N.hostCPUOpens, 60, N.hostCPUCloses), .integer(50))
        XCTAssertEqual(other(N.hostCPUOpens, 60, N.hostCPUCloses, .low), .integer(50))
        XCTAssertEqual(other(N.copiesOpen, 15, N.copiesClose), .integer(8))
        XCTAssertEqual(other(N.burstOpens, 90, N.burstCloses), .integer(60))
        XCTAssertEqual(other(N.swapOpens, 300, N.swapCloses), .integer(150))
        XCTAssertEqual(other(N.batteryWarns, 8, N.batteryCritical), .integer(4), "by the share: ten below is nothing")
        XCTAssertEqual(other(N.batteryCritical, 25, N.batteryWarns), .integer(35), "by the difference: it is nearer")
        XCTAssertEqual(other(N.batteryWarns, 25, N.batteryCritical), .integer(10), "nothing is in its way")
        XCTAssertEqual(other(N.diskWarnsPercent, 0, N.diskCriticalPercent), .integer(3), "0 is off, not a number")
        XCTAssertEqual(other(N.diskCriticalPercent, 0, N.diskWarnsPercent), .integer(10))
        XCTAssertEqual(other(N.diskWarnsPercent, 1, N.diskCriticalPercent), .integer(1), "never off by itself")
        XCTAssertEqual(other(N.diskWarnsGiB, 1, N.diskCriticalGiB), .integer(1))
    }
}

extension RuleNumber: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

private extension RuleDefinition {
    static let sustainedHostCPU = DefaultRules.sustainedHostCPU
    static let swapGrowth = DefaultRules.swapGrowth
    static let processBurst = DefaultRules.processBurst
    static let identicalDescendants = DefaultRules.identicalDescendants
    static let suspectedLoop = DefaultRules.suspectedLoop
    static let forgottenDescendant = DefaultRules.forgottenDescendant
    static let stuckProcess = DefaultRules.stuckProcess
    static let lowDiskSpace = DefaultRules.lowDiskSpace
    static let ptyPoolLow = DefaultRules.ptyPoolLow
    static let lidHoldEnding = DefaultRules.lidHoldEnding
    static let networkGone = DefaultRules.networkGone
    static let batteryLow = DefaultRules.batteryLow
}
