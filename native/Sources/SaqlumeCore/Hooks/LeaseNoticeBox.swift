import CryptoKit
import Foundation

/// Words the helper has for one agent session about a phone lease, kept until
/// that session's next tool call takes them. A box of the same kind in a
/// folder of its own ([summaryFolder]) keeps the reminders of a session's
/// line «Сейчас» (`SessionSummaryBook.staleStep`).
///
/// The helper cannot speak to a session; the session's own hook can. So the
/// helper leaves a file a notice beside its socket, named for the session,
/// and the hook bridge's guard, which runs before each of the session's
/// commands, reads the folder, takes the session's notices and hands their
/// text to the agent as context.
/// See `docs/records/2026-11-06-lease-handover-design.md`, «Как узнаёт
/// сессия».
///
/// Nothing here fails loudly: a notice that cannot be read is a notice that
/// did not come, and the lease's own end still holds.
public struct LeaseNoticeBox: Sendable {
    /// The most taken or read at once: a longer notice is cut, not refused,
    /// and the notices past it wait for the next call.
    static let maximumBytes = 16 * 1024

    let directory: URL

    /// The folder of the lease notices.
    public static let leaseFolder = "lease-notices"

    /// The folder of the reminders of a session's line: apart from the
    /// lease's, as the guard takes them from the session itself only, not
    /// from a subagent of it.
    public static let summaryFolder = "summary-notices"

    /// The folder of what the owner did in the tracker to an item of a
    /// session, which the window did not type into its console: taken, like
    /// the reminders, by the session's own calls only.
    public static let trackerFolder = "tracker-notices"

    /// The folder of the summaries due at the end of a turn
    /// (`SummaryStopGuard`): one notice a session, left at the owner's
    /// message and gone with the session's next suggestions.
    public static let summaryDueFolder = "summary-due"

    /// The folder of the writing systems of the owner's last messages
    /// (`WritingScript`): one word a session, left at the owner's message and
    /// read, not taken, at the end of each of the session's turns
    /// (`SummaryStopGuard`).
    public static let ownerScriptFolder = "owner-script"

    /// The box beside the helper's socket, in its `run` folder.
    public init(socketURL: URL, folder: String = leaseFolder) {
        directory = socketURL.deletingLastPathComponent()
            .appendingPathComponent(folder, isDirectory: true)
    }

    /// The file of one session. The id is the agent's to choose, so it is
    /// hashed rather than trusted as a name. A box of one word a session
    /// ([put], [read]) keeps the word here; the notices [post] leaves have
    /// names of their own after it ([noticeMark]). A helper before
    /// 2026-12-01 kept all of a session's notices here, one paragraph each.
    func file(vendor: AgentVendor, sessionID: String) -> URL {
        let digest = SHA256.hash(data: Data("\(vendor.rawValue)\u{0}\(sessionID)".utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(vendor.rawValue)-\(name)", isDirectory: false)
    }

    /// What follows the name of the session's file in the name of one of its
    /// notices: then the moment it was posted, in nanoseconds of twenty
    /// digits so that names sort as moments do, and a UUID.
    static let noticeMark = ".notice-"

    /// Leaves `text` for the session, after whatever it has not taken yet.
    ///
    /// A file of its own under a new name: nothing in the box is read or
    /// written over, so posts at once from the helper's threads and takes at
    /// once from the session's calls give every notice once. A post that read
    /// the session's one file and wrote it anew lost a notice another thread
    /// posted meanwhile and brought back what a bridge took in between
    /// (`tool/notice_model`).
    func post(_ text: String, vendor: AgentVendor, sessionID: String) throws {
        try post(text, vendor: vendor, sessionID: sessionID, at: clock_gettime_nsec_np(CLOCK_REALTIME))
    }

    private func post(_ text: String, vendor: AgentVendor, sessionID: String, at moment: UInt64) throws {
        let digits = String(moment)
        let name = file(vendor: vendor, sessionID: sessionID).lastPathComponent + Self.noticeMark
            + String(repeating: "0", count: max(0, 20 - digits.count)) + digits + "-" + UUID().uuidString
        try write(text, as: name)
    }

    /// Leaves `text` for the session in place of whatever it has not taken.
    func put(_ text: String, vendor: AgentVendor, sessionID: String) throws {
        let own = file(vendor: vendor, sessionID: sessionID)
        for url in waiting(vendor: vendor, sessionID: sessionID) where url != own {
            try? FileManager.default.removeItem(at: url)
        }
        try write(text, as: own.lastPathComponent)
    }

    /// Hands the notices waiting for session `old` on to session `new`: the
    /// session went on under another id (`/clear`), and its calls name only
    /// that one now. Each notice keeps the moment in its name, so they are
    /// taken among the new one's by when they were posted; the one file
    /// goes on as the oldest notice. A notice a bridge takes meanwhile is
    /// passed by: it was read.
    func handOn(vendor: AgentVendor, from old: String, to new: String) {
        let from = file(vendor: vendor, sessionID: old)
        let to = file(vendor: vendor, sessionID: new).lastPathComponent
        for url in waiting(vendor: vendor, sessionID: old) {
            let tail = url == from
                ? Self.noticeMark + String(repeating: "0", count: 20) + "-" + UUID().uuidString
                : String(url.lastPathComponent.dropFirst(from.lastPathComponent.count))
            _ = rename(url.path, directory.appendingPathComponent(to + tail, isDirectory: false).path)
        }
    }

    /// Takes away the session's notices unread, if there are any.
    func remove(vendor: AgentVendor, sessionID: String) {
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Takes the notice `text` out of the box; true when it was there. The
    /// rest stays for the session's next call.
    ///
    /// The file is moved aside before it counts as taken out: a bridge that
    /// moved it first took it, and the notice is not there to take out. The
    /// words of a file never change once it has its name, so the words read
    /// before the move are the words moved. In the file a helper before
    /// 2026-12-01 left, `text` is one of its paragraphs; the rest goes back
    /// as a notice older than any other.
    func withdraw(_ text: String, vendor: AgentVendor, sessionID: String) -> Bool {
        let own = file(vendor: vendor, sessionID: sessionID)
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            guard let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if url != own {
                guard content == text, let aside = moveAside(url, as: "withdrawn") else { continue }
                try? FileManager.default.removeItem(at: aside)
                return true
            }
            var paragraphs = content.components(separatedBy: "\n\n")
            guard let index = paragraphs.firstIndex(of: text),
                  let aside = moveAside(url, as: "withdrawn")
            else { continue }
            defer { try? FileManager.default.removeItem(at: aside) }
            paragraphs.remove(at: index)
            if !paragraphs.isEmpty {
                try? post(paragraphs.joined(separator: "\n\n"), vendor: vendor, sessionID: sessionID, at: 0)
            }
            return true
        }
        return false
    }

    /// The session's notices, left where they are, oldest first; nil when
    /// there are none.
    func read(vendor: AgentVendor, sessionID: String) -> String? {
        gather(vendor: vendor, sessionID: sessionID) { $0 }
    }

    /// The session's notices, oldest first, removed as they are read; nil
    /// when there are none.
    ///
    /// Each file is moved aside before it is read: of two bridges taking at
    /// once, each notice goes to one, and a notice posted meanwhile waits for
    /// the next call. Notices past [maximumBytes] wait for it too.
    func take(vendor: AgentVendor, sessionID: String) -> String? {
        gather(vendor: vendor, sessionID: sessionID) { moveAside($0, as: "taken") }
    }

    /// The words of the session's notices, oldest first and up to
    /// [maximumBytes], each read from where `reach` puts it: the notice
    /// itself, or nil to pass it by. A file that is not the notice itself is
    /// removed once read.
    private func gather(vendor: AgentVendor, sessionID: String, reach: (URL) -> URL?) -> String? {
        var texts: [String] = []
        var left = Self.maximumBytes
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            guard left > 0 else { break }
            guard let source = reach(url) else { continue }
            defer { if source != url { try? FileManager.default.removeItem(at: source) } }
            guard let handle = try? FileHandle(forReadingFrom: source) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: left), !data.isEmpty else { continue }
            left -= data.count
            texts.append(String(decoding: data, as: UTF8.self))
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n\n")
    }

    /// The files of the session's notices, oldest first: its own file, when a
    /// box of one word or an older helper left it, then the notices [post]
    /// left, by the moments in their names.
    private func waiting(vendor: AgentVendor, sessionID: String) -> [URL] {
        let own = file(vendor: vendor, sessionID: sessionID).lastPathComponent
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        let notices = names.filter { $0.hasPrefix(own + Self.noticeMark) }.sorted()
        return ((names.contains(own) ? [own] : []) + notices).map {
            directory.appendingPathComponent($0, isDirectory: false)
        }
    }

    /// Moves `url` to a hidden name of its own, which no session's notices
    /// start with; nil when it is not there to move: another moved it first.
    private func moveAside(_ url: URL, as kind: String) -> URL? {
        let aside = directory.appendingPathComponent(".\(kind)-\(getpid())-\(UUID().uuidString)", isDirectory: false)
        return rename(url.path, aside.path) == 0 ? aside : nil
    }

    /// Writes `text` under `name`, whole or not at all: first to a hidden
    /// name no reader looks at, then moved there. A file already there under
    /// `name` is replaced.
    private func write(_ text: String, as name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let draft = directory.appendingPathComponent(".writing-\(getpid())-\(UUID().uuidString)", isDirectory: false)
        do {
            try Data(text.utf8).write(to: draft)
            guard rename(draft.path, directory.appendingPathComponent(name, isDirectory: false).path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
    }
}
