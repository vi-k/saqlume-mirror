#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// A question a guard of the bridge holds for the owner on a desk
/// (`QuestionDesk`): its own id, which the window's answer names, and when
/// the guard first asked it.
protocol DeskQuestion: Equatable, Sendable {
    /// What the window answers it with.
    associatedtype Answer: Sendable

    var id: String { get }
    var since: Date { get }

    /// Whether [answer] answers this question.
    func isAnswered(by answer: Answer) -> Bool
}

/// The questions Claude Code sessions wait on while a guard of the bridge
/// holds them: one a session, answered once. The picker's (`PickerGuard`,
/// `PickerDesk`) and the question of permission's (`PermissionGuard`,
/// `PermissionDesk`) are two desks of this one shape: what lets each go
/// differs, how it waits does not.
///
/// The window answers one and the guard prints the answer for Claude Code.
/// Otherwise it is let go unanswered, and the terminal decides as it always
/// did: when the terminal answered, the turn ended, the session asked again,
/// or the bridge that asked went away. Claude Code takes the hook away when
/// the owner presses Esc and says nothing of it, and the socket server does
/// not cancel a route whose peer only closed its end: so the desk watches the
/// bridge's process and lets go when it exits. See
/// `docs/records/2026-12-02-picker-in-conversation-design.md`.
///
/// Under a lock, not on the helper's actor: the guard's route waits here for
/// hours, and the window's answer and the hook's events reach it from
/// anywhere.
final class QuestionDesk<Question: DeskQuestion>: @unchecked Sendable {
    typealias Answer = Question.Answer

    /// Whose question: a session of a vendor.
    struct Key: Hashable, Sendable {
        let vendor: AgentVendor
        let sessionID: String
    }

    private struct Waiting {
        let question: Question
        let continuation: CheckedContinuation<Answer?, Never>
        var watch: DispatchSourceProcess?
    }

    private let lock = NSLock()
    private var waiting: [Key: Waiting] = [:]
    private var changed: (@Sendable (Key) -> Void)?
    private var bridgeGone: (@Sendable (Key, Question) -> Void)?

    /// When each session's question was last let go by its events, for a
    /// guard that asks again over a helper's restart
    /// (`UnixSocketPickerGuardLine`): a question the terminal answered while
    /// no helper was there is not shown again. Kept as long as a guard may
    /// wait.
    private var letGo: [Key: Date] = [:]

    /// How long a let-go is remembered: a guard's patience.
    static var remembered: TimeInterval { TimeInterval(ClaudeHookAdapter.questionGuardTimeout) }

    init() {}

    /// Called after a question is asked or let go, off the lock, for the row
    /// to show it at once.
    func onChange(_ action: @escaping @Sendable (Key) -> Void) {
        lock.withLock { changed = action }
    }

    /// Called, off the lock, when a question is let go because the bridge
    /// that asked it went away with it unanswered and its session's events
    /// had not let it go: No or Esc in the terminal, which Claude Code says
    /// nothing else of (the probe of 2026-12-09).
    func onBridgeGone(_ action: @escaping @Sendable (Key, Question) -> Void) {
        lock.withLock { bridgeGone = action }
    }

    /// Waits for the answer to [question]; nil when it is let go unanswered
    /// or the waiting task is cancelled. A question the session asked before
    /// is let go first. [askedBy] is the bridge's process: when it exits, the
    /// question is let go. The question's `since` is when the guard first
    /// asked: a question its session's events let go at or after it is let
    /// go at once, asked again over a helper's restart after the terminal
    /// answered it. So is one older than the question waiting: it came late,
    /// and the session has asked the next since (`tool/picker_model`, world
    /// order).
    func ask(_ key: Key, _ question: Question, askedBy pid: Int32?) async -> Answer? {
        let id = question.id
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Answer?, Never>) in
                let moment = question.since
                let (gone, before) = lock.withLock { () -> (Bool, Waiting?) in
                    if let letGo = letGo[key], letGo >= moment { return (true, nil) }
                    let before = waiting[key]
                    if let before, before.question.since > moment { return (true, nil) }
                    waiting[key] = Waiting(question: question, continuation: continuation)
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
                if let pid { watch(pid, for: key, question: question) }
                notify(key)
            }
        } onCancel: {
            finish(key, id: id, with: nil)
        }
    }

    /// The window's [answer] to the question [id] of [key]; false when that
    /// question no longer waits or [answer] does not answer it. The question
    /// leaves the desk with it.
    @discardableResult
    func answer(_ key: Key, id: String, with answer: Answer) -> Bool {
        let fits = lock.withLock {
            waiting[key].map { $0.question.id == id && $0.question.isAnswered(by: answer) } ?? false
        }
        return fits && finish(key, id: id, with: answer)
    }

    /// Lets the question of [key] go unanswered for its session's event of
    /// [moment]: a question asked at or before it. One asked after it waits
    /// on: the next question, when the end of the one before came late. The
    /// moment is kept, and a guard asking again for a question the event let
    /// go is let go at once (`ask(_:_:askedBy:)`).
    func release(_ key: Key, at moment: Date) {
        let id: String? = lock.withLock {
            if letGo[key].map({ $0 < moment }) ?? true { letGo[key] = moment }
            letGo = letGo.filter { moment.timeIntervalSince($0.value) < Self.remembered }
            guard let current = waiting[key], current.question.since <= moment else { return nil }
            return current.question.id
        }
        guard let id else { return }
        finish(key, id: id, with: nil)
    }

    /// The question [key] waits on, if any.
    func question(_ key: Key) -> Question? {
        lock.withLock { waiting[key]?.question }
    }

    /// The question any of [ids] of [vendor] waits on, the first found: a
    /// row goes by more than one id (`LiveHelperDaemon` finds its summary the
    /// same way).
    func question(vendor: AgentVendor, ids: [String?]) -> Question? {
        lock.withLock {
            ids.lazy.compactMap { $0 }.compactMap { self.waiting[Key(vendor: vendor, sessionID: $0)]?.question }.first
        }
    }

    /// How many questions wait, for the tests.
    var count: Int { lock.withLock { waiting.count } }

    @discardableResult
    private func finish(_ key: Key, id: String, with answer: Answer?) -> Bool {
        let done: Waiting? = lock.withLock {
            guard let current = waiting[key], current.question.id == id else { return nil }
            waiting[key] = nil
            return current
        }
        guard let done else { return false }
        done.watch?.cancel()
        done.continuation.resume(returning: answer)
        notify(key)
        return true
    }

    /// Lets the question go when the bridge's process exits: Esc in the
    /// terminal takes the hook away and says nothing else.
    private func watch(_ pid: Int32, for key: Key, question: Question) {
        let id = question.id
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global())
        source.setEventHandler { [weak self] in self?.gone(key, question) }
        let kept = lock.withLock {
            guard waiting[key]?.question.id == id else { return false }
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
        if kill(pid, 0) != 0, errno == ESRCH { gone(key, question) }
    }

    /// Lets [question] go for its bridge gone, and says so when it still
    /// waited.
    private func gone(_ key: Key, _ question: Question) {
        guard finish(key, id: question.id, with: nil) else { return }
        lock.withLock { bridgeGone }?(key, question)
    }

    private func notify(_ key: Key) {
        lock.withLock { changed }?(key)
    }
}
