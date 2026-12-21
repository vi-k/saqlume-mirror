import Foundation
import XCTest

@testable import SaqlumeCore

/// The key rules exist twice — the helper checks and derives keys, the window
/// checks and fills the dialog's key field — and both are held to
/// `protocol/fixtures/routine-keys.json`.
final class RoutineKeyTests: XCTestCase {
    func testTheBoundsAndReservedWordsAreTheFixtures() throws {
        let table = try fixture()
        XCTAssertEqual(table["shortest"] as? Int, RoutineKey.shortest)
        XCTAssertEqual(table["longest"] as? Int, RoutineKey.longest)
        XCTAssertEqual(Set(try XCTUnwrap(table["reserved"] as? [String])), RoutineKey.reserved)
    }

    func testValidKeysAreTaken() throws {
        for text in try XCTUnwrap(try fixture()["valid"] as? [String]) {
            XCTAssertNil(RoutineKey.problem(text), text)
            XCTAssertEqual(RoutineKey(text)?.value, text)
        }
    }

    func testBadKeysAreRefusedAsBad() throws {
        for text in try XCTUnwrap(try fixture()["bad"] as? [String]) {
            XCTAssertEqual(RoutineKey.problem(text), .bad, text)
            XCTAssertNil(RoutineKey(text), text)
        }
    }

    func testReservedWordsAreRefusedAsReserved() {
        for text in RoutineKey.reserved {
            XCTAssertEqual(RoutineKey.problem(text), .reserved, text)
            XCTAssertNil(RoutineKey(text), text)
        }
    }

    func testStemsOfTitles() throws {
        for case let row as [String: Any] in try XCTUnwrap(try fixture()["stems"] as? [Any]) {
            let title = try XCTUnwrap(row["title"] as? String)
            XCTAssertEqual(RoutineKey.stem(title), row["stem"] as? String, title)
        }
    }

    func testDerivedKeys() throws {
        for case let row as [String: Any] in try XCTUnwrap(try fixture()["derive"] as? [Any]) {
            let taken = Set(try XCTUnwrap(row["taken"] as? [String]).compactMap(RoutineKey.init))
            let key = RoutineKey.derive(
                slug: row["slug"] as? String,
                title: try XCTUnwrap(row["title"] as? String),
                number: try XCTUnwrap(row["number"] as? Int),
                taken: taken
            )
            XCTAssertEqual(key.value, row["key"] as? String, "\(row)")
            XCTAssertNil(RoutineKey.problem(key.value))
            XCTAssertFalse(taken.contains(key))
        }
    }

    func testAKeyIsCodedAsItsString() throws {
        let key = try XCTUnwrap(RoutineKey("whats-new"))
        let data = try JSONEncoder().encode([key])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"["whats-new"]"#)
        XCTAssertEqual(try JSONDecoder().decode([RoutineKey].self, from: data), [key])
        XCTAssertThrowsError(try JSONDecoder().decode([RoutineKey].self, from: Data(#"["Bad_1"]"#.utf8)))
    }

    private func fixture() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/routine-keys.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        return try XCTUnwrap(payload as? [String: Any])
    }
}
