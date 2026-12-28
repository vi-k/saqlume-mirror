#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// A command the owner ran in a session's own console with `!`, as the agent
/// wrote it in its conversation: the command alone, without its output, and
/// when it ran.
struct OwnerShellCommand: Equatable, Sendable {
    let text: String
    let at: Date
}

/// What a conversation's file says that no hook tells, for History: a
/// command the owner ran with `!`, or a text of the agent's turn that its
/// `Stop` does not carry.
struct ConversationSaid: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The owner's command with `!` (`OwnerShellCommand`).
        case command
        /// A text the agent wrote before a tool call of its turn: «давай
        /// показывать весь текст хода» (the owner's task 340, 2026-12-14).
        case between
        /// The last text of a turn no `Stop` ends: an error of the API or
        /// the owner's Esc cut it short, and only here is the text seen
        /// («выпавший — дефект, чинить», the owner's answer on task 340).
        case unanswered
        /// What codex sent the owner while its turn went on, a message or a
        /// question with its ways: no hook tells of it, and the turn's
        /// `Stop` does not carry it (task 400).
        case message
        /// The pictures the owner sent codex with a message, and the
        /// message's words: codex's hook gives none, and only its file has
        /// them, as base64 (task 405).
        case pictures
    }

    let kind: Kind
    let text: String
    let at: Date
    /// Whether a [Kind.message] is codex's question, one with its ways
    /// (`request_user_input_async`), and not a message: a question calls the
    /// owner while the turn goes on, a message does not (task 403).
    var asks = false
    /// The questions of such a one, when codex names them (task 518).
    var ask: CodexAsk? = nil
    /// The pictures of a [Kind.pictures], each its bytes and the kind its
    /// first bytes say (`PictureFile.kind`), in the order of their marks.
    var pictures: [(data: Data, ext: String)] = []
    /// Of a [Kind.pictures]: whether it is no later than the floor it was
    /// read after (`newSaid`). Pictures come all the same, as their prompt
    /// was written before them, by the hook; but they write no prompt of
    /// their own then.
    var early = false

    static func == (lhs: ConversationSaid, rhs: ConversationSaid) -> Bool {
        lhs.kind == rhs.kind && lhs.text == rhs.text && lhs.at == rhs.at && lhs.asks == rhs.asks
            && lhs.ask == rhs.ask
            && lhs.pictures.map(\.data) == rhs.pictures.map(\.data)
            && lhs.pictures.map(\.ext) == rhs.pictures.map(\.ext) && lhs.early == rhs.early
    }
}

/// Where the session's turn stands at the event a conversation's file is
/// read at: what becomes of a text of the agent's with no call after it.
enum TurnMoment: Equatable, Sendable {
    /// The turn goes on: the text waits for its call, or for the next answer.
    case going
    /// The turn ended with its answer, `Stop`, or a new one began: the text
    /// was the answer, and is not said again.
    case answered
    /// The turn ended with no answer, `Interrupt` or `StopFailure`: the text
    /// is said as its answer.
    case cut
}

/// The commands the owner ran with `!` in a session's console, for its
/// conversation in History: «можем ли мы отслеживать промпты, начинающиеся
/// с !», then «делай, только команду» (the owner, 2026-11-27).
///
/// No hook tells of them. Claude Code 2.1.332 runs such a command past
/// `UserPromptSubmit` and `PreToolUse`, then gives the model the turn, so its
/// `Stop` comes; codex 0.172.0 runs one in a turn of its own with no model
/// and no hook at all. Both write it in the conversation's own file, and only
/// there is it seen.
protocol OwnerShellCommandReading: Sendable {
    /// What the conversation [sessionID] of [vendor] said since the last time
    /// it was asked about, in its order, each later than [floor]: the owner's
    /// commands and the agent's texts no `Stop` carries, as [turn] tells; the
    /// first time, those of the file's end later than [floor], or than the
    /// reader's own start when [floor] is none. [atEvent] says the session's
    /// own hook asks, not a cycle: the turn's answer is written right after,
    /// and what was said before it and is not read now is lost.
    func newSaid(
        vendor: AgentVendor, sessionID: String, after floor: Date?, turn: TurnMoment, atEvent: Bool
    ) -> [ConversationSaid]
}

extension OwnerShellCommandReading {
    /// What the conversation said, as a cycle asks (`newSaid`).
    func newSaid(vendor: AgentVendor, sessionID: String, after floor: Date?, turn: TurnMoment) -> [ConversationSaid] {
        newSaid(vendor: vendor, sessionID: sessionID, after: floor, turn: turn, atEvent: false)
    }

    /// The owner's commands of what the conversation said since it was last
    /// asked about (`newSaid`).
    func newCommands(vendor: AgentVendor, sessionID: String, after floor: Date?) -> [OwnerShellCommand] {
        newSaid(vendor: vendor, sessionID: sessionID, after: floor, turn: .going).compactMap {
            $0.kind == .command ? OwnerShellCommand(text: $0.text, at: $0.at) : nil
        }
    }
}

/// The owner's commands read from the agents' files of their conversations:
/// Claude Code's `~/.claude/projects/<folder>/<id>.jsonl`, codex's file the
/// table of its threads names (`rollout_path`).
///
/// Each file is read on from where the last reading stopped, after its last
/// whole line: a line the agent is still writing is read the next time. The
/// lines are not taken apart unless they carry the mark of such a command, and
/// of each only the command and its moment are kept; the rest of the
/// conversation, its output included, is not. A file seen for the first time
/// is read from its last [firstLook] bytes: what was said before is the
/// conversation's past, which the helper may never have kept.
final class DarwinOwnerShellCommands: OwnerShellCommandReading, @unchecked Sendable {
    /// The folders Claude Code keeps conversations in, one a working folder.
    typealias Folders = @Sendable () -> [URL]
    /// The files of some codex threads; nothing when the table cannot be read.
    typealias Rollouts = @Sendable ([String]) -> [String: URL]?

    /// How much of a file's end is read the first time it is.
    static let firstLook = 1 << 20
    /// The most read at once: a file grown more since is read from that much
    /// before its end.
    static let mostRead = 8 << 20
    /// The longest line of codex's with pictures that is read whole when a
    /// reading starts inside it: 64 pictures of 20 MB would be more, and
    /// such a message shows its words alone (`PictureFile.largest`).
    static let mostPictureLine = 64 << 20
    /// How long a conversation whose file was not found waits before a cycle
    /// looks for it again: each look is a question to codex's table, or a
    /// look into each folder of Claude Code's (task 568). An event
    /// of the session looks at once: codex names the file of a new thread
    /// only after its first hook, and a turn that ended within the wait lost
    /// its texts to its own answer (the review of task 400, finding 2).
    static let lookAgain: TimeInterval = 30

    private let folders: Folders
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
        /// The texts of Claude Code's last answer read with no call after
        /// them yet.
        var turn = ClaudeTurnTexts()
        /// The turn was cut, `Interrupt` or `StopFailure`, and no answer
        /// came since: a text of it Claude Code writes after the event is
        /// read later and said as its answer too, not taken for one a `Stop`
        /// carried (the review of task 340, finding 8: the line and the hook
        /// come of one Esc, in either order).
        var cut = false
    }

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        folders: Folders? = nil,
        rollouts: Rollouts? = nil,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.folders = folders ?? { ConversationStarts.folders(in: projects) }
        let table = CodexThreadTable(home: home)
        self.rollouts = rollouts ?? { table.rolloutPaths(of: $0) }
        self.clock = clock
        born = clock()
    }

    func newSaid(
        vendor: AgentVendor, sessionID: String, after floor: Date?, turn: TurnMoment, atEvent: Bool
    ) -> [ConversationSaid] {
        let key = "\(vendor.rawValue):\(sessionID)"
        return lock.withLock {
            guard var place = places[key] ?? locate(vendor, sessionID, key: key, atEvent: atEvent) else { return [] }
            guard var read = Self.read(place.url, from: place.offset, vendor: vendor, turn: &place.turn) else {
                // Gone: moved, or taken by `codex delete`. Looked for again.
                places.removeValue(forKey: key)
                return []
            }
            switch turn {
            case .going: break
            case .answered where place.cut:
                read.said += Self.said(place.turn.end(answered: false))
                place.cut = false
            case .answered: _ = place.turn.end(answered: true)
            case .cut:
                read.said += Self.said(place.turn.end(answered: false))
                place.cut = true
            }
            place.offset = read.next
            if places.count >= DarwinAgentSessionMetadataReader.cacheCapacity, places[key] == nil {
                places = [:]
            }
            places[key] = place
            let after = floor ?? born
            // Pictures come after their prompt, which the hook wrote before
            // codex wrote them: they pass the floor, and are held to it
            // (`SessionConversationBook.placePictures`; the review of task
            // 405, round 1, finding 2).
            return read.said.compactMap { said in
                guard said.at <= after else { return said }
                guard said.kind == .pictures else { return nil }
                var early = said
                early.early = true
                return early
            }
        }
    }

    /// The conversation's file, not read yet. Under the lock.
    private func locate(_ vendor: AgentVendor, _ sessionID: String, key: String, atEvent: Bool) -> Place? {
        switch vendor {
        // An identifier that is not a conversation's never becomes part of a
        // path. The file is there from the first message on; a session with
        // none yet is looked for again at its next event, which costs a look
        // into each folder and is what keeps a first command in its place,
        // and by the cycles only a while later ([lookAgain]).
        case .claude where DarwinClaudeJobReader.isConversationID(sessionID):
            let now = clock()
            if !atEvent, isMissed(key, at: now) { return nil }
            for folder in folders() {
                let url = folder.appendingPathComponent(sessionID + ".jsonl")
                guard Self.isFile(url) else { continue }
                missed.removeValue(forKey: key)
                return Place(url: url, offset: nil)
            }
            miss(key, at: now)
            return nil
        case .codex:
            let now = clock()
            if !atEvent, isMissed(key, at: now) { return nil }
            // A table that cannot be read now is asked again next time.
            guard let found = rollouts([sessionID]) else { return nil }
            guard let url = found[sessionID], Self.isFile(url) else {
                miss(key, at: now)
                return nil
            }
            missed.removeValue(forKey: key)
            return Place(url: url, offset: nil)
        default:
            return nil
        }
    }

    /// Whether the conversation's file was looked for within [lookAgain] and
    /// not found. Under the lock.
    private func isMissed(_ key: String, at now: Date) -> Bool {
        missed[key].map { now.timeIntervalSince($0) < Self.lookAgain } ?? false
    }

    /// The conversation's file was not found. Under the lock.
    private func miss(_ key: String, at now: Date) {
        if missed.count >= DarwinAgentSessionMetadataReader.cacheCapacity { missed = [:] }
        missed[key] = now
    }

    private static func isFile(_ url: URL) -> Bool {
        ConversationTail.isFile(url)
    }

    /// What the whole lines of [url] from [offset] on say, the texts of
    /// Claude Code's answers taken apart with [turn], and where the next
    /// reading starts: after the last whole line. Read from the last
    /// [firstLook] bytes when [offset] is none, from the last [mostRead] when
    /// the file grew more than that since, and from the last [firstLook] again
    /// when it is shorter than [offset], written anew. A reading that does not
    /// start at [offset] starts inside a line, and that line is left out.
    /// Nothing when the file cannot be read.
    static func read(
        _ url: URL, from offset: UInt64?, vendor: AgentVendor, turn: inout ClaudeTurnTexts
    ) -> (said: [ConversationSaid], next: UInt64)? {
        let marks: [String]
        switch vendor {
        case .claude: marks = [claudeOpen, claudeAnswer]
        case .codex: marks = [codexOpen, codexCommentary, codexAsync, codexPicture]
        // No line of a conversation's file holds a NUL: none is taken
        // apart, and the file is read on all the same.
        default: marks = ["\u{0}"]
        }
        guard let read = ConversationTail.markedLines(
            url, from: offset, marks: marks.map { Array($0.utf8) }, firstLook: firstLook, mostRead: mostRead,
            whole: vendor == .codex ? (Array(codexPicture.utf8), mostPictureLine) : nil
        ) else { return nil }
        var said: [ConversationSaid] = []
        for line in read.lines {
            switch vendor {
            case .claude: said += claudeSaid(line, turn: &turn)
            case .codex:
                said += [codexCommand(line), codexText(line), codexMessage(line), codexPictures(line)]
                    .compactMap { $0 }
            default: continue
            }
        }
        return (said, read.next)
    }

    static let claudeOpen = "<bash-input>"
    static let claudeClose = "</bash-input>"
    static let claudeAnswer = #""type":"assistant""#
    static let codexOpen = "<user_shell_command>"
    static let codexCommentary = #""phase":"commentary""#
    static let codexAsync = #""delivery":"async""#
    static let codexPicture = #""input_image""#
    static let codexImageOpen = "<image "
    static let codexImageClose = "</image>"

    /// What one of Claude Code's lines says: the owner's command, or what a
    /// line of the model's answer in the conversation itself, not in a
    /// subagent's, tells of the texts before it ([turn]). An error of the
    /// API ends the turn with no `Stop` (2.1.332).
    static func claudeSaid(_ line: Data, turn: inout ClaudeTurnTexts) -> [ConversationSaid] {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["isSidechain"] as? Bool != true else { return [] }
        switch object["type"] as? String {
        case "user":
            return claudeCommand(object).map { [ConversationSaid(kind: .command, text: $0.text, at: $0.at)] } ?? []
        case "assistant":
            if object["isApiErrorMessage"] as? Bool == true { return said(turn.end(answered: false)) }
            guard let message = object["message"] as? [String: Any],
                  let at = (object["timestamp"] as? String).flatMap(moment) else { return [] }
            return said(turn.read(
                messageID: message["id"] as? String, blocks: message["content"] as? [[String: Any]] ?? [], at: at
            ))
        default:
            return []
        }
    }

    /// The texts of [texts] no `Stop` carries.
    static func said(_ texts: [ClaudeTurnTexts.Said]) -> [ConversationSaid] {
        texts.compactMap { text in
            switch text.kind {
            case .between: ConversationSaid(kind: .between, text: text.text, at: text.at)
            case .unanswered: ConversationSaid(kind: .unanswered, text: text.text, at: text.at)
            case .last: nil
            }
        }
    }

    /// The command of one of Claude Code's lines, if it is one: a message of
    /// the owner's in the conversation itself, not in a subagent's, whose words
    /// are `<bash-input> command</bash-input>` (2.1.310 to 2.1.332).
    static func claudeCommand(_ object: [String: Any]) -> OwnerShellCommand? {
        guard object["type"] as? String == "user", object["isSidechain"] as? Bool != true,
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? String,
              content.hasPrefix(claudeOpen), content.hasSuffix(claudeClose),
              let at = (object["timestamp"] as? String).flatMap(moment) else { return nil }
        let words = content.dropFirst(claudeOpen.count).dropLast(claudeClose.count)
        return said(String(words), at: at)
    }

    /// The command of one of codex's lines, if it is one: an item of the
    /// conversation from the owner whose words start `<user_shell_command>`,
    /// the command between `<command>` and `</command>` on lines of their own,
    /// its output after them (0.172.0).
    static func codexCommand(_ line: Data) -> ConversationSaid? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "response_item",
              let payload = object["payload"] as? [String: Any],
              payload["type"] as? String == "message", payload["role"] as? String == "user",
              let content = payload["content"] as? [[String: Any]],
              let words = content.first(where: { $0["type"] as? String == "input_text" })?["text"] as? String,
              words.hasPrefix(codexOpen),
              let open = words.range(of: "<command>\n"),
              let close = words.range(of: "\n</command>", range: open.upperBound ..< words.endIndex),
              let at = (object["timestamp"] as? String).flatMap(moment) else { return nil }
        return said(String(words[open.upperBound ..< close.lowerBound]), at: at)
            .map { ConversationSaid(kind: .command, text: $0.text, at: $0.at) }
    }

    /// The text of one of codex's lines, if it is one the agent wrote between
    /// the steps of its turn: an item of the conversation from the agent of
    /// the phase `commentary`, which its `Stop` does not carry; its last
    /// text is of the phase `final_answer` (0.172.0). The same text in an
    /// `event_msg` is not read: the only one read is what no item says,
    /// [codexMessage].
    static func codexText(_ line: Data) -> ConversationSaid? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "response_item",
              let payload = object["payload"] as? [String: Any],
              payload["type"] as? String == "message", payload["role"] as? String == "assistant",
              payload["phase"] as? String == "commentary",
              let content = payload["content"] as? [[String: Any]],
              let at = (object["timestamp"] as? String).flatMap(moment) else { return nil }
        let text = content.compactMap { $0["type"] as? String == "output_text" ? $0["text"] as? String : nil }
            .joined(separator: "\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : ConversationSaid(kind: .between, text: text, at: at)
    }

    /// What one of codex's lines says it sent the owner while its turn went
    /// on (`send_message_to_user_async`, `request_user_input_async`): an
    /// event of an agent's message with `delivery` `async`, and no item of
    /// the conversation with the same words. A thread's history writes one of
    /// two: `item_completed` with the message, or, an older one's (`legacy`),
    /// `agent_message` (0.166.0 to 0.178.0). The ways of a question stand in
    /// the text, a list under it. The event is read and not the tool's call:
    /// a call from Code Mode leaves no line of its own.
    static func codexMessage(_ line: Data) -> ConversationSaid? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "event_msg",
              let payload = object["payload"] as? [String: Any],
              let at = (object["timestamp"] as? String).flatMap(moment) else { return nil }
        let text: String
        // A question carries its questions beside the text (task 403); a
        // message carries none.
        let questions: Any?
        var item: Any?
        switch payload["type"] as? String {
        case "item_completed":
            guard let said = payload["item"] as? [String: Any],
                  said["type"] as? String == "AgentMessage", said["delivery"] as? String == "async",
                  let content = said["content"] as? [[String: Any]] else { return nil }
            text = content.compactMap { $0["type"] as? String == "Text" ? $0["text"] as? String : nil }
                .joined(separator: "\n")
            questions = said["questions"]
            item = said["id"]
        case "agent_message":
            guard payload["delivery"] as? String == "async",
                  let message = payload["message"] as? String else { return nil }
            text = message
            questions = payload["questions"]
        default:
            return nil
        }
        let asks = (questions as? [Any]).map { !$0.isEmpty } ?? false
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : ConversationSaid(
                kind: .message, text: text, at: at, asks: asks, ask: CodexAsk(item: item, questions: questions))
    }

    /// The pictures of one of codex's lines, if it has any: an item of the
    /// conversation from the owner with blocks `input_image`, each a `data:`
    /// address of base64 between `input_text` blocks `<image name=[Image #1]
    /// path="…">` and `</image>`, the words in other `input_text` blocks
    /// (0.179.0, `codex exec -i`). The kind is read from the bytes, not the
    /// address; one of another kind, or more than `PictureFile.largest`, is
    /// passed over. The words come without the blocks around the pictures,
    /// to be held to the prompt the hook wrote.
    static func codexPictures(_ line: Data) -> ConversationSaid? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "response_item",
              let payload = object["payload"] as? [String: Any],
              payload["type"] as? String == "message", payload["role"] as? String == "user",
              let content = payload["content"] as? [[String: Any]],
              content.contains(where: { $0["type"] as? String == "input_image" }),
              let at = (object["timestamp"] as? String).flatMap(moment) else { return nil }
        var words: [String] = []
        var pictures: [(data: Data, ext: String)] = []
        for block in content {
            switch block["type"] as? String {
            case "input_text":
                guard let text = block["text"] as? String else { continue }
                let bare = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if bare.hasPrefix(codexImageOpen), bare.hasSuffix(">"), !bare.contains("\n") { continue }
                if bare == codexImageClose { continue }
                words.append(text)
            case "input_image":
                guard let address = block["image_url"] as? String,
                      let comma = address.firstIndex(of: ","),
                      address.hasPrefix("data:"), address[..<comma].hasSuffix(";base64"),
                      let data = Data(base64Encoded: String(address[address.index(after: comma)...])),
                      data.count <= PictureFile.largest,
                      let ext = PictureFile.kind(of: data) else { continue }
                pictures.append((data, ext))
            default:
                continue
            }
        }
        guard !pictures.isEmpty else { return nil }
        return ConversationSaid(kind: .pictures, text: words.joined(separator: "\n"), at: at, pictures: pictures)
    }

    private static func said(_ words: String, at: Date) -> OwnerShellCommand? {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : OwnerShellCommand(text: text, at: at)
    }

    /// The moment of an agent's line, its `timestamp` as the agents write
    /// it: with fractions of a second or without.
    static func moment(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        return whole.date(from: text)
    }
}
