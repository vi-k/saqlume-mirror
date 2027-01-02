import Foundation

/// The MCP server `saqlume-mcp` runs over stdio: Saqlume's agent routes as
/// tools, for the sessions the owner made Saqlume's.
///
/// Which session the server runs in is the helper's to say, by
/// `describe_caller`: it is asked on `initialize`, and again every `poll`
/// once the client said it is ready, because the owner may make the session
/// Saqlume's, or not, while it runs. An own session gets the instructions and
/// all sixteen tools; a foreign one the eleven every session gets — the three
/// lease tools, the six tracker tools, `set_summary` and `ready_to_end` — with their
/// paragraphs; one outside every session gets neither, and the list changes
/// when the owner's word does. A helper that has not answered yet says
/// nothing about the session, and the server lists what every session it
/// can place is listed — the lease, the tracker and the summary — until it
/// does: on 2026-11-18 the helper stood for two minutes while a session of
/// the owner's started, and an empty list kept `set_summary` from it for its
/// whole turn.
/// So is a caller the helper says stands outside but is settling — one it
/// has not placed yet: on 2026-11-25 a session the window opened again on a
/// new CLI was told outside for 29 seconds, listed nothing, and its first
/// `set_summary` failed as a tool that is not there.
/// A call is passed to the helper whatever the server
/// thinks of the session — the helper decides, and its refusal comes back as
/// the tool's error. See `docs/records/2026-10-19-own-sessions-design.md`.
///
/// A server Codex starts for its threads is the one exception: the helper says
/// it speaks `for_threads`, it lists the tools whatever the standing, and each
/// call passes on the thread Codex names in `_meta.threadId`. See
/// `docs/records/2026-10-22-own-codex-session-design.md`.
///
/// The fields of the tracker's tools task 322 brought (`TrackerFields`) are
/// shown and passed only while the helper names them in its answer: a helper
/// older than them refuses every call that carries a key it does not know.
/// When that changes, the list does too.
///
/// Requests are handled side by side: a capture waiting two minutes for the
/// owner must not hold a `ping` behind it.
public actor MCPServer {
    /// The revisions of MCP this server speaks, newest first.
    static let revisions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    /// How long `describe_caller` is waited for. The client waits for the
    /// answer to `initialize` before the session goes on, and a helper that
    /// is not there must not hold it.
    static let callerPatience: Duration = .seconds(2)

    /// How a session the helper calls settling — a background job just made,
    /// which may be the window's launch not marked yet, or a caller just
    /// started in no session yet, such as a spare that has just taken a
    /// job — is waited for on
    /// `initialize`: asked again after each pause, eight times, two seconds
    /// in all. The instructions go only with the answer to `initialize`.
    static let settlePause: Duration = .milliseconds(250)
    static let settlePauses = 8

    /// How often a settling session is asked about once `initialize` is
    /// answered: the window's mark may come later than two seconds.
    static let settlingPoll: Duration = .seconds(1)

    private let helper: any HelperLine
    private let clock: any MCPClock
    public nonisolated let pollInterval: Duration
    private var own = false
    private var foreign = false
    private var forThreads = false
    /// The client says it is Codex (`clientInfo` of `initialize`): known from
    /// the first word, before the helper has told a server of Codex's threads
    /// from any other caller.
    private var forCodex = false
    private var settling = false
    /// The helper has said nothing yet: it did not answer `initialize`, nor
    /// any poll since.
    private var unheard = false
    /// The helper named the fields of task 322 (`TrackerFields`) when it
    /// last answered `describe_caller`: they are shown and passed only then.
    private var fieldsKnown = false
    /// The helper named the second group, of task 388 (`TrackerFields.briefs`).
    private var briefsKnown = false
    /// And the third, of task 389 (`TrackerFields.judges`).
    private var judgesKnown = false
    /// And the fourth, of task 390 (`TrackerFields.reviews`): the app runs
    /// the reviews.
    private var reviewsKnown = false
    /// And the fifth, of task 419 (`TrackerFields.releases`): a session's
    /// releases.
    private var releasesKnown = false
    /// And the sixth, of task 426 (`TrackerFields.routines`): routines by
    /// key.
    private var routinesKnown = false
    /// And the seventh, of task 420 (`TrackerFields.releaseSets`): a task in
    /// several releases.
    private var releaseSetsKnown = false
    /// And the eighth, of task 425 (`TrackerFields.typeFields`): the fields
    /// of a task's type.
    private var typeFieldsKnown = false
    /// And the ninth, of task 447 (`TrackerFields.ownersWords`): the owner's
    /// words the feed does not show.
    private var ownersWordsKnown = false
    /// And the tenth, of task 452 (`TrackerFields.taskFolders`): the working
    /// copy of a task.
    private var taskFoldersKnown = false
    /// And the eleventh, of task 382 (`TrackerFields.lineComments`): the
    /// owner's comments on the changes.
    private var lineCommentsKnown = false
    /// And the twelfth, of task 453 (`TrackerFields.sessionFolders`): the
    /// working copy of a session.
    private var sessionFoldersKnown = false
    /// And the thirteenth, of task 529 (`TrackerFields.waits`): what a
    /// session waits for.
    private var waitsKnown = false
    /// And the fourteenth, of task 543 (`TrackerFields.queues`): the
    /// project's queues.
    private var queuesKnown = false
    /// And the fifteenth, of task 558 (`TrackerFields.settings`): Saqlume's
    /// settings.
    private var settingsKnown = false
    /// And the sixteenth, of task 492 (`TrackerFields.epicFields`): the
    /// fields of an epic.
    private var epicFieldsKnown = false
    /// And the seventeenth, of task 624 (`TrackerFields.help`): the help on
    /// Saqlume.
    private var helpKnown = false
    /// And the eighteenth, of task 666 (`TrackerFields.limitWaits`): a wait
    /// for the limit's reset.
    private var limitWaitsKnown = false
    /// What the helper says of the queues of the session's project.
    private var queues: String?
    private var initialized = false

    /// The question `initialize` asked, until it is answered: a `tools/list`
    /// that arrives meanwhile waits for it rather than listing for a session
    /// whose standing is not known yet.
    private var learning: Task<Void, Never>?

    /// Whether `initialize` has learned where the session stands.
    private var learned = false

    init(helper: any HelperLine, clock: any MCPClock = ContinuousMCPClock(), poll: Duration = .seconds(30)) {
        self.helper = helper
        self.clock = clock
        pollInterval = poll
    }

    /// The server over the helper's socket at `socketURL`.
    public init(socketURL: URL) {
        self.init(helper: UnixSocketHelperLine(socketURL: socketURL))
    }

    /// What the server writes for one line read: the answer to a request,
    /// nothing for a notification.
    public func handle(_ line: Data) async -> [Data] {
        let message: MCPMessage
        do {
            message = try MCPFrame.read(line)
        } catch {
            switch error {
            case .parse:
                return [MCPFrame.error(id: .null, code: MCPFrame.parseError, message: "Parse error")]
            case let .invalidRequest(id):
                return [MCPFrame.error(id: id, code: MCPFrame.invalidRequest, message: "Invalid request")]
            }
        }
        switch message {
        case .response:
            return []
        case let .notification(method, _):
            if method == "notifications/initialized" { initialized = true }
            return []
        case let .request(id, method, params):
            return [await answer(id: id, method: method, params: params)]
        }
    }

    /// Asks the helper again where the session stands, and says so when the
    /// tools change. Nothing before the client is ready, and nothing when the
    /// helper does not answer: a helper restarting is not the owner changing
    /// their mind.
    public func poll() async -> [Data] {
        guard initialized, let heard = await callerStanding() else { return [] }
        let showed = shownTools
        settling = heard.settling
        unheard = false
        (own, forThreads, foreign) = (heard.own, heard.forThreads, heard.foreign)
        fieldsKnown = heard.fieldsKnown
        briefsKnown = heard.briefsKnown
        judgesKnown = heard.judgesKnown
        reviewsKnown = heard.reviewsKnown
        releasesKnown = heard.releasesKnown
        routinesKnown = heard.routinesKnown
        releaseSetsKnown = heard.releaseSetsKnown
        typeFieldsKnown = heard.typeFieldsKnown
        ownersWordsKnown = heard.ownersWordsKnown
        taskFoldersKnown = heard.taskFoldersKnown
        lineCommentsKnown = heard.lineCommentsKnown
        sessionFoldersKnown = heard.sessionFoldersKnown
        waitsKnown = heard.waitsKnown
        queuesKnown = heard.queuesKnown
        settingsKnown = heard.settingsKnown
        epicFieldsKnown = heard.epicFieldsKnown
        helpKnown = heard.helpKnown
        limitWaitsKnown = heard.limitWaitsKnown
        guard shownTools != showed else { return [] }
        return [MCPFrame.notification("notifications/tools/list_changed")]
    }

    /// How long to sleep before the next `poll`: a second while the helper
    /// has not said where the session stands or says it is settling, and
    /// until `initialize` has learned what it says.
    ///
    /// The loop takes its first sleep as the process starts, before the
    /// client's `initialize`: told the half-minute then, a server whose
    /// session was settling slept it out whatever `initialize` learned. On
    /// 2026-11-25 the helper placed the session four seconds after its server
    /// started, and the server said so 32 seconds after.
    public func nextPoll() -> Duration {
        !learned || unheard || (settling && !own) ? Self.settlingPoll : pollInterval
    }

    /// What the session is listed: everything to an own session or a Codex
    /// thread server, the lease, the tracker and the summary to a foreign
    /// session and to one the helper has not placed yet or says is settling,
    /// nothing to a caller outside every session.
    private var shownTools: [JSONValue] {
        let tools: [JSONValue]
        if own || forThreads {
            tools = SaqlumeTools.list
        } else {
            tools = foreign || unheard || settling ? SaqlumeTools.leaseList : []
        }
        let reviewed = reviewsKnown ? tools : SaqlumeTools.beforeAppReviews(tools)
        let shown = fieldsKnown ? reviewed : SaqlumeTools.withoutTrackerFields(reviewed)
        let briefed = briefsKnown ? shown : SaqlumeTools.withoutBriefFields(shown)
        let judged = judgesKnown ? briefed : SaqlumeTools.withoutJudgeFields(briefed)
        let released = releasesKnown ? judged : SaqlumeTools.withoutReleaseFields(judged)
        let sets = releaseSetsKnown && releasesKnown ? released : SaqlumeTools.withoutReleaseSetFields(released)
        let keyed = routinesKnown ? sets : SaqlumeTools.beforeRoutineKeys(sets)
        let typed = typeFieldsKnown ? keyed : SaqlumeTools.withoutTypeFields(keyed)
        let worded = ownersWordsKnown ? typed : SaqlumeTools.withoutOwnersWords(typed)
        let copied = taskFoldersKnown ? worded : SaqlumeTools.withoutTaskFolders(worded)
        let commented = lineCommentsKnown ? copied : SaqlumeTools.withoutLineComments(copied)
        let placed = sessionFoldersKnown ? commented : SaqlumeTools.withoutSessionFolders(commented)
        let waited = waitsKnown ? placed : SaqlumeTools.withoutWaits(placed)
        let limited = limitWaitsKnown ? waited : SaqlumeTools.withoutLimitWaits(waited)
        let queued = queuesKnown ? limited : SaqlumeTools.withoutQueues(limited)
        let set = settingsKnown ? queued : SaqlumeTools.withoutSettings(queued)
        let last = epicFieldsKnown ? set : SaqlumeTools.withoutEpicFields(set)
        return helpIsTool && hasHelp ? last + [SaqlumeTools.helpTool] : last
    }

    /// Whether there is a help on Saqlume to read (task 624). A helper that has
    /// not answered yet is most likely the one that published this server.
    private var hasHelp: Bool { helpKnown || unheard }

    /// Whether the session is told of the help as a tool rather than as a
    /// resource. Claude Code reads a resource without asking its user, and
    /// asks before any tool of a server's; so it is listed no tool of the
    /// help, which would be a second door, and the one that asks. Codex asks
    /// for neither when the tool is marked as one that only reads, and names
    /// the thread in a tool's call alone.
    ///
    /// By the client's own name, not by the helper's word alone: Codex reads
    /// the instructions and the tools once, and a shared server of Codex's
    /// younger than the helper's last cycle is not known for one yet.
    ///
    /// The resource is answered to whoever reads it, told of it or not: what a
    /// session was told once stays true to its end.
    private var helpIsTool: Bool { forCodex || forThreads }

    private func answer(id: JSONValue, method: String, params: [String: JSONValue]) async -> Data {
        switch method {
        case "initialize":
            return MCPFrame.result(id: id, await initialize(params))
        case "ping":
            return MCPFrame.result(id: id, [:])
        case "tools/list":
            await learning?.value
            return MCPFrame.result(id: id, ["tools": .array(shownTools)])
        case "resources/list" where hasHelp:
            return MCPFrame.result(id: id, ["resources": .array([SaqlumeTools.helpResource])])
        case "resources/templates/list" where hasHelp:
            return MCPFrame.result(id: id, ["resourceTemplates": .array([SaqlumeTools.helpTemplate])])
        case "resources/read" where hasHelp:
            return await readHelp(id: id, params)
        case "tools/call":
            guard case let .string(called)? = params["name"],
                  case let name = SaqlumeTools.formerNames[called] ?? called,
                  SaqlumeTools.allNames.contains(name)
            else {
                return MCPFrame.error(id: id, code: MCPFrame.invalidParams, message: "Unknown tool")
            }
            let given: [String: JSONValue]
            switch params["arguments"] {
            case nil, .null?: given = [:]
            case let .object(object)?: given = object
            default:
                return MCPFrame.error(id: id, code: MCPFrame.invalidParams, message: "Arguments must be an object")
            }
            // A move that keeps the task in its other releases goes to a
            // helper that knows it, or nowhere (task 420): an older one
            // would take the task out of its first release instead.
            if !(releaseSetsKnown && releasesKnown),
               TrackerFields.releaseSetFields.contains(where: { $0.value.contains(name) && given[$0.key] != nil }) {
                return MCPFrame.result(
                    id: id,
                    failure(
                        "tracker_fields_unsupported",
                        "The helper running now does not know from and add of move_task: it would take the "
                            + "task out of its release. Ask the owner to restart Saqlume's helper, then call again."))
            }
            // A helper that knows no fields of a type knows no route to set
            // them (task 425).
            if !typeFieldsKnown, name == "set_fields" {
                return MCPFrame.result(
                    id: id,
                    failure(
                        "tracker_fields_unsupported",
                        "The helper running now does not know the fields of a task's type. Ask the owner to "
                            + "restart Saqlume's helper, then call again."))
            }
            // Nor one that knows no fields of an epic, a call that names one
            // (task 492).
            if !epicFieldsKnown, name == "set_fields", given["epic"] != nil {
                return MCPFrame.result(
                    id: id,
                    failure(
                        "tracker_fields_unsupported",
                        "The helper running now does not know the fields of an epic. Ask the owner to restart "
                            + "Saqlume's helper, then call again."))
            }
            // Nor one that keeps no comments on the changes, a route to answer
            // them (task 382).
            if !lineCommentsKnown, name == "answer_comments" {
                return MCPFrame.result(
                    id: id,
                    failure(
                        "tracker_fields_unsupported",
                        "The helper running now does not know the owner's comments on the changes. Ask the owner "
                            + "to restart Saqlume's helper, then call again."))
            }
            // Nor one that keeps no queues of projects (task 543).
            if !queuesKnown, SaqlumeTools.queueNames.contains(name) {
                return MCPFrame.result(
                    id: id,
                    failure(
                        "queues_unsupported",
                        "The helper running now does not know the project's queues. Ask the owner to restart "
                            + "Saqlume's helper, then call again."))
            }
            // Nor one that keeps no settings a session may read (task 558).
            if !settingsKnown, SaqlumeTools.settingNames.contains(name) {
                return MCPFrame.result(
                    id: id,
                    failure(
                        "settings_unsupported",
                        "The helper running now does not know saqlume's settings. Ask the owner to restart "
                            + "saqlume's helper, then call again."))
            }
            var arguments = SaqlumeTools.releaseArguments(
                of: name,
                SaqlumeTools.briefArguments(
                    of: name,
                    SaqlumeTools.trackerArguments(of: name, SaqlumeTools.arguments(of: name, given), known: fieldsKnown),
                    known: briefsKnown, judgesKnown: judgesKnown, reviewsKnown: reviewsKnown),
                known: releasesKnown)
            arguments = SaqlumeTools.typeFieldArguments(of: name, arguments, known: typeFieldsKnown)
            arguments = SaqlumeTools.ownersWordsArguments(of: name, arguments, known: ownersWordsKnown)
            arguments = SaqlumeTools.taskFolderArguments(of: name, arguments, known: taskFoldersKnown)
            arguments = SaqlumeTools.sessionFolderArguments(of: name, arguments, known: sessionFoldersKnown)
            arguments = SaqlumeTools.waitArguments(of: name, arguments, known: waitsKnown, limitKnown: limitWaitsKnown)
            if forThreads || forCodex && name == SaqlumeTools.helpName, case let .object(meta)? = params["_meta"],
               case let .string(thread)? = meta["threadId"] {
                arguments["thread"] = .string(thread)
            }
            return MCPFrame.result(id: id, await call(name, arguments))
        default:
            return MCPFrame.error(id: id, code: MCPFrame.methodNotFound, message: "Method not found")
        }
    }

    private func initialize(_ params: [String: JSONValue]) async -> [String: JSONValue] {
        if case let .object(client)? = params["clientInfo"] {
            forCodex = client["name"] == .string(SaqlumeTools.codexClient)
        }
        let learning = Task { await self.learnStanding() }
        self.learning = learning
        await learning.value
        learned = true
        let asked = if case let .string(revision)? = params["protocolVersion"] { revision } else { "" }
        var capabilities: [String: JSONValue] = ["tools": .object(["listChanged": .bool(true)])]
        if hasHelp, !helpIsTool { capabilities["resources"] = .object([:]) }
        var result: [String: JSONValue] = [
            "protocolVersion": .string(Self.revisions.contains(asked) ? asked : Self.revisions[0]),
            "capabilities": .object(capabilities),
            "serverInfo": .object([
                "name": .string("saqlume"),
                "version": .string("\(SaqlumeCore.protocolVersion)"),
            ]),
        ]
        if own {
            result["instructions"] = .string(SaqlumeTools.instructions)
        } else if forThreads {
            result["instructions"] = .string(SaqlumeTools.threadInstructions)
        } else if foreign || unheard || settling {
            result["instructions"] = .string(SaqlumeTools.foreignInstructions)
        }
        // An older helper has no such tools to tell of.
        if !settingsKnown, case let .string(told)? = result["instructions"] {
            result["instructions"] = .string(told.replacingOccurrences(of: SaqlumeTools.settingsInstructions, with: ""))
        }
        if hasHelp, case let .string(told)? = result["instructions"] {
            let help = if helpIsTool {
                SaqlumeTools.threadHelpInstructions
            } else if own || settling || unheard {
                SaqlumeTools.ownHelpInstructions
            } else {
                SaqlumeTools.foreignHelpInstructions
            }
            result["instructions"] = .string(told + "\n\n" + help)
        }
        // Past the limit of the rest: only a project that has queues is told,
        // and the instructions outlive a compaction (task 543).
        if let queues, !forThreads, case let .string(told)? = result["instructions"] {
            result["instructions"] = .string(told + "\n\n" + queues)
        }
        return result
    }

    /// Where the session stands, waited for while the helper says it
    /// settles; a helper that stops answering ends the wait with what it said
    /// last.
    private func learnStanding() async {
        var heard = await callerStanding()
        var pauses = 0
        while let standing = heard, standing.settling, !standing.own, pauses < Self.settlePauses {
            try? await clock.sleep(for: Self.settlePause)
            pauses += 1
            guard let next = await callerStanding() else { break }
            heard = next
        }
        unheard = heard == nil
        own = heard?.own ?? false
        forThreads = heard?.forThreads ?? false
        foreign = heard?.foreign ?? false
        settling = heard?.settling ?? false
        fieldsKnown = heard?.fieldsKnown ?? false
        briefsKnown = heard?.briefsKnown ?? false
        judgesKnown = heard?.judgesKnown ?? false
        reviewsKnown = heard?.reviewsKnown ?? false
        releasesKnown = heard?.releasesKnown ?? false
        routinesKnown = heard?.routinesKnown ?? false
        releaseSetsKnown = heard?.releaseSetsKnown ?? false
        typeFieldsKnown = heard?.typeFieldsKnown ?? false
        ownersWordsKnown = heard?.ownersWordsKnown ?? false
        taskFoldersKnown = heard?.taskFoldersKnown ?? false
        lineCommentsKnown = heard?.lineCommentsKnown ?? false
        sessionFoldersKnown = heard?.sessionFoldersKnown ?? false
        waitsKnown = heard?.waitsKnown ?? false
        queuesKnown = heard?.queuesKnown ?? false
        settingsKnown = heard?.settingsKnown ?? false
        epicFieldsKnown = heard?.epicFieldsKnown ?? false
        helpKnown = heard?.helpKnown ?? false
        limitWaitsKnown = heard?.limitWaitsKnown ?? false
        queues = heard?.queues
    }

    /// Whether the helper says the caller is in an own session, whether it
    /// may become one any moment, whether it speaks for Codex's threads and
    /// whether it knows the fields of task 322, or nothing when it says
    /// nothing in time.
    private func callerStanding() async -> (
        own: Bool, settling: Bool, forThreads: Bool, foreign: Bool, fieldsKnown: Bool, briefsKnown: Bool,
        judgesKnown: Bool, reviewsKnown: Bool, releasesKnown: Bool, routinesKnown: Bool, releaseSetsKnown: Bool,
        typeFieldsKnown: Bool, ownersWordsKnown: Bool, taskFoldersKnown: Bool,
        lineCommentsKnown: Bool, sessionFoldersKnown: Bool, waitsKnown: Bool, queuesKnown: Bool,
        settingsKnown: Bool, epicFieldsKnown: Bool, helpKnown: Bool, limitWaitsKnown: Bool, queues: String?
    )? {
        guard let answer = try? await ask("describe_caller", [:], patience: Self.callerPatience),
              case let .object(caller) = answer else { return nil }
        var named: Set<String> = []
        if case let .array(fields)? = caller[TrackerFields.callerKey] {
            for case let .string(field) in fields { named.insert(field) }
        }
        return (
            caller["standing"] == .string("own"),
            caller["settling"] == .bool(true),
            caller["for_threads"] == .bool(true),
            caller["standing"] == .string("foreign"),
            named.isSuperset(of: TrackerFields.known),
            named.isSuperset(of: TrackerFields.briefs),
            named.isSuperset(of: TrackerFields.judges),
            named.isSuperset(of: TrackerFields.reviews),
            named.isSuperset(of: TrackerFields.releases),
            named.isSuperset(of: TrackerFields.routines),
            named.isSuperset(of: TrackerFields.releaseSets),
            named.isSuperset(of: TrackerFields.typeFields),
            named.isSuperset(of: TrackerFields.ownersWords),
            named.isSuperset(of: TrackerFields.taskFolders),
            named.isSuperset(of: TrackerFields.lineComments),
            named.isSuperset(of: TrackerFields.sessionFolders),
            named.isSuperset(of: TrackerFields.waits),
            named.isSuperset(of: TrackerFields.queues),
            named.isSuperset(of: TrackerFields.settings),
            named.isSuperset(of: TrackerFields.epicFields),
            named.isSuperset(of: TrackerFields.help),
            named.isSuperset(of: TrackerFields.limitWaits),
            { if case let .string(told)? = caller["queues"] { told } else { nil } }()
        )
    }

    /// `saqlume://help` is the overview, `saqlume://help/<key>` a topic.
    private func readHelp(id: JSONValue, _ params: [String: JSONValue]) async -> Data {
        guard case let .string(uri)? = params["uri"], let topic = SaqlumeTools.helpTopic(of: uri) else {
            return MCPFrame.error(
                id: id, code: MCPFrame.resourceNotFound,
                message: "No such resource. \(SaqlumeTools.helpAddress) is the help on saqlume.")
        }
        do {
            let answer = try await ask(
                SaqlumeTools.helpName, ["topic": .string(topic)], patience: SaqlumeTools.patience(of: SaqlumeTools.helpName))
            return MCPFrame.result(id: id, ["contents": .array([.object([
                "uri": .string(uri), "mimeType": .string("text/markdown"), "text": .string(Self.helpText(answer) ?? ""),
            ])])])
        } catch let refusal as HelperRefusal {
            return MCPFrame.error(
                id: id, code: refusal.code == "help_no_topic" ? MCPFrame.resourceNotFound : MCPFrame.internalError,
                message: refusal.message)
        } catch let trouble as HelperLineError {
            return MCPFrame.error(id: id, code: MCPFrame.internalError, message: trouble.message)
        } catch {
            return MCPFrame.error(id: id, code: MCPFrame.internalError, message: String(describing: error))
        }
    }

    private static func helpText(_ answer: JSONValue) -> String? {
        guard case let .object(said) = answer, case let .string(text)? = said["text"] else { return nil }
        return text
    }

    private func call(_ tool: String, _ arguments: [String: JSONValue]) async -> [String: JSONValue] {
        do {
            let answer = try await ask(tool, arguments, patience: SaqlumeTools.patience(of: tool))
            if tool == "capture_screen" { return picture(answer) }
            if tool == SaqlumeTools.helpName, let told = Self.helpText(answer) { return text(told) }
            return text(
                prettyJSON(
                    Self.withLead(
                        answer, tool: tool, arguments: arguments, releaseSets: releaseSetsKnown && releasesKnown)))
        } catch let refusal as HelperRefusal {
            // A helper older than the queue of heavy runs does not know its
            // route: to the agent that is a saqlume with no queue (task 149,
            // R9). Another tool's unknown route stays what it was.
            if tool == "set_landing", refusal.code == "unknown_request" {
                return failure(
                    "queues_unsupported",
                    "The helper running now does not know how branches are landed. Ask the owner to restart "
                        + "Saqlume's helper, then call again.")
            }
            if tool == "show_queue", refusal.code == "unknown_request" {
                return failure(
                    "queues_unsupported",
                    "The helper running now shows no queues of other programs. Ask the owner to restart Saqlume's "
                        + "helper, then call again.")
            }
            if tool == "describe_load", refusal.code == "unknown_request" {
                return failure("no_load_queue", "this saqlume has no queue of heavy runs")
            }
            return failure(refusal.code, refusal.message)
        } catch let trouble as HelperLineError {
            return failure(trouble.code, trouble.message)
        } catch {
            return failure("helper_unreachable", String(describing: error))
        }
    }

    /// An open epic's answer with how its lead works (`SaqlumeTools.leadInstructions`).
    /// Said here, by the server whose instructions promise it, and not by the
    /// helper: a helper running on after the app was replaced publishes the
    /// new server and answers as before, and the new instructions no longer
    /// carry the lead's rules (task 56). An archived epic is led by nobody.
    /// An open release's answer gets the rules of a release's lead
    /// (`SaqlumeTools.releaseLeadInstructions`), not the epic's; none while
    /// releases are off (`releases_off`), when take_release refuses it.
    static func withLead(
        _ answer: JSONValue, tool: String, arguments: [String: JSONValue], releaseSets: Bool = true
    ) -> JSONValue {
        guard tool == "describe_tracker", case var .object(item) = answer,
              item["tasks"] != nil, item["archived"] != .bool(true) else { return answer }
        if arguments["epic"] != nil {
            item["lead"] = .string(SaqlumeTools.leadInstructions)
        } else if arguments["release"] != nil, item["releases_off"] != .bool(true) {
            item["lead"] = .string(
                releaseSets ? SaqlumeTools.releaseLeadInstructions : SaqlumeTools.releaseLeadInstructionsBeforeSets)
        } else {
            return answer
        }
        return .object(item)
    }

    /// The largest picture sent as an image: 3.5 MiB, whose base64 stays under
    /// the 5 MB the model's API takes. An image over it is refused, and with it
    /// the agent's whole turn. The owner's choice of 2026-10-21.
    static let largestPictureShown = 3_670_016

    /// The picture itself, read from where the window saved it, and the path
    /// for an agent that wants to keep it; past `largestPictureShown`, the path
    /// alone and how to take a smaller one.
    private func picture(_ answer: JSONValue) -> [String: JSONValue] {
        guard case let .object(captured) = answer, case let .string(path)? = captured["path"] else {
            return failure("capture_failed", "the window answered without a picture")
        }
        guard let png = FileManager.default.contents(atPath: path) else {
            return failure("capture_failed", "the picture at \(path) could not be read")
        }
        guard png.count <= Self.largestPictureShown else {
            let size = String(format: "%.1f MB", Double(png.count) / 1_048_576)
            return text(
                "saved: \(path) — \(size), too large to show here: the model refuses an image "
                    + "over 5 MB. Take it again with scale 1, or of one window (app)."
            )
        }
        return ["content": .array([
            .object([
                "type": .string("image"),
                "data": .string(png.base64EncodedString()),
                "mimeType": .string("image/png"),
            ]),
            .object(["type": .string("text"), "text": .string("saved: \(path)")]),
        ])]
    }

    private func text(_ text: String) -> [String: JSONValue] {
        ["content": .array([.object(["type": .string("text"), "text": .string(text)])])]
    }

    private func failure(_ code: String, _ message: String) -> [String: JSONValue] {
        let said = [code + ":", message, SaqlumeTools.advice(for: code)].compactMap { $0 }
        var result = text(said.joined(separator: " "))
        result["isError"] = .bool(true)
        return result
    }

    private func prettyJSON(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// The helper's answer, or `HelperLineError.timedOut` once `patience` has
    /// passed on the server's clock, whichever comes first. The question left
    /// behind is cancelled and not waited for: a blocking socket ends on its
    /// own timeout, which is the same patience.
    private func ask(
        _ route: String,
        _ arguments: [String: JSONValue],
        patience: Duration
    ) async throws -> JSONValue {
        let helper = helper
        let clock = clock
        return try await withCheckedThrowingContinuation { continuation in
            let first = FirstOfTwo(continuation)
            first.keep(Task {
                do {
                    first.settle(.success(try await helper.ask(route, arguments, patience: patience)))
                } catch {
                    first.settle(.failure(error))
                }
            })
            first.keep(Task {
                try? await clock.sleep(for: patience)
                first.settle(.failure(HelperLineError.timedOut(patience)))
            })
        }
    }
}

/// The continuation of `MCPServer.ask`, resumed once by whichever of its two
/// tasks finishes first; the tasks still running then are cancelled.
private final class FirstOfTwo: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<JSONValue, any Error>?
    private var running: [Task<Void, Never>] = []

    init(_ continuation: CheckedContinuation<JSONValue, any Error>) {
        self.continuation = continuation
    }

    /// A task that may still be running once the other settled. One kept
    /// after the settling — it can finish before it is kept — is cancelled
    /// at once.
    func keep(_ task: Task<Void, Never>) {
        let over = lock.withLock {
            guard continuation != nil else { return true }
            running.append(task)
            return false
        }
        if over { task.cancel() }
    }

    func settle(_ result: Result<JSONValue, any Error>) {
        let (resumed, others) = lock.withLock {
            defer { (continuation, running) = (nil, []) }
            return (continuation, running)
        }
        guard let resumed else { return }
        resumed.resume(with: result)
        for task in others { task.cancel() }
    }
}
