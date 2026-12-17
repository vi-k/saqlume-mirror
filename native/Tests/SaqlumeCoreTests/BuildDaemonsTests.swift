#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// Which processes are build daemons and whom each works for, over made-up
/// trees and sockets (task 338).
final class BuildDaemonsTests: XCTestCase {
    private typealias Link = LocalConnections.Link

    private static func process(
        _ pid: Int32, parent: Int32 = 1, path: String = "/opt/jdk/bin/java", uid: uid_t = getuid()
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(pid: pid, startTime: UInt64(1_000 + pid), uid: uid), parentPID: parent,
            resolvedExecutablePath: path, cwd: "/Users/me/app", cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 0, basename: URL(fileURLWithPath: path).lastPathComponent)
    }

    private static let client = process(10, parent: 9)
    /// Its first port serves builds, as a Gradle daemon's does.
    private static let gradle = process(20)
    private static let worker = process(21, parent: 20)
    private static let kotlin = process(30)
    private static let other = process(40)
    private static let all = [client, gradle, worker, kotlin, other]

    /// Each pair connected: the client's pid and the server's. A server
    /// listens on 1000 + its pid.
    private func sockets(_ pairs: [(client: Int32, server: Int32)]) -> [Int32: LocalConnections] {
        var made: [Int32: LocalConnections] = [:]
        for (index, pair) in pairs.enumerated() {
            let link = Link(local: UInt16(50_000 + index), remote: UInt16(1_000 + pair.server))
            made[pair.client, default: LocalConnections()].links.insert(link)
            made[pair.server, default: LocalConnections()].links.insert(link.mirrored)
            made[pair.server, default: LocalConnections()].listening.insert(link.remote)
        }
        return made
    }

    private func serving(
        _ members: [ProcessSnapshot], _ pairs: [(client: Int32, server: Int32)],
        kinds: [Int32: BuildDaemonKind] = [20: .gradle, 30: .kotlin, 40: .gradle],
        processes: [ProcessSnapshot] = all, excluded: Set<ProcessIdentity> = []
    ) -> [Int32] {
        let byPID = Dictionary(uniqueKeysWithValues: processes.map { ($0.identity.pid, $0.identity) })
        func keyed<Value>(_ values: [Int32: Value]) -> [ProcessIdentity: Value] {
            Dictionary(uniqueKeysWithValues: values.compactMap { pid, value in byPID[pid].map { ($0, value) } })
        }
        return BuildDaemons(
            kinds: keyed(kinds), connections: keyed(sockets(pairs)), processes: processes,
            kernel: ProcessTreeBuilder(processes: processes), excluded: excluded
        ).serving(members.map(\.identity)).map(\.pid).sorted()
    }

    // MARK: - Whom a daemon works for

    func testADaemonWorksForTheClientConnectedToItWithItsWholeTree() {
        XCTAssertEqual(serving([Self.client], [(10, 20)]), [20, 21])
    }

    func testAnIdleDaemonAndOneOfSomebodyElseWorkForNobodyHere() {
        XCTAssertEqual(serving([Self.client], []), [])
        XCTAssertEqual(serving([Self.client], [(99, 20)]), [])
    }

    /// A session runs a proxy on this Mac and somebody's build fetches
    /// through it: the daemon is the client there, and not the session's.
    func testADaemonThatIsTheClientWorksForNoOne() {
        XCTAssertEqual(serving([Self.client], [(20, 10)]), [])
        // The same with that daemon at work for its own client.
        XCTAssertEqual(serving([Self.client], [(20, 10), (99, 20)]), [])
    }

    func testAProcessThatIsNoBuildDaemonIsNotTaken() {
        XCTAssertEqual(serving([Self.client], [(10, 20)], kinds: [:]), [])
    }

    /// The first build: the client started the daemon, which is in its tree.
    func testADaemonInTheTreeAlreadyIsNotCountedTwice() {
        let child = Self.process(20, parent: 10)
        let processes = [Self.client, child, Self.worker]
        XCTAssertEqual(serving([Self.client, child, Self.worker], [(10, 20)], processes: processes), [])
    }

    func testAKotlinDaemonAnotherStartedIsReachedFromTheGradleOne() {
        XCTAssertEqual(serving([Self.client], [(10, 20), (20, 30)]), [20, 21, 30])
    }

    /// One Kotlin daemon serves two builds and calls each back: past it lies
    /// the other build, whether the daemon was reached or was in the tree.
    func testTheWalkDoesNotGoThroughAKotlinDaemon() {
        XCTAssertEqual(serving([Self.client], [(10, 20), (20, 30), (30, 20), (30, 40), (40, 30)]), [20, 21, 30])
        let child = Self.process(30, parent: 20)
        let processes = [Self.client, Self.gradle, child, Self.other]
        XCTAssertEqual(
            serving([Self.client, Self.gradle, child], [(10, 20), (20, 30), (30, 40)], processes: processes), [])
    }

    /// A test of the build runs a build of its own (TestKit).
    func testADaemonReachedFromADaemonsWorker() {
        XCTAssertEqual(serving([Self.client], [(10, 20), (21, 40)]), [20, 21, 40])
    }

    /// The desk's run and another session are measured on their own, under a
    /// daemon and as one.
    func testWhatIsMeasuredOnItsOwnIsLeftOut() {
        XCTAssertEqual(serving([Self.client], [(10, 20)], excluded: [Self.worker.identity]), [20])
        XCTAssertEqual(serving([Self.client], [(10, 20)], excluded: [Self.gradle.identity]), [])
    }

    // MARK: - Which processes are daemons

    func testADaemonIsToldByItsMainClass() {
        XCTAssertEqual(
            BuildDaemonKind.of(["java", "-cp", "x.jar", "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.5.0"]),
            .gradle)
        XCTAssertEqual(
            BuildDaemonKind.of(["java", "org.jetbrains.kotlin.daemon.KotlinCompileDaemon", "--daemon-runFilesPath"]),
            .kotlin)
        XCTAssertNil(BuildDaemonKind.of(["java", "-classpath", "gradle-wrapper.jar", "org.gradle.wrapper.GradleWrapperMain"]))
        XCTAssertNil(BuildDaemonKind.of([]))
    }

    /// Read once for the program a process runs, of a `java` alone, and
    /// again while it could not be read.
    func testACommandLineIsReadOnce() {
        var readings = BuildDaemonReadings()
        var asked: [Int32] = []
        var line = ["java", BuildDaemonKind.gradle.rawValue]
        func daemons(_ processes: [ProcessSnapshot]) -> [ProcessIdentity: BuildDaemonKind] {
            readings.daemons(among: processes) { asked.append($0.pid); return line }
        }
        let shell = Self.process(50, path: "/bin/zsh")
        XCTAssertEqual(daemons([Self.gradle, shell]), [Self.gradle.identity: .gradle])
        XCTAssertEqual(daemons([Self.gradle, shell]), [Self.gradle.identity: .gradle])
        XCTAssertEqual(asked, [20])

        line = []
        XCTAssertEqual(daemons([Self.other]), [:])
        line = ["java", BuildDaemonKind.kotlin.rawValue]
        XCTAssertEqual(daemons([Self.other]), [Self.other.identity: .kotlin])
        XCTAssertEqual(asked, [20, 40, 40])
    }
}
