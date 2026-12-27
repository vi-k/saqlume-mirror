import Foundation

/// The owner's sessions on Linux by where they came from (task 111, design
/// §5): a session whose process the window started, in one of its terminals,
/// is his without a mark.
///
/// On Linux the helper shows the window only his own rows (`outward()`), and
/// the window marks a codex it started only once it sees the row: it would
/// never see it. So the helper finds them itself, each cycle anew: a live
/// session under the window's process needs no key. The climb goes the way
/// `SessionTracker.above` goes, not by the bare parent: codex's shared server
/// hangs under the window that started it and works for every window's
/// conversations, and the bare climb would take another window's for this
/// one's.
///
/// What outlives the process is the conversation of a codex the window
/// started: its row stays when the terminal closes. Its thread is kept in a
/// list of its own, beside the one the window writes (`Settings.ownSessions`)
/// and with the same upkeep and limit, so that a run of launches in a
/// terminal of the window (`codex exec` in a loop) never pushes out the job
/// of a live console the window marked once (finding 3 of the third review
/// of the design).
enum OwnSessionOrigin {
    /// The rows among [roots] whose process the window's started: a process
    /// of [window]'s program is met climbing from the row's root, within
    /// `SessionTracker.ancestorWalkLimit` steps. None without a window.
    static func fromWindow(
        roots: [(id: String, root: ProcessIdentity)],
        processes: [ProcessSnapshot],
        shape: ProcessTreeShape,
        window: String?
    ) -> Set<String> {
        guard let window else { return [] }
        let windows = Set(processes.filter { $0.resolvedExecutablePath == window }.map(\.identity))
        guard !windows.isEmpty else { return [] }
        let byPID = Dictionary(processes.map { ($0.identity.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var found: Set<String> = []
        for (id, root) in roots {
            guard var current = byPID[root.pid], current.identity == root else { continue }
            for _ in 0..<SessionTracker.ancestorWalkLimit {
                guard let up = SessionTracker.above(current, among: byPID, shape: shape) else { break }
                if windows.contains(up.identity) {
                    found.insert(id)
                    break
                }
                current = up
            }
        }
        return found
    }

    /// The list of the threads found so, kept against a cycle: the threads of
    /// [started] (the rows found this cycle) joined, the rest kept as
    /// `OwnSessionUpkeep` keeps the owner's list. Nothing when it would be
    /// the same.
    static func upkeep(
        _ entries: [OwnSessionEntry],
        started: [AgentSession],
        seen: [AgentSession],
        now: Date,
        forgetAfter: TimeInterval = OwnSessionUpkeep.forgetAfter
    ) -> [OwnSessionEntry]? {
        var next = entries
        var listed = Set(entries.map(\.key))
        for row in started {
            guard let thread = row.threadId, OwnSessionKey.isThread(thread) else { continue }
            let key = OwnSessionKey.thread(thread).raw
            guard listed.insert(key).inserted else { continue }
            next.append(OwnSessionEntry(key: key, seenAt: now))
        }
        if let kept = OwnSessionUpkeep.upkeep(next, seen: seen, now: now, forgetAfter: forgetAfter) { return kept }
        return next == entries ? nil : OwnSessionUpkeep.capped(next)
    }
}

/// Where the threads found by origin are kept: a file of their own beside
/// `settings.json`, not a field of it. Both lists at their limit would take
/// the settings file past `maximumSettingsBytes`, and every write of it would
/// then be refused.
enum OwnSessionOriginFile {
    static let name = "own-sessions-by-origin.json"

    /// Room for `OwnSessionUpkeep.limit` entries and more: a longer file is
    /// not one the helper wrote.
    static let maximumBytes = 32_768

    /// The list in [url]; empty when there is none or it is not one the
    /// helper wrote — the threads are then found again as their windows run.
    static func read(_ url: URL) -> [OwnSessionEntry] {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= maximumBytes,
              let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([OwnSessionEntry].self, from: data)
        else { return [] }
        return entries.filter { OwnSessionKey(raw: $0.key) != nil }
    }

    static func write(_ entries: [OwnSessionEntry], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(entries).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
