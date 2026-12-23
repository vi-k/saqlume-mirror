import Foundation
import XCTest

@testable import SaqlumeCore

final class TrackerArchiveTests: XCTestCase {
    private let sha = String(repeating: "a1", count: 20)

    private func row(
        _ number: Int, kind: TrackerArchiveKind = .task, status: TrackerArchiveStatus = .done,
        title: String = "t", epic: Int? = nil, closed: String? = nil
    ) -> TrackerArchiveRow {
        TrackerArchiveRow(
            number: number, kind: kind, status: status, title: title, epic: epic,
            path: "\(number)-x", created: nil, closed: closed, commit: sha)
    }

    private func line(_ edit: (inout [String: Any]) -> Void = { _ in }) -> Data {
        var object: [String: Any] = [
            "number": 12, "kind": "task", "status": "done", "title": "t", "epic": 8,
            "path": "8-a/12-b", "created": NSNull(), "closed": NSNull(), "commit": sha,
        ]
        edit(&object)
        var data = try! JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        return data
    }

    func testRoundTripKeepsKeyOrder() throws {
        let text =
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"мини-карта \\\"истории\\\" a/b\","
            + "\"epic\":8,\"release\":null,\"path\":\"8-tracker/12-mini-karta\",\"created\":\"2026-11-19T12:08:53+05:00\","
            + "\"closed\":\"2026-11-30T14:02:11+05:00\",\"commit\":\"\(sha)\"}\n"
            + "{\"number\":13,\"kind\":\"epic\",\"status\":\"closed\",\"title\":\"e\",\"epic\":null,"
            + "\"release\":null,\"path\":\"13-e\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\"}\n"
        let archive = try XCTUnwrap(TrackerArchive.parse(Data(text.utf8)))
        XCTAssertEqual(archive.rows.map(\.number), [12, 13])
        XCTAssertEqual(String(decoding: archive.rendered(), as: UTF8.self), text)
        XCTAssertEqual(archive.version, TrackerArchive.blobHash(Data(text.utf8)))
    }

    func testEmptyFileIsAnEmptyArchive() throws {
        let archive = try XCTUnwrap(TrackerArchive.parse(Data()))
        XCTAssertTrue(archive.rows.isEmpty)
        XCTAssertEqual(archive.rendered(), Data())
    }

    func testRejectsEachBrokenRule() {
        XCTAssertNotNil(TrackerArchive.parse(line()))
        var noNewline = line()
        noNewline.removeLast()
        XCTAssertNil(TrackerArchive.parse(noNewline), "no trailing newline")
        XCTAssertNil(TrackerArchive.parse(Data("not json\n".utf8)))
        XCTAssertNil(TrackerArchive.parse(line { $0.removeValue(forKey: "title") }), "missing")
        XCTAssertNil(TrackerArchive.parse(line { $0["title"] = 5 }), "wrong type")
        XCTAssertNil(TrackerArchive.parse(line { $0["epic"] = "8" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["number"] = true }))
        XCTAssertNil(TrackerArchive.parse(line { $0["number"] = 1.5 }))
        XCTAssertNil(TrackerArchive.parse(line { $0["number"] = 0 }))
        XCTAssertNil(TrackerArchive.parse(line { $0["number"] = -3 }))
        XCTAssertNil(TrackerArchive.parse(line { $0["kind"] = "story" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["status"] = "closed" }), "task closed")
        XCTAssertNil(
            TrackerArchive.parse(line { $0["kind"] = "epic"; $0["status"] = "done" }), "epic done")
        XCTAssertNotNil(
            TrackerArchive.parse(line { $0["kind"] = "epic"; $0["status"] = "closed" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["path"] = "" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["path"] = "/a" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["path"] = "a/../b" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["path"] = ".." }))
        XCTAssertNil(TrackerArchive.parse(line { $0["commit"] = "abc" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["commit"] = String(repeating: "A", count: 40) }))
        XCTAssertNil(TrackerArchive.parse(line { $0["commit"] = String(repeating: "g", count: 40) }))
        XCTAssertNil(TrackerArchive.parse(line() + line()), "number twice")
        XCTAssertNil(TrackerArchive.parse(line() + Data("\n".utf8)), "blank line")
    }

    func testSearchByNumberHashAndTitle() {
        let archive = TrackerArchive(rows: [
            row(3, title: "Другое"), row(12, title: "Мини-карта истории"),
        ])
        XCTAssertEqual(archive.search("", limit: nil).count, 2)
        XCTAssertEqual(archive.search("12", limit: nil).map(\.number), [12])
        XCTAssertEqual(archive.search("#12", limit: nil).map(\.number), [12])
        XCTAssertEqual(archive.search("КАРТА", limit: nil).map(\.number), [12])
        XCTAssertEqual(archive.search("", limit: 1).count, 1)
    }

    func testSearchOrderPutsUndatedLast() {
        let archive = TrackerArchive(rows: [
            row(1), row(2, closed: "2026-11-01T10:00:00+00:00"),
            row(3, closed: "2026-11-02T10:00:00+00:00"), row(4),
            row(5, closed: "2026-11-02T10:00:00+00:00"),
        ])
        XCTAssertEqual(archive.search("", limit: nil).map(\.number), [5, 3, 2, 4, 1])
    }

    func testSearchComparesStampsAsDates() {
        let archive = TrackerArchive(rows: [
            row(1, closed: "2026-11-30T14:00:00+05:00"),
            row(2, closed: "2026-11-30T10:00:00+00:00"),
        ])
        XCTAssertEqual(archive.search("", limit: nil).map(\.number), [2, 1])
    }

    func testEpicCounts() {
        let archive = TrackerArchive(rows: [
            row(1, epic: 8), row(2, status: .dropped, epic: 8), row(3, epic: 8),
            row(4, epic: 9), row(5), row(8, kind: .epic, status: .closed),
            row(9, kind: .epic, status: .closed, epic: 8),
        ])
        let counts = archive.epicCounts()
        XCTAssertEqual(counts[8]?.done, 2)
        XCTAssertEqual(counts[8]?.dropped, 1)
        XCTAssertEqual(counts[9]?.done, 1)
        XCTAssertEqual(counts[9]?.dropped, 0)
        XCTAssertEqual(counts.count, 2)
    }

    func testAddingRemovingDetaching() {
        let archive = TrackerArchive(rows: []).adding([row(5, epic: 8), row(2, epic: 8)])
        XCTAssertEqual(archive.rows.map(\.number), [2, 5])
        XCTAssertEqual(archive.row(5)?.number, 5)
        XCTAssertNil(archive.row(6))
        XCTAssertEqual(archive.removing([2]).rows.map(\.number), [5])
        XCTAssertEqual(archive.detaching(epic: 8).rows.compactMap(\.epic), [])
        XCTAssertEqual(archive.version, TrackerArchive.blobHash(archive.rendered()))
    }

    func testBlobHashMatchesGit() throws {
        for text in ["", "hello\n", "мини\n"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: TrackerHistory.git() ?? "/usr/bin/git")
            process.arguments = ["hash-object", "--stdin"]
            let input = Pipe()
            let output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            input.fileHandleForWriting.write(Data(text.utf8))
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let expected = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(TrackerArchive.blobHash(Data(text.utf8)), expected)
        }
    }

    func testArchiveRowsWithoutReleaseReadAsNone() throws {
        let old =
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":8,"
            + "\"path\":\"8-a/12-b\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\"}\n"
        let archive = try XCTUnwrap(TrackerArchive.parse(Data(old.utf8)))
        XCTAssertNil(archive.rows[0].release)
        let rewritten = String(decoding: archive.rendered(), as: UTF8.self)
        XCTAssertEqual(
            rewritten,
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":8,"
                + "\"release\":null,\"path\":\"8-a/12-b\",\"created\":null,\"closed\":null,"
                + "\"commit\":\"\(sha)\"}\n")
    }

    /// Task 82: a row keeps the task's kind, tags and stages after
    /// `commit`, and the cycle it went by.
    func testANewRowKeepsKindTagsAndStages() throws {
        let text =
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":null,"
            + "\"release\":null,\"path\":\"12-t\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\","
            + "\"type\":\"bug\",\"tags\":[\"ui\",\"pay\"],\"cycle\":[{\"id\":\"plan\",\"name\":\"План\","
            + "\"gate\":false,\"optional\":true},{\"id\":\"build\",\"name\":\"Build\",\"gate\":true,"
            + "\"optional\":false},{\"id\":\"trial\",\"name\":\"Trial\",\"gate\":true,"
            + "\"optional\":true,\"gate_entered\":true}],\"stage\":\"build\","
            + "\"entered\":[\"plan\",\"build\"],"
            + "\"skipped\":[\"requirements\"]}\n"

        let archive = try XCTUnwrap(TrackerArchive.parse(Data(text.utf8)))

        let row = archive.rows[0]
        XCTAssertEqual(row.type, .bug)
        XCTAssertEqual(row.tags, ["ui", "pay"])
        XCTAssertEqual(
            row.cycle,
            [
                TrackerArchiveStage(id: "plan", name: "План", gate: false, optional: true),
                TrackerArchiveStage(id: "build", name: "Build", gate: true, optional: false),
                // A gate that holds once entered keeps its mark (task 121).
                TrackerArchiveStage(
                    id: "trial", name: "Trial", gate: true, optional: true, gateOnEntry: true),
            ])
        XCTAssertEqual(row.stage, "build")
        XCTAssertEqual(row.entered, ["plan", "build"])
        XCTAssertEqual(row.skipped, ["requirements"])
        XCTAssertEqual(String(decoding: archive.rendered(), as: UTF8.self), text)
    }

    /// Important 1 of the final review of task 82: a key of task 82 of
    /// another shape — a newer build's, a hand's, a null — does not refuse
    /// the index, which the helper would restore from an older version and
    /// lose the rows archived since. The row reads as an old one, all six
    /// keys gone, and the fill writes them again from its snapshot.
    func testAWrongShapedNewKeyReadsAsAnOldRow() throws {
        let edits: [(String, (inout [String: Any]) -> Void)] = [
            ("tags", { $0["tags"] = "ui" }),
            ("cycle", { $0["cycle"] = [["id": 1]] }),
            ("cycle", { $0["cycle"] = "plan" }),
            (
                "cycle",
                {
                    $0["cycle"] = [
                        ["id": "plan", "name": "Plan", "gate": true, "optional": true, "gate_entered": "yes"]
                    ]
                }
            ),
            ("entered", { $0["entered"] = [1] }),
            ("skipped", { $0["skipped"] = NSNull() }),
            ("stage", { $0["stage"] = 3 }),
            ("stage", { $0["stage"] = NSNull() }),
            ("type", { $0["type"] = 2 }),
        ]
        for (key, edit) in edits {
            let archive = try XCTUnwrap(
                TrackerArchive.parse(line {
                    $0["type"] = "bug"
                    $0["tags"] = ["pay"]
                    $0["cycle"] = [["id": "plan", "name": "Plan", "gate": false, "optional": false]]
                    $0["stage"] = "plan"
                    $0["entered"] = ["plan"]
                    $0["skipped"] = ["build"]
                    edit(&$0)
                }), key)
            let row = archive.rows[0]
            XCTAssertNil(row.cycle, key)
            XCTAssertNil(row.type, key)
            XCTAssertEqual(row.tags, [], key)
            XCTAssertNil(row.stage, key)
            XCTAssertEqual(row.entered, [], key)
            XCTAssertEqual(row.skipped, [], key)
            XCTAssertEqual(row.number, 12, key)
            XCTAssertEqual(row.epic, 8, key)
        }
    }

    /// A row from before task 82: no cycle, nothing else, and written back
    /// as it was.
    func testAnOldRowHasNoCycle() throws {
        let text =
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":8,"
            + "\"release\":null,\"path\":\"8-a/12-b\",\"created\":null,\"closed\":null,"
            + "\"commit\":\"\(sha)\"}\n"

        let archive = try XCTUnwrap(TrackerArchive.parse(Data(text.utf8)))

        let row = archive.rows[0]
        XCTAssertNil(row.cycle)
        XCTAssertNil(row.type)
        XCTAssertEqual(row.tags, [])
        XCTAssertNil(row.stage)
        XCTAssertEqual(row.entered, [])
        XCTAssertEqual(row.skipped, [])
        XCTAssertEqual(row.epic, 8)
        XCTAssertEqual(String(decoding: archive.rendered(), as: UTF8.self), text)
    }

    /// An item that goes by no cycle has an empty one, not none: its row is
    /// new, and nothing fills it again.
    func testAnEmptyCycleIsWritten() throws {
        var item = row(14, kind: .epic, status: .closed)
        item.cycle = []

        let text = String(decoding: TrackerArchive(rows: [item]).rendered(), as: UTF8.self)

        XCTAssertTrue(text.hasSuffix(",\"commit\":\"\(sha)\",\"cycle\":[]}\n"), text)
        XCTAssertEqual(TrackerArchive.parse(Data(text.utf8))?.rows[0].cycle, [])
    }

    /// A task whose epic leaves keeps its kind, tags and stages: only the
    /// epic number goes (task 82).
    func testDetachingAnEpicKeepsTheNewKeys() {
        var item = row(12, epic: 8)
        item.type = .bug
        item.tags = ["ui"]
        item.cycle = [TrackerArchiveStage(id: "build", name: "Build", gate: false, optional: false)]
        item.stage = "build"
        item.entered = ["build"]
        item.skipped = ["plan"]

        let detached = TrackerArchive(rows: [item]).detaching(epic: 8).rows[0]

        XCTAssertNil(detached.epic)
        XCTAssertEqual(detached.type, .bug)
        XCTAssertEqual(detached.tags, ["ui"])
        XCTAssertEqual(detached.cycle, item.cycle)
        XCTAssertEqual(detached.stage, "build")
        XCTAssertEqual(detached.entered, ["build"])
        XCTAssertEqual(detached.skipped, ["plan"])
    }

    func testAClosedReleaseRowRoundTrips() throws {
        let text =
            "{\"number\":14,\"kind\":\"release\",\"status\":\"closed\",\"title\":\"r\",\"epic\":null,"
            + "\"release\":null,\"path\":\"14-r\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\"}\n"
            + "{\"number\":15,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":null,"
            + "\"release\":14,\"path\":\"15-t\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\"}\n"
        let archive = try XCTUnwrap(TrackerArchive.parse(Data(text.utf8)))
        XCTAssertEqual(archive.rows[0].kind, .release)
        XCTAssertEqual(archive.rows[1].release, 14)
        XCTAssertEqual(String(decoding: archive.rendered(), as: UTF8.self), text)
        XCTAssertNil(TrackerArchive.parse(line { $0["kind"] = "release"; $0["status"] = "done" }))
        XCTAssertNil(TrackerArchive.parse(line { $0["release"] = 0 }))
        XCTAssertNil(TrackerArchive.parse(line { $0["release"] = "7" }))
    }

    /// Task 182: the session that held the item at its close, last of the
    /// keys; a row without it, as every row before it, reads with none and
    /// is written back without it.
    func testTheHolderAtTheCloseRoundTrips() throws {
        let held =
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":null,"
            + "\"release\":null,\"path\":\"12-t\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\","
            + "\"type\":\"bug\",\"held_by\":\"claude 7f3a\"}\n"
        let old =
            "{\"number\":13,\"kind\":\"task\",\"status\":\"dropped\",\"title\":\"o\",\"epic\":null,"
            + "\"release\":null,\"path\":\"13-o\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\"}\n"
        let archive = try XCTUnwrap(TrackerArchive.parse(Data((held + old).utf8)))
        XCTAssertEqual(archive.rows[0].heldBy, "claude 7f3a")
        XCTAssertEqual(archive.rows[0].type, .bug)
        XCTAssertNil(archive.rows[1].heldBy)
        XCTAssertEqual(String(decoding: archive.rendered(), as: UTF8.self), held + old)
        // One of another shape reads as none, the row kept.
        let odd = try XCTUnwrap(TrackerArchive.parse(line { $0["held_by"] = 5 }))
        XCTAssertNil(odd.rows[0].heldBy)
        XCTAssertNil(try XCTUnwrap(TrackerArchive.parse(line { $0["held_by"] = "" })).rows[0].heldBy)
        // The window reads it as the file has it.
        guard case let .object(object) = LiveHelperDaemon.archiveRowObject(archive.rows[0]),
              case let .object(none) = LiveHelperDaemon.archiveRowObject(archive.rows[1])
        else { return XCTFail("a row is no object") }
        XCTAssertEqual(object["held_by"], .string("claude 7f3a"))
        XCTAssertNil(none["held_by"])
    }

    /// `/clear` hands the rows a session held on to its new id, the others
    /// as they are; with none of its, nothing to write.
    func testHandingTheHolderOnMovesItsRows() throws {
        var mine = row(1)
        mine.heldBy = "claude A"
        var other = row(2)
        other.heldBy = "claude B"
        let archive = TrackerArchive(rows: [mine, other, row(3)])

        let handed = try XCTUnwrap(archive.handingHolders(["claude A": "claude C"]))

        XCTAssertEqual(handed.rows.map(\.heldBy), ["claude C", "claude B", nil])
        XCTAssertNil(archive.handingHolders(["claude Z": "claude C"]))
    }

    /// A ring of moves in one cycle swaps the rows' holders: each goes by
    /// the mapping once, not by a move after another (task 179).
    func testHandingHoldersInARingSwapsThem() throws {
        var mine = row(1)
        mine.heldBy = "claude A"
        var other = row(2)
        other.heldBy = "claude B"
        let archive = TrackerArchive(rows: [mine, other])

        let handed = try XCTUnwrap(archive.handingHolders(["claude A": "claude B", "claude B": "claude A"]))

        XCTAssertEqual(handed.rows.map(\.heldBy), ["claude B", "claude A"])
    }

    /// The sessions that let go of the item before its close, after
    /// `held_by`: read, written back and handed on by `/clear`, each once
    /// (the first review of task 182, finding 2). One of another shape
    /// reads as none.
    func testThoseWhoLetGoRoundTripAndAreHandedOn() throws {
        let text =
            "{\"number\":12,\"kind\":\"task\",\"status\":\"done\",\"title\":\"t\",\"epic\":null,"
            + "\"release\":null,\"path\":\"12-t\",\"created\":null,\"closed\":null,\"commit\":\"\(sha)\","
            + "\"held_by\":\"claude B\",\"held_before\":[\"claude A\",\"claude C\"]}\n"
        let archive = try XCTUnwrap(TrackerArchive.parse(Data(text.utf8)))
        XCTAssertEqual(archive.rows[0].heldBefore, ["claude A", "claude C"])
        XCTAssertEqual(String(decoding: archive.rendered(), as: UTF8.self), text)
        guard case let .object(object) = LiveHelperDaemon.archiveRowObject(archive.rows[0]) else {
            return XCTFail("a row is no object")
        }
        XCTAssertEqual(object["held_before"], .array([.string("claude A"), .string("claude C")]))
        XCTAssertEqual(try XCTUnwrap(TrackerArchive.parse(line { $0["held_before"] = "claude A" })).rows[0].heldBefore, [])

        let handed = try XCTUnwrap(archive.handingHolders(["claude A": "claude C"]))
        XCTAssertEqual(handed.rows[0].heldBefore, ["claude C"])
        XCTAssertEqual(handed.rows[0].heldBy, "claude B")
    }

    // MARK: - Fields (task 425)

    private func postRow() -> TrackerArchiveRow {
        var row = TrackerArchiveRow(
            number: 2, kind: .task, status: .done, title: "Сколько кругов ревью нужно", epic: nil, release: nil,
            path: "2-skolko-krugov-revyu-nuzhno", created: "2026-12-14T10:00:00+05:00",
            closed: "2026-12-21T18:00:00+05:00", commit: "0123456789abcdef0123456789abcdef01234567")
        row.type = TrackerTaskType(rawValue: "post")
        row.tags = ["ревью"]
        return row
    }

    /// A row keeps its task's fields after its tags, their keys in the
    /// order of the alphabet: the fixture both sides read, byte for byte.
    func testArchiveRowKeepsFields() throws {
        var row = postRow()
        row.fields = ["day": "2026-12-21", "channels": "ru, en"]
        let text = TrackerTypeFieldsFixture.archiveRow + "\n"
        XCTAssertEqual(String(decoding: TrackerArchive(rows: [row]).rendered(), as: UTF8.self), text)
        let read = try XCTUnwrap(TrackerArchive.parse(Data(text.utf8)))
        XCTAssertEqual(read.rows, [row])
        XCTAssertEqual(read.rendered(), Data(text.utf8))
    }

    /// A row from before the fields reads with none and is written without
    /// the key; fields of another shape read as none, a value that is no
    /// string is passed over.
    func testAnOldRowReadsWithoutFields() throws {
        let old = try XCTUnwrap(TrackerArchive.parse(line()))
        XCTAssertEqual(old.rows.first?.fields, [:])
        XCTAssertFalse(String(decoding: old.rendered(), as: UTF8.self).contains("fields"))
        let odd = try XCTUnwrap(TrackerArchive.parse(line { $0["fields"] = "day" }))
        XCTAssertEqual(odd.rows.first?.fields, [:])
        let mixed = try XCTUnwrap(TrackerArchive.parse(line { $0["fields"] = ["day": 5, "time": "10:00"] }))
        XCTAssertEqual(mixed.rows.first?.fields, ["time": "10:00"])
    }
}
