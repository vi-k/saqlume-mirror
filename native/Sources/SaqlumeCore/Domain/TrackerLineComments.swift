import Foundation

/// The owner's comments on the lines a task changed (task 382), as
/// `line-comments.json` in the task's folder keeps them: the packets they
/// were sent in, each comment with its place, and the words said under it.
/// What the owner has not sent is the window's own and is not here. A key
/// the file has that is not read stays as it is.
///
/// Its words reach a session by the entry the packet makes in the feed
/// (`entry`), which the header's `packets` names: such an entry decides
/// nothing, whatever stands in it (`TrackerDocument.isPacket`).
struct TrackerLineComments: Equatable, Sendable {
    static let file = "line-comments.json"
    static let version = 1

    /// The longest words of a comment, and of a packet, in characters.
    static let longestWords = 10_000
    /// The most lines of code a comment is sent with, the line that says how
    /// many were left out among them, and the longest of them: the window
    /// cuts them so, and the sign and the mark of a cut are beside.
    static let mostCode = 61
    static let longestCode = 402
    /// The most comments of a packet.
    static let mostComments = 200
    /// The longest entry of a packet, in bytes: a session is answered with
    /// the whole feed on one line of the socket.
    static let longestEntry = 200 * 1024

    private var raw: [String: JSONValue]
    var packets: [Packet]
    var comments: [Comment]

    init() {
        raw = [:]
        packets = []
        comments = []
    }

    /// The file's [data]; nil for one that is not such a file, or of a later
    /// version.
    init?(_ data: Data) {
        guard case let .object(raw)? = try? JSONDecoder().decode(JSONValue.self, from: data),
              raw["version"]?.whole == Self.version,
              case let .array(packets)? = raw["packets"], case let .array(comments)? = raw["comments"]
        else { return nil }
        self.raw = raw
        self.packets = packets.compactMap(Packet.init)
        self.comments = comments.compactMap(Comment.init)
        guard self.packets.count == packets.count, self.comments.count == comments.count else { return nil }
    }

    /// It is there and cannot be read.
    struct Unread: Error {}

    /// The comments kept in the folder at [path], none when it has no file
    /// of them.
    static func read(in path: String) throws -> TrackerLineComments? {
        var info = stat()
        guard lstat(path + "/" + file, &info) == 0 else {
            guard errno == ENOENT else { throw Unread() }
            return nil
        }
        guard info.st_mode & S_IFMT == S_IFREG, let data = FileManager.default.contents(atPath: path + "/" + file),
              let comments = TrackerLineComments(data)
        else { throw Unread() }
        return comments
    }

    var json: JSONValue {
        .object(raw.merging([
            "version": .number(Double(Self.version)), "packets": .array(packets.map(\.json)),
            "comments": .array(comments.map(\.json)),
        ]) { $1 })
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(json) + Data("\n".utf8)
    }

    struct Packet: Equatable, Sendable {
        private var raw: [String: JSONValue] = [:]
        let number: Int
        /// The window's own, given before it was sent: the same again is the
        /// same packet.
        let id: String
        let at: Int
        let words: String
        /// The stage the task was at, by its key, and whether the owner
        /// returned the task with it.
        let stage: String?
        let returned: Bool
        /// When it reached the session, of one sent about the changes of a
        /// session: a task's is in its feed.
        var delivered: Int?
        /// The notice of it that waits for the session (`LeaseNoticeBox`),
        /// and the process of the session it was sent to.
        var notice: String?
        var process: ProcessIdentity?

        init(number: Int, id: String, at: Int, words: String, stage: String?, returned: Bool) {
            self.number = number
            self.id = id
            self.at = at
            self.words = words
            self.stage = stage
            self.returned = returned
        }

        fileprivate init?(_ json: JSONValue) {
            guard case let .object(raw) = json, let number = raw["number"]?.whole, number > 0,
                  case let .string(id)? = raw["id"], let at = raw["at"]?.whole
            else { return nil }
            self.init(
                number: number, id: id, at: at, words: raw["words"]?.words ?? "", stage: raw["stage"]?.words,
                returned: raw["returned"] == .bool(true))
            delivered = raw["delivered"]?.whole
            notice = raw["notice"]?.words
            if case let .object(process)? = raw["process"], let pid = process["pid"]?.whole.flatMap(Int32.init(exactly:)),
               let start = process["start_time"]?.whole.flatMap(UInt64.init(exactly:)) {
                self.process = ProcessIdentity(pid: pid, startTime: start, uid: getuid())
            }
            self.raw = raw
        }

        fileprivate var json: JSONValue {
            var fields = raw
            fields["number"] = .number(Double(number))
            fields["id"] = .string(id)
            fields["at"] = .number(Double(at))
            fields["words"] = words.isEmpty ? nil : .string(words)
            fields["stage"] = stage.map(JSONValue.string)
            fields["returned"] = returned ? .bool(true) : nil
            fields["delivered"] = delivered.map { .number(Double($0)) }
            fields["notice"] = notice.map(JSONValue.string)
            fields["process"] = process.map {
                .object(["pid": .number(Double($0.pid)), "start_time": .number(Double($0.startTime))])
            }
            return .object(fields)
        }
    }

    struct Comment: Equatable, Sendable {
        private var raw: [String: JSONValue] = [:]
        let number: Int
        let id: String
        let place: TrackerLinePlace
        var thread: [Said]
        var closed: Bool

        init(number: Int, id: String, place: TrackerLinePlace, thread: [Said], closed: Bool = false) {
            self.number = number
            self.id = id
            self.place = place
            self.thread = thread
            self.closed = closed
        }

        fileprivate init?(_ json: JSONValue) {
            guard case let .object(raw) = json, let number = raw["number"]?.whole, number > 0,
                  case let .string(id)? = raw["id"], let place = raw["place"].flatMap(TrackerLinePlace.init),
                  case let .array(thread)? = raw["thread"]
            else { return nil }
            let said = thread.compactMap(Said.init)
            guard said.count == thread.count else { return nil }
            self.init(number: number, id: id, place: place, thread: said, closed: raw["closed"] == .bool(true))
            self.raw = raw
        }

        fileprivate var json: JSONValue {
            var fields = raw
            fields["number"] = .number(Double(number))
            fields["id"] = .string(id)
            fields["place"] = place.json
            fields["thread"] = .array(thread.map(\.json))
            fields["closed"] = closed ? .bool(true) : nil
            return .object(fields)
        }

        /// The last packet with the owner's words on it.
        var asked: Int { thread.last { $0.answer == nil }?.packet ?? 0 }

        /// Whether a session that had read all the owner said on it has
        /// answered.
        var isAnswered: Bool { thread.contains { $0.answer != nil && $0.packet >= asked } }

        /// All the owner said on it, of the packets after [packet].
        func words(after packet: Int = 0) -> String {
            thread.filter { $0.answer == nil && $0.packet > packet }.map(\.text).joined(separator: "\n\n")
        }

        /// Whether it waits for a session's answer.
        var isDue: Bool { !closed && !isAnswered }
    }

    /// What was said under a comment: the owner's words of a packet, or a
    /// session's answer to all of them up to that packet.
    struct Said: Equatable, Sendable {
        struct Answer: Equatable, Sendable {
            let at: Int
            let by: String
            let fixed: Bool
        }

        private var raw: [String: JSONValue] = [:]
        let packet: Int
        let text: String
        let answer: Answer?

        init(packet: Int, text: String, answer: Answer? = nil) {
            self.packet = packet
            self.text = text
            self.answer = answer
        }

        fileprivate init?(_ json: JSONValue) {
            guard case let .object(raw) = json, let packet = raw["packet"]?.whole else { return nil }
            var answer: Answer?
            if case let .string(by)? = raw["by"] {
                guard let at = raw["at"]?.whole, case let .bool(fixed)? = raw["fixed"] else { return nil }
                answer = Answer(at: at, by: by, fixed: fixed)
            }
            self.init(packet: packet, text: raw["text"]?.words ?? "", answer: answer)
            self.raw = raw
        }

        fileprivate var json: JSONValue {
            var fields = raw
            fields["packet"] = .number(Double(packet))
            fields["text"] = text.isEmpty ? nil : .string(text)
            if let answer {
                fields["at"] = .number(Double(answer.at))
                fields["by"] = .string(answer.by)
                fields["fixed"] = .bool(answer.fixed)
            }
            return .object(fields)
        }
    }
}

/// Where a comment on a task's changes was put: the file, and its lines in
/// texts that never change. Where they are in another text of the file is
/// the window's to find.
struct TrackerLinePlace: Equatable, Sendable {
    /// Lines [from] to [to] of the text whose blob is [blob].
    struct Lines: Equatable, Sendable {
        let blob: String
        let from: Int
        let to: Int
    }

    private var raw: [String: JSONValue] = [:]
    /// The path, `task:` before the name of a document of the task.
    let file: String
    /// The lines as each side has them; none for a comment on the file.
    var old: Lines?
    var now: Lines?
    /// The lines as the owner saw them, each with its sign first.
    var code: [String] = []
    /// Seconds since the epoch.
    let at: Int
    /// The boundaries of the part of the work it was put in.
    var from: Int?
    var to: Int?
    var uncommitted = false

    init(file: String, at: Int) {
        self.file = file
        self.at = at
    }

    init?(_ json: JSONValue) {
        guard case let .object(raw) = json, case let .string(file)? = raw["file"], !file.isEmpty,
              let at = raw["at"]?.whole
        else { return nil }
        self.init(file: file, at: at)
        self.raw = raw
        if case let .object(sides)? = raw["lines"] {
            func side(_ key: String) -> Lines? {
                guard case let .object(side)? = sides[key], case let .string(blob)? = side["blob"], !blob.isEmpty,
                      let from = side["from"]?.whole, let to = side["to"]?.whole, from > 0, to >= from
                else { return nil }
                return Lines(blob: blob, from: from, to: to)
            }
            old = side("old")
            now = side("new")
            guard old != nil || now != nil else { return nil }
        }
        if case let .array(lines)? = raw["code"] { code = lines.compactMap(\.words) }
        from = raw["from"]?.whole
        to = raw["to"]?.whole
        uncommitted = raw["uncommitted"] == .bool(true)
    }

    var json: JSONValue {
        func side(_ lines: Lines) -> JSONValue {
            .object([
                "blob": .string(lines.blob), "from": .number(Double(lines.from)), "to": .number(Double(lines.to)),
            ])
        }
        var fields = raw
        fields["file"] = .string(file)
        fields["at"] = .number(Double(at))
        if old != nil || now != nil {
            var sides: [String: JSONValue] = [:]
            sides["old"] = old.map(side)
            sides["new"] = now.map(side)
            fields["lines"] = .object(sides)
        }
        fields["code"] = code.isEmpty ? nil : .array(code.map(JSONValue.string))
        fields["from"] = from.map { .number(Double($0)) }
        fields["to"] = to.map { .number(Double($0)) }
        fields["uncommitted"] = uncommitted ? .bool(true) : nil
        return .object(fields)
    }

    /// The file and the lines as an entry of the feed names them: the new
    /// side's, the old one's when all of them were removed.
    var said: String {
        let document = file.hasPrefix("task:")
        // A name may have a line break, a heading may not.
        let path = (document ? String(file.dropFirst("task:".count)) : file)
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        let name = TrackerLineComments.code(path)
        return (document ? name + " of the task" : name) + " · " + linesSaid
    }

    var linesSaid: String {
        guard let lines = now ?? old else { return "the whole file" }
        return (now == nil ? "old " : "")
            + (lines.from == lines.to ? "line \(lines.from)" : "lines \(lines.from)–\(lines.to)")
    }
}

/// What the owner sends from the window: new comments, and words added to
/// ones sent before.
struct TrackerLinePacket: Equatable, Sendable {
    enum What: Equatable, Sendable {
        case new(id: String, place: TrackerLinePlace)
        case more(comment: Int)
    }

    struct Words: Equatable, Sendable {
        let what: What
        let text: String
    }

    let id: String
    /// Said of all of them.
    let words: String
    let comments: [Words]

    /// How many of the first comments make a packet that [fits].
    func fitting(_ fits: (TrackerLinePacket) -> Bool) -> Int {
        var low = 0, high = comments.count
        while low < high {
            let middle = (low + high + 1) / 2
            if fits(TrackerLinePacket(id: id, words: words, comments: Array(comments.prefix(middle)))) {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }
}

/// What a session answers one of the owner's comments with: that it is done,
/// or why not. [packet] is the last one whose words on it the session read.
struct TrackerCommentAnswer: Equatable, Sendable {
    let comment: Int
    let packet: Int
    let fixed: Bool
    let text: String
}

extension TrackerLineComments {
    /// The packet the window sent as [id], when it is here already.
    func packet(_ id: String) -> Packet? { packets.first { $0.id == id } }

    func comment(_ number: Int) -> Comment? { comments.first { $0.number == number } }

    /// Takes [packet] in with the next number, its new comments with theirs.
    /// One added to is open again: the owner has more to say on it. A
    /// comment whose `id` is here already, sent in a packet of another `id`,
    /// takes the words as added. False when it adds to a comment there is
    /// not; nothing is changed then.
    mutating func add(_ packet: TrackerLinePacket, at: Int, stage: String?, returned: Bool) -> Packet? {
        let taken = Packet(
            number: (packets.map(\.number).max() ?? 0) + 1, id: packet.id, at: at, words: packet.words, stage: stage,
            returned: returned)
        var after = self
        for one in packet.comments {
            let said = Said(packet: taken.number, text: one.text)
            let place: Int?
            switch one.what {
            case let .more(number):
                guard let found = after.comments.firstIndex(where: { $0.number == number }) else { return nil }
                place = found
            case let .new(id, _):
                place = after.comments.firstIndex { $0.id == id }
            }
            if let place {
                after.comments[place].thread.append(said)
                after.comments[place].closed = false
            } else if case let .new(id, at) = one.what {
                after.comments.append(
                    Comment(number: (after.comments.map(\.number).max() ?? 0) + 1, id: id, place: at, thread: [said]))
            }
        }
        after.packets.append(taken)
        self = after
        return taken
    }

    /// Takes a session's [answers] in, each under its comment: all of them or,
    /// when one names a comment there is not, none, and that number comes
    /// back. The same answer again, sent once more by a session that did not
    /// hear of the first, is left out.
    mutating func answer(_ answers: [TrackerCommentAnswer], at: Int, by: String) -> Int? {
        var after = comments
        for one in answers {
            guard let place = after.firstIndex(where: { $0.number == one.comment }) else { return one.comment }
            // Of a packet yet to come a session has read nothing.
            let read = min(one.packet, after[place].asked)
            let last = after[place].thread.last
            if last?.packet == read, last?.text == one.text, last?.answer?.fixed == one.fixed, last?.answer?.by == by {
                continue
            }
            after[place].thread.append(
                Said(packet: read, text: one.text, answer: Said.Answer(at: at, by: by, fixed: one.fixed)))
        }
        comments = after
        return nil
    }

    /// Whether [answers] have one to words of packet [number].
    func isAnswered(packet number: Int, by answers: [TrackerCommentAnswer]) -> Bool {
        said(in: number).contains { said in
            answers.contains { $0.comment == said.comment.number && $0.packet >= number }
        }
    }

    /// The comments waiting for a session's answer; those of packet [number]
    /// alone when given.
    func due(in number: Int? = nil) -> [Comment] {
        comments.filter { comment in
            comment.isDue
                && (number == nil || comment.thread.contains { $0.answer == nil && $0.packet == number })
        }
    }

    /// The comments with words of packet [number], in their order, each with
    /// those words and whether they were added to ones before.
    func said(in number: Int) -> [(comment: Comment, text: String, more: Bool)] {
        comments.compactMap { comment in
            let places = comment.thread.indices.filter {
                comment.thread[$0].answer == nil && comment.thread[$0].packet == number
            }
            guard let first = places.first else { return nil }
            return (comment, places.map { comment.thread[$0].text }.joined(separator: "\n\n"), first > 0)
        }
    }

    /// The owner's entry of packet [number] for the feed: what a session
    /// reads. [starts] names the boundaries of the task's work by their
    /// numbers, for the part a comment was put in; [head] stands in the
    /// place of its first line.
    func entry(of number: Int, starts: [Int: String] = [:], head: String? = nil) -> String {
        let said = said(in: number)
        let count = said.count == 1 ? "1 comment" : "\(said.count) comments"
        var parts = [
            head
                ?? "\(count) on the changes, packet \(number). Answer \(said.count == 1 ? "it" : "each") with "
                + "answer_comments."
        ]
        if let words = packets.first(where: { $0.number == number })?.words, !words.isEmpty { parts.append(words) }
        for (comment, text, more) in said {
            let place = comment.place
            let part = place.uncommitted ? "uncommitted" : place.from.flatMap { starts[$0] }
            parts.append(
                "### Comment \(comment.number)\(more ? ", more" : "") · \(place.said)" + (part.map { " · \($0)" } ?? ""))
            if !more, !place.code.isEmpty {
                let fence = Self.fence(over: place.code)
                parts.append(([fence + "diff"] + place.code + [fence]).joined(separator: "\n"))
            }
            parts.append(text)
        }
        return parts.joined(separator: "\n\n")
    }

    /// A fence no line of [code] closes.
    private static func fence(over code: [String]) -> String {
        String(repeating: "`", count: max(3, (code.map(longestTicks).max() ?? 0) + 1))
    }

    /// [text] as code in a line of markdown.
    static func code(_ text: String) -> String {
        let ticks = longestTicks(text)
        guard ticks > 0 else { return "`\(text)`" }
        let fence = String(repeating: "`", count: ticks + 1)
        return "\(fence) \(text) \(fence)"
    }

    private static func longestTicks(_ text: String) -> Int {
        var longest = 0, run = 0
        for character in text.unicodeScalars {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }
}

extension JSONValue {
    fileprivate var whole: Int? {
        guard case let .number(number) = self, number.rounded() == number, abs(number) < 1e15 else { return nil }
        return Int(number)
    }

    fileprivate var words: String? {
        guard case let .string(text) = self else { return nil }
        return text
    }
}
