import Foundation

/// The end of the owner's `/compact` in a Claude Code session, as its
/// conversation's file says it: when its result was written.
struct CompactionEnd: Equatable, Sendable {
    let at: Date
}

/// Where the owner's `/compact` ended, for a compaction no hook ends: «Not
/// enough messages to compact» says `PreCompact` and never `PostCompact`,
/// and the row stood «сжимает контекст» over a prompt held for the ten
/// minutes of its word's freshness (the review of task 318, round 2; the
/// owner's choice of 2026-12-14, «Кончать сжатие по строке результата
/// /compact»).
protocol CompactionEndReading: Sendable {
    /// The ends of the `/compact` commands of Claude Code's conversation
    /// [sessionID] written since the last time it was asked about, the
    /// first first; the first time, those of the file's end.
    func newEnds(sessionID: String) -> [CompactionEnd]
}

/// The ends read from Claude Code's files of its conversations,
/// `~/.claude/projects/<folder>/<id>.jsonl`, as the owner's commands are
/// (`DarwinOwnerShellCommands`): each file read on from where the last
/// reading stopped, after its last whole line, a file seen for the first
/// time from its last [firstLook] bytes. Only the lines of a command and of
/// its result are taken apart, and of them only their moments are kept.
///
/// Claude Code 2.1.346 writes the command as the owner's message, then its
/// result, whatever it is, as a message of its own: on the owner's machine
/// 2026-12-14, 22 `/compact` given by the owner, each with one result. Both
/// are written once the command is over — a compaction that went through
/// writes them after its summary, at its end — so the command's moment is
/// no start, and only the result's is read.
///
/// ```json
/// {"type":"user","message":{"content":"<command-name>/compact</command-name>\n…"},
///  "timestamp":"2026-12-14T09:13:19.016Z",…}
/// {"type":"system","subtype":"local_command",
///  "content":"<local-command-stdout>Not enough messages to compact.</local-command-stdout>",
///  "timestamp":"2026-12-14T09:13:19.019Z",…}
/// {"type":"user","message":{"content":"<local-command-stdout>\u{1b}[2mCompacted (ctrl+o to see full summary)…"},…}
/// ```
///
/// The words of the result are not read: Claude Code has more of them than
/// were seen («Compaction canceled.», «Error during compaction: …», in its
/// binary), and any of them ends the command.
final class DarwinCompactionEnds: CompactionEndReading, @unchecked Sendable {
    /// The folders Claude Code keeps conversations in, one a working folder.
    typealias Folders = @Sendable () -> [URL]

    /// How much of a file's end is read the first time it is.
    static let firstLook = DarwinOwnerShellCommands.firstLook
    /// The most read at once: a file grown more since is read from that much
    /// before its end.
    static let mostRead = DarwinOwnerShellCommands.mostRead

    static let command = "<command-name>/compact</command-name>"
    static let results = ["<local-command-stdout>", "<local-command-stderr>"]

    private let folders: Folders
    private let lock = NSLock()
    private var places: [String: Place] = [:]

    private struct Place {
        let url: URL
        /// Where the next reading starts; none before the first.
        var offset: UInt64?
        /// Whether a command was read whose result is not, yet: it may stand
        /// in the next reading.
        var open = false
    }

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser, folders: Folders? = nil) {
        let projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.folders = folders ?? { ConversationStarts.folders(in: projects) }
    }

    func newEnds(sessionID: String) -> [CompactionEnd] {
        lock.withLock {
            guard var place = places[sessionID] ?? locate(sessionID) else { return [] }
            guard let read = ConversationTail.markedLines(
                place.url, from: place.offset, marks: ([Self.command] + Self.results).map { Array($0.utf8) },
                firstLook: Self.firstLook, mostRead: Self.mostRead
            ) else {
                // Gone: moved. Looked for again.
                places.removeValue(forKey: sessionID)
                return []
            }
            place.offset = read.next
            var ends: [CompactionEnd] = []
            for line in read.lines {
                switch Self.said(line) {
                case .command?:
                    place.open = true
                case let .result(at)?:
                    if place.open { ends.append(CompactionEnd(at: at)) }
                    place.open = false
                case nil:
                    break
                }
            }
            if places.count >= DarwinAgentSessionMetadataReader.cacheCapacity, places[sessionID] == nil {
                places = [:]
            }
            places[sessionID] = place
            return ends
        }
    }

    /// The conversation's file, not read yet. Under the lock.
    private func locate(_ sessionID: String) -> Place? {
        // An identifier that is not a conversation's never becomes part of a
        // path.
        guard DarwinClaudeJobReader.isConversationID(sessionID) else { return nil }
        for folder in folders() {
            let url = folder.appendingPathComponent(sessionID + ".jsonl")
            if ConversationTail.isFile(url) { return Place(url: url, offset: nil) }
        }
        return nil
    }

    enum Said: Equatable {
        case command
        case result(Date)
    }

    /// What one of Claude Code's lines says, if it is the owner's `/compact`
    /// or a command's result: a line of the conversation itself, not of a
    /// subagent's, whose words begin with the mark.
    static func said(_ line: Data) -> Said? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["isSidechain"] as? Bool != true,
              let at = (object["timestamp"] as? String).flatMap(DarwinOwnerShellCommands.moment)
        else { return nil }
        let words: String?
        switch object["type"] as? String {
        case "user":
            words = (object["message"] as? [String: Any])?["content"] as? String
        case "system":
            words = object["subtype"] as? String == "local_command" ? object["content"] as? String : nil
        default:
            words = nil
        }
        guard let words else { return nil }
        if words.hasPrefix(command) { return .command }
        if results.contains(where: words.hasPrefix) { return .result(at) }
        return nil
    }
}
