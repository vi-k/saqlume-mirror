import Foundation

/// A setting as the code reads it: its key and the type of its value.
struct Setting<Value: Sendable>: Sendable {
    let key: String
    let read: @Sendable (SettingValue) -> Value?
}

extension Setting where Value == Int {
    /// How many heavy runs usually go at once: the places of the load desk.
    static let runsAtOnce = Setting(key: "runs.at_once") { value in
        if case let .integer(number) = value { number } else { nil }
    }

    /// How many more may go while the machine is free (task 570).
    static let runsExtra = Setting(key: "runs.extra") { value in
        if case let .integer(number) = value { number } else { nil }
    }
}

/// Every setting there is (task 558). A session is shown this list, so a
/// value that is not here cannot be changed, and one that is has its words.
struct SettingCatalog: Sendable {
    let specs: [SettingSpec]
    let pairs: [SettingPair]
    let host: SettingHost
    private let byKey: [String: SettingSpec]
    private let pairOf: [String: SettingPair]
    private let numbersOf: [String: [String]]
    /// The shortcuts of the menu, in their order.
    let shortcuts: [String]
    private let shortcutKeys: Set<String>

    init(
        specs: [SettingSpec] = SettingCatalog.all, pairs: [SettingPair] = SettingCatalog.allPairs,
        host: SettingHost = .current
    ) {
        self.pairs = pairs
        self.specs = specs
        self.host = host
        byKey = Dictionary(specs.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        pairOf = Dictionary(
            pairs.flatMap { [($0.lower, $0), ($0.upper, $0)] }, uniquingKeysWith: { first, _ in first })
        numbersOf = specs.reduce(into: [:]) { found, spec in
            if let rule = spec.rule { found[rule, default: []].append(spec.key) }
        }
        shortcuts = specs.filter { $0.kind(host).isShortcut }.map(\.key)
        shortcutKeys = Set(shortcuts)
    }

    subscript(key: String) -> SettingSpec? { byKey[key] }

    func pair(with key: String) -> SettingPair? { pairOf[key] }

    func isShortcut(_ key: String) -> Bool { shortcutKeys.contains(key) }

    /// The numbers of the rule `key`; none of any other setting.
    func numbers(of key: String) -> [String] { numbersOf[key] ?? [] }

    static let all: [SettingSpec] =
        runs + sleep + general + ofHelper + [SectionColours.spec] + incidents + incidentNumbers + ofTheOwner + ofWindow
            + ofWindowValues + shortcuts

    private static let runs: [SettingSpec] = [
        SettingSpec(
            key: Setting.runsAtOnce.key,
            brief: "how many heavy runs go at once",
            what: "How many heavy runs (full test suites, builds, model checks) usually go at once on this computer; "
                + "the rest wait in the queue. More runs at once give each fewer cores and less memory. Fewer go "
                + "while other programs keep the computer busy, more while it is free (\(Setting.runsExtra.key)).",
            unit: "runs",
            applies: .atOnce,
            kind: { .integer(1...max(1, $0.cores)) },
            byDefault: { .integer(min(LoadBook.defaultPlaces, max(1, $0.cores))) },
            effect: { value, values in
                var values = values
                values.changed[Setting.runsAtOnce.key] = value
                return LoadShare.words(values)
            }),
        SettingSpec(
            key: Setting.runsExtra.key,
            brief: "how many more go while the computer is free",
            what: "How many heavy runs may go beyond the usual number (\(Setting.runsAtOnce.key)) while the computer "
                + "has had free cores and memory for some minutes; 0 for never.",
            unit: "runs",
            applies: .atOnce,
            kind: { .integer(0...max(1, $0.cores)) },
            byDefault: { _ in .integer(1) }),
    ]
}

/// The settings in force: what the owner changed, and the defaults for the
/// rest.
struct SettingValues: Sendable {
    let catalog: SettingCatalog
    /// The changed ones alone, each a value its setting may have.
    var changed: [String: SettingValue]

    init(catalog: SettingCatalog, changed: [String: SettingValue] = [:]) {
        self.catalog = catalog
        self.changed = changed
    }

    /// The value of `key` in force; nil for a key that is no setting.
    func value(of key: String) -> SettingValue? {
        guard let standing = standing(key) else { return nil }
        if displacing(key) != nil { return .text("") }
        return changed[key] ?? fitted(key, standing) ?? standing
    }

    /// The value of `key` while neither it nor its other half is named: the
    /// default, and for a number of a rule what its grade gives.
    func standing(_ key: String) -> SettingValue? {
        guard let spec = catalog[key] else { return nil }
        return spec.stands?(self) ?? spec.byDefault(catalog.host)
    }

    /// Whether `key` is a number of a rule that is off: no grade gives it
    /// then, and a line alone keeps what the owner named.
    func isUngraded(_ key: String) -> Bool { catalog[key]?.rule.map { level(of: $0) == nil } ?? false }

    /// The setting `key` goes by, being a half of a pair of which only the
    /// other was changed, or a shortcut whose default another was given.
    func leader(of key: String) -> String? {
        if let holder = displacing(key) { return holder }
        guard changed[key] == nil, let other = catalog.pair(with: key)?.other(than: key), changed[other] != nil
        else { return nil }
        return other
    }

    /// The value of `key` its other half gives it, where that is not the
    /// default.
    func counted(_ key: String) -> SettingValue? {
        guard leader(of: key) != nil, let value = value(of: key), value != standing(key)
        else { return nil }
        return value
    }

    /// `current` of `key`, or what it has to be beside its changed other half.
    func fitted(_ key: String, _ current: SettingValue) -> SettingValue? {
        guard let pair = catalog.pair(with: key), let other = pair.other(than: key),
              case let .integer(value)? = changed[other], case let .integer(current) = current,
              case let .integer(own)? = standing(key), case let .integer(others)? = standing(other),
              case let .integer(range)? = catalog[key]?.kind(catalog.host)
        else { return nil }
        let fitted = pair.fitted(key, current, beside: value, standing: own, against: others)
        return .integer(min(max(fitted, range.lowerBound), range.upperBound))
    }

    subscript<Value>(_ setting: Setting<Value>) -> Value {
        guard let found = value(of: setting.key).flatMap(setting.read) else {
            preconditionFailure("the catalog has no \(setting.key) of this type")
        }
        return found
    }
}

/// The values in force, asked anew each time by whoever goes by them.
typealias SettingsInForce = @Sendable () -> SettingValues

extension SettingValues {
    /// Nothing changed from the defaults.
    static let untouched = SettingValues(catalog: SettingCatalog())
}

extension LoadShare {
    /// What a run gets by `values`, for an agent.
    static func words(_ values: SettingValues) -> String {
        let share = of(
            ncpu: values.catalog.host.cores, memsize: values.catalog.host.memoryBytes, places: values[.runsAtOnce],
            memoryPercent: values[.memoryShare])
        return "each new run gets \(share.cpus) cores and \(share.memoryMB) MB"
    }
}
