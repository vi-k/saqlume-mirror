#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// The places of a project's queue on a folder of the case's own, with real
/// locks and real processes (task 543).
final class QueuePlaceFilesTests: XCTestCase {
    private var root: String!

    override func setUpWithError() throws {
        root = "/tmp/qp-\(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
    }

    private var files: QueuePlaceFiles { QueuePlaceFiles(project: "/work/one", name: "landing", root: root) }

    private func taken(_ place: Int, token: String = "t1", in files: QueuePlaceFiles? = nil) throws -> QueuePlaceLock {
        switch (files ?? self.files).take(place, label: "merge (pid 7)", token: token) {
        case let .locked(lock): return lock
        case .busy: throw Failure(what: "busy")
        case let .refused(reason): throw Failure(what: reason)
        }
    }

    private struct Failure: Error { let what: String }

    private func isBusy(_ place: Int) -> Bool {
        if case .busy = files.take(place, label: "other", token: "t2") { true } else { false }
    }

    private func sleeper() throws -> (Process, ProcessIdentity) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["60"]
        try process.run()
        let found = try SystemServices.libprocSystem().processMetadata(pid: process.processIdentifier)
        return (process, try XCTUnwrap(found).identity)
    }

    func testTheDefaultFolderIsThisUsers() {
        XCTAssertEqual(
            QueuePlaceFiles(project: "/work/one", name: "landing").directory,
            "/tmp/saqlume-queues-\(getuid())/\(RoutineCommandRunner.projectDigest("/work/one"))/landing")
    }

    /// The system starts a process with a copy of every descriptor before it
    /// finds there is no such command, and that one is gone a moment later:
    /// the place is free at once all the same.
    func testAPlaceIsFreeAtOnceAfterACommandThatDoesNotExist() throws {
        var kept = 0
        for _ in 0..<400 {
            let lock = try taken(1)
            XCTAssertThrowsError(try LoadRunCommand.spawn(
                ["no-such-command-of-saqlume"], environment: ["PATH": "/usr/bin:/bin"], defaultSignals: []))
            lock.finish()
            if isBusy(1) {
                kept += 1
                usleep(20_000)
            }
        }
        XCTAssertEqual(kept, 0)
    }

    func testATakenPlaceKeepsOthersOutTillItIsLetGo() throws {
        let lock = try taken(1)
        XCTAssertTrue(isBusy(1))
        XCTAssertEqual(
            files.probe([1, 2]),
            LoadPlaceProbe(available: true, free: [2], taken: [LoadTakenPlace(place: 1, label: "merge (pid 7)")]))
        XCTAssertEqual(files.taken(under: "t1", places: 2)?.label, "merge (pid 7)")
        XCTAssertNil(files.taken(under: "t9", places: 2))

        lock.finish()
        XCTAssertFalse(isBusy(1))
        XCTAssertNil(files.taken(under: "t1", places: 2))
    }

    /// The wrapper is gone with its lock and the command is not.
    func testAPlaceWhoseCommandRunsIsTakenWithoutALock() throws {
        let (process, command) = try sleeper()
        defer { process.terminate() }
        let lock = try taken(1)
        XCTAssertTrue(lock.runs(command))
        lock.letGo()

        XCTAssertTrue(isBusy(1))
        XCTAssertEqual(files.probe([1]).taken, [LoadTakenPlace(place: 1, label: "merge (pid 7)")])
        XCTAssertEqual(files.taken(under: "t1", places: 1)?.command, command)

        process.terminate()
        process.waitUntilExit()
        XCTAssertFalse(isBusy(1))
    }

    func testAPidThatWentToAnotherProcessKeepsNobodyOut() throws {
        let (process, command) = try sleeper()
        defer { process.terminate() }
        let lock = try taken(1)
        lock.runs(ProcessIdentity(pid: command.pid, startTime: command.startTime - 1, uid: command.uid))
        lock.letGo()
        XCTAssertFalse(isBusy(1))
    }

    func testACommandThatEndedLeavesNoMark() throws {
        let (process, command) = try sleeper()
        defer { process.terminate() }
        let lock = try taken(1)
        lock.runs(command)
        lock.finish()
        XCTAssertNil(files.record(1)?.command)
        XCTAssertFalse(isBusy(1))
    }

    /// A shorter record written over a longer one leaves none of its lines.
    func testAPlaceTakenAgainForgetsWhoHadIt() throws {
        let first = try taken(1, token: String(repeating: "a", count: 32))
        first.runs(ProcessIdentity(pid: 1, startTime: 1, uid: 0))
        first.finish()
        let second = try taken(1, token: "b")
        XCTAssertEqual(files.record(1), QueuePlaceRecord(label: "merge (pid 7)", token: "b"))
        second.finish()
    }

    func testALabelOfSeveralLinesIsOne() {
        let record = QueuePlaceRecord(label: "a\nb\ncommand 1 2 3", token: "t")
        XCTAssertEqual(QueuePlaceRecord(text: record.text), record)
        XCTAssertNil(QueuePlaceRecord(text: record.text)?.command)
    }

    /// The file was swept while a process held its lock: the next one makes
    /// a new file, and the lock of the old is nobody's place.
    func testAFileSweptFromTheFolderIsMadeAgain() throws {
        let lock = try taken(1)
        unlink(files.path(1))
        let again = try taken(1, token: "t2")
        XCTAssertEqual(files.record(1)?.token, "t2")
        lock.letGo()
        XCTAssertTrue(isBusy(1))
        again.finish()
    }

    func testATouchedFileIsNotOld() throws {
        let lock = try taken(1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: files.path(1))
        lock.touch()
        let at = try FileManager.default.attributesOfItem(atPath: files.path(1))[.modificationDate] as? Date
        XCTAssertLessThan(abs(try XCTUnwrap(at).timeIntervalSinceNow), 60)
    }

    func testAPlaceWithNoFileIsRefusedAndNeverFree() throws {
        try Data().write(to: URL(fileURLWithPath: root))
        guard case let .refused(reason) = files.take(1, label: "l", token: "t") else { return XCTFail("taken") }
        XCTAssertTrue(reason.contains(root), reason)
        XCTAssertEqual(files.probe([1]), .unavailable)
    }

    func testALinkInTheFoldersPlaceIsRefused() throws {
        let elsewhere = root + "-elsewhere"
        try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: elsewhere) }
        try FileManager.default.createSymbolicLink(atPath: root, withDestinationPath: elsewhere)
        guard case .refused = files.take(1, label: "l", token: "t") else { return XCTFail("taken") }
    }

    func testTwoProjectsQueuesOfOneNameAreApart() throws {
        let lock = try taken(1)
        let other = try taken(1, in: QueuePlaceFiles(project: "/work/two", name: "landing", root: root))
        lock.finish()
        other.finish()
    }
}
