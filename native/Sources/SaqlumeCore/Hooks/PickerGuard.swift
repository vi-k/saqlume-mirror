#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Dispatch
import Foundation

/// The helper asked, synchronously, for the owner's answers to a picker:
/// `request` is the payload of `ask_picker`. The answer is the route's
/// payload, or `nil` for no helper, a refusal, a broken line or a bridge
/// whose agent went away: each of them leaves the picker to the terminal.
protocol PickerGuardLine: Sendable {
    func answers(_ request: [String: JSONValue]) -> JSONValue?
}

/// The guard of Claude Code's picker (`AskUserQuestion`): the picker's
/// questions go to the helper, which shows them in the session's
/// conversation in the window, and the owner's answers there come back to
/// Claude Code as the picker's own. The owner's word of 2026-12-02, «можем мы
/// ловить вопросы пикера с вариантами ответов и показывать сами в Беседе?»,
/// then «заведи задачу: показ и ответ пикера в беседе». See
/// `docs/records/2026-12-02-picker-in-conversation-design.md` and
/// `docs/records/2026-12-02-picker-hook-answer-report.md`.
///
/// It stands on the same line as the device and stop guards (`--guard`), in
/// a group of its own on `PermissionRequest` behind `AskUserQuestion`,
/// synchronous and with a day's timeout: the picker in the terminal stays
/// live beside it, the first answer wins, and Claude Code takes the hook
/// away when the owner presses Esc. The answer is the shape Claude Code
/// 2.1.334 reads: `allow` with the call's own input and `answers`, keyed by
/// each question's text. The owner's Esc on the card in the window is
/// `deny` with `interrupt`, which Claude Code's documentation of
/// `PermissionRequest` says stops Claude: the question taken back from the
/// session as Esc in the terminal takes it (the owner's task 209). Nothing
/// here fails the hook: every doubt is silence, and silence leaves the
/// picker to the terminal.
struct PickerGuard: Sendable {
    let line: any PickerGuardLine

    /// The process asking, for the helper to let the picker go when it
    /// exits.
    var pid: Int32 = getpid()

    /// When the guard asked: its process's start, as the kernel keeps it,
    /// the clock only when the kernel does not say. A helper restarted
    /// under it lets go at once a picker its session's events let go since
    /// (`PickerDesk`). Not the moment the bridge came up to ask: a bridge
    /// slow to start would ask as of after the owner answered in the
    /// terminal, and the helper would show a picker its `PostToolUse`
    /// already let go (`tool/picker_model`, world late).
    var startedAt: @Sendable () -> Date = {
        SystemServices.processStarts().startTime(of: getpid())?.date ?? Date()
    }

    /// The event and the tool the guard stands on.
    static let event = "PermissionRequest"
    static let tool = "AskUserQuestion"

    /// Whether [input] is the picker's permission request: then no other
    /// guard has a word to say on it.
    static func isPicker(vendor: AgentVendor, input: Data) -> Bool {
        call(vendor: vendor, input: input) != nil
    }

    /// What the turn is told when the owner pressed Esc on the picker's card
    /// in the window. Esc in the terminal tells the session it was rejected
    /// and to stop and wait for the user (the owner's probe of 2026-12-10,
    /// 13:43); this says the same in the window's words, for a Claude Code
    /// that shows it with `interrupt`.
    static let declinedMessage = "The owner dismissed this question in Saqlume's window without answering. "
        + "STOP what you are doing and wait for the owner to tell you how to proceed."

    /// The answer for Claude Code, or `nil` for a payload that is not the
    /// picker of a session, a picker the window cannot show, or one the
    /// owner neither answered nor dismissed in the window.
    func answer(vendor: AgentVendor, input: Data) -> Data? {
        guard let call = Self.call(vendor: vendor, input: input),
              let picked = Self.questions(of: call.toolInput)
        else { return nil }
        let request: [String: JSONValue] = [
            "vendor": .string(vendor.rawValue),
            "session_id": .string(call.sessionID),
            "pid": .number(Double(pid)),
            "asked_at": .string(ProtocolCodec.wireMoment(startedAt())),
            "questions": .array(picked.cleaned.map(Self.wire)),
        ]
        guard (try? HelperRouteRequest.decode(kind: .askPicker, payload: request)) != nil,
              case let .object(reply)? = line.answers(request)
        else { return nil }
        if reply["declined"] == .bool(true) { return Self.declined() }
        guard case let .array(said)? = reply["answers"], said.count == picked.texts.count else { return nil }
        // A question the owner left unanswered (`null`) is left out, as
        // Claude Code's own picker leaves it when «Submit» is sent without
        // it: none answered, the session reads «The user did not answer the
        // questions.» (the owner's probe of 2026-12-10, 14:01).
        var answers: [String: JSONValue] = [:]
        for (index, word) in said.enumerated() where word != .null {
            guard case let .string(word) = word,
                  !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            answers[picked.texts[index]] = .string(Self.asked(
                word, options: picked.labels[index], ownAfter: picked.cleaned[index].multiSelect
            ))
        }
        var input = call.toolInput
        input["answers"] = .object(answers)
        return Self.allow(input)
    }

    /// What Claude Code is told: the call allowed with [input] in place of
    /// its own, and a newline.
    static func allow(_ input: [String: JSONValue]) -> Data? {
        output(["behavior": .string("allow"), "updatedInput": .object(input)])
    }

    /// What Claude Code is told for the owner's Esc in the window: the call
    /// denied and the turn stopped, and a newline.
    static func declined() -> Data? {
        output([
            "behavior": .string("deny"),
            "message": .string(declinedMessage),
            "interrupt": .bool(true),
        ])
    }

    private static func output(_ decision: [String: JSONValue]) -> Data? {
        let output: JSONValue = .object([
            "hookSpecificOutput": .object([
                "hookEventName": .string(event),
                "decision": .object(decision),
            ]),
        ])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(output) else { return nil }
        data.append(0x0A)
        return data
    }

    // MARK: - Reading

    struct Call {
        let sessionID: String
        let toolInput: [String: JSONValue]
    }

    /// The picker's permission request of a Claude Code session itself: a
    /// subagent's has no row of its own to show it on, and its end would
    /// not let it go.
    static func call(vendor: AgentVendor, input: Data) -> Call? {
        guard vendor == .claude,
              let request = try? JSONDecoder().decode(Request.self, from: input),
              request.hookEventName == event, request.toolName == tool,
              request.agentID == nil,
              let sessionID = request.sessionID, !sessionID.isEmpty,
              let toolInput = request.toolInput
        else { return nil }
        return Call(sessionID: sessionID, toolInput: toolInput)
    }

    /// One question's options, each label as the window shows it and as
    /// Claude Code asked it.
    typealias Labels = [(shown: String, asked: String)]

    /// The questions as the window shows them, each one's text as Claude
    /// Code asked it, which keys its answer, and its labels both ways.
    /// `nil` for a picker the window cannot show: no questions, too many, a
    /// question or a label that is nothing once cleaned, or two questions
    /// of the same text.
    static func questions(
        of input: [String: JSONValue]
    ) -> (cleaned: [PickerQuestion], texts: [String], labels: [Labels])? {
        guard case let .array(questions)? = input["questions"],
              (1...PickerQuestion.most).contains(questions.count)
        else { return nil }
        var cleaned: [PickerQuestion] = []
        var texts: [String] = []
        var labels: [Labels] = []
        for question in questions {
            guard case let .object(question) = question,
                  case let .string(text)? = question["question"],
                  let said = SessionSummary.answerText(text).map({ clip($0, PickerQuestion.longestText) }),
                  case let .array(options)? = question["options"],
                  options.count <= PickerQuestion.mostOptions,
                  !texts.contains(text)
            else { return nil }
            var kept: [PickerOption] = []
            var named: Labels = []
            for option in options {
                guard case let .object(option) = option,
                      case let .string(label)? = option["label"],
                      let name = SessionSummary.line(label).map({ clip($0, PickerQuestion.longestName) })
                else { return nil }
                kept.append(PickerOption(label: name, description: description(option["description"])))
                named.append((name, label))
            }
            var multiSelect = false
            if case let .bool(flag)? = question["multiSelect"] { multiSelect = flag }
            var header: String?
            if case let .string(name)? = question["header"] {
                header = SessionSummary.line(name).map { clip($0, PickerQuestion.longestName) }
            }
            cleaned.append(PickerQuestion(question: said, header: header, options: kept, multiSelect: multiSelect))
            texts.append(text)
            labels.append(named)
        }
        return (cleaned, texts, labels)
    }

    /// The owner's [word] as Claude Code reads it: an option the card
    /// sent — one, or several in their order joined as the card joins them
    /// — goes back under the label Claude Code asked with, its lines and
    /// spaces as they were; his own words go as he typed them. With
    /// [ownAfter], a question of several choices, his own words may follow
    /// the options marked, joined the same way: «в вопросе, где несколько
    /// вариантов, все варианты стираются, когда я пишу свой вариант. так
    /// не должно быть» (the owner, 2026-12-10). The longest run of options
    /// that starts the word goes back as asked, the words after it as typed.
    static func asked(_ word: String, options: Labels, ownAfter: Bool = false) -> String {
        if let one = options.first(where: { $0.shown == word }) { return one.asked }
        guard word.contains(", ") else { return word }
        var lead: (shown: Int, asked: String)?
        for mask in 1..<(1 << options.count) {
            let picked = options.indices.filter { mask & (1 << $0) != 0 }
            let shown = picked.map { options[$0].shown }.joined(separator: ", ")
            let asked = picked.map { options[$0].asked }.joined(separator: ", ")
            if picked.count > 1, shown == word { return asked }
            guard ownAfter, word.hasPrefix(shown + ", "), shown.count > (lead?.shown ?? -1) else { continue }
            lead = (shown.count, asked)
        }
        guard let lead else { return word }
        return lead.asked + word.dropFirst(lead.shown)
    }

    private static func description(_ value: JSONValue?) -> String? {
        guard case let .string(text)? = value else { return nil }
        return SessionSummary.answerText(text).map { clip($0, PickerQuestion.longestText) }
    }

    /// [text] cut to [longest] characters, an ellipsis in place of the rest.
    static func clip(_ text: String, _ longest: Int) -> String {
        guard text.count > longest else { return text }
        return text.prefix(longest - 1).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// A question as `ask_picker` takes it.
    private static func wire(_ question: PickerQuestion) -> JSONValue {
        var object: [String: JSONValue] = [
            "question": .string(question.question),
            "multi_select": .bool(question.multiSelect),
            "options": .array(question.options.map { option in
                var object: [String: JSONValue] = ["label": .string(option.label)]
                if let description = option.description { object["description"] = .string(description) }
                return .object(object)
            }),
        ]
        if let header = question.header { object["header"] = .string(header) }
        return .object(object)
    }

    /// The fields of the request read here; the rest is ignored.
    private struct Request: Decodable {
        let hookEventName: String?
        let toolName: String?
        let sessionID: String?
        let agentID: String?
        let toolInput: [String: JSONValue]?

        enum CodingKeys: String, CodingKey {
            case hookEventName = "hook_event_name"
            case toolName = "tool_name"
            case sessionID = "session_id"
            case agentID = "agent_id"
            case toolInput = "tool_input"
        }
    }
}

/// The picker guard's line to the helper's socket: `UnixSocketHelperLine`
/// on a thread of its own, waited for as long as the hook lives. The
/// calling thread looks at its parent each second: Claude Code may take the
/// hook away by ending only the shell it started the bridge in, and a
/// bridge left behind would hold the picker in the window for a day.
struct UnixSocketPickerGuardLine: PickerGuardLine {
    /// How long the guard waits for the owner: the hook's own timeout
    /// (`ClaudeHookAdapter.questionGuardTimeout`).
    static let patience: Duration = .seconds(ClaudeHookAdapter.questionGuardTimeout)

    /// How long the guard waits before it asks again.
    static let pause: Duration = .seconds(1)

    private let line: UnixSocketHelperLine
    private let patience: Duration
    private let route: String
    private let waitsForHelper: Bool

    /// The bridge's parent when the line was made.
    private let parent = getppid()

    /// [route] is the question's: `ask_picker`, or `ask_permission` for the
    /// permission guard (`PermissionGuard`). Without [waitsForHelper] a
    /// helper away at the first ask ends it: the question is the terminal's,
    /// and a session without Saqlume does not wait on it.
    init(
        socketURL: URL,
        route: String = "ask_picker",
        waitsForHelper: Bool = true,
        patience: Duration = Self.patience
    ) {
        line = UnixSocketHelperLine(socketURL: socketURL, client: "saqlume-hook")
        self.patience = patience
        self.route = route
        self.waitsForHelper = waitsForHelper
    }

    /// Asks again, a second apart, while the helper is away or answers that
    /// it stopped waiting for its own sake (`again`): a helper restarted
    /// under a waiting picker took its card from the window, «через
    /// несколько секунд пикер в беседе пропал, хотя в консоли он остался»
    /// (the owner, 2026-12-02). A refusal, a picker let go and the end of
    /// patience end it.
    func answers(_ request: [String: JSONValue]) -> JSONValue? {
        let line = line
        let patience = patience
        let route = route
        let waitsForHelper = waitsForHelper
        return Self.whileParentLives(parent) {
            Self.ask(line, request, route: route, waitsForHelper: waitsForHelper, patience: patience)
        }
    }

    /// [work]'s answer, waited for while the bridge's parent is [parent];
    /// none once it is not, looked at each [interval]. A parent that died
    /// before the line was made is none too: launchd (pid 1) takes in its
    /// orphan, and the line would wait on launchd for a day.
    static func whileParentLives(
        _ parent: pid_t,
        current: () -> pid_t = { getppid() },
        every interval: DispatchTimeInterval = .seconds(1),
        _ work: @escaping @Sendable () -> JSONValue?
    ) -> JSONValue? {
        let gone = { (now: pid_t) in now != parent || now == 1 }
        guard !gone(current()) else { return nil }
        let answer = PickerBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            answer.set(work())
            done.signal()
        }
        while done.wait(timeout: .now() + interval) == .timedOut {
            guard !gone(current()) else { return nil }
        }
        return answer.value
    }

    /// [request] asked on [route] until an answer, a refusal or the end of
    /// [patience]; again after a pause while the helper is away or answers
    /// `again`. Without [waitsForHelper], a helper away before any held the
    /// question ends it at once.
    static func ask(
        _ line: some PickerAskingLine,
        _ request: [String: JSONValue],
        route: String = "ask_picker",
        waitsForHelper: Bool = true,
        patience: Duration,
        pause: Duration = Self.pause,
        clock: ContinuousClock = ContinuousClock()
    ) -> JSONValue? {
        let deadline = clock.now + patience
        // Once a helper held the question, its restart is waited for.
        var waits = waitsForHelper
        while true {
            let left = deadline - clock.now
            guard left > .zero else { return nil }
            do {
                let answer = try line.askBlocking(route, request, patience: left)
                guard case let .object(payload) = answer, payload["again"] == .bool(true) else { return answer }
                waits = true
            } catch let error as HelperLineError {
                switch error {
                case .noHelper, .unreachable: if !waits { return nil }
                case .timedOut: return nil
                }
            } catch {
                return nil
            }
            Thread.sleep(forTimeInterval: Double(pause.components.seconds) + Double(pause.components.attoseconds) / 1e18)
        }
    }
}

/// What the guard asks the helper over: `UnixSocketHelperLine`, or a
/// stand-in in the tests.
protocol PickerAskingLine: Sendable {
    func askBlocking(_ route: String, _ arguments: [String: JSONValue], patience: Duration) throws -> JSONValue
}

extension UnixSocketHelperLine: PickerAskingLine {}

/// The worker's answer, handed across threads under a lock.
private final class PickerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: JSONValue?

    var value: JSONValue? { lock.withLock { stored } }

    func set(_ value: JSONValue?) {
        lock.withLock { stored = value }
    }
}
