import Foundation
import XCTest

@testable import SaqlumeCore

/// The search of the tracker by its fields (task 492), by the table of cases
/// the window's `test/tracker/tracker_search_test.dart` reads too:
/// `protocol/fixtures/tracker-field-search.json`.
final class TrackerSearchTests: XCTestCase {
    private struct Case: Decodable {
        let query: String
        let number: Int
        let title: String
        let values: [String: String]
        let finds: Bool
    }

    private struct Shown: Decodable {
        let key: String
        let value: String
        let shown: String
    }

    private struct Fixture: Decodable {
        let comment: String
        let typeFile: String
        let fields: JSONValue
        let cases: [Case]
        let shown: [Shown]

        enum CodingKeys: String, CodingKey {
            case comment, fields, cases, shown
            case typeFile = "type_file"
        }
    }

    private func fixture() throws -> Fixture {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: root.appendingPathComponent("protocol/fixtures/tracker-field-search.json")))
    }

    private func declared(_ fixture: Fixture) throws -> [TrackerTypeField] {
        let read = try TrackerTypeFile.parse(fixture.typeFile, key: XCTUnwrap(TrackerTypeKey(rawValue: "port"))).get()
        guard case .full(let workflow) = read.document else { throw CocoaError(.coderInvalidValue) }
        XCTAssertEqual(workflow.warnings, [])
        return read.fields
    }

    func testTheCasesBothSidesRead() throws {
        let fixture = try fixture()
        let fields = try declared(fixture)
        XCTAssertFalse(fixture.cases.isEmpty)
        for one in fixture.cases {
            XCTAssertEqual(
                TrackerSearch(one.query).finds(number: one.number, title: one.title, values: one.values) { fields },
                one.finds, "\(one)")
        }
    }

    /// An address one of a field's links makes is its number (task 638), as
    /// the window shows it.
    func testAnAddressOfALinkIsItsNumber() throws {
        let fixture = try fixture()
        let fields = try declared(fixture)
        XCTAssertFalse(fixture.shown.isEmpty)
        for one in fixture.shown {
            let field = try XCTUnwrap(fields.first { $0.key == one.key })
            XCTAssertEqual(field.numbered(one.value), one.shown, one.value)
        }
    }

    /// What the window reads the cases against is what the type's file says,
    /// its links with it.
    func testTheSummaryCarriesTheFieldsAndTheirLinks() throws {
        let fixture = try fixture()
        XCTAssertEqual(
            .array(try declared(fixture).map(LiveHelperDaemon.fieldSummary)), fixture.fields)
    }

    private func row(_ number: Int, _ title: String, _ values: [String: String]) -> TrackerArchiveRow {
        TrackerArchiveRow(
            number: number, kind: .task, status: .done, title: title, epic: nil, path: "\(number)-x",
            created: "2026-12-14T10:00:00+05:00", closed: "2026-12-21T18:00:00+05:00", commit: "", fields: values)
    }

    func testTheArchiveIsSearchedByTheFieldsOfEachRow() throws {
        let fields = try declared(try fixture())
        let archive = TrackerArchive(rows: [
            row(3, "Экран", ["mr": "!12"]), row(12, "Кнопка", [:]), row(4, "Экран", ["mr": "!12"]),
        ])
        let found = archive.search("12", limit: nil) { $0.number == 4 ? [] : fields }
        XCTAssertEqual(Set(found.map(\.number)), [3, 12])
        XCTAssertEqual(archive.search("12", limit: nil).map(\.number), [12])
    }
}
