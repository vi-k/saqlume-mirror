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

    /// [noticeMark] of a notice for a session of a known process. A bridge
    /// before task 179 knows no process and would take the notice of
    /// another process under the same id: it looks for [noticeMark] only,
    /// and this one it passes by until the helper publishes a new bridge.
    static let processNoticeMark = ".pnotice-"

    /// What follows the UUID of a notice for a session of a known process:
    /// then the process, its pid, start and uid joined by dashes.
    static let processMark = ".p"

    /// The end of the name of a notice for [process]; nothing for none.
    static func mark(_ process: ProcessIdentity?) -> String {
        process.map { processMark + "\($0.pid)-\($0.startTime)-\($0.uid)" } ?? ""
    }

    /// What follows the UUID of a notice that wakes its session, before the
    /// process mark: then the number of the tracker's item it is about, 0
    /// for none known (task 277). The window wakes a session asleep that has
    /// one; the bridge reads the notice as any other, by its words.
    static let wakeMark = ".w"

    /// The item of the waking notice named [name], nil for a notice that
    /// wakes nobody.
    static func wake(ofNotice name: String) -> Int? {
        guard let range = name.range(of: wakeMark, options: .backwards),
              name[..<range.lowerBound].contains(noticeMark) || name[..<range.lowerBound].contains(processNoticeMark)
        else { return nil }
        let digits = name[range.upperBound...].prefix { $0.isASCII && $0.isNumber }
        let rest = name[range.upperBound...].dropFirst(digits.count)
        guard !digits.isEmpty, rest.isEmpty || rest.hasPrefix(processMark) else { return nil }
        return Int(digits)
    }

    /// The moment the notice named [name] was posted, in nanoseconds since
    /// the epoch; 0 for one of an older helper's file.
    static func posted(ofNotice name: String) -> UInt64 {
        UInt64(moment(of: name).prefix { $0.isASCII && $0.isNumber }) ?? 0
    }

    /// The process the notice named [name] is for, nil for one of no known
    /// process.
    static func process(ofNotice name: String) -> ProcessIdentity? {
        guard name.contains(processNoticeMark), let range = name.range(of: processMark, options: .backwards)
        else {
            return nil
        }
        let parts = name[range.upperBound...].split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let pid = Int32(parts[0]), let start = UInt64(parts[1]), let uid = uid_t(parts[2])
        else { return nil }
        return ProcessIdentity(pid: pid, startTime: start, uid: uid)
    }

    /// Leaves `text` for the session, after whatever it has not taken yet;
    /// for its calls from [process] only, while that process runs, when
    /// given: the same id in another process is a conversation `/resume`d
    /// there (task 179).
    ///
    /// A file of its own under a new name: nothing in the box is read or
    /// written over, so posts at once from the helper's threads and takes at
    /// once from the session's calls give every notice once. A post that read
    /// the session's one file and wrote it anew lost a notice another thread
    /// posted meanwhile and brought back what a bridge took in between
    /// (`tool/notice_model`).
    ///
    /// With [wake], the notice wakes the session, asleep, about item [wake]
    /// of a tracker (`wakeMark`, task 277).
    func post(
        _ text: String, vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil, wake: Int? = nil
    ) throws {
        try post(
            text, vendor: vendor, sessionID: sessionID, at: clock_gettime_nsec_np(CLOCK_REALTIME), process: process,
            wake: wake)
    }

    private func post(
        _ text: String, vendor: AgentVendor, sessionID: String, at moment: UInt64, process: ProcessIdentity? = nil,
        wake: Int? = nil
    ) throws {
        // In parts: Swift 6.1 gives up type-checking the whole as one sum.
        let digits = String(moment)
        let kind: String = process == nil ? Self.noticeMark : Self.processNoticeMark
        let stamp: String = String(repeating: "0", count: max(0, 20 - digits.count)) + digits
        let woken: String = wake.map { Self.wakeMark + String(max(0, $0)) } ?? ""
        let base: String = file(vendor: vendor, sessionID: sessionID).lastPathComponent
        let name = [base, kind, stamp, "-", UUID().uuidString, woken, Self.mark(process)].joined()
        try write(text, as: name)
    }

    /// The notices waiting for the session that wake it (`wakeMark`): when
    /// each was posted, and the item it is about.
    func wakes(vendor: AgentVendor, sessionID: String) -> [(posted: UInt64, item: Int)] {
        waiting(vendor: vendor, sessionID: sessionID).compactMap { url in
            let name = url.lastPathComponent
            return Self.wake(ofNotice: name).map { (Self.posted(ofNotice: name), $0) }
        }
    }

    /// The session's notices one by one, oldest first, each removed as it
    /// is read, as `take` removes them, with the item each waking one is
    /// about: what the window types into the console of a session it woke
    /// (`tracker_notes_take`, task 277). Notices past [maximumBytes] wait.
    func takeEach(vendor: AgentVendor, sessionID: String) -> [(text: String, wake: Int?)] {
        var taken: [(text: String, wake: Int?)] = []
        var left = Self.maximumBytes
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            guard left > 0 else { break }
            guard let aside = moveAside(url, as: "taken") else { continue }
            defer { try? FileManager.default.removeItem(at: aside) }
            guard let handle = try? FileHandle(forReadingFrom: aside) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: left), !data.isEmpty else { continue }
            left -= data.count
            taken.append((String(decoding: data, as: UTF8.self), Self.wake(ofNotice: url.lastPathComponent)))
        }
        return taken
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
    ///
    /// Of [process], when given, only what it holds by `heldBy`: a notice
    /// for another process that runs is that one's, a conversation
    /// `/resume`d there under `old` (task 179). Every notice for [process]
    /// goes, under whatever id it was told: one told under an id the
    /// process left before, late after the cycle renamed it. [bare] false
    /// keeps under `old` the notices of no process: another running process
    /// carries `old` too, and which of the two they were for, nothing says.
    func handOn(
        vendor: AgentVendor, from old: String, to new: String, process: ProcessIdentity? = nil,
        running: (ProcessIdentity) -> Bool = { _ in true }, bare: Bool = true
    ) {
        let from = file(vendor: vendor, sessionID: old)
        let to = file(vendor: vendor, sessionID: new).lastPathComponent
        for url in waiting(vendor: vendor, sessionID: old) {
            let addressee = Self.process(ofNotice: url.lastPathComponent)
            if let process, let addressee, addressee != process, running(addressee) { continue }
            if addressee == nil, !bare, process != nil { continue }
            let tail = url == from
                ? Self.noticeMark + String(repeating: "0", count: 20) + "-" + UUID().uuidString
                : String(url.lastPathComponent.dropFirst(from.lastPathComponent.count))
            _ = rename(url.path, directory.appendingPathComponent(to + tail, isDirectory: false).path)
        }
        guard let process, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        else { return }
        for name in names
        where name.hasPrefix(vendor.rawValue + "-") && !name.hasPrefix(to + Self.processNoticeMark)
            && Self.process(ofNotice: name) == process {
            guard let mark = name.range(of: Self.processNoticeMark) else { continue }
            _ = rename(
                directory.appendingPathComponent(name, isDirectory: false).path,
                directory.appendingPathComponent(to + name[mark.lowerBound...], isDirectory: false).path)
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
    ///
    /// With [process], a notice for another process under the same id stays:
    /// it is that one's (task 179).
    func withdraw(_ text: String, vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil) -> Bool {
        let own = file(vendor: vendor, sessionID: sessionID)
        for url in waiting(vendor: vendor, sessionID: sessionID) {
            if let process, let addressee = Self.process(ofNotice: url.lastPathComponent), addressee != process {
                continue
            }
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
    ///
    /// With [reader], the bridge's processes: of the session's notices, those
    /// `NoticeReader.takes`, and besides them a notice for one of its
    /// processes under any id, one told it before the cycle renamed it
    /// (task 179).
    func take(vendor: AgentVendor, sessionID: String, reader: NoticeReader? = nil) -> String? {
        gather(vendor: vendor, sessionID: sessionID, reader: reader) { moveAside($0, as: "taken") }
    }

    /// The words of the session's notices, oldest first and up to
    /// [maximumBytes], each read from where `reach` puts it: the notice
    /// itself, or nil to pass it by. A file that is not the notice itself is
    /// removed once read.
    private func gather(
        vendor: AgentVendor, sessionID: String, reader: NoticeReader? = nil, reach: (URL) -> URL?
    ) -> String? {
        var texts: [String] = []
        var left = Self.maximumBytes
        for url in waiting(vendor: vendor, sessionID: sessionID, reader: reader) {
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
    /// left, by the moments in their names. With [reader], as `take` says.
    private func waiting(vendor: AgentVendor, sessionID: String, reader: NoticeReader? = nil) -> [URL] {
        let own = file(vendor: vendor, sessionID: sessionID).lastPathComponent
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        func ownName(_ name: String) -> Bool {
            name.hasPrefix(own + Self.noticeMark) || name.hasPrefix(own + Self.processNoticeMark)
        }
        var notices = names.filter { ownName($0) && reader?.takes(Self.process(ofNotice: $0)) ?? true }
        if let reader, !reader.ancestors.isEmpty {
            notices += names.filter { name in
                name.hasPrefix(vendor.rawValue + "-") && !ownName(name)
                    && Self.process(ofNotice: name).map(reader.ancestors.contains) == true
            }
        }
        notices.sort { Self.moment(of: $0) < Self.moment(of: $1) }
        return ((names.contains(own) ? [own] : []) + notices).map {
            directory.appendingPathComponent($0, isDirectory: false)
        }
    }

    /// What sorts a notice among others: its name from the moment on.
    private static func moment(of name: String) -> Substring {
        (name.range(of: noticeMark) ?? name.range(of: processNoticeMark)).map { name[$0.upperBound...] } ?? name[...]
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

/// Whose notices a hook bridge takes: the process of its session, and which
/// processes still run. A notice for a process is the bridge's when that
/// process is its session's, or no longer runs, by the session's id then
/// (`heldBy`, task 179).
struct NoticeReader: Sendable {
    /// The process of the bridge's session: the nearest above it that runs
    /// the agent itself (`chain`). Under a service of the agent's that holds
    /// no session the bridge can read, the processes below the service; with
    /// no agent above at all, every process above. Called `ancestors` for the
    /// days it always held every process above: a session started inside
    /// another one's command then took the outer session's notices.
    let ancestors: Set<ProcessIdentity>
    let running: @Sendable (ProcessIdentity) -> Bool
    /// The bridge runs under Codex's shared server, which runs the threads
    /// of every window: no process is the thread's own, and its id alone
    /// names it, so a notice under that id is its own whatever process it
    /// names (task 179).
    var anyProcess = false
    /// The process of the bridge's session, when the chain shows one: what
    /// the guard's question names as the caller (`check_device_command`).
    var session: ProcessIdentity?

    /// Whether a notice for [process] under the reader's own id is its own.
    func takes(_ process: ProcessIdentity?) -> Bool {
        guard let process, !anyProcess else { return true }
        return ancestors.contains(process) || !running(process)
    }

    /// One process above the bridge, nearest first: its identity, what it was
    /// started as (`argv[0]`) and its subcommand (`argv[1]`).
    struct Step: Sendable {
        let process: ProcessIdentity
        let invocation: String?
        let first: String?
    }

    /// The reader of a bridge of [vendor] with [chain] above it: the session
    /// is the nearest process started as the vendor's agent
    /// (`AgentRecognizer.invokes`), unless that run serves others
    /// (`AgentRecognizer.serves`): then no session is named and nothing
    /// above the service is the bridge's. Codex's shared server
    /// (`app-server`) makes the reader take any process's notice under its
    /// id. A chain with
    /// no such process keeps all of it, as the bridge read it before: its
    /// notices are not lost to a session started some other way.
    static func reading(
        _ chain: [Step], vendor: AgentVendor, running: @escaping @Sendable (ProcessIdentity) -> Bool
    ) -> NoticeReader {
        guard let at = chain.firstIndex(where: { AgentRecognizer.invokes(vendor, $0.invocation) }) else {
            return NoticeReader(ancestors: Set(chain.map(\.process)), running: running)
        }
        let session = chain[at]
        if vendor == .codex, session.first == "app-server" {
            return NoticeReader(ancestors: [], running: running, anyProcess: true)
        }
        // The nearest run that serves others — claude's supervisor, a
        // background session's terminal — is a border, not the session: taken
        // for one, the supervisor made the owner's words foreign to the
        // process holding the task (2026-12-09). Nothing above it is the
        // bridge's either: the supervisor is a child of the session that
        // started it, and its words would count for that one. No process is
        // named then, and the words go by the session's id.
        if AgentRecognizer.serves(vendor, session.first) {
            return NoticeReader(ancestors: Set(chain[..<at].map(\.process)), running: running)
        }
        return NoticeReader(ancestors: [session.process], running: running, session: session.process)
    }

    /// The bridge's own, read with libproc and the processes' arguments. A
    /// process libproc does not show, another user's among them, counts as
    /// not running.
    static func own(vendor: AgentVendor) -> NoticeReader {
        let system = DarwinLibprocSystem()
        let arguments = DarwinEphemeralArgumentReader()
        var chain: [Step] = []
        var pid = getppid()
        for _ in 0..<64 {
            guard pid > 1, let metadata = try? system.processMetadata(pid: pid) else { break }
            let read = (try? arguments.arguments(of: metadata.identity)) ?? EphemeralArguments()
            chain.append(Step(process: metadata.identity, invocation: read.invocation, first: read.first))
            pid = metadata.parentPID
        }
        return reading(chain, vendor: vendor) { process in
            (try? DarwinLibprocSystem().processMetadata(pid: process.pid))??.identity == process
        }
    }
}
