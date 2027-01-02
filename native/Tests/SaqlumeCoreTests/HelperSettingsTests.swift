import XCTest

@testable import SaqlumeCore

/// The settings the code reads out of `Settings` (task 559).
final class HelperSettingsTests: XCTestCase {
    private let host = SettingHost(cores: 8, memoryBytes: 16 << 30)

    func testEverySettingOfTheStateStandsInTheTableOnce() {
        XCTAssertEqual(
            HelperSettings.fields.map(\.key).sorted(),
            SettingCatalog.all.map(\.key)
                .filter { ![Setting.runsAtOnce.key, Setting.runsExtra.key].contains($0) && !SettingCatalog.isOfWindow($0) }
                .filter { !SettingCatalog.isWindowValue($0) && $0 != SectionColours.key }
                .filter { key in !(SettingCatalog.ofHelper + SettingCatalog.incidentNumbers).contains { $0.key == key } }
                .sorted())
        XCTAssertEqual(
            HelperSettings.ofState.map(\.key),
            ["agents.defer_tasks", "agents.run_commands", "agents.take_pictures", "agents.watch", "consent.arm_delay"])
    }

    func testEveryValueASettingMayHaveIsReadBackAsItWasWritten() throws {
        let catalog = SettingCatalog(host: host)
        for field in HelperSettings.fields {
            let spec = try XCTUnwrap(catalog[field.key])
            for value in Self.values(of: spec.kind(host)) {
                var settings = Settings(sleepMode: .agentsOnly)
                field.set(&settings, value)
                XCTAssertEqual(field.get(settings), value, field.key)
            }
            XCTAssertEqual(field.get(Settings(sleepMode: .agentsOnly)), spec.byDefault(host), field.key)
        }
    }

    /// One field for one setting: writing it moves no other.
    func testAFieldMovesItsOwnSettingAlone() throws {
        let catalog = SettingCatalog(host: host)
        for field in HelperSettings.fields {
            let spec = try XCTUnwrap(catalog[field.key])
            var settings = Settings(sleepMode: .agentsOnly)
            field.set(&settings, try XCTUnwrap(Self.values(of: spec.kind(host)).first { $0 != spec.byDefault(host) }))
            let moved = HelperSettings.fields.filter { $0.get(settings) != $0.get(Settings(sleepMode: .agentsOnly)) }
            XCTAssertEqual(moved.map(\.key), [field.key])
            field.set(&settings, spec.byDefault(host))
            XCTAssertEqual(settings, Settings(sleepMode: .agentsOnly))
        }
    }

    func testWhatIsInForceStandsOverTheStateAndLeavesItAlone() {
        var state = Settings(sleepMode: .always, monitoringEnabled: false)
        state.agentRunPolicy = .deny
        state.theme = .dark
        let values = SettingValues(
            catalog: SettingCatalog(host: host),
            changed: ["app.theme": .text("light"), "sleep.lid_limit": .integer(60), "agents.watch": .flag(true),
                      "incidents.swap_growth": .text("off")])
        let view = state.taking(values)
        XCTAssertEqual(view.theme, .light)
        XCTAssertEqual(view.sleepMode, .agentsOnly)
        XCTAssertEqual(view.lidHoldTimeLimitSeconds, 3_600)
        XCTAssertEqual(view.ruleSensitivities, ["swap_growth": .off])
        XCTAssertEqual(view.agentRunPolicy, .deny)
        XCTAssertFalse(view.monitoringEnabled)
    }

    static func values(of kind: SettingKind) -> [SettingValue] {
        switch kind {
        case let .integer(range): [.integer(range.lowerBound), .integer(range.upperBound), .integer(7)]
        case let .number(range): [.number(range.lowerBound), .number(range.upperBound)]
        case .flag: [.flag(true), .flag(false)]
        case let .choice(options): options.map(SettingValue.text)
        case .text: [.text("a")]
        case let .steps(range, step): [.integer(range.lowerBound), .integer(range.lowerBound + step)]
        case let .parts(names): [.list(names), .list(["-\(names[0])"] + names.dropFirst())]
        case let .chartRows(_, rows): [.list(rows), .list(rows.reversed())]
        case .logins: [.list([]), .list(["/shared", "c1"])]
        case let .colours(colours) where colours.sections: [.list([]), .list(["blue agents_terminals", "red ~/work/app"])]
        case let .colours(colours):
            [.list([]), .list(["blue \(colours.names?.first ?? "~/work/app#main")", "red \(colours.names?.last ?? "~/work/app#test")"])]
        case let .shortcut(linux): [.text(""), .text(linux ? "ctrl+shift+k" : "cmd+k")]
        }
    }
}
