import Foundation
import XCTest
@testable import SaqlumeCore

/// The help on saqlume (task 624): the READMEs cut into topics.
final class HelpBookTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func read(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    func testTheTwoLanguagesOfTheReadmeKeepTheSameTopics() throws {
        for (names, linux) in [(["README.md", "README.ru.md"], false), (["README.linux.md", "README.linux.ru.md"], true)] {
            let english = try read(names[0])
            let translated = try read(names[1])
            let original = HelpBook(english: english)
            let shown = HelpBook(english: english, translated: translated)
            XCTAssertEqual(original.topics.map(\.key), shown.topics.map(\.key))
            // A translation with other topics is passed over for the original:
            // the texts then would be the same.
            for (one, other) in zip(original.topics, shown.topics) {
                XCTAssertNotEqual(one.text, other.text, "\(one.key) is not translated")
            }
            XCTAssertEqual(Set(original.topics.map(\.key)).count, original.topics.count)
            if !linux { XCTAssertGreaterThan(original.topics.count, 80) }
        }
    }

    /// A topic is what an agent reads into its context for one question, and
    /// the overview what it retells.
    func testNoTopicIsTooLongToRead() throws {
        let english = try read("README.md")
        for book in [HelpBook(english: english), HelpBook(english: english, translated: try read("README.ru.md"))] {
            for topic in book.topics {
                XCTAssertLessThanOrEqual(topic.text.count, 12_000, "\(topic.key): give a paragraph of it bold first words")
            }
            XCTAssertFalse(book.overview.isEmpty)
            XCTAssertLessThanOrEqual(book.overview.count, 1_500)
            XCTAssertFalse(book.overview.contains("⌘"), "one overview serves the Mac and Linux")
        }
    }

    func testTheTopicsAQuestionIsLikelyToNeedHaveKeysOfTheirOwn() throws {
        let book = HelpBook(english: try read("README.md"), translated: try read("README.ru.md"))
        for key in ["explorer", "keeps-the-mac-awake", "task-tracker", "routines", "phone-lease", "heavy-runs", "agent-hooks"] {
            XCTAssertNotNil(book.topic(key), key)
        }
        XCTAssertEqual(book.topic("explorer")?.title, "Explorer")
    }

    func testATopicBeginsAtAHeadingAtABoldLeadAndAtAPointOfTheListOnly() {
        let book = HelpBook(english: """
            # App

            Intro.

            ## In short

            - **Does.** Things.

            ## Using it

            Words. **Not a lead.** More.

            **Explorer.** The files.

            ```sh
            ## not a heading

            **Not a lead.**
            ```

            **bold** words that open a paragraph.

            - **A point.** Of another list.

            **A lead that runs on into the next
            line.** Its words.

            ## What it does

            - **Keeps the Mac awake** while agents work,
              and longer.
            - **Warns**, if asked.

            ### Explorer

            Another.
            """)
        XCTAssertEqual(book.overview, "- **Does.** Things.")
        XCTAssertEqual(book.topics.map(\.key), [
            "using-it", "explorer", "a-lead-that-runs-on-into-the-next-line", "keeps-the-mac-awake", "warns", "explorer-2",
        ])
        XCTAssertTrue(book.topic("explorer")!.text.contains("- **A point.** Of another list."))
        XCTAssertEqual(book.topic("keeps-the-mac-awake")!.text, "- **Keeps the Mac awake** while agents work,\n  and longer.")
    }

    func testATranslationWithOtherTopicsIsNotUsed() {
        let english = "## In short\n\nA.\n\n## One\n\nB.\n"
        let book = HelpBook(english: english, translated: "## Коротко\n\nА.\n\n## Раз\n\nБ.\n\n## Два\n\nВ.\n")
        XCTAssertEqual(book, HelpBook(english: english))
        XCTAssertEqual(HelpBook(english: english, translated: "## Коротко\n\nА.\n\n## Раз\n\nБ.\n").topics.map(\.title), ["Раз"])
    }

    func testOnLinuxItsOwnTopicsStandBesideTheRestAndAreSaidToBeRight() throws {
        let directory = root
        let book = try XCTUnwrap(HelpBook(directory: directory, language: .ru, linux: true))
        XCTAssertEqual(book.topic("linux-how-it-differs-from-the-mac")?.title, "Чем Linux отличается от Mac")
        XCTAssertTrue(HelpAnswer(book: book, door: .resource, linux: true).overview.contains("linux-how-it-differs-from-the-mac"))
        XCTAssertNil(HelpBook(directory: directory, language: .ru, linux: false)?.topic("linux-how-it-differs-from-the-mac"))
    }

    func testTheOverviewNamesTheDoorTheAgentHas() throws {
        let book = try XCTUnwrap(HelpBook(directory: root, language: .en, linux: false))
        XCTAssertTrue(HelpAnswer(book: book, door: .resource, linux: false).overview.contains("saqlume://help/<key>"))
        XCTAssertTrue(HelpAnswer(book: book, door: .tool, linux: false).overview.contains("describe_help {topic: <key>}"))
        XCTAssertNil(HelpBook(directory: root.appendingPathComponent("scripts"), language: .en, linux: false))
    }
}
