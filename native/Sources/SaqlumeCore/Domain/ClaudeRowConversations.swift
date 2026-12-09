import Foundation

/// The last conversation each Claude Code row carried, to tell when the same
/// process goes on under another session.
///
/// `/clear` and `/resume` give a running Claude Code another session id while
/// its row, which is the process's, stays. A phone leased under the old id is
/// still the process's work, so the sampling cycle asks this memory what
/// changed and hands the lease on (`DeviceLeaseDesk.rekey`).
///
/// Only a conversation a row named is remembered: a cycle in which the row
/// names none leaves the last one standing, or the change from it would go
/// unseen. A row absent from the cycles is kept for `keep`, for a tracker
/// that ends a row on the change and starts it again under the same id.
///
/// Codex is not here: a Codex row's session can lag behind its thread, and a
/// Codex holder is named by the caller's thread.
///
/// The memory is kept on disk too (`020_claude_row_conversations.sql`): a
/// helper restarted between the change and its first cycle would otherwise
/// know the new id only, and leave the lease with the old.
struct ClaudeRowConversations: Equatable, Sendable {
    static let keep: TimeInterval = 600

    struct Row: Equatable, Sendable {
        let id: String
        let vendor: AgentVendor
        let conversation: String?
        /// The process the row is, when known.
        var process: ProcessIdentity? = nil
    }

    /// A process went on from conversation [from] to [to]: the desks rename
    /// what [process] holds (`heldBy`, task 179). Of no known process, what
    /// [from] holds.
    struct Move: Equatable, Sendable {
        let from: String
        let to: String
        var process: ProcessIdentity? = nil
    }

    private struct Remembered: Equatable, Sendable {
        var conversation: String
        var seen: Date
    }

    private var rows: [String: Remembered] = [:]

    init() {}

    /// The memory read back at a start: each row as last seen `now`, so that
    /// one whose process is gone is forgotten `keep` later, as in memory.
    init(restoring conversations: [String: String], now: Date) {
        rows = conversations.mapValues { Remembered(conversation: $0, seen: now) }
    }

    /// Row id to the conversation it last named: what the disk keeps. When a
    /// row was last seen is not kept, so a cycle that only sees it again
    /// writes nothing.
    var conversations: [String: String] {
        rows.mapValues(\.conversation)
    }

    /// What to write to bring `disk` up to this memory.
    func changes(since disk: [String: String]) -> ClaudeRowConversationChanges {
        let current = conversations
        return ClaudeRowConversationChanges(
            remembered: current.filter { disk[$0.key] != $0.value },
            forgotten: Set(disk.keys).subtracting(current.keys))
    }

    /// The conversations that went on under another id since the last call,
    /// each with the process of its row, and the memory brought up to `rows`.
    /// Each row's own: another row carrying the same conversation, before or
    /// only now, is another process, and what it holds is not renamed with
    /// this one's (task 179).
    mutating func moves(of rows: [Row], now: Date) -> [Move] {
        let claude = rows.filter { $0.vendor == .claude }
        var moves: [Move] = []
        for row in claude.sorted(by: { $0.id < $1.id }) {
            guard let conversation = row.conversation else {
                self.rows[row.id]?.seen = now
                continue
            }
            if let old = self.rows[row.id]?.conversation, old.lowercased() != conversation.lowercased() {
                moves.append(Move(from: old, to: conversation, process: row.process))
            }
            self.rows[row.id] = Remembered(conversation: conversation, seen: now)
        }
        self.rows = self.rows.filter { now.timeIntervalSince($0.value.seen) <= Self.keep }
        return moves
    }
}

/// The rows written and the rows deleted to bring the disk's copy of
/// `ClaudeRowConversations` up to the memory, in one transaction.
struct ClaudeRowConversationChanges: Equatable, Sendable {
    var remembered: [String: String] = [:]
    var forgotten: Set<String> = []

    var isEmpty: Bool { remembered.isEmpty && forgotten.isEmpty }
}
