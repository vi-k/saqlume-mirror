#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// The prompts macOS shows in the app's name, told to the window with the
/// session and the command that made macOS ask (`PrivacyPrompt`), and their
/// answers, so the window knows when the prompt is gone.
///
/// The window shows its plaque for as long as the prompt is up, and a press
/// on it goes to the session: a system banner beside the prompt went before
/// the owner had read it — «уведомление быстро исчезает» (the owner,
/// 2026-11-27). The command line goes to the window and nowhere else: the
/// journal line below says only the permission, whether a session was found
/// and whether the window heard.
extension LiveHelperDaemon {
    /// How long the window may take to hear of a prompt. It answers at once;
    /// the prompt it is about is gone soon after the owner presses a button.
    static let privacyPromptCallTimeout: Duration = .seconds(5)

    /// How many words of a command go to the window, and how long each may
    /// be: the plaque shows a few lines of it, and a call must fit a frame.
    static let privacyPromptWords = 32
    static let privacyPromptWordLength = 512

    /// How many prompts told to the window wait for their answer here. One
    /// is up at a time, as a rule; a prompt whose answer the log never told
    /// stays on the plaque until the owner closes it, and is let go here when
    /// this many came after it.
    static let privacyPromptsKept = 16

    func startPrivacyPrompts() {
        guard privacyPromptTask == nil, let subject = dependencies.appIdentifier else { return }
        privacyPromptTask = Task { [weak self] in await self?.watchPrivacyPrompts(naming: subject) }
    }

    func stopPrivacyPrompts() async {
        privacyPromptTask?.cancel()
        await privacyPromptTask?.value
        privacyPromptTask = nil
    }

    /// Reads the prompts that name `subject`, the app's bundle id, and the
    /// answers to those the window heard of, while the socket is up. A stream
    /// that ends is started again: soon when it ran a while — `logd`
    /// restarts, and the stream with it — and after ten minutes when it ended
    /// at once, which is what `log` does for an account that is no
    /// administrator.
    private func watchPrivacyPrompts(naming subject: String) async {
        let source = dependencies.privacyPrompts
        while !Task.isCancelled {
            let started = ContinuousClock.now
            for await event in source.events() {
                switch event {
                case let .asked(prompt) where prompt.subject == subject:
                    await tellWindow(about: prompt)
                case let .answered(request):
                    await tellWindow(answered: request)
                case .asked:
                    break
                }
            }
            let lasted = ContinuousClock.now - started
            try? await Task.sleep(for: lasted < .seconds(10) ? .seconds(600) : .seconds(5))
        }
    }

    /// Tells the window who waits for the owner's answer to this prompt.
    ///
    /// The process is read from a table made now: it waits for the answer, so
    /// it is there, and a table from the last cycle would not hold a command
    /// younger than five seconds. A pid the table holds twice names no one.
    /// The app's own prompts and the helper's are not an agent's, and are
    /// not told. The session is named as for a caller of the helper's routes
    /// (`CallerSession.place`), and only while monitoring is on and a cycle
    /// has run: before that the helper vouches for no session.
    func tellWindow(about prompt: PrivacyPrompt) async {
        guard let appCalls = socket?.appCalls,
              let processes = try? await processScans.fresh() else { return }
        let matching = processes.filter { $0.identity.pid == prompt.pid }
        guard matching.count == 1, let process = matching.first,
              process.identity.pid != getpid() else { return }
        if let window = dependencies.windowExecutable, process.resolvedExecutablePath == window {
            return
        }

        var session: TrackedAgentSession?
        if shared.settings().monitoringEnabled, sessionRegistry.hasCycled {
            let (sessions, shape, seen) = sessionRegistry.sessionsShapeAndSeen()
            if case let .session(found) = CallerSession.place(
                caller: process.identity, thread: nil, in: processes, sessions: sessions,
                shape: shape, judged: seen
            ) {
                session = found
            }
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let command = dependencies.commandLines.commandLine(of: process.identity)
            .prefix(Self.privacyPromptWords)
            .map { word in
                JSONValue.string(String(Self.homeShortened(word, home: home).prefix(Self.privacyPromptWordLength)))
            }
        var arguments: [String: JSONValue] = [
            "request": .string(prompt.request),
            "service": .string(prompt.service),
            "command": .array(Array(command)),
            "program": process.resolvedExecutablePath.map {
                .string(Self.homeRelative($0, home: home))
            } ?? .null,
        ]
        // The session as a run's names it: the folder as the snapshot writes
        // it, so the user name stays off the wire.
        arguments["session"] = session.map { session in
            let folder = processes.first { $0.identity == session.rootIdentity }?.cwd.map {
                Self.homeRelative($0, home: home)
            }
            return .object([
                "id": .string(session.id),
                "name": session.name.map(JSONValue.string) ?? .null,
                "cwd": folder.map(JSONValue.string) ?? .null,
                "vendor": .string(session.vendor.rawValue),
            ])
        } ?? .null

        let told: Bool
        do {
            _ = try await appCalls.call(
                "privacy_prompt", arguments: arguments, timeout: Self.privacyPromptCallTimeout
            )
            told = true
        } catch {
            told = false
        }
        if told {
            privacyPromptsTold.append(prompt.request)
            privacyPromptsTold.removeFirst(max(0, privacyPromptsTold.count - Self.privacyPromptsKept))
        }
        try? foundation?.logger.log(level: .info, event: "privacy.prompt", fields: [
            "component": .string("privacy"),
            "service": .string(prompt.service),
            "in_session": .bool(session != nil),
            "told": .bool(told),
        ])
    }

    /// Tells the window the prompt it heard of has its answer, so its plaque
    /// goes. An answer to a request the window was not told of is one of the
    /// many `tccd` gives without asking anyone, and says nothing.
    func tellWindow(answered request: String) async {
        guard let index = privacyPromptsTold.firstIndex(of: request) else { return }
        privacyPromptsTold.remove(at: index)
        guard let appCalls = socket?.appCalls else { return }
        _ = try? await appCalls.call(
            "privacy_prompt_done", arguments: ["request": .string(request)],
            timeout: Self.privacyPromptCallTimeout
        )
    }

    /// Every place in `word` where the owner's home begins, written `~`: a
    /// command names its paths whole, often inside a script (`sh -c`), and the
    /// plaque has a line for it.
    static func homeShortened(_ word: String, home: String) -> String {
        let root = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !root.isEmpty, root != "/" else { return word }
        if word == root { return "~" }
        return word.replacingOccurrences(of: root + "/", with: "~/")
    }
}
