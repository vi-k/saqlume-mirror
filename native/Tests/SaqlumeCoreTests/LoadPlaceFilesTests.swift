import Darwin
import XCTest

@testable import SaqlumeCore

/// `DirectoryLoadPlaceFiles` on a folder of its own, with real `flock`: locks
/// held by this process on another descriptor and by the perl holder of
/// `scripts/check_queue.sh`, run as the script runs it.
final class LoadPlaceFilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("load-places-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var places: DirectoryLoadPlaceFiles { DirectoryLoadPlaceFiles(directory: folder.path) }

    /// Locks file `place` on a descriptor of its own, writing `label` first,
    /// and returns the descriptor; closing it lets the lock go.
    private func lock(_ place: Int, label: String?) throws -> Int32 {
        let descriptor = open(folder.appendingPathComponent("\(place)").path, O_RDWR | O_CREAT, 0o600)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), 0)
        ftruncate(descriptor, 0)
        if let label {
            _ = "\(label)\nsecond line\n".withCString { write(descriptor, $0, strlen($0)) }
        }
        return descriptor
    }

    func testTheDefaultFolderIsTheFileQueuesOfThisUser() {
        XCTAssertEqual(DirectoryLoadPlaceFiles().directory, "/tmp/check-slots-\(getuid())")
    }

    func testAFolderNotThereIsMadeAndItsFilesAreFree() {
        let fresh = folder.appendingPathComponent("made")
        let probe = DirectoryLoadPlaceFiles(directory: fresh.path).probe([1, 2])
        XCTAssertEqual(probe, LoadPlaceProbe(available: true, free: [1, 2], taken: []))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.appendingPathComponent("2").path))
    }

    func testAFolderThatCannotBeMadeIsNoFiles() throws {
        let file = folder.appendingPathComponent("plain")
        try Data().write(to: file)
        XCTAssertEqual(DirectoryLoadPlaceFiles(directory: file.path).probe([1]), .unavailable)
        XCTAssertEqual(
            DirectoryLoadPlaceFiles(directory: file.appendingPathComponent("below").path).probe([1]),
            .unavailable)
    }

    func testALockedFileIsTakenWithItsFirstLineAndTheProbeLetsGoOfTheFreeOne() throws {
        let held = try lock(2, label: "check.sh full (copy b)")
        defer { close(held) }
        let empty = try lock(3, label: nil)
        defer { close(empty) }
        XCTAssertEqual(places.probe([3, 1, 2]), LoadPlaceProbe(
            available: true, free: [1],
            taken: [
                LoadTakenPlace(place: 2, label: "check.sh full (copy b)"),
                LoadTakenPlace(place: 3, label: nil),
            ]))
        // The probe's own lock on file 1 is gone with it.
        let after = open(folder.appendingPathComponent("1").path, O_RDWR)
        defer { close(after) }
        XCTAssertEqual(flock(after, LOCK_EX | LOCK_NB), 0)
    }

    func testOnlyTheNamedPlacesAreLookedAt() {
        XCTAssertEqual(places.probe([2]).free, [2])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("1").path))
    }

    func testAFileThatCannotBeOpenedIsTaken() throws {
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("1"), withIntermediateDirectories: true)
        XCTAssertEqual(
            places.probe([1, 2]),
            LoadPlaceProbe(available: true, free: [2], taken: [LoadTakenPlace(place: 1, label: nil)]))
    }

    /// The perl holder of `scripts/check_queue.sh`, started as
    /// `take_check_slot` starts it, holds file 1: the probe finds the place
    /// taken under the holder's label, and free once the holder is gone.
    func testAPlaceHeldByTheFileQueuesPerlHolderIsTakenUnderItsLabel() throws {
        let source = try Self.perlHolderSource()
        let ready = folder.appendingPathComponent("ready.test")
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        holder.arguments = [
            "-e", source, folder.path, "1", ready.path, "check.sh full (perl copy)",
            "\(getpid())",
        ]
        holder.standardInput = FileHandle.nullDevice
        holder.standardOutput = FileHandle.nullDevice
        try holder.run()
        defer {
            if holder.isRunning {
                kill(holder.processIdentifier, SIGKILL)
                holder.waitUntilExit()
            }
        }
        let deadline = Date().addingTimeInterval(10)
        while (try? String(contentsOf: ready, encoding: .utf8)) != "1\n" {
            XCTAssertTrue(holder.isRunning, "the holder ended before it took the place")
            guard Date() < deadline else { return XCTFail("the holder never took the place") }
            usleep(20_000)
        }
        XCTAssertEqual(places.probe([1, 2]), LoadPlaceProbe(
            available: true, free: [2],
            taken: [LoadTakenPlace(place: 1, label: "check.sh full (perl copy)")]))

        // `release_check_slot` lets it go with USR1.
        kill(holder.processIdentifier, SIGUSR1)
        holder.waitUntilExit()
        XCTAssertEqual(places.probe([1, 2]).free, [1, 2])
    }

    /// `_CHECK_SLOT_HOLDER_SOURCE` as the script has it.
    private static func perlHolderSource() throws -> String {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/check_queue.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        let opening = "_CHECK_SLOT_HOLDER_SOURCE='"
        let start = try XCTUnwrap(text.range(of: opening))
        let end = try XCTUnwrap(text.range(of: "\n'\n", range: start.upperBound..<text.endIndex))
        return String(text[start.upperBound..<end.lowerBound])
    }
}
