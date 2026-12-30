import Foundation

/// A number a rule goes by, which each grade gives and the owner may name
/// instead (task 563). The settings are made of these (`SettingCatalog`), and
/// the bands of `DefaultRules` read them, so there is no second copy to drift.
struct RuleNumber: Equatable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case opensAt = "opens_at"
        case closesAt = "closes_at"
        case holdsFor = "holds_for"
        case silentFor = "silent_for"
        case waitsIdle = "waits_idle"
        case waitsWorking = "waits_working"
        case warnsGiB = "warns_gib"
        case warnsPercent = "warns_percent"
        case criticalGiB = "critical_gib"
        case criticalPercent = "critical_percent"
        case warnsAt = "warns_at"
        case criticalAt = "critical_at"
        case warnsAhead = "warns_ahead"
    }

    enum Unit: String, Sendable {
        case ofMachine = "percent of the whole computer"
        case ofCore = "percent of one core"
        case ofDisk = "percent of the disk"
        case ofTerminals = "percent of the terminals there may be"
        case ofCharge = "percent of the battery"
        case ofLimit = "percent of the limit"
        case mebibytes = "MiB"
        case gibibytes = "GiB"
        case processes
        case minutes
        case seconds
    }

    let rule: String
    let name: Name
    let unit: Unit
    let range: ClosedRange<Int>
    let low: Int
    let medium: Int
    let high: Int
    /// What it is, for the agent that looks for it.
    let what: String

    init(
        _ rule: String, _ name: Name, _ unit: Unit, _ range: ClosedRange<Int>, _ grades: (Int, Int, Int),
        _ what: String
    ) {
        (self.rule, self.name, self.unit, self.range, self.what) = (rule, name, unit, range, what)
        (low, medium, high) = grades
    }

    /// The key of its setting.
    var key: String { "\(SettingCatalog.incidentKey(rule)).\(name.rawValue)" }

    func at(_ level: RuleSensitivity.Active) -> Int {
        switch level {
        case .low: low
        case .medium: medium
        case .high: high
        }
    }
}

/// What a rule is judged at: the grade, and the numbers in force where the
/// owner named any.
struct RuleGrade: Equatable, Sendable {
    let level: RuleSensitivity.Active
    let numbers: [RuleNumber.Name: Int]

    init(_ level: RuleSensitivity.Active, _ numbers: [RuleNumber.Name: Int] = [:]) {
        self.level = level
        self.numbers = numbers
    }

    static let low = RuleGrade(.low)
    static let medium = RuleGrade(.medium)
    static let high = RuleGrade(.high)

    subscript(number: RuleNumber) -> Int { numbers[number.name] ?? number.at(level) }

    func seconds(_ number: RuleNumber) -> TimeInterval {
        TimeInterval(self[number]) * (number.unit == .minutes ? 60 : 1)
    }

    /// A number of percents of a core.
    func cores(_ number: RuleNumber) -> CoreEquivalents { CoreEquivalents(cores: Double(self[number]) / 100) }

    /// Where an incident opened at `number` stays open to, in the same share
    /// of it as at the grade, which gives `kept`.
    func cores(_ number: RuleNumber, keeping kept: (low: Int, medium: Int, high: Int)) -> CoreEquivalents {
        let kept = switch level {
        case .low: kept.low
        case .medium: kept.medium
        case .high: kept.high
        }
        return CoreEquivalents(cores: Double(self[number] * kept) / Double(number.at(level)) / 100)
    }
}

extension RuleSettings {
    /// What `rule` is judged at; nil when it is off.
    func grade(of rule: RuleDefinition) -> RuleGrade? {
        settings.sensitivity(for: rule.id).active.map { RuleGrade($0, numbers(of: rule, at: $0)) }
    }

    /// Whether the owner named any number of `rule`.
    func hasNumbers(_ rule: RuleDefinition) -> Bool { rule.numbers.contains { values.changed[$0.key] != nil } }

    /// The numbers of every rule that has the owner's.
    var numbers: [String: [RuleNumber.Name: Int]] {
        DefaultRules.all.reduce(into: [:]) { found, rule in
            guard let level = settings.sensitivity(for: rule.id).active else { return }
            let numbers = numbers(of: rule, at: level)
            if !numbers.isEmpty { found[rule.id] = numbers }
        }
    }

    /// All the numbers of `rule` in force, the counted ones too; none where the
    /// owner named none. By the grade of `settings`: the file lacks it until
    /// `settings.json` was moved there.
    private func numbers(of rule: RuleDefinition, at level: RuleSensitivity.Active) -> [RuleNumber.Name: Int] {
        guard hasNumbers(rule) else { return [:] }
        var values = values
        values.changed[SettingCatalog.incidentKey(rule.id)] = .text(level.rawValue)
        return rule.numbers.reduce(into: [:]) { found, number in
            if case let .integer(value)? = values.value(of: number.key) { found[number.name] = value }
        }
    }
}

/// The numbers of the rules, at low, medium and high. Medium is the tuning this
/// project measured on a working machine and shipped; what the others were
/// checked against is said at the bands of `DefaultRules`.
enum RuleNumbers {
    private static let wait = "A wait under way starts anew when Saqlume's helper restarts."

    static let hostCPUOpens = RuleNumber(
        "host_cpu_sustained", .opensAt, .ofMachine, 10...99, (95, 85, 70),
        "How busy the whole computer's processor has to be for the alert.")
    static let hostCPUCloses = RuleNumber(
        "host_cpu_sustained", .closesAt, .ofMachine, 5...98, (85, 75, 60),
        "How busy the whole computer's processor may still be when the alert ends.")
    static let hostCPUHolds = RuleNumber(
        "host_cpu_sustained", .holdsFor, .minutes, 1...60, (5, 5, 5),
        "How long the processor has to stay that busy before the alert.")

    static let swapOpens = RuleNumber(
        "swap_growth", .opensAt, .mebibytes, 100...65_536, (1_536, 1_024, 512),
        "How much swap has to grow within five minutes for the alert.")
    static let swapCloses = RuleNumber(
        "swap_growth", .closesAt, .mebibytes, 50...64_512, (768, 512, 256),
        "How much swap may still grow within five minutes when the alert ends.")

    static let burstOpens = RuleNumber(
        "process_burst", .opensAt, .processes, 5...5_000, (120, 60, 30),
        "How many new processes have to appear within two minutes for the alert.")
    static let burstCloses = RuleNumber(
        "process_burst", .closesAt, .processes, 2...4_999, (80, 40, 20),
        "How many new processes may still appear within two minutes when the alert ends.")
    static let burstHolds = RuleNumber(
        "process_burst", .holdsFor, .minutes, 1...60, (5, 5, 5),
        "How long they have to keep appearing before the alert.")

    static let copiesOpen = RuleNumber(
        "identical_descendants", .opensAt, .processes, 2...1_000, (80, 60, 20),
        "How many processes of one name an agent has to run at once for the alert; scripts of one shell count together.")
    static let copiesClose = RuleNumber(
        "identical_descendants", .closesAt, .processes, 1...999, (40, 30, 10),
        "How many processes of one name an agent may still run when the alert ends.")
    static let copiesHold = RuleNumber(
        "identical_descendants", .holdsFor, .minutes, 1...60, (5, 5, 5),
        "How long it has to run that many before the alert.")

    static let loopOpens = RuleNumber(
        "suspected_agent_loop", .opensAt, .ofCore, 10...6_400, (200, 100, 70),
        "How much processor an agent that reports nothing has to use for the alert: 100 is one core, 200 two.")
    static let loopSilent = RuleNumber(
        "suspected_agent_loop", .silentFor, .minutes, 1...240, (20, 10, 5),
        "How long the agent has to have reported no progress for its load to count as a loop.")
    static let loopHolds = RuleNumber(
        "suspected_agent_loop", .holdsFor, .minutes, 1...60, (5, 5, 5),
        "How long a silent agent has to keep that load before the alert.")

    static let forgottenOpens = RuleNumber(
        "forgotten_descendant", .opensAt, .ofCore, 10...6_400, (100, 70, 50),
        "How much processor a process an agent left running has to use for the alert: 100 is one core.")
    static let forgottenIdle = RuleNumber(
        "forgotten_descendant", .waitsIdle, .minutes, 1...1_440, (30, 10, 5),
        "How long it has to use that much before the alert, when its session is silent or has ended. \(wait)")
    static let forgottenWorking = RuleNumber(
        "forgotten_descendant", .waitsWorking, .minutes, 1...1_440, (180, 60, 30),
        "How long it has to use that much before the alert, while its session works. \(wait)")

    static let stuckOpens = RuleNumber(
        "stuck_process", .opensAt, .ofCore, 10...6_400, (80, 40, 25),
        "How much processor a process no agent started has to use without a break for the alert: 100 is one core.")
    static let stuckHolds = RuleNumber(
        "stuck_process", .holdsFor, .minutes, 1...1_440, (60, 30, 15),
        "How long it has to use that much without a break before the alert. \(wait)")

    private static func twoMeasures(_ other: String) -> String {
        "; 0 turns this measure off. \(other) is judged too, and whichever comes first speaks: when the owner names "
            + "this one alone, set that to 0 and tell them so."
    }
    static let diskWarnsGiB = RuleNumber(
        "low_disk_space", .warnsGiB, .gibibytes, 0...10_000, (5, 10, 20),
        "Under how many free GiB of the disk the alert comes" + twoMeasures("warns_percent"))
    static let diskWarnsPercent = RuleNumber(
        "low_disk_space", .warnsPercent, .ofDisk, 0...80, (5, 10, 20),
        "Under what free percent of the disk the alert comes" + twoMeasures("warns_gib"))
    static let diskCriticalGiB = RuleNumber(
        "low_disk_space", .criticalGiB, .gibibytes, 0...10_000, (2, 3, 5),
        "Under how many free GiB of the disk the alert is critical" + twoMeasures("critical_percent"))
    static let diskCriticalPercent = RuleNumber(
        "low_disk_space", .criticalPercent, .ofDisk, 0...80, (2, 3, 5),
        "Under what free percent of the disk the alert is critical" + twoMeasures("critical_gib"))

    static let terminalsWarn = RuleNumber(
        "pty_pool_low", .warnsAt, .ofTerminals, 10...99, (90, 80, 70),
        "How many of the computer's terminals have to be in use for the alert.")
    static let terminalsCritical = RuleNumber(
        "pty_pool_low", .criticalAt, .ofTerminals, 11...100, (97, 95, 90),
        "How many of the computer's terminals have to be in use for the alert to be critical.")

    static let lidWarnsAhead = RuleNumber(
        "lid_hold_ending", .warnsAhead, .ofCharge, 1...50, (5, 10, 20),
        "How far above sleep.lid_release_charge, where a shut lid is let go, the alert of a low charge comes.")

    static let networkHolds = RuleNumber(
        "network_gone", .holdsFor, .seconds, 10...3_600, (120, 60, 30),
        "How long there has to be no network before it is an alert. Saqlume looks every watch.every seconds, and "
            + "notices it no more exactly than that.")

    static let batteryWarns = RuleNumber(
        "battery_low", .warnsAt, .ofCharge, 2...90, (15, 20, 30), "Under what charge of the battery the alert comes.")
    static let batteryCritical = RuleNumber(
        "battery_low", .criticalAt, .ofCharge, 1...89, (5, 10, 15),
        "Under what charge of the battery the alert is critical.")

    static let limitWarns = RuleNumber(
        "limit_low", .warnsAt, .ofLimit, 10...99, (95, 90, 80),
        "How much of a limit of Claude or Codex has to be used for the alert.")
    static let limitCritical = RuleNumber(
        "limit_low", .criticalAt, .ofLimit, 11...100, (100, 100, 95),
        "How much of a limit of Claude or Codex has to be used for the critical alert. One more comes at 100 anyway.")
}

extension SettingCatalog {
    /// Every number of a rule.
    static let ruleNumbers: [RuleNumber] = DefaultRules.all.filter(\.isEnabled).flatMap(\.numbers)

    /// The numbers that make sense only together.
    static let rulePairs: [SettingPair] = {
        func pair(
            _ lower: RuleNumber, _ upper: RuleNumber, _ apart: SettingPair.Apart, leader: RuleNumber? = nil,
            strict: Bool = true, noughtIsOff: Bool = false
        ) -> SettingPair {
            SettingPair(
                lower: lower.key, upper: upper.key, strict: strict, leader: leader?.key, apart: apart,
                noughtIsOff: noughtIsOff)
        }
        typealias N = RuleNumbers
        return [
            pair(N.hostCPUCloses, N.hostCPUOpens, .difference, leader: N.hostCPUOpens),
            pair(N.swapCloses, N.swapOpens, .share, leader: N.swapOpens),
            pair(N.burstCloses, N.burstOpens, .share, leader: N.burstOpens),
            pair(N.copiesClose, N.copiesOpen, .share, leader: N.copiesOpen),
            pair(N.diskCriticalGiB, N.diskWarnsGiB, .nearest, strict: false, noughtIsOff: true),
            pair(N.diskCriticalPercent, N.diskWarnsPercent, .nearest, strict: false, noughtIsOff: true),
            pair(N.terminalsWarn, N.terminalsCritical, .nearest),
            pair(N.batteryCritical, N.batteryWarns, .nearest),
            pair(N.limitWarns, N.limitCritical, .nearest),
        ]
    }()

    /// A setting for each of them.
    static let incidentNumbers: [SettingSpec] = ruleNumbers.map { number in
        let rule = incidentKey(number.rule)
        var words = number.what
        if let pair = rulePairs.first(where: { $0.other(than: number.key) != nil }), let other = pair.other(than: number.key) {
            if pair.leads(number.key) {
                words += " \(other) goes with it: set this one first when both are named."
            } else if pair.leads(other) {
                words += " It goes by \(other), and is less than that."
            } else {
                words += " It is \(pair.side(of: number.key).words) \(other), which moves only when it has to."
            }
        }
        words += " Until it is named, the grade of \(rule) gives it."
        let effect: @Sendable (SettingValue, SettingValues) -> String = { $1.diskWords }
        let why: @Sendable (SettingValues, SettingSurroundings) -> String? = { values, around in
            if let why = idle(number.rule, values, around) { return why }
            guard values.level(of: rule) == nil else { return nil }
            return "\(rule) is off: set it to its own_grade, which describe_settings gives, with keep_numbers: true to "
                + "turn it on with the owner's numbers"
        }
        return SettingSpec(
            key: number.key,
            brief: "alert: \(ruleBriefs[number.rule] ?? number.rule), \(number.name.rawValue)",
            what: words, unit: number.unit.rawValue, applies: .atOnce,
            kind: { _ in .integer(number.range) }, byDefault: { _ in .integer(number.medium) },
            effect: number.rule == DefaultRules.lowDiskSpace.id ? effect : nil, idle: why, rule: rule,
            stands: { values in .integer(number.at(values.level(of: rule) ?? .medium)) })
    }

    /// Why the rule never speaks as things stand.
    static func idle(_ rule: String, _ values: SettingValues, _ around: SettingSurroundings) -> String? {
        switch rule {
        case DefaultRules.lidHoldEnding.id, DefaultRules.lidHoldBroken.id: around.noLid
        case DefaultRules.lidHoldAtRisk.id: around.noLid ?? (around.linux ? "it never happens on Linux" : nil)
        case DefaultRules.lowPowerMode.id: around.linux ? "it never happens on Linux" : nil
        case DefaultRules.lowDiskSpace.id:
            DefaultRules.lowDiskSpace.numbers.allSatisfy { values.value(of: $0.key) == .integer(0) }
                ? "every number of \(incidentKey(rule)) is 0" : nil
        default: nil
        }
    }
}

extension SettingValues {
    /// The grade of the rule `key`; nil when it is off.
    func level(of key: String) -> RuleSensitivity.Active? {
        guard case let .text(name)? = value(of: key) else { return nil }
        return RuleSensitivity(rawValue: name)?.active
    }

    /// The lines the owner has of the numbers of the rule `key`.
    func ownNumbers(of key: String) -> [String] { catalog.numbers(of: key).filter { changed[$0] != nil } }

    /// What the numbers of the disk come to together.
    fileprivate var diskWords: String {
        func said(_ gib: RuleNumber, _ percent: RuleNumber) -> String? {
            let marks = [(gib, " GiB"), (percent, "% of the disk")].compactMap { number, unit -> String? in
                guard case let .integer(mark)? = value(of: number.key), mark > 0 else { return nil }
                return "\(mark)\(unit)"
            }
            return marks.isEmpty ? nil : marks.joined(separator: " or ")
        }
        let critical = said(RuleNumbers.diskCriticalGiB, RuleNumbers.diskCriticalPercent)
        guard let warns = said(RuleNumbers.diskWarnsGiB, RuleNumbers.diskWarnsPercent) else {
            return critical.map { "only a critical alert, with less than \($0) free" } ?? "no alert"
        }
        // A critical mark by a measure the warning does not have may be the
        // higher one on a large disk, and waits for the warning then.
        let alone = zip(
            [RuleNumbers.diskCriticalGiB, RuleNumbers.diskCriticalPercent],
            [RuleNumbers.diskWarnsGiB, RuleNumbers.diskWarnsPercent]
        ).contains { value(of: $0.key) != .integer(0) && value(of: $1.key) == .integer(0) }
        return "an alert with less than \(warns) free"
            + (critical.map { ", a critical one under \($0)" + (alone ? ", never before the first" : "") }
                ?? ", never a critical one")
    }
}
