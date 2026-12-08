import Darwin
import Foundation

/// A command the owner ran in a session's own console with `!`, as the agent
/// wrote it in its conversation: the command alone, without its output, and
/// when it ran.
struct OwnerShellCommand: Equatable, Sendable {
    let text: String
    let at: Date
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
    /// The commands the owner ran in the conversation [sessionID] of [vendor]
    /// since the last time it was asked about, each later than [floor]; the
    /// first time, those of the file's end later than [floor], or than the
    /// reader's own start when [floor] is none.
    func newCommands(vendor: AgentVendor, sessionID: String, after floor: Date?) -> [OwnerShellCommand]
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
    /// How long a codex thread whose file was not found waits before it is
    /// looked for again: each look is a question to codex's table.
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

    func newCommands(vendor: AgentVendor, sessionID: String, after floor: Date?) -> [OwnerShellCommand] {
        let key = "\(vendor.rawValue):\(sessionID)"
        return lock.withLock {
            guard var place = places[key] ?? locate(vendor, sessionID, key: key) else { return [] }
            guard let read = Self.read(place.url, from: place.offset, vendor: vendor) else {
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
            return read.commands.filter { $0.at > after }
        }
    }

    /// The conversation's file, not read yet. Under the lock.
    private func locate(_ vendor: AgentVendor, _ sessionID: String, key: String) -> Place? {
        switch vendor {
        // An identifier that is not a conversation's never becomes part of a
        // path. The file is there from the first message on; a session with
        // none yet is looked for again at its next event, which costs a look
        // into each folder and is what keeps a first command in its place.
        case .claude where DarwinClaudeJobReader.isConversationID(sessionID):
            for folder in folders() {
                let url = folder.appendingPathComponent(sessionID + ".jsonl")
                if Self.isFile(url) { return Place(url: url, offset: nil) }
            }
            return nil
        case .codex:
            let now = clock()
            if let looked = missed[key], now.timeIntervalSince(looked) < Self.lookAgain { return nil }
            // A table that cannot be read now is asked again next time.
            guard let found = rollouts([sessionID]) else { return nil }
            guard let url = found[sessionID], Self.isFile(url) else {
                if missed.count >= DarwinAgentSessionMetadataReader.cacheCapacity { missed = [:] }
                missed[key] = now
                return nil
            }
            missed.removeValue(forKey: key)
            return Place(url: url, offset: nil)
        default:
            return nil
        }
    }

    private static func isFile(_ url: URL) -> Bool {
        var info = stat()
        return stat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// The commands in the whole lines of [url] from [offset] on, and where
    /// the next reading starts: after the last whole line. Read from the last
    /// [firstLook] bytes when [offset] is none, from the last [mostRead] when
    /// the file grew more than that since, and from the last [firstLook] again
    /// when it is shorter than [offset], written anew. A reading that does not
    /// start at [offset] starts inside a line, and that line is left out.
    /// Nothing when the file cannot be read.
    static func read(
        _ url: URL, from offset: UInt64?, vendor: AgentVendor
    ) -> (commands: [OwnerShellCommand], next: UInt64)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start: UInt64
        let inLine: Bool
        if let offset, offset <= size, size - offset <= UInt64(mostRead) {
            start = offset
            inLine = false
        } else {
            // Grown past the most, it is read on from the most before its end;
            // never read, or written anew, from its end alone.
            let grown = offset.map { $0 <= size } ?? false
            let look = UInt64(grown ? mostRead : firstLook)
            start = size > look ? size - look : 0
            inLine = start > 0
        }
        guard size > start else { return ([], start) }
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.read(upToCount: Int(size - start)) else { return nil }
        let bytes = [UInt8](data)
        guard let lastBreak = bytes.lastIndex(of: 0x0A) else { return ([], start) }
        var from = 0
        if inLine {
            guard let firstBreak = bytes.firstIndex(of: 0x0A) else { return ([], start) }
            from = firstBreak + 1
        }
        let next = start + UInt64(lastBreak + 1)
        let mark: [UInt8]
        let command: (Data) -> OwnerShellCommand?
        switch vendor {
        case .claude:
            mark = Array(claudeOpen.utf8)
            command = claudeCommand
        case .codex:
            mark = Array(codexOpen.utf8)
            command = codexCommand
        default:
            return ([], next)
        }
        var commands: [OwnerShellCommand] = []
        var lineStart = from
        while lineStart < lastBreak {
            guard let found = firstIndex(of: mark, in: bytes, from: lineStart, before: lastBreak) else { break }
            // The line the mark stands in, whole.
            var begin = found
            while begin > lineStart, bytes[begin - 1] != 0x0A { begin -= 1 }
            var end = found
            while end < lastBreak, bytes[end] != 0x0A { end += 1 }
            if let said = command(Data(bytes[begin ..< end])) { commands.append(said) }
            lineStart = end + 1
        }
        return (commands, next)
    }

    /// Where [mark] first stands in [bytes] from [from] on and before [end].
    private static func firstIndex(of mark: [UInt8], in bytes: [UInt8], from: Int, before end: Int) -> Int? {
        guard end - from >= mark.count else { return nil }
        return bytes.withUnsafeBufferPointer { haystack in
            mark.withUnsafeBufferPointer { needle in
                guard let base = haystack.baseAddress, let found = memmem(
                    base + from, end - from, needle.baseAddress, needle.count
                ) else { return nil }
                return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
            }
        }
    }

    static let claudeOpen = "<bash-input>"
    static let claudeClose = "</bash-input>"
    static let codexOpen = "<user_shell_command>"

    /// The command of one of Claude Code's lines, if it is one: a message of
    /// the owner's in the conversation itself, not in a subagent's, whose words
    /// are `<bash-input> command</bash-input>` (2.1.310 to 2.1.332).
    static func claudeCommand(_ line: Data) -> OwnerShellCommand? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "user", object["isSidechain"] as? Bool != true,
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
    static func codexCommand(_ line: Data) -> OwnerShellCommand? {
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
    }

    private static func said(_ words: String, at: Date) -> OwnerShellCommand? {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : OwnerShellCommand(text: text, at: at)
    }

    private static func moment(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        return whole.date(from: text)
    }
}
