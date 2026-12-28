#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
#if canImport(os)
import os
#endif

/// What one entry of a conversation is: the owner's message, the agent's
/// answer at the end of its turn, the questions of its picker, right before
/// the owner's answer to them («нужен вопрос», the owner's task 75,
/// 2026-12-03), or what the session says of its work (`set_summary`): its
/// task and what it does now, «Задача» and «Сейчас» (the owner,
/// 2026-11-12), and the ways to go on it gave, a line each, after the
/// answer that ends its turn: «добавь подсказки в историю» (the owner,
/// 2026-11-26).
enum ConversationEntryKind: String, Codable, Equatable, Sendable {
    case prompt
    case answer
    /// A text of the agent's written before a tool call of its turn, long
    /// enough to be an answer: the book's word for it on 2026-12-14 only,
    /// read still; the helper writes each such text an [aside] since, and
    /// the window tells which to show as an answer (`turnTextsInPlace`). A
    /// window built before it passes it over, as a helper built before it
    /// drops it from the book's file.
    case interim
    /// A text of the agent's written before a tool call of its turn,
    /// «Читаю…»: «давай показывать весь текст хода» (the owner's task 340,
    /// 2026-12-14). History shows it quietly, «Тише, серым, как
    /// отработанные подсказки» (the owner's answer on task 340), but for
    /// the one right before the turn's answer that is the longer of the
    /// two: «если перед ним ответ больше его по длине, то тоже белый» (the
    /// owner on its trial).
    case aside
    /// What the agent sent the owner on purpose while its turn went on: a
    /// message of codex's or a question with its ways, a line each
    /// (`ConversationSaid.Kind.message`, task 400). Shown as an answer is,
    /// and no end of the turn. A window built before it passes it over.
    case message
    case question
    case task
    case now
    case suggestions
    /// What the agent wrote of an API error that ended the turn — Claude
    /// Code's words, not the session's (`HookEvent.failureText`). A window
    /// built before it passes it over.
    case failure
    /// A turn Claude Code cut itself, where it was cut: its text is who cut
    /// it, the kind the row says it with (`HookEvent.cutKind`,
    /// `interrupt.permission_denied` or `interrupt.other`), and the window
    /// says it in its own language, red as an API error. «в истории Беседы
    /// на месте обрыва остаётся запись с причиной» (task 344). Another
    /// session's stop and the owner's own cut have none. A window built
    /// before it passes it over, as a helper built before it drops it from
    /// the book's file.
    case cut
    /// The pictures of a prompt read after it, by the place of the prompt
    /// in the whole conversation (`of`): codex gives its pictures in its log
    /// alone, which is read after the hook wrote the words (task 405). The
    /// window puts them at that prompt and shows nothing of its own for it.
    /// A window built before it passes it over, as a helper built before it
    /// drops it from the book's file.
    case pictures
    /// A turn of codex's ended with no words of its own: the owner cut it,
    /// it said nothing at its end, or codex was closed. No text, and the
    /// window shows nothing for it: the questions codex asked in the turn
    /// are not open after it (`openAsks`, task 518). Passed over as
    /// [pictures] is.
    case stopped
}

/// One message of a session's conversation, as its hook gave it.
struct ConversationEntry: Codable, Equatable, Sendable {
    let kind: ConversationEntryKind
    let text: String
    let at: Date
    /// Whether a [ConversationEntryKind.message] is codex's question rather
    /// than its message: `true` or nothing, and written only so — a helper
    /// or a window built before it passes the field over (task 403).
    var asks: Bool?
    /// The questions of such a one, for the window to answer them: a helper
    /// or a window built before it passes the field over (task 518).
    var ask: CodexAsk?
    /// Of a prompt that answers codex's questions: the names of those it
    /// answers (`CodexAsk.name`). Passed over as [ask] is.
    var answers: [String]?
    /// The names of the pictures sent with a prompt, or of an entry of
    /// [ConversationEntryKind.pictures], in the conversation's folder of
    /// pictures (`SessionConversationBook.picturesFolder`), in the order of
    /// their marks; nothing when there are none (task 405).
    var pictures: [String]?
    /// Of an entry of [ConversationEntryKind.pictures]: the place of its
    /// prompt in the whole conversation, the entries gone past the most
    /// counted, as `ConversationSlice.from` counts.
    var of: Int?
}

/// Which conversation a session's row is and how long it is now: the
/// window asks for it by [key] (`describe_conversation`) and asks again when
/// [length] or [dropped] changes.
struct ConversationMark: Codable, Equatable, Sendable {
    let key: String
    let length: Int
    /// How many of its oldest entries went past the most it keeps; none
    /// when none did. A conversation kept at its most is as long after one
    /// more entry, and the window saw nothing new in it.
    var dropped: Int?

    /// Of [marks], by the names sessions have in the store of changes
    /// (`ChangeOwner`), the one of this conversation.
    func changes(in marks: [String: Int]) -> Int? {
        key.firstIndex(of: ":").flatMap { marks[key.replacingCharacters(in: $0...$0, with: "-")] }
    }
}

/// A conversation as its agent's own record holds it: when the record was
/// last written, and its entries, read only when asked
/// (`SessionConversationBook.borrow`).
struct ConversationSource: Sendable {
    typealias Stamp = DarwinAgentSessionMetadataReader.Stamp

    let stamp: Stamp
    let read: @Sendable () -> [ConversationEntry]
}

/// The part of a conversation the window asks for (`describe_conversation`):
/// its entries from [from] on, counted over the whole conversation, the
/// ones gone past the most too.
struct ConversationSlice: Equatable, Sendable {
    /// The conversation's own id, new when it starts and when the helper
    /// reads it again: an index the window kept from another is no index
    /// in this one.
    let run: String
    /// How many of its oldest entries went past the most it keeps.
    let dropped: Int
    /// Where [entries] start in the whole conversation.
    let from: Int
    let entries: [ConversationEntry]
    /// Whether entries follow [entries]: the page was full. The window asks
    /// again from their end.
    var more = false
}

/// Each session's own conversation: the owner's messages and the agent's
/// answers one after another, by the conversation they were said in. «сделать
/// свою собственную историю переписки … ответы и промпты друг за другом. по
/// умолчанию только в памяти, но можно включить сохранение, пока жива сессия.
/// /clear очищает» (the owner, 2026-11-12), and «сохранение делаем сразу. и
/// на время отладки история по умолчанию сохраняется».
///
/// A conversation is its vendor and the id its agent gave it, as a summary's
/// is (`SessionSummaryBook`): `/clear` gives Claude Code a new one, so the
/// conversation after it starts empty, and the `SessionEnd` of the old one
/// drops it ([drop]). An agent that leaves keeps its conversation: it may
/// take it up again under the same id.
///
/// Each conversation is a file of its own in [folder], a
/// line a message after a line of its own ([Head]): a new message is one
/// more line at the end, and the file is written whole only when the lines
/// of the messages gone past the most are many ([compactPast]). Read once,
/// when the book is made. A conversation nobody added to for `keptFor` is
/// forgotten, its file with it: when the book is made, and when another one
/// is added to. With no folder, the conversations live in memory only.
/// «Беседу хранить всегда на диске» (the owner's task 296, 2026-12-13):
/// whether to keep them so was a setting till then, off by default.
/// «не слишком ли маленькое ограничение в 1000?» (the owner,
/// 2026-11-26): written whole at every message, a long one cost the helper
/// its whole file at every step.
///
/// A lock of its own: the hook routes write and the window's questions read.
final class SessionConversationBook: @unchecked Sendable {
    /// The most messages a conversation keeps; past them the oldest go.
    static let mostEntries = 5000

    /// How many lines of messages gone past the most a file may carry
    /// before it is written whole without them.
    static var compactPast: Int { max(64, mostEntries / 4) }

    /// How many bytes of words one answer to the window carries at most
    /// ([slice]), and always one entry. The window takes a line of at most
    /// 1 MiB from the helper and drops the connection over a longer one: a
    /// conversation answered whole went past it at about 1200 entries, and
    /// History stood empty (2026-11-26). An entry is at most
    /// `SessionSummary.longestAnswer` characters, so a page of one is under
    /// the line too.
    static let pageBytes = 256 * 1024

    /// The words of a prompt of pictures alone, which its agent's hook gave
    /// none of: a prompt with pictures is kept with these (task 405).
    static let noWords = ""

    /// How long a saved conversation is kept without a message.
    static let keptFor = SessionSummaryBook.keptFor

    /// How many conversations taken from elsewhere ([borrow]) are held at
    /// once; past it, the one taken first goes.
    static let mostBorrowed = 64

    private let folder: URL?
    /// How long a conversation is kept now; nil keeps all, till the helper
    /// knows the owner's settings (`keep(for:now:)`).
    private var keptFor: TimeInterval?
    /// Whether what was kept on the disk is known: a book that could not
    /// read its folder does not say what is forgotten.
    let isRead: Bool
    private let lock = NSLock()
    private var kept: [String: Kept] = [:]
    /// Conversations the book has none of, as their agent's own record
    /// holds them ([borrow]), by key: neither saved nor forgotten in time.
    private var borrowed: [String: (stamp: ConversationSource.Stamp, conversation: Kept, order: Int)] = [:]
    private var borrowings = 0
    /// The pictures kept for a prompt not added yet (`keepPictures`), by
    /// key: a file written whole meanwhile does not take them for ones no
    /// entry names.
    private var coming: [String: [String: Int]] = [:]

    private struct Kept {
        var entries: [ConversationEntry]
        /// How many of its oldest entries went past the most.
        var dropped: Int
        /// The conversation's own id ([ConversationSlice.run]).
        let run: String
        /// How many lines of messages its file carries.
        var lines: Int
        /// The last line did not reach the file, neither appended nor in a
        /// file written whole: till a file is written whole again, each
        /// message writes it so. Appended after a missing line, a message
        /// would stand at another place after the helper starts again, and
        /// the place an entry of pictures names (`of`) would be another
        /// prompt's (the review of task 405, round 3, finding 2).
        var unsaved = false
    }

    /// The book whose conversations are saved in `folder`, the ones saved
    /// there before read now; none, in memory only.
    init(folder: URL?, now: Date = Date(), keptFor: TimeInterval? = SessionConversationBook.keptFor) {
        self.folder = folder
        self.keptFor = keptFor
        let found = folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) }
        isRead = found != nil || folder.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true
        guard let folder, let names = found else { return }
        for name in names where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            let read: (key: String, entries: [ConversationEntry], dropped: Int, whole: Bool)?
            if name.hasSuffix(".jsonl") {
                read = Self.readLines(url)
            } else if name.hasSuffix(".json") {
                // A file of the first form, a document of every message:
                // read, and written again in lines.
                read = (try? Data(contentsOf: url))
                    .flatMap { try? Self.decoder.decode(FirstFile.self, from: $0) }
                    .flatMap { $0.version == 1 ? ($0.key, $0.entries, 0, false) : nil }
                try? FileManager.default.removeItem(at: url)
            } else {
                continue
            }
            // Two files of one conversation: the first read is kept.
            if let read, kept[read.key] != nil { continue }
            guard let read, let last = read.entries.last, keptFor.map({ now.timeIntervalSince(last.at) < $0 }) ?? true else {
                if name.hasSuffix(".jsonl") { try? FileManager.default.removeItem(at: url) }
                continue
            }
            let entries = Array(read.entries.suffix(Self.mostEntries))
            let conversation = Kept(
                entries: entries, dropped: read.dropped + read.entries.count - entries.count,
                run: UUID().uuidString, lines: read.entries.count
            )
            kept[read.key] = conversation
            if !read.whole || conversation.lines > entries.count { try? writeWhole(read.key) }
        }
        // The pictures of a conversation the book does not keep go too: one
        // forgotten while the helper was down, or one whose file was lost.
        let keptPictures = Set(kept.keys.compactMap { picturesFolder(of: $0)?.lastPathComponent })
        for name in names where name.hasSuffix(Self.picturesSuffix) && !keptPictures.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Adds a message to its session's conversation, its lines as written
    /// (`SessionSummary.answerText`); words that are only space are none,
    /// but for a prompt with [pictures], the names `keepPictures` gave.
    func add(
        _ kind: ConversationEntryKind, text: String, vendor: AgentVendor, sessionID: String, at moment: Date,
        asks: Bool = false, ask: CodexAsk? = nil, answers: [String]? = nil, pictures: [String] = []
    ) {
        add(
            kind, text: text, vendor: vendor, sessionID: sessionID, at: moment, unlessSaid: false, asks: asks,
            ask: ask, answers: answers, pictures: pictures
        )
    }

    /// The turn codex goes on with in the session's conversation is over
    /// with no words of its own ([ConversationEntryKind.stopped]). Written
    /// whether a question of it is open or not: one asked right before may
    /// be read from codex's log after this. None in a conversation not
    /// begun, nor twice over; nor, but for a turn the owner [cut], where the
    /// book holds no word since the end it knows: that end stands.
    func turnStopped(vendor: AgentVendor, sessionID: String, cut: Bool, at moment: Date) {
        let key = Self.key(vendor, sessionID)
        lock.withLock {
            guard var conversation = kept[key], let last = conversation.entries.last, last.kind != .stopped
            else { return }
            let sinceEnd = conversation.entries.reversed().prefix { !Self.ends.contains($0.kind) }
            guard cut || sinceEnd.contains(where: { ![.suggestions, .now, .task].contains($0.kind) }) else { return }
            append(ConversationEntry(kind: .stopped, text: Self.noWords, at: moment), to: &conversation, key: key)
        }
    }

    /// What says a turn is over.
    private static let ends: Set<ConversationEntryKind> = [.answer, .failure, .cut, .stopped]

    /// The questions of codex's in the session's conversation the owner may
    /// still answer, by the call they came with, the earliest first, the
    /// latest `PendingCodexQuestion.mostBytes` of them: codex lets go of one by
    /// its answer, which names it, and of all as the turn ends — no other
    /// message of the owner's takes one away, unlike the call to him
    /// ([openQuestions]).
    func openAsks(sessionID: String) -> [PendingCodexQuestion] {
        let entries = lock.withLock { kept[Self.key(.codex, sessionID)]?.entries ?? [] }
        guard entries.contains(where: { $0.ask != nil }) else { return [] }
        func second(_ entry: ConversationEntry) -> TimeInterval { floor(entry.at.timeIntervalSince1970) }
        let ended = entries.filter { Self.ends.contains($0.kind) }.map(second).max()
        let answered = Set(entries.flatMap { $0.answers ?? [] })
        return PendingCodexQuestion.fitting(
            entries.filter { $0.ask != nil && second($0) > ended ?? -.infinity }
                .sorted { $0.at < $1.at }
                .compactMap { entry in
                    entry.ask.flatMap {
                        PendingCodexQuestion($0, sessionID: sessionID, at: entry.at, answered: answered)
                    }
                })
    }

    /// Copies of the pictures at [paths], sent with a prompt of the session,
    /// kept in its conversation's folder of pictures: their names, in the
    /// order of [paths]. A picture that cannot be (gone, too large, of a
    /// kind the window does not draw, no room) is passed over and said in
    /// the log without its path (requirement 6 of task 405). None with no
    /// folder: a book in memory keeps no pictures. Not under the lock: a
    /// copy may take a while.
    func keepPictures(copiesOf paths: [String], vendor: AgentVendor, sessionID: String) -> [String] {
        let key = Self.key(vendor, sessionID)
        guard let folder = picturesFolder(of: key) else { return [] }
        return paths.compactMap { path in
            do {
                // Said coming before the file is there: a file written whole
                // meanwhile leaves it.
                return try comingPicture(key) { try PictureFile.keep(copyOf: path, in: folder).name }
            } catch {
                Self.log.error("a picture of a prompt was not kept: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
    }

    /// The name [keep] answers, said coming for [key] till `add` writes the
    /// entry that names it or `letGo` lets it go. Under no lock.
    private func comingPicture(_ key: String, _ keep: () throws -> String) rethrows -> String {
        lock.withLock { coming[key, default: [:]]["", default: 0] += 1 }
        defer { lock.withLock { Self.drop("", from: &coming, key: key) } }
        let name = try keep()
        lock.withLock { coming[key, default: [:]][name, default: 0] += 1 }
        return name
    }

    /// Keeps the pictures [data] read from the agent's file, each with its
    /// kind, in the conversation's folder: their names and which of them
    /// this call wrote. Not under the lock, as `keepPictures`.
    func keepPictures(
        _ data: [(data: Data, ext: String)], vendor: AgentVendor, sessionID: String
    ) -> [(name: String, made: Bool)] {
        let key = Self.key(vendor, sessionID)
        guard let folder = picturesFolder(of: key) else { return [] }
        return data.compactMap { picture in
            do {
                var made = false
                let name = try comingPicture(key) {
                    let kept = try PictureFile.keep(picture.data, ext: picture.ext, in: folder)
                    made = kept.made
                    return kept.name
                }
                return (name, made)
            } catch {
                Self.log.error("a picture of a prompt was not kept: \(String(describing: error), privacy: .public)")
                return nil
            }
        }
    }

    /// What became of pictures read after their prompt (`placePictures`).
    enum PicturesPlace: Equatable, Sendable {
        /// Put at their prompt: an entry of pictures names it.
        case put
        /// Already there: read again, as after the helper started again.
        case there
        /// A prompt of pictures alone, which the hook wrote none of.
        case prompt
        /// No prompt is theirs.
        case none
    }

    /// Puts the pictures [names], which the agent's file sent with [words]
    /// at [moment], at their prompt, the one written by the hook before
    /// them: the last prompt no later than [moment] (a second of room, as the
    /// file keeps whole seconds), with no pictures yet and the same words
    /// (`samePromptWords`). Pictures that already stand at a prompt or an
    /// entry of pictures of the same moment are there: read again after the
    /// helper started again, they would find the next prompt with the same
    /// words in that second (the review of task 405, round 3, finding 1). With
    /// [mayPrompt] and no words, a prompt of the pictures alone is written,
    /// as the hook wrote none (requirement 4). Pictures put nowhere are let
    /// go (`letGo`); those this reading made ([made]) and no entry names are
    /// removed.
    func placePictures(
        _ names: [String], made: [String], words: String, at moment: Date, mayPrompt: Bool,
        vendor: AgentVendor, sessionID: String
    ) -> PicturesPlace {
        let key = Self.key(vendor, sessionID)
        return lock.withLock {
            defer { for name in names { Self.drop(name, from: &coming, key: key) } }
            let place = placeOfPictures(names, words: words, at: moment, mayPrompt: mayPrompt, key: key)
            if place == .none, let folder = picturesFolder(of: key) {
                let named = Set((kept[key]?.entries ?? []).flatMap { $0.pictures ?? [] })
                // Another reading coming with the name keeps it; this one's
                // own count is the times [names] names it (the review of
                // task 405, stage review, round 1, finding 9).
                for name in made where !named.contains(name)
                    && (coming[key]?[name] ?? 0) <= names.filter({ $0 == name }).count {
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
                }
            }
            return place
        }
    }

    /// `placePictures` under the lock.
    private func placeOfPictures(
        _ names: [String], words: String, at moment: Date, mayPrompt: Bool, key: String
    ) -> PicturesPlace {
        guard !names.isEmpty else { return .none }
        let entries = kept[key]?.entries ?? []
        let second = floor(moment.timeIntervalSince1970)
        let near: (ConversationEntry) -> Bool = { abs(floor($0.at.timeIntervalSince1970) - second) <= 1 }
        // Every entry of that moment is looked at, not the last few: many may
        // have come in its second (the review of task 405, stage review,
        // round 1, finding 2).
        if entries.contains(where: {
            ($0.kind == .prompt || $0.kind == .pictures) && $0.pictures == names && near($0)
        }) {
            return .there
        }
        let latest = moment.addingTimeInterval(1)
        if let index = entries.lastIndex(where: { $0.kind == .prompt && $0.at <= latest }),
           entries[index].pictures == nil,
           let dropped = kept[key]?.dropped,
           !entries[index...].contains(where: { $0.kind == .pictures && $0.of == dropped + index }),
           Self.samePromptWords(entries[index].text, words) {
            var conversation = kept[key]!
            append(
                ConversationEntry(kind: .pictures, text: Self.noWords, at: moment, pictures: names, of: dropped + index),
                to: &conversation, key: key
            )
            return .put
        }
        guard mayPrompt, Self.promptWords(words).isEmpty else { return .none }
        var conversation = kept[key] ?? Kept(entries: [], dropped: 0, run: UUID().uuidString, lines: 0)
        append(
            ConversationEntry(kind: .prompt, text: Self.noWords, at: moment, pictures: names), to: &conversation,
            key: key
        )
        return .prompt
    }

    /// Whether a prompt the hook wrote and words the agent's file gave are
    /// one message's: the file's words cut as the hook's are
    /// (`SessionSummary.answerText`, 20 000 characters), and both without the
    /// marks of pictures, `[Image #1]`, and with each run of space one. Cut
    /// with the marks in one and without them in the other, they part at
    /// their ends: of words cut short, the shorter begins the longer (the
    /// review of task 405, stage review, round 1, finding 5).
    static func samePromptWords(_ prompt: String, _ words: String) -> Bool {
        let said = SessionSummary.answerText(words, keepingQuestions: true) ?? noWords
        guard cutShort(prompt) || cutShort(said) else {
            return promptWords(prompt) == promptWords(said)
        }
        let one = promptWords(String(cutShort(prompt) ? prompt.dropLast() : prompt[...]))
        let other = promptWords(String(cutShort(said) ? said.dropLast() : said[...]))
        return one.count <= other.count ? other.hasPrefix(one) : one.hasPrefix(other)
    }

    /// Whether `SessionSummary.answerText` cut [text] short: it ends with the
    /// mark of a cut and is near the most; a message that only ends with
    /// `…` is not.
    private static func cutShort(_ text: String) -> Bool {
        text.hasSuffix("…") && text.count > SessionSummary.longestAnswer / 2
    }


    private static func promptWords(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[Image #[0-9]+\]"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Pictures `keepPictures` kept that no entry is to name: a file written
    /// whole may take them away.
    func letGo(_ pictures: [String], vendor: AgentVendor, sessionID: String) {
        let key = Self.key(vendor, sessionID)
        lock.withLock { for name in pictures { Self.drop(name, from: &coming, key: key) } }
    }

    private static func drop(_ name: String, from coming: inout [String: [String: Int]], key: String) {
        guard let count = coming[key]?[name] else { return }
        coming[key]?[name] = count > 1 ? count - 1 : nil
        if coming[key]?.isEmpty == true { coming[key] = nil }
    }

    /// The folder of a conversation's pictures, beside its file; none with
    /// no folder.
    func picturesFolder(of key: String) -> URL? {
        url(of: key).map { $0.deletingPathExtension().appendingPathExtension(Self.picturesExtension) }
    }

    /// Adds what the session says of its work unless the last entry of
    /// [kind] says the same: `set_summary` gives both lines, the one it did
    /// not change too. With [sinceAnswer], said only when no answer came
    /// after it: the ways to go on stand under each answer they go with.
    func addUnlessSaid(
        _ kind: ConversationEntryKind, text: String, vendor: AgentVendor, sessionID: String, at moment: Date,
        sinceAnswer: Bool = false
    ) {
        add(
            kind, text: text, vendor: vendor, sessionID: sessionID, at: moment, unlessSaid: true,
            sinceAnswer: sinceAnswer
        )
    }

    private func add(
        _ kind: ConversationEntryKind, text: String, vendor: AgentVendor, sessionID: String, at moment: Date,
        unlessSaid: Bool, sinceAnswer: Bool = false, asks: Bool = false, ask: CodexAsk? = nil,
        answers: [String]? = nil, pictures: [String] = []
    ) {
        // The owner's message keeps the marks of a picker's questions, which
        // the window inks (`SessionSummary.questionStart`). A prompt of
        // pictures alone keeps them with no words (requirement 4 of task 405).
        let pictured = kind == .prompt && !pictures.isEmpty
        guard let text = SessionSummary.answerText(text, keepingQuestions: kind == .prompt)
            ?? (pictured ? Self.noWords : nil) else { return }
        let key = Self.key(vendor, sessionID)
        // Written under the lock: two messages close together are written
        // in the order they came, the later never overwritten by the earlier.
        lock.withLock {
            // A conversation taken from the agent's record goes on with its
            // run: the window keeps what it read and asks for the new entry.
            var conversation = kept[key] ?? borrowed.removeValue(forKey: key)?.conversation
                ?? Kept(entries: [], dropped: 0, run: UUID().uuidString, lines: 0)
            if unlessSaid,
               let said = conversation.entries.lastIndex(where: { $0.kind == kind }),
               conversation.entries[said].text == text,
               !sinceAnswer || !conversation.entries[(said + 1)...].contains(where: { $0.kind == .answer }) {
                return
            }
            let entry = ConversationEntry(
                kind: kind, text: text, at: moment, asks: asks ? true : nil, ask: ask, answers: answers,
                pictures: pictured ? pictures : nil
            )
            append(entry, to: &conversation, key: key)
            for name in pictures { Self.drop(name, from: &coming, key: key) }
            forgetStale(at: moment)
        }
    }

    /// [entry] at the end of [conversation], kept under [key] and written to
    /// its file. Under the lock.
    private func append(_ entry: ConversationEntry, to conversation: inout Kept, key: String) {
        conversation.entries.append(entry)
        let past = conversation.entries.count - Self.mostEntries
        if past > 0 {
            let gone = conversation.entries.prefix(past).flatMap { $0.pictures ?? [] }
            conversation.entries.removeFirst(past)
            conversation.dropped += past
            removePictures(gone, of: key, keeping: conversation.entries)
        }
        kept[key] = conversation
        guard folder != nil else { return }
        if conversation.lines == 0 || conversation.unsaved
            || conversation.lines + 1 - conversation.entries.count > Self.compactPast
        {
            if (try? writeWhole(key)) == nil { markUnsaved(key) }
        } else if (try? append(entry, to: key)) != nil {
            kept[key]?.lines += 1
        } else if (try? writeWhole(key)) == nil {
            markUnsaved(key)
        }
        if let written = kept[key] { conversation = written }
    }

    private func markUnsaved(_ key: String) {
        kept[key]?.unsaved = true
    }

    /// The conversation of a session, by any of the ids it may go by, and
    /// the key the window asks for it by ([entries]).
    func conversation(vendor: AgentVendor, ids: [String?]) -> (key: String, entries: [ConversationEntry])? {
        lock.withLock {
            for id in ids.compactMap({ $0 }) {
                let key = Self.key(vendor, id)
                if let found = found(key) { return (key, found.entries) }
            }
            return nil
        }
    }

    /// When the owner or the agent last spoke in the session's conversation:
    /// its last prompt or answer, a command with `!` among the prompts; none,
    /// when it has neither. What the session says of its work does not
    /// count: it comes by a route of its own, `set_summary`, and may land
    /// between a command and the next hook, which is when the command is
    /// read. With [kinds], the last entry of those kinds: an error codex
    /// wrote counts for the errors read after it (`takeCodexTurnFailures`).
    func lastSaid(
        vendor: AgentVendor, sessionID: String, of kinds: Set<ConversationEntryKind> = [.prompt, .answer]
    ) -> Date? {
        lock.withLock {
            kept[Self.key(vendor, sessionID)]?.entries.last(where: { kinds.contains($0.kind) })?.at
        }
    }

    /// The number of the owner's last message in the session's conversation,
    /// those gone past the most counted, and whether it had one before
    /// (`ConversationEntry.of` counts the same way).
    func lastPrompt(vendor: AgentVendor, sessionID: String) -> (place: Int, isFirst: Bool)? {
        lock.withLock {
            guard let found = kept[Self.key(vendor, sessionID)],
                  let last = found.entries.lastIndex(where: { $0.kind == .prompt }) else { return nil }
            let isFirst = found.dropped == 0 && !found.entries[..<last].contains { $0.kind == .prompt }
            return (found.dropped + last, isFirst)
        }
    }

    /// Whether an entry of [kind] saying [text] in the whole second of
    /// [moment] is among the last of the session's conversation: a text read
    /// again from the agent's file after the helper restarted is one the book
    /// keeps in whole seconds alone (its `.iso8601` moments), and is not
    /// said twice.
    func hasSaid(
        _ text: String, kind: ConversationEntryKind, inTheSecondOf moment: Date, vendor: AgentVendor,
        sessionID: String
    ) -> Bool {
        // As `add` keeps it: a prompt with the marks of a picker's questions.
        guard let text = SessionSummary.answerText(text, keepingQuestions: kind == .prompt) else { return false }
        let second = floor(moment.timeIntervalSince1970)
        return lock.withLock {
            (kept[Self.key(vendor, sessionID)]?.entries.suffix(Self.sameSecondLook) ?? []).contains {
                $0.kind == kind && $0.text == text && floor($0.at.timeIntervalSince1970) == second
            }
        }
    }

    /// The questions codex asked in the session's conversation that are
    /// still open, the earliest first: entries of codex's question (`asks`)
    /// with no answer of the owner's after them — a prompt [isAnswer] says
    /// is his — and no end of the turn, an answer, an error or a cut (task
    /// 403). After by the moment, not by the place in the book: an error of
    /// the turn may be written before a question of the same cycle that was
    /// asked earlier. In the same second counts as after: the book's file
    /// keeps whole seconds alone.
    func openQuestions(
        vendor: AgentVendor, sessionID: String, isAnswer: (ConversationEntry) -> Bool
    ) -> [ConversationEntry] {
        let entries = lock.withLock { kept[Self.key(vendor, sessionID)]?.entries ?? [] }
        let asked = entries.filter { $0.kind == .message && $0.asks == true }
        guard !asked.isEmpty else { return [] }
        let ends = entries.filter {
            switch $0.kind {
            case .answer, .failure, .cut: true
            case .prompt: isAnswer($0)
            default: false
            }
        }.map { floor($0.at.timeIntervalSince1970) }
        guard let lastEnd = ends.max() else { return asked.sorted { $0.at < $1.at } }
        return asked.filter { floor($0.at.timeIntervalSince1970) > lastEnd }.sorted { $0.at < $1.at }
    }

    /// How many of a conversation's last entries a text read again is looked
    /// for among ([hasSaid]).
    static let sameSecondLook = 64

    /// The entries of the session's turn so far: those after its last
    /// prompt or answer.
    func turnSoFar(vendor: AgentVendor, sessionID: String) -> [ConversationEntry] {
        lock.withLock {
            let entries = kept[Self.key(vendor, sessionID)]?.entries ?? []
            let start = entries.lastIndex(where: { $0.kind == .prompt || $0.kind == .answer }).map { $0 + 1 } ?? 0
            return Array(entries[start...])
        }
    }

    /// Whether the session's conversation ends on an entry of [kind] saying
    /// [text] in the whole second of [moment]: an entry read back from the
    /// file keeps whole seconds alone (its `.iso8601` moments).
    func endsOn(
        _ text: String, kind: ConversationEntryKind, inTheSecondOf moment: Date, vendor: AgentVendor,
        sessionID: String
    ) -> Bool {
        guard let text = SessionSummary.answerText(text) else { return false }
        return lock.withLock {
            guard let last = kept[Self.key(vendor, sessionID)]?.entries.last, last.kind == kind,
                  last.text == text else { return false }
            return floor(last.at.timeIntervalSince1970) == floor(moment.timeIntervalSince1970)
        }
    }

    /// Which conversation a session's row is, by any of the ids it may go
    /// by, and how long it is.
    func mark(vendor: AgentVendor, ids: [String?]) -> ConversationMark? {
        lock.withLock {
            for id in ids.compactMap({ $0 }) {
                let key = Self.key(vendor, id)
                guard let found = found(key) else { continue }
                return ConversationMark(
                    key: key, length: found.entries.count, dropped: found.dropped > 0 ? found.dropped : nil
                )
            }
            return nil
        }
    }

    /// The conversation kept under `key`; none, when there is no such one.
    func entries(key: String) -> [ConversationEntry] {
        lock.withLock { found(key)?.entries ?? [] }
    }

    /// The conversation kept under `key` from the entry `since` on, counted
    /// over the whole conversation, when it is the `run` the window read
    /// before; from the first kept, when it is another, or when `since` is
    /// not in it. At most `pageBytes` of words, and at least one entry: a
    /// slice that stops short says [ConversationSlice.more]. None, when
    /// there is no such conversation.
    func slice(
        key: String, since: Int? = nil, run: String? = nil, pageBytes: Int = SessionConversationBook.pageBytes
    ) -> ConversationSlice? {
        lock.withLock {
            guard let found = found(key) else { return nil }
            let end = found.dropped + found.entries.count
            var from = found.dropped
            if let since, run == found.run, since >= found.dropped, since <= end { from = since }
            let start = from - found.dropped
            var stop = start
            var bytes = 0
            // The window gets each picture by its whole path: they count too
            // (the review of task 405, round 2, finding 8).
            let path = (picturesFolder(of: key)?.path.utf8.count ?? 0) + 1
            while stop < found.entries.count {
                let entry = found.entries[stop]
                bytes += entry.text.utf8.count + (entry.pictures ?? []).reduce(0) { $0 + path + $1.utf8.count }
                if bytes > pageBytes, stop > start { break }
                stop += 1
            }
            return ConversationSlice(
                run: found.run, dropped: found.dropped, from: from,
                entries: Array(found.entries[start ..< stop]), more: stop < found.entries.count
            )
        }
    }

    /// The session's conversation is over — `/clear`, or the agent left —
    /// and goes, from memory and from disk.
    func drop(vendor: AgentVendor, sessionID: String) {
        let key = Self.key(vendor, sessionID)
        lock.withLock {
            kept.removeValue(forKey: key)
            borrowed.removeValue(forKey: key)
            removeFile(of: key)
        }
    }

    /// Takes the session's conversation from its agent's own record when
    /// the book has none: a sleeping job of Claude Code whose conversation
    /// the book forgot, or never saw. Read again only when the record
    /// changed; let go when the record says nothing or is gone. Shown as
    /// the book's own until a message comes, and then the conversation goes
    /// on from it.
    func borrow(vendor: AgentVendor, sessionID: String, from source: () -> ConversationSource?) {
        let key = Self.key(vendor, sessionID)
        guard lock.withLock({ kept[key] == nil }) else { return }
        guard let source = source() else {
            lock.withLock { letGoBorrowed(key) }
            return
        }
        guard lock.withLock({ borrowed[key]?.stamp != source.stamp }) else { return }
        let entries = keepBorrowedPictures(Array(source.read().suffix(Self.mostEntries)), key: key)
        lock.withLock {
            guard kept[key] == nil, !entries.isEmpty else {
                letGoBorrowed(key)
                return
            }
            // Read again, it is a run of its own: the window reads it whole.
            borrowings += 1
            borrowed[key] = (
                source.stamp, Kept(entries: entries, dropped: 0, run: UUID().uuidString, lines: 0), borrowings
            )
            while borrowed.count > Self.mostBorrowed,
                  let first = borrowed.min(by: { $0.value.order < $1.value.order })?.key {
                letGoBorrowed(first)
            }
        }
    }

    /// [entries] of a record with their pictures, which come as `data:`
    /// addresses (`ClaudeTranscriptConversation`), kept in the folder of
    /// [key] and named as the book's own: a picture that cannot be is passed
    /// over. With no folder, none. Not under the lock: a copy may take a
    /// while.
    private func keepBorrowedPictures(_ entries: [ConversationEntry], key: String) -> [ConversationEntry] {
        let folder = picturesFolder(of: key)
        return entries.compactMap { entry in
            guard let addresses = entry.pictures else { return entry }
            var kept = entry
            let names = addresses.compactMap { address -> String? in
                guard let folder, let comma = address.firstIndex(of: ","),
                      let data = Data(base64Encoded: String(address[address.index(after: comma)...])),
                      let ext = PictureFile.kind(of: data) else { return nil }
                return try? PictureFile.keep(data, ext: ext, in: folder).name
            }
            kept.pictures = names.isEmpty ? nil : names
            // A prompt of pictures alone none of which is kept says nothing.
            return names.isEmpty && entry.text == Self.noWords ? nil : kept
        }
    }

    /// A conversation taken from its record goes, its pictures with it
    /// unless it became the book's own. Under the lock.
    private func letGoBorrowed(_ key: String) {
        guard borrowed.removeValue(forKey: key) != nil, kept[key] == nil,
              let pictures = picturesFolder(of: key) else { return }
        try? FileManager.default.removeItem(at: pictures)
    }

    /// The conversation under `key`, the book's own or a borrowed one.
    /// Under the lock.
    private func found(_ key: String) -> Kept? {
        kept[key] ?? borrowed[key]?.conversation
    }

    /// Keeps a conversation for `span` without a message from now on.
    func keep(for span: TimeInterval, now: Date) {
        lock.withLock {
            keptFor = span
            forgetStale(at: now)
        }
    }

    /// Forgets the conversations nobody added to for `keptFor`, and their
    /// files. Under the lock.
    private func forgetStale(at moment: Date) {
        guard let keptFor else { return }
        for (key, found) in kept {
            guard let last = found.entries.last, moment.timeIntervalSince(last.at) >= keptFor else { continue }
            kept.removeValue(forKey: key)
            removeFile(of: key)
        }
    }

    private func removeFile(of key: String) {
        guard let url = url(of: key) else { return }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))
        if let pictures = picturesFolder(of: key) { try? FileManager.default.removeItem(at: pictures) }
    }

    /// The pictures of a conversation's folder that no entry it keeps names
    /// any more go: they belonged to messages gone past the most. Under the
    /// lock; when its file is written whole, which is when those messages
    /// leave it too.
    /// The copies [names] of the entries gone past the most the book keeps
    /// of [key], but those [entries] or a copy coming name: they go as their
    /// entries go, not at the next writing of the file whole (the owner's
    /// answer to question 5 of task 405). Under the lock.
    private func removePictures(_ names: [String], of key: String, keeping entries: [ConversationEntry]) {
        guard !names.isEmpty, let pictures = picturesFolder(of: key) else { return }
        let named = Set(entries.flatMap { $0.pictures ?? [] }).union(coming[key].map { Array($0.keys) } ?? [])
        for name in Set(names) where !named.contains(name) {
            try? FileManager.default.removeItem(at: pictures.appendingPathComponent(name))
        }
    }

    private func removeUnnamedPictures(of key: String, keeping entries: [ConversationEntry]) {
        guard let pictures = picturesFolder(of: key),
              let names = try? FileManager.default.contentsOfDirectory(atPath: pictures.path) else { return }
        // A copy being made (`""` coming) may be any of them: none goes.
        guard coming[key]?[""] == nil else { return }
        let named = Set(entries.flatMap { $0.pictures ?? [] }).union(coming[key].map { Array($0.keys) } ?? [])
        for name in names where !name.hasPrefix(".") && !named.contains(name) {
            try? FileManager.default.removeItem(at: pictures.appendingPathComponent(name))
        }
    }

    private static let picturesExtension = "pictures"
    private static let picturesSuffix = "." + picturesExtension
    private static let log = Logger(subsystem: "com.saqlume.Saqlume.helper", category: "conversation")

    private func url(of key: String) -> URL? {
        // A file name of the key: its vendor and id, anything but letters,
        // digits, `-` and `.` read as `_`.
        let name = key.replacingOccurrences(of: ":", with: "-").unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII || scalar == "-" || scalar == "."
                ? Character(scalar) : "_"
        }
        return folder?.appendingPathComponent(String(name) + ".jsonl")
    }

    /// One more line at the end of the conversation's file. Under the lock.
    private func append(_ entry: ConversationEntry, to key: String) throws {
        guard let url = url(of: key) else { return }
        var line = try Self.encoder.encode(entry)
        line.append(0x0A)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    /// The conversation's file written anew, its head and the messages it
    /// keeps. Under the lock.
    private func writeWhole(_ key: String) throws {
        guard let folder, let url = url(of: key), var conversation = kept[key] else { return }
        var data = try Self.encoder.encode(Head(version: Head.currentVersion, key: key, dropped: conversation.dropped))
        data.append(0x0A)
        for entry in conversation.entries {
            data.append(try Self.encoder.encode(entry))
            data.append(0x0A)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
        guard rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw CocoaError(.fileWriteUnknown)
        }
        conversation.lines = conversation.entries.count
        conversation.unsaved = false
        kept[key] = conversation
        removeUnnamedPictures(of: key, keeping: conversation.entries)
    }

    /// A conversation's file of lines: its head and its messages, and
    /// whether every line read. A line cut short by a helper that stopped
    /// while writing it is left out, and the file written again.
    private static func readLines(
        _ url: URL
    ) -> (key: String, entries: [ConversationEntry], dropped: Int, whole: Bool)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)[...]
        guard let first = lines.popFirst(),
              let head = try? decoder.decode(Head.self, from: Data(first)),
              head.version == Head.currentVersion else { return nil }
        var entries: [ConversationEntry] = []
        var whole = true
        for line in lines {
            if let entry = try? decoder.decode(ConversationEntry.self, from: Data(line)) {
                entries.append(entry)
            } else {
                whole = false
            }
        }
        return (head.key, entries, head.dropped, whole)
    }

    private static func key(_ vendor: AgentVendor, _ sessionID: String) -> String {
        "\(vendor.rawValue):\(sessionID.lowercased())"
    }

    /// The first line of a conversation's file.
    private struct Head: Codable {
        static let currentVersion = 2
        let version: Int
        let key: String
        let dropped: Int
    }

    /// A conversation's file before it was written in lines: one document.
    private struct FirstFile: Codable {
        let version: Int
        let key: String
        let entries: [ConversationEntry]
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
