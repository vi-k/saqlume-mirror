#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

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

    /// How long a saved conversation is kept without a message.
    static let keptFor = SessionSummaryBook.keptFor

    /// How many conversations taken from elsewhere ([borrow]) are held at
    /// once; past it, the one taken first goes.
    static let mostBorrowed = 64

    private let folder: URL?
    private let lock = NSLock()
    private var kept: [String: Kept] = [:]
    /// Conversations the book has none of, as their agent's own record
    /// holds them ([borrow]), by key: neither saved nor forgotten in time.
    private var borrowed: [String: (stamp: ConversationSource.Stamp, conversation: Kept, order: Int)] = [:]
    private var borrowings = 0

    private struct Kept {
        var entries: [ConversationEntry]
        /// How many of its oldest entries went past the most.
        var dropped: Int
        /// The conversation's own id ([ConversationSlice.run]).
        let run: String
        /// How many lines of messages its file carries.
        var lines: Int
    }

    /// The book whose conversations are saved in `folder`, the ones saved
    /// there before read now; none, in memory only.
    init(folder: URL?, now: Date = Date()) {
        self.folder = folder
        guard let folder,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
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
            guard let read, let last = read.entries.last, now.timeIntervalSince(last.at) < Self.keptFor else {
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
    }

    /// Adds a message to its session's conversation, its lines as written
    /// (`SessionSummary.answerText`); words that are only space are none.
    func add(
        _ kind: ConversationEntryKind, text: String, vendor: AgentVendor, sessionID: String, at moment: Date,
        asks: Bool = false
    ) {
        add(kind, text: text, vendor: vendor, sessionID: sessionID, at: moment, unlessSaid: false, asks: asks)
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
        unlessSaid: Bool, sinceAnswer: Bool = false, asks: Bool = false
    ) {
        // The owner's message keeps the marks of a picker's questions, which
        // the window inks (`SessionSummary.questionStart`).
        guard let text = SessionSummary.answerText(text, keepingQuestions: kind == .prompt) else { return }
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
            let entry = ConversationEntry(kind: kind, text: text, at: moment, asks: asks ? true : nil)
            conversation.entries.append(entry)
            let past = conversation.entries.count - Self.mostEntries
            if past > 0 {
                conversation.entries.removeFirst(past)
                conversation.dropped += past
            }
            conversation.lines += 1
            kept[key] = conversation
            if folder != nil {
                if conversation.lines == 1 || conversation.lines - conversation.entries.count > Self.compactPast {
                    try? writeWhole(key)
                } else if (try? append(entry, to: key)) == nil {
                    try? writeWhole(key)
                }
            }
            forgetStale(at: moment)
        }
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

    /// Whether an entry of [kind] saying [text] in the whole second of
    /// [moment] is among the last of the session's conversation: a text read
    /// again from the agent's file after the helper restarted is one the book
    /// keeps in whole seconds alone (its `.iso8601` moments), and is not
    /// said twice.
    func hasSaid(
        _ text: String, kind: ConversationEntryKind, inTheSecondOf moment: Date, vendor: AgentVendor,
        sessionID: String
    ) -> Bool {
        guard let text = SessionSummary.answerText(text) else { return false }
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
            while stop < found.entries.count {
                bytes += found.entries[stop].text.utf8.count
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
            lock.withLock { _ = borrowed.removeValue(forKey: key) }
            return
        }
        guard lock.withLock({ borrowed[key]?.stamp != source.stamp }) else { return }
        let entries = Array(source.read().suffix(Self.mostEntries))
        lock.withLock {
            guard kept[key] == nil, !entries.isEmpty else {
                borrowed.removeValue(forKey: key)
                return
            }
            // Read again, it is a run of its own: the window reads it whole.
            borrowings += 1
            borrowed[key] = (
                source.stamp, Kept(entries: entries, dropped: 0, run: UUID().uuidString, lines: 0), borrowings
            )
            while borrowed.count > Self.mostBorrowed,
                  let first = borrowed.min(by: { $0.value.order < $1.value.order })?.key {
                borrowed.removeValue(forKey: first)
            }
        }
    }

    /// The conversation under `key`, the book's own or a borrowed one.
    /// Under the lock.
    private func found(_ key: String) -> Kept? {
        kept[key] ?? borrowed[key]?.conversation
    }

    /// Forgets the conversations nobody added to for `keptFor`, and their
    /// files. Under the lock.
    private func forgetStale(at moment: Date) {
        for (key, found) in kept {
            guard let last = found.entries.last, moment.timeIntervalSince(last.at) >= Self.keptFor else { continue }
            kept.removeValue(forKey: key)
            removeFile(of: key)
        }
    }

    private func removeFile(of key: String) {
        guard let url = url(of: key) else { return }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))
    }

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
        kept[key] = conversation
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
