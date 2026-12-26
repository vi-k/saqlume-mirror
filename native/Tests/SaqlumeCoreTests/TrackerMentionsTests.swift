import XCTest

@testable import SaqlumeCore

/// The rule of which task words name (task 527), held to the examples the
/// window's own reading is held to (`test/markdown/md_mentions_test.dart`).
final class TrackerMentionsTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Project: Decodable {
            let project: String
            let names: [String]
            let numbers: [[Int]]
            let routines: [String]
        }

        struct Said: Decodable, Equatable {
            let said: String
            let project: String
            var number: Int?
            var routine: String?
        }

        struct Case: Decodable {
            let why: String
            let text: String
            let mentions: [Said]
            var helper: [Said]?
        }

        let own: Project
        let others: [Project]
        let cases: [Case]
    }

    private func fixture() throws -> Fixture {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: root.appendingPathComponent("protocol/fixtures/tracker-mentions.json")))
    }

    private func reader(_ fixture: Fixture) -> TrackerMentions {
        TrackerMentions(
            own: fixture.own.names,
            others: fixture.others.map { other in
                TrackerNeighbour(
                    project: other.project, names: other.names,
                    numbers: TrackerNumberSet(other.numbers.flatMap { Array($0[0]...$0[1]) }),
                    routines: other.routines)
            })
    }

    func testEveryExampleIsReadAsTheWindowReadsIt() throws {
        let fixture = try fixture()
        let mentions = reader(fixture)
        XCTAssertGreaterThan(fixture.cases.count, 30)
        for example in fixture.cases {
            let found = mentions.mentions(in: example.text).map { mention in
                Fixture.Said(
                    said: String(example.text[mention.range]),
                    project: {
                        guard case .other(let project) = mention.owner else { return fixture.own.project }
                        return project
                    }(),
                    number: mention.number)
            }
            // A routine is the window's alone: no word of the owner's is
            // said to one by its key.
            let said = (example.helper ?? example.mentions).filter { $0.number != nil }
            XCTAssertEqual(found, said, "\(example.why): \(example.text)")
        }
    }

    func testAFoldersNameIsReadHoweverItsLettersAreComposed() {
        let folder = "мой".decomposedStringWithCanonicalMapping
        let mentions = TrackerMentions(
            own: [],
            others: [TrackerNeighbour(project: "/w/мой", names: [folder], numbers: .init([3]), routines: [])])
        XCTAssertEqual(mentions.mentions(in: "мой#3").map(\.owner), [.other("/w/мой")])
        XCTAssertEqual(mentions.mentions(in: folder + "#3").map(\.owner), [.other("/w/мой")])
    }

    func testWordsNamingOnlyAnotherProjectsTasksAreSaidToNoTaskHere() throws {
        let mentions = reader(try fixture())
        XCTAssertEqual(mentions.named(in: "принимаю"), .nobody)
        XCTAssertEqual(mentions.named(in: "tez #41 принимаю"), .onlyOthers)
        XCTAssertEqual(mentions.named(in: "tez#41 и sq #7, #8"), .own([7, 8]))
        XCTAssertEqual(mentions.named(in: "tez#42 принимаю"), .nobody)
    }

    func testPlainWordsKeepAnotherProjectsTaskAsAWord() throws {
        let mentions = reader(try fixture())
        XCTAssertEqual(mentions.plain("sq #527 принимаю"), "#527 принимаю")
        XCTAssertEqual(mentions.plain("sq#527, как в tez\u{A0}#41"), "#527, как в tez#41")
        XCTAssertEqual(mentions.plain("в my app #4"), "в my app#4")
        XCTAssertEqual(mentions.plain("`sq #527` и foo #7"), "`sq #527` и foo #7")
        // Two mentions over the same words crashed the helper (the review
        // of task 527, finding 5).
        XCTAssertEqual(mentions.plain("App #1#2 требования принимаю"), "App #1#2 требования принимаю")
        XCTAssertEqual(mentions.plain("App #1 #2 принимаю"), "App #1 #2 принимаю")
    }

    func testNumbersAreHeldAsRanges() {
        let numbers = TrackerNumberSet([3, 1, 2, 7, 7, 9])
        XCTAssertEqual(numbers.ranges, [1...3, 7...7, 9...9])
        XCTAssertTrue(numbers.contains(2))
        XCTAssertFalse(numbers.contains(8))
        XCTAssertFalse(TrackerNumberSet([]).contains(1))
    }
}
