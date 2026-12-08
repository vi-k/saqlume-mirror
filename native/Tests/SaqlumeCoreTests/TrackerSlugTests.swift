import Foundation
import XCTest
@testable import SaqlumeCore

final class TrackerSlugTests: XCTestCase {
    func testTransliteratesAndCollapses() {
        XCTAssertEqual(TrackerSlug.make("Лента задачи с картинками"), "lenta-zadachi-s-kartinkami")
        XCTAssertEqual(TrackerSlug.make("Cmd-F в консоли!"), "cmd-f-v-konsoli")
        XCTAssertEqual(TrackerSlug.make("Щука съела ёжика"), "shchuka-sela-ezhika")
        XCTAssertEqual(TrackerSlug.make("   "), "")
    }

    func testCutsAtWordBoundaryWithinForty() {
        let slug = TrackerSlug.make(String(repeating: "слово ", count: 20))
        XCTAssertLessThanOrEqual(slug.count, 40)
        XCTAssertFalse(slug.hasSuffix("-"))
        XCTAssertEqual(slug, String(repeating: "slovo-", count: 5) + "slovo")
        XCTAssertEqual(TrackerSlug.make(String(repeating: "я", count: 50)).count, 40)
    }

    func testFolderName() {
        XCTAssertEqual(
            TrackerFolderName("13-feed-images"), TrackerFolderName(number: 13, slug: "feed-images"))
        XCTAssertNil(TrackerFolderName("13")?.slug)
        XCTAssertEqual(TrackerFolderName("13")?.number, 13)
        XCTAssertNil(TrackerFolderName("013-x"))
        XCTAssertNil(TrackerFolderName("notes.md"))
        XCTAssertNil(TrackerFolderName("13x"))
        XCTAssertEqual(TrackerFolderName("13-feed-images")?.name, "13-feed-images")
        XCTAssertEqual(TrackerFolderName(number: 7, slug: nil).name, "7")
    }
}
