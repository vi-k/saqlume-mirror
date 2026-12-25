#if os(macOS)
import CSymbolsTidy
import Foundation
import XCTest

/// What a run of the tests takes away from macOS's symbols cache behind it
/// (task 494): a failed XCTest case leaves the symbols of the whole test
/// bundle there, 73 to 125 MB for every build. `symbolscache` is a
/// stand-in here, which writes down what it was asked to delete.
final class SymbolsTidyTests: XCTestCase {
    private let own = "11111111-1111-1111-1111-111111111111"
    private let other = "22222222-2222-2222-2222-222222222222"
    private var folder = URL(fileURLWithPath: "/")
    private var marks: URL { folder.appendingPathComponent("marks") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("symbols-tidy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
    }

    func testARunThatEndedDeletesItsOwnEntryAndLeavesNoMark() throws {
        let run = try begin(own)
        XCTAssertEqual(try left().count, 1)

        XCTAssertTrue(symbols_run_end(run, try tool(), 60, 60))

        XCTAssertEqual(try deleted(), [own])
        XCTAssertEqual(try left(), [])
    }

    /// The dead run's build is another one: the code was built anew since.
    func testTheNextRunDeletesTheEntryOfARunThatDied() throws {
        let run = try begin(own)
        try leaveDeadMark(other)

        XCTAssertTrue(symbols_run_end(run, try tool(), 60, 0))

        XCTAssertEqual(try deleted(), [own, other])
    }

    /// ReportCrash writes a crashed run's entry after its death: a run
    /// that ends in that moment finds nothing to delete yet, so the mark
    /// waits for a later one.
    func testADeadRunsMarkOutlivesTheFirstRunThatFindsIt() throws {
        try leaveDeadMark(other)

        XCTAssertTrue(symbols_run_end(try begin(own), try tool(), 60, 60))
        XCTAssertEqual(try left().count, 1)
        XCTAssertEqual(try deleted(), [own, other])

        XCTAssertTrue(symbols_run_end(try begin(own), try tool(), 60, 60))
        XCTAssertEqual(try left().count, 1, "found dead less than a minute ago")
        XCTAssertEqual(try deleted(), [own, other])

        XCTAssertTrue(symbols_run_end(try begin(own), try tool(), 60, 0))
        XCTAssertEqual(try deleted(), [own, other])
        XCTAssertEqual(try left(), [])
    }

    /// The shards of a run and the runs of one copy end one by one.
    func testARunStillGoingKeepsItsMarkAndItsEntry() throws {
        let going = try begin(other)
        let ending = try begin(own)

        XCTAssertTrue(symbols_run_end(ending, try tool(), 60, 0))
        XCTAssertEqual(try deleted(), [own])
        XCTAssertEqual(try left().count, 1)

        XCTAssertTrue(symbols_run_end(going, try tool(), 60, 0))
        XCTAssertEqual(try deleted(), [other])
        XCTAssertEqual(try left(), [])
    }

    func testAToolThatFailsLeavesTheMarkToTheNextRun() throws {
        XCTAssertFalse(symbols_run_end(try begin(other), try tool("exit 1"), 60, 60))
        XCTAssertEqual(try left().count, 1)

        XCTAssertTrue(symbols_run_end(try begin(own), try tool(), 60, 0))
        XCTAssertEqual(try deleted(), [own, other])
    }

    func testAToolThatIsNotThereLeavesTheMark() throws {
        let missing = folder.appendingPathComponent("none").path
        XCTAssertFalse(symbols_run_end(try begin(own), missing, 60, 60))
        XCTAssertEqual(try left().count, 1)
    }

    func testAToolThatHangsIsStoppedAtTheLimit() throws {
        let run = try begin(own)
        let hanging = try tool("exec sleep 30")
        let start = Date()

        XCTAssertFalse(symbols_run_end(run, hanging, 0.3, 60))

        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertEqual(try left().count, 1)
    }

    /// A file of the folder that is no mark is nobody's build.
    func testAForeignFileIsNeitherReadNorRemoved() throws {
        let run = try begin(own)
        try Data().write(to: marks.appendingPathComponent("notes.txt"))

        XCTAssertTrue(symbols_run_end(run, try tool(), 60, 0))

        XCTAssertEqual(try deleted(), [own])
        XCTAssertEqual(try left(), ["notes.txt"])
    }

    /// The bundle itself is wired: the process that runs this case left
    /// its mark when it loaded, named for the build it runs.
    func testThisVeryRunLeftItsMark() throws {
        let own = String(cString: symbols_own_uuid())
        XCTAssertNotNil(UUID(uuidString: own), own)
        let folder = String(cString: try XCTUnwrap(symbols_own_folder()))
        XCTAssertEqual(URL(fileURLWithPath: folder).deletingLastPathComponent().path, testProductsDirectory.path)
        let mine = try FileManager.default.contentsOfDirectory(atPath: folder)
            .filter { $0.hasPrefix("\(own).\(ProcessInfo.processInfo.processIdentifier)-") }
        XCTAssertEqual(mine.count, 1)
    }

    private func begin(_ uuid: String) throws -> OpaquePointer {
        try XCTUnwrap(symbols_run_begin(marks.path, uuid))
    }

    /// The mark of a process that is gone: nobody holds its lock.
    private func leaveDeadMark(_ uuid: String) throws {
        try FileManager.default.createDirectory(at: marks, withIntermediateDirectories: true)
        try Data().write(to: marks.appendingPathComponent("\(uuid).1-1"))
    }

    private func left() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: marks.path).sorted()
    }

    /// A stand-in for `/usr/bin/symbolscache`, which writes its arguments
    /// down and then does `body`.
    private func tool(_ body: String = "exit 0") throws -> String {
        let url = folder.appendingPathComponent("symbolscache-\(UUID().uuidString)")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" >'\(folder.path)/asked'\n\(body)\n"
            .write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    /// The builds the tool was last asked to delete, the run's own first.
    private func deleted() throws -> [String] {
        let asked = try String(contentsOf: folder.appendingPathComponent("asked"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        XCTAssertEqual(asked.prefix(2), ["--quiet", "delete"])
        return Array(asked.dropFirst(2))
    }
}
#endif
