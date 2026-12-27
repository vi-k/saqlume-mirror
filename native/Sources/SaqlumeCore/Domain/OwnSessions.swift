import Foundation

/// How a session of the owner's is known in `Settings.ownSessions`.
///
/// The key has to outlive what the session outlives. A background job of
/// Claude Code is known by its job — the eight hexadecimal digits of
/// `~/.claude/jobs/<job>` — which survives `/clear`, compaction and the
/// daemon's `--resume`. A conversation of codex is known by its thread, which
/// outlives the window it was in: codex's shared server keeps it going in
/// the background. Anything else is known by the row the helper gives it.
/// See `docs/records/2026-10-19-own-sessions-design.md`.
enum OwnSessionKey: Hashable, Sendable {
    case job(String)
    case thread(String)
    case session(String)

    var raw: String {
        switch self {
        case let .job(job): "job:\(job)"
        case let .thread(thread): "thread:\(thread)"
        case let .session(id): "session:\(id)"
        }
    }

    init?(raw: String) {
        if raw.hasPrefix("job:") {
            let job = String(raw.dropFirst("job:".count))
            guard Self.isJob(job) else { return nil }
            self = .job(job)
        } else if raw.hasPrefix("thread:") {
            let thread = String(raw.dropFirst("thread:".count))
            guard Self.isThread(thread) else { return nil }
            self = .thread(thread)
        } else if raw.hasPrefix("session:") {
            let id = String(raw.dropFirst("session:".count))
            guard !id.isEmpty else { return nil }
            self = .session(id)
        } else {
            return nil
        }
    }

    /// Eight lowercase hexadecimal digits, as `claude agents` shows a job.
    static func isJob(_ text: String) -> Bool {
        text.count == 8 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    /// A UUID in lowercase, as codex names a thread.
    static func isThread(_ text: String) -> Bool {
        text.count == 36 && UUID(uuidString: text) != nil && text == text.lowercased()
    }
}

/// Whether a session is the owner's: its own key is on his list, or the key of
/// a session above it in the process tree is.
///
/// A child of an own session — `codex exec`, `claude -p` — is its tool, and a
/// session for one errand ends before anybody could press a button for it
/// (the owner's word of 2026-10-19 23:33).
enum OwnSessionRule {
    /// The key the owner's press stores for this session.
    static func key(of session: AgentSession) -> OwnSessionKey {
        session.jobId.map(OwnSessionKey.job) ?? thread(of: session).map(OwnSessionKey.thread)
            ?? .session(session.id)
    }

    /// Every key this session may be on the list under: its row, and its job
    /// or thread when it has one. A conversation handed to a job keeps the
    /// row's key the owner pressed; the job's key then joins it
    /// (`OwnSessionUpkeep`), and so does a thread's.
    static func keys(of session: AgentSession) -> [OwnSessionKey] {
        [.session(session.id)] + (session.jobId.map { [OwnSessionKey.job($0)] } ?? [])
            + (thread(of: session).map { [OwnSessionKey.thread($0)] } ?? [])
    }

    private static func thread(of session: AgentSession) -> String? {
        session.threadId.flatMap { OwnSessionKey.isThread($0) ? $0 : nil }
    }

    /// [ownIDs]: rows that are his without a key, on Linux the ones the
    /// window's process is above (`OwnSessionOrigin`); their children are his
    /// as a keyed session's are.
    static func own(
        id: String, byID: [String: AgentSession], keys: Set<OwnSessionKey>, ownIDs: Set<String> = []
    ) -> Bool {
        var visited: Set<String> = []
        var next: String? = id
        while let current = next, visited.insert(current).inserted, let session = byID[current] {
            if ownIDs.contains(current) || self.keys(of: session).contains(where: keys.contains) { return true }
            next = session.parentSessionId
        }
        return false
    }

    /// The rows with `own` said, against the keys on the list and the rows
    /// that are his without one.
    static func marking(
        _ rows: [AgentSession], keys: Set<OwnSessionKey>, ownIDs: Set<String> = []
    ) -> [AgentSession] {
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.map { $0.with(own: own(id: $0.id, byID: byID, keys: keys, ownIDs: ownIDs)) }
    }

    static func keys(in entries: [OwnSessionEntry]) -> Set<OwnSessionKey> {
        Set(entries.compactMap { OwnSessionKey(raw: $0.key) })
    }
}

/// The list of the owner's sessions as it keeps itself, cycle by cycle.
///
/// A session that is gone for a while — a helper restarted, monitoring off,
/// the Mac asleep — stays his; one not seen for `forgetAfter` has ended. The
/// moment it was seen is written at most once a day, or a 24th of a shorter
/// term, so the cycle does not write the settings file every five seconds.
enum OwnSessionUpkeep {
    static let forgetAfter: TimeInterval = 30 * 86_400
    static let touchAfter: TimeInterval = 86_400

    /// How many keys the list holds: a key is about 49 bytes, and the
    /// settings file is refused past 16 KB (`maximumSettingsBytes`), which a
    /// month of launches would reach. The owner has a dozen sessions at once.
    static let limit = 128

    /// The list to write, and nothing when it would be the same.
    static func upkeep(
        _ entries: [OwnSessionEntry],
        seen: [AgentSession],
        now: Date,
        forgetAfter: TimeInterval = OwnSessionUpkeep.forgetAfter
    ) -> [OwnSessionEntry]? {
        let seenKeys = Set(seen.flatMap(OwnSessionRule.keys(of:)))
        let touchAfter = min(touchAfter, forgetAfter / 24)
        var next: [OwnSessionEntry] = []
        for entry in entries {
            guard let key = OwnSessionKey(raw: entry.key) else { continue }
            if seenKeys.contains(key) {
                next.append(now.timeIntervalSince(entry.seenAt) >= touchAfter
                    ? OwnSessionEntry(key: entry.key, seenAt: now) : entry)
            } else if now.timeIntervalSince(entry.seenAt) < forgetAfter {
                next.append(entry)
            }
        }
        // A conversation of the owner's handed to a background job: the job
        // is what the session is known by from now on.
        let listed = Set(next.compactMap { OwnSessionKey(raw: $0.key) })
        for row in seen {
            guard listed.contains(.session(row.id)), let job = row.jobId,
                  !listed.contains(.job(job)), OwnSessionKey.isJob(job) else { continue }
            next.append(OwnSessionEntry(key: OwnSessionKey.job(job).raw, seenAt: now))
        }
        // So is a window of codex the owner made his: its thread goes on in
        // the background when the window goes.
        for row in seen {
            guard listed.contains(.session(row.id)), let thread = row.threadId,
                  !listed.contains(.thread(thread)), OwnSessionKey.isThread(thread) else { continue }
            next.append(OwnSessionEntry(key: OwnSessionKey.thread(thread).raw, seenAt: now))
        }
        let capped = capped(next)
        return capped == entries ? nil : capped
    }

    /// The list within [limit]: the keys seen last stay, in their order.
    static func capped(_ entries: [OwnSessionEntry]) -> [OwnSessionEntry] {
        guard entries.count > limit else { return entries }
        let kept = Set(
            entries.indices.sorted { entries[$0].seenAt > entries[$1].seenAt }.prefix(limit)
        )
        return entries.indices.filter(kept.contains).map { entries[$0] }
    }
}
