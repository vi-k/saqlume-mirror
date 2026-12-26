#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

enum StopProcessRole: String, Codable, Equatable, Sendable {
    case ordinary
    case agentSession
    case launchd
    case saqlumeHelper
    case saqlumeUI
    case saqlumeHook
    case externalTerminal

    /// A vendor's shared server — codex's, since 0.157.1. It hangs under the
    /// window that started it and runs the threads of every window, so
    /// stopping that window must not take it, and their work, along.
    case vendorServer

    var isProtected: Bool {
        switch self {
        case .ordinary, .agentSession:
            false
        case .launchd, .saqlumeHelper, .saqlumeUI, .saqlumeHook, .externalTerminal, .vendorServer:
            true
        }
    }

    /// The word the list of processes says for it (`TopConsumer.stopProtection`).
    /// What adopts orphans has none: it is not in the table of our own
    /// processes, which the list is made from.
    var protection: StopProtection? {
        switch self {
        case .ordinary, .agentSession, .launchd: nil
        case .saqlumeUI, .saqlumeHook: .saqlume
        case .saqlumeHelper: .helper
        case .externalTerminal: .terminal
        case .vendorServer: .service
        }
    }
}

/// Why a process of the owner's is never stopped, by its name on the wire:
/// the window offers no stop for it and says this in its card (task 535).
enum StopProtection: String, Equatable, Sendable {
    /// saqlume's own window or its hooks' bridge.
    case saqlume
    /// The helper itself.
    case helper
    /// A terminal, with whatever other sessions run in it.
    case terminal
    /// A vendor's shared server, which the sessions of all its windows need.
    case service
}

/// Which role each process has in a stop. One judge for the stop, which
/// refuses by it, and for the list of processes, which offers no stop where
/// it would be refused.
struct StopRoles: Sendable {
    let helperPID: Int32
    let sessionRoots: Set<ProcessIdentity>
    let sharedServers: Set<ProcessIdentity>
    let adopters: ProcessAdopters

    func role(of process: ProcessSnapshot) -> StopProcessRole {
        if process.identity.pid == helperPID { return .saqlumeHelper }
        // Launchd, or on Linux the user's `systemd` too: what adopts an
        // orphan is never stopped, and a child it took in is still ours to
        // stop (task 428).
        if adopters.contains(process.identity.pid) { return .launchd }
        if sessionRoots.contains(process.identity) { return .agentSession }
        if sharedServers.contains(process.identity) { return .vendorServer }
        switch process.basename.lowercased() {
        case "saqlume", "saqlume.app": return .saqlumeUI
        case "saqlume-hook": return .saqlumeHook
        case "terminal", "iterm2", "wezterm", "alacritty", "kitty", "ghostty", "warp":
            return .externalTerminal
        default: return .ordinary
        }
    }
}

struct StopControlProcess: Equatable, Sendable {
    let process: ProcessSnapshot
    let processGroupID: Int32
    let role: StopProcessRole

    init(
        process: ProcessSnapshot,
        processGroupID: Int32,
        role: StopProcessRole
    ) {
        self.process = process
        self.processGroupID = processGroupID
        self.role = role
    }
}

struct StopControlSnapshot: Equatable, Sendable {
    let processes: [StopControlProcess]
    let protectedIdentities: Set<ProcessIdentity>
    let callerProcessGroupID: Int32

    /// The pids that adopt an orphan (`ProcessAdopters`): process 1 and, on
    /// Linux, the user's `systemd`, which the table of our own processes
    /// does not hold (task 428).
    let adopters: Set<Int32>

    init(
        processes: [StopControlProcess],
        protectedIdentities: Set<ProcessIdentity>,
        callerProcessGroupID: Int32,
        adopters: Set<Int32> = [1]
    ) {
        self.processes = processes
        self.protectedIdentities = protectedIdentities
        self.callerProcessGroupID = callerProcessGroupID
        self.adopters = adopters.union([1])
    }
}

protocol StopControlProcessProviding: Sendable {
    func stopSnapshot() throws -> StopControlSnapshot

    /// Which of these processes still run, each by its whole identity: a pid
    /// taken by another process since is not the process asked about.
    func liveIdentities(among identities: [ProcessIdentity]) throws -> Set<ProcessIdentity>
}

extension StopControlProcessProviding {
    /// Read off a whole snapshot. The live provider asks each pid instead,
    /// which costs a call per process rather than the machine's table.
    func liveIdentities(among identities: [ProcessIdentity]) throws -> Set<ProcessIdentity> {
        let running = Set(try stopSnapshot().processes.map(\.process.identity))
        return Set(identities.filter(running.contains))
    }
}

protocol StopSessionProviding: Sendable {
    func session(id: String) -> TrackedAgentSession?
}

enum StopChannelKind: String, Codable, Equatable, Sendable {
    case local
    case telegram
}

enum StopChannel: Equatable, Sendable {
    case local
    case telegram(TelegramIdentity)

    var kind: StopChannelKind {
        switch self {
        case .local: .local
        case .telegram: .telegram
        }
    }

}

enum StopOperation: String, Codable, Equatable, Sendable {
    case graceful
    case force
}

enum StopExclusionReason: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case otherUID
    case pidReused
    case ambiguousPID
    case ambiguousIdentity
    case changedAncestry
    case missingRoot
    case cycle
    case invalidProcessGroup
    case reservedPID
    case protectedRole
    case explicitlyProtected
    case externalProcess
    case unsafeAncestor
    case newDescendant
    case snapshotUnavailable
}

struct StopExclusion: Codable, Equatable, Hashable, Sendable {
    let identity: ProcessIdentity
    let reason: StopExclusionReason

    init(identity: ProcessIdentity, reason: StopExclusionReason) {
        self.identity = identity
        self.reason = reason
    }
}

struct StopTarget: Equatable, Hashable, Sendable {
    let identity: ProcessIdentity
    let originalParentIdentity: ProcessIdentity?
    let originalParentPID: Int32
    let depth: Int
    let processGroupID: Int32
    let residentBytes: UInt64

    init(
        identity: ProcessIdentity,
        originalParentIdentity: ProcessIdentity?,
        originalParentPID: Int32,
        depth: Int,
        processGroupID: Int32,
        residentBytes: UInt64
    ) {
        self.identity = identity
        self.originalParentIdentity = originalParentIdentity
        self.originalParentPID = originalParentPID
        self.depth = depth
        self.processGroupID = processGroupID
        self.residentBytes = residentBytes
    }
}

struct StopPlan: Equatable, Sendable {
    let root: ProcessIdentity
    /// The targets that answer for themselves: the [root] of a tree, or every
    /// process of a gathered row, each its own root and no one's descendant.
    /// A target here is checked by its own identity alone, with no walk up
    /// to a root it does not have.
    let roots: Set<ProcessIdentity>
    let ownerUID: uid_t
    let targets: [StopTarget]
    let exclusions: [StopExclusion]
    let ancestryEvidence: [StopTarget]

    init(
        root: ProcessIdentity,
        roots: Set<ProcessIdentity>? = nil,
        ownerUID: uid_t,
        targets: [StopTarget],
        exclusions: [StopExclusion],
        ancestryEvidence: [StopTarget]? = nil
    ) {
        self.root = root
        self.roots = (roots ?? []).union([root])
        self.ownerUID = ownerUID
        self.targets = targets
        self.exclusions = exclusions
        self.ancestryEvidence = ancestryEvidence ?? targets
    }

    var targetsLeafToRoot: [StopTarget] {
        targets.sorted(by: Self.leafFirst)
    }

    func restricted(to identities: Set<ProcessIdentity>) -> StopPlan {
        StopPlan(
            root: root,
            roots: roots,
            ownerUID: ownerUID,
            targets: targets.filter { identities.contains($0.identity) },
            exclusions: exclusions,
            ancestryEvidence: ancestryEvidence
        )
    }

    static func leafFirst(_ lhs: StopTarget, _ rhs: StopTarget) -> Bool {
        if lhs.depth != rhs.depth { return lhs.depth > rhs.depth }
        if lhs.identity.pid != rhs.identity.pid { return lhs.identity.pid < rhs.identity.pid }
        return lhs.identity.startTime < rhs.identity.startTime
    }
}

enum StopChallengeState: String, Codable, Equatable, Sendable {
    case ready
    case rejected
}

enum StopChallengeReason: String, CaseIterable, Codable, Equatable, Sendable {
    case sessionNotFound
    /// The process the owner pointed at is not on the machine any more — it
    /// ended, or its pid now belongs to something else. Its own case rather than
    /// `unsafeTarget`: nothing is unsafe here, the target is simply gone.
    case targetNotFound
    case snapshotUnavailable
    case unsafeTarget
    case secureIdentifierUnavailable
    case noRemainingTargets
    case previousResultUnavailable
    case capacityUnavailable
}

struct StopChallengeSummary: Codable, Equatable, Sendable {
    let processCount: Int
    let residentBytes: UInt64

    /// How many processes call the target their parent and are not being
    /// stopped with it.
    ///
    /// Only a stop of one process says this, and it is the difference between
    /// closing a tab and dropping the browser: those children keep running, and
    /// `launchd` (on Linux the user's `systemd`) inherits them. A stop of a session leaves it out — there the
    /// tree is the target, and what would be left behind is already excluded
    /// and named one by one.
    let childCount: Int?

    /// Which processes a stop of processes will signal, by pid, in order. The
    /// window names them from its own list, and a list a cycle old named six
    /// over a stop of two: the owner's word of 2026-11-06, «проверь
    /// содержимое». A session's stop leaves it out, as it leaves out
    /// [childCount].
    let pids: [Int32]?

    init(
        processCount: Int,
        residentBytes: UInt64,
        childCount: Int? = nil,
        pids: [Int32]? = nil
    ) {
        self.processCount = min(max(processCount, 0), StopValidator.maximumTargetCount)
        self.residentBytes = residentBytes
        self.childCount = childCount.map { max($0, 0) }
        self.pids = pids.map { $0.sorted() }
    }
}

/// What is left of a question about a stop while the owner reads it: which
/// of its processes still run, and what they held when it was asked. The
/// owner's word of 2026-11-06, «если данные изменились, в окне это
/// отобразится? или будем закрывать уже несуществующие процессы?»
///
/// [State.expired] is a question the helper no longer holds — answered, gone
/// stale, or never this window's to ask about — and says nothing of processes.
struct StopCheck: Codable, Equatable, Sendable {
    enum State: String, Codable, Equatable, Sendable {
        case live
        case expired
    }

    let state: State
    let processCount: Int
    let residentBytes: UInt64
    let pids: [Int32]

    static let expired = StopCheck(state: .expired, processCount: 0, residentBytes: 0, pids: [])
}

struct StopChallenge: Codable, Equatable, Sendable {
    let id: String?
    let state: StopChallengeState
    let reason: StopChallengeReason?
    let channel: StopChannelKind
    let operation: StopOperation
    let summary: StopChallengeSummary?
    let expiresAt: Date?

    init(
        id: String?,
        state: StopChallengeState,
        reason: StopChallengeReason?,
        channel: StopChannelKind,
        operation: StopOperation,
        summary: StopChallengeSummary?,
        expiresAt: Date?
    ) {
        self.id = id
        self.state = state
        self.reason = reason
        self.channel = channel
        self.operation = operation
        self.summary = summary
        self.expiresAt = expiresAt
    }
}

enum StopSignal: String, Codable, Equatable, Hashable, Sendable {
    case interrupt
    case terminate
    case kill
}

enum StopSignalTarget: Codable, Equatable, Hashable, Sendable {
    case process(ProcessIdentity)
    case processGroup(Int32)
}

enum StopSignalOutcome: String, Codable, Equatable, Hashable, Sendable {
    case sent
    case alreadyExited
    case denied
    case failed
    case invalidTarget
}

struct StopSignalAttempt: Codable, Equatable, Hashable, Sendable {
    let signal: StopSignal
    let target: StopSignalTarget
    let outcome: StopSignalOutcome

    init(signal: StopSignal, target: StopSignalTarget, outcome: StopSignalOutcome) {
        self.signal = signal
        self.target = target
        self.outcome = outcome
    }
}

enum StopResultState: String, Codable, Equatable, Sendable {
    case completed
    case partial
    case rejected
    case cancelled
}

enum StopResultReason: String, CaseIterable, Codable, Equatable, Sendable {
    case unknownChallenge
    case expired
    case unauthorized
    case invalidated
    case snapshotUnavailable
    case auditUnavailable
    case noVerifiedTargets
    case cancelled
}

struct StopResult: Codable, Equatable, Sendable {
    static let maximumRecordedEntries = 512

    let id: String?
    let operation: StopOperation
    let state: StopResultState
    let reason: StopResultReason?
    let exited: [ProcessIdentity]
    let remaining: [ProcessIdentity]
    let exclusions: [StopExclusion]
    let signalAttempts: [StopSignalAttempt]

    init(
        id: String?,
        operation: StopOperation,
        state: StopResultState,
        reason: StopResultReason? = nil,
        exited: [ProcessIdentity] = [],
        remaining: [ProcessIdentity] = [],
        exclusions: [StopExclusion] = [],
        signalAttempts: [StopSignalAttempt] = []
    ) {
        self.id = id
        self.operation = operation
        self.state = state
        self.reason = reason
        self.exited = Array(exited.prefix(Self.maximumRecordedEntries))
        self.remaining = Array(remaining.prefix(Self.maximumRecordedEntries))
        self.exclusions = Array(exclusions.prefix(Self.maximumRecordedEntries))
        self.signalAttempts = Array(signalAttempts.prefix(Self.maximumRecordedEntries))
    }
}

enum StopAuditState: String, Codable, Equatable, Sendable {
    case intent
    case completed
    case partial
    case cancelled
    case rejected
}

struct StopAuditRecord: Codable, Equatable, Sendable {
    static let version = 1

    let version: Int
    let resultID: String
    let operation: StopOperation
    let channel: StopChannelKind
    let identities: [ProcessIdentity]
    let attemptedSignals: [StopSignalAttempt]
    let exclusions: [StopExclusion]
    let state: StopAuditState
    let resultReason: StopResultReason?
    let startedAt: Date
    let completedAt: Date?

    init(
        resultID: String,
        operation: StopOperation,
        channel: StopChannelKind,
        identities: [ProcessIdentity],
        attemptedSignals: [StopSignalAttempt],
        exclusions: [StopExclusion],
        state: StopAuditState,
        resultReason: StopResultReason? = nil,
        startedAt: Date,
        completedAt: Date?
    ) {
        version = Self.version
        self.resultID = resultID
        self.operation = operation
        self.channel = channel
        self.identities = Array(identities.prefix(StopResult.maximumRecordedEntries))
        self.attemptedSignals = Array(attemptedSignals.prefix(StopResult.maximumRecordedEntries))
        self.exclusions = Array(exclusions.prefix(StopResult.maximumRecordedEntries))
        self.state = state
        self.resultReason = resultReason
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

protocol StopAuditPersisting: Sendable {
    func insertStopAuditIntent(_ record: StopAuditRecord) async throws
    func finalizeStopAudit(_ record: StopAuditRecord) async throws
}

enum StopAuditPersistenceError: Error, Equatable, LocalizedError, Sendable {
    case invalidRecord
    case notDurable

    var errorDescription: String? {
        switch self {
        case .invalidRecord:
            "The stop audit record is invalid."
        case .notDurable:
            "Durable stop audit storage is unavailable."
        }
    }
}
