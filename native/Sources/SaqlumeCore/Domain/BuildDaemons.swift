import Foundation

/// A build daemon that outlives the command that started it and works for
/// the next one from outside its tree (task 338), told by the main class on
/// its command line: that says the same in every version, wherever the
/// daemon was started and whatever folder it keeps its files in.
enum BuildDaemonKind: String, Sendable, CaseIterable {
    case gradle = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"
    case kotlin = "org.jetbrains.kotlin.daemon.KotlinCompileDaemon"

    /// The kind of the daemon these are the command line's words of.
    static func of(_ words: [String]) -> BuildDaemonKind? {
        allCases.first { words.contains($0.rawValue) }
    }

    /// What the snapshot calls it.
    var wireName: String {
        switch self {
        case .gradle: "gradle"
        case .kotlin: "kotlin"
        }
    }
}

/// Which processes are build daemons, remembered from cycle to cycle: the
/// command line is read of a `java` alone, and once for the program it runs.
struct BuildDaemonReadings: Sendable {
    static let program = "java"

    private var readings: [ProcessIdentity: (path: String?, kind: BuildDaemonKind?)] = [:]

    init() {}

    mutating func daemons(
        among processes: [ProcessSnapshot], commandLine: (ProcessIdentity) -> [String]
    ) -> [ProcessIdentity: BuildDaemonKind] {
        var kept: [ProcessIdentity: (path: String?, kind: BuildDaemonKind?)] = [:]
        for process in processes where process.basename == Self.program {
            let path = process.resolvedExecutablePath
            if let known = readings[process.identity], known.path == path {
                kept[process.identity] = known
                continue
            }
            let words = commandLine(process.identity)
            // Not read is not an answer: asked again next cycle.
            if !words.isEmpty { kept[process.identity] = (path, BuildDaemonKind.of(words)) }
        }
        readings = kept
        return kept.compactMapValues(\.kind)
    }
}

/// The build daemons of one cycle and whom each works for (task 338): a
/// client keeps a connection to its daemon over the loopback for as long as
/// the build goes, and an idle daemon has none.
struct BuildDaemons: Sendable {
    private let kinds: [ProcessIdentity: BuildDaemonKind]
    private let connections: [ProcessIdentity: LocalConnections]
    private let kernel: ProcessTreeBuilder
    private let byIdentity: [ProcessIdentity: ProcessSnapshot]
    private let excluded: Set<ProcessIdentity>
    /// The daemon at the other end, by the client's end of the connection.
    private let byClientLink: [LocalConnections.Link: ProcessIdentity]

    /// [connections] are those of the daemons and of every process that may
    /// be a client of one. [excluded] are the roots measured on their own:
    /// other sessions and the desk's runs.
    init(
        kinds: [ProcessIdentity: BuildDaemonKind], connections: [ProcessIdentity: LocalConnections],
        processes: [ProcessSnapshot], kernel: ProcessTreeBuilder, excluded: Set<ProcessIdentity>
    ) {
        self.kinds = kinds
        self.connections = connections
        self.kernel = kernel
        self.byIdentity = Dictionary(processes.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        self.excluded = excluded
        var byClientLink: [LocalConnections.Link: ProcessIdentity] = [:]
        // By the port the daemon listens on, so that a daemon which is
        // itself somebody's client, of a proxy a session runs or of `adb`,
        // is not taken for that one's.
        for daemon in kinds.keys {
            for link in connections[daemon]?.served ?? [] { byClientLink[link.mirrored] = daemon }
        }
        self.byClientLink = byClientLink
    }

    /// The daemons working for [members] now, each with its tree, less what
    /// is in [members] already: a daemon its own client started is.
    ///
    /// The walk goes on from a Gradle daemon's tree, to a Kotlin daemon
    /// another one started or a Gradle daemon a test of the build runs. It
    /// does not go on from a Kotlin daemon: one serves several builds and
    /// calls each back, so past it lie the builds of others.
    func serving(_ members: [ProcessIdentity]) -> [ProcessIdentity] {
        guard !byClientLink.isEmpty else { return [] }
        var seen = Set(members)
        var walk = members
        var index = 0
        while index < walk.count {
            let process = walk[index]
            index += 1
            if kinds[process] == .kotlin { continue }
            for link in connections[process]?.links ?? [] {
                guard let daemon = byClientLink[link], !excluded.contains(daemon), !seen.contains(daemon)
                else { continue }
                for member in LoadRunWatch.tree(of: daemon, in: kernel, byIdentity: byIdentity, excluded: excluded)
                where seen.insert(member.identity).inserted {
                    walk.append(member.identity)
                }
            }
        }
        return Array(walk.dropFirst(members.count))
    }
}
