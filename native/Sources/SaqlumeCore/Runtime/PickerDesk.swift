import Darwin
import Foundation

/// The pickers Claude Code sessions wait on while the picker guard holds
/// them (`PickerGuard`, route `ask_picker`): one a session, answered once.
///
/// The window answers one (`answer_picker`) and the guard prints the answers
/// for Claude Code. Otherwise it is let go unanswered, and the picker in the
/// terminal decides as it always did: when the terminal answered (the
/// picker's `PostToolUse`), the turn ended, the session asked again, or the
/// bridge that asked went away. Claude Code takes the hook away when the
/// owner presses Esc in the picker and says nothing of it, and the socket
/// server does not cancel a route whose peer only closed its end: so the
/// desk watches the bridge's process and lets go when it exits. See
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
///
/// Under a lock, not on the helper's actor: the guard's route waits here for
/// hours, and the window's answer and the hook's events reach it from
/// anywhere.
final class PickerDesk: @unchecked Sendable {
    /// Whose picker: a session of a vendor.
    struct Key: Hashable, Sendable {
        let vendor: AgentVendor
        let sessionID: String
    }

    private struct Waiting {
        let picker: PendingPicker
        let continuation: CheckedContinuation<[String]?, Never>
        var watch: DispatchSourceProcess?
    }

    private let lock = NSLock()
    private var waiting: [Key: Waiting] = [:]
    private var changed: (@Sendable (Key) -> Void)?

    /// When each session's picker was last let go by its events, for a guard
    /// that asks again over a helper's restart (`UnixSocketPickerGuardLine`):
    /// a picker the terminal answered while no helper was there is not
    /// shown again. Kept as long as a guard may wait.
    private var letGo: [Key: Date] = [:]

    /// How long a let-go is remembered: the picker guard's patience.
    static let remembered: TimeInterval = TimeInterval(ClaudeHookAdapter.pickerGuardTimeout)

    init() {}

    /// Called after a picker is asked or let go, off the lock, for the row
    /// to show it at once.
    func onChange(_ action: @escaping @Sendable (Key) -> Void) {
        lock.withLock { changed = action }
    }

    /// Waits for the answers to [questions], one each in their order; nil
    /// when the picker is let go unanswered or the waiting task is
    /// cancelled. A picker the session asked before is let go first.
    /// [askedBy] is the bridge's process: when it exits, the picker is let
    /// go. [moment] is when the guard first asked: a picker its session's
    /// events let go at or after it is let go at once, asked again over a
    /// helper's restart after the terminal answered it. So is one older
    /// than the picker waiting: its question came late, and the session
    /// has asked the next since (`tool/picker_model`, world order).
    func ask(
        _ key: Key,
        questions: [PickerQuestion],
        askedBy pid: Int32?,
        at moment: Date,
        id: String = UUID().uuidString
    ) async -> [String]? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<[String]?, Never>) in
                let picker = PendingPicker(id: id, sessionID: key.sessionID, since: moment, questions: questions)
                let (gone, before) = lock.withLock { () -> (Bool, Waiting?) in
                    if let letGo = letGo[key], letGo >= moment { return (true, nil) }
                    let before = waiting[key]
                    if let before, before.picker.since > moment { return (true, nil) }
                    waiting[key] = Waiting(picker: picker, continuation: continuation)
                    return (false, before)
                }
                if gone {
                    continuation.resume(returning: nil)
                    return
                }
                if let before {
                    before.watch?.cancel()
                    before.continuation.resume(returning: nil)
                }
                if Task.isCancelled {
                    finish(key, id: id, with: nil)
                    return
                }
                if let pid { watch(pid, for: key, id: id) }
                notify(key)
            }
        } onCancel: {
            finish(key, id: id, with: nil)
        }
    }

    /// The window's answers to the picker [id] of [key]; false when that
    /// picker no longer waits or the answers do not answer it.
    @discardableResult
    func answer(_ key: Key, id: String, answers: [String]) -> Bool {
        let fits = lock.withLock {
            waiting[key].map { $0.picker.id == id && $0.picker.isAnswered(by: answers) } ?? false
        }
        return fits && finish(key, id: id, with: answers)
    }

    /// Lets the picker of [key] go unanswered for its session's event of
    /// [moment]: a picker asked at or before it. One asked after it waits on:
    /// the next picker, when the end of the one before came late. The
    /// moment is kept, and a guard asking again for a picker the event let
    /// go is let go at once (`ask(_:questions:askedBy:at:id:)`).
    func release(_ key: Key, at moment: Date) {
        let id: String? = lock.withLock {
            if letGo[key].map({ $0 < moment }) ?? true { letGo[key] = moment }
            letGo = letGo.filter { moment.timeIntervalSince($0.value) < Self.remembered }
            guard let current = waiting[key], current.picker.since <= moment else { return nil }
            return current.picker.id
        }
        guard let id else { return }
        finish(key, id: id, with: nil)
    }

    /// The picker [key] waits on, if any.
    func picker(_ key: Key) -> PendingPicker? {
        lock.withLock { waiting[key]?.picker }
    }

    /// The picker any of [ids] of [vendor] waits on, the first found: a
    /// row goes by more than one id (`LiveHelperDaemon` finds its summary
    /// the same way).
    func picker(vendor: AgentVendor, ids: [String?]) -> PendingPicker? {
        lock.withLock {
            ids.lazy.compactMap { $0 }.compactMap { self.waiting[Key(vendor: vendor, sessionID: $0)]?.picker }.first
        }
    }

    /// How many pickers wait, for the tests.
    var count: Int { lock.withLock { waiting.count } }

    @discardableResult
    private func finish(_ key: Key, id: String, with answers: [String]?) -> Bool {
        let done: Waiting? = lock.withLock {
            guard let current = waiting[key], current.picker.id == id else { return nil }
            waiting[key] = nil
            return current
        }
        guard let done else { return false }
        done.watch?.cancel()
        done.continuation.resume(returning: answers)
        notify(key)
        return true
    }

    /// Lets the picker go when the bridge's process exits: Esc in the
    /// terminal takes the hook away and says nothing else.
    private func watch(_ pid: Int32, for key: Key, id: String) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler { [weak self] in self?.finish(key, id: id, with: nil) }
        let kept = lock.withLock {
            guard waiting[key]?.picker.id == id else { return false }
            waiting[key]?.watch = source
            return true
        }
        // Resumed either way: a source let go before it was ever resumed is
        // Dispatch's error.
        source.resume()
        guard kept else {
            source.cancel()
            return
        }
        // Gone before the watch began: the kernel tells nothing of a process
        // that was no longer there.
        if kill(pid, 0) != 0, errno == ESRCH { finish(key, id: id, with: nil) }
    }

    private func notify(_ key: Key) {
        lock.withLock { changed }?(key)
    }
}
