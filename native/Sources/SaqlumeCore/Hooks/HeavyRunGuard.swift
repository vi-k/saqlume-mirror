import Foundation

/// The second question of the bridge's guard (`DeviceGuard`): whether a Bash
/// command starts a heavy run past the queue of heavy runs (task 463). Such
/// a command is refused with the way to run it.
///
/// The run is judged here, by what the helper measured of it before
/// (`HeavyRunMemory`) or, unmeasured, by the list of runs known for heavy.
/// The helper is asked only when a refusal is due: whether the queue is
/// there for this session. No word of the command goes to it. Every doubt
/// lets the command go.
struct HeavyRunGuard: Sendable {
    /// How long the helper is waited for: the lease's question after it
    /// keeps its own second within the guard's whole patience.
    static let patience: Duration = .milliseconds(400)

    let line: any DeviceGuardLine
    let environment: [String: String]
    let memory: @Sendable () -> HeavyRunMemory
    let language: @Sendable () -> AppLanguage.Resolved
    /// Whether `saqlume-run` is where the refusal sends the session.
    let hasWrapper: @Sendable () -> Bool

    init(
        line: any DeviceGuardLine, environment: [String: String],
        memory: @escaping @Sendable () -> HeavyRunMemory,
        language: @escaping @Sendable () -> AppLanguage.Resolved,
        hasWrapper: @escaping @Sendable () -> Bool
    ) {
        self.line = line
        self.environment = environment
        self.memory = memory
        self.language = language
        self.hasWrapper = hasWrapper
    }

    /// The guard as the bridge has it: the helper's files in [boxes], the
    /// wrapper by its variable or in [bin], the folder it is published to.
    init(socketURL: URL, boxes: URL, bin: URL, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.init(
            line: UnixSocketDeviceGuardLine(socketURL: socketURL, route: "check_heavy_run", patience: Self.patience),
            environment: environment,
            memory: { HeavyRunMemory.read(boxes: boxes) },
            language: { AgentNotices.read(boxes: boxes) },
            hasWrapper: {
                [environment["SAQLUME_RUN_BIN"], bin.appendingPathComponent(LoadRunWatch.wrapperName).path]
                    .compactMap { $0 }.contains(where: FileManager.default.isExecutableFile(atPath:))
            })
    }

    /// The refusal of [command] started in [cwd], or nil to let it go.
    func refusal(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity?, command: String, cwd: String?
    ) -> String? {
        // Inside a run that holds a place everything has one.
        guard (environment["SAQLUME_RUN_PLACE"] ?? "").isEmpty else { return nil }
        let runs = HeavyRunParser.runs(in: command, cwd: cwd, home: environment["HOME"])
        guard !runs.isEmpty, !HeavyRunParser.isMarkedLight(command) else { return nil }
        let memory = memory()
        for run in runs {
            let measured = HeavyRunFingerprint(run).flatMap(memory.verdict(of:))
            guard measured == .heavy || (measured == nil && run.listed) else { continue }
            guard hasWrapper(), isQueued(vendor: vendor, sessionID: sessionID, process: process) else { return nil }
            return AgentNotices.heavyRun(run.words, measured: measured != nil, in: language())
        }
        return nil
    }

    private func isQueued(vendor: AgentVendor, sessionID: String, process: ProcessIdentity?) -> Bool {
        var request: [String: JSONValue] = ["vendor": .string(vendor.rawValue), "session_id": .string(sessionID)]
        if let process { request["process"] = DeviceGuard.wire(process) }
        guard case let .object(answer)? = line.verdict(request) else { return false }
        return answer["verdict"] == .string("deny")
    }
}
