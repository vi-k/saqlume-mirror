import Foundation

/// The owner's sessions: his press on a row, the window's mark on a job it
/// launched, and the list as it keeps itself cycle by cycle. See
/// `docs/records/2026-10-19-own-sessions-design.md`.
extension LiveHelperDaemon {
    /// Makes a session the owner's, or foreign again.
    ///
    /// Written here rather than sent whole by a window, as the silenced
    /// sessions are. Refused to every caller but the window, as
    /// `refuseOwnerOnlyChange` refuses: an agent must not make itself, or
    /// another, one Saqlume lends to. A guard against a careless agent, not a
    /// determined one — a process of the owner's can rewrite the settings
    /// file.
    func setSessionOwn(
        _ key: OwnSessionKey,
        own: Bool,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else {
            throw LiveHelperDaemonError.ownerOnlySetting
        }
        let row: AgentSession? = if case let .session(id) = key {
            shared.snapshot()?.agents.first { $0.id == id }
        } else {
            nil
        }
        // An unloaded conversation's row is known by its job or its thread:
        // so is the process that brings it back.
        let unloadedJob: OwnSessionKey? = if case let .session(id) = key, row == nil {
            shared.snapshot()?.unloadedSessions.first { $0.id == id }?.ownKey
        } else {
            nil
        }
        var settings = shared.settings()
        if own {
            let stored = row.map(OwnSessionRule.key(of:)) ?? unloadedJob ?? key
            if !settings.ownSessions.contains(where: { $0.key == stored.raw }) {
                settings.ownSessions = OwnSessionUpkeep.capped(
                    settings.ownSessions + [OwnSessionEntry(key: stored.raw, seenAt: dependencies.clock())]
                )
            }
        } else {
            let leaving = Set(
                [key] + (row.map(OwnSessionRule.keys(of:)) ?? []) + (unloadedJob.map { [$0] } ?? [])
            )
            settings.ownSessions.removeAll { entry in
                OwnSessionKey(raw: entry.key).map(leaving.contains) ?? false
            }
        }
        if settings != shared.settings() {
            try persist(settings: settings)
            shared.set(settings: settings)
        }
        await republishOwnership()
        return HelperRouteResponse(type: "session_own_set", payload: [:])
    }

    /// The same cycle again with each row's `own` said against the list as it
    /// is now, so the panel moves when the owner presses and not on the next
    /// tick.
    func republishOwnership() async {
        guard let current = shared.snapshot() else { return }
        let keys = ownSessionKeys()
        let marked = Dictionary(
            OwnSessionRule.marking(current.agents, keys: keys, ownIDs: ownFromWindow)
                .map { ($0.id, $0.own ?? false) },
            uniquingKeysWith: { first, _ in first }
        )
        await republishAgents(
            { $0.with(own: marked[$0.id] ?? false) },
            unloaded: { $0.with(own: $0.ownKey.map(keys.contains) ?? false) }
        )
    }

    /// The rows of a cycle with `own` said, after the list has kept itself
    /// against them: touched, a handed-over job's key added, the long gone
    /// dropped. A failed write keeps the list in memory and tries again next
    /// cycle.
    func ownershipMarked(
        _ rows: [AgentSession], at moment: Date, fromWindow: Set<String> = []
    ) -> [AgentSession] {
        keepOwnByOrigin(rows, fromWindow: fromWindow, at: moment)
        var settings = shared.settings()
        if let next = OwnSessionUpkeep.upkeep(
            settings.ownSessions, seen: rows, now: moment, forgetAfter: tuned.seconds(.ownKept, per: SettingValues.day)
        ) {
            settings.ownSessions = next
            do {
                try persist(settings: settings)
            } catch {
                logFailure(component: "own_sessions", operation: "upkeep", error: error)
            }
            shared.set(settings: settings)
        }
        return OwnSessionRule.marking(rows, keys: ownSessionKeys(), ownIDs: fromWindow)
    }

    /// The keys a session is his by: the owner's list, and on Linux the
    /// threads the window started (`OwnSessionOrigin`).
    func ownSessionKeys() -> Set<OwnSessionKey> {
        OwnSessionRule.keys(in: shared.settings().ownSessions)
            .union(OwnSessionRule.keys(in: ownByOrigin ?? []))
    }

    /// Reads the threads kept by origin, once a run of the helper: before
    /// the first cycle asks whose the sleeping sessions are. On macOS there
    /// is no such file.
    func readOwnByOrigin() {
        guard ownByOrigin == nil else { return }
        ownByOrigin = OwnSessionOriginFile.read(ownByOriginURL)
    }

    private var ownByOriginURL: URL { places.data.appendingPathComponent(OwnSessionOriginFile.name) }

    /// Linux alone: the rows of this cycle whose process the window started
    /// are his, and their threads are kept for when the process is gone.
    /// A failed write keeps the list in memory and tries again next change.
    private func keepOwnByOrigin(_ rows: [AgentSession], fromWindow: Set<String>, at moment: Date) {
        guard Self.isLinux else { return }
        ownFromWindow = fromWindow
        readOwnByOrigin()
        let entries = ownByOrigin ?? []
        // A child of his is his by its parent already, and keyed it would
        // push out the threads the window itself started.
        let started = rows.filter { fromWindow.contains($0.id) && $0.parentSessionId == nil }
        guard let next = OwnSessionOrigin.upkeep(
            entries, started: started, seen: rows, now: moment,
            forgetAfter: tuned.seconds(.ownKept, per: SettingValues.day)
        ) else { return }
        ownByOrigin = next
        do {
            try OwnSessionOriginFile.write(next, to: ownByOriginURL)
        } catch {
            logFailure(component: "own_sessions", operation: "origin_upkeep", error: error)
        }
    }
}
