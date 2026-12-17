#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// A question macOS put on the screen about one of its privacy permissions
/// (TCC), as `tccd` writes it to the system log: which permission, in whose
/// name, and which process waits for the answer.
///
/// macOS asks in the name of the program a process is responsible to, and
/// whatever an agent's session runs counts for Saqlume when the agent's
/// daemon was started from one of its consoles. The owner then reads
/// «saqlume wants to access data from other apps» about an `rm` some session
/// runs, with no word of which — the owner's words of 2026-11-27: «не знаю,
/// что за сессия просит и куда». `tccd` logs each prompt it shows as
/// `AUTHREQ_PROMPTING`, with the pid of the process that asked, and that
/// process waits for the owner's answer: it is there to be read while the
/// prompt is up.
///
/// The line is `tccd`'s own wording and no promise of Apple's: a line that
/// does not read as below is no prompt, and nothing is said about it.
struct PrivacyPrompt: Equatable, Sendable {
    /// `tccd`'s id of the request, such as `87968.187`.
    let request: String

    /// The permission asked for, such as `kTCCServiceSystemPolicyAppData`.
    let service: String

    /// The bundle id the prompt names: the program macOS asks in the name of.
    let subject: String

    /// The process that waits for the answer.
    let pid: Int32

    /// The prompt as `tccd` words it:
    ///
    ///     AUTHREQ_PROMPTING: msgID=87968.187, service=kTCCServiceSystemPolicyAppData,
    ///     subject=Sub:{com.saqlume.Saqlume}Resp:{TCCDProcess: identifier=com.saqlume.Saqlume,
    ///     pid=15424, auid=502, euid=502, responsible_path=…, binary_path=/bin/rm},
    ///
    /// The pid is the one in `Resp`, the process the request came from; `Sub`
    /// is whom the prompt names.
    init?(eventMessage: String) {
        guard eventMessage.hasPrefix("AUTHREQ_PROMPTING:"),
              let request = Self.value(after: "msgID=", upTo: ",", in: eventMessage),
              let service = Self.value(after: "service=", upTo: ",", in: eventMessage),
              let subject = Self.value(after: "Sub:{", upTo: "}", in: eventMessage),
              let process = eventMessage.range(of: "Resp:{TCCDProcess:"),
              let pid = Self.value(
                  after: "pid=", upTo: ",", in: String(eventMessage[process.upperBound...])
              ).flatMap(Int32.init),
              pid > 0,
              !request.isEmpty, service.hasPrefix("kTCCService"), !subject.isEmpty else { return nil }
        self.init(request: request, service: service, subject: subject, pid: pid)
    }

    init(request: String, service: String, subject: String, pid: Int32) {
        self.request = request
        self.service = service
        self.subject = subject
        self.pid = pid
    }

    fileprivate static func value(after key: String, upTo end: Character, in text: String) -> String? {
        guard let start = text.range(of: key) else { return nil }
        let rest = text[start.upperBound...]
        guard let stop = rest.firstIndex(of: end) else { return nil }
        return String(rest[..<stop])
    }
}

/// What `tccd` says of a prompt: that it is up, or that the request it was
/// for has its answer — the owner pressed a button, or the request went
/// away with its process.
enum PrivacyPromptEvent: Equatable, Sendable {
    case asked(PrivacyPrompt)

    /// `tccd`'s id of the request answered (`PrivacyPrompt.request`). Every
    /// request gets one, prompted or not, a few a minute: the reader keeps
    /// only those of the prompts it told of.
    case answered(request: String)

    /// What `log stream` asks `logd` for: the prompts and the answers alone,
    /// so nothing else of the system log reaches the helper.
    static let predicate = #"subsystem == "com.apple.TCC" AND "#
        + #"(eventMessage BEGINSWITH "AUTHREQ_PROMPTING" OR eventMessage BEGINSWITH "AUTHREQ_RESULT")"#

    /// The event one line of `log stream --style ndjson` tells of, and nothing
    /// for any other line: the stream starts with a sentence about its
    /// filter, and ends with a count.
    init?(logLine: String) {
        guard let data = logLine.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = object["eventMessage"] as? String else { return nil }
        self.init(eventMessage: message)
    }

    /// A prompt as `PrivacyPrompt` reads it, or an answer as `tccd` words it:
    ///
    ///     AUTHREQ_RESULT: msgID=87968.187, authValue=0, authReason=2, …
    init?(eventMessage: String) {
        if let prompt = PrivacyPrompt(eventMessage: eventMessage) {
            self = .asked(prompt)
            return
        }
        guard eventMessage.hasPrefix("AUTHREQ_RESULT:"),
              let request = PrivacyPrompt.value(after: "msgID=", upTo: ",", in: eventMessage),
              !request.isEmpty else { return nil }
        self = .answered(request: request)
    }
}

/// Where the prompts and their answers come from: `log stream` in the
/// helper, a list in a case.
protocol PrivacyPromptSource: Sendable {
    /// The prompts and answers from now on, until the stream ends — the tool
    /// that told of them stopped or could not start — or the reader leaves.
    func events() -> AsyncStream<PrivacyPromptEvent>
}

/// No prompts: what a helper that must not read the machine's log is given.
struct NoPrivacyPrompts: PrivacyPromptSource {
    func events() -> AsyncStream<PrivacyPromptEvent> { AsyncStream { $0.finish() } }
}

#if os(macOS)
/// The prompts and answers as `/usr/bin/log stream` tells of them.
///
/// The system log is open to the Mac's administrators: for anyone else
/// `log` says «Must be admin» and stops, the stream ends at once, and there
/// is no prompt to name. Measured on 2026-11-27, the stream took 0.01 s of
/// processor and 4.6 MB in 30 seconds: `logd` filters it, and `tccd`
/// answers some 450 requests in half an hour.
struct LogStreamPrivacyPrompts: PrivacyPromptSource {
    func events() -> AsyncStream<PrivacyPromptEvent> {
        AsyncStream { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            process.arguments = ["stream", "--style", "ndjson", "--predicate", PrivacyPromptEvent.predicate]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            let running = RunningLog(process)
            let reader = Task {
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        if let event = PrivacyPromptEvent(logLine: line) { continuation.yield(event) }
                    }
                } catch {
                    // The pipe closed under the read: the stream is over.
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                running.stop()
                reader.cancel()
            }
            do {
                try process.run()
            } catch {
                continuation.finish()
            }
        }
    }

    /// The `log` process, for the reader who leaves to stop: `Process` is not
    /// `Sendable`, and it is touched here from that one place alone.
    private final class RunningLog: @unchecked Sendable {
        private let process: Process

        init(_ process: Process) { self.process = process }

        func stop() {
            if process.isRunning { process.terminate() }
        }
    }
}
#endif

/// The whole command line of a process, for the one question that shows it
/// to the owner: which command made macOS ask (`PrivacyPrompt`). Nothing
/// else reads a process's arguments whole (`EphemeralArgumentReading`), and
/// this one is not written to the journal, the database or a diagnostic
/// export either: it goes to the window, which shows it once.
protocol CommandLineReading: Sendable {
    /// The arguments of the process with this identity, `argv[0]` first, and
    /// nothing when they cannot be read or the pid is another process now.
    func commandLine(of identity: ProcessIdentity) -> [String]
}

struct DarwinCommandLineReader: CommandLineReading {
    func commandLine(of identity: ProcessIdentity) -> [String] {
        guard let buffer = DarwinEphemeralArgumentReader.processArguments(pid: identity.pid) else {
            return []
        }
        // Read from whatever holds the pid now: only a process with the start
        // time asked for can have been that process.
        guard let metadata = try? SystemServices.libprocSystem().processMetadata(pid: identity.pid),
              metadata.identity == identity else { return [] }
        return VirtualDevices.commandLine(in: buffer)
    }
}
