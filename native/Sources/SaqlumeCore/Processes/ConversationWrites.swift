#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// When a conversation's file was last written, for the contexts a helper
/// reads back at its start (`SessionContextBook.forget(outrunBy:)`): a
/// conversation written well after its number was heard did something the
/// helper did not hear of — a `/compact` while it was down — and its number
/// may be one it no longer has. Named as a seam so that a case does not read
/// the conversations of whoever runs it.
protocol ConversationWritesReading: Sendable {
    /// The last write of each of some Claude Code conversations, by id; one
    /// whose file is not found is left out.
    func lastWritten(ofClaude conversations: [String]) -> [String: Date]
}

/// Claude Code's `~/.claude/projects/<folder>/<id>.jsonl`, looked at by
/// `stat` and never opened, as `ConversationStarts` does.
struct DarwinConversationWrites: ConversationWritesReading {
    private let projects: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
    }

    func lastWritten(ofClaude conversations: [String]) -> [String: Date] {
        // An identifier that is not a conversation's never becomes part of a
        // path.
        let ids = conversations.filter(DarwinClaudeJobReader.isConversationID)
        guard !ids.isEmpty else { return [:] }
        let folders = ConversationStarts.folders(in: projects)
        var answer: [String: Date] = [:]
        for id in ids {
            for folder in folders {
                guard let written = Self.modified(folder.appendingPathComponent(id + ".jsonl")) else { continue }
                answer[id] = max(written, answer[id] ?? .distantPast)
            }
        }
        return answer
    }

    /// When the file at [url] was last written, by `stat`.
    static func modified(_ url: URL) -> Date? {
        var info = stat()
        guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let moment = info.st_mtimespec
        return Date(timeIntervalSince1970: TimeInterval(moment.tv_sec) + TimeInterval(moment.tv_nsec) / 1e9)
    }
}
