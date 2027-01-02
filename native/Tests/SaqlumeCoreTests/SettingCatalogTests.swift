import XCTest

@testable import SaqlumeCore

/// The list of the settings (task 558): what a session finds one by has to be
/// there for every one, on every computer.
final class SettingCatalogTests: XCTestCase {
    private let hosts = [1, 8, 128].map { SettingHost(cores: $0, memoryBytes: UInt64($0) << 30) }

    func testEverySettingHasAKeyOfItsOwnAndWordsToBeFoundBy() {
        let keys = SettingCatalog.all.map(\.key)
        XCTAssertEqual(Set(keys).count, keys.count)
        for spec in SettingCatalog.all {
            XCTAssertTrue(SettingSpec.isKey(spec.key), spec.key)
            XCTAssertTrue((20...400).contains(spec.what.count), "\(spec.key): \(spec.what.count) characters")
        }
    }

    func testEveryDefaultIsAValueItsSettingMayHaveOnAnyComputer() {
        for spec in SettingCatalog.all {
            for host in hosts {
                let byDefault = spec.byDefault(host)
                XCTAssertEqual(spec.kind(host).taking(byDefault), byDefault, "\(spec.key) on \(host.cores) cores")
            }
        }
    }

    func testWhatLimitsTheAgentsIsUnderTheOwnersLock() {
        XCTAssertEqual(
            SettingCatalog.all.filter { $0.lock != .none }.map(\.key),
            ["agents.defer_tasks", "agents.run_commands", "agents.take_pictures", "agents.watch", "consent.arm_delay"])
        XCTAssertEqual(SettingCatalog.all.count, 189)
    }

    /// A rule without its words would be found by nobody, and words without
    /// their rule are of one that is gone.
    func testEveryRuleHasItsWords() {
        XCTAssertEqual(Set(SettingCatalog.ruleWords.keys), Set(DefaultRules.all.map(\.id)))
    }

    /// The panel's own list of what a rule measures at each setting says
    /// whether its settings differ.
    func testTheRulesWhoseSettingsActAlikeSayTheSameOfEach() {
        let settings = RuleSettings(Settings(sleepMode: .off))
        for rule in DefaultRules.all {
            let said = rule.sensitivities.compactMap(\.active).map { rule.thresholds(RuleGrade($0), settings) }
            XCTAssertEqual(rule.gradesAlike, said.allSatisfy(\.isEmpty), rule.id)
            if !rule.gradesAlike { XCTAssertNotEqual(said.first, said.last, rule.id) }
        }
    }

    func testASettingSaysWhyItDoesNothing() throws {
        let catalog = SettingCatalog(host: hosts[1])
        func idle(
            _ key: String, _ changed: [String: SettingValue] = [:], _ around: SettingSurroundings = .init()
        ) -> String? {
            catalog[key]?.idle?(SettingValues(catalog: catalog, changed: changed), around)
        }
        let desktop = SettingSurroundings(hasLid: false), linux = SettingSurroundings(linux: true)
        XCTAssertEqual(idle("sleep.with_lid_closed", [:], desktop), "this computer has no lid")
        XCTAssertNil(idle("sleep.with_lid_closed"))
        XCTAssertEqual(idle("sleep.with_lid_closed", ["sleep.prevent": .text("off")]), "sleep.prevent is off")
        XCTAssertEqual(idle("sleep.lid_limit"), "sleep.with_lid_closed is off")
        XCTAssertNil(idle("sleep.lid_limit", ["sleep.with_lid_closed": .flag(true)]))
        XCTAssertEqual(idle("telegram.repeat_every"), "telegram.on is off")
        XCTAssertNil(idle("telegram.on", [:], SettingSurroundings(chatLinked: false)))
        // By the card's name in the window: the owner is sent there.
        XCTAssertEqual(
            idle("telegram.on", ["telegram.on": .flag(true)], SettingSurroundings(chatLinked: false)),
            "no chat is linked yet: the owner links one in Saqlume's Settings, Telegram")
        XCTAssertNil(idle("incidents.lid_hold_ending"))
        XCTAssertNotNil(idle("incidents.lid_hold_ending", [:], desktop))
        XCTAssertNotNil(idle("incidents.lid_hold_at_risk", [:], linux))
        XCTAssertNotNil(idle("incidents.low_power_mode", [:], linux))
        XCTAssertNil(idle("incidents.low_power_mode"))
    }

    func testTheRunsAtOnceAreTwoUpToTheCores() throws {
        let spec = try XCTUnwrap(SettingCatalog()[Setting.runsAtOnce.key])
        XCTAssertEqual(hosts.map(spec.byDefault), [.integer(1), .integer(2), .integer(2)])
        XCTAssertEqual(hosts.map(spec.kind), [.integer(1...1), .integer(1...8), .integer(1...128)])
        XCTAssertEqual(
            spec.effect?(
                .integer(4), SettingValues(catalog: SettingCatalog(host: SettingHost(cores: 14, memoryBytes: 36 << 30)))),
            "each new run gets 3 cores and 4608 MB")
    }

    func testAKeyIsWordsJoinedByDots() {
        for good in ["runs.at_once", "a.b", "sleep.lid.battery_2"] { XCTAssertTrue(SettingSpec.isKey(good), good) }
        for bad in ["runs", "", ".", "runs.", ".runs", "Runs.at", "runs.2nd", "runs.at-once", "runs..at", "сон.час"] {
            XCTAssertFalse(SettingSpec.isKey(bad), bad)
        }
    }

    func testAKindTakesWhatItMayAndNothingElse() {
        XCTAssertEqual(SettingKind.integer(1...4).taking(.integer(4)), .integer(4))
        for wrong in [SettingValue.integer(0), .integer(5), .number(2.5), .flag(true), .text("2")] {
            XCTAssertNil(SettingKind.integer(1...4).taking(wrong))
        }
        XCTAssertEqual(SettingKind.number(0...1).taking(.integer(1)), .number(1))
        XCTAssertNil(SettingKind.flag.taking(.integer(1)))
        XCTAssertNil(SettingKind.choice(["dark", "light"]).taking(.text("blue")))
        XCTAssertNil(SettingKind.text(3).taking(.text("four")))
    }

    func testTheValuesInForceAreTheChangedAndTheDefaults() {
        let catalog = SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30))
        XCTAssertEqual(SettingValues(catalog: catalog)[.runsAtOnce], 2)
        XCTAssertEqual(SettingValues(catalog: catalog, changed: ["runs.at_once": .integer(5)])[.runsAtOnce], 5)
        XCTAssertNil(SettingValues(catalog: catalog).value(of: "runs.none"))
    }
}
