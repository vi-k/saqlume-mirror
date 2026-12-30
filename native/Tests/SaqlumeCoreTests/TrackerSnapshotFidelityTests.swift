#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest

@testable import SaqlumeCore

/// A snapshot holds the folder byte for byte as it lay, whatever git the
/// user set up, and reads back whole: in a SHA-256 history, past every
/// attributes file, with the links of old names the tracker keeps, with the
/// task's tags (codex review 2026-12-01, findings 8–11 and 18).
final class TrackerSnapshotFidelityTests: XCTestCase {
    private var project = ""
    private var cache: String { project + "-cache" }
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-11-30T10:00:00Z")!
    private var environment: (@Sendable () -> [String: String])?

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        project = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        environment = TrackerHistory.environment
    }

    override func tearDown() {
        if let environment { TrackerHistory.environment = environment }
        for top in [project, cache, project + "-home"] {
            if let paths = fm.enumerator(atPath: top) {
                for case let path as String in paths {
                    var info = stat()
                    if lstat(top + "/" + path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
                        chmod(top + "/" + path, 0o755)
                    }
                }
            }
            try? fm.removeItem(atPath: top)
        }
        super.tearDown()
    }

    // MARK: Helpers

    private func makeDesk() -> TrackerDesk {
        let now = self.now
        return TrackerDesk(project: project, clock: { now }, zone: zone)
    }

    private func createdDesk() async throws -> TrackerDesk {
        let desk = makeDesk()
        _ = try await desk.apply(.create)
        return desk
    }

    private func write(_ relative: String, _ data: Data, in base: String? = nil) {
        let path = (base ?? tracker) + "/" + relative
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: path))
    }

    private func write(_ relative: String, _ text: String, in base: String? = nil) {
        write(relative, Data(text.utf8), in: base)
    }

    private func bytes(_ path: String) -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// Git with a home of the case's, whose `.gitconfig` is `config`.
    @discardableResult
    private func useHome(config: String) -> String {
        let home = project + "-home"
        try? fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        write(".gitconfig", config, in: home)
        TrackerHistory.environment = {
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = home
            environment.removeValue(forKey: "XDG_CONFIG_HOME")
            return environment
        }
        return home
    }

    /// Git run by the test itself on the tracker's repository, with none of
    /// the process's `GIT_*`: raw bytes out.
    @discardableResult
    private func git(_ arguments: [String]) -> (status: Int32, output: Data) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: TrackerHistory.git()!)
        process.arguments =
            ["--git-dir=\(history(tracker))/.git", "--work-tree=\(history(tracker))", "--no-optional-locks"]
            + ["-c", "user.name=Test", "-c", "user.email=test@localhost"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: tracker)
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, Data()) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    private func names(_ folder: String) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    // MARK: Finding 8: SHA-256

    /// A history kept in SHA-256 writes 64-digit commits into the index,
    /// and the next helper reads them: no row is lost, no older index put
    /// back, and the snapshot unpacks.
    func testASHA256HistoryKeepsItsRows() async throws {
        write("1-one/task.md", "---\ntitle: One\nstatus: done\norder: 1024\n---\n")
        try fm.createDirectory(atPath: tracker, withIntermediateDirectories: true)
        XCTAssertEqual(git(["init", "-q", "--object-format=sha256"]).status, 0)

        let first = await makeDesk().listing().index
        let row = try XCTUnwrap(first.archive?.row(1))
        XCTAssertEqual(row.commit.count, 64)
        XCTAssertFalse(fm.fileExists(atPath: tracker + "/1-one"))

        let again = await makeDesk().listing().index

        XCTAssertEqual(again.archive?.rows, [row])
        let subject = String(decoding: git(["log", "-1", "--format=%s"]).output, as: UTF8.self)
        XCTAssertFalse(subject.contains("Restore the archive index"), subject)
        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)
        XCTAssertTrue((try String(contentsOfFile: folder + "/task.md", encoding: .utf8)).contains("One"))
    }

    /// The index reads a commit of either length git writes, and nothing
    /// else.
    func testTheIndexTakesBothHashLengths() {
        func line(_ commit: String) -> Data {
            Data(
                ("{\"number\":1,\"kind\":\"task\",\"status\":\"done\",\"title\":\"One\",\"epic\":null,"
                    + "\"path\":\"1-one\",\"created\":null,\"closed\":null,\"commit\":\"\(commit)\"}\n").utf8)
        }
        XCTAssertNotNil(TrackerArchive.parse(line(String(repeating: "a", count: 40))))
        XCTAssertNotNil(TrackerArchive.parse(line(String(repeating: "b", count: 64))))
        XCTAssertNil(TrackerArchive.parse(line(String(repeating: "c", count: 50))))
        XCTAssertNil(TrackerArchive.parse(line(String(repeating: "A", count: 64))))
    }

    // MARK: Findings 9 and 10: attributes and conversions

    /// No attributes file hides a file from the snapshot or from a reopen:
    /// not the user's global one, not the repository's `info/attributes`,
    /// not a `.gitattributes` that is itself one of the task's files.
    func testNoAttributesFileHidesAFile() async throws {
        let home = project + "-home"
        useHome(config: "[core]\n\tattributesFile = \(home)/attributes\n")
        write("attributes", "*.pdf export-ignore\n", in: home)
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Mini map", body: nil, after: nil))
        write(".git/info/attributes", "*.txt export-ignore\n")
        write("1-mini-map/design.pdf", "pdf\n")
        write("1-mini-map/notes.txt", "notes\n")
        write("1-mini-map/data.bin", "bin\n")
        write("1-mini-map/.gitattributes", "*.bin export-ignore\n")
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))
        let wanted = [".gitattributes", "data.bin", "design.pdf", "notes.txt", "task.md"]

        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)

        XCTAssertEqual(names(folder), wanted)
        XCTAssertEqual(bytes(folder + "/design.pdf"), Data("pdf\n".utf8))

        _ = try await desk.apply(.reopen(number: 1))

        XCTAssertEqual(names(tracker + "/1-mini-map"), wanted)
        XCTAssertEqual(bytes(tracker + "/1-mini-map/notes.txt"), Data("notes\n".utf8))
    }

    /// A file with CRLF goes into the history as it lies, whatever the
    /// user's git converts, and comes back from the snapshot and a reopen
    /// with the same bytes.
    func testLineEndingsGoIntoTheHistoryAsTheyLie() async throws {
        let home = project + "-home"
        useHome(config: "[core]\n\tautocrlf = input\n\teol = crlf\n\tattributesFile = \(home)/attributes\n")
        write("attributes", "* text=auto\n", in: home)
        let raw = Data("alpha\r\nbeta\r\n".utf8)
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Mini map", body: nil, after: nil))
        write("1-mini-map/notes.txt", raw)

        let closed = try await desk.apply(.setStatus(number: 1, status: .done))

        let row = try XCTUnwrap(closed.archive?.row(1))
        XCTAssertEqual(git(["cat-file", "blob", "\(row.commit):tracker/1-mini-map/notes.txt"]).output, raw)
        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)
        XCTAssertEqual(bytes(folder + "/notes.txt"), raw)

        _ = try await desk.apply(.reopen(number: 1))

        XCTAssertEqual(bytes(tracker + "/1-mini-map/notes.txt"), raw)
    }

    /// An executable file and a file deep in folders come back from a
    /// reopen as they were.
    func testAReopenKeepsModesAndDeepFolders() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Mini map", body: nil, after: nil))
        write("1-mini-map/run.sh", "#!/bin/sh\n")
        chmod(tracker + "/1-mini-map/run.sh", 0o755)
        write("1-mini-map/deep/inner/note.md", "deep\n")
        _ = try await desk.apply(.setStatus(number: 1, status: .done))

        _ = try await desk.apply(.reopen(number: 1))

        var info = stat()
        XCTAssertEqual(lstat(tracker + "/1-mini-map/run.sh", &info), 0)
        XCTAssertNotEqual(info.st_mode & 0o100, 0)
        XCTAssertEqual(bytes(tracker + "/1-mini-map/deep/inner/note.md"), Data("deep\n".utf8))
    }

    // MARK: Finding 11: the links of old names

    /// A task moved out of its epic leaves the link of its old name in the
    /// epic; the epic closed, its snapshot reads, without the link.
    func testALinkOfAnOldNameDoesNotBlockTheSnapshot() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        _ = try await desk.apply(.addTask(epic: 1, title: "Two", body: nil, after: nil))
        _ = try await desk.apply(.place(number: 2, epic: nil, after: nil))
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: tracker + "/1-epic/2-two"))
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))

        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)

        XCTAssertEqual(names(folder), ["epic.md"])
    }

    /// A task's own link named as an item, right inside the folder of a
    /// task at the top level, is no link of an old name: the helper makes
    /// those only in an epic's folder, though the scan reads such a link in
    /// any numbered folder at the top level. The snapshot is refused as
    /// before.
    func testALinkNamedAsAnItemInATasksFolderIsRefused() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "One", body: nil, after: nil))
        XCTAssertEqual(symlink("/etc", tracker + "/1-one/5-foo"), 0)
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))

        do {
            _ = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)
            XCTFail("a task's own link in the snapshot read")
        } catch let TrackerRefusal.writeFailed(reason) {
            XCTAssertTrue(reason.contains("holds a link"), reason)
        }
    }

    /// Only the links the tracker keeps are left out: a link deeper in, even
    /// one named like a task, is still refused.
    func testAnotherLinkInTheSnapshotIsStillRefused() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addEpic(title: "Epic", after: nil))
        try fm.createDirectory(atPath: tracker + "/1-epic/files", withIntermediateDirectories: false)
        XCTAssertEqual(symlink("/etc", tracker + "/1-epic/files/3-old"), 0)
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))

        do {
            _ = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)
            XCTFail("a link deep in the snapshot read")
        } catch let TrackerRefusal.writeFailed(reason) {
            XCTAssertTrue(reason.contains("holds a link"), reason)
        }
    }

    // MARK: Finding 18: tags

    /// An archived task carries the tags its snapshot's header has, to the
    /// window and to a session alike.
    func testAnArchivedTaskKeepsItsTags() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Mini map", body: nil, after: nil))
        _ = try await desk.apply(.setTags(number: 1, tags: ["iOS", "UI"]))
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))
        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)

        let view = try TrackerTaskView.read(archived: row, folder: folder)

        XCTAssertEqual(view.item.tags, ["iOS", "UI"])
        let answer = try LiveHelperDaemon.taskAnswer(view)
        guard case let .object(item)? = answer.payload["item"] else { return XCTFail("no item") }
        XCTAssertEqual(item["tags"], .array([.string("iOS"), .string("UI")]))
    }

    /// An archived task carries the kind its snapshot's header has, as its
    /// tags (review of task 76, finding 1 of the helper's side).
    func testAnArchivedTaskKeepsItsKind() async throws {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Mini map", body: nil, after: nil))
        _ = try await desk.apply(.setType(number: 1, type: .bug))
        let closed = try await desk.apply(.setStatus(number: 1, status: .done))
        let row = try XCTUnwrap(closed.archive?.row(1))
        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)

        let view = try TrackerTaskView.read(archived: row, folder: folder)

        XCTAssertEqual(view.item.type, .bug)
        let answer = try LiveHelperDaemon.taskAnswer(view)
        guard case let .object(item)? = answer.payload["item"] else { return XCTFail("no item") }
        XCTAssertEqual(item["type"], .string("bug"))
    }
}
