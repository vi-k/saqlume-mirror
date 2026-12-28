import Foundation

/// What codex asked the owner at once while its turn goes on
/// (`request_user_input_async`): the questions of one call, as its event
/// gives them (task 518). Kept with the question's entry in the session's
/// conversation (`ConversationEntry.ask`).
struct CodexAsk: Codable, Equatable, Sendable {
    struct Question: Codable, Equatable, Sendable {
        let title: String
        let options: [String]
    }

    /// The id of the event's item, which codex makes each question's name of
    /// ([name]).
    let id: String
    let questions: [Question]

    /// The most questions of a call kept, and the most options of one: past
    /// them codex's own window shows no more options either (0.180.0).
    static let most = 32
    static let mostOptions = 32
    /// The longest an option is, in bytes: codex's window leaves a longer
    /// one out.
    static let longestOption = 512

    /// The questions of an item of codex's log, its `questions`; nil with no
    /// id, as an older history's event has none, or no question.
    init?(item id: Any?, questions: Any?) {
        guard let id = id as? String, !id.isEmpty, id.utf8.count <= 256, let given = questions as? [Any] else {
            return nil
        }
        var read: [Question] = []
        for case let question as [String: Any] in given.prefix(Self.most) {
            guard let title = question["title"] as? String else { continue }
            let options = (question["options"] as? [Any] ?? []).prefix(Self.mostOptions).compactMap { $0 as? String }
                .filter { $0.utf8.count <= Self.longestOption && !Self.isBlank($0) }
            read.append(Question(title: String(title.prefix(PickerQuestion.longestText)), options: options))
        }
        // A place in the list is a part of the name: one unread moves the rest.
        guard !read.isEmpty, read.count == min(given.count, Self.most) else { return nil }
        self.id = id
        self.questions = read
    }

    init(id: String, questions: [Question]) {
        self.id = id
        self.questions = questions
    }

    /// What codex knows question [place] by (`questionItemId`): the JSON of
    /// the tool, the item and the place, as serde writes it.
    func name(_ place: Int) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let id = (try? encoder.encode(self.id)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return "[\"request_user_input_async\",\(id),\(place)]"
    }

    /// The questions [answered] does not name, neither by its own name nor,
    /// as an older codex answered, by the item's.
    func open(besides answered: Set<String>) -> [Int] {
        guard !answered.contains(id) else { return [] }
        return questions.indices.filter { !Self.isBlank(questions[$0].title) && !answered.contains(name($0)) }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// The questions of one call of codex's still open, for the window to show
/// and answer: as a picker's ([PendingPicker]), with the names codex takes
/// the answers by.
struct PendingCodexQuestion: Codable, Equatable, Sendable {
    /// The item and the places still open: another once a part is answered.
    let id: String
    let sessionID: String
    let since: Date
    let questions: [PickerQuestion]
    let names: [String]

    /// The most bytes of questions a row carries, the latest of them: far
    /// more than a turn asks, and a quarter of the longest answer the window
    /// reads (1 MiB). A cap on their number hid the first of nine (the
    /// review of task 518, finding 8).
    static let mostBytes = 256 * 1024

    /// The latest of [asked] that fit in ``mostBytes``, the first first.
    static func fitting(_ asked: [PendingCodexQuestion]) -> [PendingCodexQuestion] {
        var left = mostBytes
        return Array(asked.reversed().prefix { each in
            left -= each.bytes
            return left >= 0
        }.reversed())
    }

    private var bytes: Int {
        names.reduce(0) { $0 + $1.utf8.count } + questions.reduce(0) { sum, question in
            sum + question.question.utf8.count + question.options.reduce(0) { $0 + $1.label.utf8.count }
        }
    }

    init?(_ ask: CodexAsk, sessionID: String, at moment: Date, answered: Set<String>) {
        let open = ask.open(besides: answered)
        guard !open.isEmpty else { return nil }
        id = ask.id + ":" + open.map(String.init).joined(separator: ",")
        self.sessionID = sessionID
        // The book's file keeps whole seconds alone: the same before and
        // after the helper's restart, or the card's draft is another's.
        since = Date(timeIntervalSince1970: floor(moment.timeIntervalSince1970))
        questions = open.map { place in
            PickerQuestion(
                question: ask.questions[place].title, header: nil,
                options: ask.questions[place].options.map { PickerOption(label: $0, description: nil) },
                multiSelect: false)
        }
        names = open.map(ask.name)
    }
}

/// The owner's answers to codex's questions, as the message codex's window
/// and Saqlume's send them in (`async_question_reply.rs`, 0.180.0): a tag of
/// its own round a JSON of the answers. Codex's hook gives the message whole.
struct CodexQuestionReply: Equatable, Sendable {
    struct Answer: Equatable, Sendable {
        let name: String
        let question: String
        let answer: String
    }

    let answers: [Answer]

    static let tag = "send_user_message_question_reply"

    /// The answers of [text], or nil when it is no whole envelope of them.
    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // What an editor puts before the message, as codex reads it.
        if text.hasPrefix("# Context from my IDE setup:\n"),
           let asked = text.range(of: "\n## My request for Codex:\n", options: .backwards) {
            text = text[asked.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let open = "<\(Self.tag)>", close = "</\(Self.tag)>"
        guard text.hasPrefix(open), text.hasSuffix(close), text.count >= open.count + close.count,
              let json = try? JSONSerialization.jsonObject(
                  with: Data(text.dropFirst(open.count).dropLast(close.count).utf8)) else { return nil }
        let given = json as? [Any] ?? [json]
        let read = given.compactMap { each -> Answer? in
            guard let each = each as? [String: Any], let name = each["questionItemId"] as? String,
                  let question = each["question"] as? String, let answer = each["answer"] as? String
            else { return nil }
            return Answer(name: name, question: question, answer: answer)
        }
        guard read.count == given.count, Self.areNames(read.map(\.name)),
              read.allSatisfy({ SessionSummary.line($0.question) != nil }) else { return nil }
        answers = read
    }

    /// Whether [names] may be what a reply names its questions by: some, no
    /// more than codex asks at once by far, none longer than its reply takes.
    static func areNames(_ names: [String]) -> Bool {
        (1...most).contains(names.count) && names.allSatisfy { (1...512).contains($0.utf8.count) }
    }

    private static let most = 128
}
