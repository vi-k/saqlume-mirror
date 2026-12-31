import Foundation

/// A conversation Claude Code keeps as a background job, as the job's own file
/// says: `~/.claude/jobs/<job>/state.json`.
///
/// Nine things are read out of that file and nothing else: the name, the
/// folder, Claude Code's word about the turn, when the file was last written,
/// which conversation it is, the login it signs in with, when the job was
/// made, the kinds of work it still has out, and the questions of a picker
/// that stands in its console. The rest of the
/// file is the work itself in the conversation's own words — what it was
/// asked, what it answered — and none of it leaves the parse. See
/// `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
struct ClaudeJob: Equatable, Sendable {
    /// The job's directory, eight hexadecimal digits: the name `claude agents`
    /// lists it by and `claude attach` takes.
    let id: String
    let name: String?

    /// Where the conversation works, whole, as the file writes it. Folded to
    /// `~` where it is published, the way the folder of a process is.
    let cwd: String

    /// Claude Code's word about the turn rather than about the process:
    /// `working`, `blocked` — the conversation waits for the owner's answer —
    /// `done` and `failed` in 2.1.300. `done` stands on live conversations too.
    let state: String?

    /// When Claude Code last wrote the file. The supervisor writes it when it
    /// takes the conversation's process away — measured on `dartboard`
    /// 2026-10-15, a second after the line about it in its journal — so for a
    /// conversation with no process this is when it was unloaded.
    let updatedAt: Date?

    /// The conversation, as a hook event and a session file name it. Only ever
    /// compared, never shown.
    ///
    /// The one the job goes on with: `resumeSessionId`, and `sessionId` only
    /// in a file without it. `sessionId` is the conversation the job was made
    /// with and stays when the conversation moves on. On `format` 2026-10-15
    /// it moved on at 17:08, and when the job was brought back at 22:18 its
    /// process carried `resumeSessionId`: read by `sessionId`, the job's row
    /// named a conversation no row carried, and the silence the owner gave it
    /// found no heir.
    let sessionID: String?

    /// The login the job saved, as `providerEnv` holds it: the variables of
    /// the window the job was started from, which Claude Code lays over the
    /// environment of whichever process it hands the job to — at the handover,
    /// and again at every respawn. Only the two that pick the store; the rest
    /// of `providerEnv` is the owner's provider and goes no further.
    ///
    /// `sprint_57 plan` and TT-2375 on 2026-10-17: run by spares whose own
    /// environments named no login and `c2`, both saved `c1`, and `/usage` in
    /// TT-2375 said `c1`.
    let login: ClaudeLogin

    /// When Claude Code made the job, which is the moment the window sent the
    /// conversation to the background. What ties a job to the window's own
    /// conversation when the job was given a new one: see
    /// `ClaudeJobReading.forgottenName(of:)`.
    let createdAt: Date?

    /// The kinds of work the job has out while its turn is over, as
    /// `inFlight.kinds` names them — `local_agent` for a subagent,
    /// `local_bash` for a shell — and nothing more of it. Read beside `state`:
    /// `working` written after a stop is the job waiting on this, not on the
    /// owner.
    let inFlight: [String]

    /// Whether the job says it has no work out at all: `inFlight` is there,
    /// its kinds are none and every count beside them is nought. A job with
    /// no `inFlight` says nothing either way, and this is false for it.
    let nothingOut: Bool

    /// Whether the job names work out: a kind in `inFlight`, or a count
    /// there above nought. The other way round from [nothingOut]: `blocked`
    /// says the owner has the move, and only work named outright says the
    /// turn waits on something besides him (task 434). A file with no
    /// `inFlight` names none.
    let workOut: Bool

    /// The Claude Code the job was last run by, as `cliVersion` names it:
    /// what an unloaded conversation's card says it ran on. Nothing for a word
    /// that is no version.
    let cliVersion: String?

    /// What the job says it is doing, as `detail` puts it: the step under way
    /// while a turn runs, and the session's own line about where it stands when
    /// the turn ends — «жду замер субагента по голоду на островах». The line
    /// `claude agents` shows. One line of no more than `maximumDetailByteCount`
    /// bytes, nothing when it says nothing.
    let detail: String?

    /// The questions of the picker (`AskUserQuestion`) that stands in the
    /// job's console, as `block.questions` holds them; none without one.
    ///
    /// Claude Code 2.1.358 writes them the moment the session's own file
    /// says `waiting`, and takes them away the moment the picker is answered
    /// or left by Esc (measured 2026-12-25). A process killed under its
    /// picker leaves them there until the conversation is taken up again, so
    /// alone they do not say that anything is asked now
    /// (`ConsoleQuestionWatch`). A question's header and whether it takes
    /// several options are not in the file: the header is none here, and
    /// `multiSelect` false says nothing. For the row in the snapshot and
    /// nothing else: never stored, logged or exported.
    let questions: [PickerQuestion]

    init(
        id: String,
        name: String?,
        cwd: String,
        state: String?,
        updatedAt: Date?,
        sessionID: String?,
        login: ClaudeLogin = .unnamed,
        createdAt: Date? = nil,
        inFlight: [String] = [],
        nothingOut: Bool = false,
        cliVersion: String? = nil,
        detail: String? = nil,
        workOut: Bool? = nil,
        questions: [PickerQuestion] = []
    ) {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.state = state
        self.updatedAt = updatedAt
        self.sessionID = sessionID
        self.login = login
        self.createdAt = createdAt
        self.inFlight = inFlight
        self.nothingOut = nothingOut
        self.cliVersion = cliVersion
        self.detail = detail
        self.workOut = workOut ?? !inFlight.isEmpty
        self.questions = questions
    }
}

protocol ClaudeJobReading: Sendable {
    /// The jobs there are, by directory, and none when the directory cannot be
    /// listed.
    func jobIDs() -> [String]

    /// What the job's file says, and nothing when it says nothing this build
    /// can read.
    func job(id: String) -> ClaudeJob?

    /// The name the owner gave the conversation and Claude Code did not keep:
    /// the last `/rename` the conversation's own transcript holds, for a job
    /// whose file names it nothing. Nothing when the job is named, or the
    /// transcript holds no name.
    ///
    /// Claude Code 2.1.302 writes a `/rename` typed in a window into the
    /// transcript alone. When the window then sends the conversation to the
    /// background, the job is made without the name, its process goes by the
    /// job's digits, and a respawn reads the job's file and not the
    /// transcript: `75ce4004` and `f7276d63` on 2026-10-17, both renamed
    /// `saqlume-2` before they went. A `/rename` inside the job writes the
    /// job's file, and then this is nothing again.
    ///
    /// A window with no turn in it yet hands the background a new
    /// conversation rather than its own: `fbe0dec7` the same day, made two
    /// seconds after `/rename saq` in a window on `4469fca9`, with no transcript
    /// of its own and nothing in its file that names `4469fca9`. The name is
    /// then the window's: the window's session file names the job while the
    /// window is open, and after it closed the window's transcript was written
    /// last the moment it handed the job over.
    func forgottenName(of job: ClaudeJob) -> String?

    /// The conversation the job goes on with as Claude Code's own
    /// transcript holds its end (`ClaudeTranscriptConversation`), read only
    /// when asked. Nothing when the job names no conversation or it has no
    /// transcript.
    func conversationSource(of job: ClaudeJob) -> ConversationSource?

    /// Where that transcript is.
    func transcript(of job: ClaudeJob) -> URL?
}

extension ClaudeJobReading {
    func forgottenName(of job: ClaudeJob) -> String? { nil }
    func conversationSource(of job: ClaudeJob) -> ConversationSource? { nil }
    func transcript(of job: ClaudeJob) -> URL? { nil }
}

struct NoClaudeJobReader: ClaudeJobReading {
    func jobIDs() -> [String] { [] }
    func job(id: String) -> ClaudeJob? { nil }
}

/// Reads `~/.claude/jobs`, where Claude Code keeps a directory for every
/// background conversation, live or unloaded, until its own cleanup takes it.
///
/// Its own reader rather than a question to `claude agents --json`: the
/// command reads these same files, through a binary of 250 MB, and a cycle
/// every five seconds is no place to start one.
final class DarwinClaudeJobReader: ClaudeJobReading, @unchecked Sendable {
    typealias Stamp = DarwinAgentSessionMetadataReader.Stamp

    /// A file of 2.1.300 is three to five kilobytes. The cap keeps a broken one
    /// from becoming a broken cycle; a file over it gives no row, as a file that
    /// does not parse gives none.
    static let maximumFileByteCount = 256 * 1024

    /// How much of the end of a transcript is searched for its name. Claude
    /// Code writes the name again as the conversation goes on, so that its own
    /// list finds it near the end: across the 237 named transcripts on the
    /// owner's machine 2026-10-17 the last one stood at most 34 kilobytes from
    /// the end.
    static let transcriptTailByteCount = 64 * 1024

    /// How much of the start is read when the end holds no name: the name a
    /// conversation was given before its first turn is its first line.
    static let transcriptHeadByteCount = 4 * 1024

    /// How far from the moment the job was made the window's transcript was
    /// written last, for a window that is gone: 2.7 seconds after on
    /// `fbe0dec7`, the same millisecond on `f520f47f`. The `/rename` itself can
    /// stand any time before: 21 seconds on `f520f47f`.
    static let windowHandoverSlack: TimeInterval = 10

    /// How long after a job was made a window that hands it over may still be
    /// late to say so, and a look that found nothing is taken again.
    static let windowHandoverGrace: TimeInterval = 60

    init(
        directory: URL = DarwinClaudeJobReader.defaultDirectory(),
        transcripts: URL = DarwinClaudeJobReader.defaultTranscriptDirectory(),
        sessions: URL = DarwinClaudeJobReader.defaultSessionDirectory(),
        list: @escaping @Sendable (URL) -> [String]? = DarwinClaudeJobReader.directoryNames,
        contents: @escaping @Sendable (URL) -> Data? = { try? Data(contentsOf: $0) },
        excerpt: @escaping @Sendable (URL) -> (head: Data, tail: Data)? = DarwinClaudeJobReader.excerpt,
        stamp: @escaping @Sendable (URL) -> Stamp? = DarwinAgentSessionMetadataReader.currentStamp,
        transcriptConversation: @escaping @Sendable (URL) -> [ConversationEntry] = ClaudeTranscriptConversation.read
    ) {
        self.transcriptConversation = transcriptConversation
        self.directory = directory
        self.transcripts = transcripts
        self.sessions = sessions
        self.list = list
        self.contents = contents
        self.excerpt = excerpt
        self.stamp = stamp
    }

    private let directory: URL
    private let transcripts: URL
    private let sessions: URL
    private let list: @Sendable (URL) -> [String]?
    private let contents: @Sendable (URL) -> Data?
    private let excerpt: @Sendable (URL) -> (head: Data, tail: Data)?
    private let stamp: @Sendable (URL) -> Stamp?
    private let transcriptConversation: @Sendable (URL) -> [ConversationEntry]
    private let lock = NSLock()
    private var cached: [String: (stamp: Stamp, job: ClaudeJob?)] = [:]
    private var forgotten: [String: (stamp: Stamp, name: String?)] = [:]
    private var inherited: [String: String?] = [:]
    private var moved: [String: URL] = [:]

    static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/jobs", isDirectory: true)
    }

    static func defaultSessionDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/sessions", isDirectory: true)
    }

    static func defaultTranscriptDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    func jobIDs() -> [String] {
        // Everything else in there is not a job: `pins.json` stands beside them.
        (list(directory) ?? []).filter(Self.isJobID).sorted()
    }

    func job(id: String) -> ClaudeJob? {
        guard Self.isJobID(id) else { return nil }
        let url = directory
            .appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent("state.json")
        guard let current = stamp(url) else {
            lock.withLock { cached.removeValue(forKey: id) }
            return nil
        }
        if let entry = lock.withLock({ cached[id] }), entry.stamp == current {
            return entry.job
        }
        let job = contents(url).flatMap { Self.job(id: id, in: $0) }
        lock.withLock {
            if cached.count >= DarwinAgentSessionMetadataReader.cacheCapacity, cached[id] == nil {
                cached.removeValue(forKey: cached.keys.first ?? id)
            }
            cached[id] = (current, job)
        }
        return job
    }

    func forgottenName(of job: ClaudeJob) -> String? {
        guard job.name == nil else { return nil }
        return ownName(of: job) ?? windowName(of: job)
    }

    /// The name the job's own conversation holds: its title file, and failing
    /// that its transcript, read again only when the file moves.
    private func ownName(of job: ClaudeJob) -> String? {
        guard let session = job.sessionID else { return nil }
        let folder = conversationDirectory(of: job, session: session)
        let file = folder.appendingPathComponent(session, isDirectory: true)
            .appendingPathComponent("custom-title.json")
        if let name = cachedName(key: "title-" + job.id, url: file, read: {
            self.contents($0).flatMap(Self.titleFileName(in:))
        }) {
            return name
        }
        return cachedName(key: "transcript-" + job.id, url: folder.appendingPathComponent(session + ".jsonl")) {
            self.excerpt($0).flatMap { Self.lastName(head: $0.head, tail: $0.tail) }
        }
    }

    /// The name of the window's own conversation, for a job given a new one.
    ///
    /// The window that is still open names the job as the one it parked, and
    /// its own conversation, in its session file. One that is gone left its
    /// transcript as it was the moment it handed the job over: in the job's
    /// folder, the renamed conversation no job goes on with whose transcript
    /// was written last nearest the moment the job was made. Found once a
    /// job; a look that found nothing is taken again while the job is young.
    private func windowName(of job: ClaudeJob) -> String? {
        if let known = lock.withLock({ inherited[job.id] }) { return known }
        let folder = projectDirectory(of: job)
        let name = (parkingWindow(of: job) ?? handingWindow(of: job, in: folder)).flatMap { window in
            contents(folder.appendingPathComponent(window, isDirectory: true)
                .appendingPathComponent("custom-title.json")).flatMap(Self.titleFileName(in:))
        }
        let young = job.createdAt.map { Date().timeIntervalSince($0) < Self.windowHandoverGrace } ?? false
        guard name != nil || !young else { return nil }
        lock.withLock {
            if inherited.count >= DarwinAgentSessionMetadataReader.cacheCapacity, inherited[job.id] == nil {
                inherited.removeValue(forKey: inherited.keys.first ?? job.id)
            }
            inherited[job.id] = .some(name)
        }
        return name
    }

    /// The conversation of the window whose session file names the job as
    /// the one it parked: `6ee8f8a2`, renamed `saq3`, beside `f520f47f`.
    private func parkingWindow(of job: ClaudeJob) -> String? {
        openWindows().first { $0.parked == job.id && $0.conversation != job.sessionID }?.conversation
    }

    /// For a window that is gone: one still open would have named the job as
    /// the one it parked, and an open window writes its transcript all along,
    /// so the conversations of open windows are not looked at by time.
    private func handingWindow(of job: ClaudeJob, in folder: URL) -> String? {
        guard let made = job.createdAt?.timeIntervalSince1970 else { return nil }
        let taken = Set(jobIDs().compactMap { self.job(id: $0)?.sessionID } + openWindows().map(\.conversation))
        var best: (gap: TimeInterval, window: String)?
        for entry in list(folder) ?? [] where Self.isConversationID(entry) && !taken.contains(entry) {
            guard stamp(folder.appendingPathComponent(entry, isDirectory: true)
                .appendingPathComponent("custom-title.json")) != nil,
                  let written = stamp(folder.appendingPathComponent(entry + ".jsonl")) else { continue }
            let gap = abs(TimeInterval(written.modified) + TimeInterval(written.nanoseconds) / 1_000_000_000 - made)
            guard gap <= Self.windowHandoverSlack else { continue }
            if best.map({ gap < $0.gap }) ?? true { best = (gap, entry) }
        }
        return best?.window
    }

    /// The conversation of each session file, and the job it parked if any.
    private func openWindows() -> [(conversation: String, parked: String?)] {
        (list(sessions) ?? []).filter { $0.hasSuffix(".json") }.compactMap { entry in
            guard let data = contents(sessions.appendingPathComponent(entry)), data.count <= 64 * 1024,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let conversation = object["sessionId"] as? String,
                  Self.isConversationID(conversation) else { return nil }
            return (conversation, object["parkedJobId"] as? String)
        }
    }

    private func cachedName(key: String, url: URL, read: (URL) -> String?) -> String? {
        guard let current = stamp(url) else {
            lock.withLock { _ = forgotten.removeValue(forKey: key) }
            return nil
        }
        if let entry = lock.withLock({ forgotten[key] }), entry.stamp == current {
            return entry.name
        }
        let name = read(url)
        lock.withLock {
            if forgotten.count >= DarwinAgentSessionMetadataReader.cacheCapacity, forgotten[key] == nil {
                forgotten.removeValue(forKey: forgotten.keys.first ?? key)
            }
            forgotten[key] = (current, name)
        }
        return name
    }

    /// `custom-title.json`, which Claude Code 2.1.302 writes beside a
    /// conversation on every `/rename`: `{"customTitle":"saq"}`.
    static func titleFileName(in data: Data) -> String? {
        guard data.count <= transcriptHeadByteCount,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return DarwinAgentSessionMetadataReader.sanitized(name: object["customTitle"] as? String)
    }

    /// A conversation's identifier as Claude Code names its folders: a UUID.
    static func isConversationID(_ name: String) -> Bool {
        UUID(uuidString: name) != nil
    }

    /// Where Claude Code keeps the conversation the job goes on with: a folder
    /// named after the job's own, every character but a letter or a digit
    /// turned into `-`, under the configuration folder the job saved, or the
    /// folder there that holds it ([conversationDirectory]). Nothing for a job
    /// that names no conversation.
    func transcript(of job: ClaudeJob) -> URL? {
        guard let session = job.sessionID else { return nil }
        return conversationDirectory(of: job, session: session).appendingPathComponent(session + ".jsonl")
    }

    func conversationSource(of job: ClaudeJob) -> ConversationSource? {
        guard let url = transcript(of: job), let written = stamp(url) else { return nil }
        return ConversationSource(stamp: written, read: { [read = transcriptConversation] in read(url) })
    }

    /// The folder of `projects` that holds the conversation [session]: the
    /// one named after the job's folder, else whichever holds its transcript,
    /// the newest when several do, else the job's own again.
    ///
    /// Claude Code moves the conversation of a job that went into a worktree
    /// under the worktree's folder, title file and all, while `cwd` of the
    /// job's file stays at the checkout (`hisbible`, 2026-11-15). The folder
    /// found is kept while the transcript is in it.
    private func conversationDirectory(of job: ClaudeJob, session: String) -> URL {
        let root = projectsRoot(of: job)
        let own = root.appendingPathComponent(Self.projectFolder(of: job.cwd), isDirectory: true)
        func transcript(in folder: URL) -> Stamp? { stamp(folder.appendingPathComponent(session + ".jsonl")) }
        if transcript(in: own) != nil { return own }
        let key = root.path + " " + session
        if let known = lock.withLock({ moved[key] }), transcript(in: known) != nil { return known }
        var newest: (stamp: Stamp, folder: URL)?
        for entry in list(root) ?? [] {
            let folder = root.appendingPathComponent(entry, isDirectory: true)
            guard let written = transcript(in: folder) else { continue }
            if newest.map({ Self.isAfter(written, $0.stamp) }) ?? true { newest = (written, folder) }
        }
        lock.withLock {
            if let newest {
                if moved.count >= DarwinAgentSessionMetadataReader.cacheCapacity, moved[key] == nil {
                    moved.removeValue(forKey: moved.keys.first ?? key)
                }
                moved[key] = newest.folder
            } else {
                moved.removeValue(forKey: key)
            }
        }
        return newest?.folder ?? own
    }

    private static func isAfter(_ one: Stamp, _ other: Stamp) -> Bool {
        (one.modified, one.nanoseconds) > (other.modified, other.nanoseconds)
    }

    /// The job's folder of `projects`, named after its own; the windows that
    /// hand a job over are looked for there.
    private func projectDirectory(of job: ClaudeJob) -> URL {
        projectsRoot(of: job).appendingPathComponent(Self.projectFolder(of: job.cwd), isDirectory: true)
    }

    private func projectsRoot(of job: ClaudeJob) -> URL {
        job.login.configDirectory.flatMap { $0.isEmpty ? nil : $0 }.map {
            URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("projects", isDirectory: true)
        } ?? transcripts
    }

    static func projectFolder(of cwd: String) -> String {
        String(String.UnicodeScalarView(cwd.unicodeScalars.map {
            $0.isASCII && CharacterSet.alphanumerics.contains($0) ? $0 : "-"
        }))
    }

    /// The name of the last `custom-title` line of the end, or of the first
    /// line when the end holds none.
    ///
    /// Only a line that starts as Claude Code starts that record is parsed:
    /// everything else in a transcript is the conversation itself, and none of
    /// it is read into anything. The first line of the end is cut wherever the
    /// end began, and a cut line does not start that way.
    static func lastName(head: Data, tail: Data) -> String? {
        let lines = tail.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        for line in lines.reversed() where line.starts(with: titlePrefix) {
            if let name = name(in: Data(line)) { return name }
        }
        guard let first = head.split(separator: UInt8(ascii: "\n"), maxSplits: 1).first,
              first.starts(with: titlePrefix) else { return nil }
        return name(in: Data(first))
    }

    private static let titlePrefix = Data(#"{"type":"custom-title""#.utf8)

    private static func name(in line: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "custom-title" else { return nil }
        return DarwinAgentSessionMetadataReader.sanitized(name: object["customTitle"] as? String)
    }

    /// The start and the end of a file, without reading what lies between.
    static let excerpt: @Sendable (URL) -> (head: Data, tail: Data)? = { url in
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > UInt64(transcriptTailByteCount) ? size - UInt64(transcriptTailByteCount) : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let tail = try? handle.readToEnd() else { return nil }
        guard start > 0 else { return (tail.prefix(transcriptHeadByteCount), tail) }
        guard (try? handle.seek(toOffset: 0)) != nil,
              let head = try? handle.read(upToCount: transcriptHeadByteCount) else { return nil }
        return (head, tail)
    }

    /// Its fields, and nothing when the file is not a job's: a folder is
    /// what places a row, so a job without one is no row.
    static func job(id: String, in data: Data) -> ClaudeJob? {
        guard data.count <= maximumFileByteCount,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cwd = folder(object["cwd"] as? String) else { return nil }
        let out = object["inFlight"] as? [String: Any]
        return ClaudeJob(
            id: id,
            name: DarwinAgentSessionMetadataReader.sanitized(name: object["name"] as? String),
            cwd: cwd,
            state: word(object["state"] as? String),
            updatedAt: (object["updatedAt"] as? String).flatMap(ProtocolCodec.moment(from:)),
            sessionID: DarwinAgentSessionMetadataReader.sanitizedSessionID(object["resumeSessionId"] as? String)
                ?? DarwinAgentSessionMetadataReader.sanitizedSessionID(object["sessionId"] as? String),
            login: login(object["providerEnv"] as? [String: Any]),
            createdAt: (object["createdAt"] as? String).flatMap(ProtocolCodec.moment(from:)),
            inFlight: (out?["kinds"] as? [Any] ?? [])
                .prefix(16).compactMap { word($0 as? String) },
            nothingOut: nothingOut(out),
            cliVersion: AgentRecognizer.version(of: object["cliVersion"] as? String),
            detail: detail(object["detail"] as? String),
            workOut: workOut(out),
            questions: questions(object["block"] as? [String: Any])
        )
    }

    /// The questions of `block`, cleaned and bounded as the picker guard
    /// cleans the same picker's (`PickerGuard.questions(of:)`); none for a
    /// block of another kind or a picker the window could not show.
    static func questions(_ block: [String: Any]?) -> [PickerQuestion] {
        guard let asked = block?["questions"] as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: ["questions": asked]),
              let input = try? JSONDecoder().decode([String: JSONValue].self, from: data)
        else { return [] }
        return PickerGuard.questions(of: input)?.cleaned ?? []
    }

    /// Room for the whole of what a session says about itself: the longest on
    /// the owner's machine 2026-11-06 was 742 bytes, and the card shows it in
    /// full by his word of that day, «в карточке сделай полное описание». The
    /// cap is for a broken file, not for a long word.
    static let maximumDetailByteCount = 2_000

    /// The job's `detail` as one line: every run of white space and control
    /// characters is one space, and a line longer than the cap is cut at the
    /// last whole character that fits. The row ends it with an ellipsis, and
    /// the card shows all of it.
    static func detail(_ text: String?) -> String? {
        guard let text else { return nil }
        var line = ""
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || SessionSummary.isDropped(scalar) {
                pendingSpace = !line.isEmpty
                continue
            }
            let piece = (pendingSpace ? " " : "") + String(scalar)
            guard line.utf8.count + piece.utf8.count <= maximumDetailByteCount else { break }
            line += piece
            pendingSpace = false
        }
        return SessionSummary.isBlank(line[...]) ? nil : line
    }

    /// Whether `inFlight` says no work is out: its kinds an empty list, and
    /// `tasks`, `queued` and `drainableMonitors` nought or not there — the last
    /// is missing from a job of 2.1.312. Anything else there, a count that is
    /// no number among it, is work this cannot rule out.
    static func nothingOut(_ out: [String: Any]?) -> Bool {
        guard let out, let kinds = out["kinds"] as? [Any], kinds.isEmpty else { return false }
        return ["tasks", "queued", "drainableMonitors"].allSatisfy { key in
            guard let count = out[key] else { return true }
            return (count as? NSNumber)?.intValue == 0
        }
    }

    /// Whether `inFlight` names work out: a kind, or `tasks`, `queued` or
    /// `drainableMonitors` above nought. Nothing there names none.
    static func workOut(_ out: [String: Any]?) -> Bool {
        guard let out else { return false }
        if let kinds = out["kinds"] as? [Any], !kinds.isEmpty { return true }
        return ["tasks", "queued", "drainableMonitors"].contains { key in
            ((out[key] as? NSNumber)?.intValue ?? 0) > 0
        }
    }

    /// The two variables out of `providerEnv`, each only when it is a string:
    /// anything else there is no folder.
    static func login(_ saved: [String: Any]?) -> ClaudeLogin {
        ClaudeLogin(
            storage: saved?["CLAUDE_SECURESTORAGE_CONFIG_DIR"] as? String,
            configDirectory: saved?["CLAUDE_CONFIG_DIR"] as? String
        )
    }

    /// Eight lowercase hexadecimal digits, which is every job 2.1.300 makes.
    static func isJobID(_ name: String) -> Bool {
        name.utf8.count == 8 && name.utf8.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
        }
    }

    /// An absolute path of a sane length with nothing unprintable in it.
    static func folder(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/"), path.utf8.count <= 4096,
              !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        return path
    }

    /// A word, as Claude Code spells its states — and nothing for what is not
    /// one, which the panel then leaves unsaid.
    static func word(_ text: String?) -> String? {
        guard let text, !text.isEmpty, text.utf8.count <= 32,
              text.utf8.allSatisfy({
                  (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) || $0 == UInt8(ascii: "_")
              }) else { return nil }
        return text
    }

    static let directoryNames: @Sendable (URL) -> [String]? = { url in
        try? FileManager.default.contentsOfDirectory(atPath: url.path)
    }
}
