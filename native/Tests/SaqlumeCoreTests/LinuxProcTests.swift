#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The process table and the readers beside it, from `/proc` (task 109).
final class LinuxProcTests: XCTestCase {
    // MARK: - stat

    func testTheNameEndsAtTheLastParenthesis() throws {
        let line = "4242 (a) b (c)) S 1 4242 4240 34817 4242 4194560 1 2 3 4 150 25 7 3 20 0 1 0 98765 1000 200 18446744073709551615"
        let stat = try XCTUnwrap(ProcStat(line))
        XCTAssertEqual(stat.name, "a) b (c)")
        XCTAssertEqual(stat.state, "S")
        XCTAssertEqual(stat.parentPID, 1)
        XCTAssertEqual(stat.processGroupID, 4242)
        XCTAssertEqual(stat.sessionLeader, 4240)
        XCTAssertEqual(stat.terminal, 34817)
        XCTAssertEqual(stat.userTicks, 150)
        XCTAssertEqual(stat.systemTicks, 25)
        XCTAssertEqual(stat.reapedUserTicks, 7)
        XCTAssertEqual(stat.reapedSystemTicks, 3)
        XCTAssertEqual(stat.startTicks, 98765)
        XCTAssertFalse(stat.stopped)
    }

    func testStoppedIsTOrLittleT() throws {
        let fields = "1 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1"
        XCTAssertTrue(try XCTUnwrap(ProcStat("9 (x) T \(fields)")).stopped)
        XCTAssertTrue(try XCTUnwrap(ProcStat("9 (x) t \(fields)")).stopped)
        XCTAssertNil(ProcStat("9 (x) S 1 2"))
        XCTAssertNil(ProcStat("no parenthesis"))
    }

    func testTerminalsAreNamedAsPsNamesThem() {
        XCTAssertNil(linuxTerminalName(0))
        XCTAssertEqual(linuxTerminalName(136 << 8 | 3), "pts/3")
        // Minor 300: its high bits sit above the major.
        XCTAssertEqual(linuxTerminalName((136 << 8) | (300 & 0xff) | ((300 & 0xfff00) << 12)), "pts/300")
        XCTAssertEqual(linuxTerminalName(137 << 8 | 1), "pts/257")
        XCTAssertEqual(linuxTerminalName(4 << 8 | 2), "tty2")
        XCTAssertNil(linuxTerminalName(5 << 8 | 1), "the console is not a terminal of a session")
    }

    func testTheNameIsArgvZerosWhenCommAgrees() {
        XCTAssertEqual(linuxProcessName(comm: "codex-code-mode", arguments: ["/opt/x/codex-code-mode-host", "--a"]), "codex-code-mode-host")
        XCTAssertEqual(linuxProcessName(comm: "saqlume-hook", arguments: ["/home/u/bin/saqlume-hook"]), "saqlume-hook")
        XCTAssertEqual(linuxProcessName(comm: "node", arguments: ["claude", "--resume"]), "node", "a process that renamed itself")
        XCTAssertEqual(linuxProcessName(comm: "kworker/0:1", arguments: []), "kworker/0:1")
        XCTAssertEqual(linuxProcessName(comm: "sh", arguments: [""]), "sh")
    }

    // MARK: - The boot's moment

    private func fakeProc(btime: UInt64, boot: String) throws -> (ProcFileSystem, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("proc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("sys/kernel/random"), withIntermediateDirectories: true)
        try "cpu  1 2 3\nbtime \(btime)\nprocesses 9\n".write(
            to: root.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
        try "\(boot)\n".write(
            to: root.appendingPathComponent("sys/kernel/random/boot_id"), atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (ProcFileSystem(root: root.path), root)
    }

    /// The waiting of every thread that lives, not the first one's alone;
    /// none from a kernel that keeps no such file (task 462).
    func testWhatAProcessWaitedIsItsThreadsTogether() throws {
        let (proc, root) = try fakeProc(btime: 1_700_000_000, boot: "b")
        for (thread, line) in [("40", "900 2000000000 12\n"), ("41", "10 500000000 3\n"), ("42", nil)] as [(String, String?)] {
            let folder = root.appendingPathComponent("40/task/\(thread)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try line?.write(to: folder.appendingPathComponent("schedstat"), atomically: true, encoding: .utf8)
        }

        XCTAssertEqual(proc.waitedNanoseconds(of: 40), 2_500_000_000)
        XCTAssertEqual(proc.waitedNanoseconds(of: 41), 0)
    }

    private func folder() -> URL {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("anchor-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
        return made
    }

    func testTheBootIsReadOnceForTheWholeBoot() throws {
        let (proc, root) = try fakeProc(btime: 1_800_000_000, boot: "b1")
        let directory = folder()
        XCTAssertEqual(BootAnchor(directory: directory, proc: proc).seconds(), 1_800_000_000)

        // The clock stepped: btime moved, the anchor did not, for this reader
        // and for the next process's.
        try "btime 1800000042\n".write(to: root.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
        XCTAssertEqual(BootAnchor(directory: directory, proc: proc).seconds(), 1_800_000_000)
        XCTAssertEqual(
            try String(contentsOf: directory.appendingPathComponent("boot-b1"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
            "1800000000")
    }

    func testAnotherBootTakesItsOwnAndTheOldOneGoes() throws {
        let (proc, root) = try fakeProc(btime: 100, boot: "b1")
        let directory = folder()
        XCTAssertEqual(BootAnchor(directory: directory, proc: proc).seconds(), 100)
        try "btime 200\n".write(to: root.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
        try "b2\n".write(to: root.appendingPathComponent("sys/kernel/random/boot_id"), atomically: true, encoding: .utf8)

        XCTAssertEqual(BootAnchor(directory: directory, proc: proc).seconds(), 200)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(names, ["boot-b2"])
    }

    func testNoFolderIsTheLiveBoot() throws {
        let (proc, root) = try fakeProc(btime: 100, boot: "b1")
        let anchor = BootAnchor(directory: nil, proc: proc)
        XCTAssertEqual(anchor.seconds(), 100)
        try "btime 150\n".write(to: root.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
        XCTAssertEqual(BootAnchor(directory: nil, proc: proc).seconds(), 150)
    }

    func testAStartIsTheBootAndTheTicks() throws {
        let (proc, _) = try fakeProc(btime: 1_000, boot: "b1")
        let anchor = BootAnchor(directory: folder(), proc: proc)
        XCTAssertEqual(anchor.startTime(ticks: 250), 1_000 * 1_000_000 + 250 * (1_000_000 / linuxClockTicks))
    }

    // MARK: - Live processes

    private func spawn(_ executable: String, _ arguments: [String], environment: [String: String]? = nil) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        try process.run()
        addTeardownBlock {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }
        return process
    }

    private func eventually<T>(_ seconds: TimeInterval = 10, _ body: () throws -> T?) rethrows -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let found = try body() { return found }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return try body()
    }

    func testAChildIsReadWhole() throws {
        let child = try spawn("/bin/sleep", ["30"])
        let system = LinuxProcessSystem()
        let metadata = try XCTUnwrap(eventually { try system.processMetadata(pid: child.processIdentifier).flatMap { $0.basename == "sleep" ? $0 : nil } })

        XCTAssertEqual(metadata.identity.pid, child.processIdentifier)
        XCTAssertEqual(metadata.identity.uid, geteuid())
        XCTAssertEqual(metadata.parentPID, getpid())
        let age = Date().timeIntervalSince1970 - TimeInterval(metadata.identity.startTime) / 1_000_000
        XCTAssertGreaterThanOrEqual(age, -1)
        XCTAssertLessThan(age, 60)
        let details = try XCTUnwrap(try system.processDetails(for: metadata))
        XCTAssertEqual(details.executablePath.map { ($0 as NSString).lastPathComponent }, "sleep")
        XCTAssertEqual(details.cwd, FileManager.default.currentDirectoryPath)
        XCTAssertGreaterThan(details.residentBytes, 0)
        XCTAssertTrue(try system.listProcessIDs().contains(child.processIdentifier))
        // The same start for the same process, asked again and by another reader.
        XCTAssertEqual(try system.processMetadata(pid: child.processIdentifier)?.identity, metadata.identity)
        let start = try XCTUnwrap(LinuxProcessStarts().startTime(of: child.processIdentifier))
        XCTAssertEqual(UInt64(start.seconds) * 1_000_000 + UInt64(start.microseconds), metadata.identity.startTime)
    }

    func testAStoppedChildIsStopped() throws {
        let child = try spawn("/bin/sleep", ["30"])
        kill(child.processIdentifier, SIGSTOP)
        defer { kill(child.processIdentifier, SIGCONT) }
        let system = LinuxProcessSystem()
        XCTAssertNotNil(eventually { try? system.processMetadata(pid: child.processIdentifier).flatMap { $0.stopped ? $0 : nil } })
    }

    func testAnotherStartUnderThePidHasNoDetails() throws {
        let child = try spawn("/bin/sleep", ["30"])
        let system = LinuxProcessSystem()
        let metadata = try XCTUnwrap(try system.processMetadata(pid: child.processIdentifier))
        let other = ProcessIdentity(pid: metadata.identity.pid, startTime: metadata.identity.startTime + 1, uid: metadata.identity.uid)
        let impostor = LibprocProcessMetadata(identity: other, parentPID: metadata.parentPID, basename: metadata.basename)

        XCTAssertNil(try system.processDetails(for: impostor))
        XCTAssertNil(LinuxRunTimes().times(of: other))
    }

    func testAGoneProcessIsNoSuchProcess() throws {
        let child = try spawn("/bin/true", [])
        child.waitUntilExit()
        XCTAssertNil(try LinuxProcessSystem().processMetadata(pid: child.processIdentifier))
        XCTAssertNil(LinuxProcessStarts().startTime(of: child.processIdentifier))
    }

    /// A deleted program still runs: the table keeps it, with no path, as
    /// `proc_pidpath` on macOS.
    func testADeletedProgramRunsOnWithoutAPath() throws {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("sleep-\(UUID().uuidString)")
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: copy.path)
        let child = try spawn(copy.path, ["30"])
        let system = LinuxProcessSystem()
        let metadata = try XCTUnwrap(eventually { try system.processMetadata(pid: child.processIdentifier).flatMap { $0.basename.hasPrefix("sleep-") ? $0 : nil } })
        try FileManager.default.removeItem(at: copy)

        let details = try XCTUnwrap(try system.processDetails(for: metadata))
        XCTAssertNil(details.executablePath)
        XCTAssertEqual(LinuxProcessSystem.livePath("/x/y (deleted)"), nil)
        XCTAssertEqual(LinuxProcessSystem.livePath("/x/y"), "/x/y")
    }

    /// `reaped`: a shell's time includes the busy child it waited for.
    func testTheTimeOfAReapedChildIsTheParents() throws {
        let busy = "i=0; while [ $i -lt 400000 ]; do i=$((i+1)); done"
        let shell = try spawn("/bin/sh", ["-c", "sh -c '\(busy)'; sleep 30"])
        let system = LinuxProcessSystem()
        let identity = try XCTUnwrap(try system.processMetadata(pid: shell.processIdentifier)).identity

        let times = try XCTUnwrap(eventually(30) { LinuxRunTimes().times(of: identity).flatMap { $0.reaped > 0 ? $0 : nil } })
        XCTAssertGreaterThan(times.reaped, 0)
        XCTAssertGreaterThan(times.total, times.own)
    }

    func testArgumentsAndEnvironmentReadAsMacOSLaysThemOut() throws {
        let child = try spawn("/bin/sleep", ["37"], environment: ["CODEX_THREAD_ID": "019e89a5-27ab-7c93-8e1d-2c0f3b1a9d10", "PATH": "/usr/bin:/bin"])
        let identity = try XCTUnwrap(try LinuxProcessSystem().processMetadata(pid: child.processIdentifier)).identity

        let arguments = try XCTUnwrap(eventually { () -> EphemeralArguments? in
            let read = try? DarwinEphemeralArgumentReader().arguments(of: identity)
            return read?.first == "37" ? read : nil
        })
        XCTAssertEqual(arguments.invocation, "/bin/sleep")
        XCTAssertEqual(arguments.codexThreadID, "019e89a5-27ab-7c93-8e1d-2c0f3b1a9d10")
        XCTAssertTrue(arguments.carriesEnvironment)
    }

    /// An environment longer than a page is read whole: the thread stands
    /// last, after 16 KiB of others. `environ` is read through the same
    /// whole-file read as `/proc/net/tcp`, which Foundation cut at a page
    /// (task 109, 2026-12-17).
    func testAnEnvironmentLongerThanAPageIsReadWhole() throws {
        // `env -i` sets them in the order given, so the thread is last.
        let fillers = (0..<64).map { "SAQLUME_FILLER_\($0)=" + String(repeating: "x", count: 256) }
        let child = try spawn(
            "/usr/bin/env",
            ["-i"] + fillers + ["CODEX_THREAD_ID=019e89a5-27ab-7c93-8e1d-2c0f3b1a9d11", "/bin/sleep", "38"],
            environment: [:])
        let identity = try XCTUnwrap(try LinuxProcessSystem().processMetadata(pid: child.processIdentifier)).identity

        let arguments = try XCTUnwrap(eventually { () -> EphemeralArguments? in
            let read = try? DarwinEphemeralArgumentReader().arguments(of: identity)
            return read?.first == "38" ? read : nil
        })
        let environ = try XCTUnwrap(ProcFileSystem.contents(atPath: "/proc/\(child.processIdentifier)/environ"))
        XCTAssertGreaterThan(environ.count, 16 * 1024)
        XCTAssertEqual(arguments.codexThreadID, "019e89a5-27ab-7c93-8e1d-2c0f3b1a9d11")
    }

    func testEveryUsersProcessesAreListed() throws {
        let samples = try LinuxSystemProcessListing().samples()
        let first = try XCTUnwrap(samples.first { $0.pid == 1 }, "\(samples.count) processes")
        XCTAssertEqual(first.uid, 0)
        XCTAssertFalse(first.basename.isEmpty)
        XCTAssertNotNil(samples.first { $0.pid == getpid() })
    }

    func testTheOwnOpenFilesAreTheirPaths() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("open-\(UUID().uuidString)").path
        FileManager.default.createFile(atPath: path, contents: Data("x".utf8))
        defer { unlink(path) }
        let descriptor = open(path, O_RDONLY)
        defer { close(descriptor) }

        XCTAssertTrue(CodexSessionNameReader.livePaths(for: getpid()).contains(path))
    }

    func testThePoolIsTheKernelsCount() throws {
        let gauge = PtyPoolGauge.system()
        let pool = try XCTUnwrap(gauge.read())
        XCTAssertGreaterThan(pool.limit, 0)
        XCTAssertLessThanOrEqual(pool.used, pool.limit)
        XCTAssertTrue(PtyHolderCensus.isPseudoTerminalPath("/dev/pts/12"))
        XCTAssertFalse(PtyHolderCensus.isPseudoTerminalPath("/dev/pts/ptmx"))
    }

    // MARK: - /proc/net/tcp

    func testALineOfTheTCPTableIsRead() throws {
        let listen = try XCTUnwrap(LinuxLocalConnections.TCPEntry(
            "   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 123456 1 0000000000000000 100 0 0 10 0"))
        XCTAssertEqual(listen.localPort, 8080)
        XCTAssertTrue(listen.localOnLoopback)
        XCTAssertEqual(listen.state, 0x0A)
        XCTAssertEqual(listen.inode, 123456)

        let v6 = try XCTUnwrap(LinuxLocalConnections.TCPEntry(
            "   1: 00000000000000000000000001000000:1F90 0000000000000000FFFF00000100007F:C350 01 00000000:00000000 00:00000000 00000000  1000        0 777 1 0000000000000000 20 4 30 10 -1"))
        XCTAssertTrue(v6.localOnLoopback, "::1")
        XCTAssertTrue(v6.remoteOnLoopback, "::ffff:127.0.0.1")
        XCTAssertEqual(v6.remotePort, 50000)

        let outside = try XCTUnwrap(LinuxLocalConnections.TCPEntry(
            "   2: 0A00020F:1F90 0100007F:C350 01 00000000:00000000 00:00000000 00000000  1000        0 778 1 0 20 4 30 10 -1"))
        XCTAssertFalse(outside.localOnLoopback)
    }
}
#endif
