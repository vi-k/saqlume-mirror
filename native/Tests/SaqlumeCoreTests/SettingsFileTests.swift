import XCTest

@testable import SaqlumeCore

/// The settings file as text (task 558): what each line does, and what a
/// change leaves alone.
final class SettingsFileTests: XCTestCase {
    private let catalog = SettingCatalog(
        specs: SettingCatalog.all + [
            SettingSpec(
                key: "look.theme", brief: "the colours of the window", what: "The colours of the window, for these cases alone.", unit: nil,
                applies: .atOnce, kind: { _ in .text(20) }, byDefault: { _ in .text("system") }),
        ],
        host: SettingHost(cores: 8, memoryBytes: 16 << 30))

    private func parse(_ text: String) -> SettingsFile.Reading {
        SettingsFile.parse(Data(text.utf8), catalog: catalog)
    }

    private func replacing(_ key: String, _ value: SettingValue?, in text: String) -> String {
        String(decoding: SettingsFile.replacing(key, with: value, in: Data(text.utf8)), as: UTF8.self)
    }

    // MARK: - Reading

    func testLinesThatSetSomethingAreRead() {
        let reading = parse("# a note\n\n  runs.at_once=3   # for the week\r\nlook.theme = \"dark # blue\"")
        XCTAssertEqual(reading.values, ["runs.at_once": .integer(3), "look.theme": .text("dark # blue")])
        XCTAssertEqual(reading.problems, [])
        XCTAssertEqual(reading.broken, [])
    }

    func testAByteOrderMarkIsNoPartOfTheFirstKey() {
        XCTAssertEqual(parse("\u{FEFF}runs.at_once = 3\n").values, ["runs.at_once": .integer(3)])
    }

    func testAWrongLineSpoilsItselfAlone() {
        let reading = parse("runs.at_once = 40\nlook.theme = \"dark\"\nwhat is this\nlook.theme\n")
        XCTAssertEqual(reading.values, ["look.theme": .text("dark")])
        XCTAssertEqual(reading.broken, ["runs.at_once"])
        XCTAssertEqual(reading.problems, [
            .init(line: 1, key: "runs.at_once", found: "40", kind: .notAllowed("a whole number from 1 to 8")),
            .init(line: 3, key: nil, found: nil, kind: .malformed),
            .init(line: 4, key: "look.theme", found: nil, kind: .malformed),
        ])
    }

    /// The owner left the `=` out or spoiled the key: the line is still about
    /// that setting, which keeps what it had.
    func testALineOfAKnownSettingWithNoKeyAndValueBreaksThatSetting() {
        for wrong in [
            "runs.at_once 4", "runs.at_once: 4", "runs.at_once", "Runs.at_once = 4", "\"runs.at_once\" = 4",
            "runs.at_once 4 = 4", "runs.at_once 4  # was = 3",
        ] {
            let reading = parse(wrong + "\n")
            XCTAssertEqual(reading.values, [:], wrong)
            XCTAssertEqual(reading.broken, ["runs.at_once"], wrong)
            XCTAssertEqual(
                reading.problems, [.init(line: 1, key: "runs.at_once", found: nil, kind: .malformed)], wrong)
        }
        for other in ["runs.at_once4 4", "what runs.at_once is", "runs 4"] {
            XCTAssertEqual(parse(other).broken, [], other)
        }
    }

    func testAValueThatIsNoLiteralBreaksItsSetting() {
        for wrong in ["", "three", "[3]", "null", "3 4", "\"3"] {
            let reading = parse("runs.at_once = \(wrong)\n")
            XCTAssertEqual(reading.values, [:], wrong)
            XCTAssertEqual(reading.broken, ["runs.at_once"], wrong)
            XCTAssertEqual(reading.problems, [
                .init(line: 1, key: "runs.at_once", found: wrong, kind: .notAllowed("a whole number from 1 to 8")),
            ])
        }
    }

    func testAWholeNumberMayBeWrittenWithAPoint() {
        XCTAssertEqual(parse("runs.at_once = 3.0").values, ["runs.at_once": .integer(3)])
        XCTAssertEqual(parse("runs.at_once = 3.5").broken, ["runs.at_once"])
    }

    func testALineOfASettingUnderTheLockSetsNothing() {
        let read = parse("agents.watch = false\nagents.watch\n")
        XCTAssertEqual(read.values, [:])
        XCTAssertEqual(read.locked, ["agents.watch": .flag(false)])
        XCTAssertEqual(read.broken, [])
        XCTAssertEqual(read.problems.map(\.kind), [.malformed])
        XCTAssertEqual(read.problems.first?.key, "agents.watch")
        XCTAssertEqual(parse("agents.watch\n").broken, ["agents.watch"])
        let twice = parse("agents.watch = false\nagents.watch = true\n")
        XCTAssertEqual(twice.locked, ["agents.watch": .flag(true)])
        XCTAssertEqual(twice.problems, [.init(line: 1, key: "agents.watch", found: "false", kind: .repeated)])
    }

    func testAnUnknownSettingDoesNothingAndIsNamed() {
        let reading = parse("runs.atonce = 3\n")
        XCTAssertEqual(reading.values, [:])
        XCTAssertEqual(reading.broken, [])
        XCTAssertEqual(reading.problems, [.init(line: 1, key: "runs.atonce", found: "3", kind: .unknown)])
    }

    func testTheLastGoodLineOfAKeyCounts() {
        let twice = parse("runs.at_once = 3\nruns.at_once = 4\n")
        XCTAssertEqual(twice.values, ["runs.at_once": .integer(4)])
        XCTAssertEqual(twice.problems, [.init(line: 1, key: "runs.at_once", found: "3", kind: .repeated)])

        let spoiled = parse("runs.at_once = 3\nruns.at_once = 40\n")
        XCTAssertEqual(spoiled.values, ["runs.at_once": .integer(3)])
        XCTAssertEqual(spoiled.broken, [])
        XCTAssertEqual(spoiled.problems.map(\.line), [2])
    }

    // MARK: - Changing

    func testAChangeTouchesItsOwnLineAlone() {
        XCTAssertEqual(
            replacing(
                "runs.at_once", .integer(5),
                in: "# mine\r\n\r\n runs.at_once =3 # for the week\r\nnew.thing = {\r\nlook.theme = \"dark\""),
            "# mine\r\n\r\nruns.at_once = 5  # for the week\r\nnew.thing = {\r\nlook.theme = \"dark\"")
    }

    func testBytesThatAreNoTextStay() {
        let odd = Data("# ".utf8) + Data([0xFF, 0xFE, 0x0A])
        XCTAssertEqual(
            SettingsFile.replacing("runs.at_once", with: .integer(3), in: odd), odd + Data("runs.at_once = 3\n".utf8))
    }

    func testANewSettingGoesToTheEndOnALineOfItsOwn() {
        XCTAssertEqual(
            replacing("runs.at_once", .integer(3), in: "look.theme = \"dark\""),
            "look.theme = \"dark\"\nruns.at_once = 3\n")
        XCTAssertEqual(
            replacing("runs.at_once", .integer(3), in: "# mine\r\n"), "# mine\r\nruns.at_once = 3\r\n")
    }

    func testAnEmptyFileGetsItsHeader() {
        let made = replacing("runs.at_once", .integer(3), in: "")
        XCTAssertEqual(made, SettingsFile.header + "runs.at_once = 3\n")
        XCTAssertEqual(parse(made).problems, [])
    }

    func testAKeyWrittenTwiceIsLeftOnce() {
        XCTAssertEqual(
            replacing("runs.at_once", .integer(5), in: "runs.at_once = 3\n# between\nruns.at_once = 40\n"),
            "# between\nruns.at_once = 5\n")
    }

    func testALineOfTheKeyWithoutItsSignIsTheOneRewritten() {
        XCTAssertEqual(
            replacing("runs.at_once", .integer(5), in: "runs.at_once 4 # mine\nlook.theme = \"dark\"\n"),
            "runs.at_once = 5  # mine\nlook.theme = \"dark\"\n")
    }

    func testBackToTheDefaultTakesTheLinesAway() {
        XCTAssertEqual(
            replacing("runs.at_once", nil, in: "runs.at_once = 3\n# mine\nruns.at_once = oops\n"), "# mine\n")
        XCTAssertEqual(replacing("runs.at_once", nil, in: "# mine\n"), "# mine\n")
        XCTAssertEqual(replacing("runs.at_once", nil, in: ""), "")
    }

    func testWhatAChangeWritesReadsBack() {
        for text in ["dark", "a \"b\" # c", "x/y \\ z", "тёмная"] {
            XCTAssertEqual(parse(replacing("look.theme", .text(text), in: "")).values, ["look.theme": .text(text)])
        }
    }
}
