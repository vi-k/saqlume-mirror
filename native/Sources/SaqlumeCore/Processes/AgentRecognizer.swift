#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
#if canImport(Security)
import Security
#endif

struct ExecutableSignature: Equatable, Sendable {
    let identifier: String

    /// Absent on an ad-hoc signature, which is exactly what a lookalike built
    /// on this machine carries. Reporting what the signature says and deciding
    /// whether it is the vendor's are two questions, and this type answers only
    /// the first.
    let teamIdentifier: String?

    init(identifier: String, teamIdentifier: String?) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
    }
}

enum ExecutableSignatureError: Error, Equatable, Sendable {
    case operationFailed(operation: String, status: OSStatus)

    /// The file has not been validated yet, and the caller must not wait for it.
    case notValidatedYet
}

extension ExecutableSignatureError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .operationFailed(operation, status):
            "The code-signing operation \(operation) failed (status \(status))."
        case .notValidatedYet:
            "The code signature has not been validated yet."
        }
    }
}

enum AgentRecognitionOperation: String, Equatable, Sendable {
    case signatureInspection
    case argumentInspection
}

struct AgentRecognitionDiagnostic: Equatable, Sendable {
    let identity: ProcessIdentity
    let operation: AgentRecognitionOperation
    let message: String

    init(
        identity: ProcessIdentity,
        operation: AgentRecognitionOperation,
        message: String
    ) {
        self.identity = identity
        self.operation = operation
        self.message = message
    }
}

enum AgentRecognitionResult: Equatable, Sendable {
    case recognized(AgentVendor)
    case notRecognized
    case indeterminate(AgentRecognitionDiagnostic)

    /// The vendor's shared server: no session, and no process's work either.
    /// See `AgentInvocation.sharedServer`.
    case sharedServer(AgentVendor)

    /// The vendor's own executable, started as something other than the agent.
    /// See `AgentInvocation.tool`: nearly always a utility, and no session by
    /// this alone — but Claude Code starts a session it runs in the background
    /// the same way, and that one says so in the file it keeps. Whoever can
    /// read the file decides; nobody else may count it.
    case underAnotherName(AgentVendor)

    /// A tab the vendor shows its background sessions in, started by
    /// `subcommand`. No session either, but a tab the owner works in. See
    /// `AgentInvocation.viewer`.
    case viewer(AgentVendor, subcommand: String)
}

protocol ExecutablePathResolving: Sendable {
    func resolveExecutablePath(_ path: String) -> String?
}

protocol ExecutableSignatureProviding: Sendable {
    func signature(forExecutableAt path: String) throws -> ExecutableSignature?
}

/// Why a file on a vendor's path may be taken for the vendor's (task 109).
enum ExecutableProvenance: Equatable, Sendable {
    /// macOS: what the code signature names; the profile checks the team.
    case signed(ExecutableSignature)
    /// Linux, which signs nothing: a regular file only its owner, the
    /// helper's user or root, can write. Whoever else could put a file on
    /// that path could as well change the agent installed there.
    case trustedFile
}

/// What the recognizer asks of a file before it takes it for an agent's:
/// the signature on macOS, the file's owner and mode on Linux.
protocol ExecutableTrust: Sendable {
    /// Nothing for a file not to be trusted.
    func provenance(ofExecutableAt path: String) throws -> ExecutableProvenance?
}

/// The signature, as the recognizer has always asked it.
struct SignatureTrust: ExecutableTrust {
    let provider: any ExecutableSignatureProviding

    func provenance(ofExecutableAt path: String) throws -> ExecutableProvenance? {
        try provider.signature(forExecutableAt: path).map(ExecutableProvenance.signed)
    }
}

/// Validating a signature hashes the whole Mach-O — three hundred megabytes for
/// an agent binary — and the recognizer asks for every process on every
/// five-second cycle. The answer only changes when the file itself changes, so
/// it is cached against the file identity and re-validated when that identity
/// moves.
///
/// The first validation of a path happens **off the caller's thread**. The
/// caller is the sampling loop, which is also what answers the socket: on a
/// cold page cache that hash took two minutes on the owner's machine, and for
/// those two minutes the helper looked dead to everyone. An unvalidated path
/// answers "not yet" instead, which costs one cycle of not seeing a session and
/// nothing else.
///
/// A signature found is **kept on disk** as well, when the caller names where
/// (`remembered`). Memory alone made every start of the helper hash the agents
/// again, and on 2026-11-06, at full load, that was more than seven minutes in
/// which every session sat in the panel as asleep. A refusal is not kept: it
/// may be a hash that failed, and it costs only the hash to ask again.
final class CachingExecutableSignatureProvider: ExecutableSignatureProviding, @unchecked Sendable {
    struct FileStamp: Equatable, Sendable, Codable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: Int
    }

    private let lock = NSLock()
    private let base: any ExecutableSignatureProviding
    private let stamp: @Sendable (String) -> FileStamp?
    private let validateOffCaller: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let capacity: Int
    private let remembered: (any SignatureVerdictKeeping)?
    private let keeping = NSLock()
    private var entries: [String: (stamp: FileStamp, signature: ExecutableSignature?)] = [:]
    private var validating: Set<String> = []

    public convenience init(
        base: any ExecutableSignatureProviding = SystemServices.signatureProvider(),
        capacity: Int = 256,
        remembered: (any SignatureVerdictKeeping)? = nil
    ) {
        self.init(base: base, capacity: capacity, stamp: Self.currentStamp, remembered: remembered)
    }

    init(
        base: any ExecutableSignatureProviding,
        capacity: Int = 256,
        stamp: @escaping @Sendable (String) -> FileStamp?,
        validateOffCaller: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void =
            CachingExecutableSignatureProvider.backgroundValidation,
        remembered: (any SignatureVerdictKeeping)? = nil
    ) {
        self.base = base
        self.capacity = max(capacity, 1)
        self.stamp = stamp
        self.validateOffCaller = validateOffCaller
        self.remembered = remembered
        // Whether the file is still the one a verdict was about is asked when
        // the path is: a verdict whose stamp moved is simply never matched.
        for verdict in (remembered?.verdicts() ?? []).prefix(self.capacity) {
            entries[verdict.path] = (verdict.stamp, verdict.signature)
        }
    }

    static let backgroundValidation: @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
        DispatchQueue.global(qos: .utility).async(execute: work)
    }

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        // A file that is not there answers immediately: there is nothing to hash.
        guard let current = stamp(path) else { return try base.signature(forExecutableAt: path) }
        if let cached = lock.withLock({ entries[path] }), cached.stamp == current {
            return cached.signature
        }
        let alreadyValidating = lock.withLock { !validating.insert(path).inserted }
        if !alreadyValidating {
            validateOffCaller { [weak self] in self?.validate(path: path, stamp: current) }
        }
        throw ExecutableSignatureError.notValidatedYet
    }

    private func validate(path: String, stamp current: FileStamp) {
        let signature = try? base.signature(forExecutableAt: path)
        let kept: [SignatureVerdict] = lock.withLock {
            validating.remove(path)
            if entries.count >= capacity, entries[path] == nil {
                entries.removeValue(forKey: entries.keys.first ?? path)
            }
            entries[path] = (current, signature)
            return entries.compactMap { path, entry in
                entry.signature.map {
                    SignatureVerdict(path: path, stamp: entry.stamp, signature: $0)
                }
            }
        }
        guard signature != nil, let remembered else { return }
        // Two validations finishing together must not interleave their writes;
        // the later one carries everything the earlier one did.
        keeping.withLock { remembered.keep(kept.sorted { $0.path < $1.path }) }
    }

    static let currentStamp: @Sendable (String) -> FileStamp? = { path in
        var status = stat()
        guard stat(path, &status) == 0 else { return nil }
        return FileStamp(
            device: status.st_dev,
            inode: status.st_ino,
            size: status.st_size,
            modified: status.st_mtimespec.tv_sec
        )
    }
}

/// What a run of an agent executable is: the work itself, a service that outlives
/// every session and serves them, or a tool the agent started out of its own
/// binary and which is not the agent at all.
enum AgentInvocation: Equatable, Sendable {
    case session
    case service

    /// The agent's own bundled utilities — its search, for one — run out of the
    /// agent's own file. Everything the recognizer looks at therefore says
    /// «agent» about them: the path is the agent's, the signature is the
    /// vendor's, and even the name the kernel keeps is the agent's, because that
    /// name comes from the file and the file is shared. Only what the process was
    /// started **as** differs.
    ///
    /// A session Claude Code runs in the background is started the same way:
    /// as the path of the version file, by the vendor's supervisor
    /// (2026-10-11, 2.1.296). The command line cannot tell it from a tool, so
    /// the recogniser reports the two as one thing and the session's own file
    /// tells them apart.
    case tool

    /// A service that runs the sessions of other processes: codex's shared
    /// server, since 0.157.1. It hangs under whichever window started it and
    /// works for every window, so what it starts is theirs and not the work of
    /// the process above it. See
    /// `docs/records/2026-09-27-a-codex-session-behind-the-shared-server-design.md`.
    ///
    /// Claude Code's supervisor of background sessions, since 2.1.296, is the
    /// same thing by another road: one per configuration directory, started by
    /// whichever window first sent a session to the background. See
    /// `docs/records/2026-10-11-a-claude-session-sent-to-the-background-design.md`.
    case sharedServer

    /// A tab that shows the sessions a supervisor runs and holds none of its
    /// own: `claude agents`, which lists Claude Code's background sessions and
    /// opens any of them in place, and `claude attach`, which opens one. Not a
    /// session — read as one, each was a row named after its directory
    /// (2026-10-14) — but a tab the owner stands in, so the tracker is told of
    /// it, where a service is simply left out. See
    /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
    ///
    /// Carries the subcommand it was started by, which is the row's name.
    case viewer(String)
}

struct EphemeralArgumentVerdict: Sendable {
    /// The vendor as the arguments name it, or `nil` when they do not name one.
    let vendor: AgentVendor?
    let invocation: AgentInvocation
}

protocol EphemeralArgumentClassifying: Sendable {
    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict?
}

/// What the arguments of a running process say about the run.
struct EphemeralArguments: Sendable {
    /// `argv[0]` — what the process was started as, and the only thing that tells
    /// an agent from a tool it runs out of its own binary. Absent when the
    /// arguments cannot be read, which a dying process looks like.
    let invocation: String?

    /// `argv[1]` — the subcommand, when the run names one.
    let first: String?

    /// `argv[2]`, for the vendor whose subcommand has subcommands of its own:
    /// `codex app-server daemon`.
    let second: String?

    /// Whether the run was told to listen: `--listen` or `--listen=` stands
    /// among its arguments. A spelling like `namesPrint`, and what tells codex's
    /// shared server, listening on a socket for every window, from an
    /// `app-server` a program runs on its own pipes.
    let namesListen: Bool

    /// Whether the run was told to start its session in the background:
    /// `--bg` or `--background` stands among its arguments. A spelling like
    /// `namesListen`; only Claude Code gives it a meaning.
    let namesBackground: Bool

    /// The model this run named, when it named one: `--model`, `-m` or
    /// `--model=`. A derived answer rather than an argument — what is carried
    /// out of here is the value alone, checked for length and for anything that
    /// cannot be a model's name, and the command line it was found in goes no
    /// further than the read.
    ///
    /// Absent from a run that named none, which is what an interactive session
    /// looks like: the model is then the vendor's own setting, and that is read
    /// somewhere else and never confused with this.
    let model: String?

    /// Whether the run was started to print one answer: `-p`, `--print` or
    /// `--prompt` stands among its arguments. A derived answer like the model,
    /// and a spelling rather than a meaning — `codex -p` names a profile — so
    /// only a reader that knows the vendor can say what it means.
    let namesPrint: Bool

    /// Whether the run was started the way Claude Code starts one to print one
    /// answer: `-p` or `--print` stands among its arguments. A spelling like
    /// `namesPrint`, and apart from it because the words differ: `--prompt`
    /// is agy's and no flag of Claude Code's, which starts no session with it.
    let namesClaudePrint: Bool

    /// Whether codex was started with a subcommand that runs one turn and
    /// exits (`AgentSessionOrigin.codexRunsWithoutATerminal`), its options
    /// before it passed over: `codex -m <model> exec` is one too (task 417).
    /// A derived answer like `namesPrint`, and a spelling only codex gives a
    /// meaning; the command line goes no further than the read.
    let namesCodexRunOnce: Bool

    /// Which of Claude Code's credential stores this run signs in with, as the
    /// environment the process was started with says: the two variables that
    /// pick it, and the rest of the environment goes no further than the read.
    /// A process that runs a background job signs in with what the job saved
    /// laid over this; see `ClaudeLogin.overridden(by:)`.
    ///
    /// A spelling like `namesPrint`: the variables are Claude's, every child a
    /// session starts inherits them, and only a reader that knows the vendor can
    /// say whether this process is the one they are about.
    let login: ClaudeLogin

    /// `CODEX_HOME`, the folder of settings a codex was started with, or
    /// nothing. A spelling like `login`: inherited by every child of codex.
    let codexHome: String?

    /// The store named the way the owner's alias names it (`c1` for
    /// `~/.claude-auth-1`), and nothing for the shared one.
    var accountSlot: String? { login.accountSlot }

    /// The codex thread this process works for, as the one variable codex sets
    /// on every command it runs says: `CODEX_THREAD_ID`. Inherited by
    /// everything the command starts, and absent from what codex starts for no
    /// thread in particular — its MCP servers, its hooks. The rest of the
    /// environment goes no further than the read.
    let codexThreadID: String?

    /// Whether `--reconnect` stands among the arguments. A spelling like
    /// `namesListen`; what the window's `cmux events` is started with, and
    /// what kept it alive after the window.
    let namesReconnect: Bool

    /// Whether a Saqlume window started this process, as its environment
    /// says. See `SaqlumeWindowMark`; the rest of the environment goes no
    /// further than the read.
    let windowMark: SaqlumeWindowMark

    /// Whether the kernel handed over any environment at all: one variable
    /// or more was read. A program of macOS's own (`/bin/zsh`, `/bin/bash`,
    /// `/usr/bin/make`) hands over none to a neighbour, measured 2026-12-14
    /// on macOS 26.6.2 (task 150, measure 7), so this tells a process read
    /// and found without a variable from one that could not be read.
    let carriesEnvironment: Bool

    /// Why `saqlume-run` let this command go at once, as the wrapper says to
    /// its command in `SAQLUME_RUN_WHY`: `sandbox` or `no_answer`, and any
    /// word a newer wrapper adds. Inherited by everything the command
    /// starts; nothing for a run not of the wrapper or of one older than
    /// task 150. The first spelling wins; a value longer than 32 bytes or
    /// with anything unprinted is none.
    let runWhy: String?

    /// Whether `CODEX_SANDBOX` stands in the environment with a value: Codex
    /// sets it on every command of its sandbox. What tells an older wrapper's
    /// run kept off the socket by Codex's sandbox (task 150).
    let codexSandbox: Bool

    init(
        invocation: String? = nil,
        first: String? = nil,
        second: String? = nil,
        model: String? = nil,
        namesPrint: Bool = false,
        namesClaudePrint: Bool = false,
        namesCodexRunOnce: Bool = false,
        namesListen: Bool = false,
        namesBackground: Bool = false,
        login: ClaudeLogin = .unnamed,
        codexHome: String? = nil,
        codexThreadID: String? = nil,
        namesReconnect: Bool = false,
        windowMark: SaqlumeWindowMark = .none,
        carriesEnvironment: Bool = false,
        runWhy: String? = nil,
        codexSandbox: Bool = false
    ) {
        self.invocation = invocation
        self.first = first
        self.second = second
        self.model = model
        self.namesPrint = namesPrint
        self.namesClaudePrint = namesClaudePrint
        self.namesCodexRunOnce = namesCodexRunOnce
        self.namesListen = namesListen
        self.namesBackground = namesBackground
        self.login = login
        self.codexHome = codexHome
        self.codexThreadID = codexThreadID
        self.namesReconnect = namesReconnect
        self.windowMark = windowMark
        self.carriesEnvironment = carriesEnvironment
        self.runWhy = runWhy
        self.codexSandbox = codexSandbox
    }
}

/// Why `saqlume-run` let a command go at once without the queue, as it says
/// to the command in `SAQLUME_RUN_WHY` beside `SAQLUME_RUN_STATE=unqueued`
/// (task 150). The names and values stay: a wrapper of one version and a
/// helper of another meet on one Mac.
enum SaqlumeRunWhy: String, Sendable {
    /// `connect` to the helper's socket was refused by a sandbox
    /// (`LoadRunLine.Failure.denied`).
    case sandbox
    /// No socket, an older helper, or no answer in time.
    case noAnswer = "no_answer"

    static let variable = "SAQLUME_RUN_WHY"
}

/// What the environment of a process says of the Saqlume window that may
/// have started it. Read for the orphan reaper alone (`OrphanReaper`).
enum SaqlumeWindowMark: Equatable, Sendable {
    /// Neither of the two below.
    case none

    /// `SAQLUME_WINDOW_PID` stands in the environment: the window puts it on
    /// the `cmux events` it starts. The value is the window's pid, and nothing
    /// when it is not one. Saqlume wrote it itself, so it is the one value of
    /// an environment that may reach the journal.
    case marked(windowPID: Int32?)

    /// The environment is `CMUX_QUIET=1` and nothing else: what the window
    /// gave its `cmux events` before the marker. A shell hands its child the
    /// whole environment, so nothing the owner starts looks like this.
    case quietOnly
}

/// Reads the arguments of a running process.
///
/// They answer two questions — is this the agent at all, and is this run a
/// session or a service — and are never written to the database, the journal or a
/// diagnostic export. A third question, whether a `cmux events` is one a Saqlume
/// window left behind, is the one exception: the window's pid from Saqlume's own
/// marker goes into the journal line that says the orphan was stopped.
protocol EphemeralArgumentReading: Sendable {
    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments
}

struct AgentRecognizer: Sendable {
    private let pathResolver: any ExecutablePathResolving
    private let trust: any ExecutableTrust
    private let argumentClassifier: any EphemeralArgumentClassifying
    private let runningExecutables: any RunningExecutableInspecting
    private let notAgents = NotAgentMemory()

    init(
        pathResolver: any ExecutablePathResolving = FileSystemExecutablePathResolver(),
        trust: any ExecutableTrust = SystemServices.executableTrust(),
        argumentClassifier: any EphemeralArgumentClassifying = SubcommandArgumentClassifier(),
        runningExecutables: any RunningExecutableInspecting = KernelRunningExecutableInspector()
    ) {
        self.pathResolver = pathResolver
        self.trust = trust
        self.argumentClassifier = argumentClassifier
        self.runningExecutables = runningExecutables
    }

    /// Signatures named outright, on either system: the cases that say what a
    /// signature decides.
    init(
        pathResolver: any ExecutablePathResolving = FileSystemExecutablePathResolver(),
        signatureProvider: any ExecutableSignatureProviding,
        argumentClassifier: any EphemeralArgumentClassifying = SubcommandArgumentClassifier(),
        runningExecutables: any RunningExecutableInspecting = KernelRunningExecutableInspector()
    ) {
        self.init(
            pathResolver: pathResolver,
            trust: SignatureTrust(provider: signatureProvider),
            argumentClassifier: argumentClassifier,
            runningExecutables: runningExecutables)
    }

    func recognize(_ process: ProcessSnapshot) -> AgentVendor? {
        guard case let .recognized(vendor) = recognitionResult(process) else {
            return nil
        }
        return vendor
    }

    func recognitionResult(_ process: ProcessSnapshot) -> AgentRecognitionResult {
        guard let executablePath = process.resolvedExecutablePath else {
            return recognitionOfAMissingExecutable(process)
        }
        if notAgents.knows(process.identity, runs: executablePath) { return .notRecognized }
        guard let resolvedPath = pathResolver.resolveExecutablePath(executablePath) else {
            return .notRecognized
        }
        guard let profile = AgentExecutableProfile.matching(path: resolvedPath) else {
            notAgents.remember(process.identity, runs: executablePath)
            return .notRecognized
        }

        do {
            guard let provenance = try trust.provenance(ofExecutableAt: resolvedPath),
                  profile.accepts(provenance) else {
                return .notRecognized
            }
        } catch {
            return .indeterminate(diagnostic(
                identity: process.identity,
                operation: .signatureInspection,
                error: error
            ))
        }

        return classified(process, path: resolvedPath, profile: profile)
    }

    /// Forgets every process kept as no agent but [running]: the tracker
    /// says which are still there once a cycle.
    func forgetNotAgents(except running: Set<ProcessIdentity>) {
        notAgents.keep(only: running)
    }

    /// A process the provider found no path for, which is what one running a
    /// deleted file looks like. The path and the signature are the kernel's,
    /// and the arguments are read as for any other. See
    /// `KernelRunningExecutableInspector`.
    private func recognitionOfAMissingExecutable(
        _ process: ProcessSnapshot
    ) -> AgentRecognitionResult {
        // A session started through `~/.local/bin/claude` was started from the
        // link, which now leads to the newer version. The link picks the vendor
        // and nothing more: the signature is the one the kernel checked.
        guard let running = runningExecutables.executable(of: process.identity) else {
            return .notRecognized
        }
        let path = pathResolver.resolveExecutablePath(running.path) ?? running.path
        guard let profile = AgentExecutableProfile.matching(path: path),
              profile.accepts(running.provenance) else {
            return .notRecognized
        }
        return classified(process, path: path, profile: profile)
    }

    private func classified(
        _ process: ProcessSnapshot,
        path resolvedPath: String,
        profile: AgentExecutableProfile
    ) -> AgentRecognitionResult {
        do {
            let verdict = try argumentClassifier.classify(
                identity: process.identity,
                resolvedExecutablePath: resolvedPath
            )
            guard verdict?.vendor == nil || verdict?.vendor == profile.vendor else {
                return .notRecognized
            }
            // A service is the agent's executable without being the agent's work.
            // Counting one as a session would hold sleep for as long as it runs,
            // and these run for days. A tool is the agent's executable without
            // being the agent at all — its own search, its own helpers — and
            // counting one put a session in the owner's panel that he never
            // started, in whatever directory the tool happened to run in.
            switch verdict?.invocation {
            case .service: return .notRecognized
            case .tool: return .underAnotherName(profile.vendor)
            case .sharedServer: return .sharedServer(profile.vendor)
            case let .viewer(subcommand): return .viewer(profile.vendor, subcommand: subcommand)
            case .session, nil: break
            }
            return .recognized(profile.vendor)
        } catch {
            return .indeterminate(diagnostic(
                identity: process.identity,
                operation: .argumentInspection,
                error: error
            ))
        }
    }

    private func diagnostic(
        identity: ProcessIdentity,
        operation: AgentRecognitionOperation,
        error: Error
    ) -> AgentRecognitionDiagnostic {
        let operationDescription = switch operation {
        case .signatureInspection: "Signature inspection"
        case .argumentInspection: "Argument inspection"
        }
        let detail = (error as? ExecutableSignatureError)?.localizedDescription
        let suffix = detail.map { " \($0)" } ?? ""
        return AgentRecognitionDiagnostic(
            identity: identity,
            operation: operation,
            message: "\(operationDescription) failed for PID \(identity.pid).\(suffix)"
        )
    }
}

/// What the signature of one file was found to be, while the file stays the
/// one that was hashed.
struct SignatureVerdict: Equatable, Sendable {
    let path: String
    let stamp: CachingExecutableSignatureProvider.FileStamp
    let signature: ExecutableSignature
}

/// Where the signature cache keeps what it found between runs of the helper.
protocol SignatureVerdictKeeping: Sendable {
    func verdicts() -> [SignatureVerdict]
    func keep(_ verdicts: [SignatureVerdict])
}

/// The verdicts as a file beside the helper's settings, readable by the account
/// alone. Whoever can write it can already run anything as the owner, so it
/// guards against nothing but a stale or broken file: anything unreadable is no
/// verdict, and the hash is done again.
struct FileSignatureVerdicts: SignatureVerdictKeeping {
    let url: URL

    private struct Stored: Codable {
        var version = 1
        var verdicts: [Verdict]
    }

    private struct Verdict: Codable {
        let path: String
        let stamp: CachingExecutableSignatureProvider.FileStamp
        let identifier: String
        let teamIdentifier: String?
    }

    func verdicts() -> [SignatureVerdict] {
        guard let data = try? Data(contentsOf: url), data.count <= 1 << 20,
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == 1 else { return [] }
        return stored.verdicts.map {
            SignatureVerdict(
                path: $0.path,
                stamp: $0.stamp,
                signature: ExecutableSignature(
                    identifier: $0.identifier, teamIdentifier: $0.teamIdentifier
                )
            )
        }
    }

    func keep(_ verdicts: [SignatureVerdict]) {
        let stored = Stored(verdicts: verdicts.map {
            Verdict(
                path: $0.path,
                stamp: $0.stamp,
                identifier: $0.signature.identifier,
                teamIdentifier: $0.signature.teamIdentifier
            )
        })
        guard let data = try? JSONEncoder().encode(stored) else { return }
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]
        ) else { return }
        if rename(temporary.path, url.path) != 0 {
            try? FileManager.default.removeItem(at: temporary)
        }
    }
}

struct FileSystemExecutablePathResolver: ExecutablePathResolving {
    init() {}

    func resolveExecutablePath(_ path: String) -> String? {
        guard path.hasPrefix("/"), let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

#if os(macOS)
struct SecurityExecutableSignatureProvider: ExecutableSignatureProviding {
    init() {}

    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        let url = URL(fileURLWithPath: path) as CFURL
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url, SecCSFlags(), &staticCode)
        guard createStatus == errSecSuccess, let staticCode else {
            if isNegativeTrustStatus(createStatus) { return nil }
            throw ExecutableSignatureError.operationFailed(
                operation: "SecStaticCodeCreateWithPath",
                status: createStatus
            )
        }

        // Resources are deliberately not validated. The question here is whose
        // executable this process is running, and that is answered by the
        // Mach-O's own signature and certificate chain. Claude installs itself
        // as an application bundle that declares sealed resources and ships
        // none, so validating them rejected a genuine agent — a real session on
        // the owner's machine went unseen for exactly this reason.
        let validity = SecStaticCodeCheckValidity(
            staticCode,
            SecCSFlags(
                rawValue: kSecCSCheckAllArchitectures | kSecCSDoNotValidateResources
            ),
            nil
        )
        guard validity == errSecSuccess else {
            if isNegativeTrustStatus(validity) { return nil }
            throw ExecutableSignatureError.operationFailed(
                operation: "SecStaticCodeCheckValidity",
                status: validity
            )
        }

        var rawInformation: CFDictionary?
        let informationStatus = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &rawInformation
        )
        guard informationStatus == errSecSuccess else {
            if isNegativeTrustStatus(informationStatus) { return nil }
            throw ExecutableSignatureError.operationFailed(
                operation: "SecCodeCopySigningInformation",
                status: informationStatus
            )
        }
        guard let information = rawInformation as? [String: Any],
            let identifier = information[kSecCodeInfoIdentifier as String] as? String else {
            return nil
        }

        return ExecutableSignature(
            identifier: identifier,
            teamIdentifier: information[kSecCodeInfoTeamIdentifier as String] as? String
        )
    }

    private func isNegativeTrustStatus(_ status: OSStatus) -> Bool {
        switch status {
        case errSecCSUnsigned,
             errSecCSSignatureFailed,
             errSecCSSignatureUnsupported,
             errSecCSBadDictionaryFormat,
             errSecCSResourcesNotSealed,
             errSecCSResourcesNotFound,
             errSecCSResourcesInvalid,
             errSecCSBadResource,
             errSecCSResourceRulesInvalid,
             errSecCSReqInvalid,
             errSecCSReqUnsupported,
             errSecCSReqFailed,
             errSecCSBadObjectFormat,
             errSecCSSignatureInvalid,
             errSecCSInfoPlistFailed,
             errSecCSNoMainExecutable,
             errSecCSBadBundleFormat,
             errSecCSResourceDirectoryFailed,
             errSecCSUnsignedNestedCode,
             errSecCSBadNestedCode:
            true
        default:
            false
        }
    }
}
#endif

struct NoEphemeralArgumentClassifier: EphemeralArgumentClassifying {
    init() {}

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        nil
    }
}

/// Tells a session from a service by the subcommand the process was started with.
///
/// The list names services only. Anything else — no subcommand at all, a flag, or
/// a subcommand this build has never heard of — is a session. A subcommand added
/// by the vendor then holds sleep for nothing, which the owner notices and says;
/// the opposite mistake lets the Mac sleep on an agent that is working.
struct SubcommandArgumentClassifier: EphemeralArgumentClassifying {
    init(reader: any EphemeralArgumentReading = DarwinEphemeralArgumentReader()) {
        self.reader = reader
    }

    private let reader: any EphemeralArgumentReading

    func classify(
        identity: ProcessIdentity,
        resolvedExecutablePath: String
    ) throws -> EphemeralArgumentVerdict? {
        guard let profile = AgentExecutableProfile.matching(path: resolvedExecutablePath) else {
            return nil
        }
        let arguments = try reader.arguments(of: identity)
        guard profile.accepts(invocation: arguments.invocation) else {
            return EphemeralArgumentVerdict(
                vendor: nil, invocation: profile.keepsSessionsUnderAnotherName ? .tool : .service)
        }
        if let first = arguments.first, profile.viewerSubcommands.contains(first) {
            return EphemeralArgumentVerdict(vendor: nil, invocation: .viewer(first))
        }
        if profile.startsInTheBackground(arguments) {
            return EphemeralArgumentVerdict(vendor: nil, invocation: .service)
        }
        let namesService = arguments.first.map(profile.serviceSubcommands.contains) ?? false
        let invocation: AgentInvocation = switch (namesService, profile.isSharedServer(arguments)) {
        case (true, true): .sharedServer
        case (true, false): .service
        case (false, _): .session
        }
        return EphemeralArgumentVerdict(vendor: nil, invocation: invocation)
    }
}

struct DarwinEphemeralArgumentReader: EphemeralArgumentReading {
    init() {}

    func arguments(of identity: ProcessIdentity) throws -> EphemeralArguments {
        guard let buffer = Self.processArguments(pid: identity.pid) else {
            return EphemeralArguments()
        }
        // The arguments were read from whatever holds that PID now. Only a process
        // that still has the start time asked for can have been that process.
        guard let metadata = try? SystemServices.libprocSystem().processMetadata(pid: identity.pid),
              metadata.identity == identity else {
            return EphemeralArguments()
        }
        return Self.arguments(in: buffer)
    }

    static func processArguments(pid: Int32) -> [UInt8]? {
        #if os(macOS)
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return Array(buffer.prefix(size))
        #else
        return linuxProcessArguments(proc: ProcFileSystem(), pid: pid)
        #endif
    }

    #if os(Linux)
    /// `cmdline` and `environ` of `/proc/<pid>` laid out as macOS's
    /// `KERN_PROCARGS2`, so the one reader below reads both: `argc`, the
    /// program (here `argv[0]`), then the arguments and the environment, each
    /// ended by a zero. Nil when `cmdline` cannot be read; a process of
    /// another user keeps its `environ` closed, and comes without one.
    static func linuxProcessArguments(proc: ProcFileSystem, pid: Int32) -> [UInt8]? {
        guard let command = ProcFileSystem.contents(atPath: proc.path("\(pid)/cmdline")),
              !command.isEmpty
        else { return nil }
        let environment = ProcFileSystem.contents(atPath: proc.path("\(pid)/environ")) ?? Data()
        var arguments = command.split(separator: 0, omittingEmptySubsequences: false)
        if arguments.last?.isEmpty == true { arguments.removeLast() }
        var count = Int32(arguments.count).littleEndian
        var buffer = withUnsafeBytes(of: &count) { [UInt8]($0) }
        buffer += Array(arguments.first ?? Data()) + [0]
        buffer += Array(command)
        if command.last != 0 { buffer.append(0) }
        buffer += Array(environment)
        if environment.last != 0 { buffer.append(0) }
        return buffer
    }
    #endif

    /// `KERN_PROCARGS2` lays out `argc`, the executable path, padding, and then the
    /// arguments themselves, each terminated by a zero byte. The environment the
    /// process was started with follows the same way, up to an empty string.
    static func arguments(in buffer: [UInt8]) -> EphemeralArguments {
        let argumentCount = buffer.prefix(MemoryLayout<Int32>.size)
            .withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argumentCount >= 1 else { return EphemeralArguments() }

        var offset = MemoryLayout<Int32>.size
        while offset < buffer.count, buffer[offset] != 0 { offset += 1 }
        while offset < buffer.count, buffer[offset] == 0 { offset += 1 }

        /// The string at `offset` and past its zero, an empty one too; nothing
        /// once the buffer is spent.
        func string() -> String? {
            guard offset < buffer.count else { return nil }
            let start = offset
            while offset < buffer.count, buffer[offset] != 0 { offset += 1 }
            let value = String(decoding: buffer[start..<offset], as: UTF8.self)
            offset += 1
            return value
        }

        // Counted, not ended: an empty argument is one, and `claude --help`
        // gives one to turn the tools off (`--tools ""`). Read as the end of
        // the list, it hid `-p` after it and the whole environment (review of
        // task 398, 2026-12-17).
        var all: [String] = []
        while all.count < Int(argumentCount), let argument = string() {
            all.append(argument)
        }
        // Straight on from the last of `argc` arguments, so nothing of the
        // command line is ever read as the environment. The environment, unlike
        // the arguments, ends on an empty string.
        var environment: [String] = []
        while let variable = string(), !variable.isEmpty {
            environment.append(variable)
        }
        return EphemeralArguments(
            invocation: all.first,
            first: all.count >= 2 ? all[1] : nil,
            second: all.count >= 3 ? all[2] : nil,
            model: model(inArguments: all),
            namesPrint: namesPrint(inArguments: all),
            namesClaudePrint: namesClaudePrint(inArguments: all),
            namesCodexRunOnce: codexSubcommand(inArguments: all)
                .map(AgentSessionOrigin.codexRunsWithoutATerminal.contains) ?? false,
            namesListen: namesListen(inArguments: all),
            namesBackground: namesBackground(inArguments: all),
            login: ClaudeLogin(environment: environment),
            codexHome: environment.first { $0.hasPrefix("CODEX_HOME=") }
                .map { String($0.dropFirst("CODEX_HOME=".count)) }.flatMap { $0.isEmpty ? nil : $0 },
            codexThreadID: codexThreadID(inEnvironment: environment),
            namesReconnect: all.dropFirst().contains("--reconnect"),
            windowMark: windowMark(inEnvironment: environment),
            carriesEnvironment: !environment.isEmpty,
            runWhy: runWhy(inEnvironment: environment),
            codexSandbox: environment.first { $0.hasPrefix("CODEX_SANDBOX=") }
                .map { $0.count > "CODEX_SANDBOX=".count } ?? false
        )
    }

    /// The word `saqlume-run` left its command in `SAQLUME_RUN_WHY`, or
    /// nothing. The first spelling wins, the way `getenv` takes it.
    static func runWhy(inEnvironment environment: [String]) -> String? {
        let prefix = SaqlumeRunWhy.variable + "="
        guard let variable = environment.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let value = String(variable.dropFirst(prefix.count))
        guard !value.isEmpty, value.utf8.count <= 32,
              value.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || $0 == "_") })
        else { return nil }
        return value
    }

    /// The window's marker, the first spelling winning the way `getenv` takes
    /// it, or the bare environment the window gave its children before it.
    static func windowMark(inEnvironment environment: [String]) -> SaqlumeWindowMark {
        let prefix = "SAQLUME_WINDOW_PID="
        if let variable = environment.first(where: { $0.hasPrefix(prefix) }) {
            let windowPID = Int32(variable.dropFirst(prefix.count)).flatMap { $0 > 0 ? $0 : nil }
            return .marked(windowPID: windowPID)
        }
        return environment == ["CMUX_QUIET=1"] ? .quietOnly : .none
    }

    /// Whether `--listen` stands among the arguments, alone or with its value
    /// after `=`. Compared whole: `--listener` is some other flag.
    static func namesListen(inArguments arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0 == "--listen" || $0.hasPrefix("--listen=") }
    }

    /// Whether `--bg` or `--background` stands among the arguments. Compared
    /// whole: `--bg-spare` and `--bg-pty-host` are what the supervisor starts.
    static func namesBackground(inArguments arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0 == "--bg" || $0 == "--background" }
    }

    /// The thread codex set on this process, or nothing. The first spelling
    /// wins, the way `getenv` takes it; a value that cannot be an identifier —
    /// empty, too long, or with anything in it that is not printed — is none.
    static func codexThreadID(inEnvironment environment: [String]) -> String? {
        let prefix = "CODEX_THREAD_ID="
        guard let variable = environment.first(where: { $0.hasPrefix(prefix) }) else {
            return nil
        }
        let value = String(variable.dropFirst(prefix.count))
        guard !value.isEmpty,
              value.utf8.count <= 64,
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
                      || CharacterSet.whitespacesAndNewlines.contains($0)
              }) else {
            return nil
        }
        return value
    }

    /// Claude's own rule for which Keychain entry a run reads, and the word the
    /// row says for it. See `ClaudeLogin`.
    static func accountSlot(inEnvironment environment: [String]) -> String? {
        ClaudeLogin(environment: environment).accountSlot
    }

    /// The word for a store: its directory's last component without the dot,
    /// the prefix every such directory shares taken off — `.claude-auth-1` is
    /// `1`, `.claude-work` is `work`. A bare number would read as a count on the
    /// row, so it becomes what the owner types to start it: `c1`.
    static func accountSlot(ofDirectory directory: String) -> String? {
        var name = Substring(
            directory.split(separator: "/", omittingEmptySubsequences: true).last ?? ""
        )
        while name.hasPrefix(".") { name = name.dropFirst() }
        for prefix in ["claude-auth-", "claude-"] where name.hasPrefix(prefix) {
            let rest = name.dropFirst(prefix.count)
            if !rest.isEmpty { name = rest }
            break
        }
        guard !name.isEmpty,
              name.count <= 24,
              !name.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
                      || CharacterSet.newlines.contains($0)
              }) else {
            return nil
        }
        return name.allSatisfy({ $0.isASCII && $0.isNumber }) ? "c\(name)" : String(name)
    }

    /// The model a command line names, in the three shapes one is written in.
    ///
    /// Looked for rather than indexed: `--model` stands where the run happens to
    /// put it, and in the observer sessions of a plugin that is the seventh
    /// argument. The first one found wins, the way a program reading its own
    /// arguments would take it.
    static func model(inArguments arguments: [String]) -> String? {
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            if let value = argument.hasPrefix("--model=")
                ? String(argument.dropFirst("--model=".count))
                : (argument == "--model" || argument == "-m" ? iterator.next() : nil),
               let model = sanitizedModel(value) {
                return model
            }
        }
        return nil
    }

    /// The spellings `agy --help` gives its one-shot run, compared whole:
    /// `--prompt-interactive` is the owner's own session with its first message
    /// typed for him, and `--print-timeout` is a limit on a run, not the run.
    static let printFlags: Set<String> = ["-p", "--print", "--prompt"]

    /// Looked for rather than indexed, as the model is: a run that names its
    /// model first puts the flag later. `argv[0]` is what the process was started
    /// as and is never a flag.
    static func namesPrint(inArguments arguments: [String]) -> Bool {
        arguments.dropFirst().contains(where: printFlags.contains)
    }

    /// The spellings `claude --help` gives its one-shot run, compared whole the
    /// same way: `--prompt-suggestions` is a setting of a run, not the run.
    static let claudePrintFlags: Set<String> = ["-p", "--print"]

    static func namesClaudePrint(inArguments arguments: [String]) -> Bool {
        arguments.dropFirst().contains(where: claudePrintFlags.contains)
    }

    /// The options `codex --help` gives a value of one word after them
    /// (0.179.0), long and short: passed over with their value.
    static let codexValueOptions: Set<String> = [
        "-c", "--config", "--enable", "--disable", "--remote", "--remote-auth-token-env", "--env",
        "-m", "--model", "--local-provider", "-p", "--profile", "-s", "--sandbox", "-C", "--cd",
        "--add-dir", "-a", "--ask-for-approval",
    ]

    /// The options `codex --help` gives no value (0.179.0): passed over alone.
    static let codexBareOptions: Set<String> = [
        "--strict-config", "--cloud", "--oss", "--approve-for-me",
        "--dangerously-bypass-approvals-and-sandbox", "--dangerously-bypass-hook-trust", "--worktree",
        "--search", "--no-alt-screen", "--no-daemon",
        // Hidden from `codex --help`, taken all the same (review of task 417).
        "--yolo",
    ]

    /// The options of pictures, whose words after them, up to the next
    /// option, are all pictures: `codex -i a.png exec` is codex's own run
    /// with `exec` a picture, and `codex -i a.png -m gpt-5 exec` its `exec`
    /// (0.179.0). Joined on, `--image=a.png` and `-ia.png`, they take one
    /// word.
    static let codexPictureOptions: Set<String> = ["-i", "--image"]

    /// The subcommand codex was started with: its first word that is no
    /// option, the options before it passed over as `codex --help` gives
    /// them. Nothing where the line cannot be read for sure — an option it
    /// does not know, `--` — so a run read wrong stays the owner's: a call
    /// too many beats a wait that went quiet (task 417).
    static func codexSubcommand(inArguments arguments: [String]) -> String? {
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            guard argument.hasPrefix("-") else { return argument }
            if argument.hasPrefix("--"), argument.contains("="),
               codexValueOptions.union(codexPictureOptions)
                   .contains(String(argument.prefix { $0 != "=" })) {
                index += 1
            } else if codexPictureOptions.contains(argument) {
                index += 1
                while index < arguments.count, !arguments[index].hasPrefix("-") { index += 1 }
            } else if codexValueOptions.contains(argument) {
                index += 2
            } else if codexBareOptions.contains(argument) {
                index += 1
            } else if argument.count > 2, !argument.hasPrefix("--"),
                      codexValueOptions.union(codexPictureOptions)
                          .contains(String(argument.prefix(2))) {
                // `-mgpt-5`, `-ia.png`: a short option with its value joined on.
                index += 1
            } else {
                return nil
            }
        }
        return nil
    }

    /// A value is a model's name or it is nothing. Absent beats wrong here: the
    /// card says where its word came from, and a word that came from a flag with
    /// the next flag behind it came from nowhere.
    static func sanitizedModel(_ value: String) -> String? {
        guard !value.isEmpty,
              value.utf8.count <= 64,
              !value.hasPrefix("-"),
              !value.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
                      || CharacterSet.whitespacesAndNewlines.contains($0)
              }) else {
            return nil
        }
        return value
    }
}

extension AgentRecognizer {
    /// Whether the path is one of the agents' binaries, by the path alone:
    /// no signature and no arguments read, so it says what the process might
    /// be and not what it is. For a process the tracker has not judged yet
    /// (`CallerSession.place`).
    static func isAgentsBinary(path: String) -> Bool {
        AgentExecutableProfile.matching(path: path) != nil
    }
}

private struct AgentExecutableProfile {
    let vendor: AgentVendor
    let identifiers: Set<String>
    let teamIdentifier: String
    /// Subcommands that start something serving other processes rather than doing
    /// the work. Short-lived utilities are deliberately absent: they end on their
    /// own and hold nothing, and every name here has to be kept up to date.
    let serviceSubcommands: Set<String>

    /// Subcommands that open a tab showing the sessions the vendor's supervisor
    /// runs. See `AgentInvocation.viewer`.
    var viewerSubcommands: Set<String> = []

    /// Whether the run only hands a new session to the vendor's supervisor and
    /// exits: it holds no conversation, so it is a service while it waits.
    var startsInTheBackground: @Sendable (EphemeralArguments) -> Bool = { _ in false }

    /// What the vendor's own runs are started as.
    ///
    /// The file is not the answer and cannot be: claude's executable is named for
    /// its version, so «the process runs the file it should be running» is true of
    /// every tool the agent spawns out of that same file. This is the one thing
    /// left that differs, and it is compared by the last component of `argv[0]` —
    /// the path in front of it is the installation's business.
    let invocationNames: Set<String>

    /// Whether a run started as something else may still be a session, for its
    /// own file to say (`AgentInvocation.tool`). Claude Code's background
    /// sessions are; codex runs none that way, and its file under another name
    /// is its tool and no more. On Linux codex starts every command through
    /// itself as `codex-linux-sandbox`: asked, its reader of open files said
    /// «threads kept elsewhere», and each command was a row of its own, whose
    /// `saqlume-run` came out `not_own` (live check of task 109, 2026-12-17).
    var keepsSessionsUnderAnotherName = true

    /// Whether a run of a service subcommand is the vendor's shared server. See
    /// `AgentInvocation.sharedServer`.
    var isSharedServer: @Sendable (EphemeralArguments) -> Bool = { _ in false }

    /// Whether this run was started as the agent rather than as something the
    /// agent runs. An invocation nobody could read is not held against it: a
    /// process on its way out reads as unreadable, and refusing those would drop
    /// real sessions out of the owner's panel at random.
    func accepts(invocation: String?) -> Bool {
        guard let invocation else { return true }
        let name = invocation.split(separator: "/").last.map(String.init) ?? invocation
        return invocationNames.contains(name)
    }

    /// A signature without a team is never the vendor's: only a real Developer
    /// ID carries one, and an ad-hoc signature made on this machine carries
    /// none however well it names itself.
    func accepts(signature: ExecutableSignature) -> Bool {
        signature.teamIdentifier == teamIdentifier && identifiers.contains(signature.identifier)
    }

    /// The signature where there is one; a trusted file on the vendor's path
    /// on Linux, where the path is all that names the vendor.
    func accepts(_ provenance: ExecutableProvenance) -> Bool {
        switch provenance {
        case let .signed(signature): accepts(signature: signature)
        case .trustedFile: true
        }
    }

    /// One profile per vendor, so a new case is a new entry here rather than another
    /// `if` in a chain where a forgotten branch silently classifies it as claude or
    /// as unrecognised.
    static let profiles: [AgentVendor: AgentExecutableProfile] = [
        .codex: AgentExecutableProfile(
            vendor: .codex,
            identifiers: ["codex", "com.openai.codex"],
            teamIdentifier: "2DC432GLL2",
            serviceSubcommands: ["app-server", "exec-server", "mcp-server", "remote-control"],
            // `agents` is the list of the shared server's conversations, the
            // TUI opened without one of its own (0.163, `cli/src/main.rs`);
            // read as a session, it was a row without a name beside the row
            // of the conversation it showed (2026-10-22). Codex has no
            // `attach`: a conversation opens with `resume`, which holds it.
            viewerSubcommands: ["agents"],
            invocationNames: ["codex"],
            keepsSessionsUnderAnotherName: false,
            // `app-server --listen unix:// --managed-daemon` and the
            // `app-server daemon pid-update-loop` that keeps it current, as
            // codex 0.157.1 starts them (`app-server-daemon/src/backend/pid.rs`).
            // A bare `app-server` talks to the program that started it over its
            // own pipes — the codex plugin for Claude Code runs one under a
            // claude session — and is that program's.
            isSharedServer: { $0.first == "app-server" && ($0.namesListen || $0.second == "daemon") }
        ),
        .claude: AgentExecutableProfile(
            vendor: .claude,
            identifiers: ["com.anthropic.claude-code"],
            teamIdentifier: "Q6L2SF6YDW",
            // `--bg-pty-host` is the terminal a background session runs in:
            // the supervisor starts one per session, as `claude` out of the
            // application bundle, and it holds a pseudoterminal and nothing
            // else. Read as a session, it was a row in the directory of the
            // session it serves (2026-10-11).
            serviceSubcommands: [
                "rc", "remote-control", "gateway", "mcp", "daemon", "--bg-pty-host",
            ],
            // `agents` is the view background sessions are managed from and
            // `attach` opens one of them in a terminal; neither holds a
            // conversation, and read as a session each was a row named after
            // its directory (2026-10-14).
            viewerSubcommands: ["agents", "attach"],
            // `claude --bg` asks about trusting the folder in its terminal,
            // hands the session to the supervisor and exits; read as a
            // session, it was a lit row beside its job's (2026-10-17).
            startsInTheBackground: { $0.namesBackground },
            invocationNames: ["claude", "claude-code"],
            // `daemon run --origin transient --spawned-by …`, as 2.1.296 starts
            // its supervisor, and the bare `daemon` its help gives the same
            // meaning. `daemon status`, `logs`, `stop` and `uninstall` ask the
            // supervisor something and exit.
            isSharedServer: {
                $0.first == "daemon"
                    && ($0.second == nil || $0.second == "run" || $0.second?.hasPrefix("-") == true)
            }
        ),
        // agy signs under Google's own Developer ID and puts the bare word `cli`
        // in the identifier, where the other two put a name nobody else would
        // choose. The team still answers — an ad-hoc signature carries none — but
        // the identifier alone says less here, which is why the path below is
        // narrow.
        .agy: AgentExecutableProfile(
            vendor: .agy,
            identifiers: ["cli"],
            teamIdentifier: "EQHXZ8M8AV",
            serviceSubcommands: ["remote-control", "mic-serve", "mcp"],
            invocationNames: ["agy"]
        ),
    ]

    static func matching(path: String) -> AgentExecutableProfile? {
        for vendor in AgentVendor.allCases where matches(path: path, vendor: vendor) {
            return profiles[vendor]
        }
        return nil
    }

    private static func matches(path: String, vendor: AgentVendor) -> Bool {
        switch vendor {
        case .codex: isCodexPath(path)
        case .claude: isClaudePath(path)
        case .agy: isAgyPath(path)
        }
    }

    private static func isCodexPath(_ path: String) -> Bool {
        let components = pathComponents(path)
        guard path.hasPrefix("/") else { return false }
        if isCaskPath(
            components,
            token: "codex",
            appleSiliconSuffixes: [["bin", "codex"], ["codex-aarch64-apple-darwin"]],
            intelSuffixes: [["bin", "codex"], ["codex-x86_64-apple-darwin"]]
        ) {
            return true
        }
        guard components.last == "codex" else { return false }
        return hasAdjacentComponents(["@openai", "codex"], in: components)
            || components.suffix(4) == ["Codex.app", "Contents", "MacOS", "codex"]
            || hasAdjacentComponents([".local", "share", "codex"], in: components)
            || matchesVersionedTail(
                components,
                prefix: [".codex", "packages", "standalone", "releases"],
                suffix: ["bin", "codex"]
            )
            // The package codex's shared server runs out of, since 0.157.1.
            || matchesVersionedTail(
                components,
                prefix: [".codex", "packages", "app-server-daemon", "releases"],
                suffix: ["bin", "codex"]
            )
    }

    /// agy installs into `~/.local/bin` and says so itself: its own PATH check
    /// names that directory, and it looks for its bundled ripgrep there. One
    /// class rather than the several the other two need, because there is one
    /// installer. `agy install --dir` can put it somewhere else, and a copy
    /// installed that way is not recognised until somebody runs one and says so.
    private static func isAgyPath(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        return pathComponents(path).suffix(3) == [".local", "bin", "agy"]
    }

    private static func isClaudePath(_ path: String) -> Bool {
        let components = pathComponents(path)
        guard path.hasPrefix("/") else { return false }
        if isCaskPath(
            components,
            token: "claude-code",
            appleSiliconSuffixes: [["claude"]],
            intelSuffixes: [["claude"]]
        ) || isCaskPath(
            components,
            token: "claude-code@latest",
            appleSiliconSuffixes: [["claude"]],
            intelSuffixes: [["claude"]]
        ) {
            return true
        }
        if matchesVersionedTail(
            components,
            prefix: [".local", "share", "claude", "versions"],
            suffix: []
        ) || matchesVersionedTail(
            components,
            prefix: [".local", "share", "claude", "versions", "bundles"],
            suffix: claudeBundleExecutable
        ) {
            return true
        }
        guard components.last == "claude" || components.last == "claude-code" else {
            return false
        }
        if components.suffix(4) == ["ClaudeCode.app", "Contents", "MacOS", "claude"] {
            return true
        }
        return hasAdjacentComponents(["@anthropic-ai", "claude-code"], in: components)
    }

    /// Where Claude Code's own install keeps a version's executable since
    /// 2.1.349: `versions/2.1.349` is a link to
    /// `versions/bundles/2.1.349@<hash>/claude.app/Contents/MacOS/claude`, and
    /// the kernel names a process by the file the link leads to. Every session
    /// started after the update of 2026-12-16 was no agent to the helper
    /// until this path was known.
    static let claudeBundleExecutable = ["claude.app", "Contents", "MacOS", "claude"]

    private static func pathComponents(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    private static func isCaskPath(
        _ components: [String],
        token: String,
        appleSiliconSuffixes: [[String]],
        intelSuffixes: [[String]]
    ) -> Bool {
        let applePrefix = ["opt", "homebrew", "Caskroom", token]
        let intelPrefix = ["usr", "local", "Caskroom", token]
        if components.starts(with: applePrefix) {
            return matchesCaskRemainder(
                Array(components.dropFirst(applePrefix.count)),
                suffixes: appleSiliconSuffixes
            )
        }
        if components.starts(with: intelPrefix) {
            return matchesCaskRemainder(
                Array(components.dropFirst(intelPrefix.count)),
                suffixes: intelSuffixes
            )
        }
        return false
    }

    private static func matchesCaskRemainder(
        _ remainder: [String],
        suffixes: [[String]]
    ) -> Bool {
        guard let version = remainder.first, isVersionComponent(version) else { return false }
        let tail = Array(remainder.dropFirst())
        return suffixes.contains(tail)
    }

    private static func matchesVersionedTail(
        _ components: [String],
        prefix: [String],
        suffix: [String]
    ) -> Bool {
        let requiredCount = prefix.count + 1 + suffix.count
        guard components.count >= requiredCount else { return false }
        let tail = Array(components.suffix(requiredCount))
        guard Array(tail.prefix(prefix.count)) == prefix,
              isVersionComponent(tail[prefix.count]) else {
            return false
        }
        return Array(tail.suffix(suffix.count)) == suffix
    }

    private static func isVersionComponent(_ component: String) -> Bool {
        component.first?.isNumber == true
    }

    private static func hasAdjacentComponents(
        _ expected: [String],
        in components: [String]
    ) -> Bool {
        guard !expected.isEmpty, components.count >= expected.count else { return false }
        for start in 0...(components.count - expected.count) {
            if Array(components[start..<(start + expected.count)]) == expected {
                return true
            }
        }
        return false
    }
}

extension AgentRecognizer {
    /// The version of the agent's program a process runs, as the path of its
    /// executable names it, and nothing for a path that names none: Claude
    /// Code's `~/.local/share/claude/versions/2.1.312`, the release directory
    /// of codex's own packages (`…/releases/0.165.0-aarch64-apple-darwin/bin/codex`),
    /// and the version directory of a Homebrew cask. The path of the running
    /// file rather than what `claude --version` says now: an update moves the
    /// link, and a session started before it runs the old file still. The
    /// owner's question of 2026-10-28, «можно показывать в карточке, на какой
    /// версии cli работает сессия?».
    static func cliVersion(ofExecutable path: String?) -> String? {
        guard let path, path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/").map(String.init)
        if let at = components.lastIndex(of: "versions"), at == components.count - 2, at >= 3,
           Array(components[(at - 3)..<at]) == [".local", "share", "claude"] {
            return version(components[at + 1])
        }
        let bundled = AgentExecutableProfile.claudeBundleExecutable
        if components.count >= bundled.count + 6,
           Array(components.suffix(bundled.count)) == bundled {
            let at = components.count - bundled.count - 1
            if Array(components[(at - 5)..<at]) == [".local", "share", "claude", "versions", "bundles"],
               let release = components[at].split(separator: "@", maxSplits: 1).first {
                return version(String(release))
            }
        }
        if let at = components.lastIndex(of: "releases"), at + 1 < components.count,
           at >= 3, components[at - 3] == ".codex" {
            var release = components[at + 1]
            for triple in ["-aarch64-apple-darwin", "-x86_64-apple-darwin"] where release.hasSuffix(triple) {
                release.removeLast(triple.count)
            }
            return version(release)
        }
        if let at = components.firstIndex(of: "Caskroom"), at + 2 < components.count - 1 {
            return version(components[at + 2])
        }
        return nil
    }

    /// The version of a codex installed from npm, whose path names none: the
    /// platform package holding the binary
    /// (`…/node_modules/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex`)
    /// names it in its `package.json` only, as `0.166.0-darwin-arm64`. Nothing
    /// when that file changed after [startedAt]: an update has replaced the
    /// package since, and the process runs the file from before it.
    static func npmVersion(ofExecutable path: String?, startedAt: Date) -> String? {
        guard let manifest = npmManifest(ofExecutable: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: manifest),
              let changed = attributes[.modificationDate] as? Date, changed <= startedAt,
              let data = FileManager.default.contents(atPath: manifest)
        else { return nil }
        return npmVersion(ofManifest: data)
    }

    /// Where the `package.json` of the npm package an executable belongs to
    /// lies, for a codex package only: `@openai/codex…` in `node_modules`, the
    /// binary under its `vendor/<platform>/bin` — the platform package now,
    /// `@openai/codex` itself in older releases.
    static func npmManifest(ofExecutable path: String?) -> String? {
        guard let path, path.hasPrefix("/") else { return nil }
        let components = path.split(separator: "/").map(String.init)
        guard components.count >= 7,
              components[components.count - 4] == "vendor",
              components[components.count - 2] == "bin",
              components[components.count - 7] == "node_modules",
              components[components.count - 6] == "@openai",
              components[components.count - 5].hasPrefix("codex")
        else { return nil }
        return "/" + components.dropLast(4).joined(separator: "/") + "/package.json"
    }

    /// The version a codex platform package's `package.json` names, without
    /// the platform npm adds to it.
    static func npmVersion(ofManifest data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var word = object["version"] as? String
        else { return nil }
        for platform in ["-darwin-arm64", "-darwin-x64"] where word.hasSuffix(platform) {
            word.removeLast(platform.count)
        }
        return version(word)
    }

    /// [word] when it reads as a version — a digit first, then digits, letters,
    /// dots, pluses and dashes, at most forty — and nothing otherwise: a path
    /// is the owner's to name, and the card shows what comes of it.
    static func version(of word: String?) -> String? {
        word.flatMap(version)
    }

    private static func version(_ word: String) -> String? {
        guard let first = word.first, first.isASCII, first.isNumber, word.count <= 40,
              word.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".+-".contains($0)) })
        else { return nil }
        return word
    }
}

/// The version each session's root process runs, read once a process: a codex
/// from npm costs a file read, and a process never changes what it runs.
struct CLIVersions: Sendable {
    private var known: [ProcessIdentity: String?] = [:]

    mutating func version(of identity: ProcessIdentity, executable: String?) -> String? {
        if let version = known[identity] { return version }
        guard let executable else { return nil }
        let startedAt = Date(timeIntervalSince1970: TimeInterval(identity.startTime) / 1_000_000)
        let version = AgentRecognizer.cliVersion(ofExecutable: executable)
            ?? AgentRecognizer.npmVersion(ofExecutable: executable, startedAt: startedAt)
        if known.count >= 512 { known.removeAll() }
        known[identity] = version
        return version
    }
}

/// The processes found to be no agent by their path alone.
///
/// The tracker asks about every process of the owner every cycle, and nearly
/// all of them are no agent: `realpath` and the profile match of those took
/// 2.6 s in thirty of the helper's actor under a load of sixteen on
/// 2026-11-18, while every route waited. Neither answer changes while the
/// process runs the same program, and `exec`, which keeps the pid and the
/// start time, changes the path it is kept under. Only a path that resolved
/// and matched no profile is kept: one that would not resolve may be a
/// moment's failure, and what a signature or the arguments say is asked
/// every time, as it was.
final class NotAgentMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [ProcessIdentity: String] = [:]

    func knows(_ identity: ProcessIdentity, runs path: String) -> Bool {
        lock.withLock { paths[identity] == path }
    }

    func remember(_ identity: ProcessIdentity, runs path: String) {
        lock.withLock { paths[identity] = path }
    }

    func keep(only running: Set<ProcessIdentity>) {
        lock.withLock { paths = paths.filter { running.contains($0.key) } }
    }
}

extension AgentRecognizer {
    /// Whether [invocation], a process's `argv[0]`, is what [vendor]'s own
    /// runs are started as: the hook bridge's way to find its session's
    /// process above it (`NoticeReader`).
    ///
    /// A process that titled itself counts too: claude's background session
    /// and its terminal rename themselves to `claude bg-spare` and
    /// `claude bg-pty-host` (2.1.340), and the bridge then took the shared
    /// supervisor above them for its session, so the owner's words in its
    /// console came from a foreign process and counted for nothing
    /// (2026-12-09). Whether the run serves others is `serves`.
    static func invokes(_ vendor: AgentVendor, _ invocation: String?) -> Bool {
        guard let invocation, let profile = AgentExecutableProfile.profiles[vendor] else { return false }
        if profile.accepts(invocation: invocation) { return true }
        let name = invocation.split(separator: "/").last.map(String.init) ?? invocation
        guard let title = name.split(separator: " ", maxSplits: 1).first, title.count < name.count else {
            return false
        }
        return profile.accepts(invocation: String(title))
    }

    /// Whether a run of [vendor] started with [first] as its subcommand
    /// serves other processes rather than holding a conversation: claude's
    /// supervisor (`daemon`), a background session's terminal
    /// (`--bg-pty-host`), Codex's servers.
    static func serves(_ vendor: AgentVendor, _ first: String?) -> Bool {
        guard let first, let profile = AgentExecutableProfile.profiles[vendor] else { return false }
        return profile.serviceSubcommands.contains(first)
    }
}
