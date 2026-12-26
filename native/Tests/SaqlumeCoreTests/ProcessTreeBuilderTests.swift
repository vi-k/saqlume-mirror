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

final class ProcessTreeBuilderTests: XCTestCase {
    func testDecodesPrivacySafeFixtureAndAggregatesSameUIDTree() throws {
        let processes: [ProcessSnapshot] = try decodeFixture("ordinary-agent")
        let root = try XCTUnwrap(processes.first)

        let aggregate = try XCTUnwrap(
            ProcessTreeBuilder(processes: processes).aggregate(root: root.identity)
        )

        XCTAssertEqual(aggregate.identities, [root.identity, processes[1].identity, processes[2].identity])
        XCTAssertEqual(aggregate.totalCPUPercent.percent, 15.5, accuracy: 0.001)
        XCTAssertEqual(aggregate.totalResidentBytes, 120_586_240)
        XCTAssertEqual(aggregate.executableHistogram, ["codex": 1, "zsh": 1, "rg": 1])
        XCTAssertEqual(root.resolvedExecutablePath, "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex")
        XCTAssertEqual(root.cwd, "/Users/example/development/saqlume")
    }

    func testAggregatesOneHundredIdenticalShellChildren() throws {
        let processes: [ProcessSnapshot] = try decodeFixture("zsh-storm")
        let root = try XCTUnwrap(processes.first)

        let aggregate = try XCTUnwrap(
            ProcessTreeBuilder(processes: processes).aggregate(root: root.identity)
        )

        XCTAssertEqual(aggregate.identities.count, 101)
        XCTAssertEqual(aggregate.executableHistogram["zsh"], 100)
        XCTAssertEqual(aggregate.totalCPUPercent.percent, 11, accuracy: 0.001)
        XCTAssertEqual(aggregate.totalResidentBytes, 112_640)
    }

    func testCycleTerminatesAndMixedUIDDescendantIsExcluded() throws {
        let processes: [ProcessSnapshot] = try decodeFixture("hostile-tree")
        let root = processes[0]

        let aggregate = try XCTUnwrap(
            ProcessTreeBuilder(processes: processes).aggregate(root: root.identity)
        )

        XCTAssertEqual(Set(aggregate.identities), Set(processes[0...2].map(\.identity)))
        XCTAssertEqual(aggregate.totalCPUPercent.percent, 6, accuracy: 0.001)
        XCTAssertEqual(aggregate.totalResidentBytes, 600)
        XCTAssertEqual(aggregate.executableHistogram["zsh"], 1)
    }

    func testAmbiguousReusedParentPIDCannotClaimDescendants() throws {
        let processes: [ProcessSnapshot] = try decodeFixture("hostile-tree")
        let firstIdentity = processes[4].identity
        let reusedIdentity = processes[5].identity
        let builder = ProcessTreeBuilder(processes: processes)

        let first = try XCTUnwrap(builder.aggregate(root: firstIdentity))
        let reused = try XCTUnwrap(builder.aggregate(root: reusedIdentity))

        XCTAssertEqual(first.identities, [firstIdentity])
        XCTAssertEqual(reused.identities, [reusedIdentity])
    }

    /// Codex's shared server hangs under the window that happened to start it
    /// and works for every window. Detached, it and everything under it leave
    /// that window's tree. Adopted, a command it runs for another window's
    /// thread joins that window's tree, with everything under the command —
    /// even when the window was opened after the command began, which is a
    /// thread resumed in a new window.
    func testASharedServerIsCutOutAndItsCommandsGoToTheirWindows() throws {
        func process(_ pid: Int32, parent: Int32, start: UInt64, percent: Double) -> ProcessSnapshot {
            ProcessSnapshot(
                identity: ProcessIdentity(pid: pid, startTime: start, uid: 501),
                parentPID: parent,
                resolvedExecutablePath: nil,
                cwd: nil,
                cpuPercent: MachineCPUShare(percent: percent),
                residentBytes: 1,
                basename: "p\(pid)"
            )
        }
        let windowA = process(10, parent: 1, start: 100, percent: 1)
        let server = process(11, parent: 10, start: 110, percent: 5)
        let mcp = process(12, parent: 11, start: 111, percent: 2)
        let shell = process(13, parent: 11, start: 120, percent: 0)
        let python = process(14, parent: 13, start: 121, percent: 30)
        let worker = process(15, parent: 14, start: 122, percent: 10)
        let windowB = process(20, parent: 1, start: 130, percent: 1)
        let builder = ProcessTreeBuilder(
            processes: [windowA, server, mcp, shell, python, worker, windowB],
            shape: ProcessTreeShape(
                detached: [server.identity],
                adoptions: [python.identity: windowB.identity]
            )
        )

        XCTAssertEqual(builder.aggregate(root: windowA.identity)?.identities, [windowA.identity])
        let b = try XCTUnwrap(builder.aggregate(root: windowB.identity))
        XCTAssertEqual(Set(b.identities), Set([windowB, python, worker].map(\.identity)))
        XCTAssertEqual(b.totalCPUPercent.percent, 41, accuracy: 0.001)
        XCTAssertEqual(
            Set(try XCTUnwrap(builder.aggregate(root: server.identity)).identities),
            Set([server, mcp, shell].map(\.identity)),
            "what no window claims stays with the server"
        )
        XCTAssertEqual(
            ProcessTreeBuilder(processes: [windowA, server, mcp], shape: .plain)
                .aggregate(root: windowA.identity)?.identities,
            [windowA, server, mcp].map(\.identity),
            "the plain shape is the tree as the kernel draws it"
        )
    }

    func testLibprocProviderReadsDetailsOnlyForMonitoredUID() throws {
        let own = LibprocProcessMetadata(
            identity: ProcessIdentity(pid: 40, startTime: 100, uid: 501),
            parentPID: 1,
            basename: "codex"
        )
        let foreign = LibprocProcessMetadata(
            identity: ProcessIdentity(pid: 41, startTime: 101, uid: 502),
            parentPID: 1,
            basename: "zsh"
        )
        let system = FixtureLibprocSystem(
            metadata: [40: own, 41: foreign],
            details: [
                own.identity: LibprocProcessDetails(
                    executablePath: "/tmp/codex-link",
                    cwd: "/Users/example/project",
                    cpuTimeNanoseconds: 1_000_000_000,
                    residentBytes: 4_096
                )
            ],
            forbiddenDetailIdentities: [foreign.identity]
        )
        let provider = LibprocProcessProvider(
            system: system,
            pathResolver: FixtureProviderPathResolver(paths: [
                "/tmp/codex-link": "/resolved/codex"
            ]),
            monitoredUID: 501,
            processorCount: 2,
            now: { Date(timeIntervalSince1970: 100) }
        )

        let snapshots = try provider.snapshot()

        XCTAssertEqual(snapshots, [ProcessSnapshot(
            identity: own.identity,
            parentPID: 1,
            resolvedExecutablePath: "/resolved/codex",
            cwd: "/Users/example/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 4_096,
            basename: "codex"
        )])
    }

    func testLibprocProviderComputesWholeHostCPUAndResetsForReusedPID() throws {
        let clock = FixtureProcessClock(Date(timeIntervalSince1970: 100))
        let firstIdentity = ProcessIdentity(pid: 40, startTime: 100, uid: 501)
        let reusedIdentity = ProcessIdentity(pid: 40, startTime: 200, uid: 501)
        let system = FixtureLibprocSystem(
            metadata: [40: LibprocProcessMetadata(
                identity: firstIdentity,
                parentPID: 1,
                basename: "codex"
            )],
            details: [
                firstIdentity: LibprocProcessDetails(
                    executablePath: "/resolved/codex",
                    cwd: nil,
                    cpuTimeNanoseconds: 1_000_000_000,
                    residentBytes: 100
                )
            ]
        )
        let provider = LibprocProcessProvider(
            system: system,
            pathResolver: FixtureProviderPathResolver.identity,
            monitoredUID: 501,
            processorCount: 2,
            now: clock.now
        )

        XCTAssertEqual(try provider.snapshot()[0].cpuPercent.percent, 0)
        clock.advance(by: 5)
        system.details[firstIdentity] = LibprocProcessDetails(
            executablePath: "/resolved/codex",
            cwd: nil,
            cpuTimeNanoseconds: 2_000_000_000,
            residentBytes: 100
        )
        XCTAssertEqual(try provider.snapshot()[0].cpuPercent.percent, 10, accuracy: 0.001)

        clock.advance(by: 5)
        system.metadata[40] = LibprocProcessMetadata(
            identity: reusedIdentity,
            parentPID: 1,
            basename: "codex"
        )
        system.details = [
            reusedIdentity: LibprocProcessDetails(
                executablePath: "/resolved/codex",
                cwd: nil,
                cpuTimeNanoseconds: 100_000_000,
                residentBytes: 100
            )
        ]

        let reused = try provider.snapshot()[0]
        XCTAssertEqual(reused.identity, reusedIdentity)
        XCTAssertEqual(reused.cpuPercent.percent, 0)
    }

    func testLibprocProviderSkipsVanishedProcessButPropagatesHardErrors() throws {
        let metadata = LibprocProcessMetadata(
            identity: ProcessIdentity(pid: 40, startTime: 100, uid: 501),
            parentPID: 1,
            basename: "codex"
        )
        let system = FixtureLibprocSystem(metadata: [40: metadata], details: [:])
        let provider = LibprocProcessProvider(
            system: system,
            pathResolver: FixtureProviderPathResolver.identity,
            monitoredUID: 501,
            now: { Date(timeIntervalSince1970: 100) }
        )

        XCTAssertEqual(try provider.snapshot(), [])

        system.detailError = .operationFailed(operation: "proc_pidinfo", pid: 40, code: EIO)
        XCTAssertThrowsError(try provider.snapshot()) { error in
            XCTAssertEqual(
                error as? LibprocProcessError,
                .operationFailed(operation: "proc_pidinfo", pid: 40, code: EIO)
            )
        }

        system.detailError = nil
        system.listError = .operationFailed(operation: "proc_listallpids", pid: nil, code: EIO)
        XCTAssertThrowsError(try provider.snapshot()) { error in
            XCTAssertEqual(
                error as? LibprocProcessError,
                .operationFailed(operation: "proc_listallpids", pid: nil, code: EIO)
            )
        }
    }

    func testLibprocProviderRejectsMetadataForDifferentPIDBeforeDetailRead() throws {
        let mismatched = LibprocProcessMetadata(
            identity: ProcessIdentity(pid: 99, startTime: 100, uid: 501),
            parentPID: 1,
            basename: "codex"
        )
        let system = FixtureLibprocSystem(
            metadata: [40: mismatched],
            details: [:],
            forbiddenDetailIdentities: [mismatched.identity]
        )
        let provider = LibprocProcessProvider(
            system: system,
            pathResolver: FixtureProviderPathResolver.identity,
            monitoredUID: 501,
            now: { Date(timeIntervalSince1970: 100) }
        )

        let snapshots = try provider.snapshot()
        XCTAssertEqual(snapshots, [])
    }

    #if os(macOS)
    /// The scan that never once finished in the field. Every other test of it
    /// runs against a fake system that answers for every process, so nothing
    /// noticed that a real process table refuses to be read at all for
    /// processes owned by anyone else.
    func testDarwinLibprocScansTheRealProcessTableWithoutRoot() throws {
        let provider = LibprocProcessProvider(
            system: DarwinLibprocSystem(),
            pathResolver: FixtureProviderPathResolver(paths: [:]),
            monitoredUID: getuid(),
            processorCount: ProcessInfo.processInfo.activeProcessorCount,
            now: Date.init
        )

        let snapshots = try provider.snapshot()

        XCTAssertTrue(
            snapshots.contains { $0.identity.pid == getpid() },
            "the scan must find the process running it"
        )
        XCTAssertTrue(snapshots.allSatisfy { $0.identity.uid == getuid() })
        XCTAssertEqual(
            snapshots.first { $0.identity.pid == getpid() }?.processGroupID,
            getpgrp(),
            "the scan carries the group the kernel has"
        )
    }

    func testDarwinLibprocBoundaryReadsCurrentIdentityWithoutArguments() throws {
        let system = DarwinLibprocSystem()

        let metadata = try XCTUnwrap(try system.processMetadata(pid: getpid()))
        let details = try XCTUnwrap(try system.processDetails(for: metadata))

        XCTAssertEqual(metadata.identity.pid, getpid())
        XCTAssertEqual(metadata.identity.uid, getuid())
        XCTAssertGreaterThan(metadata.identity.startTime, 0)
        // The group the kernel has, which is what names the command an orphan
        // came out of once its parent is gone.
        XCTAssertEqual(metadata.processGroupID, getpgrp())
        XCTAssertGreaterThan(details.residentBytes, 0)
        XCTAssertNotNil(details.executablePath)
    }

    func testDarwinLibprocBoundaryReportsCPUTimeInRealNanoseconds() throws {
        let system = DarwinLibprocSystem()
        let metadata = try XCTUnwrap(try system.processMetadata(pid: getpid()))

        burnProcessorTime(seconds: 0.1)
        let details = try XCTUnwrap(try system.processDetails(for: metadata))
        let independent = try selfCPUTimeNanosecondsFromRUsage()

        XCTAssertGreaterThan(independent, 50_000_000)
        XCTAssertEqual(
            Double(details.cpuTimeNanoseconds) / Double(independent),
            1,
            accuracy: 0.25
        )
    }

    func testDarwinLibprocBoundaryScalesCPUTimeByTheConfiguredTimebase() throws {
        let metadata = try XCTUnwrap(
            try DarwinLibprocSystem().processMetadata(pid: getpid())
        )
        let unscaled = DarwinLibprocSystem(
            timebase: MachTimebase(numerator: 1, denominator: 1)
        )
        let doubled = DarwinLibprocSystem(
            timebase: MachTimebase(numerator: 2, denominator: 1)
        )

        burnProcessorTime(seconds: 0.1)
        let raw = try XCTUnwrap(try unscaled.processDetails(for: metadata))
        let scaled = try XCTUnwrap(try doubled.processDetails(for: metadata))

        XCTAssertGreaterThan(raw.cpuTimeNanoseconds, 0)
        XCTAssertEqual(
            Double(scaled.cpuTimeNanoseconds) / Double(raw.cpuTimeNanoseconds),
            2,
            accuracy: 0.05
        )
    }
    #endif

    func testMachTimebaseSaturatesInsteadOfTrappingOnUnrepresentableCPUTime() {
        let timebase = MachTimebase(numerator: 125, denominator: 3)

        XCTAssertEqual(timebase.nanoseconds(fromAbsolute: .max), .max)
        XCTAssertEqual(timebase.nanoseconds(fromAbsolute: 3), 125)
    }

    #if os(macOS)
    /// The terminal and the process it was opened with, both the kernel's:
    /// `script` opens a terminal and starts the shell that leads it, and what
    /// the shell runs says that shell (task 528). A process with no terminal
    /// says neither.
    func testDarwinLibprocNamesTheLeaderOfATerminal() throws {
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        script.arguments = ["-q", "/dev/null", "/bin/sh", "-c", "/bin/sleep 30; true"]
        script.standardInput = Pipe()
        script.standardOutput = Pipe()
        try script.run()
        defer { script.terminate(); script.waitUntilExit() }
        let system = DarwinLibprocSystem()
        func child(of parent: Int32) throws -> LibprocProcessMetadata? {
            try system.listProcessIDs().lazy
                .compactMap { try? system.processMetadata(pid: $0) }
                .first { $0.parentPID == parent }
        }
        var shell: LibprocProcessMetadata?
        var sleeper: LibprocProcessMetadata?
        let deadline = Date().addingTimeInterval(5)
        repeat {
            shell = try child(of: script.processIdentifier)
            sleeper = try shell.flatMap { try child(of: $0.identity.pid) }
            usleep(20_000)
        } while sleeper?.basename != "sleep" && Date() < deadline
        defer { if let sleeper { kill(sleeper.identity.pid, SIGTERM) } }

        let leader = try XCTUnwrap(shell)
        XCTAssertNotNil(leader.tty)
        XCTAssertEqual(leader.ttyLeader, leader.identity.pid)
        XCTAssertEqual(sleeper?.tty, leader.tty)
        XCTAssertEqual(sleeper?.ttyLeader, leader.identity.pid)
        for process in try system.listProcessIDs().compactMap({ try system.processMetadata(pid: $0) }) {
            XCTAssertEqual(process.tty == nil, process.ttyLeader == nil, "told together or not at all")
        }
    }

    /// Ctrl+Z, read where the helper already reads every process: a child
    /// stopped by a signal is stopped in its metadata, and let go on, it is
    /// not. The real call, because the field is the kernel's.
    func testDarwinLibprocReadsAProcessStoppedBySignal() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["30"]
        try child.run()
        defer {
            kill(child.processIdentifier, SIGCONT)
            child.terminate()
            child.waitUntilExit()
        }
        let system = DarwinLibprocSystem()
        func stopped(within seconds: TimeInterval, is expected: Bool) throws -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            repeat {
                let metadata = try XCTUnwrap(try system.processMetadata(pid: child.processIdentifier))
                if metadata.stopped == expected { return true }
                usleep(10_000)
            } while Date() < deadline
            return false
        }

        XCTAssertTrue(try stopped(within: 1, is: false), "a running child is not stopped")
        XCTAssertEqual(kill(child.processIdentifier, SIGSTOP), 0)
        XCTAssertTrue(try stopped(within: 2, is: true), "SIGSTOP stops it")
        XCTAssertEqual(kill(child.processIdentifier, SIGCONT), 0)
        XCTAssertTrue(try stopped(within: 2, is: false), "SIGCONT lets it go on")
    }
    #endif

    /// The provider carries what the metadata said into the snapshot.
    func testLibprocProviderCarriesTheStoppedStateIntoTheSnapshot() throws {
        let stopped = LibprocProcessMetadata(
            identity: ProcessIdentity(pid: 40, startTime: 100, uid: 501),
            parentPID: 1,
            basename: "2.1.301",
            tty: "ttys011",
            stopped: true
        )
        let system = FixtureLibprocSystem(
            metadata: [40: stopped],
            details: [
                stopped.identity: LibprocProcessDetails(
                    executablePath: nil,
                    cwd: "/Users/example",
                    cpuTimeNanoseconds: 0,
                    residentBytes: 4_096
                )
            ]
        )
        let provider = LibprocProcessProvider(
            system: system,
            pathResolver: FixtureProviderPathResolver(paths: [:]),
            monitoredUID: 501,
            processorCount: 2,
            now: { Date(timeIntervalSince1970: 100) }
        )

        XCTAssertEqual(try provider.snapshot().map(\.stopped), [true])
    }

    #if os(macOS)
    func testDarwinLibprocKeepsALiveProcessWhoseExecutableWasDeleted() throws {
        let system = DarwinLibprocSystem(calls: ZeroedDarwinLibprocCalls(pathErrorCode: ENOENT))
        let metadata = try XCTUnwrap(try system.processMetadata(pid: 4_242))

        let details = try XCTUnwrap(try system.processDetails(for: metadata))

        XCTAssertNil(details.executablePath)
    }

    /// `proc_listallpids` says a failure by 0 and `errno`, not by a negative
    /// count: a machine without a process is none. Read as an empty list,
    /// every holder of a task or a phone would be dead to the cycle, and
    /// anyone could take it up (the third review of task 179).
    func testDarwinLibprocReadsNoProcessesAsAFailure() throws {
        let system = DarwinLibprocSystem(calls: ListingDarwinLibprocCalls(
            result: LibprocCallResult(value: 0, errorCode: ENOMEM)))

        XCTAssertThrowsError(try system.listProcessIDs())
    }

    func testDarwinLibprocStillReportsAHardPathFailure() throws {
        let system = DarwinLibprocSystem(calls: ZeroedDarwinLibprocCalls(pathErrorCode: EPERM))
        let metadata = try XCTUnwrap(try system.processMetadata(pid: 4_242))

        XCTAssertThrowsError(try system.processDetails(for: metadata))
    }

    func testDarwinLibprocMetadataBoundaryTreatsDisappearanceAsMissing() throws {
        for code in [Int32(0), ESRCH, ENOENT] {
            let system = DarwinLibprocSystem(calls: FixtureDarwinLibprocCalls(
                processInfoResult: LibprocCallResult(value: 0, errorCode: code)
            ))

            XCTAssertNil(try system.processMetadata(pid: 42), "errno \(code)")
        }
    }

    /// Measured on a plain Mac: of 117 processes, 40 answer `EPERM` here because
    /// they belong to another user. A process this helper may not look at is not
    /// a failure of the scan — it is simply not one of the processes being
    /// monitored, and the uid filter would have dropped it anyway.
    func testDarwinLibprocMetadataTreatsAnotherUsersProcessAsInvisible() throws {
        let system = DarwinLibprocSystem(calls: FixtureDarwinLibprocCalls(
            processInfoResult: LibprocCallResult(value: 0, errorCode: EPERM)
        ))

        XCTAssertNil(try system.processMetadata(pid: 42))
    }

    func testDarwinLibprocMetadataBoundaryThrowsTypedHardErrors() {
        for code in [EIO] {
            let system = DarwinLibprocSystem(calls: FixtureDarwinLibprocCalls(
                processInfoResult: LibprocCallResult(value: 0, errorCode: code)
            ))

            XCTAssertThrowsError(try system.processMetadata(pid: 42)) { error in
                XCTAssertEqual(
                    error as? LibprocProcessError,
                    .operationFailed(
                        operation: "proc_pidinfo(PROC_PIDTBSDINFO)",
                        pid: 42,
                        code: code
                    )
                )
                XCTAssertTrue(error.localizedDescription.contains("PID 42"))
            }
        }
    }
    #endif
}

private func burnProcessorTime(seconds: Double) {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    var sink: UInt64 = 0
    while ProcessInfo.processInfo.systemUptime < deadline {
        for value in 0..<2_000 {
            sink = sink &+ UInt64(value) &* 2_654_435_761
        }
    }
    XCTAssertNotEqual(sink, 1)
}

#if os(macOS)
private func selfCPUTimeNanosecondsFromRUsage() throws -> UInt64 {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else {
        throw LibprocProcessError.operationFailed(
            operation: "getrusage",
            pid: nil,
            code: errno
        )
    }
    let user = UInt64(usage.ru_utime.tv_sec) * 1_000_000_000
        + UInt64(usage.ru_utime.tv_usec) * 1_000
    let system = UInt64(usage.ru_stime.tv_sec) * 1_000_000_000
        + UInt64(usage.ru_stime.tv_usec) * 1_000
    return user + system
}
#endif

private func decodeFixture<Value: Decodable>(_ name: String) throws -> Value {
    let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/process-snapshots")
    let data = try Data(contentsOf: fixtures.appendingPathComponent("\(name).json"))
    return try JSONDecoder().decode(Value.self, from: data)
}

private final class FixtureLibprocSystem: LibprocSystemCalling, @unchecked Sendable {
    private let lock = NSLock()
    var metadata: [Int32: LibprocProcessMetadata]
    var details: [ProcessIdentity: LibprocProcessDetails]
    var forbiddenDetailIdentities: Set<ProcessIdentity>
    var listError: LibprocProcessError?
    var detailError: LibprocProcessError?

    init(
        metadata: [Int32: LibprocProcessMetadata],
        details: [ProcessIdentity: LibprocProcessDetails],
        forbiddenDetailIdentities: Set<ProcessIdentity> = []
    ) {
        self.metadata = metadata
        self.details = details
        self.forbiddenDetailIdentities = forbiddenDetailIdentities
    }

    func listProcessIDs() throws -> [Int32] {
        if let listError { throw listError }
        return metadata.keys.sorted()
    }

    func processMetadata(pid: Int32) throws -> LibprocProcessMetadata? {
        metadata[pid]
    }

    func processDetails(for metadata: LibprocProcessMetadata) throws -> LibprocProcessDetails? {
        if forbiddenDetailIdentities.contains(metadata.identity) {
            throw LibprocProcessError.operationFailed(
                operation: "foreign_process_detail",
                pid: metadata.identity.pid,
                code: EPERM
            )
        }
        if let detailError { throw detailError }
        return details[metadata.identity]
    }
}

private struct FixtureProviderPathResolver: ExecutablePathResolving {
    let paths: [String: String]

    static let identity = FixtureProviderPathResolver(paths: [:])

    func resolveExecutablePath(_ path: String) -> String? {
        paths.isEmpty ? path : paths[path]
    }
}

private final class FixtureProcessClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant: Date

    init(_ instant: Date) {
        self.instant = instant
    }

    func now() -> Date {
        lock.withLock { instant }
    }

    func advance(by seconds: TimeInterval) {
        lock.withLock {
            instant = instant.addingTimeInterval(seconds)
        }
    }
}

#if os(macOS)
private struct FixtureDarwinLibprocCalls: DarwinLibprocCalling {
    let processInfoResult: LibprocCallResult

    func listAllProcessIDs(
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        LibprocCallResult(value: 0, errorCode: 0)
    }

    func processInfo(
        pid: Int32,
        flavor: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        processInfoResult
    }

    func processPath(
        pid: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: UInt32
    ) -> LibprocCallResult {
        LibprocCallResult(value: 0, errorCode: 0)
    }
}

private struct ListingDarwinLibprocCalls: DarwinLibprocCalling {
    let result: LibprocCallResult

    func listAllProcessIDs(
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        result
    }

    func processInfo(
        pid: Int32,
        flavor: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        LibprocCallResult(value: 0, errorCode: EINVAL)
    }

    func processPath(
        pid: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: UInt32
    ) -> LibprocCallResult {
        LibprocCallResult(value: 0, errorCode: EINVAL)
    }
}

private struct ZeroedDarwinLibprocCalls: DarwinLibprocCalling {
    let pathErrorCode: Int32

    func listAllProcessIDs(
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        LibprocCallResult(value: 0, errorCode: 0)
    }

    func processInfo(
        pid: Int32,
        flavor: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: Int32
    ) -> LibprocCallResult {
        guard let buffer else { return LibprocCallResult(value: 0, errorCode: EINVAL) }
        memset(buffer, 0, Int(byteCount))
        return LibprocCallResult(value: byteCount, errorCode: 0)
    }

    func processPath(
        pid: Int32,
        buffer: UnsafeMutableRawPointer?,
        byteCount: UInt32
    ) -> LibprocCallResult {
        LibprocCallResult(value: 0, errorCode: pathErrorCode)
    }
}
#endif
