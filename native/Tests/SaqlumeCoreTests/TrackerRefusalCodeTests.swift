import Foundation
import XCTest

@testable import SaqlumeCore

/// The codes the tracker refuses with, sorted by who gets them in
/// `protocol/fixtures/tracker-refusals.json` (task 361): `window` those a
/// press of the owner's may get, which `test/tracker/tracker_refusals_test.dart`
/// wants the window to say in Russian, and `session` those only a session's
/// tool gets, which stay the helper's English. A code added to the desk goes
/// into one of the two, or this fails.
final class TrackerRefusalCodeTests: XCTestCase {
    private struct Fixture: Decodable {
        let window: [String]
        let session: [String]
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    func testEveryCodeOfTheDeskIsTheWindowsOrASessions() throws {
        let fixture = try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: Self.root.appendingPathComponent("protocol/fixtures/tracker-refusals.json")))
        XCTAssertEqual(Set(fixture.window).intersection(fixture.session), [], "a code is one's or the other's")
        let named = Set(fixture.window + fixture.session)
        let used = try codes()
        XCTAssertGreaterThan(used.count, 90, "the code was not read: the desk moved?")
        XCTAssertEqual(
            used.subtracting(named).sorted(), [],
            "say the code in trackerRefusalSaid of the window and name it under window, or under session")
        XCTAssertEqual(named.subtracting(used).sorted(), [], "a code the desk no longer has")
    }

    /// The window tells this one from a request the helper cannot read, whose
    /// code it has, by how it begins (`trackerNotAProject` in
    /// `lib/tracker/tracker_offers.dart`).
    func testAFolderThatIsNoProjectIsToldByItsWords() throws {
        XCTAssertTrue(
            TrackerRouteRefusal.notAProject.routeFailureMessage.hasPrefix("A tracker is kept in a project's folder"))
        let window = try String(
            contentsOf: Self.root.appendingPathComponent("lib/tracker/tracker_offers.dart"), encoding: .utf8)
        XCTAssertTrue(window.contains(#"trackerNotAProject = "A tracker is kept in a project's folder";"#))
    }

    /// The codes as the sources have them: those of `TrackerRefusal`, and
    /// the ones a periodic task's rule and settings give `badPeriodic`.
    private func codes() throws -> Set<String> {
        let core = Self.root.appendingPathComponent("native/Sources/SaqlumeCore")
        let desk = try String(
            contentsOf: core.appendingPathComponent("Runtime/TrackerDesk.swift"), encoding: .utf8)
        let from = try XCTUnwrap(desk.range(of: "var routeFailureCode: String {"))
        let to = try XCTUnwrap(
            desk.range(of: "var routeFailureMessage: String {", range: from.upperBound..<desk.endIndex))
        var found = Self.matches(#""([a-z_]+)""#, in: String(desk[from.upperBound..<to.lowerBound]))
        let files = try XCTUnwrap(FileManager.default.enumerator(at: core, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            found.formUnion(Self.matches(#"badPeriodic\("(periodic_[a-z_]+)"\)"#, in: text))
            // What a check of the settings answers, and `PeriodicRule`'s raw
            // values, both handed to `badPeriodic`.
            guard file.lastPathComponent.hasPrefix("TrackerDesk") || file.lastPathComponent == "PeriodicRule.swift"
            else { continue }
            found.formUnion(Self.matches(#"(?:return|case \w+ =) "(periodic_[a-z_]+)""#, in: text))
        }
        return found
    }

    private static func matches(_ pattern: String, in text: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return Set(
            regex.matches(in: text, range: whole).compactMap { match in
                Range(match.range(at: 1), in: text).map { String(text[$0]) }
            })
    }
}
