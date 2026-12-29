import Foundation

/// Which agent session a process belongs to, remembered rather than derived.
///
/// A tree says who a process descends from only while the whole tree is there. The
/// process worth reporting is the one still burning after its session ended, and by
/// then the tree that would have answered is gone — so the answer has to have been
/// written down while it could still be read.
///
/// Kept in the database as well (`019_process_membership.sql`): the helper reads the
/// claims back when it starts, so an orphan that outlived a restart is still someone's.
/// The copy on disk is brought up to this one by `changes(since:)`.
struct DescendantMembership: Equatable, Sendable {
    private var sessionsByProcess: [ProcessIdentity: String] = [:]

    /// What each claiming session goes by, so that a claim can be shown and not
    /// only matched. The identifier is the panel's key; the label is the word the
    /// owner reads, and the session that could translate one into the other is
    /// exactly the one that is gone when an orphan is worth looking at.
    private var labelsBySession: [String: String] = [:]

    /// The claiming sessions that were not started from saqlume: what one of
    /// them leaves running is outside saqlume in the load block (task 606).
    /// One never heard of is the owner's own.
    private var foreignSessions: Set<String> = []

    /// The session each process group was claimed for, while anything is still
    /// running in it.
    ///
    /// A claim is made by seeing a process under its session, once a cycle, and
    /// some processes are never seen there. A tester killed in the middle of
    /// `Process.start` leaves the child it had just forked waiting for a word
    /// from it, adopted the moment it is born (by launchd, or on Linux the
    /// user's `systemd`: `ProcessAdopters`); a test run cut by a
    /// closed pipe leaves its tester a second after starting it. Both stay in the
    /// group of the command that ran them, and that command was seen
    /// (`claimStrays`). Not kept on disk: a group is worth knowing only for the
    /// cycles its stray takes to be claimed, and the claim itself is kept.
    private var sessionsByGroup: [ProcessGroup: String] = [:]

    private struct ProcessGroup: Hashable {
        let id: Int32
        let uid: uid_t
    }

    init() {}

    /// The claims as they were written down, with nothing to merge them into.
    init(claims: [MembershipClaim]) {
        restore(claims)
    }

    /// The first session to claim a process keeps it.
    ///
    /// After a session ends, whatever adopted its children can show up as their
    /// parent in the next tree. Letting that overwrite the claim would move the
    /// orphan onto a session that is still working, and there its load reads as work.
    /// The label is written every cycle rather than only with the first claim: a
    /// session renamed by its owner has to answer with the name he typed, and the
    /// claim itself does not move when it does.
    mutating func remember(sessionID: String, label: String, descendants: [ProcessIdentity]) {
        labelsBySession[sessionID] = label
        for identity in descendants where sessionsByProcess[identity] == nil {
            sessionsByProcess[identity] = sessionID
        }
    }

    /// Claims, for the session its process group was claimed for, a process
    /// adopted (`ProcessAdopters`: launchd, or on Linux the user's `systemd`)
    /// before any cycle saw it under its parent. [adopters] are read from
    /// [processes] when not given.
    ///
    /// The group is learned from the claims of this cycle's processes and
    /// forgotten on the first cycle nothing runs in it; a process group cannot
    /// be joined from outside the terminal session that made it, so whatever is
    /// in it came out of that command. A root of a session is no stray, wherever
    /// it hangs, and neither is a vendor's shared server ([servers]).
    mutating func claimStrays(
        among processes: [ProcessSnapshot], roots: Set<ProcessIdentity>, adopters: ProcessAdopters? = nil,
        servers: Set<ProcessIdentity> = []
    ) {
        let adopters = adopters ?? ProcessAdopters(processes: processes)
        func group(of process: ProcessSnapshot) -> ProcessGroup? {
            process.processGroupID.map { ProcessGroup(id: $0, uid: process.identity.uid) }
        }
        let running = Set(processes.compactMap(group))
        sessionsByGroup = sessionsByGroup.filter { running.contains($0.key) }
        for process in processes {
            guard let group = group(of: process), sessionsByGroup[group] == nil,
                  let session = sessionsByProcess[process.identity] else { continue }
            sessionsByGroup[group] = session
        }
        for process in processes
        where adopters.adopted(process)
            && sessionsByProcess[process.identity] == nil
            && !roots.contains(process.identity)
            && !servers.contains(process.identity) {
            guard let group = group(of: process), let session = sessionsByGroup[group] else {
                continue
            }
            sessionsByProcess[process.identity] = session
        }
    }

    /// Lets go of a vendor's shared servers (`ProcessTreeShape.detached`): one
    /// works for the sessions of every window, so it is none's, whichever
    /// started it (task 535).
    ///
    /// It can have been claimed all the same: under a window for the cycles it
    /// was not known for a server, or by a helper before this rule, whose claim
    /// came back from the disk. The group a server leads goes with its claim,
    /// or `claimStrays` would claim it back by that group.
    mutating func release(_ servers: Set<ProcessIdentity>) {
        for server in servers {
            sessionsByProcess[server] = nil
            sessionsByGroup[ProcessGroup(id: server.pid, uid: server.uid)] = nil
        }
    }

    /// Drops every claim whose process is no longer running.
    ///
    /// This is the only thing that bounds the map: the helper runs for weeks, and a
    /// claim per process that ever existed would grow the whole time.
    mutating func forgetProcessesThatAreGone(alive: Set<ProcessIdentity>) {
        sessionsByProcess = sessionsByProcess.filter { alive.contains($0.key) }
        // A label outlives the session that wrote it, which is the point of it,
        // but not the last process still pointing at that session: otherwise the
        // labels are the map that grows for as long as the helper runs.
        let claimed = Set(sessionsByProcess.values)
        labelsBySession = labelsBySession.filter { claimed.contains($0.key) }
        foreignSessions.formIntersection(claimed)
    }

    func sessionID(of identity: ProcessIdentity) -> String? {
        sessionsByProcess[identity]
    }

    func label(of sessionID: String) -> String? {
        labelsBySession[sessionID]
    }

    /// Whether the session was started from saqlume, as last seen.
    func isOwn(_ sessionID: String) -> Bool {
        !foreignSessions.contains(sessionID)
    }

    /// Takes down which of the live sessions are the owner's own: the mark is
    /// the row's, and the row is gone when an orphan of it is looked at.
    mutating func mark(_ sessionID: String, own: Bool) {
        if own { foreignSessions.remove(sessionID) } else { foreignSessions.insert(sessionID) }
    }

    var count: Int { sessionsByProcess.count }

    /// Every claim, in a stable order, as the database keeps them.
    var claims: [MembershipClaim] {
        sessionsByProcess
            .map { claim($0.key, of: $0.value) }
            .sorted { Self.order($0.identity, $1.identity) }
    }

    private func claim(_ identity: ProcessIdentity, of sessionID: String) -> MembershipClaim {
        MembershipClaim(
            identity: identity, sessionID: sessionID, label: labelsBySession[sessionID], own: isOwn(sessionID))
    }

    /// Claims read back from the database, merged under whatever this run has
    /// already claimed.
    ///
    /// A claim on disk was made before the restart, so it is the first claim, and
    /// the first claim keeps the process (see `remember`): it wins over one this
    /// run may have made in the meantime. A label this run already heard is newer
    /// than the one on disk and stays.
    mutating func restore(_ restored: [MembershipClaim]) {
        for claim in restored {
            sessionsByProcess[claim.identity] = claim.sessionID
            if labelsBySession[claim.sessionID] == nil, let label = claim.label {
                labelsBySession[claim.sessionID] = label
            }
            if !claim.own { foreignSessions.insert(claim.sessionID) }
        }
    }

    /// What to write so that a copy on disk matching `disk` matches this one.
    ///
    /// A claim is written whole, with its session's label; a label that changed
    /// under claims already on disk is one update per session rather than a
    /// rewrite of every process that session claimed.
    func changes(since disk: DescendantMembership) -> MembershipChanges {
        var changes = MembershipChanges()
        changes.claimed = sessionsByProcess
            .filter { disk.sessionsByProcess[$0.key] != $0.value }
            .map { claim($0.key, of: $0.value) }
            .sorted { Self.order($0.identity, $1.identity) }
        changes.released = disk.sessionsByProcess.keys
            .filter { sessionsByProcess[$0] == nil }
            .sorted(by: Self.order)
        let onDisk = Set(disk.sessionsByProcess.values)
        for (sessionID, label) in labelsBySession
        where onDisk.contains(sessionID) && disk.labelsBySession[sessionID] != label {
            changes.relabeled[sessionID] = label
        }
        let claiming = onDisk.intersection(sessionsByProcess.values)
        for sessionID in claiming where disk.isOwn(sessionID) != isOwn(sessionID) {
            changes.owned[sessionID] = isOwn(sessionID)
        }
        return changes
    }

    private static func order(_ lhs: ProcessIdentity, _ rhs: ProcessIdentity) -> Bool {
        (lhs.pid, lhs.startTime, lhs.uid) < (rhs.pid, rhs.startTime, rhs.uid)
    }
}

/// One process and the session that claimed it, as a row of
/// `process_membership`.
struct MembershipClaim: Equatable, Sendable {
    let identity: ProcessIdentity
    let sessionID: String
    /// What the session went by when the claim was last written; absent when it
    /// was never heard.
    let label: String?
    /// Whether the session was started from saqlume.
    var own = true
}

/// The writes that bring the copy on disk up to the one in memory.
struct MembershipChanges: Equatable, Sendable {
    /// Written whole, replacing any row of the same process.
    var claimed: [MembershipClaim] = []
    /// Processes that are gone: their rows go with them.
    var released: [ProcessIdentity] = []
    /// A session renamed under claims already on disk, by its identifier.
    var relabeled: [String: String] = [:]
    /// A session whose mark of the owner's own changed, by its identifier.
    var owned: [String: Bool] = [:]

    var isEmpty: Bool { claimed.isEmpty && released.isEmpty && relabeled.isEmpty && owned.isEmpty }
}
