#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
#if canImport(os)
import os
#endif

/// Whose limits are asked for.
enum LimitsTarget: Equatable, Sendable {
    /// Claude Code's login of the folder `storage`, empty for the shared one.
    case claude(storage: String)
    case codex
}

/// Asks the programs themselves for a login's limits (task 385).
protocol LimitsAsking: Sendable {
    /// Asks and waits for the answer, one program at a time.
    func ask(_ target: LimitsTarget) async -> LimitsAnswer
    /// `processes` without the programs being asked and what they started:
    /// they are no sessions and no work of the owner's.
    func leavingOwn(_ processes: [ProcessSnapshot]) -> [ProcessSnapshot]
    /// Removes the folders no question used for long, asking on or off.
    func dropUnusedFolders()
}

/// Starts `claude` or `codex` for a second, asks it over its own pipes and
/// reads the answer. The program goes to the server under its own login;
/// saqlume never reads the login itself, which Anthropic's rules and task 59
/// forbid. No turn of a model is started and no conversation written.
///
/// See `docs/records/2026-12-22-rate-limit-polling-design.md`.
final class LimitsProbe: LimitsAsking {
    /// How long an answer may take, the asking for the `PATH` counted: the
    /// window gives the helper up after thirty seconds of silence. Measured:
    /// one to two seconds.
    static let patience: TimeInterval = 20

    /// The most of its output that is read.
    static let longestOutput = 1 << 20

    /// How long a folder no poll used is kept.
    static let keptFor: TimeInterval = 30 * 86_400

    /// `--safe-mode` and `--strict-mcp-config` keep hooks, plugins and MCP
    /// servers from starting, and the folder of its own keeps the user's
    /// status line and settings out.
    static let claudeArguments = [
        "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
        "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
    ]

    /// What of the user's Claude Code settings the program is still told: its
    /// own folder does not name them, and behind a proxy it would hear nothing.
    static let networkNames = [
        "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy", "NODE_EXTRA_CA_CERTS",
    ]

    private let root: URL
    private let home: URL
    private let path: @Sendable () -> String?
    private let forgetPath: @Sendable () -> Void
    private let environment: [String: String]
    private let settings: URL
    private let patience: TimeInterval
    private let queue = DispatchQueue(label: "saqlume.limits-probe", qos: .utility)

    /// The programs started and not yet left out of a scan: the one running,
    /// and those that ended lately, which a scan begun before may still show.
    private let own = OSAllocatedUnfairLock<[pid_t: Date?]>(initialState: [:])

    /// How long an ended program is still looked for in a scan.
    private static let scanAge: TimeInterval = 60

    /// - Parameters:
    ///   - root: where each login's folder of settings lies.
    ///   - home: the user's folder, whose `.local/bin` is looked into first.
    ///   - path: the terminal's `PATH`, by which the programs are found.
    ///   - settings: the user's settings of Claude Code.
    init(
        root: URL, home: URL, path: @escaping @Sendable () -> String?, forgetPath: @escaping @Sendable () -> Void = {},
        environment: [String: String] = ProcessInfo.processInfo.environment,
        settings: URL, patience: TimeInterval = LimitsProbe.patience
    ) {
        self.root = root
        self.home = home
        self.path = path
        self.forgetPath = forgetPath
        self.environment = environment
        self.settings = settings
        self.patience = patience
    }

    func ask(_ target: LimitsTarget) async -> LimitsAnswer {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.askNow(target)) }
        }
    }

    func leavingOwn(_ processes: [ProcessSnapshot]) -> [ProcessSnapshot] {
        let now = Date()
        let pids = own.withLock { own in
            own = own.filter { _, ended in ended.map { now.timeIntervalSince($0) < Self.scanAge } ?? true }
            return Set(own.keys)
        }
        guard !pids.isEmpty else { return processes }
        let helper = getpid()
        // The parent too: a pid that ended may be another program's by now.
        var leaving = Set(processes.filter { pids.contains($0.identity.pid) && $0.parentPID == helper }.map(\.identity.pid))
        guard !leaving.isEmpty else { return processes }
        var before = 0
        while before != leaving.count {
            before = leaving.count
            for process in processes where leaving.contains(process.parentPID) {
                leaving.insert(process.identity.pid)
            }
        }
        return processes.filter { !leaving.contains($0.identity.pid) }
    }

    // MARK: - One question

    private func askNow(_ target: LimitsTarget) -> LimitsAnswer {
        let began = ProcessInfo.processInfo.systemUptime
        let path = path() ?? environment["PATH"] ?? ""
        let deadline = began + patience
        let name = switch target {
        case .claude: "claude"
        case .codex: "codex"
        }
        guard let program = program(name, path: path) else {
            forgetPath()
            return .failed
        }
        guard let folder = folder(of: target) else { return .failed }
        var environment = environment.filter { name, _ in
            !name.hasPrefix("CLAUDE") && !name.hasPrefix("ANTHROPIC")
        }
        environment["PATH"] = path
        switch target {
        case let .claude(storage):
            environment.merge(networkSettings()) { _, theirs in theirs }
            environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"] = storage
            environment["CLAUDE_CONFIG_DIR"] = folder.path
            return talk(
                program, Self.claudeArguments, folder: folder, environment: environment,
                lines: ClaudeLimitsQuestion.lines, until: deadline, answer: ClaudeLimitsQuestion.answer(in:))
        case .codex:
            return talk(
                program, ["app-server"], folder: folder, environment: environment,
                lines: CodexLimitsQuestion.lines, until: deadline, answer: CodexLimitsQuestion.answer(in:))
        }
    }

    /// Where the window finds the program it starts sessions with
    /// (`AgentLocator`): the installer's link first, which the terminal's
    /// `PATH` need not have, then the `PATH`.
    private func program(_ name: String, path: String) -> String? {
        let link = home.appendingPathComponent(".local/bin/\(name)").path
        return ([link] + path.split(separator: ":").map { "\($0)/\(name)" }).first {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && !isFolder.boolValue
                && FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    private func networkSettings() -> [String: String] {
        guard let data = try? Data(contentsOf: settings), data.count <= Self.longestOutput,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let said = object["env"] as? [String: Any] else { return [:] }
        return Self.networkNames.reduce(into: [:]) { $0[$1] = said[$1] as? String }
    }

    /// The folder `target` is asked in, emptied of all but what makes the
    /// next poll no first start of Claude Code on a new machine.
    ///
    /// Each login has its own: Claude Code keeps its last answer in its
    /// settings, one for all logins, and after a poll of c3 c1 was answered
    /// with c3's numbers (measured 2026-12-22). The kept answer goes before
    /// each poll as well, or with no network it would come back as if new.
    private func folder(of target: LimitsTarget) -> URL? {
        let manager = FileManager.default
        let name = switch target {
        case let .claude(storage):
            "claude-" + SHA256.hash(data: Data(storage.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        case .codex: "codex"
        }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        do {
            try manager.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for item in try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where item.lastPathComponent != Self.claudeFile {
                try manager.removeItem(at: item)
            }
            try forgetAnswer(in: folder.appendingPathComponent(Self.claudeFile))
            try manager.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
        } catch {
            return nil
        }
        return folder
    }

    private static let claudeFile = ".claude.json"
    private static let keptAnswer = "cachedUsageUtilization"

    private func forgetAnswer(in file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        guard var object = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file))) as? [String: Any] else {
            try FileManager.default.removeItem(at: file)
            return
        }
        guard object.removeValue(forKey: Self.keptAnswer) != nil else { return }
        try JSONSerialization.data(withJSONObject: object).write(to: file, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    func dropUnusedFolders() {
        // In the questions' own line: one may be using its folder.
        queue.async { self.dropOldFolders() }
    }

    private func dropOldFolders() {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            guard let used = try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  Date().timeIntervalSince(used) > Self.keptFor else { continue }
            try? manager.removeItem(at: folder)
        }
    }

    /// Starts `program`, writes `lines` and reads until `answer` finds one in
    /// a line. The input stays open till then: codex leaves without a word
    /// once it closes. It is closed after, and by the end of the helper too,
    /// so that the program ends by itself; one that does not is killed with
    /// its group.
    private func talk(
        _ program: String, _ arguments: [String], folder: URL, environment: [String: String],
        lines: [String], until deadline: TimeInterval, answer: (Data) -> LimitsAnswer?
    ) -> LimitsAnswer {
        var input: [Int32] = [-1, -1]
        var output: [Int32] = [-1, -1]
        guard pipe(&input) == 0 else { return .failed }
        guard pipe(&output) == 0 else {
            close(input[0])
            close(input[1])
            return .failed
        }
        for descriptor in input + output { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        #if canImport(Darwin)
        // Linux has no such option for a pipe: the helper ignores SIGPIPE.
        _ = fcntl(input[1], F_SETNOSIGPIPE, 1)
        #endif
        let silent = open("/dev/null", O_WRONLY | O_CLOEXEC)
        let (stdin, stdout) = (input[0], output[1])
        let pid: pid_t? = own.withLock { own in
            let pid = SpawnedProcess.spawn(
                program, arguments, folder: folder.path, environment: environment,
                inputDescriptor: stdin, output: stdout, errors: silent >= 0 ? silent : stdout)
            if let pid { own.updateValue(nil, forKey: pid) }
            return pid
        }
        close(input[0])
        close(output[1])
        if silent >= 0 { close(silent) }
        defer { close(output[0]) }
        guard let pid else {
            close(input[1])
            return .failed
        }
        let asked = Data((lines.joined(separator: "\n") + "\n").utf8)
        // Far less than a pipe holds: it is written whole and at once.
        let written = asked.withUnsafeBytes { write(input[1], $0.baseAddress, $0.count) } == asked.count
        let heard = written ? Self.hear(output[0], until: deadline, answer: answer) : nil
        close(input[1])
        Self.end(pid, answered: heard != nil)
        own.withLock { own in _ = own.updateValue(Date(), forKey: pid) }
        return heard ?? .failed
    }

    private static func hear(
        _ descriptor: Int32, until deadline: TimeInterval, answer: (Data) -> LimitsAnswer?
    ) -> LimitsAnswer? {
        var pending = Data()
        var total = 0
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        var polled = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        while total <= longestOutput {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return nil }
            let ready = poll(&polled, 1, Int32(min(left, 1) * 1000) + 1)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { return nil }
            let got = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { return nil }
            total += got
            pending.append(contentsOf: buffer[0..<got])
            while let end = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<end]
                if let answer = answer(Data(line)) { return answer }
                pending = Data(pending[pending.index(after: end)...])
            }
        }
        return nil
    }

    /// How long a program that answered may take to leave by itself.
    private static let leaving: TimeInterval = 3

    private static func end(_ pid: pid_t, answered: Bool) {
        if answered {
            let deadline = ProcessInfo.processInfo.systemUptime + leaving
            while ProcessInfo.processInfo.systemUptime < deadline {
                if SpawnedProcess.ended(pid) != nil {
                    // What it may have left running in its group.
                    killpg(pid, SIGKILL)
                    return
                }
                usleep(20_000)
            }
        }
        killpg(pid, SIGKILL)
        _ = SpawnedProcess.wait(pid)
    }
}
