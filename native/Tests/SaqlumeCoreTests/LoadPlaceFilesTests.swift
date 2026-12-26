#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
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

    /// Files of when there were more places are looked at, and none is made.
    func testTheFilesPastTheLastPlaceAreThoseThereAre() throws {
        XCTAssertEqual(places.beyond(2), [])
        for name in ["1", "2", "3", "11", "03", "0", "-4", "x", "4.old"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(places.beyond(2), [3, 11])
        XCTAssertEqual(places.beyond(11), [])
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
            "\(getpid())", "",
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
        while (try? String(contentsOf: ready, encoding: .utf8)) != "1\n1\n" {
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

    /// The files of the places are known by their vnode (task 150): a file
    /// open through `/private/tmp/…`, as a descriptor names it, is the place
    /// `/tmp/…/<n>`, and a file of no place is none. The process asked about
    /// is this one, its descriptors read as the helper reads another's.
    func testAPlaceFileIsKnownByItsVnodeWhateverPathOpenedIt() throws {
        let name = "load-places-\(UUID().uuidString)"
        let folder = "/tmp/\(name)"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let places = DirectoryLoadPlaceFiles(directory: folder)
        XCTAssertEqual(places.probe([1, 2]).free, [1, 2])
        let other = testTemporaryRoot + "/\(name)/other"
        XCTAssertTrue(FileManager.default.createFile(atPath: other, contents: nil))
        let placeDescriptor = open(testTemporaryRoot + "/\(name)/2", O_RDONLY)
        let otherDescriptor = open(other, O_RDONLY)
        defer {
            close(placeDescriptor)
            close(otherDescriptor)
        }
        XCTAssertGreaterThanOrEqual(placeDescriptor, 0)
        let found = try SystemServices.libprocSystem().processMetadata(pid: getpid())
        let me = try XCTUnwrap(found).identity

        let ids = places.fileIDs([1, 2])
        let opened = SystemServices.openFileIDs().fileIDs(of: me)

        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(opened.intersection(ids).count, 1, "the place open through /private/tmp")
        var stats = stat()
        XCTAssertEqual(stat(other, &stats), 0)
        XCTAssertFalse(ids.contains(LoadFileID(stats)), "a file of no place")
        XCTAssertTrue(opened.contains(LoadFileID(stats)))
        XCTAssertEqual(
            SystemServices.openFileIDs().fileIDs(of: ProcessIdentity(pid: me.pid, startTime: me.startTime + 1, uid: me.uid)),
            [], "another process under the same pid")
    }
}
