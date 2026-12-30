import Foundation

// Words the helper has for one session: a note its next call takes while its
// turn goes, a line the window types once it is over (tasks 552, 560, 632).

/// A note in a session's box: its words, and whose box it is.
struct SessionNote: Codable, Equatable, Sendable {
    let text: String
    let holder: String
    let process: ProcessIdentity?
}

/// How words reach a session as it is now.
enum SessionEar {
    /// Its turn goes: a note.
    case note
    /// Its turn is over: the window.
    case console
    /// It waits for a permission, or has ended: neither.
    case shut
}

extension AgentSessionState {
    var ear: SessionEar {
        switch self {
        // Those the window takes for a turn that goes (`_rowResting`).
        case .working, .activeInferred, .possiblyStuck: .note
        case .waitingPermission, .ended: .shut
        case .waitingInput, .runningSubagents, .backgroundJob, .idleInferred: .console
        }
    }
}

/// What became of the words the window was asked to type.
enum SessionSaying: Equatable, Sendable {
    case went
    case refused
    /// No answer: the words may have gone.
    case unknown
}

extension LiveHelperDaemon {
    /// How long after a refusal the window is asked again.
    static let sessionAskAgain: TimeInterval = 60

    /// `app_call session_say`: the window types [text] into the console of
    /// [holder]'s session, its turn over; a job under it does not stand in the
    /// way, as it does for `routine_say`.
    func askWindowToTell(_ holder: String, process: ProcessIdentity?, _ text: String) async -> SessionSaying {
        guard let appCalls = socket?.appCalls else { return .refused }
        var arguments: [String: JSONValue] = ["holder": .string(holder), "text": .string(text)]
        if let process { arguments["process"] = Self.processObject(process) }
        do {
            _ = try await appCalls.call("session_say", arguments: arguments, timeout: Self.routineCallTimeout)
            return .went
        } catch let failure as AppCallFailure {
            return failure == .timedOut ? .unknown : .refused
        } catch {
            return .unknown
        }
    }

    /// How words reach [holder], who lives, as it is now: by its session in
    /// [process] when that is known, for another process may carry its id too.
    /// A Codex thread is asked for by its own row first: its window may stand
    /// on another. One the helper sees no session of is the window's to try.
    func ear(of holder: LeaseHolder, process: ProcessIdentity?) -> SessionEar {
        guard case let .session(vendor, id) = holder else { return .shut }
        if vendor == .codex,
           let row = shared.snapshot()?.agents.first(where: {
               $0.vendor == .codex && $0.threadId.map { Self.same($0, id) } == true
           }), let state = AgentSessionState(rawValue: row.state) {
            return state.ear
        }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let own = process.map { process in sessions.filter { $0.ownProcess == process } } ?? []
        let session = Self.tracked(vendor, id, sessions: own, shape: shape)
            ?? Self.tracked(vendor, id, sessions: sessions, shape: shape)
        return session?.state.ear ?? .console
    }

    /// Whether the note was still there to take out: the session read it
    /// otherwise.
    func takeBack(_ note: SessionNote, from box: LeaseNoticeBox?) -> Bool {
        guard let box, case let .session(vendor, id)? = Self.trackerHolder(note.holder) else { return false }
        return box.withdraw(note.text, vendor: vendor, sessionID: id, process: note.process)
    }

    func isWaiting(_ note: SessionNote, in box: LeaseNoticeBox?) -> Bool {
        guard let box, case let .session(vendor, id)? = Self.trackerHolder(note.holder) else { return false }
        return box.read(vendor: vendor, sessionID: id)?.contains(note.text) == true
    }
}
