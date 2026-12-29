import Foundation

/// The end of a conversation as Claude Code's own transcript holds it, in the
/// entries the hooks give the helper's book (`SessionConversationBook`): the
/// owner's messages, the texts of each turn (`ClaudeTurnTexts`), the answer
/// that ends it, and what the session says of its work with `set_summary`.
///
/// The book keeps a conversation three days after its last message, and a
/// sleeping job is often older: History over it stood empty till the job was
/// woken and spoke again. «нужна быстрая загрузка беседы, хотя бы последних
/// строк, чтобы сразу показать на экране при возобновлении сессии» and «да,
/// бери старые из журнала claude code» (the owner, 2026-11-27 and
/// 2026-11-29).
enum ClaudeTranscriptConversation {
    /// How much of the end of a transcript is read. Most of a transcript is
    /// tools and their results: the last 3 MB of a 52 MB one on the owner's
    /// machine (2026-11-29) held 29 texts of the agent among 95 tool calls.
    static let tailByteCount = 4 * 1024 * 1024

    /// The entries of the transcript at `url`, from its last
    /// [tailByteCount] bytes; none, when it cannot be read.
    static let read: @Sendable (URL) -> [ConversationEntry] = { url in
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > UInt64(tailByteCount) ? size - UInt64(tailByteCount) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let tail = try? handle.readToEnd() else { return [] }
        return entries(in: tail, cut: start > 0)
    }

    /// The entries of the lines of `data`; its first line left out when
    /// [cut], as the read began inside it.
    ///
    /// A turn's answer is the last text the agent wrote before the next
    /// message came in, as the hook gives the book the last message at the
    /// turn's end; a text with no call before another answer of the model is
    /// an answer too, of a `Stop` the guard sent back. A text the agent wrote
    /// before a tool call is the turn's, as the helper reads it from the file
    /// at the turn's events (task 340). A notice of a background task or a command ends a turn
    /// as well and is no prompt. A tool's result and the words Claude Code
    /// puts in itself (`isMeta`: a skill, a hook's feedback) come inside a
    /// turn. A subagent's lines are not the conversation's.
    static func entries(in data: Data, cut: Bool) -> [ConversationEntry] {
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if cut, !lines.isEmpty { lines.removeFirst() }
        var reading = Reading()
        for line in lines {
            // The results of tools are most of a transcript and none of the
            // conversation: not parsed.
            guard line.firstRange(of: toolResult) == nil || line.firstRange(of: userType) == nil else {
                continue
            }
            guard line.firstRange(of: userType) != nil || line.firstRange(of: assistantType) != nil,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["isSidechain"] as? Bool != true,
                  let message = object["message"] as? [String: Any],
                  let at = (object["timestamp"] as? String).flatMap(ProtocolCodec.moment(from:)) else { continue }
            switch object["type"] as? String {
            case "user":
                guard !flagged(object) else { continue }
                reading.endTurn(closing: true)
                guard let said = prompt(message) else { continue }
                reading.add(.prompt, said.text, at: at, pictures: said.pictures)
                reading.ways = nil
            case "assistant" where object["isApiErrorMessage"] as? Bool == true:
                // The error that ended the turn, Claude Code's words, never
                // taken for its answer. The turn had none: its `StopFailure`
                // carries no answer, and the book has the session's words
                // between its tools no more than its hooks gave them (the
                // codex review of task 130, 2026-12-06).
                reading.take(reading.turn.end(answered: false))
                // Its `StopFailure` brings no answer: the text before its
                // last call stays the turn's text, as the book has it.
                reading.lastBetween = nil
                let blocks = message["content"] as? [[String: Any]] ?? []
                let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                    .joined(separator: "\n")
                reading.add(.failure, text, at: at)
            case "assistant":
                reading.read(message["id"] as? String, message["content"] as? [[String: Any]] ?? [], at: at)
            default:
                continue
            }
        }
        reading.endTurn()
        return reading.entries
    }

    private static let userType = Data(#""type":"user""#.utf8)
    private static let assistantType = Data(#""type":"assistant""#.utf8)
    private static let toolResult = Data(#""type":"tool_result""#.utf8)

    /// Whether Claude Code marked the message as its own: words it put in,
    /// or the summary of the conversation before a compaction.
    private static func flagged(_ object: [String: Any]) -> Bool {
        ["isMeta", "isCompactSummary", "isVisibleInTranscriptOnly"].contains { object[$0] as? Bool == true }
    }

    /// The owner's words of a message and its pictures, and none for one
    /// that starts with a tag of Claude Code's own (`<command-name>`,
    /// `<task-notification>`), told from the owner's as the hook tells it
    /// (`HookSanitizer.isPrograms`). A picture is a block `image` of base64, one a
    /// picture in the order of their marks (2.1.351): it comes as its `data:`
    /// address (`SessionConversationBook.borrow` keeps it), of the kind its
    /// bytes say, and one of another kind or too large is passed over.
    private static func prompt(_ message: [String: Any]) -> (text: String, pictures: [String])? {
        let text: String
        var pictures: [String] = []
        if let words = message["content"] as? String {
            text = words
        } else if let blocks = message["content"] as? [[String: Any]] {
            text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: "\n")
            pictures = blocks.compactMap(picture)
        } else {
            return nil
        }
        guard !HookSanitizer.isPrograms(text) else { return nil }
        return (text, pictures)
    }

    /// The `data:` address of a block `image` of base64 that is a picture
    /// the window draws.
    private static func picture(_ block: [String: Any]) -> String? {
        guard block["type"] as? String == "image",
              let source = block["source"] as? [String: Any], source["type"] as? String == "base64",
              let encoded = source["data"] as? String,
              let data = Data(base64Encoded: encoded), data.count <= PictureFile.largest,
              let ext = PictureFile.kind(of: data) else { return nil }
        return "data:image/\(ext);base64,\(encoded)"
    }

    private struct Reading {
        var entries: [ConversationEntry] = []
        /// The texts of the turn's answer with no call after them yet.
        var turn = ClaudeTurnTexts()
        /// The ways to go on the session last gave, shown under each answer
        /// until the owner's next message.
        var ways: String?
        /// The turn's last text before a call, while no text came after it.
        var lastBetween: ClaudeTurnTexts.Said?

        mutating func read(_ messageID: String?, _ blocks: [[String: Any]], at moment: Date) {
            take(turn.read(messageID: messageID, blocks: blocks, at: moment))
            for block in blocks {
                switch block["type"] as? String {
                case "tool_use":
                    guard (block["name"] as? String)?.hasSuffix("__set_summary") == true,
                          let input = block["input"] as? [String: Any] else { continue }
                    if let overall = input["overall"] as? String { addUnlessSaid(.task, overall, at: moment) }
                    if let now = input["now"] as? String { addUnlessSaid(.now, now, at: moment) }
                    if let suggestions = input["suggestions"] as? [String] {
                        ways = suggestions.isEmpty ? nil : suggestions.joined(separator: "\n")
                    }
                default:
                    continue
                }
            }
        }

        /// Ends the turn: the text held with no call after it is its answer.
        /// A turn that ended right after a call, [closing] it as the owner's
        /// next message does, has its last text before the call for its
        /// answer, as its `Stop` brings it; the page shows it once
        /// (`turnTextsInPlace`). The file's end closes nothing: the turn
        /// may be at work.
        mutating func endTurn(closing: Bool = false) {
            let texts = turn.end(answered: true)
            if closing, !texts.contains(where: { $0.kind == .last }), let said = lastBetween {
                take(texts + [ClaudeTurnTexts.Said(kind: .last, text: said.text, at: said.at)])
            } else {
                take(texts)
            }
            if closing { lastBetween = nil }
        }

        /// Adds the texts of the turn: one before a call as the book's own
        /// reading of the file would, quiet (the page tells which to show
        /// as an answer, `turnTextsInPlace`); the last of an answer as its
        /// `Stop` would, the ways to go on under it.
        mutating func take(_ texts: [ClaudeTurnTexts.Said]) {
            for said in texts {
                switch said.kind {
                case .between:
                    add(.aside, said.text, at: said.at)
                    lastBetween = said
                case .unanswered, .last:
                    add(.answer, said.text, at: said.at)
                    lastBetween = nil
                }
            }
            if let last = texts.last, last.kind == .last, let ways { add(.suggestions, ways, at: last.at) }
        }

        mutating func add(_ kind: ConversationEntryKind, _ text: String, at moment: Date, pictures: [String] = []) {
            let pictured = kind == .prompt && !pictures.isEmpty
            guard let text = SessionSummary.answerText(text, keepingQuestions: kind == .prompt)
                ?? (pictured ? SessionConversationBook.noWords : nil) else { return }
            entries.append(ConversationEntry(kind: kind, text: text, at: moment, pictures: pictured ? pictures : nil))
        }

        mutating func addUnlessSaid(_ kind: ConversationEntryKind, _ text: String, at moment: Date) {
            guard let text = SessionSummary.answerText(text, keepingQuestions: false) else { return }
            if entries.last(where: { $0.kind == kind })?.text == text { return }
            entries.append(ConversationEntry(kind: kind, text: text, at: moment))
        }
    }
}
