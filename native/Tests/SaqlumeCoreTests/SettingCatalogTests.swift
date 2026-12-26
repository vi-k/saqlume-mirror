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

    /// Until the window asks the owner for their press (task 560) a setting
    /// under their lock would look like one a session may change.
    func testNoSettingUnderTheOwnersLockIsListedYet() {
        XCTAssertEqual(SettingCatalog.all.filter { $0.lock == .owner }.map(\.key), [])
    }

    func testTheRunsAtOnceAreTwoUpToTheCores() throws {
        let spec = try XCTUnwrap(SettingCatalog()[Setting.runsAtOnce.key])
        XCTAssertEqual(hosts.map(spec.byDefault), [.integer(1), .integer(2), .integer(2)])
        XCTAssertEqual(hosts.map(spec.kind), [.integer(1...1), .integer(1...8), .integer(1...128)])
        XCTAssertEqual(
            spec.effect?(.integer(4), SettingHost(cores: 14, memoryBytes: 36 << 30)),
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
