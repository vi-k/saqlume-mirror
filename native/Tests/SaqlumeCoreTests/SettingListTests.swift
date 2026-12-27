import XCTest

@testable import SaqlumeCore

/// Settings that are lists (task 561): what a line of the file may leave out,
/// what is refused, and that a list comes back from the file as it went.
final class SettingListTests: XCTestCase {
    private let ordered = SettingKind.parts(["state", "folder", "branch"], ordered: true)
    private let fixed = SettingKind.parts(["state", "folder", "branch"], ordered: false)
    private let rows = SettingKind.chartRows(
        charts: ["memory", "swap"], rows: ["1 memory swap", "2 swap none", "-3 none none"])

    private func taken(_ kind: SettingKind, _ words: [String]) -> [String]? {
        guard case let .list(list)? = kind.taking(.list(words)) else { return nil }
        return list
    }

    func testAPartLeftOutStandsAtItsOwnPlaceAsItShips() {
        XCTAssertEqual(taken(ordered, ["branch", "-state"]), ["branch", "folder", "-state"])
        XCTAssertEqual(taken(ordered, []), ["state", "folder", "branch"])
        XCTAssertEqual(taken(ordered, ["branch"]), ["state", "folder", "branch"])
        XCTAssertEqual(taken(rows, ["-2 swap memory"]), ["1 memory swap", "-2 swap memory", "-3 none none"])
        XCTAssertEqual(taken(rows, ["3 swap swap", "1 none none"]), ["3 swap swap", "2 swap none", "1 none none"])
    }

    /// The right end of the status bar keeps an order of its own.
    func testAnOrderNobodyChoosesIsTheShippedOne() {
        XCTAssertEqual(taken(fixed, ["branch", "-state"]), ["-state", "folder", "branch"])
    }

    func testWhatIsNotAPartOrIsToldTwiceIsRefused() {
        for words in [["state", "-state"], ["colour"], ["State"], ["-"], [""], ["--state"], ["state "]] {
            XCTAssertNil(taken(ordered, words), "\(words)")
        }
        for words in [
            ["1 memory"], ["1 memory swap swap"], ["4 memory swap"], ["1 disk none"], ["1  memory swap"],
            ["1 memory swap", "-1 none none"], ["memory swap 1"], ["- 1 memory swap"], ["01 memory swap"],
        ] { XCTAssertNil(taken(rows, words), "\(words)") }
        XCTAssertNil(ordered.taking(.text("state")))
        XCTAssertNil(SettingKind.integer(1...5).taking(.list(["1"])))
    }

    func testStepsAreCountedFromTheLowerEnd() {
        let weight = SettingKind.steps(100...900, by: 100)
        XCTAssertEqual(weight.taking(.integer(300)), .integer(300))
        for number in [0, 350, 1000] { XCTAssertNil(weight.taking(.integer(number)), "\(number)") }
    }

    func testMissingPartsAreNamed() {
        XCTAssertEqual(ordered.missing(in: .list(["-branch"])), ["state", "folder"])
        XCTAssertEqual(rows.missing(in: .list(["-3 none none", "1 memory swap"])), ["2"])
        XCTAssertEqual(ordered.missing(in: .list(["-branch", "state", "folder"])), [])
    }

    /// The line it is written as is read back as the same list, with the
    /// owner's own note after it.
    func testAListGoesToTheFileAndTheJournalAndComesBack() throws {
        let catalog = SettingCatalog(host: SettingHost(cores: 8, memoryBytes: 16 << 30))
        for spec in SettingCatalog.ofWindow where spec.kind(catalog.host).isList {
            guard case let .list(shipped) = spec.byDefault(catalog.host) else { return XCTFail(spec.key) }
            var words = shipped
            words[0] = "-" + words[0]
            let value = SettingValue.list(words)
            let reading = SettingsFile.parse(
                Data("\(spec.key) = \(value.literal)  # mine, [not] a \"list\"\n".utf8), catalog: catalog)
            XCTAssertEqual(reading.problems, [])
            XCTAssertEqual(reading.values[spec.key], value)
            XCTAssertEqual(SettingValue(value.json), value)
            let broken = SettingsFile.parse(Data("\(spec.key) = [\"x\"]\n".utf8), catalog: catalog)
            XCTAssertEqual(broken.problems.count, 1)
            XCTAssertNil(broken.values[spec.key])
        }
        XCTAssertNil(SettingValue(.array([.string("a"), .number(1)])))
    }

    /// The window's own defaults are held to the same fixture.
    func testTheDefaultsAreThoseOfTheWindow() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("protocol/fixtures/window-setting-defaults.json")
        let fixture = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: url))
        XCTAssertEqual(
            LiveHelperDaemon.windowSettings(SettingValues(catalog: SettingCatalog(), changed: [:])), fixture)
    }
}
