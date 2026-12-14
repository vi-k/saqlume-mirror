import Foundation

/// What the environment of one process says to the watch of heavy runs
/// (task 150, design §1): whether the kernel handed any of it over, the codex
/// thread it works for, and what `saqlume-run` told it. Nothing else of the
/// environment goes further than the read.
struct RunEnvironment: Equatable, Sendable {
    /// Whether one variable or more was read (`EphemeralArguments.carriesEnvironment`).
    let carries: Bool
    /// `CODEX_THREAD_ID`.
    let thread: String?
    /// `SAQLUME_RUN_WHY`.
    let runWhy: String?
    /// `CODEX_SANDBOX` with a value.
    let codexSandbox: Bool

    init(carries: Bool, thread: String? = nil, runWhy: String? = nil, codexSandbox: Bool = false) {
        self.carries = carries
        self.thread = thread
        self.runWhy = runWhy
        self.codexSandbox = codexSandbox
    }

    init(_ arguments: EphemeralArguments) {
        self.init(
            carries: arguments.carriesEnvironment, thread: arguments.codexThreadID, runWhy: arguments.runWhy,
            codexSandbox: arguments.codexSandbox)
    }

    /// A process that could not be read: what a dying one looks like too.
    static let unread = RunEnvironment(carries: false)
}

/// The environments read for the watch of runs, kept by process and the
/// program it ran when read: a command is forked and only then becomes
/// itself, under the same pid and start time, and a read in between finds its
/// parent's environment. Read again when the program changes, as
/// `SessionTracker`'s thread readings are; a process not read in a cycle is
/// forgotten after it (`forgetUnread`).
struct RunEnvironmentReadings: Sendable {
    private struct Reading: Sendable {
        let program: String?
        let environment: RunEnvironment
    }

    private var readings: [ProcessIdentity: Reading] = [:]
    private var read: Set<ProcessIdentity> = []

    init() {}

    /// The environment of [process], read through [reader] unless it was
    /// read for the program it runs.
    mutating func environment(of process: ProcessSnapshot, reader: any EphemeralArgumentReading) -> RunEnvironment {
        read.insert(process.identity)
        let program = process.resolvedExecutablePath
        if let known = readings[process.identity], known.program == program { return known.environment }
        let environment = (try? reader.arguments(of: process.identity)).map(RunEnvironment.init) ?? .unread
        readings[process.identity] = Reading(program: program, environment: environment)
        return environment
    }

    /// Ends a cycle: what it did not read is let go.
    mutating func forgetUnread() {
        readings = readings.filter { read.contains($0.key) }
        read = []
    }
}
