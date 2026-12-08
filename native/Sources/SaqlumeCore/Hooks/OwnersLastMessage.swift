import Foundation

/// The owner's last message in a Claude Code session's transcript, and
/// whether the session has written the owner a line of text since: what
/// the guards read to hold a session to answering the owner in the chat
/// (task 131). A session asked «сколько всего задач?» in the middle of its
/// turn put the answer into its summary and its thinking, wrote nothing in
/// the chat, and after its context was compacted said it had answered
/// (solo, 2026-12-05).
///
/// Claude Code writes the transcript as it goes, an entry a line
/// (`transcript_path` of every hook's input). Read on Claude Code 2.1.337,
/// 2026-12-07:
/// - a message that starts a turn is an entry of `type` `user` whose
///   `message.content` is the text, or text blocks, with `origin.kind`
///   `human`; Claude Code's own words to the model in the same shape carry
///   `isMeta`;
/// - a message the owner sent while the turn went on is an entry of `type`
///   `attachment` whose `attachment` is of `type` `queued_command`, with
///   `prompt`, `source_uuid`, `commandMode` `prompt`, `origin.kind` `human`
///   and its `timestamp`;
/// - each block of the model's answer is an entry of its own, `type`
///   `assistant`, a text block before the tool call that follows it.
///
/// So the transcript says by itself whether a message came in the middle of
/// a turn, and the guard needs no word from the helper.
struct OwnersLastMessage: Equatable, Sendable {
    /// The entry's id: the queued command's `source_uuid`, or the entry's
    /// `uuid`; empty when it has neither, which does not make it less of a
    /// message.
    let id: String

    /// What the owner wrote.
    let text: String

    /// When the owner sent it, if the entry says.
    let at: Date?

    /// Whether it came while the session's turn went on.
    let midTurn: Bool

    /// Whether the session wrote any text after it.
    let answered: Bool

    /// The model's texts before it, newest first, as Claude Code makes
    /// `last_assistant_message` of an entry: its text blocks joined with
    /// line breaks and trimmed as JavaScript trims. Those of the turn
    /// before the message, and the last of the turn before: Claude Code's
    /// `Stop` may carry any of them as the turn's last message when the
    /// model's replies after the message dropped out of its history (the
    /// third and fourth reviews of 2026-12-07: two empty replies, or
    /// thinking it wrote and then left out). Nil when they were not read:
    /// not asked for, or further back than the most read.
    var textsBefore: [String]? = nil

    /// Whether [said], a `Stop`'s `last_assistant_message`, may be text
    /// written before the message rather than an answer to it: it says what
    /// one of [textsBefore] says, or they were not read. A real answer of
    /// the same words is taken for one too, and the turn is sent back once:
    /// that costs a message, where the other way costs the answer.
    func mayBeTheTextBefore(_ said: String) -> Bool {
        guard midTurn else { return false }
        guard let textsBefore else { return true }
        return textsBefore.contains(Self.jsTrimmed(said))
    }

    /// [text] trimmed as JavaScript's `String.prototype.trim` trims it:
    /// U+FEFF goes, U+0085 stays, unlike Foundation's white space.
    static func jsTrimmed(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isJSSpace($0) }),
              let last = scalars.lastIndex(where: { !isJSSpace($0) })
        else { return "" }
        return String(scalars[first...last])
    }

    private static func isJSSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0xFEFF, 0x2028, 0x2029: true
        default: scalar.properties.generalCategory == .spaceSeparator
        }
    }

    /// How much of a transcript's end is read at first: far more than most
    /// turns write after a message. A turn that wrote more is read further
    /// back, window after window, up to [mostBytes].
    static let tailBytes = 4 << 20

    /// How much of a transcript's end is read at most: past it the message is
    /// not looked for, and the turn is let end. A turn of sixty-four
    /// megabytes of tools' results after a message is rarer than a hook that
    /// holds a whole transcript of hundreds of megabytes in memory.
    static let mostBytes = 64 << 20

    /// The owner's last message in the transcript at [url], read from its
    /// end: [tail] bytes at first, four times more each time the window
    /// holds neither a message nor a turn's start, up to [most]; nil when the
    /// file cannot be read or holds none. The lines are found with `memchr`
    /// and decoded from the end until the message: a turn's end waits for
    /// this, in a debug build too, where splitting four megabytes took 52 ms
    /// (2026-12-07).
    /// With [textsBefore], the model's texts before a message mid-turn the
    /// session has not answered in the transcript are read too
    /// ([OwnersLastMessage.textsBefore]): only a `Stop` with a last message
    /// needs them, and they may lie far back.
    static func read(
        transcript url: URL, tail: Int = tailBytes, most: Int = mostBytes, end: UInt64? = nil,
        textsBefore: Bool = false
    ) -> OwnersLastMessage? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let atEnd = try? handle.seekToEnd() else { return nil }
        let size = min(end ?? atEnd, atEnd)
        let most = UInt64(max(most, 1))
        var window = min(UInt64(max(tail, 1)), most)
        while true {
            let start = size > window ? size - window : 0
            // One byte before the window says whether it starts at a line's
            // first byte: a newline there keeps its first line whole.
            let from = start > 0 ? start - 1 : 0
            // Up to the end it had when the reading began: what the session
            // writes meanwhile is not read, and no window passes [most]
            // (the second review of 2026-12-07).
            guard (try? handle.seek(toOffset: from)) != nil,
                  let data = try? handle.read(upToCount: Int(size - from)) ?? Data()
            else { return nil }
            var lines = lineRanges(in: data)
            if start > 0, data.first != 0x0A, !lines.isEmpty { lines.removeFirst() }
            switch scan(newestFirst: lines.reversed().lazy.map { data.subdata(in: $0) }, textsBefore: textsBefore) {
            case let .message(message):
                return message
            case .messageBeforeUnread(var message, let texts):
                // The file's start holds them all; past the most read they
                // are not known.
                if start == 0 { message.textsBefore = texts }
                guard start > 0, window < most else { return message }
                window = min(window * 4, most)
            case .turnsStart:
                return nil
            case .noneYet:
                guard start > 0, window < most else { return nil }
                window = min(window * 4, most)
            }
        }
    }

    /// The owner's last message in [lines], the transcript's entries oldest
    /// first.
    static func read<Lines: BidirectionalCollection>(lines: Lines) -> OwnersLastMessage?
    where Lines.Element: DataProtocol {
        switch scan(newestFirst: lines.reversed().lazy.map { Data($0) }, textsBefore: true) {
        case let .message(message):
            return message
        case .messageBeforeUnread(var message, let texts):
            message.textsBefore = texts
            return message
        case .turnsStart, .noneYet:
            return nil
        }
    }

    /// What reading the lines from the end found: the owner's message, a
    /// turn's first message that asks nothing, or neither before the lines
    /// ran out.
    private enum Scan {
        case message(OwnersLastMessage)
        /// The message, and the lines ran out before the texts before it
        /// were all read: those read so far.
        case messageBeforeUnread(OwnersLastMessage, [String])
        case turnsStart
        case noneYet
    }

    /// The ranges of [data]'s lines that are not empty, oldest first.
    private static func lineRanges(in data: Data) -> [Range<Int>] {
        data.withUnsafeBytes { raw -> [Range<Int>] in
            guard let base = raw.baseAddress else { return [] }
            var ranges: [Range<Int>] = []
            var from = 0
            while from < raw.count {
                let end = memchr(base + from, 0x0A, raw.count - from)
                    .map { base.distance(to: UnsafeRawPointer($0)) } ?? raw.count
                if end > from { ranges.append(from..<end) }
                from = end + 1
            }
            return ranges
        }
    }

    /// The owner's last message in [lines], the transcript's entries newest
    /// first. Entries that do not decode, of a subagent, or neither the
    /// owner's nor text of the session are passed by. A message of the owner
    /// that is a command (`/…`) or a line the window typed (`Saqlume: …`) is
    /// passed by too: it asks no answer.
    private static func scan(newestFirst lines: some Sequence<Data>, textsBefore wanted: Bool) -> Scan {
        let decoder = JSONDecoder()
        var answered = false
        var found: OwnersLastMessage?
        var before: [String] = []
        var turnsStartPassed = false
        for line in lines {
            if isPassedBy(line) || isModelsWithoutText(line) { continue }
            guard let entry = try? decoder.decode(Entry.self, from: line), entry.isSidechain != true
            else { continue }
            if var message = found {
                // Reading the model's texts before the message, to the
                // turn's start and the last text of the turn before.
                switch entry.type {
                case "assistant":
                    guard let text = entry.message?.content?.modelText else { continue }
                    before.append(text)
                    if turnsStartPassed {
                        message.textsBefore = before
                        return .message(message)
                    }
                case "user" where entry.isMessage && entry.message?.content?.isPrompt == true:
                    turnsStartPassed = true
                default:
                    continue
                }
                continue
            }
            switch entry.type {
            case "assistant":
                if entry.message?.content?.hasText == true { answered = true }
            case "attachment":
                guard let queued = entry.attachment, queued.type == "queued_command",
                      queued.origin?.kind == "human",
                      queued.commandMode == nil || queued.commandMode == "prompt",
                      let text = queued.prompt?.text, asksAnswer(text)
                else { continue }
                let message = OwnersLastMessage(
                    id: queued.sourceUUID ?? entry.uuid ?? "", text: text,
                    at: date(queued.timestamp ?? entry.timestamp), midTurn: true, answered: answered
                )
                guard wanted, !answered else { return .message(message) }
                found = message
            case "user":
                guard entry.isMessage, let content = entry.message?.content, content.isPrompt
                else { continue }
                // A turn's first message ends the search, whoever wrote it:
                // what came before it belongs to a turn that is over.
                guard entry.origin?.kind == "human", let text = content.text, asksAnswer(text)
                else { return .turnsStart }
                return .message(OwnersLastMessage(
                    id: entry.uuid ?? "", text: text, at: date(entry.timestamp), midTurn: false, answered: answered
                ))
            default:
                continue
            }
        }
        if let found { return .messageBeforeUnread(found, before) }
        return .noneYet
    }

    /// Whether [line] is none of the entries read here, told before it is
    /// decoded: the largest lines of a transcript are Claude Code's copies
    /// of a request to the model (`api-request-blob`, `api-request-shape`),
    /// a tool's result, a tool call and thinking. Each is told by a piece
    /// with its quotes bare, which only the entry's own shape has: in a
    /// string inside it, a quote is escaped. A line written in another
    /// order is decoded and read as any other.
    private static func isPassedBy(_ line: Data) -> Bool {
        if line.starts(with: requestCopy) { return true }
        // A tool's result, unless the line may be the model's: a tool call's
        // arguments may hold the same shape (the fifth review of 2026-12-07),
        // and the entry's type may be written with spaces (the sixth).
        return line.range(of: toolsResult) != nil && line.range(of: modelsEntry) == nil
    }

    /// Whether [line] is an entry of the model's with no text, told before
    /// it is decoded: it opens with a tool call or thinking and has no bare
    /// `"text"` key, which every text block has, whatever the order of its
    /// keys or the spaces about its colon. One entry may hold several blocks, thinking and the answer
    /// among them (the third and fourth reviews of 2026-12-07). An entry
    /// with no text says nothing read here.
    private static func isModelsWithoutText(_ line: Data) -> Bool {
        modelsBlocks.contains { line.range(of: $0) != nil } && line.range(of: textKey) == nil
    }

    private static let requestCopy = Data(#"{"type":"api-request-"#.utf8)
    private static let toolsResult = Data(#""content":[{"tool_use_id""#.utf8)
    private static let textKey = Data(#""text""#.utf8)
    private static let modelsEntry = Data(#""assistant""#.utf8)

    private static let modelsBlocks: [Data] = [
        #""content":[{"type":"tool_use""#, #""content":[{"type":"thinking""#,
        #""content":[{"type":"redacted_thinking""#,
    ].map { Data($0.utf8) }

    /// Whether [text] is a message that asks an answer: not a command and
    /// not a line the window typed.
    private static func asksAnswer(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix("/") && !LiveHelperDaemon.isWindowsLine(trimmed)
    }

    /// Whether [text] is white space alone.
    static func blank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether [text], a text of the model's, says anything to the owner:
    /// trimmed as Claude Code trims it for `last_assistant_message`, more
    /// than white space, and not its stand-in for a turn with no words. A
    /// lone U+FEFF, or one before «(no content)», says nothing (the fifth
    /// review of 2026-12-07); its edges are trimmed of JavaScript's white
    /// space and Foundation's alike, U+0085 about U+FEFF too (the sixth).
    static func says(_ text: String) -> Bool {
        // One pass from each edge: alternating spaces of the two kinds
        // cost no more than one kind (the seventh review).
        let scalars = text.unicodeScalars
        let space = { (scalar: Unicode.Scalar) in
            isJSSpace(scalar) || CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        guard let first = scalars.firstIndex(where: { !space($0) }),
              let last = scalars.lastIndex(where: { !space($0) })
        else { return false }
        return !HookSanitizer.saysNothing(String(scalars[first...last]))
    }

    private static func date(_ stamp: String?) -> Date? {
        guard let stamp else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
    }

    /// The fields of a transcript entry read here; the rest is ignored.
    private struct Entry: Decodable {
        let type: String?
        let uuid: String?
        let timestamp: String?
        let isMeta: Bool?
        let isSidechain: Bool?
        let isCompactSummary: Bool?
        let isVisibleInTranscriptOnly: Bool?
        let origin: Origin?
        let message: Message?
        let attachment: Attachment?

        /// Whether it is a message to the model rather than Claude Code's
        /// own entry: its words to the model (`isMeta`) and a compaction's
        /// summary, flagged as `ClaudeTranscriptConversation` reads them.
        /// The summary is no turn's start: the review of 2026-12-07 found it
        /// ending the search before the question of solo's case.
        var isMessage: Bool {
            isMeta != true && isCompactSummary != true && isVisibleInTranscriptOnly != true
        }
    }

    private struct Origin: Decodable {
        let kind: String?
    }

    private struct Message: Decodable {
        let content: Content?
    }

    private struct Attachment: Decodable {
        let type: String?
        let prompt: Content?
        let sourceUUID: String?
        let commandMode: String?
        let origin: Origin?
        let timestamp: String?

        enum CodingKeys: String, CodingKey {
            case type, prompt, commandMode, origin, timestamp
            case sourceUUID = "source_uuid"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try? container.decodeIfPresent(String.self, forKey: .type)
            // A prompt with pictures is blocks, its words in its text blocks.
            prompt = try? container.decodeIfPresent(Content.self, forKey: .prompt)
            sourceUUID = try? container.decodeIfPresent(String.self, forKey: .sourceUUID)
            commandMode = try? container.decodeIfPresent(String.self, forKey: .commandMode)
            origin = try? container.decodeIfPresent(Origin.self, forKey: .origin)
            timestamp = try? container.decodeIfPresent(String.self, forKey: .timestamp)
        }
    }

    /// A message's content: its text, or its blocks.
    private enum Content: Decodable {
        case text(String)
        case blocks([Block])

        struct Block: Decodable {
            let type: String?
            let text: String?
            var toolUseID: String? = nil

            enum CodingKeys: String, CodingKey {
                case type, text
                case toolUseID = "tool_use_id"
            }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else {
                self = .blocks((try? container.decode([LenientBlock].self))?.map(\.block) ?? [])
            }
        }

        /// A block of a kind not read here decodes to nothing rather than
        /// failing the whole content.
        private struct LenientBlock: Decodable {
            let block: Block

            init(from decoder: any Decoder) throws {
                block = (try? Block(from: decoder)) ?? Block(type: nil, text: nil)
            }
        }

        /// Whether it holds text of the session's: a text block with more
        /// than white space in it. A sign answers: «ответь ✅» is answered by
        /// «✅» (the review of 2026-12-07). Claude Code's stand-in for a turn
        /// with no words, «(no content)», does not (`HookSanitizer.saysNothing`).
        var hasText: Bool {
            guard case let .blocks(blocks) = self else { return false }
            return blocks.contains { block in
                guard block.type == "text", let text = block.text else { return false }
                return OwnersLastMessage.says(text)
            }
        }

        /// Its text blocks joined with line breaks and trimmed, as Claude
        /// Code makes the turn's last message of an entry; nil for none.
        var modelText: String? {
            guard case let .blocks(blocks) = self else { return nil }
            let said = OwnersLastMessage.jsTrimmed(
                blocks.filter { $0.type == "text" }.compactMap(\.text).joined(separator: "\n")
            )
            return said.isEmpty ? nil : said
        }

        /// Whether it is a message rather than a tool's result.
        var isPrompt: Bool {
            switch self {
            case .text: true
            // A block that names a tool call is its result, whatever its
            // type says (the seventh review of 2026-12-07).
            case let .blocks(blocks): !blocks.contains { $0.type == "tool_result" || $0.toolUseID != nil }
                && blocks.contains { $0.type == "text" || $0.type == "image" }
            }
        }

        /// Its words: the text, or its text blocks one after another.
        var text: String? {
            switch self {
            case let .text(text): return text
            case let .blocks(blocks):
                // A picture with no words, an empty caption beside it too,
                // is still the owner's message, told as Claude Code tells one.
                let words = blocks.filter { $0.type == "text" }.compactMap(\.text)
                    .filter { !OwnersLastMessage.blank($0) }.joined(separator: "\n")
                return !words.isEmpty ? words : blocks.contains { $0.type == "image" } ? "[Image]" : ""
            }
        }
    }
}
