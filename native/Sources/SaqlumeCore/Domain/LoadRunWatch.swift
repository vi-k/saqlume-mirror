import Foundation

/// Why a session's heavy run went past the queue (task 150, design §1).
/// The values stay: windows read them (`load_desk.outside[].why`).
enum LoadRunWhy: String, Codable, Equatable, Sendable, CaseIterable {
    /// No `saqlume-run` in the run's tree.
    case noWrapper = "no_wrapper"
    /// `saqlume-run` was there, but a sandbox kept it off the helper's socket.
    case sandbox
    /// `saqlume-run` was there and let the command go at once for another
    /// reason: no helper answered it then.
    case notQueued = "not_queued"
}

/// A session's run the snapshot shows outside the queue: `kind:
/// "session_run"` in `load_desk.outside` (task 150, design §3).
struct LoadSessionRun: Equatable, Sendable {
    /// The run's root as `<pid>-<start>`: a pid used again is another run.
    let key: String
    /// The session's row.
    var session: String?
    /// The session's name as the window draws it.
    var sessionName: String?
    let cwd: String
    /// What the agent typed, in words, cut as the desk cuts a command.
    let command: [String]
    /// When the run's root started.
    let since: Date
    /// When the watch noticed it.
    let noticedAt: Date
    /// Cores used on average over the last 30 s.
    let cores: Double
    let why: LoadRunWhy
    /// Whether the session was left a note about it.
    var told: Bool
}

/// A session the watch judges runs of: one of the owner's own (`own`), of
/// claude or codex. agy is not judged: how it runs commands was never
/// measured.
struct LoadRunSession: Equatable, Sendable {
    /// The row's id.
    let id: String
    let vendor: AgentVendor
    /// The row's root: its process, or pid 0 for a thread no window shows.
    let root: ProcessIdentity
    /// The conversation the session's hook names (`agentSessionID`).
    let conversation: String?
    /// The row's name as the window draws it.
    let name: String?

    init(
        id: String, vendor: AgentVendor, root: ProcessIdentity, conversation: String? = nil, name: String? = nil
    ) {
        self.id = id
        self.vendor = vendor
        self.root = root
        self.conversation = conversation
        self.name = name
    }
}

/// Whose a run is: the session's row, and for a command of codex's shared
/// server the thread that named it, which a note goes to.
struct LoadRunNaming: Equatable, Sendable {
    let session: String
    let thread: String?
}

/// One run of a session as one cycle finds it: the top process of a command
/// with its whole tree as the kernel draws it, less what is not its own.
struct LoadRunCandidate: Equatable, Sendable {
    let root: ProcessSnapshot
    /// The root and everything under it, but other sessions and the desk's
    /// runs with their trees.
    let members: [ProcessIdentity]
    /// Nil for a command of codex's shared server no process of which names
    /// a thread a window shows this cycle.
    let naming: LoadRunNaming?
    let why: LoadRunWhy
    let command: [String]
    /// The build daemons working for it now with their trees (task 338):
    /// measured with the run, and nothing else of it.
    var daemons: [ProcessIdentity] = []
    /// A run of the desk is under it, or a wrapper that found no helper: it
    /// asks for places itself.
    var queuesItself = false

    var key: ProcessIdentity { root.identity }
}

/// The pure rule of heavy runs past the queue (task 150, design §1): which
/// processes are a session's runs, and which of those are heavy.
enum LoadRunWatch {
    /// A run is heavy when it would take over three quarters of a place's
    /// share of cores, were they free: on a busy machine a full suite gets a
    /// core or two of the seven it is ready for (task 462)…
    static let heavyShare = 0.75
    /// …and never at a core and a half or less: one busy thread is not heavy
    /// on any machine.
    static let heavyFloor = 1.5
    /// Nor for asking alone at three and a half or less: one test with its
    /// compiler is ready for three on any machine, over a place's share of a
    /// small one, and gets them on none that is busy.
    static let wantedFloor = 3.5
    /// The short average.
    static let smoothing: TimeInterval = 30
    /// How long a run is heavy before it is noticed.
    static let noticeWindow: TimeInterval = 120
    /// The share of the window's cycles whose short average is over the
    /// threshold.
    static let noticeCycles = 0.75
    /// Below this share of the threshold…
    static let releaseLevel = 0.5
    /// …for this long, a noticed run is let go.
    static let releaseAfter: TimeInterval = 180
    /// The most rows a snapshot shows, the heaviest first.
    static let shown = 8
    /// What codex starts for itself under its server or a session by name:
    /// its MCP servers among others, whatever their environment says.
    static let codexServices: Set<String> = ["codex-code-mode-host", "saqlume-mcp"]
    /// The wrapper's own name.
    static let wrapperName = "saqlume-run"

    /// Whether the wrapper's `own` words, those before its command, send it to
    /// a queue of a project (`--queue`, task 543): the heavy run it wraps
    /// stands in no queue of runs for that.
    static func namesAQueue(_ own: some Sequence<String>) -> Bool {
        own.prefix { $0 != "--" }.contains { $0 == "--queue" || $0.hasPrefix("--queue=") }
    }

    /// How many words of a command and how long each, as the desk cuts one.
    static let commandWords = 20
    static let wordLength = 200

    /// What the owner may set of the rule (task 562).
    struct Limits: Equatable, Sendable {
        var heavyShare = LoadRunWatch.heavyShare
        var noticeWindow = LoadRunWatch.noticeWindow
        var releaseAfter = LoadRunWatch.releaseAfter

        init() {}

        init(_ values: SettingValues) {
            heavyShare = values.share(.heavyShare)
            noticeWindow = values.seconds(.heavyAfter)
            releaseAfter = values.seconds(.lightAfter)
        }
    }

    /// The cores a heavy run would take more than, for a place's share of
    /// [cpus].
    static func threshold(cpus: Int, heavyShare: Double = LoadRunWatch.heavyShare) -> Double {
        max(heavyShare * Double(cpus), heavyFloor)
    }

    /// How heavy a run is that [got] and [wanted] so many cores, where over
    /// one is heavy: the cores it got against [threshold], and those it
    /// would take against the same, never less than `wantedFloor`.
    static func level(got: Double, wanted: Double, threshold: Double) -> Double {
        max(got / threshold, wanted / max(threshold, wantedFloor))
    }

    // MARK: - Runs

    /// The runs of [sessions] in one cycle.
    ///
    /// - Claude Code: each child of the session's process that is a shell, or
    ///   a chain of `commandWrappers` over one; what it starts by name (an
    ///   MCP server, `caffeinate`) is a service.
    /// - Codex: each child of a shared server, and each child of a session's
    ///   own `codex` process (a session of the direct mode, judged for every
    ///   session whatever the shape), but a service: one whose environment
    ///   was read and names no thread, or one of `codexServices` by name. An
    ///   environment the kernel did not hand over is a command's shell.
    ///
    /// A run is the root's tree as the kernel draws it, less the trees of
    /// other sessions' roots ([sessionRoots]) and of the desk's runs
    /// ([deskRoots]); a root that is either is no run. A command of the
    /// shared server is named by the first process of its tree, breadth
    /// first, that names a thread some row shows: the window's the shape
    /// moved it to, or the thread's own once no window shows it.
    static func runs(
        processes: [ProcessSnapshot],
        sessions: [LoadRunSession],
        sessionRoots: Set<ProcessIdentity>,
        shape: ProcessTreeShape,
        deskRoots: Set<ProcessIdentity>,
        environment: @escaping (ProcessSnapshot) -> RunEnvironment,
        commandLine: @escaping (ProcessSnapshot) -> [String]
    ) -> [LoadRunCandidate] {
        let kernel = ProcessTreeBuilder(processes: processes)
        let byIdentity = Dictionary(processes.map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        let excluded = sessionRoots.union(deskRoots)
        let read: (ProcessSnapshot) -> RunEnvironment = { shape.environments[$0.identity] ?? environment($0) }
        let sessionByRoot = Dictionary(sessions.map { ($0.root, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [LoadRunCandidate] = []
        var seen = Set<ProcessIdentity>()

        func isRunsWrapper(_ process: ProcessSnapshot) -> Bool {
            process.basename == wrapperName && !namesAQueue(commandLine(process).dropFirst())
        }

        func add(_ root: ProcessSnapshot, naming: LoadRunNaming?) {
            guard !excluded.contains(root.identity), seen.insert(root.identity).inserted else { return }
            let members = tree(of: root.identity, in: kernel, byIdentity: byIdentity, excluded: excluded)
            found.append(LoadRunCandidate(
                root: root, members: members.map(\.identity), naming: naming,
                why: why(of: members, in: kernel, byIdentity: byIdentity, excluded: excluded, read: read, isWrapper: isRunsWrapper),
                command: command(of: commandLine(root)),
                queuesItself: members.contains { member in
                    isRunsWrapper(member)
                        || kernel.children(of: member.identity).contains(where: deskRoots.contains)
                }))
        }

        for session in sessions where session.root.pid != 0 {
            let children = kernel.children(of: session.root).compactMap { byIdentity[$0] }
            switch session.vendor {
            case .claude:
                for child in children where isShellStep(child, kernel: kernel, byIdentity: byIdentity) {
                    add(child, naming: LoadRunNaming(session: session.id, thread: nil))
                }
            case .codex:
                for child in children where !shape.detached.contains(child.identity)
                    && !isCodexService(child, environment: read(child)) {
                    add(child, naming: LoadRunNaming(session: session.id, thread: nil))
                }
            case .agy:
                continue
            }
        }
        for server in shape.threadServers.sorted(by: { $0.pid < $1.pid }) {
            servers: for child in kernel.children(of: server).compactMap({ byIdentity[$0] })
            where !isCodexService(child, environment: read(child)) {
                let members = tree(of: child.identity, in: kernel, byIdentity: byIdentity, excluded: excluded)
                var naming: LoadRunNaming?
                for named in members {
                    let own = shape.environments[named.identity]?.thread.flatMap { shape.rowByThread[$0] }
                    guard let row = shape.adoptions[named.identity] ?? own else { continue }
                    guard let session = sessionByRoot[row] else { continue servers }
                    naming = LoadRunNaming(session: session.id, thread: read(named).thread)
                    break
                }
                add(child, naming: naming)
            }
        }
        return found
    }

    /// Whether a child of Claude Code's process is a command: a shell, or a
    /// chain of wrappers whose first step past them is one.
    private static func isShellStep(
        _ process: ProcessSnapshot, kernel: ProcessTreeBuilder, byIdentity: [ProcessIdentity: ProcessSnapshot]
    ) -> Bool {
        var current = process
        for _ in 0..<8 {
            if SessionTracker.shells.contains(current.basename) { return true }
            guard SessionTracker.commandWrappers.contains(current.basename) else { return false }
            let next = kernel.children(of: current.identity).compactMap { byIdentity[$0] }
            guard next.count == 1 else { return false }
            current = next[0]
        }
        return false
    }

    private static func isCodexService(_ process: ProcessSnapshot, environment: RunEnvironment) -> Bool {
        if codexServices.contains(process.basename) { return true }
        return environment.carries && environment.thread == nil
    }

    /// The root and everything under it in the kernel's tree, breadth first,
    /// less [excluded] processes with all under them.
    static func tree(
        of root: ProcessIdentity, in kernel: ProcessTreeBuilder, byIdentity: [ProcessIdentity: ProcessSnapshot],
        excluded: Set<ProcessIdentity>
    ) -> [ProcessSnapshot] {
        guard let top = byIdentity[root] else { return [] }
        var members = [top]
        var visited: Set<ProcessIdentity> = [root]
        var index = 0
        while index < members.count {
            let current = members[index]
            index += 1
            for child in kernel.children(of: current.identity)
            where !excluded.contains(child) && visited.insert(child).inserted {
                if let process = byIdentity[child], process.identity.uid == top.identity.uid {
                    members.append(process)
                }
            }
        }
        return members
    }

    /// Why a run went past the queue. No wrapper in its tree: none. With one,
    /// what the wrapper told its command, read breadth first at the first
    /// process under it whose environment the kernel hands over: a program
    /// of macOS's own under it hands over none, and the word is inherited down
    /// to the tools. A wrapper older than the word (the first such process
    /// carries none) is told by its own `CODEX_SANDBOX`; no such process at
    /// all, nothing to tell.
    private static func why(
        of members: [ProcessSnapshot], in kernel: ProcessTreeBuilder,
        byIdentity: [ProcessIdentity: ProcessSnapshot], excluded: Set<ProcessIdentity>,
        read: (ProcessSnapshot) -> RunEnvironment, isWrapper: (ProcessSnapshot) -> Bool
    ) -> LoadRunWhy {
        guard let wrapper = members.first(where: isWrapper) else { return .noWrapper }
        let under = tree(of: wrapper.identity, in: kernel, byIdentity: byIdentity, excluded: excluded).dropFirst()
        for process in under {
            let environment = read(process)
            guard environment.carries else { continue }
            if let word = environment.runWhy {
                return word == SaqlumeRunWhy.sandbox.rawValue ? .sandbox : .notQueued
            }
            return read(wrapper).codexSandbox || environment.codexSandbox ? .sandbox : .notQueued
        }
        return .notQueued
    }

    // MARK: - Command

    /// What the agent typed, from the root's command line: the body of
    /// Claude Code's `eval` inside the `zsh -c` it wraps every command in
    /// (measured 2026-12-14 on Claude Code 2.1.346); the argument of `-c`
    /// of a shell otherwise, as codex's `zsh -lc`; and the command line
    /// itself for a root that is the command, as after the shell's `exec`.
    /// In words by spaces outside quotes, roughly as a shell reads them,
    /// cut to `commandWords` of `wordLength`. Of a line that has a run known
    /// for heavy in it, that run alone: a loop's or a script's beginning says
    /// nothing of what runs (task 497).
    static func command(of argv: [String]) -> [String] {
        let words = line(of: argv).map { line in
            shellWords(HeavyRunParser.runs(in: line, cwd: nil, home: nil).first(where: \.listed)?.written?.command ?? line)
        }
        return (words ?? argv).prefix(commandWords).map { String($0.prefix(wordLength)) }
    }

    /// The line a shell was started with, whole; nil for a root that is no
    /// shell, or one given none.
    static func line(of argv: [String]) -> String? {
        guard let program = argv.first.map({ URL(fileURLWithPath: $0).lastPathComponent }),
              SessionTracker.shells.contains(program),
              let flag = argv.dropFirst().firstIndex(where: isCommandFlag), flag + 1 < argv.count else { return nil }
        let body = shellWords(argv[flag + 1])
        guard let eval = body.firstIndex(of: "eval"), eval + 1 < body.count, body.first == "source" else {
            return argv[flag + 1]
        }
        return body[eval + 1]
    }

    /// `-c` of a shell, alone or among other single letters: `-lc`, `-ic`.
    private static func isCommandFlag(_ argument: String) -> Bool {
        argument.hasPrefix("-") && !argument.hasPrefix("--") && argument.count >= 2
            && argument.dropFirst().allSatisfy(\.isLetter) && argument.contains("c")
    }

    /// The words of a line of shell, roughly: split at spaces and tabs
    /// outside quotes, single quotes taken whole, double quotes with their
    /// backslashes, a backslash outside quotes keeping the next character.
    /// A line break stays in its word.
    static func shellWords(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        var characters = line.makeIterator()
        while let character = characters.next() {
            switch character {
            case " ", "\t":
                if inWord { words.append(current) }
                current = ""
                inWord = false
            case "'":
                inWord = true
                while let next = characters.next(), next != "'" { current.append(next) }
            case "\"":
                inWord = true
                while let next = characters.next(), next != "\"" {
                    if next == "\\", let escaped = characters.next() {
                        if escaped != "\"" && escaped != "\\" && escaped != "$" && escaped != "`" {
                            current.append(next)
                        }
                        current.append(escaped)
                    } else {
                        current.append(next)
                    }
                }
            case "\\":
                inWord = true
                if let escaped = characters.next() { current.append(escaped) }
            default:
                inWord = true
                current.append(character)
            }
        }
        if inWord { words.append(current) }
        return words
    }
}

/// A note owed to a session about its run (task 150, design §4).
struct LoadRunNote: Equatable, Sendable {
    /// The run's key, which `LoadRunBook.told` takes back.
    let key: ProcessIdentity
    let naming: LoadRunNaming
    let command: [String]
    let cores: Double
    /// The cores it would have used, had they been free.
    let wanted: Double
    /// How long the run has been going.
    let minutes: Int
    let why: LoadRunWhy
}

/// A run a cycle noticed heavy, for the memory of heavy runs (task 463).
struct LoadRunNoticed: Equatable, Sendable {
    let root: ProcessSnapshot
    let naming: LoadRunNaming
    /// It asked for a place itself at some time (`LoadRunCandidate`).
    let queuesItself: Bool
}

/// What one cycle of the book says: the rows the snapshot shows, the notes
/// owed, and the runs noticed in this very cycle.
struct LoadRunVerdict: Equatable, Sendable {
    var rows: [LoadSessionRun] = []
    var notes: [LoadRunNote] = []
    var noticed: [LoadRunNoticed] = []
}

/// What the watch remembers of the runs it saw, by the identity of each
/// run's root (task 150, design §1–§2): its meter, whose it is once named,
/// whether and when it was noticed, whether its session was told. A run
/// ends with its root: a root missing from a cycle's runs is forgotten.
/// Pure; the times are read by the caller off the daemon's actor.
struct LoadRunBook: Sendable {
    private struct Record: Sendable {
        var meter: RunMeter
        let watchedSince: Date
        var naming: LoadRunNaming?
        var command: [String]
        var why: LoadRunWhy
        let cwd: String
        /// How heavy it was by the short average (`LoadRunWatch.level`), one
        /// a cycle, over the last `noticeWindow`.
        var shortLevels: [(at: Date, level: Double)] = []
        var noticedAt: Date?
        /// Since when a noticed run's short average is at or below half the
        /// threshold.
        var lowSince: Date?
        var told = false
        /// The members asked whether they hold a place's file, and whether
        /// one did: a run of the file queue is never noticed.
        var askedForPlaces: Set<ProcessIdentity> = []
        var holdsPlace = false
        /// It asked for a place itself at some time (`queuesItself`).
        var queuedItself = false
    }

    private var records: [ProcessIdentity: Record] = [:]
    private var holderMeters: [String: (root: ProcessIdentity, meter: RunMeter)] = [:]
    private var lastCycle: Date?
    private var lastHolderLook: Date?

    var limits = LoadRunWatch.Limits()

    init() {}

    /// Whether the book watches nothing.
    var isEmpty: Bool { records.isEmpty && holderMeters.isEmpty }

    /// One cycle: [runs] are this cycle's (`LoadRunWatch.runs`) and [times]
    /// what was read of their members; [running] the processes of this
    /// cycle's table; [placeCPUs] a place's share of cores; [sessions] the
    /// rows a run may be named by. [holdsPlace] says whether a process has a
    /// place's file open, asked only of the members of a run over the
    /// threshold and not noticed yet, once each.
    mutating func cycle(
        runs: [LoadRunCandidate], times: [ProcessIdentity: RunTimes], running: Set<ProcessIdentity>,
        at now: Date, placeCPUs: Int, sessions: [String: LoadRunSession],
        holdsPlace: (ProcessIdentity) -> Bool
    ) -> LoadRunVerdict {
        let threshold = LoadRunWatch.threshold(cpus: placeCPUs, heavyShare: limits.heavyShare)
        var kept: [ProcessIdentity: Record] = [:]
        var verdict = LoadRunVerdict()
        for run in runs {
            var record = records[run.key] ?? Record(
                meter: RunMeter(since: lastCycle), watchedSince: lastCycle ?? now, naming: nil,
                command: run.command, why: run.why, cwd: run.root.cwd ?? "")
            // Named once, it stays the session's while its root lives: on a
            // light step of a script the process named may be gone. A
            // thread's run goes with it to the row that shows it now (task
            // 464).
            if let naming = run.naming,
               record.naming.map({ $0.thread != nil && $0.thread == naming.thread }) ?? true {
                record.naming = naming
            }
            if !run.command.isEmpty { record.command = run.command }
            record.why = run.why
            record.queuedItself = record.queuedItself || run.queuesItself
            var members: [ProcessIdentity: RunTimes] = [:]
            for member in run.members + run.daemons { members[member] = times[member] }
            record.meter.window = limits.noticeWindow
            record.meter.look(at: now, members: members, running: { running.contains($0) })
            let known = record.noticedAt != nil
            judge(&record, run: run, at: now, threshold: threshold, holdsPlace: holdsPlace)
            if !known, record.noticedAt != nil, let naming = record.naming {
                verdict.noticed.append(LoadRunNoticed(
                    root: run.root, naming: naming, queuesItself: record.queuedItself))
            }
            kept[run.key] = record
            guard let noticedAt = record.noticedAt, let naming = record.naming,
                  let session = sessions[naming.session] else { continue }
            let cores = record.meter.cores(over: LoadRunWatch.smoothing, at: now) ?? 0
            verdict.rows.append(LoadSessionRun(
                key: "\(run.key.pid)-\(run.key.startTime)", session: session.id, sessionName: session.name,
                cwd: record.cwd, command: record.command, since: Self.started(run.key), noticedAt: noticedAt,
                cores: cores, why: record.why, told: record.told))
            if !record.told {
                verdict.notes.append(LoadRunNote(
                    key: run.key, naming: naming, command: record.command, cores: cores,
                    wanted: record.meter.wantedCores(over: LoadRunWatch.smoothing, at: now) ?? cores,
                    minutes: max(1, Int(now.timeIntervalSince(Self.started(run.key)) / 60)), why: record.why))
            }
        }
        records = kept
        lastCycle = now
        verdict.rows.sort { $0.cores > $1.cores }
        if verdict.rows.count > LoadRunWatch.shown { verdict.rows.removeLast(verdict.rows.count - LoadRunWatch.shown) }
        let shownKeys = Set(verdict.rows.map(\.key))
        verdict.notes = verdict.notes.filter { shownKeys.contains("\($0.key.pid)-\($0.key.startTime)") }
        return verdict
    }

    /// The note about the run of [key] reached its session's box: no other
    /// goes while its root lives, noticed again or not.
    mutating func told(_ key: ProcessIdentity) {
        records[key]?.told = true
    }

    /// The processor seconds each holder's tree would have taken so far on a
    /// free machine, by token (task 552).
    var holdersWanted: [String: TimeInterval] { holderMeters.mapValues(\.meter.wanted) }

    /// The cores each holder's tree used on average over the last 30 s, by
    /// token; a holder whose root is not in this cycle's table has none.
    /// [trees] are each holder's root and its tree in the kernel's.
    mutating func holders(
        _ trees: [String: (root: ProcessIdentity, members: [ProcessIdentity])],
        times: [ProcessIdentity: RunTimes], running: Set<ProcessIdentity>, at now: Date
    ) -> [String: Double] {
        var kept: [String: (root: ProcessIdentity, meter: RunMeter)] = [:]
        var cores: [String: Double] = [:]
        for (token, tree) in trees where running.contains(tree.root) {
            var entry: (root: ProcessIdentity, meter: RunMeter) =
                holderMeters[token].flatMap { $0.root == tree.root ? $0 : nil }
                ?? (root: tree.root, meter: RunMeter(since: lastHolderLook))
            var members: [ProcessIdentity: RunTimes] = [:]
            for member in tree.members { members[member] = times[member] }
            entry.meter.look(at: now, members: members, running: { running.contains($0) })
            kept[token] = entry
            if let used = entry.meter.cores(over: LoadRunWatch.smoothing, at: now) { cores[token] = used }
        }
        holderMeters = kept
        lastHolderLook = now
        return cores
    }

    /// Noticed when, over the last `noticeWindow`, the average is over the
    /// threshold and so is the short average on three quarters of the
    /// cycles: the first catches a run heavy in sum that dips between test
    /// files, the second keeps a minute's burst of the whole machine out.
    /// Let go after `releaseAfter` at or below half the threshold. All of it
    /// by the cores the run would take, not those it got alone: what others
    /// leave it says how busy the machine is, not how heavy the run.
    private func judge(
        _ record: inout Record, run: LoadRunCandidate, at now: Date, threshold: Double,
        holdsPlace: (ProcessIdentity) -> Bool
    ) {
        func level(over window: TimeInterval) -> Double? {
            guard let got = record.meter.cores(over: window, at: now),
                  let wanted = record.meter.wantedCores(over: window, at: now) else { return nil }
            return LoadRunWatch.level(got: got, wanted: wanted, threshold: threshold)
        }
        guard let short = level(over: LoadRunWatch.smoothing) else { return }
        record.shortLevels.append((now, short))
        let from = now.addingTimeInterval(-limits.noticeWindow + 0.001)
        record.shortLevels.removeAll { $0.at < from }
        // Never named, it is no session's to judge: measured all the same,
        // so the measure does not start over when a name comes.
        guard record.naming != nil else { return }
        if record.noticedAt != nil {
            if short <= LoadRunWatch.releaseLevel {
                let low = record.lowSince ?? now
                record.lowSince = low
                if now.timeIntervalSince(low) >= limits.releaseAfter {
                    record.noticedAt = nil
                    record.lowSince = nil
                }
            } else {
                record.lowSince = nil
            }
            return
        }
        guard record.shortLevels.contains(where: { $0.level > 1 }) else { return }
        if !record.holdsPlace {
            for member in run.members where record.askedForPlaces.insert(member).inserted {
                if holdsPlace(member) {
                    record.holdsPlace = true
                    break
                }
            }
        }
        guard !record.holdsPlace,
              now.timeIntervalSince(record.watchedSince) >= limits.noticeWindow - 0.5,
              let long = level(over: limits.noticeWindow), long > 1
        else { return }
        let over = record.shortLevels.filter { $0.level > 1 }.count
        guard Double(over) >= LoadRunWatch.noticeCycles * Double(record.shortLevels.count) else { return }
        record.noticedAt = now
    }

    private static func started(_ identity: ProcessIdentity) -> Date {
        Date(timeIntervalSince1970: TimeInterval(identity.startTime) / 1_000_000)
    }
}
