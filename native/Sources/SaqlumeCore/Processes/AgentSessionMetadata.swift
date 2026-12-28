#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What an agent publishes about its own session.
///
/// Claude Code writes this beside the transcript rather than inside it, so
/// reading it is not reading a conversation: the name is what the owner typed
/// into `/rename`, and the state is the agent's own word about what it is doing.
/// Who started a session: the owner at a terminal, or a program through the
/// agent's SDK.
///
/// The vendor's own word for this is `entrypoint`, and it is translated into
/// this one at the edge of reading rather than carried further. That vocabulary
/// belongs to Claude Code and may grow; the question this answers may not.
enum AgentSessionOrigin: String, Codable, Equatable, Sendable {
    case owner
    case program

    /// Who started a run, by the command line, for the vendor that says it
    /// nowhere else.
    ///
    /// agy writes no file about its session, and a run started to print one
    /// answer has nobody at a terminal: its next move is the program's that
    /// started it. Read as the owner's, its every `Stop` called him — and agy
    /// stops whenever it parks on a long command of its own, so `kj`'s
    /// `agy -p` called him twice in three minutes (2026-09-25).
    ///
    /// The flag read per vendor, because it is a spelling and not a meaning:
    /// `codex -p` names a profile. Claude Code is asked through its own file
    /// first, but `claude -p` writes none (2.1.351): a codex reviewer under
    /// `solo` ran one and the panel called the owner to it (2026-12-17). A
    /// file that names a program wins either way; one that names the owner
    /// cannot stand for a run that prints one answer and exits.
    /// codex says it with the subcommand instead — `exec`, its short `e`, and
    /// `review` run one turn and exit. Read as the owner's, that one `Stop`
    /// called him from under `solo` to a run already on its way out
    /// (2026-10-05). The subcommand is read past the options before it:
    /// `codex -m <model> exec` called him the same way (task 417).
    static func origin(of vendor: AgentVendor, arguments: EphemeralArguments?) -> AgentSessionOrigin {
        switch vendor {
        case .agy where arguments?.namesPrint == true: .program
        case .claude where arguments?.namesClaudePrint == true: .program
        case .codex where arguments?.namesCodexRunOnce == true: .program
        case .agy, .claude, .codex: .owner
        }
    }

    /// The subcommands of codex that take no turn from a person: each runs once
    /// and exits, so its stop is the end of the run and nobody's move.
    static let codexRunsWithoutATerminal: Set<String> = ["exec", "e", "review"]
}

struct AgentSessionMetadata: Equatable, Sendable {
    let name: String?
    let reportedState: AgentSessionState?
    let origin: AgentSessionOrigin

    /// What the session calls itself — the same identifiers its hook events
    /// carry, published by the process the events came from.
    ///
    /// The one thing that ties an event to a process. An event says which
    /// session it is and never which process, so the tracker used to answer
    /// that by vendor and directory, and refused to answer at all when one
    /// directory held two sessions. This is the process's own word, and it
    /// settles it.
    ///
    /// A list, because a process can be writing more than one thread at once.
    /// Claude Code and agy publish a single session; every live codex process on
    /// the owner's machine held two thread locks when this was measured
    /// (2026-09-14), and nothing outside the events says which of them a turn
    /// belongs to. An event naming any of them came from this process.
    let sessionIDs: [String]

    /// The first of them, for the one reader that needs a single name: the row's
    /// own identifier while no event has bound it.
    var sessionID: String? { sessionIDs.first }
    /// When the agent set the state it reports, by its own clock. Read for one
    /// comparison: whether the agent's word came after the hook's.
    let stateReportedAt: Date?

    /// Whether the sessions this process shows are kept by another process.
    ///
    /// Codex since 0.157.1: a window hands its threads to a shared server and
    /// holds none of them, so it has no identifier to publish, and the events
    /// its threads send come from the server. An end among them says that the
    /// server unloaded a thread — a minute after the last window let go of it,
    /// `/new` included — and not that this window closed. See
    /// `docs/records/2026-09-27-a-codex-session-behind-the-shared-server-design.md`.
    let sessionsKeptElsewhere: Bool

    /// Whether the thread on this window's screen is one nothing names yet.
    ///
    /// A window onto codex's shared server whose thread the server's threads
    /// do not place: one started by `/new` or by a fresh window, which codex
    /// writes down only at its first turn or its `/rename`. That is news, not
    /// silence — the row shows no name, and not the name of a thread it was
    /// on before.
    let showsUnknownThread: Bool

    /// The name the vendor's supervisor knows this session by, when the session
    /// runs in the background under it.
    ///
    /// Claude Code since 2.1.296: a session sent to the background goes on in a
    /// process of its own under `claude daemon`, and its file names the job it
    /// is. Its command line names nothing — it is started as the path of a
    /// version file — so this file is also the only thing that says the process
    /// is a session at all. See
    /// `docs/records/2026-10-11-a-claude-session-sent-to-the-background-design.md`.
    let jobID: String?

    /// The background session this window shows instead of running one itself.
    ///
    /// The other half of `jobID`: the window the session was sent to the
    /// background from stays open as a view of it, and its own file — the
    /// state included — stops being written at that minute. A window and a
    /// background session that name the same job are one conversation.
    let shownJobID: String?

    /// Whether the agent is waiting on a question rather than on a turn that
    /// ended.
    ///
    /// Claude Code writes `waiting` for the first and `idle` for the second,
    /// and for a session in a window the two are one state: the next move is
    /// the owner's, and the window is where he makes it. A background session
    /// no window shows is where they part. One that asks is blocked until he
    /// comes; one whose turn ended is a process the supervisor keeps warm, and
    /// asks for nothing. See
    /// `docs/records/2026-10-11-a-background-session-with-no-window-design.md`.
    let asksForAnAnswer: Bool

    /// When a spare process took its conversation, where that was long after
    /// the process began: the minute its file names as its start
    /// (`metadata(in:matching:)`). Nothing for a process that began with its
    /// conversation. A model the conversation named before it is a past
    /// run's (task 329).
    var takenAt: Date? = nil

    init(
        name: String?,
        reportedState: AgentSessionState?,
        origin: AgentSessionOrigin = .owner,
        stateReportedAt: Date? = nil,
        sessionID: String? = nil
    ) {
        self.init(
            name: name,
            reportedState: reportedState,
            origin: origin,
            stateReportedAt: stateReportedAt,
            sessionIDs: sessionID.map { [$0] } ?? []
        )
    }

    init(
        name: String?,
        reportedState: AgentSessionState?,
        origin: AgentSessionOrigin = .owner,
        stateReportedAt: Date? = nil,
        sessionIDs: [String],
        sessionsKeptElsewhere: Bool = false,
        showsUnknownThread: Bool = false,
        jobID: String? = nil,
        shownJobID: String? = nil,
        asksForAnAnswer: Bool = false
    ) {
        self.name = name
        self.reportedState = reportedState
        self.origin = origin
        self.stateReportedAt = stateReportedAt
        self.sessionIDs = sessionIDs
        self.sessionsKeptElsewhere = sessionsKeptElsewhere
        self.showsUnknownThread = showsUnknownThread
        self.jobID = jobID
        self.shownJobID = shownJobID
        self.asksForAnAnswer = asksForAnAnswer
    }

    /// A file carrying nothing but the default answer is still an empty file:
    /// `owner` is what a session is when nobody said otherwise, so it cannot be
    /// the thing that makes a file worth believing.
    var isEmpty: Bool {
        name == nil && reportedState == nil && origin == .owner && sessionIDs.isEmpty
            && !sessionsKeptElsewhere && !showsUnknownThread && jobID == nil && shownJobID == nil
    }
}

protocol AgentSessionMetadataReading: Sendable {
    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata?

    /// The name the owner gave a session known only by its identifier, for the
    /// process that publishes none and learns which session it is from an
    /// event. Nothing from a reader whose vendor names no session this way.
    func name(ofSession sessionID: String, vendor: AgentVendor) -> String?

    /// The threads a vendor's shared server holds loaded, for the windows that
    /// hold none of their own. Nothing — not an empty list — from a reader
    /// whose vendor has no such server, or when the server could not be asked:
    /// a window then keeps what it had.
    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]?

    /// The folder of settings of its own a process was started with; nothing
    /// for the usual one, and from a reader that knows of no other.
    func settingsFolder(of identity: ProcessIdentity, vendor: AgentVendor) -> String?
}

extension AgentSessionMetadataReading {
    func name(ofSession sessionID: String, vendor: AgentVendor) -> String? {
        nil
    }

    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        nil
    }

    func settingsFolder(of identity: ProcessIdentity, vendor: AgentVendor) -> String? {
        nil
    }
}

/// A thread a shared server holds loaded: which one, where the owner started
/// it, when the server loaded it, and the name it goes by if it has one.
///
/// Where and when are what tie it to a window, which holds nothing of its own:
/// a window runs in the directory its threads are started in, and the thread
/// on its screen is the one loaded last — `/new` loads a new one and leaves the
/// old one loaded for a minute.
struct LoadedAgentThread: Equatable, Sendable {
    let id: String
    /// Nothing for a window's thread its vendor has not written down yet:
    /// loaded, and some window's, but nobody can say whose.
    let cwd: String?
    let loadedAt: Date
    let name: String?
    /// The folder of settings of its own its server keeps
    /// (`AgentSessionMetadataReading.settingsFolder`); nil for the usual one.
    var folder: String? = nil
}

struct NoAgentSessionMetadataReader: AgentSessionMetadataReading {
    init() {}

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        nil
    }
}

/// Reads `~/.claude/sessions/<pid>.json`, which Claude Code keeps for every
/// session it is running.
///
/// Read out of it: the name, the status and the time the status was set, the
/// session identifier, who started the session, the background job it is or
/// shows, and the two times that prove whose file it is. Everything else in
/// that file — former names, the socket path — is left alone, and the
/// transcript beside it is never opened.
final class DarwinAgentSessionMetadataReader: AgentSessionMetadataReading, @unchecked Sendable {
    /// Seconds are not enough on their own: `idle` and `busy` are the same
    /// length, and an agent that stops and is prompted again inside one second
    /// rewrites the file at the same size. The nanoseconds tell those apart.
    struct Stamp: Equatable, Sendable {
        let modified: Int
        var nanoseconds: Int = 0
        let size: off_t
    }

    /// A name is shown, not parsed, so the only limits that matter are the ones
    /// that keep a broken file from becoming a broken screen.
    static let maximumNameByteCount = 120

    /// The agent records its own start a moment after the kernel does, so the
    /// two never match exactly. A minute is far tighter than the gap between a
    /// process and any later one that could inherit its identifier.
    static let startTolerance: TimeInterval = 60

    init(
        directories: [AgentVendor: URL] = DarwinAgentSessionMetadataReader.defaultDirectories(),
        contents: @escaping @Sendable (URL) -> Data? = { try? Data(contentsOf: $0) },
        stamp: @escaping @Sendable (URL) -> Stamp? = DarwinAgentSessionMetadataReader.currentStamp
    ) {
        self.directories = directories
        self.contents = contents
        self.stamp = stamp
    }

    private let directories: [AgentVendor: URL]
    private let contents: @Sendable (URL) -> Data?
    private let stamp: @Sendable (URL) -> Stamp?
    private let lock = NSLock()
    private var cached: [Int32: (stamp: Stamp, metadata: AgentSessionMetadata?)] = [:]
    /// How many processes are remembered at once. The readers beside this one
    /// count by the same number and for the same reason: a machine does not run
    /// this many agents, so the cap is a guard against a leak rather than a
    /// policy about memory.
    static let cacheCapacity = 256

    /// Codex publishes no such file: its sessions exist as rollout transcripts,
    /// which are exactly what this must not read.
    static func defaultDirectories() -> [AgentVendor: URL] {
        [.claude: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/sessions", isDirectory: true)]
    }

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        guard let directory = directories[vendor] else { return nil }
        let url = directory.appendingPathComponent("\(identity.pid).json")
        guard let current = stamp(url) else {
            lock.withLock { cached.removeValue(forKey: identity.pid) }
            return nil
        }
        if let entry = lock.withLock({ cached[identity.pid] }), entry.stamp == current {
            return entry.metadata
        }
        let metadata = contents(url).flatMap { Self.metadata(in: $0, matching: identity) }
        lock.withLock {
            if cached.count >= Self.cacheCapacity, cached[identity.pid] == nil {
                cached.removeValue(forKey: cached.keys.first ?? identity.pid)
            }
            cached[identity.pid] = (current, metadata)
        }
        return metadata
    }

    /// The file outlives the session that wrote it — stale ones were sitting in
    /// that directory when this was written — so the process has to answer for
    /// itself before anything it left behind is believed.
    static func metadata(in data: Data, matching identity: ProcessIdentity) -> AgentSessionMetadata? {
        guard data.count <= 64 * 1024,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (object["pid"] as? NSNumber)?.int32Value,
              pid == identity.pid,
              let startedAt = (object["startedAt"] as? NSNumber)?.doubleValue else {
            return nil
        }
        let claimed = startedAt / 1_000
        let actual = TimeInterval(identity.startTime) / 1_000_000
        // A spare process the supervisor handed a conversation writes the
        // minute it was taken as its start, a day after the process began for
        // the one measured (2026-10-11). The start of the process itself is in
        // the file beside it, and is the better proof of the two.
        let processStart = Self.processStart(named: object["procStart"] as? String)
        guard abs(claimed - actual) <= startTolerance
            || processStart.map({ abs($0 - actual) <= startTolerance }) == true else { return nil }
        // Until then a spare is a process and no conversation.
        guard object["spare"] as? Bool != true else { return nil }

        var metadata = AgentSessionMetadata(
            name: sanitized(name: object["name"] as? String),
            reportedState: state(named: object["status"] as? String),
            origin: origin(namedBy: object["entrypoint"] as? String),
            stateReportedAt: (object["statusUpdatedAt"] as? NSNumber).map {
                Date(timeIntervalSince1970: $0.doubleValue / 1_000)
            },
            sessionIDs: sanitizedSessionID(object["sessionId"] as? String).map { [$0] } ?? [],
            jobID: sanitizedSessionID(object["jobId"] as? String),
            shownJobID: sanitizedSessionID(object["parkedJobId"] as? String),
            asksForAnAnswer: object["status"] as? String == "waiting"
        )
        if abs(claimed - actual) > startTolerance {
            metadata.takenAt = Date(timeIntervalSince1970: claimed)
        }
        return metadata.isEmpty ? nil : metadata
    }

    /// The start of the process as Claude Code writes it: what `ps -o lstart`
    /// prints for it in UTC — «Sat Oct 10 14:12:21 2026», a day of one digit
    /// padded with a space. Anything else is no time at all.
    ///
    /// Taken apart by hand: the names in it are the C locale's whatever the
    /// machine speaks, and a parser that asks the locale would stop reading
    /// them on a machine that speaks something else.
    static func processStart(named text: String?) -> TimeInterval? {
        guard let text, text.utf8.count <= 64 else { return nil }
        let fields = text.split(separator: " ")
        guard fields.count == 5,
              let month = monthNames.firstIndex(of: String(fields[1])),
              let day = Int(fields[2]), (1...31).contains(day),
              let year = Int(fields[4]), (1970...9999).contains(year) else { return nil }
        let clock = fields[3].split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard clock.count == 3,
              let hour = clock[0], (0..<24).contains(hour),
              let minute = clock[1], (0..<60).contains(minute),
              let second = clock[2], (0...60).contains(second) else { return nil }
        var parts = tm()
        parts.tm_year = Int32(year - 1900)
        parts.tm_mon = Int32(month)
        parts.tm_mday = Int32(day)
        parts.tm_hour = Int32(hour)
        parts.tm_min = Int32(minute)
        parts.tm_sec = Int32(second)
        return TimeInterval(timegm(&parts))
    }

    private static let monthNames = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    /// The identifier is only ever compared with the one a hook event carries
    /// and never shown, so what is refused here is what could not be either:
    /// nothing, something too long to be an identifier, or something with a
    /// control character in it.
    static func sanitizedSessionID(_ sessionID: String?) -> String? {
        guard let sessionID else { return nil }
        let trimmed = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= 128,
              !trimmed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return nil
        }
        return trimmed
    }

    static func sanitized(name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= maximumNameByteCount,
              !trimmed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return nil
        }
        return trimmed
    }

    /// The entry points that name a program rather than a person.
    ///
    /// The list names the exception, the way the list of service subcommands
    /// does. An entry point this build has never seen — or none at all, which is
    /// what an older agent writes — is the owner's, so a session nobody can
    /// classify behaves exactly as every session does today. The cost of the
    /// mistake is a row in the wrong half of a list; the cost of the opposite
    /// default would be the owner's own work quietly demoted.
    ///
    /// Every SDK of Claude Code's, as 2.1.302 counts them: the plugin that
    /// keeps the owner's memory wrote `sdk-cli` until its observer sessions
    /// began writing `sdk-ts` on 2026-10-17 and stood among his work again.
    static let programEntryPoints: Set<String> = ["sdk-cli", "sdk-ts", "sdk-py"]

    static func origin(namedBy entryPoint: String?) -> AgentSessionOrigin {
        guard let entryPoint, programEntryPoints.contains(entryPoint) else {
            return .owner
        }
        return .program
    }

    /// Only the words this build understands. A status it has never seen leaves
    /// the state to processor use rather than inventing a meaning for it.
    ///
    /// The vocabulary belongs to the vendor and it grows, and both words added
    /// after the first two were added because the owner saw the panel say the
    /// wrong thing. `waiting`, with a `waitingFor` of «input needed» beside it,
    /// was the state of the one session actually blocked on him — drawn without a
    /// mark, because the word was unknown. `shell` was the state of a session
    /// with a job running under it, drawn grey for the same reason: the agent's
    /// own tree was quiet while the job it had started did the work.
    ///
    /// So `idle` and `waiting` both mean the next move is his — one is a turn
    /// that ended, the other a question on screen, and nothing on the panel asks
    /// which — and `busy` is work.
    ///
    /// `shell` was read as work too until the owner met the other half of it: a
    /// job that never ends leaves the row saying «working» for as long as the
    /// machine is up, and he stopped coming to sessions that were waiting for
    /// him. It has a word of its own now, and the tracker counts how long it
    /// holds.
    static func state(named status: String?) -> AgentSessionState? {
        switch status {
        case "busy": .working
        case "shell": .backgroundJob
        case "idle", "waiting": .waitingInput
        default: nil
        }
    }

    static let currentStamp: @Sendable (URL) -> Stamp? = { url in
        var status = stat()
        guard stat(url.path, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            return nil
        }
        return Stamp(
            modified: status.st_mtimespec.tv_sec,
            nanoseconds: status.st_mtimespec.tv_nsec,
            size: status.st_size
        )
    }
}
