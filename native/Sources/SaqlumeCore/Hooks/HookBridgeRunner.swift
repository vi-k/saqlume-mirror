#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Dispatch
import Foundation
#if canImport(os)
import os
#endif

public protocol HookBridgeTransport {
    func send(_ frame: Data) throws
}

/// An event of an agent's that never reached the helper.
///
/// The hook has a tenth of a second to connect and another to write, it runs
/// detached from the turn it reports, and there is nobody to hand an error back
/// to: the agent does not care and the helper never learnt of the event. So the
/// only place a loss can be said is out loud, and until it was, a lost event
/// left no trace anywhere at all — not a count, not a line, nothing.
public struct HookDeliveryFailure: Equatable, Sendable {
    public let vendor: String
    public let event: String
    public let sessionID: String
    public let reason: String

    public init(vendor: String, event: String, sessionID: String, reason: String) {
        self.vendor = vendor
        self.event = event
        self.sessionID = sessionID
        self.reason = reason
    }
}

/// Where a loss is said out loud when nobody has asked for anything else.
///
/// The unified log rather than a file of its own: the hook is a process that
/// lives for twenty milliseconds and may be one of several running at once, so
/// a file would need a lock it has no time for. `error` rather than `info`
/// because only the former is kept on disk, and a loss that is not kept is a
/// loss that cannot be read an hour later — which is exactly when it is asked
/// about. Nothing of the owner's writing goes in: the session identifier is a
/// random one the agent made up, and the event name is one of a closed list.
public enum HookDeliveryLog {
    private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "hook")

    public static func record(_ failure: HookDeliveryFailure) {
        log.error(
            """
            hook event not delivered: \(failure.event, privacy: .public) \
            vendor=\(failure.vendor, privacy: .public) \
            session=\(failure.sessionID, privacy: .public) \
            reason=\(failure.reason, privacy: .public)
            """
        )
    }
}

public struct HookBridgeRunner {
    private let receivedAt: () -> Date
    private let requestID: () -> String
    private let report: (HookDeliveryFailure) -> Void
    /// The process of the session above the bridge, for the owner's words
    /// (`HookEvent.process`).
    private let sessionProcess: (AgentVendor) -> ProcessIdentity?
    /// Whose notices the bridge takes.
    private let noticeReader: @Sendable (AgentVendor) -> NoticeReader

    public init() {
        receivedAt = Date.init
        requestID = { UUID().uuidString }
        report = HookDeliveryLog.record
        sessionProcess = { NoticeReader.own(vendor: $0).session }
        noticeReader = NoticeReader.own(vendor:)
    }

    init(
        receivedAt: @escaping () -> Date,
        requestID: @escaping () -> String,
        report: @escaping (HookDeliveryFailure) -> Void = HookDeliveryLog.record,
        sessionProcess: @escaping (AgentVendor) -> ProcessIdentity? = { _ in nil },
        noticeReader: @escaping @Sendable (AgentVendor) -> NoticeReader = NoticeReader.own(vendor:)
    ) {
        self.receivedAt = receivedAt
        self.requestID = requestID
        self.report = report
        self.sessionProcess = sessionProcess
        self.noticeReader = noticeReader
    }

    /// Whether the command line asks for the guard (`--guard`) rather than
    /// an event: the event sender prints nothing, and the guard sends no
    /// event of the agent's — only its own, when it sends a turn back
    /// (`HookEvent.stopSentBack`).
    public static func isGuard(arguments: [String]) -> Bool {
        invocation(arguments: arguments)?.mode == .guard
    }

    /// The deadline of the guard's whole path from `start`, stdin read
    /// within it (`BoundedHookInputReader.read(descriptor:by:)`).
    public static func guardDeadline(from start: DispatchTime) -> DispatchTime {
        DeviceGuard.deadline(from: start)
    }

    /// The bridge started as the reader of one build's application id, the
    /// child of the guard (`DeviceGuard.identifier(of:readBy:by:)`): the id
    /// handed to `output` with a newline, or nothing for an id unknown.
    /// `false`, with nothing read, for a command line that asks for
    /// something else.
    public func readAppIdentifier(arguments: [String], output: (Data) -> Void) -> Bool {
        guard arguments.count == 2, arguments[0] == DeviceGuard.appIdentifierArgument else { return false }
        if let id = DeviceGuard.identifier(of: URL(fileURLWithPath: arguments[1])) {
            output(Data((id + "\n").utf8))
        }
        return true
    }

    /// The file this process runs from, for the guard to start itself as
    /// the reader of a build (`readAppIdentifier(arguments:output:)`).
    ///
    /// On Linux that file is `saqlume-helper`, whose name starts the helper
    /// (`ProgramRole`): the bridge's own link beside it, `saqlume-hook`,
    /// instead (task 110).
    public static func ownExecutable() -> URL? {
        #if os(Linux)
        return ownExecutable(running: HelperPlaces.runningExecutable())
        #else
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&path, &size) == 0 else { return nil }
        let bytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self)).standardizedFileURL
        #endif
    }

    /// The bridge's link beside [running], the file `/proc/self/exe` names,
    /// when that file is the one program of the roles; [running] itself
    /// otherwise, as a suite's own bridge is.
    static func ownExecutable(running: String?) -> URL? {
        guard let running else { return nil }
        let file = URL(fileURLWithPath: running)
        guard file.lastPathComponent == ProgramRole.helperName else { return file }
        return file.deletingLastPathComponent().appendingPathComponent("saqlume-hook")
    }

    /// The guard's answer for the agent's CLI, to be printed on stdout, or
    /// `nil` to print nothing and let the command go. The exit code is 0
    /// either way. `nil` for a command line that is not the guard's.
    ///
    /// `startedAt` is where the guard's path began: the whole of it is given
    /// `DeviceGuard.overallPatience` from there, and is `nil` past it.
    /// `bridge` is the file to start as the reader of a build an install
    /// names (`readAppIdentifier(arguments:output:)`); without it no build is
    /// read, and every id is unknown. `boxes` is the folder of the helper's
    /// notices (`HelperPlaces.boxes`); without it, the socket's own. `bin`
    /// is the folder of the published programs (`HelperPlaces.binURL`);
    /// without it no heavy run is refused.
    public func guardAnswer(
        arguments: [String],
        input: Data,
        socketURL: URL,
        boxes: URL? = nil,
        bin: URL? = nil,
        data: URL? = nil,
        startedAt: DispatchTime = .now(),
        bridge: URL? = nil
    ) -> Data? {
        let deadline = DeviceGuard.deadline(from: startedAt)
        let boxes = boxes ?? socketURL.deletingLastPathComponent()
        return guardAnswer(
            arguments: arguments,
            input: input,
            guardian: DeviceGuard(
                line: UnixSocketDeviceGuardLine(socketURL: socketURL),
                readIdentifier: { artifact in
                    bridge.flatMap { DeviceGuard.identifier(of: artifact, readBy: $0, by: deadline) }
                },
                notices: LeaseNoticeBox(boxes: boxes),
                grantNotices: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.grantFolder),
                placeNotices: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.placeFolder),
                settingNotices: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.settingFolder),
                summaryNotices: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.summaryFolder),
                trackerNotices: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.trackerFolder),
                commentNotices: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.commentFolder),
                heavyRuns: bin.map { HeavyRunGuard(socketURL: socketURL, boxes: boxes, bin: $0) },
                settingsFiles: data.map { data in
                    SettingsFileGuard(data: data, language: { AgentNotices.read(boxes: boxes) })
                },
                reader: noticeReader
            ),
            stopGuard: SummaryStopGuard(
                due: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.summaryDueFolder),
                owners: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.ownerScriptFolder),
                feeds: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.feedDueFolder),
                comments: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.commentFolder),
                reader: noticeReader,
                language: AgentNotices.read(boxes: boxes),
                answer: MidTurnAnswerGuard(language: AgentNotices.read(boxes: boxes)),
                waits: UnixSocketDeviceGuardLine(socketURL: socketURL, route: "check_turn_end"),
                tuned: { data.map { SettingsReading.effective(data: $0) } ?? .untouched }
            ),
            pickerGuard: PickerGuard(line: UnixSocketPickerGuardLine(socketURL: socketURL)),
            permissionGuard: PermissionGuard(line: UnixSocketPickerGuardLine(
                socketURL: socketURL, route: "ask_permission", waitsForHelper: false
            )),
            noTaskGuard: NoTaskGuard(line: {
                UnixSocketDeviceGuardLine(socketURL: socketURL, route: "check_no_task", patience: $0)
            }),
            startedAt: startedAt,
            events: UnixSocketHookTransport(socketURL: socketURL)
        )
    }

    func guardAnswer(
        arguments: [String],
        input: Data,
        line: any DeviceGuardLine,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Data? {
        guardAnswer(
            arguments: arguments,
            input: input,
            guardian: DeviceGuard(line: line, environment: environment),
            startedAt: .now()
        )
    }

    /// The end of a turn is the stop guard's (`SummaryStopGuard`), a Bash
    /// call the device guard's, the picker's permission request the picker
    /// guard's (`PickerGuard`), any other permission request the permission
    /// guard's (`PermissionGuard`), the owner's message that of a session
    /// without a task (`NoTaskGuard`): all stand on the same line, and each
    /// says nothing to the others' payloads. The question guards alone are
    /// not held to the deadline from [startedAt]: they wait for the owner.
    ///
    /// A turn the stop guard sends back is told to the helper through
    /// [events] (`HookEvent.stopSentBack`).
    func guardAnswer(
        arguments: [String],
        input: Data,
        guardian: DeviceGuard,
        stopGuard: SummaryStopGuard = SummaryStopGuard(due: nil),
        pickerGuard: PickerGuard? = nil,
        permissionGuard: PermissionGuard? = nil,
        noTaskGuard: NoTaskGuard? = nil,
        startedAt: DispatchTime,
        events: (any HookBridgeTransport)? = nil
    ) -> Data? {
        guard let invocation = Self.invocation(arguments: arguments), invocation.mode == .guard,
              input.count <= HookSanitizer.maximumInputByteCount
        else { return nil }
        // A question of permission is the question guards' alone: the
        // device guard read a `Bash` one as its own `PreToolUse`, answered
        // it in that shape and took the session's notices with it.
        if PermissionGuard.isQuestion(input) {
            if PickerGuard.isPicker(vendor: invocation.vendor, input: input) {
                return pickerGuard?.answer(vendor: invocation.vendor, input: input)
            }
            return permissionGuard?.answer(vendor: invocation.vendor, input: input)
        }
        // The owner's message is this one's alone.
        if NoTaskGuard.isPrompt(input) {
            return noTaskGuard?.answer(
                vendor: invocation.vendor, input: input, process: { sessionProcess(invocation.vendor) },
                startedAt: startedAt)
        }
        // Read before the guard thinks, as the sender reads its own moment
        // when it starts.
        let asked = receivedAt()
        if let sendBack = stopGuard.answer(vendor: invocation.vendor, input: input, askedAt: asked) {
            if let events { tellSentBack(vendor: invocation.vendor, stop: input, askedAt: asked, through: events) }
            return sendBack
        }
        return guardian.answer(
            vendor: invocation.vendor,
            input: input,
            by: DeviceGuard.deadline(from: startedAt)
        )
    }

    /// Tells the helper that the turn [stop] ends is sent back, so that the
    /// row stays at work: the `Stop` itself goes to the helper by the event
    /// sender, a process of its own the agent runs beside this one, and says
    /// the turn is over. Nothing is said when the helper is not there; the
    /// row then waits for the owner until the turn's next event.
    ///
    /// The word carries the moment the sender stamps its `Stop` with — the
    /// agent's own, when the input has one, and otherwise [askedAt], the
    /// moment the guard was asked, as the sender takes its own when it
    /// starts — so that the helper pairs the two however long the guard
    /// thought: a stamp taken after the thought was two seconds off (the
    /// codex reviews of 2026-12-03).
    private func tellSentBack(
        vendor: AgentVendor, stop: Data, askedAt: Date, through transport: any HookBridgeTransport
    ) {
        guard let ended = try? HookSanitizer.sanitize(vendor: vendor, input: stop, receivedAt: askedAt),
              ended.event == "Stop", ended.subagentID == nil else { return }
        let event = HookEvent(
            vendor: vendor, event: HookEvent.stopSentBack, sessionID: ended.sessionID,
            cwdBasename: ended.cwdBasename, timestamp: ended.timestamp
        )
        do {
            try send(event, through: transport)
        } catch {
            report(HookDeliveryFailure(
                vendor: vendor.rawValue, event: event.event, sessionID: event.sessionID, reason: "\(error)"
            ))
        }
    }

    /// [event] framed as the helper reads it, sent through [transport].
    private func send(_ event: HookEvent, through transport: any HookBridgeTransport) throws {
        let payload = try event.payload()
        var frame = try ProtocolCodec.encodeRequest(RequestEnvelope(
            requestID: requestID(), type: "hook_event", payload: payload
        ))
        guard frame.count <= HookSanitizer.maximumInputByteCount else { return }
        frame.append(0x0A)
        try transport.send(frame)
    }

    /// Sends the event to the helper, and answers the agent on [output]: the
    /// owner's message ([HookEvent.prompt]) the helper heard is answered with
    /// [summaryReminder] in [language] and the comments of theirs that wait
    /// for the session, nothing else with anything.
    @discardableResult
    public func run(
        arguments: [String],
        input: Data,
        transport: any HookBridgeTransport,
        output: (Data) -> Void = { _ in }
    ) -> Int32 {
        run(arguments: arguments, input: input, transport: transport, language: .en, output: output)
    }

    /// [run] in the language the helper left beside [socketURL]
    /// (`AgentNotices`).
    @discardableResult
    public func run(
        arguments: [String],
        input: Data,
        transport: any HookBridgeTransport,
        languageBeside socketURL: URL,
        output: (Data) -> Void = { _ in }
    ) -> Int32 {
        run(
            arguments: arguments, input: input, transport: transport,
            languageIn: socketURL.deletingLastPathComponent(), output: output
        )
    }

    /// [run] in the language the helper left in the folder of the boxes
    /// (`HelperPlaces.boxes`).
    @discardableResult
    public func run(
        arguments: [String],
        input: Data,
        transport: any HookBridgeTransport,
        languageIn boxes: URL,
        queuesIn data: URL? = nil,
        output: (Data) -> Void = { _ in }
    ) -> Int32 {
        run(
            arguments: arguments, input: input, transport: transport,
            language: AgentNotices.read(boxes: boxes),
            comments: LeaseNoticeBox(boxes: boxes, folder: LeaseNoticeBox.commentFolder),
            queues: data.map(QueueStore.init(data:)), output: output
        )
    }

    @discardableResult
    func run(
        arguments: [String],
        input: Data,
        transport: any HookBridgeTransport,
        language: AppLanguage.Resolved,
        comments: LeaseNoticeBox? = nil,
        queues: QueueStore? = nil,
        output: (Data) -> Void
    ) -> Int32 {
        guard let invocation = Self.invocation(arguments: arguments),
              case let .event(declaredEvent) = invocation.mode,
              input.count <= HookSanitizer.maximumInputByteCount,
              var event = try? HookSanitizer.sanitize(
                  vendor: invocation.vendor,
                  input: input,
                  receivedAt: receivedAt(),
                  declaredEvent: declaredEvent
              ),
              let payload = try? {
                  // The owner's words go to the session of this process
                  // (task 179).
                  if event.event == "UserPromptSubmit", event.prompt != nil {
                      event.process = sessionProcess(invocation.vendor).map(HookEvent.Process.init)
                  }
                  return try event.payload()
              }(),
              var frame = try? ProtocolCodec.encodeRequest(RequestEnvelope(
                  requestID: requestID(),
                  type: "hook_event",
                  payload: payload
              )) else {
            return 0
        }
        guard frame.count <= HookSanitizer.maximumInputByteCount else { return 0 }
        frame.append(0x0A)
        do {
            try transport.send(frame)
            if event.event == "UserPromptSubmit", event.prompt != nil {
                output(Self.beside(
                    AgentNotices.summaryReminder(in: language),
                    queues.flatMap { Self.queues(of: input, in: $0, language) },
                    comments?.takeAtHand(vendor: event.vendor, sessionID: event.sessionID, reader: noticeReader)))
            }
        } catch {
            // Reported, never raised: the exit code belongs to the agent, which
            // is waiting on this process and has nothing to do with the answer.
            report(HookDeliveryFailure(
                vendor: invocation.vendor.rawValue,
                event: event.event,
                sessionID: event.sessionID,
                reason: "\(error)"
            ))
        }
        return 0
    }

    /// What the agent is told beside the owner's message: «сессии, как я
    /// вижу, и ты в том числе, забывают обновлять set_summary» (the owner,
    /// 2026-11-07). Told once, at the session's start, a session forgot it.
    /// And told that the tool may need loading first: a session that ran
    /// before the tool was listed as always loaded saw the reminder, found
    /// the tool deferred and went on without it (2026-11-09).
    /// The shape is the one Claude Code and Codex 0.167 both read for
    /// `UserPromptSubmit` (`user-prompt-submit.command.output`), and a newline.
    static func summaryReminder(in language: AppLanguage.Resolved = .en) -> Data {
        beside(AgentNotices.summaryReminder(in: language), nil, nil)
    }

    /// What the agent is told of the queues of the project it stands in (task
    /// 543), by the folder the hook's [input] names. The only way it reaches
    /// a Codex thread, and a session begun before the queue was made.
    private static func queues(of input: Data, in store: QueueStore, _ language: AppLanguage.Resolved) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let cwd = object["cwd"] as? String, cwd.hasPrefix("/")
        else { return nil }
        return QueueWords.told(of: QueueProject.root(of: cwd), in: store, language)
    }

    /// [reminder], the project's [queues], and, when there are any the window
    /// did not type, the owner's [comments] on the session's changes (task 453).
    private static func beside(_ reminder: String, _ queues: String?, _ comments: String?) -> Data {
        beside([reminder, queues, comments].compactMap { $0 })
    }

    /// [parts] as what stands beside the owner's message, a paragraph each.
    static func beside(_ parts: [String]) -> Data {
        Data((
            #"{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"#
                + DeviceGuard.jsonString(parts.joined(separator: "\n\n"))
                + "}}\n"
        ).utf8)
    }

    /// An input too large to take is an event that did not arrive.
    ///
    /// It used to leave even less behind than a send that failed: the reading
    /// stopped, the hook exited zero, and nothing anywhere had a word for it.
    /// The event cannot be named — the name is inside the payload that was
    /// refused — but the vendor is on the command line, and a vendor with a
    /// time is enough to go looking.
    public func reportInputTooLarge(arguments: [String]) {
        // The guard had no event to deliver: a command too long to read
        // simply goes, as every other doubt of the guard's does.
        guard let invocation = Self.invocation(arguments: arguments),
              case let .event(declaredEvent) = invocation.mode else { return }
        report(HookDeliveryFailure(
            vendor: invocation.vendor.rawValue,
            event: declaredEvent ?? "unknown",
            sessionID: "unknown",
            reason: "input past the limit of \(HookSanitizer.maximumInputByteCount) bytes"
        ))
    }
}

extension HookBridgeRunner {
    struct Invocation: Equatable {
        enum Mode: Equatable {
            /// An event of the agent's, named on the command line for the
            /// vendor whose payload does not name it.
            case event(String?)
            /// The device guard of a synchronous hook.
            case `guard`
            /// The status line's command, and the user's previous one it
            /// hands over to (`StatusLineBridge`).
            case statusLine(then: String?)
        }

        let vendor: AgentVendor
        let mode: Mode
    }

    /// `--vendor` says whose payload this is. `--event` says which event it is,
    /// for the vendor whose payload does not say so itself — agy hands the hook
    /// a conversation and a tool call and never the name of the moment.
    /// `--guard`, a flag without a value, makes the bridge the device guard of
    /// a synchronous PreToolUse hook: `--guard --vendor claude`, the vendor
    /// last as in every hook command Saqlume writes. `--status-line`, the
    /// other one, makes it Claude Code's status line, and `--then` carries
    /// the user's own line it hands over to, one word of argv whatever the
    /// line holds: `--status-line --then '<line>' --vendor claude`.
    ///
    /// Flags in pairs and those two alone, nothing else: an argument this
    /// build does not know is refused rather than skipped, because the bridge
    /// stands in an agent's own loop and a bridge that guesses is worse than
    /// one that says nothing.
    static func invocation(arguments: [String]) -> Invocation? {
        var vendor: AgentVendor?
        var event: String?
        var then: String?
        var isGuard = false
        var isStatusLine = false
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--guard":
                guard !isGuard else { return nil }
                isGuard = true
                index += 1
                continue
            case "--status-line":
                guard !isStatusLine else { return nil }
                isStatusLine = true
                index += 1
                continue
            default:
                break
            }
            guard index + 1 < arguments.count else { return nil }
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--vendor":
                guard vendor == nil, let parsed = AgentVendor(rawValue: value) else { return nil }
                vendor = parsed
            case "--event":
                guard event == nil, !value.isEmpty else { return nil }
                event = value
            case "--then":
                // The user's line as it stood, empty or not: it is theirs.
                guard then == nil else { return nil }
                then = value
            default:
                return nil
            }
            index += 2
        }
        guard let vendor else { return nil }
        // The guard answers for a command, an event names a moment and the
        // status line prints the user's line: a command line asking for two
        // of them is configurations mixed up, and the bridge does none. A
        // line to hand over to belongs to the status line alone.
        if isStatusLine {
            guard !isGuard, event == nil else { return nil }
            return Invocation(vendor: vendor, mode: .statusLine(then: then))
        }
        if isGuard, event != nil { return nil }
        guard then == nil else { return nil }
        return Invocation(vendor: vendor, mode: isGuard ? .guard : .event(event))
    }
}

public enum BoundedHookInput: Equatable, Sendable {
    case read(Data)
    case tooLarge
    case unreadable
}

public enum BoundedHookInputReader {
    public static func read(descriptor: Int32) -> BoundedHookInput {
        read(descriptor: descriptor, maximumByteCount: HookSanitizer.maximumInputByteCount)
    }

    /// The input, read until `deadline` and no longer when there is one:
    /// the guard's input is read within the guard's own deadline
    /// (`HookBridgeRunner.guardDeadline(from:)`), so an agent that is slow
    /// to write it, or never closes it, costs its command no more than the
    /// guard's patience. Past it the input is unreadable, and the bridge
    /// exits without reading on: a writer then has a pipe with no reader,
    /// and an error, which is what a hook past its deadline gives anyway.
    public static func read(descriptor: Int32, by deadline: DispatchTime?) -> BoundedHookInput {
        read(descriptor: descriptor, maximumByteCount: HookSanitizer.maximumInputByteCount, by: deadline)
    }

    static func read(
        descriptor: Int32,
        maximumByteCount: Int,
        by deadline: DispatchTime? = nil
    ) -> BoundedHookInput {
        switch reading(descriptor: descriptor, maximumByteCount: maximumByteCount, by: deadline) {
        case let .whole(input): .read(input)
        case .cut: .tooLarge
        case .open, .unreadable: .unreadable
        }
    }

    /// What the status line read of its input (`StatusLineBridge`).
    enum Prefix: Equatable {
        /// The input with its end: whole, or its first `maximumByteCount`
        /// bytes with the rest read and dropped — by the deadline, when the
        /// rest went on past it.
        case ended(Data)
        /// The bytes read by the deadline, maybe none, of an input still
        /// open then and within the limit.
        case open(Data)
        /// A read that failed.
        case unreadable
    }

    /// The input's first `maximumByteCount` bytes, the rest read and
    /// dropped, all by `deadline` when there is one: what the status line
    /// hands the user's own line (`StatusLineBridge`), and what of it was
    /// read when the input does not end by then.
    static func readPrefix(descriptor: Int32, maximumByteCount: Int, by deadline: DispatchTime?) -> Prefix {
        switch reading(descriptor: descriptor, maximumByteCount: maximumByteCount, by: deadline) {
        case let .whole(input), let .cut(input): .ended(input)
        case let .open(input): .open(input)
        case .unreadable: .unreadable
        }
    }

    private enum Reading {
        case whole(Data)
        /// The first bytes up to the limit, of an input that went on past it.
        case cut(Data)
        /// The bytes read by the deadline, of an input that had not ended by
        /// then nor reached the limit.
        case open(Data)
        case unreadable
    }

    private static func reading(
        descriptor: Int32,
        maximumByteCount: Int,
        by deadline: DispatchTime?
    ) -> Reading {
        guard maximumByteCount >= 0 else { return .unreadable }
        var input = Data()
        var refused = false
        var buffer = [UInt8](repeating: 0, count: 8_192)
        while true {
            if let deadline, !waitReadable(descriptor, by: deadline) {
                return refused ? .cut(input) : .open(input)
            }
            let remainingProbe = maximumByteCount - input.count + 1
            let requested = refused
                ? buffer.count
                : min(buffer.count, max(remainingProbe, 1))
            let count = buffer.withUnsafeMutableBytes {
                Libc.read(descriptor, $0.baseAddress, requested)
            }
            if count == 0 { return refused ? .cut(input) : .whole(input) }
            if count < 0 {
                if errno == EINTR { continue }
                return refused ? .cut(input) : .unreadable
            }
            guard !refused else { continue }
            // Past the limit not a byte more of this payload will be used, and
            // the reading goes on all the same: on the other end of this
            // descriptor is the agent, writing. A hook that walks away
            // mid-sentence leaves it holding a pipe with no reader, in a phase
            // codex does not count against the hook's timeout — and the hook it
            // waits for is the end of its own session. Dropping the rest is the
            // decision; leaving it unread is not part of it.
            guard input.count + count <= maximumByteCount else {
                refused = true
                input.append(contentsOf: buffer.prefix(maximumByteCount - input.count))
                continue
            }
            input.append(contentsOf: buffer.prefix(count))
        }
    }

    /// Whether `descriptor` has bytes, or its end, to read before
    /// `deadline`. A failing `poll` other than an interruption is let
    /// through, for the read to say what failed.
    static func waitReadable(_ descriptor: Int32, by deadline: DispatchTime) -> Bool {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline.uptimeNanoseconds else { return false }
            let left = (deadline.uptimeNanoseconds - now + 999_999) / 1_000_000
            var entry = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&entry, 1, Int32(min(left, UInt64(Int32.max))))
            if ready > 0 { return true }
            if ready < 0, errno != EINTR { return true }
        }
    }
}

enum HookSocketConnectResult: Equatable {
    case connected
    case inProgress
    case failed(Int32)
}

enum HookSocketWriteResult: Equatable {
    case written(Int)
    case wouldBlock
    case interrupted
    case failed(Int32)
}

protocol HookSocketOperating: AnyObject {
    func openSocket() -> Int32
    func configureNonblocking(descriptor: Int32) -> Bool
    func connect(descriptor: Int32, path: String) -> HookSocketConnectResult
    func waitUntilWritable(descriptor: Int32, timeoutMilliseconds: Int32) -> Bool
    func pendingSocketError(descriptor: Int32) -> Int32
    func write(descriptor: Int32, data: Data, offset: Int) -> HookSocketWriteResult
    func closeSocket(descriptor: Int32)
}

public struct UnixSocketHookTransport: HookBridgeTransport {
    private let socketURL: URL
    private let connectTimeoutMilliseconds: Int32
    private let writeTimeoutMilliseconds: Int32
    private let operations: any HookSocketOperating
    private let nowNanoseconds: () -> UInt64

    public init(socketURL: URL) {
        self.init(
            socketURL: socketURL,
            connectTimeoutMilliseconds: 150,
            writeTimeoutMilliseconds: 150,
            operations: SystemHookSocketOperations(),
            nowNanoseconds: { DispatchTime.now().uptimeNanoseconds }
        )
    }

    init(
        socketURL: URL,
        connectTimeoutMilliseconds: Int32 = 150,
        writeTimeoutMilliseconds: Int32 = 150,
        operations: any HookSocketOperating,
        nowNanoseconds: @escaping () -> UInt64
    ) {
        self.socketURL = socketURL
        self.connectTimeoutMilliseconds = min(max(connectTimeoutMilliseconds, 1), 150)
        self.writeTimeoutMilliseconds = min(max(writeTimeoutMilliseconds, 1), 150)
        self.operations = operations
        self.nowNanoseconds = nowNanoseconds
    }

    public func send(_ frame: Data) throws {
        guard !frame.isEmpty else { return }
        let descriptor = operations.openSocket()
        guard descriptor >= 0 else { throw HookSocketTransportError.systemCall }
        defer { operations.closeSocket(descriptor: descriptor) }
        guard operations.configureNonblocking(descriptor: descriptor) else {
            throw HookSocketTransportError.systemCall
        }

        switch operations.connect(descriptor: descriptor, path: socketURL.path) {
        case .connected:
            break
        case .inProgress:
            let deadline = deadline(afterMilliseconds: connectTimeoutMilliseconds)
            guard waitUntilWritable(descriptor: descriptor, deadline: deadline),
                  operations.pendingSocketError(descriptor: descriptor) == 0 else {
                throw HookSocketTransportError.deadlineExceeded
            }
        case .failed:
            throw HookSocketTransportError.systemCall
        }

        let writeDeadline = deadline(afterMilliseconds: writeTimeoutMilliseconds)
        var offset = 0
        while offset < frame.count {
            guard remainingMilliseconds(until: writeDeadline) > 0 else {
                throw HookSocketTransportError.deadlineExceeded
            }
            switch operations.write(descriptor: descriptor, data: frame, offset: offset) {
            case let .written(count):
                guard count > 0, count <= frame.count - offset else {
                    throw HookSocketTransportError.systemCall
                }
                offset += count
            case .wouldBlock:
                guard waitUntilWritable(descriptor: descriptor, deadline: writeDeadline) else {
                    throw HookSocketTransportError.deadlineExceeded
                }
            case .interrupted:
                continue
            case .failed:
                throw HookSocketTransportError.systemCall
            }
        }
    }

    private func deadline(afterMilliseconds milliseconds: Int32) -> UInt64 {
        let delta = UInt64(milliseconds) * 1_000_000
        return nowNanoseconds().addingReportingOverflow(delta).partialValue
    }

    private func waitUntilWritable(descriptor: Int32, deadline: UInt64) -> Bool {
        let remaining = remainingMilliseconds(until: deadline)
        guard remaining > 0 else { return false }
        return operations.waitUntilWritable(
            descriptor: descriptor,
            timeoutMilliseconds: remaining
        )
    }

    private func remainingMilliseconds(until deadline: UInt64) -> Int32 {
        let now = nowNanoseconds()
        guard now < deadline else { return 0 }
        let remaining = deadline - now
        let roundedUp = (remaining + 999_999) / 1_000_000
        return Int32(min(roundedUp, 150))
    }
}

private enum HookSocketTransportError: Error {
    case deadlineExceeded
    case systemCall
}

private final class SystemHookSocketOperations: HookSocketOperating {
    func openSocket() -> Int32 {
        Libc.socket(AF_UNIX, SOCK_STREAM, 0)
    }

    func configureNonblocking(descriptor: Int32) -> Bool {
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return false
        }
        return Libc.keepFromSigPipe(descriptor) == 0
    }

    func connect(descriptor: Int32, path: String) -> HookSocketConnectResult {
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            return .failed(ENAMETOOLONG)
        }
        var address = sockaddr_un()
        let length = socklen_t(
            MemoryLayout.offset(of: \sockaddr_un.sun_path)! + path.utf8.count + 1
        )
        address.sun_len = UInt8(length)
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        path.withCString { pathPointer in
            withUnsafeMutablePointer(to: &address.sun_path) { sunPath in
                sunPath.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    _ = strlcpy($0, pathPointer, capacity)
                }
            }
        }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Libc.connect(descriptor, $0, length)
            }
        }
        if result == 0 { return .connected }
        if errno == EINPROGRESS || errno == EALREADY || errno == EWOULDBLOCK {
            return .inProgress
        }
        return .failed(errno)
    }

    func waitUntilWritable(descriptor: Int32, timeoutMilliseconds: Int32) -> Bool {
        var descriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        let result = Libc.poll(&descriptor, 1, timeoutMilliseconds)
        return result > 0 && descriptor.revents & Int16(POLLOUT) != 0
    }

    func pendingSocketError(descriptor: Int32) -> Int32 {
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else {
            return errno
        }
        return error
    }

    func write(descriptor: Int32, data: Data, offset: Int) -> HookSocketWriteResult {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return .written(0) }
            let count = Libc.socketWrite(
                descriptor,
                base.advanced(by: offset),
                bytes.count - offset
            )
            if count > 0 { return .written(count) }
            if count < 0, errno == EINTR { return .interrupted }
            if count < 0, errno == EAGAIN || errno == EWOULDBLOCK { return .wouldBlock }
            return .failed(errno)
        }
    }

    func closeSocket(descriptor: Int32) {
        Libc.close(descriptor)
    }
}
