import Foundation

/// The error a codex turn ended on, as codex wrote it, and when: a limit
/// reached, a model at capacity, a request its policy refused.
struct CodexTurnFailure: Equatable, Sendable {
    let text: String
    let at: Date
    /// What codex names the error, where it does.
    var info: CodexErrorInfo? = nil
}

/// The errors codex turns ended on, for the session's History, where Claude
/// Code's come by its hook (`StopFailure`): «в Беседе codex нет ни строки
/// с ошибкой, ни подсказок под ней» (the owner's task 228, from task 208).
///
/// No hook tells of them. codex 0.177 ends such a turn with neither `Stop`
/// nor a word in its place (`run_turn` in `codex-rs/core/src/session/turn.rs`
/// breaks out on the error); the turn's last line in the thread's file, its
/// `task_complete`, carries the error, and only there is it seen.
protocol CodexTurnFailureReading: Sendable {
    /// The errors the turns of codex's thread [threadID] ended on since the
    /// last time it was asked about, each later than [floor]; the first
    /// time, those of the file's end later than [floor], or than the
    /// reader's own start when [floor] is none. [atEvent] says the session's
    /// own hook asks, not a cycle: its prompt is written right after, and an
    /// error before it that is not read now is lost.
    func newFailures(threadID: String, after floor: Date?, atEvent: Bool) -> [CodexTurnFailure]
}

extension CodexTurnFailureReading {
    /// The errors of the thread's turns, as a cycle asks (`newFailures`).
    func newFailures(threadID: String, after floor: Date?) -> [CodexTurnFailure] {
        newFailures(threadID: threadID, after: floor, atEvent: false)
    }
}

/// The errors read from the files of codex's threads, the file the table of
/// its threads names (`rollout_path`), as the owner's commands are
/// (`DarwinOwnerShellCommands`): each file read on from where the last
/// reading stopped, after its last whole line, a file seen for the first
/// time from its last [firstLook] bytes. Only a `task_complete` line is
/// taken apart, and of it only the error's words, its name and the line's
/// moment are kept.
///
/// codex 0.164 to 0.177 writes the turn's end as one line:
///
/// ```json
/// {"timestamp":"2026-10-26T15:55:03.462Z","type":"event_msg","payload":{
///   "type":"task_complete","turn_id":"…","last_agent_message":null,
///   "error":{"message":"Selected model is at capacity. Please try a
///   different model.","codex_error_info":"server_overloaded"},…}}
/// ```
///
/// `error` stands only on a turn the error ended («Terminal error details
/// when the turn completed unsuccessfully», `TurnCompleteEvent`). The
/// retries codex lives through itself (`stream_error`) are no turn's end,
/// and a turn the owner cut short ends with `turn_aborted`, no
/// `task_complete`: neither is a failure. Measured on the owner's machine
/// 2026-12-14, codex 0.164 to 0.177: 30 such ends of 4 535, a limit
/// reached (`usage_limit_exceeded`), a model at capacity
/// (`server_overloaded`) and a refusal by policy (`cyber_policy`); no
/// `stream_error` in any of the 1 042 files.
final class DarwinCodexTurnFailures: CodexTurnFailureReading, @unchecked Sendable {
    /// The files of some codex threads; nothing when the table cannot be read.
    typealias Rollouts = @Sendable ([String]) -> [String: URL]?

    /// How much of a file's end is read the first time it is.
    static let firstLook = DarwinOwnerShellCommands.firstLook
    /// The most read at once: a file grown more since is read from that much
    /// before its end.
    static let mostRead = DarwinOwnerShellCommands.mostRead
    /// How long a thread whose file was not found waits before a cycle looks
    /// for it again: each look is a question to codex's table. An event of
    /// the session looks at once (`DarwinOwnerShellCommands.lookAgain`).
    static let lookAgain = DarwinOwnerShellCommands.lookAgain

    /// What marks a line worth taking apart, as codex writes it, without a
    /// space after the colon: the end of a turn.
    static let mark = Array(#""type":"task_complete""#.utf8)

    private let rollouts: Rollouts
    private let clock: @Sendable () -> Date
    private let born: Date
    private let lock = NSLock()
    private var places: [String: Place] = [:]
    private var missed: [String: Date] = [:]

    private struct Place {
        let url: URL
        /// Where the next reading starts; none before the first.
        var offset: UInt64?
    }

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        rollouts: Rollouts? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let table = CodexThreadTable(home: home)
        self.rollouts = rollouts ?? { table.rolloutPaths(of: $0) }
        self.clock = clock
        born = clock()
    }

    func newFailures(threadID: String, after floor: Date?, atEvent: Bool) -> [CodexTurnFailure] {
        let key = threadID.lowercased()
        return lock.withLock {
            guard var place = places[key] ?? locate(threadID, key: key, atEvent: atEvent) else { return [] }
            guard let read = ConversationTail.markedLines(
                place.url, from: place.offset, mark: Self.mark,
                firstLook: Self.firstLook, mostRead: Self.mostRead
            ) else {
                // Gone: moved, or taken by `codex delete`. Looked for again.
                places.removeValue(forKey: key)
                return []
            }
            place.offset = read.next
            if places.count >= DarwinAgentSessionMetadataReader.cacheCapacity, places[key] == nil {
                places = [:]
            }
            places[key] = place
            let after = floor ?? born
            return read.lines.compactMap(Self.failure).filter { $0.at > after }
        }
    }

    /// The thread's file, not read yet. Under the lock.
    private func locate(_ threadID: String, key: String, atEvent: Bool) -> Place? {
        let now = clock()
        if !atEvent, let looked = missed[key], now.timeIntervalSince(looked) < Self.lookAgain { return nil }
        // A table that cannot be read now is asked again next time.
        guard let found = rollouts([threadID]) else { return nil }
        guard let url = found[threadID], ConversationTail.isFile(url) else {
            if missed.count >= DarwinAgentSessionMetadataReader.cacheCapacity { missed = [:] }
            missed[key] = now
            return nil
        }
        missed.removeValue(forKey: key)
        return Place(url: url, offset: nil)
    }

    /// The error of one of codex's lines, if it is the end of a turn an
    /// error ended: its words as codex wrote them, cut as an answer is
    /// (`SessionSummary.answerText`), and the line's moment.
    static func failure(_ line: Data) -> CodexTurnFailure? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "event_msg",
              let payload = object["payload"] as? [String: Any],
              payload["type"] as? String == "task_complete",
              let error = payload["error"] as? [String: Any],
              let text = (error["message"] as? String).flatMap({ SessionSummary.answerText($0) }),
              let at = (object["timestamp"] as? String).flatMap(DarwinOwnerShellCommands.moment)
        else { return nil }
        return CodexTurnFailure(text: text, at: at, info: CodexErrorInfo(json: error["codex_error_info"]))
    }
}
