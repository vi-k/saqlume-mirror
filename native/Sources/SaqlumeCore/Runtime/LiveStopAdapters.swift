#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

final class LiveStopSessionRegistry: StopSessionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var sessionsByID: [String: TrackedAgentSession] = [:]
    private var treeShape: ProcessTreeShape = .plain
    private var seen: Set<ProcessIdentity>?
    private var filled = false
    /// The new id each going-on session went to, by its lowered old id;
    /// see `replace`.
    private var goingOn: [String: String] = [:]
    /// The Claude Code conversations asleep in the owner's grey rows as the
    /// cycle found them, lowered; see `settle`.
    private var asleep: Set<String> = []
    /// The Claude Code conversations whose processes the cycle under way
    /// no longer finds, lowered, while it reads which of them sleep; see
    /// `replace`.
    private var settling: Set<String> = []
    /// The sessions a place in a phone's queue stands for though no process
    /// runs them, as `LiveHelperDaemon.liveHolders` writes holders; see
    /// `settleSleepers`.
    private var sleepers: Set<String> = []
    private var unsure: Set<String> = []
    /// The cycle under way has not said yet who of those gone sleeps.
    private var sleepersUnsettled = false

    init() {}

    /// Whether a cycle has filled the registry yet. Before the first one it is
    /// empty because nothing was looked at, not because no session runs.
    var hasCycled: Bool {
        lock.withLock { filled }
    }

    /// The sessions of this cycle, and the shape of the tree the tracker found
    /// them in — the vendors' shared servers it cut off and the jobs it moved
    /// to the windows running their threads. Kept together, so that a caller
    /// looked up between two cycles is looked up against one of them.
    ///
    /// `seen` is every process of the table the cycle judged, and nothing
    /// where the caller does not say: an agent's process outside it has not
    /// been told from a tool yet (`CallerSession.place`).
    ///
    /// `goingOn` is the Claude Code sessions whose rows this cycle carry on
    /// under another id (`ClaudeRowConversations`), and the threads of the
    /// Codex windows that carry on under another thread
    /// (`CodexWindowThreads`), each with the id it goes on under: no session
    /// of the cycle names them any more, yet what they hold has not followed
    /// the row yet. They stay live until the cycle says it has (`handedOn`),
    /// or a lease book settled in between would throw out their places in
    /// the queues and free what they hold in a tracker. Meanwhile the session
    /// already asks under its new id, and what the old one holds is its own
    /// (`goesOn`).
    ///
    /// With [settling], the Claude Code conversations of the sessions before
    /// that this cycle no longer names stay live too, until the cycle has
    /// read Claude Code's jobs and says which of them sleep or went on
    /// (`settle`): the registry hears the new ids at once, before that
    /// reading, and what a conversation unloaded this cycle holds is not
    /// another's meanwhile (task 277).
    func replace(
        with sessions: [TrackedAgentSession],
        shape: ProcessTreeShape = .plain,
        seen: Set<ProcessIdentity>? = nil,
        goingOn: [String: String] = [:],
        settling: Bool = false
    ) {
        lock.withLock {
            let named = Set(sessions.compactMap { $0.vendor == .claude ? $0.agentSessionID?.lowercased() : nil })
            let before = Set(sessionsByID.values.compactMap {
                $0.vendor == .claude ? $0.agentSessionID?.lowercased() : nil
            }).union(settling ? self.settling : [])
            self.settling = settling ? before.subtracting(named) : []
            sleepersUnsettled = settling
            sessionsByID = Dictionary(
                sessions.map { ($0.id, $0) },
                uniquingKeysWith: { current, candidate in
                    Self.startedLater(candidate, than: current) ? candidate : current
                }
            )
            treeShape = shape
            self.seen = seen
            self.goingOn = Dictionary(
                goingOn.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
            filled = true
        }
    }

    /// The cycle read Claude Code's jobs: [asleep] are the conversations
    /// asleep in the owner's grey rows now, and [goingOn] the ones whose
    /// grey rows go on under another id (`replace`). The rest of those
    /// `replace` kept live for the reading are not.
    func settle(goingOn: [String: String] = [:], asleep: Set<String> = []) {
        lock.withLock {
            for (old, new) in goingOn where self.goingOn[old.lowercased()] == nil {
                self.goingOn[old.lowercased()] = new
            }
            self.asleep = Set(asleep.map { $0.lowercased() })
            settling = []
        }
    }

    /// The cycle knows who of Saqlume's sleeps, Claude Code's and Codex's
    /// alike, and of whom it is not known yet (`LeaseSleeperWatch`).
    func settleSleepers(asleep: Set<String>, unsure: Set<String>) {
        lock.withLock {
            sleepers = asleep
            self.unsure = unsure
            sleepersUnsettled = false
        }
    }

    /// Whether [holder], which no process runs, sleeps; until the cycle
    /// under way has settled it, nobody is told gone.
    func rest(of holder: String) -> LeaseFate {
        lock.withLock {
            if sleepersUnsettled || unsure.contains(holder) { return .unsure }
            return sleepers.contains(holder) ? .asleep : .gone
        }
    }

    /// What these sessions held is under their new ids now: they are no
    /// longer live for having gone on.
    func handedOn(_ sessionIDs: Set<String>) {
        lock.withLock {
            for id in sessionIDs { goingOn.removeValue(forKey: id.lowercased()) }
        }
    }

    /// Whether the Claude Code conversation [sessionID] sleeps in a grey row
    /// of the owner's as this cycle found it: told the registry with the
    /// sessions, so that one unloaded this cycle sleeps for the tracker
    /// before the snapshot names its row (task 277).
    func isAsleep(_ sessionID: String) -> Bool {
        lock.withLock { asleep.contains(sessionID.lowercased()) }
    }

    /// Whether a Claude Code session or a Codex window's thread went on under
    /// another id this cycle and what it held has not followed yet; or a
    /// Claude Code session whose process the cycle no longer finds, while it
    /// reads whether the conversation sleeps (`replace`).
    func isGoingOn(_ sessionID: String) -> Bool {
        lock.withLock {
            goingOn[sessionID.lowercased()] != nil || settling.contains(sessionID.lowercased())
        }
    }

    /// The id a Claude Code session or a Codex window's thread going on this
    /// cycle goes on under; nil for any other id.
    func goesOn(_ sessionID: String) -> String? {
        lock.withLock { goingOn[sessionID.lowercased()] }
    }

    private static func startedLater(
        _ candidate: TrackedAgentSession,
        than current: TrackedAgentSession
    ) -> Bool {
        (candidate.rootIdentity.startTime, candidate.rootIdentity.pid)
            > (current.rootIdentity.startTime, current.rootIdentity.pid)
    }

    func session(id: String) -> TrackedAgentSession? {
        lock.withLock { sessionsByID[id] }
    }

    /// Every session of this cycle, for the lookup that answers which of them a
    /// calling process runs in: `CallerSession.find`.
    func sessions() -> [TrackedAgentSession] {
        lock.withLock { Array(sessionsByID.values) }
    }

    fileprivate func rootIdentities() -> Set<ProcessIdentity> {
        lock.withLock { Set(sessionsByID.values.map(\.rootIdentity)) }
    }

    /// The sessions and the shape of one cycle, for `CallerSession.find`.
    /// Whether [process] runs, by the table of the last cycle: before the
    /// first one, every process does — a holder's process is not taken for
    /// gone, and what it holds for anyone's, on a table not read yet.
    func running(_ process: ProcessIdentity) -> Bool {
        lock.withLock { seen?.contains(process) ?? true }
    }

    func sessionsAndShape() -> (sessions: [TrackedAgentSession], shape: ProcessTreeShape) {
        lock.withLock { (Array(sessionsByID.values), treeShape) }
    }

    /// `sessionsAndShape` with the processes the same cycle judged, for
    /// `CallerSession.place`.
    func sessionsShapeAndSeen() -> (
        sessions: [TrackedAgentSession], shape: ProcessTreeShape, seen: Set<ProcessIdentity>?
    ) {
        lock.withLock { (Array(sessionsByID.values), treeShape, seen) }
    }

    fileprivate func sharedServerIdentities() -> Set<ProcessIdentity> {
        lock.withLock { treeShape.detached }
    }
}

struct StopProcessGroupResult: Equatable, Sendable {
    let groupID: Int32
    let errorCode: Int32

    init(groupID: Int32, errorCode: Int32) {
        self.groupID = groupID
        self.errorCode = errorCode
    }
}

final class LiveStopProcessProvider: StopControlProcessProviding, @unchecked Sendable {
    private let provider: any ProcessProviding
    private let sessions: LiveStopSessionRegistry
    private let helperPID: Int32
    private let processGroup: @Sendable (Int32) -> StopProcessGroupResult
    private let identityOfPID: @Sendable (Int32) throws -> ProcessIdentity?
    private let userManagersAdopt: Bool
    private let adopterLookup: ProcessAdopters.Lookup

    init(
        provider: any ProcessProviding,
        sessions: LiveStopSessionRegistry,
        helperPID: Int32 = getpid(),
        processGroup: @escaping @Sendable (Int32) -> StopProcessGroupResult = { pid in
            errno = 0
            let groupID = getpgid(pid)
            return StopProcessGroupResult(groupID: groupID, errorCode: errno)
        },
        identityOfPID: @escaping @Sendable (Int32) throws -> ProcessIdentity? = { pid in
            try SystemServices.libprocSystem().processMetadata(pid: pid)?.identity
        },
        userManagersAdopt: Bool = ProcessAdopters.userManagersAdopt,
        adopterLookup: @escaping ProcessAdopters.Lookup = ProcessAdopters.systemLookup
    ) {
        self.userManagersAdopt = userManagersAdopt
        self.adopterLookup = adopterLookup
        self.provider = provider
        self.sessions = sessions
        self.helperPID = helperPID
        self.processGroup = processGroup
        self.identityOfPID = identityOfPID
    }

    /// A call per process: a pid that answers with another start time is a
    /// different process on the same number.
    func liveIdentities(among identities: [ProcessIdentity]) throws -> Set<ProcessIdentity> {
        Set(try identities.filter { try identityOfPID($0.pid) == $0 })
    }

    func stopSnapshot() throws -> StopControlSnapshot {
        let snapshots = try provider.snapshot()
        let roots = sessions.rootIdentities()
        let servers = sessions.sharedServerIdentities()
        let adopters = ProcessAdopters(
            processes: snapshots, userManagers: userManagersAdopt, lookup: adopterLookup
        )
        // A process reaped between the scan and this lookup is simply gone, and the
        // scan itself already tolerates that. Any other failure still fails closed.
        let processes = try snapshots.compactMap { snapshot -> StopControlProcess? in
            let group = processGroup(snapshot.identity.pid)
            guard group.groupID > 0 else {
                if group.errorCode == ESRCH { return nil }
                throw LiveHelperDaemonError.stageUnavailable
            }
            return StopControlProcess(
                process: snapshot,
                processGroupID: group.groupID,
                role: role(for: snapshot, sessionRoots: roots, sharedServers: servers, adopters: adopters)
            )
        }
        let protected = Set(processes.compactMap { process in
            process.role.isProtected ? process.process.identity : nil
        })
        return StopControlSnapshot(
            processes: processes,
            protectedIdentities: protected,
            callerProcessGroupID: getpgrp(),
            adopters: adopters.pids
        )
    }

    private func role(
        for snapshot: ProcessSnapshot,
        sessionRoots: Set<ProcessIdentity>,
        sharedServers: Set<ProcessIdentity>,
        adopters: ProcessAdopters
    ) -> StopProcessRole {
        if snapshot.identity.pid == helperPID { return .saqlumeHelper }
        // Launchd, or on Linux the user's `systemd` too: what adopts an
        // orphan is never stopped, and a child it took in is still ours to
        // stop (task 428).
        if adopters.contains(snapshot.identity.pid) { return .launchd }
        if sessionRoots.contains(snapshot.identity) { return .agentSession }
        if sharedServers.contains(snapshot.identity) { return .vendorServer }
        switch snapshot.basename.lowercased() {
        case "saqlume", "saqlume.app": return .saqlumeUI
        case "saqlume-hook": return .saqlumeHook
        case "terminal", "iterm2", "wezterm", "alacritty", "kitty", "ghostty", "warp":
            return .externalTerminal
        default: return .ordinary
        }
    }
}
