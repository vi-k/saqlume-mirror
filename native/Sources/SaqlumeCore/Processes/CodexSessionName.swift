#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The name the owner gave a codex session, taken from the two files codex
/// leaves beside its transcripts.
///
/// Codex publishes no session file the way Claude Code does, and its rollout
/// transcripts are exactly what must not be read. But it does leave two things
/// that are not transcripts, and between them they answer the question: a lock
/// file whose *name* is the identifier of the thread the process is writing, and
/// an index whose lines carry the name of each thread. Neither is opened for
/// anything else — the design record is
/// `docs/records/2026-09-08-codex-session-name-design.md`, and the measurements
/// behind every rule below are in it.
///
/// Only the name. The state of a codex session goes on being inferred from
/// processor use: the index says nothing about what the agent is doing, and
/// guessing it from the time of the last line would pass off a file's timestamp
/// as the agent's own word.
final class CodexSessionNameReader: AgentSessionMetadataReading, @unchecked Sendable {
    /// The paths of the files a process has open. Its own seam because it is the
    /// one part that needs a live process, and a case that needed one could
    /// check nothing at all.
    typealias OpenFiles = @Sendable (Int32) -> [String]

    /// The bytes of the index, read the same way the neighbouring reader reads
    /// its file.
    typealias Contents = @Sendable (URL) -> Data?

    /// The stamp of a file, so the index is read again only when it changes.
    typealias Stamping = @Sendable (URL) -> DarwinAgentSessionMetadataReader.Stamp?

    /// Where each of some threads was started, from codex's own table of them;
    /// nothing when the table cannot be read.
    typealias ThreadRecords = @Sendable ([String]) -> [String: CodexThreadTable.Record]?

    /// When a lock file was made, which is when its thread was loaded.
    typealias LoadTime = @Sendable (URL) -> Date?

    /// Whether a window of codex marked a thread as its own.
    typealias WindowMark = @Sendable (String) -> Bool

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        codexHome: URL? = nil,
        openFiles: @escaping OpenFiles = CodexSessionNameReader.livePaths,
        contents: @escaping Contents = { try? Data(contentsOf: $0) },
        stamp: @escaping Stamping = DarwinAgentSessionMetadataReader.currentStamp,
        threadRecords: ThreadRecords? = nil,
        loadedAt: @escaping LoadTime = CodexSessionNameReader.modificationDate,
        markedByWindow: WindowMark? = nil
    ) {
        let codexHome = codexHome ?? home.appendingPathComponent(".codex", isDirectory: true)
        self.locksDirectory = codexHome.appendingPathComponent("thread-writer-locks", isDirectory: true)
        self.indexURL = codexHome.appendingPathComponent("session_index.jsonl")
        self.openFiles = openFiles
        self.contents = contents
        self.stamp = stamp
        self.threadRecords = threadRecords ?? CodexThreadTable(codexHome: codexHome).records(of:)
        self.loadedAt = loadedAt
        self.markedByWindow = markedByWindow ?? Self.windowMarks(codexHome: codexHome)
    }

    private let locksDirectory: URL
    private let indexURL: URL
    private let openFiles: OpenFiles
    private let contents: Contents
    private let stamp: Stamping
    private let threadRecords: ThreadRecords
    private let loadedAt: LoadTime
    private let markedByWindow: WindowMark
    private let lock = NSLock()
    private var indexStamp: DarwinAgentSessionMetadataReader.Stamp?
    private var names: [String: Thread] = [:]

    /// What the index says about one thread: the last name it was given, and
    /// when that line was written.
    struct Thread: Equatable, Sendable {
        let name: String
        let updatedAt: String
    }

    /// An index bigger than this is not an index this build understands. The
    /// owner's held 74 lines in 14.7 KB when this was written; a megabyte is
    /// room to grow by a factor of seventy and still a refusal rather than an
    /// afternoon of parsing.
    static let maximumIndexByteCount = 1024 * 1024

    /// The threads a process is writing, and the name of whichever of them has
    /// one.
    ///
    /// Nothing here is remembered between cycles. It used to be — the answer was
    /// kept until the stamp of the index moved, because a rename appends a line
    /// to it and so does a thread that has just been named. But a thread nobody
    /// names appends nothing, and `codex exec` names none of its own: the index
    /// knew nothing at all of the run that went wrong on 2026-09-14, so an
    /// answer remembered for it would have stood for the life of the process.
    /// The identifiers now say which events belong to this process, and a stale
    /// one binds a session to the wrong thread. What the memory saved is one
    /// call to `libproc` per codex session per cycle — 0.041 ms measured on the
    /// owner's machine 2026-09-14, on a cycle of five seconds that holds two or
    /// three such sessions.
    ///
    /// An answer without a name in it is still an answer, which is the other
    /// half of the same day's finding: a run the index has never heard of has no
    /// name to show, and its events still have to find their way home.
    ///
    /// And so is an answer without a thread. Since 0.157.1 a window hands its
    /// threads to a shared server, which holds every lock — measured on the
    /// owner's machine 2026-09-27: the window held a terminal, `/dev/null` and
    /// a lock of codex's own launcher, and not one thread. That window says its
    /// threads are kept elsewhere. A process whose descriptors could not be
    /// read at all says nothing: it may be either.
    ///
    /// The name is never an agent's thread's. `codex exec` holds the lock of
    /// the guardian review it starts for its approvals as well as its own, and
    /// codex names the guardian «Guardian review» and the run nothing: on
    /// 2026-11-21 that was the name of every probe's `codex exec`, and its
    /// entries in the tracker were signed with it. codex's table of threads
    /// says which are an agent's (`CodexThreadTable.Record.isTopLevel`); a
    /// thread it has no row for yet, or a table that will not read, keeps its
    /// say. The threads are claimed all the same.
    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        // Asked before anything is read: a Claude session must not cost a scan
        // of its file descriptors to be told that this reader has nothing.
        guard vendor == .codex else { return nil }
        let open = openFiles(identity.pid)
        guard !open.isEmpty else { return nil }
        let identifiers = Self.threadIdentifiers(openFiles: open, in: locksDirectory)
        guard !identifiers.isEmpty else {
            return AgentSessionMetadata(
                name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true)
        }
        let records = threadRecords(identifiers)
        let owners = identifiers.filter { records?[$0]?.isTopLevel != false }
        return AgentSessionMetadata(
            name: Self.name(among: owners, in: currentThreads()),
            reportedState: nil,
            sessionIDs: identifiers
        )
    }

    /// The name of a thread known only by its identifier: the window onto the
    /// shared server learns it from the events bound to its row, not from any
    /// lock. The same index and the same rule — the last line about a thread.
    func name(ofSession sessionID: String, vendor: AgentVendor) -> String? {
        guard vendor == .codex else { return nil }
        return currentThreads()[sessionID]?.name
    }

    /// The threads codex's shared server holds loaded: the locks it has open,
    /// each placed by codex's own table of threads and timed by its lock.
    ///
    /// The lock is taken the second a thread is loaded — before any turn — and
    /// given up a minute after the last window lets go of it, so the locks are
    /// what is loaded now and the lock's time is when. The table says where the
    /// thread was started and whether the owner started it: the server loads a
    /// second thread of its own half a second after every window's, which the
    /// table never hears of, and a subagent is there under its parent's
    /// directory. Neither is a window's thread. Measured on the owner's machine
    /// 2026-09-27; the design record is
    /// `docs/records/2026-09-27-a-codex-session-behind-the-shared-server-design.md`.
    ///
    /// The table hears of a window's thread late, though: codex writes a thread
    /// down at its first turn, its `/rename` or its unloading, and not when
    /// `/new` or a fresh window starts it — a thread started by `/new` at
    /// 19:27:03 was still not there two minutes later. Such a thread is still
    /// loaded, and the window marks it as its own; it comes back with no
    /// directory, because none is written anywhere yet.
    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        guard vendor == .codex, !servers.isEmpty else { return nil }
        var identifiers: [String] = []
        var listed = false
        for server in servers {
            let open = openFiles(server.pid)
            listed = listed || !open.isEmpty
            for identifier in Self.threadIdentifiers(openFiles: open, in: locksDirectory)
            where !identifiers.contains(identifier) {
                identifiers.append(identifier)
            }
        }
        // A running server has files open; none at all is a list that would
        // not read, and says nothing about what it holds.
        guard listed else { return nil }
        guard !identifiers.isEmpty else { return [] }
        guard let records = threadRecords(identifiers) else { return nil }
        let names = currentThreads()
        return identifiers.compactMap { identifier in
            let cwd: String?
            if let record = records[identifier] {
                guard record.isTopLevel else { return nil }
                cwd = record.cwd
            } else {
                guard markedByWindow(identifier) else { return nil }
                cwd = nil
            }
            guard let loaded = loadedAt(locksDirectory.appendingPathComponent(
                "\(identifier).lock", isDirectory: false))
            else { return nil }
            return LoadedAgentThread(
                id: identifier, cwd: cwd, loadedAt: loaded, name: names[identifier]?.name)
        }
    }

    /// The marks codex's windows leave: an empty file named for each thread a
    /// window onto the shared server starts, in
    /// `~/.codex/tui-thread-reference-capabilities`. codex keeps them to
    /// remember which of its threads may use a tool of the window's; here the
    /// name of the file is all that is read — measured on the owner's machine
    /// 2026-09-27, one for every thread of a window since the server came up
    /// and none for its companions. The mark stays after its thread is gone,
    /// so it says whose a loaded thread is, and never whether one is loaded.
    static func windowMarks(codexHome: URL) -> WindowMark {
        let directory = codexHome.appendingPathComponent(
            "tui-thread-reference-capabilities", isDirectory: true)
        return { identifier in
            guard !identifier.isEmpty, !identifier.contains("/") else { return false }
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(
                atPath: directory.appendingPathComponent(identifier, isDirectory: false).path,
                isDirectory: &isDirectory
            ) && !isDirectory.boolValue
        }
    }

    /// The index, read again only when its stamp has moved.
    private func currentThreads() -> [String: Thread] {
        guard let current = stamp(indexURL) else {
            lock.withLock {
                indexStamp = nil
                names = [:]
            }
            return [:]
        }
        if let cached = lock.withLock({ indexStamp == current ? names : nil }) {
            return cached
        }
        let parsed = contents(indexURL).map(Self.threads(in:)) ?? [:]
        lock.withLock {
            indexStamp = current
            names = parsed
        }
        return parsed
    }

    /// The thread identifiers a process is writing, taken from the names of the
    /// lock files it holds open.
    ///
    /// The name of the file and nothing inside it: the identifier is the whole
    /// of what a lock has to say.
    static func threadIdentifiers(openFiles: [String], in directory: URL) -> [String] {
        let prefix = directory.path.hasSuffix("/") ? directory.path : directory.path + "/"
        var found: [String] = []
        for path in openFiles where path.hasPrefix(prefix) && path.hasSuffix(".lock") {
            let name = String(path.dropFirst(prefix.count).dropLast(".lock".count))
            // A lock in a directory under this one is not this process's thread,
            // and a name with a separator in it is not an identifier.
            guard !name.isEmpty, !name.contains("/") else { continue }
            found.append(name)
        }
        return found
    }

    /// Which of the identifiers a process holds is the one worth showing.
    ///
    /// The named one, and the newest of them if several are named. Measured on
    /// the owner's own session 2026-09-08: the process held two locks and only
    /// one of them was in the index at all, while both files carried the same
    /// modification time to the second — so the index is what decides, and the
    /// filesystem cannot.
    static func name(among identifiers: [String], in threads: [String: Thread]) -> String? {
        var best: Thread?
        for identifier in identifiers {
            guard let thread = threads[identifier] else { continue }
            if let current = best, current.updatedAt >= thread.updatedAt { continue }
            best = thread
        }
        return best?.name
    }

    /// The last line the index carries about each thread.
    ///
    /// The file is appended to, so a thread renamed twice appears twice and the
    /// later line is the answer. A line that will not parse is skipped rather
    /// than fatal: this file belongs to another program, and a half-written last
    /// line is an ordinary thing to meet in an append-only log.
    static func threads(in data: Data) -> [String: Thread] {
        guard data.count <= maximumIndexByteCount,
              let text = String(data: data, encoding: .utf8) else { return [:] }
        var threads: [String: Thread] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let bytes = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let identifier = object["id"] as? String, !identifier.isEmpty,
                  let name = DarwinAgentSessionMetadataReader.sanitized(
                    name: object["thread_name"] as? String)
            else { continue }
            // Strings rather than dates: the index writes ISO-8601 in UTC, which
            // sorts as text exactly as it sorts as time, and a date parsed to be
            // compared once is a parser that can disagree with the file.
            let updatedAt = object["updated_at"] as? String ?? ""
            if let seen = threads[identifier], seen.updatedAt > updatedAt { continue }
            threads[identifier] = Thread(name: name, updatedAt: updatedAt)
        }
        return threads
    }

    /// When a file was last changed. A lock is never written to — its name is
    /// the whole of it — so for a lock that is when it was made.
    static func modificationDate(of url: URL) -> Date? {
        var found = stat()
        guard stat(url.path, &found) == 0 else { return nil }
        return Date(
            timeIntervalSince1970: TimeInterval(found.st_mtimespec.tv_sec)
                + TimeInterval(found.st_mtimespec.tv_nsec) / 1_000_000_000)
    }

    /// The paths of every file a process has open, asked of `libproc`.
    ///
    /// Works for another process of the same user without privileges — measured
    /// on the owner's codex session 2026-09-08, thirty-seven descriptors and no
    /// refusal. A process that has gone, or one that belongs to somebody else,
    /// answers with nothing rather than with an error: this is a name on a row,
    /// and a machine without it shows the row it shows today.
    static func livePaths(for pid: Int32) -> [String] {
        #if os(macOS)
        let sized = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard sized > 0 else { return [] }
        // Room for the descriptors opened between the two calls: the count comes
        // back from a running process and is stale the moment it arrives.
        let capacity = Int(sized) / MemoryLayout<proc_fdinfo>.stride + 32
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
        let listed = descriptors.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard listed > 0 else { return [] }
        let count = min(Int(listed) / MemoryLayout<proc_fdinfo>.stride, capacity)
        var paths: [String] = []
        for index in 0..<count
        where descriptors[index].proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let read = proc_pidfdinfo(
                pid, descriptors[index].proc_fd, PROC_PIDFDVNODEPATHINFO, &info,
                Int32(MemoryLayout<vnode_fdinfowithpath>.size))
            guard read > 0 else { continue }
            let path = withUnsafePointer(to: &info.pvip.vip_path) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                    String(cString: $0)
                }
            }
            if !path.isEmpty { paths.append(path) }
        }
        return paths
        #else
        // The targets of `/proc/<pid>/fd`: files are paths, the rest
        // (`socket:[N]`, `pipe:[N]`, `anon_inode:…`) is not.
        let proc = ProcFileSystem()
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: proc.path("\(pid)/fd")) else {
            return []
        }
        return names.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }.compactMap { name in
            guard let target = proc.link("\(pid)/fd/\(name)").target, target.hasPrefix("/") else { return nil }
            return target
        }
        #endif
    }
}

/// Every reader there is, asked in turn until one has something to say.
///
/// One dependency for the tracker rather than one per vendor, and the order of
/// asking in one place. A reader that does not know a vendor answers `nil`
/// without reading anything, so the cost of asking all of them is the cost of
/// the one that answers.
struct AgentSessionMetadataReaders: AgentSessionMetadataReading {
    init(_ readers: [any AgentSessionMetadataReading]) {
        self.readers = readers
    }

    private let readers: [any AgentSessionMetadataReading]

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        for reader in readers {
            if let metadata = reader.metadata(for: identity, vendor: vendor) {
                return metadata
            }
        }
        return nil
    }

    func name(ofSession sessionID: String, vendor: AgentVendor) -> String? {
        for reader in readers {
            if let name = reader.name(ofSession: sessionID, vendor: vendor) {
                return name
            }
        }
        return nil
    }

    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        let answers = readers.compactMap { $0.threads(loadedBy: servers, vendor: vendor) }
        return answers.isEmpty ? nil : answers.flatMap { $0 }
    }
}
