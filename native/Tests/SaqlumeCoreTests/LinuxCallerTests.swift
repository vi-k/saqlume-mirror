#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import CSaqlumeLinux
import Foundation
import XCTest
@testable import SaqlumeCore

/// Who is on the other end of the socket, and which agent files are trusted,
/// on Linux (task 109).
final class LinuxCallerTests: XCTestCase {
    // MARK: - The caller

    private final class Closed: @unchecked Sendable {
        private let lock = NSLock()
        private var descriptors: [Int32] = []
        func add(_ descriptor: Int32) { lock.withLock { descriptors.append(descriptor) } }
        var all: [Int32] { lock.withLock { descriptors } }
    }

    private func reader(
        peerPidfd: @escaping @Sendable (Int32) throws -> Int32 = { _ in 70 },
        alive: Bool = true,
        start: UInt64 = 1_000,
        now: UInt64 = 2_000,
        closed: Closed = Closed()
    ) -> LinuxPeerIdentity {
        LinuxPeerIdentity(
            peerPID: { _ in 4242 },
            peerPidfd: peerPidfd,
            openPidfd: { _ in 71 },
            alive: { _ in alive },
            close: { closed.add($0) },
            identity: { pid in ProcessIdentity(pid: pid, startTime: start, uid: 1000) },
            now: { now })
    }

    func testAPidfdHeldThroughTheReadNamesTheCaller() throws {
        let closed = Closed()
        XCTAssertEqual(
            try reader(closed: closed).identity(for: 9),
            ProcessIdentity(pid: 4242, startTime: 1_000, uid: 1000))
        XCTAssertEqual(closed.all, [70])
    }

    /// The pid went to another process while its start was read: the pidfd
    /// of the one that connected has died, and the start may be the
    /// stranger's.
    func testAPidfdThatDiedNamesNobody() {
        let closed = Closed()
        XCTAssertThrowsError(try reader(alive: false, closed: closed).identity(for: 9))
        XCTAssertEqual(closed.all, [70])
    }

    /// With `SO_PEERPIDFD` the caller is pinned at `connect`: a start after
    /// this reading began is not possible, and is not looked at.
    func testAnOldKernelOpensThePidfdAndRefusesALaterStart() throws {
        let old: @Sendable (Int32) throws -> Int32 = { _ in throw POSIXError(.ENOPROTOOPT) }
        let closed = Closed()
        XCTAssertEqual(try reader(peerPidfd: old, start: 1_999, closed: closed).identity(for: 9).startTime, 1_999)
        XCTAssertThrowsError(try reader(peerPidfd: old, start: 2_001, closed: closed).identity(for: 9))
        XCTAssertEqual(closed.all, [71, 71])
    }

    func testAnotherRefusalOfThePidfdIsNotTakenForAnOldKernel() {
        let refused: @Sendable (Int32) throws -> Int32 = { _ in throw POSIXError(.EBADF) }
        XCTAssertThrowsError(try reader(peerPidfd: refused).identity(for: 9))
    }

    /// The kernel's own pidfd: alive while the child runs, dead once it is
    /// reaped and its pid free for anyone.
    func testARealPidfdDiesWithItsProcess() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        let pidfd = saqlume_pidfd_open(child.processIdentifier)
        XCTAssertGreaterThanOrEqual(pidfd, 0, String(cString: strerror(errno)))
        defer { close(pidfd) }
        XCTAssertEqual(saqlume_pidfd_alive(pidfd), 1)
        XCTAssertNotEqual(fcntl(pidfd, F_GETFD) & FD_CLOEXEC, 0)

        child.terminate()
        child.waitUntilExit()

        XCTAssertEqual(saqlume_pidfd_alive(pidfd), 0)
    }

    /// The shipped reader on a real socket, the other end this very process.
    func testTheShippedReaderNamesTheProcessThatConnected() throws {
        var pair: [Int32] = [-1, -1]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("peer-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("s").path
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(listener) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: Array(path.utf8) + [0])
        }
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        XCTAssertEqual(withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) }
        }, 0)
        XCTAssertEqual(listen(listener, 1), 0)
        pair[0] = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(pair[0]) }
        XCTAssertEqual(withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(pair[0], $0, length) }
        }, 0)
        pair[1] = accept(listener, nil, nil)
        defer { close(pair[1]) }

        let own = try XCTUnwrap(try LinuxProcessSystem().processMetadata(pid: getpid())).identity
        XCTAssertEqual(try PeerCredentials.system.identity(for: pair[1]), own)
        XCTAssertEqual(try PeerCredentials.system.uid(for: pair[1]), geteuid())
    }

    /// A kernel without `SO_PEERPIDFD`: the caller's start and now are both
    /// counted from the boot's anchor, so a clock stepped back after the
    /// anchor was made refuses no caller (task 109).
    func testAClockSteppedBackRefusesNoCallerOnAnOldKernel() throws {
        let proc = ProcFileSystem()
        let boot = try XCTUnwrap(proc.bootID())
        let bootTime = try XCTUnwrap(proc.bootTime())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("anchor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Made while the clock ran an hour ahead, and stepped back since.
        try Data("\(bootTime + 3600)\n".utf8).write(to: directory.appendingPathComponent(BootAnchor.prefix + boot))
        let anchor = BootAnchor(directory: directory, proc: proc)
        var reader = LinuxPeerIdentity.reading(anchor: anchor)
        reader.peerPidfd = { _ in throw POSIXError(.ENOPROTOOPT) }
        var pair: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        defer { close(pair[0]); close(pair[1]) }

        let found = try reader.identity(for: pair[1])

        XCTAssertEqual(found.pid, getpid())
        XCTAssertEqual(found, try XCTUnwrap(LinuxProcessSystem(anchor: anchor).processMetadata(pid: getpid())).identity)
    }

    // MARK: - The agent's file

    private func file(mode: mode_t) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("trust-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("claude").path
        FileManager.default.createFile(atPath: path, contents: Data("#!/bin/sh\nsleep 30\n".utf8))
        XCTAssertEqual(chmod(path, mode), 0)
        return path
    }

    func testAFileOnlyItsOwnerWritesIsTrusted() throws {
        XCTAssertEqual(try LinuxFileTrust().provenance(ofExecutableAt: try file(mode: 0o755)), .trustedFile)
        XCTAssertEqual(try LinuxFileTrust().provenance(ofExecutableAt: "/bin/sh"), nil, "a link is not the file")
        let shell = try XCTUnwrap(FileSystemExecutablePathResolver().resolveExecutablePath("/bin/sh"))
        XCTAssertEqual(try LinuxFileTrust().provenance(ofExecutableAt: shell), .trustedFile, "root's own")
    }

    func testAFileTheGroupOrOthersWriteIsNot() throws {
        XCTAssertNil(try LinuxFileTrust().provenance(ofExecutableAt: try file(mode: 0o775)))
        XCTAssertNil(try LinuxFileTrust().provenance(ofExecutableAt: try file(mode: 0o757)))
    }

    func testAnotherUsersFileIsNot() throws {
        var status = stat()
        XCTAssertEqual(lstat(try file(mode: 0o755), &status), 0)
        XCTAssertTrue(LinuxFileTrust.trusts(status, owner: status.st_uid))
        XCTAssertFalse(LinuxFileTrust.trusts(status, owner: status.st_uid &+ 1))
    }

    func testADirectoryOrNothingIsNot() throws {
        XCTAssertNil(try LinuxFileTrust().provenance(ofExecutableAt: FileManager.default.temporaryDirectory.path))
        XCTAssertNil(try LinuxFileTrust().provenance(ofExecutableAt: "/nonexistent/\(UUID().uuidString)"))
    }

    /// The update deleted the file a session runs: `/proc/<pid>/exe` still
    /// opens it, and the path is the one it ran from.
    func testADeletedFileIsAskedThroughTheProcess() throws {
        let copy = try file(mode: 0o755)
        try FileManager.default.removeItem(atPath: copy)
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: copy)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: copy)
        child.arguments = ["30"]
        try child.run()
        defer {
            child.terminate()
            child.waitUntilExit()
        }
        let system = LinuxProcessSystem()
        let identity = try XCTUnwrap(try system.processMetadata(pid: child.processIdentifier)).identity
        try FileManager.default.removeItem(atPath: copy)

        XCTAssertEqual(
            KernelRunningExecutableInspector().executable(of: identity),
            RunningExecutable(path: copy, provenance: .trustedFile))
        let stranger = ProcessIdentity(pid: identity.pid, startTime: identity.startTime + 1, uid: identity.uid)
        XCTAssertNil(KernelRunningExecutableInspector().executable(of: stranger))
    }

    func testADeletedFileOthersCouldWriteIsNot() throws {
        let copy = try file(mode: 0o755)
        try FileManager.default.removeItem(atPath: copy)
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: copy)
        XCTAssertEqual(chmod(copy, 0o757), 0)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: copy)
        child.arguments = ["30"]
        try child.run()
        defer {
            child.terminate()
            child.waitUntilExit()
        }
        let identity = try XCTUnwrap(try LinuxProcessSystem().processMetadata(pid: child.processIdentifier)).identity
        try FileManager.default.removeItem(atPath: copy)

        XCTAssertNil(KernelRunningExecutableInspector().executable(of: identity))
    }
}
#endif
