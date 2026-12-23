#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Dispatch
import Foundation

/// The bridge as Claude Code's status line:
/// `saqlume-hook --status-line [--then '<the user's line>'] --vendor claude`.
///
/// A user has one `statusLine`, and it is the only place Claude Code gives
/// the limits of a subscription out: `rate_limits` in the line's input; and
/// the session's context with them, `context_window`. So saqlume stands
/// there in the user's place, passes the limits and the context on to the
/// helper, and becomes the user's own line, which prints what it printed
/// before — the same bytes on its stdin, an input its writer leaves open
/// past the guard's deadline among them, the same environment, and its own
/// output, exit code and signals, as if the bridge had not been there.
public struct StatusLineBridge {
    /// The most of an input the user's line is handed. A status line's input
    /// is a few kilobytes; past this the rest is drained, so that Claude Code
    /// is not left writing into a pipe nobody reads.
    static let maximumChildInputByteCount = 16 * 1_048_576

    /// What a pipe takes before its writer has to wait: an input up to this
    /// reaches the user's line through a pipe, written whole before the
    /// hand-over.
    static let pipeCapacity = 16 * 1024

    private let vendor: AgentVendor
    private let previousLine: String?

    /// The status line's command line, or `nil` for any other, with nothing
    /// read.
    public init?(arguments: [String]) {
        guard let invocation = HookBridgeRunner.invocation(arguments: arguments),
              case let .statusLine(then) = invocation.mode else { return nil }
        vendor = invocation.vendor
        previousLine = then
    }

    /// Reads the input whole, passes its limits on to the helper at
    /// `socketURL`, and becomes the user's line. The line runs whatever the
    /// input did, on the stdin it would have had without the bridge
    /// (`childInput(for:)`); the limits go to the helper only from an input
    /// that ended. Returns, having printed nothing, only when there is no
    /// line of the user's or `exec` failed; the caller then exits 0.
    public func run(socketURL: URL?) {
        // Within the guard's deadline, as the guard reads its input: Claude
        // Code writes the input and closes it at once, and a writer that
        // never ends it is not waited for past that.
        let input = BoundedHookInputReader.readPrefix(
            descriptor: STDIN_FILENO,
            maximumByteCount: Self.maximumChildInputByteCount,
            by: HookBridgeRunner.guardDeadline(from: .now())
        )
        // The limits are Claude Code's alone: a line under another vendor
        // still hands over, and tells the helper nothing.
        if vendor == .claude, let socketURL, case let .ended(bytes) = input,
           let report = Self.report(
               from: bytes, receivedAt: Date(),
               login: Self.login(environment: ProcessInfo.processInfo.environment)) {
            Self.send(report, through: UnixSocketHookTransport(socketURL: socketURL))
        }
        guard let previousLine else { return }
        Self.handOver(to: previousLine, input: Self.childInput(for: input))
    }

    /// The stdin the user's line gets for what the bridge read of its own:
    /// as near as it can be to the stream the line would have had without
    /// the bridge.
    ///
    /// - An input that ended: its bytes and their end (`stdinForChild`).
    /// - The deadline with nothing read: `nil`, the bridge's own stdin left
    ///   as it is, for the line to read the writer itself.
    /// - The deadline with bytes read and the input still open: those bytes,
    ///   and the rest of the input behind them as it comes (`relay`).
    /// - A read that failed, or a stdin none of these could build:
    ///   `/dev/null`, so that the line runs and does not wait for what would
    ///   never come. `nil` when not even that opens: the line then runs on
    ///   the bridge's stdin as it stands.
    ///
    /// `build` stands for `stdinForChild` in a case that has it fail.
    static func childInput(
        for prefix: BoundedHookInputReader.Prefix,
        stdinForChild build: (Data) throws -> Int32 = stdinForChild
    ) -> Int32? {
        switch prefix {
        case let .ended(bytes):
            if let descriptor = try? build(bytes) { return descriptor }
        case let .open(bytes):
            if bytes.isEmpty { return nil }
            if let descriptor = try? relay(bytes, then: STDIN_FILENO, stdinForChild: build) {
                return descriptor
            }
        case .unreadable:
            break
        }
        let null = Libc.open("/dev/null", O_RDONLY)
        return null >= 0 ? null : nil
    }

    /// A pipe the user's line reads `prefix` from, then what is left of
    /// `rest` as it comes, and then the end of `rest` as its own end.
    ///
    /// `cat` does the copying — `/dev/fd/<prefix>` and then `-` — spawned
    /// rather than forked, as Swift has no `fork`, and holding nothing but
    /// the ends it copies between: not the bridge's stdout or stderr, which
    /// Claude Code reads to their end, nor the pipe's reading end. The spawn
    /// returns at once and the bridge does not wait for it; `cat` ends when
    /// `rest` ends, or at its first write once the line has gone, by
    /// `SIGPIPE` set back to its default for it. The line, its parent once
    /// the bridge has become it, need never wait for it either.
    static func relay(
        _ prefix: Data,
        then rest: Int32,
        stdinForChild build: (Data) throws -> Int32 = stdinForChild
    ) throws -> Int32 {
        let held = try build(prefix)
        defer { Libc.close(held) }
        var ends: [Int32] = [-1, -1]
        guard Libc.pipe(&ends) == 0 else { throw systemError() }
        defer { Libc.close(ends[1]) }
        // An end at 0, 1 or 2 — a bridge started with one of them closed —
        // would be overwritten by the spawn's own: not worth untangling.
        guard held > STDERR_FILENO, ends[1] > STDERR_FILENO else {
            Libc.close(ends[0])
            throw POSIXError(.EBADF)
        }
        do {
            try spawnCat(reading: held, then: rest, into: ends[1])
        } catch {
            Libc.close(ends[0])
            throw error
        }
        return ends[0]
    }

    /// Give `cat` the held descriptor and nothing else past stderr. macOS
    /// names it and closes the rest (`POSIX_SPAWN_CLOEXEC_DEFAULT`); Linux
    /// moves it to 3 and closes everything from 4.
    private static func handOver(_ held: Int32, _ actions: inout posix_spawn_file_actions_t?) -> [Int32] {
        #if os(macOS)
        [posix_spawn_file_actions_addinherit_np(&actions, held)]
        #else
        [
            posix_spawn_file_actions_adddup2(&actions, held, 3),
            posix_spawn_file_actions_addclosefrom_np(&actions, 4),
        ]
        #endif
    }

    /// The number `cat` finds the held descriptor under.
    private static func handedOver(_ held: Int32) -> Int32 {
        #if os(macOS)
        held
        #else
        3
        #endif
    }

    private static func spawnCat(reading held: Int32, then rest: Int32, into writer: Int32) throws {
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw systemError() }
        defer { posix_spawn_file_actions_destroy(&actions) }
        let configured = [
            rest == STDIN_FILENO
                ? posix_spawn_file_actions_addinherit_np(&actions, STDIN_FILENO)
                : posix_spawn_file_actions_adddup2(&actions, rest, STDIN_FILENO),
            posix_spawn_file_actions_adddup2(&actions, writer, STDOUT_FILENO),
            posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0),
        ] + Self.handOver(held, &actions)
        guard configured.allSatisfy({ $0 == 0 }) else { throw POSIXError(.EINVAL) }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw systemError() }
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        var mask = sigset_t()
        sigemptyset(&mask)
        let flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        guard posix_spawnattr_setflags(&attributes, Int16(flags)) == 0,
              posix_spawnattr_setsigdefault(&attributes, &defaults) == 0,
              posix_spawnattr_setsigmask(&attributes, &mask) == 0 else { throw POSIXError(.EINVAL) }

        let words = ["cat", "/dev/fd/\(Self.handedOver(held))", "-"]
        var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) }
        arguments.append(nil)
        defer { arguments.forEach { free($0) } }
        var environment: [UnsafeMutablePointer<CChar>?] = [nil]
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, "/bin/cat", &actions, &attributes, &arguments, &environment)
        guard spawned == 0 else { throw POSIXError(POSIXErrorCode(rawValue: spawned) ?? .EIO) }
    }

    /// The limits and the context in the status line's `input`: its session,
    /// the windows Claude Code gave and the three numbers of its context, and
    /// nothing else of it — the folder, the model, the cost and the session's
    /// name go nowhere. A context whose percentage is `null` — a session
    /// before its first answer, or after `/compact` until its next — or
    /// that has no tokens, as Claude Code's own `/context` reads it, is said
    /// as none (`contextCleared`), so that the number before it goes. `nil`
    /// without a session the helper would take, or with neither a window
    /// of limits, which a key login does not have, nor a context; and for an
    /// input past a hook's limit, which is not parsed at all. `login` is the
    /// login the report names, the bridge's own (`login(environment:)`).
    static func report(from input: Data, receivedAt: Date, login: ClaudeLogin? = nil) -> RateLimitReport? {
        guard input.count <= HookSanitizer.maximumInputByteCount,
              let object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              let sessionID = object["session_id"] as? String,
              HookSanitizer.isSafeToken(sessionID, maximumByteCount: 256) else { return nil }
        let limits = object["rate_limits"] as? [String: Any]
        let read = contextWindow(object["context_window"])
        let context = read.flatMap { $0.totalInputTokens > 0 ? $0 : nil }
        let cleared = (object["context_window"] as? [String: Any])?["used_percentage"] is NSNull
            || (read != nil && context == nil)
        var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
        for kind in RateLimitWindowKind.allCases {
            windows[kind] = window(limits?[kind.rawValue], receivedAt: receivedAt)
        }
        // Decided once read: an empty `rate_limits` says nothing either.
        guard !windows.isEmpty || context != nil || cleared else { return nil }
        return RateLimitReport(
            sessionID: sessionID, windows: windows, timestamp: receivedAt, context: context,
            contextCleared: context == nil && cleared, login: login)
    }

    /// The login of the process the bridge runs in, out of `environment`:
    /// the two variables that pick Claude Code's store and nothing else of
    /// it. The status line inherits the environment of the Claude Code
    /// process that runs it, and with it the login the numbers on its input
    /// are of — a background job's own too, which its spare is given at the
    /// handover (`RateLimitReport.login`). Nothing when a folder is not one
    /// the route takes (`ClaudeLogin.isSendable`): the row names the login
    /// then, as for a bridge that does not say it.
    static func login(environment: [String: String]) -> ClaudeLogin? {
        let login = ClaudeLogin(
            storage: environment["CLAUDE_SECURESTORAGE_CONFIG_DIR"],
            configDirectory: environment["CLAUDE_CONFIG_DIR"]
        )
        let folders = [login.storage, login.configDirectory].compactMap { $0 }
        return folders.allSatisfy(ClaudeLogin.isSendable) ? login : nil
    }

    /// The context as the helper reads it: the percentage clamped to 0…100,
    /// the tokens in the context and the window whole numbers, the window
    /// not empty. `null` before the session's first answer, and anything
    /// else of another shape, is no context.
    private static func contextWindow(_ value: Any?) -> ContextWindow? {
        guard let fields = value as? [String: Any],
              let used = number(fields["used_percentage"]),
              let tokens = tokenCount(fields["total_input_tokens"]),
              let size = tokenCount(fields["context_window_size"]), size > 0 else { return nil }
        return ContextWindow(
            usedPercentage: min(max(used, 0), 100), totalInputTokens: tokens, contextWindowSize: size)
    }

    /// A whole number of tokens, none or more, within reason.
    private static func tokenCount(_ value: Any?) -> Int? {
        guard let number = number(value), number.rounded() == number,
              number >= 0, number <= Double(ContextWindow.maximumTokens) else { return nil }
        return Int(number)
    }

    /// A window as the helper reads it: the percentage clamped to 0…100, and
    /// the reset a whole second of Unix time no earlier than a day before the
    /// input came and no later than eight days after. A week's window resets
    /// within seven days, and Claude Code drops a window whose reset has
    /// passed: a reset outside those is a number misread, and so is anything
    /// that is not two numbers.
    private static func window(_ value: Any?, receivedAt: Date) -> RateLimitWindow? {
        guard let fields = value as? [String: Any],
              let used = number(fields["used_percentage"]),
              let seconds = number(fields["resets_at"]),
              seconds.rounded() == seconds else { return nil }
        let day: TimeInterval = 86_400
        let resetsAt = Date(timeIntervalSince1970: seconds)
        guard resetsAt >= receivedAt.addingTimeInterval(-day),
              resetsAt <= receivedAt.addingTimeInterval(8 * day) else { return nil }
        return RateLimitWindow(usedPercentage: min(max(used, 0), 100), resetsAt: resetsAt)
    }

    /// A JSON number. `true` reads as 1 through `NSNumber`, and a flag is not
    /// a number.
    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    /// `report` framed as the helper reads the `rate_limits` route
    /// (`protocol/fixtures/requests/rate_limits.jsonl`), and a newline.
    static func frame(for report: RateLimitReport, requestID: String) throws -> Data {
        var payload: [String: JSONValue] = [
            "vendor": .string(AgentVendor.claude.rawValue),
            "session_id": .string(report.sessionID),
            "timestamp": .string(ProtocolCodec.wireMoment(report.timestamp)),
        ]
        for (kind, window) in report.windows {
            payload[kind.rawValue] = .object([
                "used_percentage": .number(window.usedPercentage),
                "resets_at": window.resetsAt.map { .number($0.timeIntervalSince1970) } ?? .null,
            ])
        }
        if let context = report.context {
            payload["context"] = .object([
                "used_percentage": .number(context.usedPercentage),
                "total_input_tokens": .number(Double(context.totalInputTokens)),
                "context_window_size": .number(Double(context.contextWindowSize)),
            ])
        } else if report.contextCleared {
            payload["context"] = .null
        }
        if let login = report.login {
            var fields: [String: JSONValue] = [:]
            if let storage = login.storage { fields["storage"] = .string(storage) }
            if let directory = login.configDirectory { fields["config_directory"] = .string(directory) }
            payload["login"] = .object(fields)
        }
        var frame = try ProtocolCodec.encodeRequest(RequestEnvelope(
            requestID: requestID, type: HelperRouteKind.rateLimits.rawValue, payload: payload
        ))
        frame.append(0x0A)
        return frame
    }

    /// Sends `report` through `transport`. A report that does not arrive is
    /// said where a lost hook event is (`failures`, `HookDeliveryLog`) and
    /// never raised: the user's line is waiting for this process.
    static func send(
        _ report: RateLimitReport,
        through transport: any HookBridgeTransport,
        requestID: String = UUID().uuidString,
        failures: (HookDeliveryFailure) -> Void = HookDeliveryLog.record
    ) {
        do {
            try transport.send(frame(for: report, requestID: requestID))
        } catch {
            failures(HookDeliveryFailure(
                vendor: AgentVendor.claude.rawValue,
                event: HelperRouteKind.rateLimits.rawValue,
                sessionID: report.sessionID,
                reason: "\(error)"
            ))
        }
    }

    /// A descriptor the user's line reads `bytes` from as its stdin, from
    /// their start and with the end after them. A pipe when they fit in what
    /// a pipe takes, written whole here; otherwise a temporary file, gone
    /// from its folder the moment it is open, so nothing is left behind
    /// whatever becomes of either process. A pipe that will not take the
    /// bytes at once gives way to the file: its only reader is a process yet
    /// to start — the line this process is about to become, or the `relay`
    /// it spawns — and a write that waited for it would wait for ever.
    static func stdinForChild(_ bytes: Data) throws -> Int32 {
        if bytes.count <= pipeCapacity, let descriptor = try? pipe(holding: bytes) {
            return descriptor
        }
        return try unnamedFile(holding: bytes)
    }

    private static func pipe(holding bytes: Data) throws -> Int32 {
        var ends: [Int32] = [-1, -1]
        guard Libc.pipe(&ends) == 0 else { throw systemError() }
        // Closed once written, so that the reader finds the end after them.
        defer { Libc.close(ends[1]) }
        guard fcntl(ends[1], F_SETFL, O_NONBLOCK) == 0, write(bytes, to: ends[1]) else {
            let error = systemError()
            Libc.close(ends[0])
            throw error
        }
        return ends[0]
    }

    private static func unnamedFile(holding bytes: Data) throws -> Int32 {
        var path = Array(
            (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("saqlume-status-line.XXXXXX")
                .utf8CString
        )
        let descriptor = path.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard descriptor >= 0 else { throw systemError() }
        guard path.withUnsafeBufferPointer({ unlink($0.baseAddress!) }) == 0,
              write(bytes, to: descriptor),
              lseek(descriptor, 0, SEEK_SET) == 0 else {
            let error = systemError()
            Libc.close(descriptor)
            throw error
        }
        return descriptor
    }

    /// All of `bytes` written to `descriptor`, or `false` — a pipe that would
    /// have made the writer wait among the failures.
    private static func write(_ bytes: Data, to descriptor: Int32) -> Bool {
        bytes.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Libc.write(
                    descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset
                )
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
    }

    private static func systemError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    /// Becomes the user's line: `/bin/sh -c <line>`, as Claude Code itself
    /// runs a status line (`spawn` with `shell: true`), with `input` as its
    /// stdin, or with the bridge's own when there is none. A descriptor that
    /// will not take stdin's place leaves the line the bridge's own too: the
    /// line runs all the same. Without `SAQLUME_HOOK_OWNER`, the mark
    /// saqlume's command (`HookConfigurationEditor`) starts the bridge under,
    /// and with `SIGPIPE` back at its default: the bridge ignores it for
    /// itself, an ignored signal outlives `exec`, and a pipeline of the
    /// user's would then fail its writes, out loud on stderr, rather than
    /// end. Returns only when `exec` failed.
    private static func handOver(to line: String, input descriptor: Int32?) {
        if let descriptor, descriptor != STDIN_FILENO {
            while Libc.dup2(descriptor, STDIN_FILENO) < 0, errno == EINTR {}
            Libc.close(descriptor)
        }
        unsetenv("SAQLUME_HOOK_OWNER")
        signal(SIGPIPE, SIG_DFL)
        let words: [String] = ["sh", "-c", line]
        var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) }
        arguments.append(nil)
        execv("/bin/sh", &arguments)
    }
}
