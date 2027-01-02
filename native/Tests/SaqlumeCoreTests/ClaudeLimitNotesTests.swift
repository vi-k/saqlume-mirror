import Foundation
@testable import SaqlumeCore
import XCTest

/// Claude Code's notes of the limit as they stand in a conversation's file
/// (task 666).
final class ClaudeLimitNotesTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).jsonl")
        try Data().write(to: url)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: url) }

    private func add(_ lines: String...) throws {
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data(lines.map { $0 + "\n" }.joined().utf8))
    }

    private func line(_ kind: String, _ at: String, _ more: String = #""isMeta":true"#) -> String {
        #"{"type":"user","message":{"role":"user","content":"[…]"},\#(more),"usageLimitNote":"\#(kind)","timestamp":"\#(at)"}"#
    }

    func testTheLastNoteIsReadAsTheFileGrows() throws {
        let notes = DarwinClaudeLimitNotes()
        XCTAssertNil(notes.last(in: url))
        try add(#"{"type":"user","message":{"role":"user","content":"hi"}}"#)
        XCTAssertNil(notes.last(in: url))
        try add(line("wrap_up", "2027-01-01T20:17:31.647Z"))
        let wrapUp = ClaudeLimitNote(
            kind: .wrapUp, at: try XCTUnwrap(ProtocolCodec.moment(from: "2027-01-01T20:17:31.647Z")))
        XCTAssertEqual(notes.last(in: url), wrapUp)
        // Kept while nothing new is said, and when a line only quotes one.
        try add(
            #"{"type":"user","message":{"role":"user","content":"\"usageLimitNote\":\"release\""},"timestamp":"2027-01-01T20:30:00.000Z"}"#,
            line("release", "2027-01-01T20:31:00.000Z", #""isMeta":false"#),
            line("release", "2027-01-01T20:32:00.000Z", #""isMeta":true,"isSidechain":true"#),
            line("something_new", "2027-01-01T20:33:00.000Z"))
        XCTAssertEqual(notes.last(in: url), wrapUp)
        try add(line("release", "2027-01-01T21:05:25.445Z"))
        XCTAssertEqual(notes.last(in: url)?.kind, .release)
        // And one read for the first time.
        XCTAssertEqual(DarwinClaudeLimitNotes().last(in: url)?.kind, .release)
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(notes.last(in: url))
    }
}
