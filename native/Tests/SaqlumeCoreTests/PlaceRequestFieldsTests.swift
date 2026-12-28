import Foundation
import XCTest

@testable import SaqlumeCore

/// What both wrappers send alike (task 548): the fields and how each is cut,
/// which an older helper reads too.
final class PlaceRequestFieldsTests: XCTestCase {
    func testTheFieldsAreThoseTheHelperReads() {
        let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
        let fields = PlaceRequestFields.common(
            label: String(repeating: "l", count: 300), command: Array(repeating: String(repeating: "w", count: 300), count: 30),
            since: Date(timeIntervalSince1970: 2_000_000_000), cwd: "/" + String(repeating: "d", count: 5_000),
            environment: ["CODEX_THREAD_ID": thread])
        XCTAssertEqual(fields, [
            "label": .string(String(repeating: "l", count: 200)),
            "command": .array(Array(repeating: .string(String(repeating: "w", count: 200)), count: 20)),
            "cwd": .string("/" + String(repeating: "d", count: 4_095)),
            "thread": .string(thread), "since": .string("2033-05-18T03:33:20.000Z"),
        ])
        let least = PlaceRequestFields.common(
            label: "l", command: ["true"], since: nil, cwd: "/w", environment: ["CODEX_THREAD_ID": "no thread"])
        XCTAssertEqual(least, ["label": .string("l"), "command": .array([.string("true")]), "cwd": .string("/w")])
    }
}
