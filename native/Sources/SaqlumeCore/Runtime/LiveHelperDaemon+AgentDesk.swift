import Foundation

/// How the helper stands toward the process that asks: inside a session the
/// owner made Saqlume's, inside one he has not, or in no session at all.
enum CallerStanding: String, Sendable {
    case own
    case foreign
    case outside
}

/// The routes an agent asks the window through: a picture of it, which build
/// it is, a command run as the owner's application, and who the caller is.
///
/// Each is thin on purpose. The helper checks what only it can check — which
/// session the caller is in and whether the owner made it Saqlume's, and for
/// captures his policy's «never» — then hands the question to the window over
/// `AppCallBroker` and passes its answer on. Everything else is the window's:
/// it asks the owner about a capture, draws the picture, starts and watches
/// the process, and applies `agent_run_policy`, because the answers «for this
/// session» live beside the plaque that asks for them. See
/// `docs/records/2026-10-19-agent-capabilities-design.md` and
/// `docs/records/2026-10-19-own-sessions-design.md`.
extension LiveHelperDaemon {
    /// How much longer than the window the helper waits for a capture the owner
    /// is asked about, by Saqlume's plaque or by the desktop's dialog on Linux:
    /// the window gives them `agents.picture_wait`, and their «not yet» is to
    /// reach the agent rather than a timeout.
    static let captureWaitsLonger = 5

    /// How long after Claude Code made a job the window may still be about to
    /// mark it as a launch of its own. The window marks it once its console
    /// reads the job, and the job's MCP server asks before that: on 2026-10-20
    /// the job was made at 03:51:58.3Z, its server asked at 58.8 and the mark
    /// landed at 59.1.
    static let launchSettles: TimeInterval = 60

    /// Only for a caller in one of the owner's own sessions. Until 2026-10-20
    /// a program in no session could picture the Saqlume window, which was
    /// harmless; the screen is the owner's whole desk, and under «always
    /// allow» any program of his would take it with Saqlume's right to
    /// record it.
    func captureScreen(
        _ target: CaptureTarget,
        scale: Int,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        let session = try await callerSession(context)
        // Before the window is asked, so a picture the owner refused is never
        // taken and then withheld.
        let policy = shared.settings().agentCapturePolicy
        guard policy != .deny else { throw AppCallFailure.captureDisabled }
        var arguments: [String: JSONValue] = [
            "scale": .number(Double(scale)),
            "caller": .object(["standing": .string("own"), "session": session]),
            "ask": .bool(policy == .ask),
        ]
        if case let .window(app, title) = target {
            arguments["app"] = .string(app)
            arguments["title"] = title.map(JSONValue.string)
        }
        // On Linux the owner picks the screen or the window in KDE's dialog
        // whatever the policy (task 112), and five seconds are not enough for
        // that; the window takes its own one at once still.
        let ownerAnswers = policy == .ask || dependencies.ownerChoosesCaptures
        let found = try await callWindow(
            "capture", arguments: arguments,
            timeout: ownerAnswers ? .seconds(tuned[.pictureWait] + Self.captureWaitsLonger) : nil
        )
        return HelperRouteResponse(type: "captured", payload: found)
    }

    func describeApp(context: RequestContext) async throws -> HelperRouteResponse {
        _ = try await callerOutsideOrOwn(context)
        return HelperRouteResponse(type: "app_facts", payload: try await callWindow("describe_app", arguments: [:]))
    }

    /// Never refused: the answer is how an agent learns what it may ask.
    ///
    /// A foreign session that is a background job made under
    /// `launchSettles` ago is also said to be `settling`: it may be the
    /// window's launch, not marked yet, and the MCP server asks again rather
    /// than leave it without instructions.
    ///
    /// So is a caller under `launchSettles` old that stands outside every
    /// session while monitoring is on: Claude Code hands a job to a spare it
    /// started beforehand, and the spare is no session until the cycle after
    /// it took the job. On 2026-11-17 the spare took job `10280865` at
    /// 18:03:23.436Z, its MCP server asked at 23.45 and was told outside, and
    /// the session's first turn went without its tools until the poll half a
    /// minute later.
    ///
    /// A caller under Codex's shared server is said to speak `for_threads`:
    /// it stands outside until a request names its thread, and Codex reads
    /// the tools of its MCP servers once, when it loads a thread.
    ///
    /// Before the first cycle the caller is said to stand outside and to be
    /// settling: the helper does not know yet, and the MCP server asks again
    /// each second rather than keep an own session without its tools until
    /// its poll half a minute later.
    ///
    /// A caller under an agent the last cycle did not see is a session the
    /// next cycle places (`CallerSession.Place.unsettled`): said to be a
    /// foreign one, settling, so it is listed the tracker from the start.
    ///
    /// So is a young caller in a session whose row is not published yet: the
    /// cycle knows the session from its start, and that it is an own one's
    /// child only with the row, half a second later (task 624).
    ///
    /// Every answer names the fields of the tracker's tools this helper
    /// knows (`TrackerFields`, task 322).
    func describeCaller(context: RequestContext) async throws -> HelperRouteResponse {
        let found: (CallerStanding, JSONValue?, String?, Bool)
        do {
            found = try await standingWithJob(of: context)
        } catch LiveHelperDaemonError.stageUnavailable {
            return HelperRouteResponse(type: "caller", payload: [
                "standing": .string(CallerStanding.outside.rawValue), "settling": .bool(true),
                TrackerFields.callerKey: Self.trackerFields,
            ])
        } catch LiveHelperDaemonError.sessionUnsettled {
            // A session all the same, one the next cycle places: listed what
            // a foreign one is, the tracker among it, and asked again each
            // second. Said to stand outside, it was listed nothing whenever
            // the cycle came later than the two seconds `initialize` waits.
            return HelperRouteResponse(type: "caller", payload: [
                "standing": .string(CallerStanding.foreign.rawValue), "settling": .bool(true),
                TrackerFields.callerKey: Self.trackerFields,
            ])
        }
        let (standing, session, job, forThreads) = found
        var payload: [String: JSONValue] = [
            "standing": .string(standing.rawValue), TrackerFields.callerKey: Self.trackerFields,
        ]
        payload["session"] = session
        if forThreads { payload["for_threads"] = .bool(true) }
        if standing == .foreign, let job,
           let made = dependencies.claudeJobs.job(id: job)?.createdAt,
           dependencies.clock().timeIntervalSince(made) < Self.launchSettles {
            payload["settling"] = .bool(true)
        }
        if standing == .foreign, !forThreads, case let .object(named)? = session, case let .string(id)? = named["id"],
           shared.snapshot()?.agents.contains(where: { $0.id == id }) != true,
           let caller = context.callerIdentity,
           dependencies.clock().timeIntervalSince(Self.started(caller)) < Self.launchSettles {
            payload["settling"] = .bool(true)
        }
        if standing == .outside, !forThreads, shared.settings().monitoringEnabled,
           let caller = context.callerIdentity,
           dependencies.clock().timeIntervalSince(Self.started(caller)) < Self.launchSettles {
            payload["settling"] = .bool(true)
        }
        // A thread's project is not known to the server it shares.
        if standing != .outside, !forThreads, let hall = loadDeskWiring.hall, await !hall.projects.isEmpty,
           let project = try? await queueProject(context) {
            payload["queues"] = QueueWords.told(of: project, in: hall.store).map(JSONValue.string)
        }
        return HelperRouteResponse(type: "caller", payload: payload)
    }

    /// The fields of the tracker's tools this helper knows (task 322): the
    /// server of MCP shows them only when the helper names them.
    static let trackerFields: JSONValue = .array(
        (TrackerFields.known + TrackerFields.briefs + TrackerFields.judges + TrackerFields.reviews
            + TrackerFields.releases + TrackerFields.routines + TrackerFields.releaseSets + TrackerFields.typeFields
            + TrackerFields.ownersWords + TrackerFields.taskFolders + TrackerFields.lineComments
            + TrackerFields.sessionFolders + TrackerFields.waits + TrackerFields.queues + TrackerFields.settings
            + TrackerFields.epicFields + TrackerFields.help + TrackerFields.limitWaits)
            .map(JSONValue.string))

    /// When the process began, from the microseconds its identity holds.
    private static func started(_ process: ProcessIdentity) -> Date {
        Date(timeIntervalSince1970: TimeInterval(process.startTime) / 1_000_000)
    }

    /// Asked only for a caller inside one of the owner's own sessions, and the
    /// window is told which: the plaque names it, the answer «for this session»
    /// is kept by it, and the journal says who ran what.
    func runInApp(_ run: AgentRunRequest, context: RequestContext) async throws -> HelperRouteResponse {
        let session = try await callerSession(context)
        // The bridge judges a session's own commands, and this one goes past it.
        let language = resolvedLanguage()
        let files = SettingsFileGuard(data: places.data, language: { language })
        let line = run.argv.map(DeviceCommandParser.quotedWord).joined(separator: " ")
        if let words = files.refusal(command: line, cwd: run.cwd) { throw SettingsFileRefusal(words: words) }
        let found = try await callWindow("run", arguments: [
            "argv": .array(run.argv.map(JSONValue.string)),
            "cwd": .string(run.cwd),
            "reason": .string(run.reason),
            "session": session,
        ])
        return HelperRouteResponse(type: "run_started", payload: found)
    }

    /// `describe_run` and `stop_run`, which differ only in what the window does.
    /// The session goes with them so that the window can keep one session's
    /// runs from another's: a run id is not a secret, and stopping someone
    /// else's build is not a thing to lend.
    func askAboutRun(
        _ call: String,
        runID: String,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        let session = try await callerSession(context)
        let found = try await callWindow(call, arguments: [
            "run_id": .string(runID),
            "session": session,
        ])
        return HelperRouteResponse(type: "run_facts", payload: found)
    }

    /// The window's answer with only the keys its call promises the agent.
    /// The helper keeps that contract itself rather than trust the window
    /// with it: a key the window adds by mistake — a path of the owner's,
    /// another session's run — never reaches the agent. A key added on
    /// purpose is added here as well, and in the skill.
    func callWindow(
        _ name: String,
        arguments: [String: JSONValue],
        timeout: Duration? = nil
    ) async throws -> [String: JSONValue] {
        guard let socket else { throw LiveHelperDaemonError.stageUnavailable }
        let found = try await socket.appCalls.call(name, arguments: arguments, timeout: timeout)
        let promised = Self.answerKeys[name] ?? []
        return found.filter { promised.contains($0.key) }
    }

    /// What each call to the window answers the agent with, as the skill
    /// teaches it.
    private static let answerKeys: [String: Set<String>] = [
        "capture": ["path", "width", "height", "taken_at", "app_started", "app_build"],
        "describe_app": ["pid", "started_at", "build_at", "version"],
        "run": ["run_id", "status"],
        "describe_run": runFactKeys,
        "stop_run": runFactKeys,
        "installed": ["fonts", "editors"],
    ]

    private static let runFactKeys: Set<String> = [
        "run_id", "status", "exit_code", "output_path", "started_at", "ended_at", "message",
    ]

    /// Where the caller stands, with its session as the window is told about
    /// it — for `own` and `foreign` only.
    ///
    /// With monitoring off no cycle runs, and the sessions left in the registry
    /// are the last ones seen before it stopped — perhaps hours old. The helper
    /// does not vouch for what it no longer watches, so every caller stands
    /// outside then; the skill and the README tell agents and the owner so.
    ///
    /// Whether the session is the owner's is read from the row the helper last
    /// published, which `ownershipMarked` drew, and from the list as it is now
    /// against the session's job as its file says it now. The row is the last
    /// cycle's: a spare that has just claimed a job is a row with no job until
    /// the next one, while the window's mark is on the list already. A session
    /// too young to have a row is foreign until it has one.
    ///
    /// Before the first cycle the registry is empty because nothing was looked
    /// at yet, and a caller in a foreign session would be taken for one in
    /// none: on 2026-10-20 one was answered `describe_app` in those seconds.
    /// Until then the helper says it is still starting (`stageUnavailable`).
    nonisolated func standing(of context: RequestContext) async throws -> (CallerStanding, JSONValue?) {
        let (standing, session, _, _) = try await standingWithJob(of: context)
        return (standing, session)
    }

    /// `standing(of:)` with the job the caller's session runs, for the answer
    /// that says whether it is settling, and whether the caller is under
    /// Codex's shared server.
    ///
    /// Such a caller with a thread named that no window shows stands in a
    /// foreign session: the thread is a session, just not one of the owner's.
    ///
    /// Outside this actor: it reads only what is kept under locks and the
    /// scans' own actor, and the load desk asks it with a wrapper waiting
    /// (`LiveHelperDaemon+LoadDesk.swift`).
    nonisolated func standingWithJob(
        of context: RequestContext
    ) async throws -> (CallerStanding, JSONValue?, String?, Bool) {
        guard shared.settings().monitoringEnabled else { return (.outside, nil, nil, false) }
        guard sessionRegistry.hasCycled else { throw LiveHelperDaemonError.stageUnavailable }
        guard let (place, processes) = try await placeOfCaller(context) else {
            return (.outside, nil, nil, false)
        }
        let session: TrackedAgentSession
        switch place {
        case .nowhere:
            return (.outside, nil, nil, false)
        case .unsettled:
            throw LiveHelperDaemonError.sessionUnsettled
        case .threadServer:
            return (context.thread == nil ? .outside : .foreign, nil, nil, true)
        case let .session(found):
            session = found
        }
        let row = shared.snapshot()?.agents.first { $0.id == session.id }
        let job = dependencies.sessionFiles.metadata(for: session.rootIdentity, vendor: session.vendor)?.jobID
            ?? row?.jobId
        let own = isOwn(session)
        // The folder as the snapshot writes it, so the window finds the same
        // row by it and the user name stays off the wire.
        let folder = sessionRegistry.sessionsAndShape().shape.folder(of: session.rootIdentity, among: processes).map {
            Self.homeRelative($0, home: FileManager.default.homeDirectoryForCurrentUser.path)
        }
        return (own ? .own : .foreign, .object([
            "id": .string(session.id),
            "name": session.name.map(JSONValue.string) ?? .null,
            "cwd": folder.map(JSONValue.string) ?? .null,
            "vendor": .string(session.vendor.rawValue),
        ]), job, false)
    }

    /// The session a run route is asked from, or the refusal that ends the
    /// route before the window hears of it: a caller outside every session is
    /// lent nothing, and neither is one in a foreign session.
    func callerSession(_ context: RequestContext) async throws -> JSONValue {
        switch try await standing(of: context) {
        case let (.own, session?): session
        case (.foreign, _): throw AppCallFailure.foreignSession
        default: throw AppCallFailure.notAnAgentSession
        }
    }

    /// The caller as `describe_app` takes it: a program in no session may ask
    /// which build runs, one in a foreign session may not.
    private func callerOutsideOrOwn(_ context: RequestContext) async throws -> JSONValue {
        switch try await standing(of: context) {
        case let (.own, session?):
            .object(["standing": .string("own"), "session": session])
        case (.foreign, _):
            throw AppCallFailure.foreignSession
        default:
            .object(["standing": .string("outside")])
        }
    }

    /// Where the caller stands among the tracked sessions, with the process
    /// table it was found in, or nothing for a caller the kernel would not
    /// name.
    ///
    /// The sessions and the shape are the last cycle's, and the process table
    /// is read now: an agent's script is often younger than five seconds, and a
    /// table from the last cycle would not hold it at all. An agent that the
    /// last cycle did not see stops the climb (`CallerSession.Place.unsettled`),
    /// and the routes say, as before the first cycle, ask again in a moment
    /// (`sessionUnsettled`).
    nonisolated func placeOfCaller(
        _ context: RequestContext
    ) async throws -> (CallerSession.Place, [ProcessSnapshot])? {
        guard let caller = context.callerIdentity else { return nil }
        // A scan reads every process on the machine, so it leaves the actor the
        // way the adb conversations do, and callers that come together share
        // one: a burst of them once parked the whole pool on the provider's
        // lock (`FreshScans`).
        let processes = try await processScans.fresh()
        let (sessions, shape, seen) = sessionRegistry.sessionsShapeAndSeen()
        let place = CallerSession.place(
            caller: caller, thread: context.thread, in: processes, sessions: sessions, shape: shape,
            judged: seen
        )
        return (place, processes)
    }

    /// Whether the caller may move one of the owner's locks: the window, known
    /// by the app's binary, and no one else — by the owner's choice of
    /// 2026-10-20, «Только окно». A program in no session the helper knows of
    /// is not thereby the owner's: the registry is empty after a restart with
    /// monitoring off, a process the kernel reparented has left its session,
    /// and what the window runs for an agent (`run_in_app`) is the window's
    /// child. A caller the kernel would not name is refused too; only a
    /// request from inside the helper (`.inProcess`, made by tests) passes
    /// without a name. Until 2026-10-21 every nameless caller passed, on the
    /// belief that the socket names each peer it accepts: it answers one it
    /// cannot name as well.
    nonisolated func passesOwnersLocks(_ context: RequestContext) async throws -> Bool {
        if context.isInProcess { return true }
        guard let caller = context.callerIdentity else { return false }
        guard let window = dependencies.windowExecutable else { return false }
        let processes = try await processScans.fresh()
        return processes.first { $0.identity == caller }?.resolvedExecutablePath == window
    }

    /// Refuses a route that is the window's alone. The settings of the file a
    /// session changes with `set_setting`, on the owner's words; those under
    /// the owner's lock, Telegram's token and its chat only the owner does.
    /// The policies are the first lock on `run_in_app` and `capture_screen`,
    /// and a process they gate could otherwise open them with one call;
    /// `agents.watch` off closes every run route.
    func requireWindow(_ context: RequestContext) async throws {
        guard try await passesOwnersLocks(context) else { throw LiveHelperDaemonError.ownerOnlySetting }
    }
}
