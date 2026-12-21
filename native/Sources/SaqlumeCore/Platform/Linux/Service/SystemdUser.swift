import Foundation

/// What `systemctl --user show` says of the helper's service.
struct ServiceShow: Equatable, Sendable {
    /// `loaded`, `not-found`, …
    var loadState = "not-found"
    /// `active`, `inactive`, `failed`, `activating`, …
    var activeState = "inactive"
    /// `enabled`, `linked`, `disabled`, empty for a unit not found.
    var unitFileState = ""
    var mainPID: Int32 = 0
    /// The last exit code of the program.
    var execMainStatus: Int32 = 0
    /// The program `ExecStart` names; nil without one.
    var program: String?

    var isLoaded: Bool { loadState == "loaded" }
    var isEnabled: Bool { ["enabled", "enabled-runtime", "linked", "linked-runtime"].contains(unitFileState) }
    var isRunning: Bool { activeState == "active" && mainPID > 0 }
    var isFailed: Bool { activeState == "failed" }

    static let properties = "LoadState,ActiveState,UnitFileState,MainPID,ExecMainStatus,ExecStart"

    /// The lines `systemctl show -p …` prints, `Key=value` each.
    init(shown: String) {
        for line in shown.split(separator: "\n") {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals]
            let value = String(line[line.index(after: equals)...])
            switch key {
            case "LoadState": loadState = value
            case "ActiveState": activeState = value
            case "UnitFileState": unitFileState = value
            case "MainPID": mainPID = Int32(value) ?? 0
            case "ExecMainStatus": execMainStatus = Int32(value) ?? 0
            case "ExecStart": program = ServiceUnit.program(inShownExecStart: value)
            default: break
            }
        }
    }

    init() {}
}

/// The user's service manager, as the installer asks it (task 110, design
/// §7): a protocol, so that the installer runs on doubles on both systems.
protocol SystemdUser: Sendable {
    /// Whether `systemctl` is there at all.
    var isPresent: Bool { get }
    /// Whether the user's service manager answers.
    func answers() -> Bool
    /// Whether [unit] is active: `graphical-session.target` for a session.
    func isActive(_ unit: String) -> Bool
    func show(_ unit: String) throws -> ServiceShow
    func daemonReload() throws
    /// Enables the unit file at [path], by its full path.
    func enable(path: String) throws
    /// Stops [unit]; a unit already inactive stops without a word.
    func stop(_ unit: String) throws
    /// Takes [unit]'s links away. Not `disable --now`: its stop comes after
    /// the reload that takes the links away, and a manager that lets the
    /// unit go on that reload refuses the stop, "Unit … not loaded" (task
    /// 114, seen on Plasma after the window moved folder).
    func disable(_ unit: String) throws
    func restart(_ unit: String) throws
    func resetFailed(_ unit: String) throws
}

/// A call to `systemctl` that did not go: its arguments, code and what it
/// said on stderr.
struct SystemctlFailure: Error, Equatable {
    let arguments: [String]
    let code: Int32
    let said: String
}

/// `systemctl --user` for real. Every call is given [patience]; without
/// `XDG_RUNTIME_DIR`, as over a bare `su`, it is given `/run/user/<uid>`,
/// where the user's manager listens.
struct LiveSystemdUser: SystemdUser {
    let program: String?
    var patience: TimeInterval = 30

    init(program: String? = LiveSystemdUser.locate()) {
        self.program = program
    }

    static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for folder in path + ["/usr/bin", "/bin"] where folder.hasPrefix("/") {
            let candidate = folder + "/systemctl"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    var isPresent: Bool { program != nil }

    func answers() -> Bool {
        (try? run(["show", "--property=Version"])) != nil
    }

    func isActive(_ unit: String) -> Bool {
        (try? run(["is-active", "--quiet", unit])) != nil
    }

    func show(_ unit: String) throws -> ServiceShow {
        ServiceShow(shown: try run(["show", "--property=\(ServiceShow.properties)", unit]))
    }

    func daemonReload() throws { _ = try run(["daemon-reload"]) }
    func enable(path: String) throws { _ = try run(["enable", path]) }
    func stop(_ unit: String) throws { _ = try run(["stop", unit]) }
    func disable(_ unit: String) throws { _ = try run(["disable", unit]) }
    func restart(_ unit: String) throws { _ = try run(["restart", unit]) }
    func resetFailed(_ unit: String) throws { _ = try run(["reset-failed", unit]) }

    /// `systemctl --user <arguments>`: its stdout, or a failure with its code.
    func run(_ arguments: [String]) throws -> String {
        let arguments = ["--user", "--no-pager"] + arguments
        guard let program else { throw SystemctlFailure(arguments: arguments, code: 127, said: "no systemctl") }
        var environment = ProcessInfo.processInfo.environment
        if (environment["XDG_RUNTIME_DIR"] ?? "").isEmpty {
            environment["XDG_RUNTIME_DIR"] = "/run/user/\(getuid())"
        }
        let result = try ChildRun.run(program, arguments, environment: environment, patience: patience)
        guard result.code == 0 else {
            throw SystemctlFailure(arguments: arguments, code: result.code, said: result.stderr)
        }
        return result.stdout
    }
}

/// A program run to its end with a limit, its output read whole.
enum ChildRun {
    struct Result: Equatable {
        let code: Int32
        let stdout: String
        let stderr: String
    }

    struct TimedOut: Error {}

    static func run(
        _ program: String, _ arguments: [String], environment: [String: String]? = nil, patience: TimeInterval
    ) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        if let environment { process.environment = environment }
        let out = Pipe()
        let err = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = err
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        // Read while it runs, so that a full pipe never holds it.
        let reads = DispatchGroup()
        nonisolated(unsafe) var stdout = Data()
        nonisolated(unsafe) var stderr = Data()
        DispatchQueue.global().async(group: reads) { stdout = out.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: reads) { stderr = err.fileHandleForReading.readDataToEndOfFile() }
        guard finished.wait(timeout: .now() + patience) == .success else {
            process.terminate()
            if finished.wait(timeout: .now() + 1) != .success { kill(process.processIdentifier, SIGKILL) }
            throw TimedOut()
        }
        _ = reads.wait(timeout: .now() + 2)
        return Result(
            code: process.terminationStatus,
            stdout: String(decoding: stdout, as: UTF8.self),
            stderr: String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
