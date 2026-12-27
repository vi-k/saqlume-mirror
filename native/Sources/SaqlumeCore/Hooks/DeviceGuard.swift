#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
#if os(Linux)
import CSaqlumeLinux
#endif
import Dispatch
import Foundation

/// The helper asked, synchronously, whether a command may touch a phone.
///
/// `request` is the payload of `check_device_command`. The answer is the
/// route's payload, or `nil` for no helper, no answer in time, a refusal or
/// anything that does not read: each of them lets the command go.
protocol DeviceGuardLine: Sendable {
    func verdict(_ request: [String: JSONValue]) -> JSONValue?
}

/// The guard of the hook bridge: before a Bash command runs, the touches of
/// phones it makes are read here, the helper is asked whether this session
/// may make them, and its denial is printed in the form the agent's CLI
/// reads. A notice the helper left for the session (`LeaseNoticeBox`) rides
/// along as `additionalContext`, on any Bash call, denied or not, and on the
/// session's own calls of the tracker's tools ([trackerTools], task 509): a
/// lead that hands its work to subagents calls nothing else, and heard the
/// owner late.
///
/// Only the outcome of the parse leaves the process: what each touch does,
/// the phone it names, whether it only installs or removes an application,
/// and that application's id, read here from the build an install names.
/// The command line, its paths and its arguments go nowhere — not to the
/// helper, not to a log, not to stderr. Nothing here fails the hook: every
/// doubt is silence, and silence lets the command go.
struct DeviceGuard: Sendable {
    /// How long the agent's command waits for the whole guard, from the start
    /// of its path in the bridge: the parse, the builds read and the helper's
    /// own second (`UnixSocketDeviceGuardLine.patience`) together.
    static let overallPatience: Duration = .milliseconds(1500)

    private let line: any DeviceGuardLine
    private let environment: [String: String]
    private let readIdentifier: @Sendable (URL) -> String?
    private let notices: LeaseNoticeBox?
    private let grantNotices: LeaseNoticeBox?
    private let placeNotices: LeaseNoticeBox?
    private let settingNotices: LeaseNoticeBox?
    private let summaryNotices: LeaseNoticeBox?
    private let trackerNotices: LeaseNoticeBox?
    private let commentNotices: LeaseNoticeBox?
    /// The question of heavy runs, asked before the phones'.
    private let heavyRuns: HeavyRunGuard?
    /// The helper's own files, kept from sessions; asked before all else.
    private let settingsFiles: SettingsFileGuard?
    /// Whose notices this bridge takes (`NoticeReader`), read once a call.
    private let reader: @Sendable (AgentVendor) -> NoticeReader

    /// `environment` gives the parser `HOME` and `ANDROID_SERIAL`, the only
    /// names it reads. `readIdentifier` reads the application id of the build
    /// an install names; the cases make it slow. `notices` is the box the
    /// helper leaves words for sessions in; nil reads none. `grantNotices` is
    /// the box of the notes that a phone waited for is the session's, taken
    /// only by the session's own calls: it is the session that waits, and a
    /// subagent would not tell it (task 468); `placeNotices` that of the notes
    /// about a place it holds for nothing, the same way (task 552). `summaryNotices`
    /// is the box of the reminders of a session's line, taken only by the
    /// session's own calls: a subagent has no line of its own. `trackerNotices`
    /// is the box of what the owner did in the tracker, taken the same way,
    /// and `commentNotices` that of their comments on the session's changes.
    init(
        line: any DeviceGuardLine,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        readIdentifier: @escaping @Sendable (URL) -> String? = DeviceGuard.identifier(of:),
        notices: LeaseNoticeBox? = nil,
        grantNotices: LeaseNoticeBox? = nil,
        placeNotices: LeaseNoticeBox? = nil,
        settingNotices: LeaseNoticeBox? = nil,
        summaryNotices: LeaseNoticeBox? = nil,
        trackerNotices: LeaseNoticeBox? = nil,
        commentNotices: LeaseNoticeBox? = nil,
        heavyRuns: HeavyRunGuard? = nil,
        settingsFiles: SettingsFileGuard? = nil,
        reader: @escaping @Sendable (AgentVendor) -> NoticeReader = NoticeReader.own(vendor:)
    ) {
        self.reader = reader
        self.line = line
        self.environment = environment
        self.readIdentifier = readIdentifier
        self.notices = notices
        self.grantNotices = grantNotices
        self.placeNotices = placeNotices
        self.settingNotices = settingNotices
        self.summaryNotices = summaryNotices
        self.trackerNotices = trackerNotices
        self.commentNotices = commentNotices
        self.heavyRuns = heavyRuns
        self.settingsFiles = settingsFiles
    }

    /// `answer(vendor:input:)` with the verdict on a thread of its own,
    /// waited for until `deadline` and no longer. Not all of it is bounded by
    /// itself — a long line to parse is not; the build is read by a child
    /// that ends at the deadline (`identifier(of:readBy:by:)`) — so past the
    /// deadline there is no denial, the command goes, and the worker is left
    /// behind for the bridge's exit to end. The notice is taken first,
    /// here, and printed whatever the verdict did: one taken and not printed
    /// would be lost.
    func answer(vendor: AgentVendor, input: Data, by deadline: DispatchTime) -> Data? {
        guard let call = Self.guardedCall(vendor: vendor, input: input) else { return nil }
        let reader = reader(vendor)
        let notice = takeNotice(vendor: vendor, call: call, reader: reader)
        guard call.isJudged else { return Self.output(reason: nil, context: notice) }
        let reason = Box<String>()
        let done = DispatchSemaphore(value: 0)
        let guardian = self
        DispatchQueue.global(qos: .userInitiated).async {
            reason.set(guardian.deniedReason(vendor: vendor, call: call, process: reader.session))
            done.signal()
        }
        let denied = done.wait(timeout: deadline) == .success ? reason.value : nil
        return Self.output(reason: denied, context: notice)
    }

    /// The deadline `overallPatience` after `start`.
    static func deadline(from start: DispatchTime) -> DispatchTime {
        start + .nanoseconds(nanoseconds(overallPatience))
    }

    /// What to print for the vendor, or `nil` to print nothing and let the
    /// command go.
    func answer(vendor: AgentVendor, input: Data) -> Data? {
        guard let call = Self.guardedCall(vendor: vendor, input: input) else { return nil }
        let reader = reader(vendor)
        let notice = takeNotice(vendor: vendor, call: call, reader: reader)
        guard call.isJudged else { return Self.output(reason: nil, context: notice) }
        return Self.output(
            reason: deniedReason(vendor: vendor, call: call, process: reader.session), context: notice)
    }

    /// The tool whose commands the guard judges.
    static let shellTool = "Bash"

    /// The tools that edit files, whose calls are judged by the file alone
    /// (`SettingsFileGuard`): no notice rides along with them, a session has
    /// its commands for that.
    static func editingTools(of vendor: AgentVendor) -> [String] {
        switch vendor {
        case .claude: ["Edit", "MultiEdit", "Write", "NotebookEdit"]
        case .codex: ["apply_patch"]
        case .agy: []
        }
    }

    /// The tools of Saqlume's own server a session's notices ride along with,
    /// as both CLIs name them: `mcp__`, the server's name, `__`, the tool's.
    /// The guard judges nothing about them, and a subagent's call of one takes
    /// nothing at all: the words are for whoever works the tracker, the
    /// session itself. They come from the hook and not in the tool's answer,
    /// for the server is not told which of the two calls, and an answer cut
    /// short would take the notice with it (task 509).
    static let trackerTools = ["describe_tracker", "take_task", "set_task", "post_task"].map { "mcp__saqlume__\($0)" }

    /// The call the guard answers: a `Bash` call of a session, from Claude
    /// Code or Codex, the session's own call of one of [trackerTools], or a
    /// call of one of ``editingTools(of:)``.
    ///
    /// Claude Code hands PreToolUse four fields read here: the shell tool is
    /// `Bash`, its command line is the string `tool_input.command`, and the
    /// session is `session_id`. Codex is read the same way, but for Codex the
    /// tool's name and the command's shape come only from Saqlume's synthetic
    /// fixture and have not been checked on a live Codex. Anything else —
    /// another tool, no session — goes unasked. agy runs every hook inside
    /// its own loop, and gets no guard.
    private static func guardedCall(vendor: AgentVendor, input: Data) -> ToolCall? {
        guard vendor != .agy,
              var call = try? JSONDecoder().decode(ToolCall.self, from: input),
              let tool = call.toolName,
              let sessionID = call.sessionID, !sessionID.isEmpty
        else { return nil }
        if editingTools(of: vendor).contains(tool) {
            call.edited = editedPaths(tool: tool, input: input)
            return call
        }
        return tool == shellTool || (call.agentID == nil && trackerTools.contains(tool)) ? call : nil
    }

    /// The files an editing tool's call names.
    private static func editedPaths(tool: String, input: Data) -> [String] {
        guard let root = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              let said = root["tool_input"] as? [String: Any] else { return [] }
        if tool == "apply_patch" { return PermissionAsk.patchedPaths(said) }
        return [said[tool == "NotebookEdit" ? "notebook_path" : "file_path"] as? String].compactMap { $0 }
    }

    private func takeNotice(vendor: AgentVendor, call: ToolCall, reader: NoticeReader) -> String? {
        guard let sessionID = call.sessionID, call.edited == nil else { return nil }
        guard notices != nil || grantNotices != nil || summaryNotices != nil || trackerNotices != nil
            || commentNotices != nil || placeNotices != nil || settingNotices != nil
        else { return nil }
        let grant =
            call.agentID == nil ? grantNotices?.take(vendor: vendor, sessionID: sessionID, reader: reader) : nil
        let place =
            call.agentID == nil ? placeNotices?.take(vendor: vendor, sessionID: sessionID, reader: reader) : nil
        let setting =
            call.agentID == nil ? settingNotices?.take(vendor: vendor, sessionID: sessionID, reader: reader) : nil
        let lease = notices?.take(vendor: vendor, sessionID: sessionID, reader: reader)
        let summary =
            call.agentID == nil ? summaryNotices?.take(vendor: vendor, sessionID: sessionID, reader: reader) : nil
        let tracker =
            call.agentID == nil ? trackerNotices?.take(vendor: vendor, sessionID: sessionID, reader: reader) : nil
        let comments =
            call.agentID == nil
            ? commentNotices?.take(vendor: vendor, sessionID: sessionID, reader: reader, underItsID: true) : nil
        let all = [grant, place, setting, lease, summary, tracker, comments].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: "\n\n")
    }

    /// The reason to deny the call, whole as the agent reads it, or `nil` to
    /// let it go. A command that is not a string goes unasked.
    ///
    /// The helper's own files come first: a command that is refused for them
    /// asks for no place and no phone.
    ///
    /// The queue of heavy runs is next and its refusal ends the matter:
    /// the helper writes an install it let through in the journal of the
    /// phones, and the command of this one would not have run.
    /// [process] is the bridge's session's (`NoticeReader.session`).
    private func deniedReason(vendor: AgentVendor, call: ToolCall, process: ProcessIdentity?) -> String? {
        if let edited = call.edited { return settingsFiles?.refusal(editing: edited, cwd: call.cwd) }
        guard let sessionID = call.sessionID, let command = call.toolInput?.command else { return nil }
        if let refusal = settingsFiles?.refusal(command: command, cwd: call.cwd) { return refusal }
        if let refusal = heavyRuns?.refusal(
            vendor: vendor, sessionID: sessionID, process: process, command: command, cwd: call.cwd) {
            return refusal
        }
        return deniedReason(vendor: vendor, sessionID: sessionID, process: process, command: command, cwd: call.cwd)
            .map { "saqlume: \($0)" }
    }

    /// The helper's reason to deny the command, or `nil` to let it go.
    private func deniedReason(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil, command: String, cwd: String?
    ) -> String? {
        let directory = cwd.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
        let touches = DeviceCommandParser.touches(in: command, cwd: directory, environment: environment)
        guard !touches.isEmpty else { return nil }
        var sent: [DeviceCommandTouch] = []
        for touch in touches {
            let mapped = wireTouch(touch)
            if !sent.contains(mapped) { sent.append(mapped) }
        }
        let request = Self.request(vendor: vendor, sessionID: sessionID, process: process, touches: sent)
        // A question the helper would refuse is not asked: its refusal lets
        // the command go all the same.
        guard (try? HelperRouteRequest.decode(kind: .checkDeviceCommand, payload: request)) != nil,
              case let .object(answer)? = line.verdict(request),
              case .string("deny")? = answer["verdict"],
              case let .string(reason)? = answer["reason"], !reason.isEmpty
        else { return nil }
        return reason
    }

    /// A touch as it leaves the bridge: the artifact read for its
    /// application id and dropped.
    func wireTouch(_ touch: DeviceTouch) -> DeviceCommandTouch {
        var app = touch.app
        if app == nil, let artifact = touch.artifact {
            app = readIdentifier(artifact)
        }
        return DeviceCommandTouch(what: touch.what, device: touch.device, packageOnly: touch.packageOnly, app: app)
    }

    /// The application id of a build, read only when what it names, past
    /// its symbolic links, `isPlainArtifact`: a build the agent names by a
    /// link (`build/latest.apk`) is the build the link points to. A link may
    /// point anywhere, a mount that stopped answering among it, so the bridge
    /// has this read by a child (`identifier(of:readBy:by:)`).
    static func identifier(of artifact: URL) -> String? {
        let target = artifact.resolvingSymlinksInPath()
        return isPlainArtifact(target) ? AppIdentifierReader.identifier(of: target) : nil
    }

    /// Whether `artifact` may be read while the agent waits: an `.apk` or
    /// `.ipa` that is itself a regular file, or an `.app` that is itself a
    /// directory with a regular `Info.plist`. What stands at the path is
    /// taken as it is, a symbolic link as a link (``identifier(of:)``
    /// follows them first), and a dataless file — a cloud placeholder whose
    /// bytes would be fetched first — is not read. Anything else is an id
    /// unknown, which the helper weighs strictly.
    static func isPlainArtifact(_ artifact: URL) -> Bool {
        guard let kind = plainKind(artifact.path) else { return false }
        switch artifact.pathExtension {
        case "apk", "ipa":
            return kind == S_IFREG
        case "app":
            return kind == S_IFDIR
                && plainKind(artifact.appendingPathComponent("Info.plist", isDirectory: false).path) == S_IFREG
        default:
            return false
        }
    }

    /// The type bits of what stands at `path` itself, or `nil` when nothing
    /// does or it is dataless.
    private static func plainKind(_ path: String) -> mode_t? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
        return info.st_mode & S_IFMT
    }

    /// The argument that has the bridge read one build's application id and
    /// print it, and do nothing else: the child ``identifier(of:readBy:by:)``
    /// starts.
    static let appIdentifierArgument = "--app-identifier"

    /// The application id of a build, read by a process of its own: `bridge`
    /// run with ``appIdentifierArgument`` and the build's path.
    ///
    /// A build on a mount that stopped answering holds the thread reading it
    /// in the kernel, where no deadline reaches, and a thread of the bridge
    /// held there holds the bridge's exit, and the agent's command behind it.
    /// A child holds only itself. It is given no descriptor of the bridge's:
    /// its stdin is /dev/null, its stdout this reader's pipe and its stderr
    /// /dev/null, so one left behind holds none of the agent's pipes open.
    /// At `deadline` it is killed and not waited for, and the bridge exits
    /// whether the kernel lets it go or not. No id by `deadline` is an id
    /// unknown.
    static func identifier(of artifact: URL, readBy bridge: URL, by deadline: DispatchTime) -> String? {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return nil }
        defer { close(ends[0]) }
        let child = spawn(bridge, [appIdentifierArgument, artifact.path], stdout: ends[1])
        close(ends[1])
        guard let child else { return nil }
        let (output, ended) = readToEnd(ends[0], by: deadline, limit: 1024)
        if !ended { kill(child, SIGKILL) }
        var status: Int32 = 0
        _ = waitpid(child, &status, WNOHANG)
        guard ended, let text = String(data: output, encoding: .utf8) else { return nil }
        let id = text.trimmingCharacters(in: .newlines)
        return AppIdentifierReader.isAppIdentifier(id) ? id : nil
    }

    /// `executable` started with `arguments`, stdin from /dev/null, stdout
    /// to `stdout`, stderr to /dev/null and no other descriptor; nil when it
    /// could not be.
    private static func spawn(_ executable: URL, _ arguments: [String], stdout: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, stdout, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0
        else { return nil }
        #if os(Linux)
        // Linux has no POSIX_SPAWN_CLOEXEC_DEFAULT: close the rest here.
        guard posix_spawn_file_actions_addclosefrom_np(&actions, 3) == 0 else { return nil }
        #endif
        let argv = ([executable.path] + arguments).map { strdup($0) }
        defer { argv.forEach { free($0) } }
        var child: pid_t = 0
        #if os(Linux)
        let variables = saqlume_environ()
        #else
        let variables = environ
        #endif
        guard posix_spawn(&child, executable.path, &actions, &attributes, argv + [nil], variables) == 0
        else { return nil }
        return child
    }

    /// What `descriptor` gives until its end or `deadline`, and whether its
    /// end came: no more than `limit` bytes are read, and more is no end.
    private static func readToEnd(_ descriptor: Int32, by deadline: DispatchTime, limit: Int) -> (Data, Bool) {
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 512)
        while output.count <= limit {
            guard BoundedHookInputReader.waitReadable(descriptor, by: deadline) else { return (output, false) }
            let count = read(descriptor, &buffer, buffer.count)
            if count == 0 { return (output, true) }
            if count < 0 {
                if errno == EINTR { continue }
                return (output, false)
            }
            output.append(contentsOf: buffer.prefix(count))
        }
        return (output, false)
    }

    /// [process], the session's, rides along when known: the same id in
    /// another process is a conversation `/resume`d there, and its phone is
    /// not this session's (task 179).
    static func request(
        vendor: AgentVendor, sessionID: String, process: ProcessIdentity? = nil, touches: [DeviceCommandTouch]
    ) -> [String: JSONValue] {
        var request: [String: JSONValue] = [
            "vendor": .string(vendor.rawValue),
            "session_id": .string(sessionID),
            "touches": .array(touches.map { touch in
                .object([
                    "what": .string(touch.what),
                    "device": touch.device.map(JSONValue.string) ?? .null,
                    "package_only": .bool(touch.packageOnly),
                    "app": touch.app.map(JSONValue.string) ?? .null,
                ])
            }),
        ]
        if let process { request["process"] = wire(process) }
        return request
    }

    /// The session's process as a question names it.
    static func wire(_ process: ProcessIdentity) -> JSONValue {
        .object(["pid": .number(Double(process.pid)), "start_time": .number(Double(process.startTime))])
    }

    /// Claude Code's PreToolUse denial, the reason shown to the model: these
    /// bytes in this order, the reason a JSON string, and a newline.
    static func claudeDenial(reason: String) -> Data {
        output(reason: "saqlume: \(reason)", context: nil) ?? Data()
    }

    /// The PreToolUse answer, the same bytes for Claude Code and Codex: a
    /// denial when there is a reason, the notice as `additionalContext` when
    /// there is one, and nothing when there is neither.
    ///
    /// Both take `additionalContext` beside a decision or without one:
    /// Claude Code 2.1.319, and Codex 0.166, whose schema
    /// (`PreToolUseHookSpecificOutputWire`) lists it with `permissionDecision`
    /// optional. Read from the binaries on 2026-11-06.
    static func output(reason: String?, context: String?) -> Data? {
        guard reason != nil || context != nil else { return nil }
        var text = #"{"hookSpecificOutput":{"hookEventName":"PreToolUse""#
        if let reason {
            text += #","permissionDecision":"deny","permissionDecisionReason":"#
            text += jsonString(reason)
        }
        if let context {
            text += #","additionalContext":"#
            text += jsonString(context)
        }
        text += "}}\n"
        return Data(text.utf8)
    }

    /// Codex's PreToolUse denial, which is Claude's object byte for byte.
    ///
    /// Codex 0.166 ships its schema for the hook's output
    /// (`pre-tool-use.command.output`): `hookSpecificOutput` with
    /// `hookEventName` `PreToolUse`, `permissionDecision`,
    /// `permissionDecisionReason`, `additionalContext` and `updatedInput`,
    /// nothing else allowed beside them. Of the three decisions it takes only
    /// `deny` — `allow` and `ask` are refused as unsupported — and a `deny`
    /// only with a reason that is not empty, which it then shows the model as
    /// «Command blocked by PreToolUse hook: …».
    static func codexDenial(reason: String) -> Data {
        claudeDenial(reason: reason)
    }

    /// `text` as a JSON string (RFC 8259): the quote, the backslash and the
    /// controls below U+0020 escaped, everything else as it is.
    static func jsonString(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case _ where scalar.value < 0x20:
                out += "\\u" + String(format: "%04x", scalar.value)
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

private func nanoseconds(_ duration: Duration) -> Int {
    let (seconds, attoseconds) = duration.components
    return Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000)
}

/// The four fields of Claude Code's and Codex's PreToolUse input the guard
/// reads; the rest of the input is not decoded.
private struct ToolCall: Decodable {
    struct ToolInput: Decodable {
        let command: String?

        enum CodingKeys: String, CodingKey { case command }

        /// A command that is no string is none, and the call is still read.
        init(from decoder: any Decoder) throws {
            command = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .command)
        }
    }

    let sessionID: String?
    let agentID: String?
    let cwd: String?
    let toolName: String?
    let toolInput: ToolInput?
    /// The files an editing tool's call names; nil for any other call.
    var edited: [String]?

    /// Whether the call may be denied.
    var isJudged: Bool { edited != nil || toolName == DeviceGuard.shellTool }

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case agentID = "agent_id"
        case cwd
        case toolName = "tool_name"
        case toolInput = "tool_input"
    }
}

/// The guard's line to the helper's socket: `UnixSocketHelperLine`'s framing,
/// on a thread of its own, behind one deadline for connecting, writing and
/// reading together. Past the deadline the answer is not waited for; the
/// worker is left to its own socket timeouts, and the bridge exits under it.
struct UnixSocketDeviceGuardLine: DeviceGuardLine {
    /// How long the agent's command waits for the helper, all told.
    static let patience: Duration = .seconds(1)

    private let line: UnixSocketHelperLine
    private let route: String
    private let patience: Duration

    init(socketURL: URL, route: String = "check_device_command", patience: Duration = Self.patience) {
        self.route = route
        line = UnixSocketHelperLine(socketURL: socketURL, client: "saqlume-hook")
        self.patience = patience
    }

    func verdict(_ request: [String: JSONValue]) -> JSONValue? {
        let deadline = DispatchTime.now() + .nanoseconds(nanoseconds(patience))
        let answer = Box<JSONValue>()
        let done = DispatchSemaphore(value: 0)
        let line = line
        let route = route
        let patience = patience
        DispatchQueue.global(qos: .userInitiated).async {
            answer.set(Self.ask(line, route, request, patience: patience))
            done.signal()
        }
        guard done.wait(timeout: deadline) == .success else { return nil }
        return answer.value
    }

    /// The helper's answer to [request]. A helper from before task 179
    /// refuses a question with the session's `process`, a key it does not
    /// know: asked again without it, within the same deadline, it still
    /// guards the phone by the session's id (the fifth review of task 179).
    private static func ask(
        _ line: UnixSocketHelperLine, _ route: String, _ request: [String: JSONValue], patience: Duration
    ) -> JSONValue? {
        do {
            return try line.askBlocking(route, request, patience: patience)
        } catch is HelperRefusal where request["process"] != nil {
            var bare = request
            bare["process"] = nil
            return try? line.askBlocking(route, bare, patience: patience)
        } catch {
            return nil
        }
    }
}

/// A worker's answer, handed across threads under a lock.
private final class Box<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value?

    var value: Value? { lock.withLock { stored } }

    func set(_ value: Value?) {
        lock.withLock { stored = value }
    }
}
