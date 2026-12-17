#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
#if os(Linux)
import SystemLibC
#endif
#if os(Linux)
import CSaqlumeLinux
#endif
import Foundation

/// When each session's conversation began, which its process may long
/// postdate: `claude --resume` and a codex window on an old thread start a new
/// process on an old conversation. The owner's word of 2026-11-07, «нужно и
/// время от начала беседы».
///
/// Nothing of a conversation is read. Claude Code writes a conversation to
/// `~/.claude/projects/<folder>/<id>.jsonl` from its first message, so the
/// file's birth is the moment, and the file is only looked at, never opened.
/// codex keeps the moment a thread was made in its table of threads
/// ([CodexThreadTable.createdAt(of:)]). agy is not asked: no file of its says
/// when a conversation began without its words.
///
/// A moment found is kept for as long as the helper lives: a conversation
/// does not begin twice. One not found is looked for again a while later —
/// Claude Code makes the file at the first message, not at the start.
struct ConversationStarts: Sendable {
    /// When a file was made; nothing when it is not there.
    typealias Birth = @Sendable (URL) -> Date?
    /// The folders Claude Code keeps conversations in, one a working folder.
    typealias Folders = @Sendable () -> [URL]
    /// When each of some codex threads was made; nothing when the table cannot
    /// be read.
    typealias Threads = @Sendable ([String]) -> [String: Date]?

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        birth: @escaping Birth = ConversationStarts.birth,
        folders: Folders? = nil,
        threads: Threads? = nil
    ) {
        let projects = home.appendingPathComponent(".claude/projects", isDirectory: true)
        self.birth = birth
        self.folders = folders ?? { ConversationStarts.folders(in: projects) }
        let table = CodexThreadTable(home: home)
        self.threads = threads ?? { table.createdAt(of: $0) }
    }

    /// How long a conversation not found waits before it is looked for again.
    static let lookAgain: TimeInterval = 30

    private let birth: Birth
    private let folders: Folders
    private let threads: Threads
    private var known: [String: Date] = [:]
    private var lookedAt: [String: Date] = [:]

    /// The beginnings of [conversations], each named by its vendor and its
    /// own identifier, keyed by that identifier; one not known is left out.
    mutating func starts(of conversations: [(vendor: AgentVendor, id: String)], now: Date) -> [String: Date] {
        var answer: [String: Date] = [:]
        var claude: [String] = []
        var codex: [String] = []
        for (vendor, id) in conversations {
            if let start = known[id] {
                answer[id] = start
                continue
            }
            if let looked = lookedAt[id], now.timeIntervalSince(looked) < Self.lookAgain { continue }
            switch vendor {
            // An identifier that is not a conversation's never becomes part of
            // a path.
            case .claude where DarwinClaudeJobReader.isConversationID(id): claude.append(id)
            case .codex: codex.append(id)
            default: continue
            }
        }
        if !claude.isEmpty {
            let folders = folders()
            for id in claude {
                lookedAt[id] = now
                for folder in folders {
                    guard let start = birth(folder.appendingPathComponent(id + ".jsonl")) else { continue }
                    answer[id] = start
                    known[id] = start
                    break
                }
            }
        }
        if !codex.isEmpty {
            for id in codex { lookedAt[id] = now }
            for (id, start) in threads(codex) ?? [:] {
                answer[id] = start
                known[id] = start
            }
        }
        if known.count > DarwinAgentSessionMetadataReader.cacheCapacity { known = answer }
        if lookedAt.count > DarwinAgentSessionMetadataReader.cacheCapacity {
            lookedAt = lookedAt.filter { now.timeIntervalSince($0.value) < Self.lookAgain }
        }
        return answer
    }

    /// The folders under [projects], one each working folder Claude Code was
    /// started in.
    static func folders(in projects: URL) -> [URL] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: projects.path)
        else { return [] }
        return names.filter { !$0.hasPrefix(".") }.map {
            projects.appendingPathComponent($0, isDirectory: true)
        }
    }

    /// When the file at [url] was made, by `stat`, which does not open it.
    static func birth(_ url: URL) -> Date? {
        #if os(macOS)
        var info = stat()
        guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let moment = info.st_birthtimespec
        return Date(timeIntervalSince1970: TimeInterval(moment.tv_sec) + TimeInterval(moment.tv_nsec) / 1e9)
        #else
        var seconds: Int64 = 0
        var nanoseconds: UInt32 = 0
        var mode: UInt32 = 0
        guard saqlume_birth_time(url.path, &seconds, &nanoseconds, &mode) == 0,
              mode & UInt32(SystemLibC.S_IFMT) == UInt32(SystemLibC.S_IFREG) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanoseconds) / 1e9)
        #endif
    }
}
