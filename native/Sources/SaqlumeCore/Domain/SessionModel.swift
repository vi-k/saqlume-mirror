import Foundation

/// The last model each conversation's hooks named, for the rows of the
/// snapshot (`AgentSession.model`, reported). Task 329.
///
/// Claude Code 2.1.345 and later names its model to its tool, permission and
/// `Stop` hooks, codex to nearly all of its; `/model` inside a session
/// changes what it asks without touching its command line or the vendor's
/// setting, so its hooks are the one witness of the change.
///
/// Kept by conversation and not on the tracker's binding: a model is said
/// by events the tracker may not take for any row — of a compaction ending
/// after the helper restarted, of a window whose thread it does not know
/// yet — and a thread's model goes with the thread from row to row. Kept in
/// memory alone: the 2026-09-12 record writes no model down, and after a
/// restart the next hook says it again. See
/// `docs/records/2026-12-14-model-from-hooks-design.md`.
struct SessionModelBook: Equatable, Sendable {
    /// The most conversations kept; past it the one heard from longest ago
    /// goes. Far more than a machine runs at once.
    static let capacity = 256

    /// How much earlier than the word kept a late one can be said, as the
    /// context's (`SessionContextBook.lateness`): a word older than this is
    /// not late but the clock moved back, and is the newer one.
    static let lateness: TimeInterval = SessionContextBook.lateness

    private struct Key: Hashable, Sendable {
        let vendor: AgentVendor
        let sessionID: String

        init(vendor: AgentVendor, sessionID: String) {
            self.vendor = vendor
            // Ids are compared without case, as the rows' are.
            self.sessionID = sessionID.lowercased()
        }
    }

    /// A model as a conversation's hook named it, and when.
    struct Word: Equatable, Sendable {
        let model: String
        let saidAt: Date
    }

    private var entries: [Key: Word] = [:]

    /// How many conversations are kept.
    var count: Int { entries.count }

    /// Takes the model a conversation's hook named at `moment`, and says
    /// whether that changed the model kept for it. A word said before the
    /// one kept, within `lateness`, changes nothing: the bridge sends its
    /// events on connections of their own, and a late one is not the newer.
    @discardableResult
    mutating func apply(_ model: String, vendor: AgentVendor, sessionID: String, at moment: Date) -> Bool {
        let key = Key(vendor: vendor, sessionID: sessionID)
        if let kept = entries[key], kept.saidAt > moment,
           kept.saidAt.timeIntervalSince(moment) <= Self.lateness {
            return false
        }
        let changed = entries[key]?.model != model
        entries[key] = Word(model: model, saidAt: moment)
        if entries.count > Self.capacity,
           let gone = entries.min(by: { $0.value.saidAt < $1.value.saidAt })?.key {
            entries[gone] = nil
            if gone == key { return false }
        }
        return changed
    }

    /// The model a conversation last named, if it named it no earlier than
    /// `notBefore`: a word said before the row's process took the
    /// conversation is a past run's — `claude --resume` after a `/model`, a
    /// job a spare process woke — and not this run's.
    func model(vendor: AgentVendor, sessionID: String, notBefore: Date) -> String? {
        guard let word = entries[Key(vendor: vendor, sessionID: sessionID)], word.saidAt >= notBefore else {
            return nil
        }
        return word.model
    }
}
