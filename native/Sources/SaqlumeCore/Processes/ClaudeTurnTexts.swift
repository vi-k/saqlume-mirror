import Foundation

/// The texts the agent wrote in a turn of Claude Code, as its conversation's
/// file holds them, taken apart from the turn's answer: «давай показывать
/// весь текст хода» (the owner's task 340, 2026-12-14). A turn's `Stop`
/// carries its last text alone, and a text after which the agent called a
/// tool was lost to History.
///
/// Claude Code writes each block of a model's answer as a line of its own,
/// under the answer's `message.id`. A text is one the agent wrote before a
/// tool call when a `tool_use` of the same answer follows it: 2959 of the
/// 3378 texts of 817 turns before their last were so, and the rest stood
/// before a `Stop` the guard sent back, whose answer `Stop` carried; of 842
/// last texts, 2 had a call in their answer (the measure of task 340). A
/// text is held under its answer's id till then: the call may be written
/// a reading later.
///
/// The agent's words between its calls are often no `text` block: Claude
/// Code 2.1.332 to 2.1.346 writes them as a `thinking` block whose words
/// stand in the file, its signature saying `narration` ([isNarration]).
/// Claude Code counts it among the agent's words, «a text block, or a
/// thinking block that narration_block_indexes lists». Of the answers with
/// a call in the owner's 300 last files, 10683 said their words so and
/// 16874 in a `text` block; none of an answer's last words were (the trial
/// of task 340, 2026-12-14).
struct ClaudeTurnTexts {
    /// A text the agent wrote, and when.
    struct Said: Equatable {
        enum Kind: Equatable {
            /// Written before a tool call of its answer.
            case between
            /// The last of its answer, with no call after it: the text a
            /// `Stop` carries.
            case last
            /// The last of its answer, which no `Stop` carries: an error of
            /// the API or the owner's Esc ended the turn after it.
            case unanswered
        }

        let kind: Kind
        let text: String
        let at: Date
    }

    /// The texts of the answer [heldID] with no call after them yet.
    private var held: [(text: String, at: Date)] = []
    private var heldID: String?

    /// Reads the [blocks] of a line of the model's answer [messageID],
    /// written at [moment]: what it tells of the texts before it. A line of
    /// another answer lets the texts held go as `last`.
    mutating func read(messageID: String?, blocks: [[String: Any]], at moment: Date) -> [Said] {
        var said: [Said] = []
        if messageID == nil || messageID != heldID {
            said += release(as: .last)
            heldID = messageID
        }
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                if let text = block["text"] as? String { held.append((text, moment)) }
            case "thinking" where Self.isNarration(block):
                if let text = block["thinking"] as? String { held.append((text, moment)) }
            case "tool_use":
                said += release(as: .between)
            default:
                continue
            }
        }
        return said
    }

    /// Ends the turn: the texts held go as `last` when a `Stop` carried the
    /// last of them, and as `unanswered` when none will.
    mutating func end(answered: Bool) -> [Said] {
        let said = release(as: answered ? .last : .unanswered)
        heldID = nil
        return said
    }

    /// Whether a `thinking` block holds the agent's words to the owner
    /// rather than its thoughts: its signature, Base64 of a message whose
    /// head names the block's kind, names `narration` (a thought's names
    /// `thinking`, and its words stay out of the file).
    static func isNarration(_ block: [String: Any]) -> Bool {
        guard let signature = block["signature"] as? String,
              let head = Data(base64Encoded: String(signature.prefix(signatureHead))) else { return false }
        return head.firstRange(of: narrationMark) != nil
    }

    /// How many characters of a signature hold its head: 48 bytes.
    static let signatureHead = 64
    private static let narrationMark = Data("narration".utf8)

    private mutating func release(as kind: Said.Kind) -> [Said] {
        let said = held.map { Said(kind: kind, text: $0.text, at: $0.at) }
        held = []
        return said
    }
}
