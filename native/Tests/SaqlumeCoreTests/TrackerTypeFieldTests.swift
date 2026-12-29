import Foundation
import XCTest

@testable import SaqlumeCore

/// A field's value (task 425, `docs/records/2026-12-22-type-fields-design.md`):
/// what the helper stores of a value given, and how it reads one written in
/// a header. `protocol/fixtures/tracker-type-fields.json` holds the cases
/// both sides read; the window's `test/tracker/tracker_fields_test.dart`
/// reads its `readings` as this does.
final class TrackerTypeFieldTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    private struct Option: Decodable, Equatable {
        let key: String
        let name: String
    }

    private struct Summary: Decodable, Equatable {
        let key: String
        let name: String
        let kind: String
        let options: [Option]
        let important: Bool
        let owner: Bool
        let hint: String
    }

    private struct Reading: Decodable {
        let kind: String
        let options: [Option]?
        let raw: String
        let value: JSONValue?
        let problem: String?
    }

    private struct Normal: Decodable {
        let kind: String
        let options: [Option]?
        let given: JSONValue
        let stored: String?
        let refused: String?
    }

    private struct Fixture: Decodable {
        let comment: String
        let typeFile: String
        let summaryFields: [Summary]
        let readings: [Reading]
        let normalized: [Normal]

        enum CodingKeys: String, CodingKey {
            case comment, readings, normalized
            case typeFile = "type_file"
            case summaryFields = "summary_fields"
        }
    }

    private func fixture() throws -> Fixture {
        try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: Self.root.appendingPathComponent("protocol/fixtures/tracker-type-fields.json")))
    }

    private func declared(_ kind: TrackerTypeField.Kind, _ options: [String] = []) -> TrackerTypeField {
        TrackerTypeField(
            key: "f", name: "F", kind: kind, options: options.map { .init(key: $0, name: $0.uppercased()) },
            important: false, owner: false, hint: "", line: 1)
    }

    private func declared(_ kind: String, _ options: [Option]?, file: StaticString = #filePath, line: UInt = #line)
        throws -> TrackerTypeField
    {
        let kind = try XCTUnwrap(TrackerTypeField.Kind(rawValue: kind), "kind \(kind)", file: file, line: line)
        return TrackerTypeField(
            key: "f", name: "F", kind: kind, options: (options ?? []).map { .init(key: $0.key, name: $0.name) },
            important: false, owner: false, hint: "", line: 1)
    }

    func testTheFixtureReadsAsTheHelperReads() throws {
        let fixture = try fixture()
        XCTAssertFalse(fixture.readings.isEmpty)
        for reading in fixture.readings {
            let field = try declared(reading.kind, reading.options)
            let expected: TrackerFieldReading
            if let code = reading.problem {
                let problem = try XCTUnwrap(TrackerFieldProblem(rawValue: code), "code \(code)")
                expected = .problem(raw: reading.raw, problem)
            } else {
                expected = .value(try XCTUnwrap(reading.value, "\(reading.raw) has neither value nor problem"))
            }
            XCTAssertEqual(field.reading(reading.raw), expected, "\(reading.kind) \(reading.raw)")
        }
        XCTAssertFalse(fixture.normalized.isEmpty)
        for normal in fixture.normalized {
            let field = try declared(normal.kind, normal.options)
            let expected: Result<String?, TrackerFieldProblem>
            if let code = normal.refused {
                expected = .failure(try XCTUnwrap(TrackerFieldProblem(rawValue: code), "code \(code)"))
            } else {
                expected = .success(normal.stored)
            }
            XCTAssertEqual(field.normalized(normal.given), expected, "\(normal.kind) \(normal.given)")
        }
    }

    // The type's file of the fixture declares what the summary of the
    // fixture carries, so the window's reading of one is the helper's.
    func testTheFixtureTypeFileReads() throws {
        let fixture = try fixture()
        let read = try TrackerTypeFile.parse(fixture.typeFile, key: XCTUnwrap(TrackerTypeKey(rawValue: "post"))).get()
        guard case .full(let workflow) = read.document else { return XCTFail("not a full file") }
        XCTAssertEqual(workflow.warnings, [])
        XCTAssertEqual(
            read.fields.map {
                Summary(
                    key: $0.key, name: $0.name, kind: $0.kind.rawValue,
                    options: $0.options.map { Option(key: $0.key, name: $0.name) }, important: $0.important, owner: $0.owner,
                    hint: $0.hint)
            },
            fixture.summaryFields)
    }

    // A text is one line, composed, its ends trimmed; a line break anywhere,
    // even at an end, refuses rather than being cut away.
    func testNormalizedTextIsOneComposedLine() throws {
        let text = declared(.text)
        XCTAssertEqual(text.normalized(.string("  e\u{301}\n ")), .failure(.notOneLine))
        XCTAssertEqual(text.normalized(.string("a\u{2028}b")), .failure(.notOneLine))
        XCTAssertEqual(text.normalized(.string("a\tb")), .failure(.notOneLine))
        // Swift's `==` takes `é` for `e` and its accent: the scalars tell.
        let stored = try XCTUnwrap(text.normalized(.string(" e\u{301} ")).get())
        XCTAssertEqual(Array(stored.unicodeScalars), ["\u{E9}"])
        // The limit counts characters after the norm, not bytes.
        let limit = String(repeating: "д", count: 199) + "e\u{301}"
        XCTAssertEqual(text.normalized(.string(limit)), .success(limit.precomposedStringWithCanonicalMapping))
        XCTAssertEqual(text.normalized(.string(limit + "!")), .failure(.tooLong))
    }

    // A set is a set: its order and the case of its keys are the field's.
    func testTheSameSetInAnotherOrderIsTheSameValue() {
        let channels = declared(.choices, ["ru", "en", "linkedin"])
        XCTAssertEqual(channels.normalized(.array([.string("linkedin"), .string("ru")])), .success("ru, linkedin"))
        XCTAssertEqual(
            channels.normalized(.array([.string("Ru"), .string("LINKEDIN")])),
            channels.normalized(.array([.string("linkedin"), .string("ru")])))
        XCTAssertEqual(channels.reading("linkedin, ru"), channels.reading("ru, linkedin"))
        XCTAssertEqual(channels.reading("linkedin, ru"), .value(.array([.string("ru"), .string("linkedin")])))
        // A choice is stored as declared, whatever its case.
        XCTAssertEqual(declared(.choice, ["ru", "en"]).normalized(.string("EN")), .success("en"))
    }

    // Each problem has words for a refusal and the session's field_problems.
    func testEveryProblemHasWords() {
        let problems: [TrackerFieldProblem] = [
            .notADate, .notAnOption, .notAList, .notAString, .repeated, .tooLong, .notOneLine,
        ]
        XCTAssertEqual(
            problems.map(\.rawValue),
            ["not_a_date", "not_an_option", "not_a_list", "not_a_string", "repeated", "too_long", "not_one_line"])
        for problem in problems {
            XCTAssertFalse(problem.message.isEmpty, problem.rawValue)
        }
        XCTAssertEqual(Set(problems.map(\.message)).count, problems.count)
    }
}
