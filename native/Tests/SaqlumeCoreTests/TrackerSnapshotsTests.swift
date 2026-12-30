#if canImport(CryptoKit)
import CryptoKit
#endif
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

/// An archived item's folder is unpacked from its snapshot commit into a
/// read-only cache, once per snapshot, for the window and the sessions to
/// read; the helper sweeps what was left half-made and what went unused for
/// thirty days.
final class TrackerSnapshotsTests: XCTestCase {
    private var project = ""
    private var cache = ""
    private var tracker: String { project + "/.saqlume/tracker" }
    private let fm = FileManager.default
    private let zone = TimeZone(identifier: "Asia/Yekaterinburg")!
    private let now = ISO8601DateFormatter().date(from: "2026-11-30T10:00:00Z")!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard TrackerHistory.git() != nil else { throw XCTSkip("no git on this machine") }
        let name = testTemporaryRoot + "/df-" + String(UUID().uuidString.prefix(8).lowercased())
        project = name
        cache = name + "-cache"
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for top in [project, cache] {
            // Read-only folders of the cache, and of a case's own making,
            // are opened first so that everything goes.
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

    private func createdDesk() async throws -> TrackerDesk {
        let now = self.now
        let desk = TrackerDesk(project: project, clock: { now }, zone: zone)
        _ = try await desk.apply(.create)
        return desk
    }

    /// Adds task 1, «Mini map», with `files` (relative to its folder) in it,
    /// and closes it: the row of its snapshot.
    private func closedTask(_ files: [String: String] = [:], link: String? = nil) async throws
        -> TrackerArchiveRow
    {
        let desk = try await createdDesk()
        _ = try await desk.apply(.addTask(epic: nil, title: "Mini map", body: nil, after: nil))
        for (file, text) in files {
            write("1-mini-map/" + file, text)
        }
        if let link {
            XCTAssertEqual(symlink(link, tracker + "/1-mini-map/link"), 0)
        }
        let index = try await desk.apply(.setStatus(number: 1, status: .done))
        return try XCTUnwrap(index.archive?.row(1))
    }

    private func write(_ relative: String, _ text: String) {
        let path = place(relative, in: tracker)
        try? fm.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
    }

    /// The cache's folder of this project: the first 16 hex digits of the
    /// SHA-256 of its path.
    private var projectCache: String {
        let digest = SHA256.hash(data: Data(project.utf8)).map { String(format: "%02x", $0) }.joined()
        return cache + "/" + String(digest.prefix(16))
    }

    private func mode(_ path: String) -> mode_t? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return info.st_mode
    }

    private func modified(_ path: String) -> Date? {
        (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private func setModified(_ path: String, _ date: Date) {
        var times = [
            timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0),
            timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0),
        ]
        XCTAssertEqual(utimes(path, &times), 0)
    }

    /// Git run by the test itself on the tracker's repository.
    @discardableResult
    private func git(_ arguments: [String]) -> String {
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
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func row(_ number: Int, path: String, commit: String) -> TrackerArchiveRow {
        TrackerArchiveRow(
            number: number, kind: .task, status: .done, title: "Old", epic: nil, path: SaqlumeFolder.inHistory(path),
            created: nil, closed: nil, commit: commit)
    }

    private func refusal(_ body: () async throws -> String) async -> TrackerRefusal? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error as? TrackerRefusal
        }
    }

    // MARK: Cases

    func testSnapshotHasTheClosedState() async throws {
        let row = try await closedTask(["notes/a.txt": "first\n"])
        let snapshots = TrackerSnapshots(cache: cache)

        let folder = try await snapshots.folder(project: project, row: row)

        XCTAssertEqual(folder, projectCache + "/1-\(row.commit)/tracker/1-mini-map")
        let text = try String(contentsOfFile: folder + "/task.md", encoding: .utf8)
        XCTAssertTrue(text.contains("status: done\n"), text)
        XCTAssertTrue(text.contains("closed by the owner"), text)
        XCTAssertEqual(try String(contentsOfFile: folder + "/notes/a.txt", encoding: .utf8), "first\n")
        // The live folder is gone; the snapshot is all there is.
        XCTAssertNil(mode(tracker + "/1-mini-map"))
        // Nothing half-made is left beside it.
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: projectCache), ["1-\(row.commit)"])
    }

    /// An attachment `put_file` made: Cyrillic and a space in its name.
    func testFileNamedInCyrillicWithASpaceComesThrough() async throws {
        let row = try await closedTask(["План работ.md": "шаги\n"])

        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)

        XCTAssertEqual(
            try String(contentsOfFile: folder + "/План работ.md", encoding: .utf8), "шаги\n")
    }

    func testSnapshotIsReadOnly() async throws {
        let row = try await closedTask(["notes/a.txt": "first\n"])

        let folder = try await TrackerSnapshots(cache: cache).folder(project: project, row: row)

        for dir in [projectCache + "/1-\(row.commit)", folder, folder + "/notes"] {
            XCTAssertEqual(mode(dir), S_IFDIR | 0o700, dir)
        }
        for file in [folder + "/task.md", folder + "/notes/a.txt"] {
            XCTAssertEqual(mode(file), S_IFREG | 0o400, file)
        }
        XCTAssertThrowsError(try "changed\n".write(toFile: folder + "/task.md", atomically: false, encoding: .utf8))
    }

    func testTwoAsksShareOneExtraction() async throws {
        let row = try await closedTask(["notes/a.txt": "first\n"])
        let snapshots = TrackerSnapshots(cache: cache)
        let project = self.project

        async let first = snapshots.folder(project: project, row: row)
        async let second = snapshots.folder(project: project, row: row)
        let (one, two) = try await (first, second)

        XCTAssertEqual(one, two)
        var count = await snapshots.extractions
        XCTAssertEqual(count, 1)

        // A snapshot already there is not unpacked again.
        let third = try await snapshots.folder(project: project, row: row)
        XCTAssertEqual(third, one)
        count = await snapshots.extractions
        XCTAssertEqual(count, 1)
    }

    /// The sweep counts from the last use: a snapshot asked for is touched.
    func testUseKeepsTheSnapshotFromTheSweep() async throws {
        let row = try await closedTask()
        let snapshots = TrackerSnapshots(cache: cache)
        _ = try await snapshots.folder(project: project, row: row)
        let place = projectCache + "/1-\(row.commit)"
        setModified(place, Date().addingTimeInterval(-40 * 24 * 3600))

        _ = try await snapshots.folder(project: project, row: row)
        await snapshots.sweep(now: Date())

        XCTAssertNotNil(mode(place))
        let used = try XCTUnwrap(modified(place))
        XCTAssertLessThan(abs(used.timeIntervalSinceNow), 60)
    }

    func testLostCommitIsReported() async throws {
        _ = try await createdDesk()
        let snapshots = TrackerSnapshots(cache: cache)
        let lost = row(4, path: "4-old", commit: String(repeating: "c", count: 40))

        let refused = await refusal { try await snapshots.folder(project: project, row: lost) }

        XCTAssertEqual(refused, .snapshotLost(4))
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: projectCache)) ?? [], [])
        // A commit there without the folder is lost too.
        let head = git(["rev-parse", "HEAD"])
        let missing = await refusal {
            try await snapshots.folder(project: project, row: row(5, path: "5-gone", commit: head))
        }
        XCTAssertEqual(missing, .snapshotLost(5))
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: projectCache)) ?? [], [])
    }

    func testSweepRemovesPartialsAndOldOnes() async throws {
        let row = try await closedTask(["notes/a.txt": "first\n"])
        let snapshots = TrackerSnapshots(cache: cache)
        let place = projectCache + "/1-\(row.commit)"
        _ = try await snapshots.folder(project: project, row: row)
        // What a helper stopped mid-way left, read-only inside.
        let partial = projectCache + "/.2-\(String(repeating: "a", count: 40)).partial-\(UUID().uuidString)"
        try fm.createDirectory(atPath: partial + "/2-old", withIntermediateDirectories: true)
        try "x".write(toFile: partial + "/2-old/task.md", atomically: false, encoding: .utf8)
        chmod(partial + "/2-old/task.md", 0o400)
        chmod(partial + "/2-old", 0o500)
        // A snapshot used 31 days ago, and one used 29 days ago.
        let old = projectCache + "/3-\(String(repeating: "b", count: 40))"
        let recent = projectCache + "/4-\(String(repeating: "d", count: 40))"
        for made in [old, recent] {
            try fm.createDirectory(atPath: made + "/x", withIntermediateDirectories: true)
            try "x".write(toFile: made + "/x/task.md", atomically: false, encoding: .utf8)
            chmod(made + "/x/task.md", 0o400)
        }
        let sweptAt = Date()
        setModified(old, sweptAt.addingTimeInterval(-31 * 24 * 3600))
        setModified(recent, sweptAt.addingTimeInterval(-29 * 24 * 3600))

        await snapshots.sweep(now: sweptAt)

        XCTAssertNil(mode(partial))
        XCTAssertNil(mode(old))
        XCTAssertNotNil(mode(recent))
        XCTAssertNotNil(mode(place))

        // The cache is one to throw away: swept, it is unpacked again.
        await snapshots.sweep(now: sweptAt.addingTimeInterval(31 * 24 * 3600))
        XCTAssertNil(mode(place))
        let again = try await snapshots.folder(project: project, row: row)
        XCTAssertNotNil(mode(again + "/task.md"))
        let count = await snapshots.extractions
        XCTAssertEqual(count, 2)
    }

    func testLinkInSnapshotIsRefused() async throws {
        let row = try await closedTask(link: "/etc")
        XCTAssertEqual(git(["show", "\(row.commit):tracker/1-mini-map/link"]), "/etc")

        let refused = await refusal {
            try await TrackerSnapshots(cache: cache).folder(project: project, row: row)
        }

        guard case .writeFailed = refused else { return XCTFail("\(String(describing: refused))") }
        // The half-made folder is gone, and nothing took its place.
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: projectCache)) ?? [], [])
    }

    /// The path is taken as it is: a hand-made old folder named with a glob
    /// pulls no neighbour into its snapshot.
    func testGlobInPathTakesNoNeighbour() async throws {
        _ = try await createdDesk()
        write("7-old*/task.md", "---\ntitle: Star\nstatus: done\n---\n")
        write("7-older/task.md", "---\ntitle: Neighbour\nstatus: done\n---\n")
        git(["add", "-A"])
        git(["commit", "-q", "-m", "Hand-made"])
        let head = git(["rev-parse", "HEAD"])

        let folder = try await TrackerSnapshots(cache: cache)
            .folder(project: project, row: row(7, path: "7-old*", commit: head))

        XCTAssertEqual(try fm.contentsOfDirectory(atPath: projectCache + "/7-\(head)/tracker"), ["7-old*"])
        XCTAssertTrue(
            try String(contentsOfFile: folder + "/task.md", encoding: .utf8).contains("Star"))
    }

    /// The account's own helper keeps the cache in Caches; a helper on a
    /// suite's temporary home keeps it there.
    func testCacheOfTheHelper() {
        let own = LiveHelperDaemon.trackerSnapshotCache(
            baseDirectory: HelperInstallation.installedBaseDirectory())
        #if os(macOS)
        let cache = "/Library/Caches/com.saqlume.Saqlume.helper"
        #else
        // `$XDG_CACHE_HOME/saqlume` (task 110).
        let cache = "/saqlume"
        #endif
        XCTAssertTrue(own.hasSuffix(cache + "/tracker-archive"), own)
        let home = URL(fileURLWithPath: project, isDirectory: true)
        XCTAssertEqual(
            LiveHelperDaemon.trackerSnapshotCache(baseDirectory: home), project + "/tracker-archive")
    }

    /// A write that stops the laying out early ends the `cat-file` it
    /// asked, not a wait forever on the queue every tracker's git goes
    /// through; the unpacking is refused, and git runs on after it.
    func testAWriteStoppedEarlyDoesNotStallGit() async throws {
        _ = try await createdDesk()
        write("8-big/task.md", "---\ntitle: Big\nstatus: done\n---\n")
        write("8-big/big.txt", String(decoding: Array(repeating: Array("0123456789abcdef".utf8), count: 1 << 16).joined(), as: UTF8.self))
        git(["add", "-A"])
        git(["commit", "-q", "-m", "Big"])
        let big = row(8, path: "8-big", commit: git(["rev-parse", "HEAD"]))
        let into = cache + "/into"
        // The big file is written first; the place of the next is taken.
        try fm.createDirectory(atPath: into + "/tracker/8-big", withIntermediateDirectories: true)
        fm.createFile(atPath: into + "/tracker/8-big/task.md", contents: Data())
        let root = tracker

        let done = expectation(description: "unpack returned")
        let outcome = RefusalBox()
        DispatchQueue.global().async {
            do {
                try TrackerHistory.unpack(big, root: root, into: into)
            } catch {
                outcome.set(error as? TrackerRefusal)
            }
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 30)

        XCTAssertNotNil(TrackerHistory.head(root))
        guard case .writeFailed = outcome.get() else {
            return XCTFail("\(String(describing: outcome.get()))")
        }
    }
}

/// A refusal handed across threads.
private final class RefusalBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TrackerRefusal?

    func set(_ new: TrackerRefusal?) { lock.withLock { value = new } }
    func get() -> TrackerRefusal? { lock.withLock { value } }
}
