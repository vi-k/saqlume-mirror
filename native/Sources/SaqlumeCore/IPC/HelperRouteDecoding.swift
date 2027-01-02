import Foundation

/// Turning wire bytes into a route request. The parsing used to live inside the
/// domain enumeration, which made `Domain` depend on the representation and left
/// `Domain` and `IPC` pointing at each other. The request cases and the handler
/// port stay in the domain; how a JSON payload becomes one of them lives here.

extension HelperRouteKind {

    /// Whether a payload may carry fields this build does not know.
    ///
    /// Adding a field must not break either direction, so state and control routes
    /// ignore what they do not recognise. Where an unexpected field would mean a
    /// misunderstood intent, it is refused instead: the two routes that accept data
    /// and paths from outside, and the three that authorise signals to processes.
    /// The classification is a switch, so a new route cannot be added without
    /// choosing.
    var acceptsUnknownFields: Bool {
        switch self {
        case .hookEvent, .exportDiagnostics, .prepareStop, .confirmStop, .checkStop,
             .prepareForceStop,
             .acknowledgeSession, .setSessionTracking, .setProcessPin,
             .setSleepChoices, .setPanelFold, .setDevicePin, .setFolderPin,
             .setProcessRows, .changeSetting, .settleWindowSettings,
             .setAgentSection, .setSessionSection, .setSectionOrder,
             .setSectionColour,
             .prepareProcessStop, .prepareProcessesStop, .setOwnerTerminal,
             // Eight actions over a device and two questions without fields. A
             // field this build cannot name means the two sides were built
             // apart, and an action is the wrong place to shrug that off.
             .describeAdb, .describeIos, .connectDeviceOverWifi,
             .connectDeviceAtAddress, .forgetAdbAddress, .forgetIosDevice,
             .prepareIosDevice, .pairIosDevice, .disconnectDevice,
             .startAdbServer,
             // Makes a session the owner's, and lends it what Saqlume lends
             // an agent: a field this build cannot name is a misread intent.
             .setSessionOwn,
             // The window is built together with the helper it answers, so a
             // field it cannot name is two sides built apart.
             .appCallDone,
             // An agent's requests, and two of them lend it the owner's
             // application: a field this build cannot name is an intent it
             // would carry out misunderstood.
             .captureScreen, .describeApp, .describeCaller, .runInApp, .describeRun, .stopRun,
             // A lease is a claim on a phone that other sessions must respect,
             // and the guard's answer lets a command through: a field this
             // build cannot name is an intent it would honour misread.
             .takeDevice, .dropDevice, .describeDevices, .setDeviceLease, .dropDeviceLease,
             .seizeDeviceLease, .shutDownDevice, .handOverDeviceLease, .takeLeaseNotice, .checkDeviceCommand, .checkHeavyRun,
             .checkNoTask,
             // Sends a turn back: a field this build cannot name is another question.
             .checkTurnEnd,
             // A field this build cannot name is a note lost or typed twice.
             .grantNoticeTake, .grantNoticeDone, .grantNoticeReturn, .leaveDeviceQueues,
             // A field this build cannot name is another session's stop.
             .endSessionWait,
             // Words the owner reads as the session's own: a field this build
             // cannot name is a word that would go unshown.
             .setSummary,
             // A word the window ends a session on: none of its own.
             .readyToEnd,
             // A question the owner answers for a session, and his answer
             // that the session goes on with: a field this build cannot name
             // is a question or an answer misread.
             .askPicker, .answerPicker, .declinePicker, .askPermission, .answerPermission,
             // A question with one field the window always sends.
             .describeConversation,
             // Paths, and writes into the owner's project: a field this build
             // cannot name is a change it would make misread.
             .trackerList, .trackerTask, .trackerChange, .trackerArchive, .trackerArchivedTask,
             .trackerDirectory,
             .describeTaskChanges, .taskChangesFiles, .keepChangeTexts,
             .sessionComments, .sendSessionComments, .closeSessionComment,
             .trackerArchivedRoutine,
             .trackerAnalytics,
             // The window's word on events it printed or did not: a field
             // this build cannot name is an event told twice or never.
             .trackerEventsSeen, .trackerEventsMissed, .trackerEventsWait,
             // The end of a session, asked for or refused by the owner.
             .trackerEndSession, .keepSession,
             // The owner's presses on a periodic task: a field this build
             // cannot name is a run started or an end announced misread.
             .routineRun, .routineAnnounced, .limitCallsAnnounced, .settingsProblemsAnnounced,
             // And on updates.
             .answerUpdateChecks, .dismissRelease,
             // A press that takes off a lock of the owner's.
             .answerSettingAsk,
             // And on a project's queue.
             .removeQueue, .removeOutsideQueue, .answerQueueProposal,
             // The owner's presses on a review the app runs (task 390).
             .reviewStop, .reviewAgain,
             // The window's taking of a session's notes and giving them back:
             // a field this build cannot name is a note lost or typed twice.
             .trackerNotesTake, .trackerNotesDone, .trackerNotesReturn,
             // Writes into the owner's workflow files and a project's: a
             // field this build cannot name is a file written misread.
             .trackerWorkflow,
             // An agent's read: a field it cannot name is a question misread.
             .describeTracker,
             // An agent's writes into the owner's project: a field this build
             // cannot name is a change it would make misread.
             .postTask, .takeTask, .setTask, .setStage, .addTask, .putFile,
             .takeRelease, .setRelease, .addRelease, .setType, .addEpic, .moveTask, .setRequest, .setTitle, .setFields,
             .offerTask,
             .askOwner, .setQuestion, .answerComments, .setOffer, .postReview, .startReview, .reviewBrief, .judgeBrief, .finishRun,
             .runRoutine,
             .proposeEdit, .setEdit,
             // Numbers the owner reads off the status bar: a field this build
             // cannot name is a bridge built apart from the helper.
             .rateLimits,
             // The window is built with the helper it asks.
             .pollLimits,
             // The owner's hand on the load desk: a stop sends signals, and
             // the window is built with the helper it answers.
             .setLoadHold, .setLoadOrder, .stopLoadRun, .stopRoutineRun, .pauseLoadRun, .routinePauseRun,
             .routineReturnAnswer,
             // An agent's read of the queue: a field it cannot name is a
             // question misread.
             .describeLoad, .setQueue, .setLanding, .showQueue, .describeQueues, .describeSettings, .setSetting,
             .describeHelp:
            false
        case .updateSettings, .queryHistory, .queryHostSeries, .queryIncidents,
             .describeHooks, .installHook, .removeHook, .settleHookFolder,
             .setTelegramToken,
             .beginBinding, .previewDiagnostics, .checkForUpdates, .describeRules,
             .prepareUninstall,
             .removeIntegrations, .shutdownHelper,
             // `saqlume-run` lives in a folder of its own and may outlive a
             // rebuild of the helper (task 148): a newer wrapper's field is
             // passed over, and its run is queued all the same.
             .takeLoadPlace, .takeQueuePlace, .loadPlaceLocked, .loadPlaceMissed, .loadPlacePaused:
            true
        }
    }
}

extension HelperRouteKind {
    /// Whether a payload may say which Codex thread it is made for, under
    /// `thread`: the routes Saqlume's MCP server calls for a tool. The router
    /// takes the word off before the route reads its payload
    /// (`RequestContext.thread`).
    var namesAThread: Bool {
        switch self {
        case .captureScreen, .describeApp, .runInApp, .describeRun, .stopRun: true
        // The three lease tools an agent calls. The owner's two come from the
        // window and the guard's from the hook bridge, neither of them a tool.
        case .takeDevice, .dropDevice, .describeDevices: true
        // A Codex thread says its own summary, as it takes its own phone,
        // and that it may be ended.
        case .setSummary, .readyToEnd: true
        // A Codex thread reads the tracker of its own project, and writes
        // into it under its own name.
        case .describeTracker, .postTask, .takeTask, .setTask, .setStage, .addTask, .putFile: true
        // And leads a release of it.
        case .takeRelease, .setRelease: true
        // And adds releases to it (task 419).
        case .addRelease: true
        // And sets the kind of a task in it.
        case .setType: true
        // And makes epics in it and moves its tasks.
        case .addEpic, .moveTask: true
        // And edits the requests of its tasks and epics (task 155).
        case .setRequest: true
        // And their titles (task 669).
        case .setTitle: true
        // And sets the fields of its tasks (task 425).
        case .setFields: true
        // And offers the owner what it found beyond its task (task 167).
        case .offerTask: true
        // And asks the owner (task 267).
        case .askOwner, .setQuestion: true
        // And answers the owner's comments on the changes (task 382).
        case .answerComments: true
        // And marks an offer a task on the owner's words (task 204).
        case .setOffer: true
        // And proposes edits of periodic tasks, and decides them on the
        // owner's words (task 334).
        case .proposeEdit, .setEdit: true
        // And says what it does with the findings of a review (task 390).
        case .postReview: true
        // And has the app review its work, by the tool's name before task
        // 390 too.
        case .startReview, .reviewBrief, .judgeBrief: true
        // And ends its run of a periodic task, or starts one (task 84).
        case .finishRun, .runRoutine: true
        // A heavy run of a Codex thread under the shared server is that
        // thread's: `saqlume-run` names it from `CODEX_THREAD_ID` (task 148).
        case .takeLoadPlace, .takeQueuePlace: true
        // And reads the queue its runs stand in (task 149).
        case .describeLoad: true
        // And its project's queues (task 543).
        case .setQueue, .setLanding, .describeQueues: true
        // And asks for another program's to be shown (task 604).
        case .showQueue: true
        // And Saqlume's settings (task 558).
        case .describeSettings, .setSetting: true
        // And the help on Saqlume (task 624).
        case .describeHelp: true
        default: false
        }
    }
}

extension HelperRouteRequest {
    /// A Codex thread's id: a UUID, as Codex writes it.
    static func threadID(_ value: JSONValue) throws -> String {
        guard case let .string(id) = value, id.count == 36, UUID(uuidString: id) != nil else {
            throw HelperRouteValidationError.invalidPayload
        }
        return id.lowercased()
    }

    static func decode(
        kind: HelperRouteKind,
        payload: [String: JSONValue]
    ) throws -> HelperRouteRequest {
        switch kind {
        case .hookEvent:
            // The fields this build knows are the event's own; a field of a
            // newer bridge passes only when the bridge named it ignorable.
            let fields = try hookEventFields(payload)
            try requireKeys(
                fields,
                kind: kind,
                required: ["vendor", "event", "session_id", "cwd_basename", "timestamp"],
                optional: HookEvent.wireFields
            )
            let event = try ProtocolCodec.decodeDomain(HookEvent.self, from: fields)
            guard isSafeHookEvent(event) else { throw HelperRouteValidationError.invalidPayload }
            return .hookEvent(event)
        case .rateLimits:
            try requireKeys(
                payload,
                kind: kind,
                required: ["vendor", "session_id", "timestamp"],
                optional: ["five_hour", "seven_day", "context", "login"]
            )
            guard try string(payload["vendor"], maximum: 16) == "claude" else {
                throw HelperRouteValidationError.invalidPayload
            }
            var windows: [RateLimitWindowKind: RateLimitWindow] = [:]
            for window in RateLimitWindowKind.allCases {
                if let value = payload[window.rawValue] {
                    windows[window] = try rateLimitWindow(value)
                }
            }
            // `null` is the line's word that the session has no number now.
            let cleared = payload["context"] == .null
            return .rateLimits(RateLimitReport(
                sessionID: try identifierValue(payload["session_id"]),
                windows: windows,
                timestamp: try date(payload["timestamp"]),
                context: cleared ? nil : try payload["context"].map(contextWindow),
                contextCleared: cleared,
                login: try payload["login"].map(claudeLogin)
            ))
        case .updateSettings:
            try requireKeys(payload, kind: kind, required: [
                "sleep_mode", "monitoring_enabled", "telegram_enabled", "update_checks_enabled",
            ])
            return .updateSettings(try ProtocolCodec.decodeDomain(Settings.self, from: payload))
        case .queryHistory:
            try requireKeys(payload, kind: kind, required: ["from", "to", "limit"])
            let from = try date(payload["from"])
            let to = try date(payload["to"])
            let limit = try integer(payload["limit"])
            guard from <= to,
                  to.timeIntervalSince(from) <= 31 * 24 * 60 * 60,
                  (1...2_000).contains(limit) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .queryHistory(HistoryQuery(from: from, to: to, limit: limit))
        case .queryHostSeries:
            try requireKeys(payload, kind: kind, required: ["from", "to", "buckets"])
            let from = try date(payload["from"])
            let to = try date(payload["to"])
            let buckets = try integer(payload["buckets"])
            guard from <= to,
                  to.timeIntervalSince(from) <= 31 * 24 * 60 * 60,
                  (1...1_000).contains(buckets) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .queryHostSeries(HostSeriesQuery(from: from, to: to, buckets: buckets))
        case .queryIncidents:
            try requireKeys(payload, kind: kind, required: ["from", "to", "limit"])
            let from = try date(payload["from"])
            let to = try date(payload["to"])
            let limit = try integer(payload["limit"])
            guard from <= to,
                  to.timeIntervalSince(from) <= 366 * 24 * 60 * 60,
                  (1...1_000).contains(limit) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .queryIncidents(IncidentQuery(from: from, to: to, limit: limit))
        case .installHook, .removeHook:
            try requireKeys(payload, kind: kind, required: ["vendor"], optional: ["folder"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let folder = try payload["folder"].map { try string($0, maximum: ClaudeLogin.maximumFolderByteCount) }
            return kind == .installHook ? .installHook(vendor, folder: folder) : .removeHook(vendor, folder: folder)
        case .settleHookFolder:
            try requireKeys(payload, kind: kind, required: ["vendor", "folder", "as"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)),
                  let word = HookFolderWord(rawValue: try string(payload["as"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .settleHookFolder(
                vendor, folder: try string(payload["folder"], maximum: ClaudeLogin.maximumFolderByteCount), word)
        case .setTelegramToken:
            try requireKeys(payload, kind: kind, required: ["token"])
            let token = try string(payload["token"], maximum: 4_096)
            guard !token.isEmpty, !token.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setTelegramToken(token)
        case .prepareStop:
            return .prepareStop(try identifier(payload, kind: kind, key: "session_id"))
        case .confirmStop:
            return .confirmStop(try identifier(payload, kind: kind, key: "challenge_id"))
        case .checkStop:
            return .checkStop(try identifier(payload, kind: kind, key: "challenge_id"))
        case .prepareForceStop:
            return .prepareForceStop(try identifier(payload, kind: kind, key: "previous_result_id"))
        case .exportDiagnostics:
            try requireKeys(payload, kind: kind, required: ["manifest_hash", "destination_path"])
            let hash = try string(payload["manifest_hash"], maximum: 64)
            guard hash.count == 64,
                  hash.allSatisfy({ $0.isHexDigit }),
                  let destinationPath = try? string(payload["destination_path"], maximum: 4_096),
                  destinationPath.hasPrefix("/"),
                  !destinationPath.contains("\u{0}") else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .exportDiagnostics(
                manifestHash: hash.lowercased(),
                destination: URL(fileURLWithPath: destinationPath)
            )
        case .beginBinding:
            try requireEmpty(payload, kind: kind)
            return .beginBinding
        case .previewDiagnostics:
            try requireEmpty(payload, kind: kind)
            return .previewDiagnostics
        case .checkForUpdates:
            try requireEmpty(payload, kind: kind)
            return .checkForUpdates
        case .describeRules:
            try requireEmpty(payload, kind: kind)
            return .describeRules
        case .describeConversation:
            try requireKeys(payload, kind: kind, required: ["key"], optional: ["since", "run"])
            let since = try payload["since"].map(integer)
            if let since, since < 0 { throw HelperRouteValidationError.invalidPayload }
            return .describeConversation(
                key: try identifierValue(payload["key"]),
                since: since,
                run: try payload["run"].map(identifierValue)
            )
        case .describeHooks:
            try requireEmpty(payload, kind: kind)
            return .describeHooks
        case .describeAdb:
            try requireEmpty(payload, kind: kind)
            return .describeAdb
        case .describeIos:
            try requireEmpty(payload, kind: kind)
            return .describeIos
        case .startAdbServer:
            try requireEmpty(payload, kind: kind)
            return .startAdbServer
        case .connectDeviceOverWifi:
            try requireKeys(payload, kind: kind, required: ["serial", "port"])
            return .connectDeviceOverWifi(
                serial: try deviceSerial(payload["serial"]),
                port: try devicePort(payload["port"])
            )
        case .connectDeviceAtAddress:
            try requireKeys(payload, kind: kind, required: ["address"])
            return .connectDeviceAtAddress(
                address: try deviceAddress(payload["address"])
            )
        case .forgetAdbAddress:
            try requireKeys(payload, kind: kind, required: ["address"])
            return .forgetAdbAddress(address: try deviceAddress(payload["address"]))
        case .forgetIosDevice:
            try requireKeys(payload, kind: kind, required: ["udid"])
            return .forgetIosDevice(udid: try deviceUdid(payload["udid"]))
        case .prepareIosDevice:
            try requireKeys(payload, kind: kind, required: ["udid"])
            return .prepareIosDevice(udid: try deviceUdid(payload["udid"]))
        case .pairIosDevice:
            try requireKeys(payload, kind: kind, required: ["udid"])
            return .pairIosDevice(udid: try deviceUdid(payload["udid"]))
        case .disconnectDevice:
            try requireKeys(payload, kind: kind, required: ["address"])
            return .disconnectDevice(address: try transportAddress(payload["address"]))
        case .prepareUninstall:
            try requireEmpty(payload, kind: kind)
            return .prepareUninstall
        case .removeIntegrations:
            try requireEmpty(payload, kind: kind)
            return .removeIntegrations
        case .shutdownHelper:
            try requireEmpty(payload, kind: kind)
            return .shutdownHelper
        case .acknowledgeSession:
            // With the beginning of the episode the owner saw, when the
            // window gives it (task 403).
            try requireKeys(payload, kind: kind, required: ["session_id"], optional: ["since"])
            return .acknowledgeSession(
                try identifierValue(payload["session_id"]),
                since: try payload["since"].map { try date($0) }
            )
        case .setSessionTracking:
            try requireKeys(payload, kind: kind, required: ["session_id", "muted"])
            return .setSessionTracking(
                sessionID: try identifierValue(payload["session_id"]),
                muted: try flag(payload["muted"])
            )
        case .setSessionOwn:
            let own = try flag(payload["own"])
            switch (payload["session_id"], payload["job_id"]) {
            case (let session?, nil):
                try requireKeys(payload, kind: kind, required: ["session_id", "own"])
                return .setSessionOwn(.session(try identifierValue(session)), own: own)
            case (nil, let job?):
                try requireKeys(payload, kind: kind, required: ["job_id", "own"])
                let job = try string(job, maximum: 8)
                guard OwnSessionKey.isJob(job) else { throw HelperRouteValidationError.invalidPayload }
                return .setSessionOwn(.job(job), own: own)
            default:
                throw HelperRouteValidationError.invalidPayload
            }
        case .setProcessPin:
            try requireKeys(payload, kind: kind, required: ["program_name", "pinned"])
            return .setProcessPin(
                programName: try programName(payload["program_name"]),
                pinned: try flag(payload["pinned"])
            )
        case .setPanelFold:
            try requireKeys(payload, kind: kind, required: ["name", "folded"])
            // The shape of an identifier rather than of a program name: this one
            // is written by the panel's own code, not read off the machine.
            return .setPanelFold(
                name: try identifierValue(payload["name"]),
                folded: try flag(payload["folded"])
            )
        case .setDevicePin:
            try requireKeys(payload, kind: kind, required: ["device", "pinned"])
            return .setDevicePin(
                device: try pinnedDeviceName(payload["device"]),
                pinned: try flag(payload["pinned"])
            )
        case .setFolderPin:
            try requireKeys(payload, kind: kind, required: ["folder", "pinned"])
            return .setFolderPin(
                folder: try folderPath(payload["folder"]),
                pinned: try flag(payload["pinned"])
            )
        case .setAgentSection:
            try requireKeys(payload, kind: kind, required: ["id", "name"], optional: ["folder"])
            let id = try sectionIdentifier(payload["id"])
            if case .null? = payload["name"] {
                // A deletion names nothing else; a folder beside it is a caller
                // that meant something other than what it sent.
                guard payload["folder"] == nil else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return .deleteAgentSection(id: id)
            }
            return .setAgentSection(AgentSectionChoice(
                id: id,
                folder: try folderPath(payload["folder"]),
                name: try sectionName(payload["name"])
            ))
        case .setSessionSection:
            try requireKeys(payload, kind: kind, required: ["session_id", "section_id"])
            let section: String?
            if case .null? = payload["section_id"] {
                section = nil
            } else {
                section = try sectionIdentifier(payload["section_id"])
            }
            return .setSessionSection(
                sessionID: try identifierValue(payload["session_id"]),
                sectionID: section
            )
        case .setSectionOrder:
            try requireKeys(payload, kind: kind, required: ["names"])
            // A run of neighbours, so never none and never more than there can
            // be sections; a name twice is a caller that has lost its place.
            guard case let .array(values)? = payload["names"],
                  (1...Settings.maximumAgentSections).contains(values.count) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let names = try values.map(identifierValue)
            guard Set(names).count == names.count else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setSectionOrder(names: names)
        case .setSectionColour:
            try requireKeys(payload, kind: kind, required: ["name", "colour"], optional: ["path"])
            let colour: String?
            if case .null? = payload["colour"] {
                colour = nil
            } else {
                colour = try identifierValue(payload["colour"])
            }
            return .setSectionColour(
                name: try identifierValue(payload["name"]),
                colour: colour,
                path: try payload["path"].map { try string($0, maximum: 1_024) }
            )
        case .setProcessRows:
            try requireKeys(payload, kind: kind, required: ["rows"])
            // A count, so a fraction, a word or nought is a caller that has lost
            // track of itself rather than an owner who chose oddly. How long a
            // list the machine can afford is the settings' business — see
            // `Settings.maximumCompactProcessRows`, which is why a number above
            // it is clamped there rather than refused here.
            let rows = try integer(payload["rows"])
            guard rows > 0 else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setProcessRows(rows: rows)
        case .setSleepChoices:
            try requireKeys(
                payload,
                kind: kind,
                required: [],
                optional: ["sleep_mode", "lid_hold_enabled"]
            )
            // A request that asks for nothing is a caller that has lost track of
            // what it is doing, not an owner who chose the empty change.
            guard !payload.isEmpty else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setSleepChoices(
                mode: try payload["sleep_mode"].map(sleepMode),
                lidHoldEnabled: try payload["lid_hold_enabled"].map(flag)
            )
        case .prepareProcessStop:
            try requireKeys(payload, kind: kind, required: ["pid", "started_at"])
            return .prepareProcessStop(
                pid: try processIdentifier(payload["pid"]),
                startedAt: try moment(payload["started_at"])
            )
        case .prepareProcessesStop:
            try requireKeys(payload, kind: kind, required: ["processes"])
            return .prepareProcessesStop(try namedProcesses(payload["processes"]))
        case .setOwnerTerminal:
            try requireKeys(payload, kind: kind, required: ["tty"])
            return .setOwnerTerminal(try terminalName(payload["tty"]))
        case .appCallDone:
            try requireKeys(payload, kind: kind, required: ["call_id"], optional: ["result", "error"])
            // What it found or why it could not, never both and never neither:
            // either would leave the helper guessing which the agent is owed.
            guard (payload["result"] == nil) != (payload["error"] == nil) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let result: [String: JSONValue]?
            if let found = payload["result"] {
                guard case let .object(object) = found else {
                    throw HelperRouteValidationError.invalidPayload
                }
                result = object
            } else {
                result = nil
            }
            return .appCallDone(
                callID: try identifierValue(payload["call_id"]),
                result: result,
                // A word, looked up by the broker and never passed on as text,
                // so the shape of an identifier is all it needs.
                error: try payload["error"].map(identifierValue)
            )
        case .captureScreen:
            try requireKeys(payload, kind: kind, required: [], optional: ["app", "title", "scale"])
            let target: CaptureTarget
            switch (payload["app"], payload["title"]) {
            case (nil, nil):
                target = .screen
            case let (app?, title):
                target = .window(app: try captureName(app), title: try title.map(captureName))
            case (nil, _?):
                // A part of a title names no window without its app.
                throw HelperRouteValidationError.invalidPayload
            }
            return .captureScreen(target, scale: try payload["scale"].map(captureScale) ?? 1)
        case .describeApp:
            try requireEmpty(payload, kind: kind)
            return .describeApp
        case .describeCaller:
            try requireEmpty(payload, kind: kind)
            return .describeCaller
        case .runInApp:
            try requireKeys(payload, kind: kind, required: ["argv", "cwd", "reason"])
            return .runInApp(AgentRunRequest(
                argv: try runArguments(payload["argv"]),
                cwd: try runFolder(payload["cwd"]),
                reason: try runReason(payload["reason"])
            ))
        case .describeRun:
            return .describeRun(runID: try identifier(payload, kind: kind, key: "run_id"))
        case .stopRun:
            return .stopRun(runID: try identifier(payload, kind: kind, key: "run_id"))
        case .takeDevice:
            try requireKeys(payload, kind: kind, required: [], optional: ["device", "devices", "for", "apps", "wait"])
            return .takeDevice(DeviceTakeRequest(
                device: try payload["device"].map(phoneName),
                devices: try phoneNames(payload),
                term: try payload["for"].map(durationWord),
                apps: try payload["apps"].map(applicationIDs),
                wait: try payload["wait"].map(durationWord)
            ))
        case .dropDevice:
            try requireKeys(payload, kind: kind, required: [], optional: ["device", "devices"])
            return .dropDevice(device: try payload["device"].map(phoneName), devices: try phoneNames(payload))
        case .describeDevices:
            try requireEmpty(payload, kind: kind)
            return .describeDevices
        case .takeLoadPlace:
            return .takeLoadPlace(try loadPlaceRequest(payload, kind: kind))
        case .takeQueuePlace:
            return .takeQueuePlace(try queuePlaceRequest(payload, kind: kind))
        case .loadPlaceLocked:
            try requireKeys(payload, kind: kind, required: ["token"])
            return .loadPlaceLocked(token: try loadToken(payload["token"]))
        case .loadPlaceMissed:
            try requireKeys(payload, kind: kind, required: ["token"])
            return .loadPlaceMissed(token: try loadToken(payload["token"]))
        case .setLoadHold:
            try requireKeys(payload, kind: kind, required: ["held"], optional: ["queue"])
            return .setLoadHold(held: try flag(payload["held"]), queue: try nullable(payload["queue"], queueKey))
        case .setLoadOrder:
            try requireKeys(payload, kind: kind, required: ["order"], optional: ["queue"])
            guard case let .array(raw)? = payload["order"], raw.count <= 1_000
            else { throw HelperRouteValidationError.invalidPayload }
            let tokens = try raw.map { try loadToken($0) }
            guard Set(tokens).count == tokens.count else { throw HelperRouteValidationError.invalidPayload }
            return .setLoadOrder(tokens: tokens, queue: try nullable(payload["queue"], queueKey))
        case .stopLoadRun:
            try requireKeys(payload, kind: kind, required: ["token"], optional: ["queue"])
            return .stopLoadRun(
                token: try loadToken(payload["token"]), queue: try nullable(payload["queue"], queueKey))
        case .stopRoutineRun:
            try requireKeys(payload, kind: kind, required: ["project", "run"])
            return .stopRoutineRun(
                project: try projectPath(payload["project"]), run: try identifierValue(payload["run"]))
        case .pauseLoadRun:
            try requireKeys(payload, kind: kind, required: ["token", "paused"])
            return .pauseLoadRun(token: try loadToken(payload["token"]), paused: try flag(payload["paused"]))
        case .routinePauseRun:
            try requireKeys(payload, kind: kind, required: ["project", "routine", "run", "paused"])
            return .routinePauseRun(
                project: try projectPath(payload["project"]), routine: try routineKey(payload["routine"]),
                run: try routineRunID(payload["run"]), paused: try flag(payload["paused"]))
        case .routineReturnAnswer:
            try requireKeys(payload, kind: kind, required: ["project", "routine", "run", "answer"])
            guard case let .string(raw)? = payload["answer"], let answer = AwayReturn(rawValue: raw), answer != .ask
            else { throw HelperRouteValidationError.invalidPayload }
            return .routineReturnAnswer(
                project: try projectPath(payload["project"]), routine: try routineKey(payload["routine"]),
                run: try routineRunID(payload["run"]), answer: answer)
        case .loadPlacePaused:
            try requireKeys(payload, kind: kind, required: ["token"])
            return .loadPlacePaused(token: try loadToken(payload["token"]))
        case .describeLoad:
            try requireEmpty(payload, kind: kind)
            return .describeLoad
        case .setQueue:
            // What does not do for a queue is refused by the route, in words:
            // an agent reads them.
            try requireKeys(
                payload, kind: kind, required: ["name"], optional: ["places", "purpose", "remove", "quote"])
            return .setQueue(QueueChangeRequest(
                name: try string(payload["name"], maximum: 1_024), places: try nullable(payload["places"], integer),
                purpose: try nullable(payload["purpose"]) { try string($0, maximum: 65_536) },
                remove: try nullable(payload["remove"], flag) ?? false,
                quote: try nullable(payload["quote"], trackerText)))
        case .setLanding:
            try requireKeys(payload, kind: kind, required: [], optional: ["into", "by", "check", "remove", "quote"])
            return .setLanding(LandingChangeRequest(
                into: try nullable(payload["into"]) { try string($0, maximum: 1_024) },
                by: try nullable(payload["by"]) { try string($0, maximum: 1_024) },
                check: try nullable(payload["check"]) { try string($0, maximum: 65_536) },
                remove: try nullable(payload["remove"], flag) ?? false,
                quote: try nullable(payload["quote"], trackerText)))
        case .describeQueues:
            try requireEmpty(payload, kind: kind)
            return .describeQueues
        case .showQueue:
            try requireKeys(payload, kind: kind, required: ["name"], optional: ["command", "remove"])
            return .showQueue(OutsideQueueRequest(
                name: try string(payload["name"], maximum: 1_024),
                command: try nullable(payload["command"]) { try string($0, maximum: 65_536) },
                remove: try nullable(payload["remove"], flag) ?? false))
        case .removeOutsideQueue:
            try requireKeys(payload, kind: kind, required: ["name"])
            return .removeOutsideQueue(name: try queueName(payload["name"]))
        case .removeQueue:
            try requireKeys(payload, kind: kind, required: ["project", "name"])
            return .removeQueue(project: try projectPath(payload["project"]), name: try queueName(payload["name"]))
        case .answerQueueProposal:
            try requireKeys(payload, kind: kind, required: ["id", "allow"])
            return .answerQueueProposal(id: try string(payload["id"], maximum: 128), allow: try flag(payload["allow"]))
        case .describeHelp:
            try requireKeys(payload, kind: kind, required: [], optional: ["topic"])
            return .describeHelp(HelpQuestion(topic: try nullable(payload["topic"]) { try string($0, maximum: 200) }))
        case .describeSettings:
            try requireKeys(payload, kind: kind, required: [], optional: ["keys", "changes"])
            return .describeSettings(SettingsQuestion(
                keys: try nullable(payload["keys"]) { value in
                    guard case let .array(items) = value, items.count <= 100 else {
                        throw HelperRouteValidationError.invalidPayload
                    }
                    return try items.map { try string($0, maximum: 1_024) }
                },
                changes: try nullable(payload["changes"], flag) ?? false))
        case .setSetting:
            // What the setting may not be is refused by the route, in words.
            try requireKeys(
                payload, kind: kind, required: ["key"],
                optional: ["value", "from", "reset", "preview", "loss_told", "keep_numbers", "swap", "quote", "why"])
            return .setSetting(SettingChangeRequest(
                key: try string(payload["key"], maximum: 1_024), value: payload["value"].flatMap { $0 == .null ? nil : $0 },
                from: payload["from"].flatMap { $0 == .null ? nil : $0 },
                reset: try nullable(payload["reset"], flag) ?? false,
                preview: try nullable(payload["preview"], flag) ?? false,
                lossTold: try nullable(payload["loss_told"], flag) ?? false,
                keepNumbers: try nullable(payload["keep_numbers"], flag) ?? false,
                swap: try nullable(payload["swap"]) { try string($0, maximum: 1_024) },
                quote: try nullable(payload["quote"], trackerText), why: try nullable(payload["why"], trackerText)))
        case .answerSettingAsk:
            try requireKeys(payload, kind: kind, required: ["id", "change"])
            return .answerSettingAsk(id: try string(payload["id"], maximum: 128), change: try flag(payload["change"]))
        case .changeSetting:
            try requireKeys(payload, kind: kind, required: ["key"], optional: ["value", "reset", "keep_numbers"])
            return .changeSetting(SettingChangeRequest(
                key: try string(payload["key"], maximum: 1_024), value: payload["value"].flatMap { $0 == .null ? nil : $0 },
                reset: try nullable(payload["reset"], flag) ?? false,
                keepNumbers: try nullable(payload["keep_numbers"], flag) ?? false))
        case .settleWindowSettings:
            try requireKeys(payload, kind: kind, required: ["owed"], optional: ["values"])
            guard case let .array(owed)? = payload["owed"], owed.count <= 100 else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .settleWindowSettings(WindowSettingsReport(
                values: try nullable(payload["values"]) { value in
                    guard case let .object(values) = value, values.count <= 100 else {
                        throw HelperRouteValidationError.invalidPayload
                    }
                    return values
                },
                owed: try owed.map { press in
                    guard case let .object(fields) = press, let value = fields["value"],
                          case let .number(at)? = fields["at_ms"], at >= 0 else {
                        throw HelperRouteValidationError.invalidPayload
                    }
                    return WindowSettingsReport.Press(
                        key: try string(fields["key"], maximum: 1_024), value: value,
                        at: Date(timeIntervalSince1970: at / 1_000))
                }))
        case .setSummary:
            try requireKeys(
                payload, kind: kind, required: [],
                optional: [
                    "overall", "now", "suggestions", "recommended", "drafts", "folder", "waiting",
                    TrackerFields.waitingMarkKey, TrackerFields.limitWaitMarkKey,
                ]
            )
            let overall = try payload["overall"].map(summaryLine)
            let now = try payload["now"].map(summaryLine)
            let suggestions = try payload["suggestions"].map(summarySuggestions)
            let folder = try payload["folder"].map { try string($0, maximum: 4_096) }
            let waiting = try payload["waiting"].map(waitWord)
            guard overall != nil || now != nil || suggestions != nil || folder != nil || waiting != nil else {
                throw HelperRouteValidationError.invalidPayload
            }
            // A mark goes with the ways it marks, in the same call, by number.
            let recommended = try payload["recommended"].map { try markedWays($0, of: suggestions) }
            let drafts = try payload["drafts"].map { try markedWays($0, of: suggestions) }
            return .setSummary(
                overall: overall, now: now, suggestions: suggestions, recommended: recommended, drafts: drafts,
                folder: folder, waiting: waiting,
                knowsWaiting: try payload[TrackerFields.waitingMarkKey].map { try flag($0) } ?? false,
                knowsLimitWait: try payload[TrackerFields.limitWaitMarkKey].map { try flag($0) } ?? false
            )
        case .readyToEnd:
            try requireEmpty(payload, kind: kind)
            return .readyToEnd
        case .askPicker:
            try requireKeys(
                payload, kind: kind, required: ["vendor", "session_id", "pid", "questions"], optional: ["asked_at"]
            )
            guard case let .array(values)? = payload["questions"],
                  (1...PickerQuestion.most).contains(values.count) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let pid = try integer(payload["pid"])
            guard pid > 0, pid <= Int(Int32.max) else { throw HelperRouteValidationError.invalidPayload }
            return .askPicker(PickerAsk(
                vendor: try pickerVendor(payload["vendor"]),
                sessionID: try identifierValue(payload["session_id"]),
                pid: Int32(pid),
                questions: try values.map(pickerQuestion),
                since: try payload["asked_at"].map { try moment($0) }
            ))
        case .pollLimits:
            try requireKeys(payload, kind: kind, required: ["vendor"], optional: ["storage"])
            switch try string(payload["vendor"], maximum: 16) {
            case "claude":
                let storage = try string(payload["storage"], maximum: ClaudeLogin.maximumFolderByteCount)
                guard storage.isEmpty || storage.hasPrefix("/"), ClaudeLogin.isSendable(storage) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return .pollLimits(.claude(storage: storage))
            case "codex" where payload["storage"] == nil:
                return .pollLimits(.codex)
            default:
                throw HelperRouteValidationError.invalidPayload
            }
        case .answerPicker:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id", "id", "answers"])
            guard case let .array(values)? = payload["answers"],
                  (1...PickerQuestion.most).contains(values.count) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .answerPicker(PickerAnswer(
                vendor: try pickerVendor(payload["vendor"]),
                sessionID: try identifierValue(payload["session_id"]),
                id: try identifierValue(payload["id"]),
                answers: try values.map(pickerAnswer)
            ))
        case .declinePicker:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id", "id"])
            return .declinePicker(PickerDecline(
                vendor: try pickerVendor(payload["vendor"]),
                sessionID: try identifierValue(payload["session_id"]),
                id: try identifierValue(payload["id"])
            ))
        case .askPermission:
            try requireKeys(
                payload, kind: kind,
                required: ["vendor", "session_id", "pid", "tool", "options"], optional: ["what", "asked_at"]
            )
            guard case let .array(values)? = payload["options"],
                  (2...PermissionGuard.mostOptions).contains(values.count) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let pid = try integer(payload["pid"])
            guard pid > 0, pid <= Int(Int32.max) else { throw HelperRouteValidationError.invalidPayload }
            let tool = try string(payload["tool"], maximum: PermissionAsk.longestTool)
            guard PermissionGuard.tools.contains(tool) else { throw HelperRouteValidationError.invalidPayload }
            let what = try payload["what"].map { try string($0, maximum: PermissionAsk.longestWhat * 4) }
            if let what, PermissionAsk.cut(what) != what { throw HelperRouteValidationError.invalidPayload }
            let options = try values.map(permissionOption)
            // Yes first, no last, and no in no other place: the window's
            // number means what the guard offered.
            guard options.first?.kind == .allow, options.last?.kind == .deny,
                  options.dropLast().allSatisfy({ $0.kind != .deny }),
                  options.dropFirst().allSatisfy({ $0.kind != .allow })
            else { throw HelperRouteValidationError.invalidPayload }
            return .askPermission(PermissionQuestionAsk(
                vendor: try pickerVendor(payload["vendor"]),
                sessionID: try identifierValue(payload["session_id"]),
                pid: Int32(pid),
                tool: tool,
                what: what,
                options: options,
                since: try payload["asked_at"].map { try moment($0) }
            ))
        case .answerPermission:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id", "id", "option"])
            let option = try integer(payload["option"])
            guard (0..<PermissionGuard.mostOptions).contains(option) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .answerPermission(PermissionAnswer(
                vendor: try pickerVendor(payload["vendor"]),
                sessionID: try identifierValue(payload["session_id"]),
                id: try identifierValue(payload["id"]),
                option: option
            ))
        case .setDeviceLease:
            try requireKeys(payload, kind: kind, required: ["device"])
            return .setDeviceLease(device: try phoneName(payload["device"]))
        case .dropDeviceLease:
            try requireKeys(payload, kind: kind, required: ["device"])
            return .dropDeviceLease(device: try phoneName(payload["device"]))
        case .seizeDeviceLease:
            try requireKeys(payload, kind: kind, required: ["device"])
            return .seizeDeviceLease(device: try phoneName(payload["device"]))
        case .shutDownDevice:
            // `null` says the question named nobody; without the key the
            // window did not say what it asked about.
            try requireKeys(payload, kind: kind, required: ["device", "lease"])
            return .shutDownDevice(
                device: try phoneName(payload["device"]), lease: try nullable(payload["lease"], moment))
        case .handOverDeviceLease:
            try requireKeys(payload, kind: kind, required: ["device", "to"])
            guard let target = HandoverTarget(rawValue: try string(payload["to"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .handOverDeviceLease(device: try phoneName(payload["device"]), to: target)
        case .takeLeaseNotice:
            try requireKeys(
                payload, kind: kind, required: ["device", "vendor", "session_id"], optional: ["back", "process"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .takeLeaseNotice(
                device: try phoneName(payload["device"]),
                holder: .session(vendor: vendor, sessionID: try identifierValue(payload["session_id"])),
                process: try trackerProcess(payload["process"]),
                back: try payload["back"].map { try string($0, maximum: LeaseNoticeBox.maximumBytes) }
            )
        case .grantNoticeTake:
            try requireKeys(
                payload, kind: kind, required: ["device", "vendor", "session_id"], optional: ["process", "again"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .grantNoticeTake(
                device: try phoneName(payload["device"]),
                holder: .session(vendor: vendor, sessionID: try identifierValue(payload["session_id"])),
                process: try trackerProcess(payload["process"]),
                again: try payload["again"].map(flag) ?? false)
        case .grantNoticeDone:
            try requireKeys(payload, kind: kind, required: ["id"])
            return .grantNoticeDone(id: try noteID(payload["id"]))
        case .grantNoticeReturn:
            try requireKeys(payload, kind: kind, required: ["id"])
            return .grantNoticeReturn(id: try noteID(payload["id"]))
        case .endSessionWait:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .endSessionWait(vendor: vendor, sessionID: try identifierValue(payload["session_id"]))
        case .leaveDeviceQueues:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id"], optional: ["process"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .leaveDeviceQueues(
                holder: .session(vendor: vendor, sessionID: try identifierValue(payload["session_id"])),
                process: try trackerProcess(payload["process"]))
        case .checkDeviceCommand:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id", "touches"], optional: ["process"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)),
                  case let .array(values)? = payload["touches"],
                  (1...DeviceCommandCheck.maxTouches).contains(values.count) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .checkDeviceCommand(DeviceCommandCheck(
                vendor: vendor,
                sessionID: try identifierValue(payload["session_id"]),
                process: try trackerProcess(payload["process"]),
                touches: try values.map(deviceTouch)
            ))
        case .checkHeavyRun:
            try requireKeys(payload, kind: kind, required: ["vendor", "session_id"], optional: ["process"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .checkHeavyRun(HeavyRunCheck(
                vendor: vendor, sessionID: try identifierValue(payload["session_id"]),
                process: try trackerProcess(payload["process"])))
        case .checkNoTask:
            try requireKeys(
                payload, kind: kind, required: ["vendor", "session_id", "cwd"], optional: ["process", "armed"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .checkNoTask(NoTaskCheck(
                vendor: vendor, sessionID: try identifierValue(payload["session_id"]),
                cwd: try projectPath(payload["cwd"]), process: try trackerProcess(payload["process"]),
                armed: try payload["armed"].map(armedText)))
        case .checkTurnEnd:
            try requireKeys(
                payload, kind: kind, required: ["vendor", "session_id", "at"], optional: ["tasks", "timers", "silent"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)),
                  let at = ProtocolCodec.moment(from: try string(payload["at"], maximum: 64)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let tasks = try payload["tasks"].map { try integer($0) } ?? 0
            let timers = try payload["timers"].map { try integer($0) } ?? 0
            guard (0...HookSanitizer.maximumOutTasks).contains(tasks), (0...HookSanitizer.maximumTimers).contains(timers)
            else { throw HelperRouteValidationError.invalidPayload }
            return .checkTurnEnd(TurnEndCheck(
                vendor: vendor, sessionID: try identifierValue(payload["session_id"]), at: at,
                tasks: tasks, timers: timers, silent: try payload["silent"].map { try flag($0) } ?? false))
        case .trackerList:
            try requireKeys(payload, kind: kind, required: ["project"])
            return .trackerList(project: try projectPath(payload["project"]))
        case .trackerTask:
            if payload["routine"] != nil {
                try requireKeys(payload, kind: kind, required: ["project", "routine"])
                return .trackerRoutine(
                    project: try projectPath(payload["project"]), key: try routineKey(payload["routine"]))
            }
            try requireKeys(payload, kind: kind, required: ["project", "number"])
            return .trackerTask(
                project: try projectPath(payload["project"]), number: try itemNumber(payload["number"])
            )
        case .trackerDirectory:
            try requireEmpty(payload, kind: kind)
            return .trackerDirectory
        case .trackerArchive:
            try requireKeys(
                payload, kind: kind, required: ["project"], optional: ["version", "cursor", "query", "number"])
            let page = TrackerArchivePage(
                version: try nullable(payload["version"], archiveVersion),
                cursor: try nullable(payload["cursor"], archiveCursor),
                query: try nullable(payload["query"], archiveQuery),
                number: try nullable(payload["number"], itemNumber))
            // A number is one row: there is nothing to search or page through.
            if page.number != nil, page.query != nil || page.cursor != nil {
                throw HelperRouteValidationError.invalidPayload
            }
            return .trackerArchive(project: try projectPath(payload["project"]), page: page)
        case .trackerArchivedTask:
            try requireKeys(payload, kind: kind, required: ["project", "number"])
            return .trackerArchivedTask(
                project: try projectPath(payload["project"]), number: try itemNumber(payload["number"]))
        case .describeTaskChanges:
            let (subject, named) = try changeSubject(payload, hasRecord: false)
            try requireKeys(payload, kind: kind, required: named, optional: ["renames", "kept"])
            let renames = try nullable(payload["renames"], flag) ?? false
            let kept = try nullable(payload["kept"], flag) ?? false
            guard !renames || !kept else { throw HelperRouteValidationError.invalidPayload }
            return .describeTaskChanges(subject, renames: renames, kept: kept)
        case .keepChangeTexts:
            let (subject, named) = try changeSubject(payload, hasRecord: true)
            try requireKeys(payload, kind: kind, required: named.union(["blobs"]))
            guard case let .array(blobs)? = payload["blobs"], (1...maximumKeptTexts).contains(blobs.count) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .keepChangeTexts(subject, blobs: try blobs.map(blobName))
        case .sessionComments, .sendSessionComments, .closeSessionComment:
            guard case let (.session(session, record?), named) = try changeSubject(payload, hasRecord: true) else {
                throw HelperRouteValidationError.invalidPayload
            }
            switch kind {
            case .sendSessionComments:
                try requireKeys(payload, kind: kind, required: named.union(["packet", "typed"]), optional: ["process"])
                return .sendSessionComments(
                    session, record: record, packet: try linePacket(payload["packet"], kind: kind),
                    process: try trackerProcess(payload["process"]), isTyped: try flag(payload["typed"]))
            case .closeSessionComment:
                try requireKeys(payload, kind: kind, required: named.union(["comment", "closed"]))
                return .closeSessionComment(
                    session, record: record, comment: try itemNumber(payload["comment"]),
                    closed: try flag(payload["closed"]))
            default:
                try requireKeys(payload, kind: kind, required: named)
                return .sessionComments(session, record: record)
            }
        case .taskChangesFiles:
            // Two boundaries, or what is not committed; `to` null is the
            // copy as it is.
            let (subject, named) = try changeSubject(payload, hasRecord: true)
            try requireKeys(payload, kind: kind, required: named, optional: ["from", "to", "uncommitted", "offset"])
            let from = try nullable(payload["from"], integer)
            let to = try nullable(payload["to"], integer)
            let isUncommitted = try nullable(payload["uncommitted"], flag) ?? false
            let offset = try nullable(payload["offset"], integer) ?? 0
            guard isUncommitted == (from == nil), !isUncommitted || to == nil, offset >= 0 else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .taskChangesFiles(
                subject, range: from.map { .between($0, to) } ?? .uncommitted, offset: offset)
        case .trackerArchivedRoutine:
            try requireKeys(payload, kind: kind, required: ["project", "routine"])
            return .trackerArchivedRoutine(
                project: try projectPath(payload["project"]), key: try routineKey(payload["routine"]))
        case .trackerAnalytics:
            // `days` (7, 30 or null for all time) or `since`, not both;
            // `type`, a key, for one type's tasks (task 424).
            try requireKeys(payload, kind: kind, required: ["project"], optional: ["days", "since", "type"])
            let project = try projectPath(payload["project"])
            let type = try nullable(payload["type"], taskType)
            switch (payload["days"], payload["since"]) {
            case let (days?, nil):
                let read = try nullable(days, itemNumber)
                guard read == nil || read == 7 || read == 30 else { throw HelperRouteValidationError.invalidPayload }
                return .trackerAnalytics(project: project, asked: .days(read), type: type)
            case let (nil, since?):
                return .trackerAnalytics(project: project, asked: .since(try moment(since)), type: type)
            default:
                throw HelperRouteValidationError.invalidPayload
            }
        case .trackerEventsSeen:
            try requireKeys(payload, kind: kind, required: ["project", "ids"])
            return .trackerEventsSeen(
                project: try projectPath(payload["project"]), ids: try eventIDs(payload["ids"]))
        case .trackerEventsMissed:
            try requireKeys(payload, kind: kind, required: ["project", "ids"])
            return .trackerEventsMissed(
                project: try projectPath(payload["project"]), ids: try eventIDs(payload["ids"]))
        case .trackerEventsWait:
            try requireKeys(payload, kind: kind, required: ["project", "ids"])
            return .trackerEventsWait(
                project: try projectPath(payload["project"]), ids: try eventIDs(payload["ids"]))
        case .trackerEndSession:
            try requireKeys(payload, kind: kind, required: ["project", "number", "action"])
            guard let action = TrackerEndAction(rawValue: try string(payload["action"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .trackerEndSession(
                project: try projectPath(payload["project"]), number: try itemNumber(payload["number"]), action: action)
        case .keepSession:
            try requireKeys(payload, kind: kind, required: ["vendor", "session"])
            guard let vendor = AgentVendor(rawValue: try string(payload["vendor"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .keepSession(vendor: vendor, sessionID: try string(payload["session"], maximum: 128))
        case .reviewStop, .reviewAgain:
            try requireKeys(payload, kind: kind, required: ["project", "number"])
            let (project, number) = (try projectPath(payload["project"]), try itemNumber(payload["number"]))
            return kind == .reviewStop
                ? .reviewStop(project: project, number: number) : .reviewAgain(project: project, number: number)
        case .routineRun:
            try requireKeys(payload, kind: kind, required: ["project", "routine"])
            return .routineRun(
                project: try projectPath(payload["project"]), routine: try routineKey(payload["routine"]))
        case .limitCallsAnnounced:
            try requireKeys(payload, kind: kind, required: ["ids"])
            return .limitCallsAnnounced(try limitCallIDs(payload["ids"]))
        case .settingsProblemsAnnounced:
            try requireKeys(payload, kind: kind, required: ["id"])
            return .settingsProblemsAnnounced(try string(payload["id"], maximum: 128))
        case .answerUpdateChecks:
            try requireKeys(payload, kind: kind, required: ["on"])
            guard case let .bool(on)? = payload["on"] else { throw HelperRouteValidationError.invalidPayload }
            return .answerUpdateChecks(on: on)
        case .dismissRelease:
            try requireKeys(payload, kind: kind, required: ["version"])
            return .dismissRelease(version: try string(payload["version"], maximum: 128))
        case .routineAnnounced:
            try requireKeys(payload, kind: kind, required: ["project", "routine", "ids"], optional: ["through"])
            let through: String?
            switch payload["through"] {
            case nil, .null?: through = nil
            case let .string(id)? where isRunID(id): through = id
            default: throw HelperRouteValidationError.invalidPayload
            }
            return .routineAnnounced(
                project: try projectPath(payload["project"]), routine: try routineKey(payload["routine"]),
                ids: try eventIDs(payload["ids"]), through: through)
        case .trackerNotesTake:
            try requireKeys(payload, kind: kind, required: ["holder"])
            return .trackerNotesTake(holder: try sessionHolder(payload["holder"]))
        case .trackerNotesDone:
            try requireKeys(payload, kind: kind, required: ["holder", "ids"])
            return .trackerNotesDone(holder: try sessionHolder(payload["holder"]), ids: try noteIDs(payload["ids"]))
        case .trackerNotesReturn:
            try requireKeys(payload, kind: kind, required: ["holder", "ids"])
            return .trackerNotesReturn(holder: try sessionHolder(payload["holder"]), ids: try noteIDs(payload["ids"]))
        case .trackerWorkflow:
            // `stage`, `task`, `at` and `text`: a press on a stage's notes
            // (task 103); the actions checks which it takes.
            try requireKeys(
                payload, kind: kind, required: ["action"],
                optional: [
                    "project", "scope", "stage", "task", "at", "nth", "text", "name", "base", "key", "sign", "colour",
                    "icon", "to", "erase",
                ])
            return try trackerWorkflow(payload)
        case .describeTracker:
            try requireKeys(
                payload, kind: kind, required: [],
                optional: [
                    "epic", "task", "archive", "release", "deferred", "feed", "routine", "routine_archive",
                    "words",
                ])
            let epic = try payload["epic"].map(itemNumber)
            let task = try payload["task"].map(itemNumber)
            let archive = try payload["archive"].map(archiveQuery)
            let release = try payload["release"].map(itemNumber)
            let deferred = try payload["deferred"].map(archiveQuery)
            let routine = try payload["routine"].map(routineKey)
            let routineArchive = try payload["routine_archive"].map(archiveQuery)
            // One thing is read: an epic, a task, a release, a search of the
            // archive or one of the deferred tasks, a routine or a search of
            // their archive.
            let given = [
                epic != nil, task != nil, archive != nil, release != nil, deferred != nil, routine != nil,
                routineArchive != nil,
            ]
            guard given.filter({ $0 }).count <= 1 else { throw HelperRouteValidationError.invalidPayload }
            let feed = try nullable(payload["feed"], flag) ?? false
            if feed, task == nil, routine == nil { throw HelperRouteValidationError.invalidPayload }
            let words = try nullable(payload["words"], flag) ?? false
            if words, epic == nil, task == nil, release == nil { throw HelperRouteValidationError.invalidPayload }
            return .describeTracker(
                epic: epic, task: task, archive: archive, release: release, deferred: deferred, feed: feed,
                routine: routine, routineArchive: routineArchive, words: words)
        case .postTask:
            try requireKeys(payload, kind: kind, required: ["text"], optional: ["task", "epic", "release", "routine"])
            return .postTask(try trackerTarget(payload), text: try postText(payload["text"]))
        case .takeTask:
            // A release is taken with `take_release`.
            try requireKeys(payload, kind: kind, required: [], optional: ["task", "epic", "slug", "routine", "folder"])
            let target = try trackerTarget(payload)
            if case .routine = target, payload["slug"] != nil { throw HelperRouteValidationError.invalidPayload }
            return .takeTask(
                target, slug: try payload["slug"].map(trackerSlug), folder: try nullable(payload["folder"], copyFolder))
        case .setTask:
            try requireKeys(
                payload, kind: kind, required: ["status"],
                optional: [
                    "task", "epic", "release", "quote", "waits", "reason", "recommend", "recommend_reason",
                    "outcome", "files", "composition", "tracker_fields_known", TrackerFields.folderMarkKey,
                ])
            guard let status = TrackerStatus(rawValue: try string(payload["status"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            let target = try trackerTarget(payload)
            // A release's lead hands it over at a gate, nothing else.
            if case .release = target, status != .review { throw HelperRouteValidationError.invalidPayload }
            // waits goes with waiting, and waiting with waits, on a task
            // (task 135); an empty list is the desk's to refuse, by name.
            let waits = try nullable(payload["waits"], waitTasks) ?? []
            if (status == .waiting) != (payload["waits"] != nil) { throw HelperRouteValidationError.invalidPayload }
            if status == .waiting {
                guard case .task = target else { throw HelperRouteValidationError.invalidPayload }
            }
            // reason goes with review of a task: the session calls the owner
            // on any stage (task 72); and with the moves of a task out of
            // the plan and back (task 665) and out of a wait (task 668), of
            // which a blank one is none: the desk says what the owner's
            // setting asks.
            let planMove = status == .deferred || status == .open
            let reason = try nullable(payload["reason"]) { value -> String? in
                if planMove, case let .string(given) = value,
                   given.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
                return try requestReason(value)
            } ?? nil
            if reason != nil {
                guard [.review, .deferred, .open].contains(status), case .task = target else {
                    throw HelperRouteValidationError.invalidPayload
                }
            }
            // quote is read with waiting, and with deferred and open on a
            // task: it is deferred and put back into the plan on the owner's
            // words it quotes (tasks 187 and 665), and its wait lifted
            // (task 668). The tracker reads the owner's acceptance itself,
            // and a session started before task 170 may still send one with
            // done, left unread whatever it holds (the codex review of task
            // 170).
            var quoted = status == .waiting
            if status == .open || status == .deferred, case .task = target { quoted = true }
            let quote = quoted ? try nullable(payload["quote"], skipReason) : nil
            // recommend and recommend_reason go together with review: what
            // the session advises the owner to press, and why (task 267).
            let advised = try nullable(payload["recommend"]) { try string($0, maximum: 16) }
            let why = try nullable(payload["recommend_reason"], questionLine)
            var advice: TrackerStageAdvice?
            if advised != nil || why != nil {
                guard status == .review, let advised, let why,
                      let choice = TrackerStageAdvice.Choice(rawValue: advised)
                else { throw HelperRouteValidationError.invalidPayload }
                advice = TrackerStageAdvice(choice: choice, reason: why)
            }
            // outcome goes with review (task 322): what was done on the
            // stage handed over; the desk says when it is missing.
            let outcome = try nullable(payload["outcome"], stageOutcome)
            if outcome != nil, status != .review { throw HelperRouteValidationError.invalidPayload }
            // files go with review of a task (task 388): the stage's documents.
            let files = try nullable(payload["files"], gateFiles)
            if files != nil {
                guard status == .review, case .task = target else { throw HelperRouteValidationError.invalidPayload }
            }
            // composition goes with a release's handing over (task 419): the
            // tasks its lead summed up. Its want is the desk's to refuse, by
            // name.
            let composition = try nullable(payload["composition"], compositionTasks)
            if composition != nil {
                guard status == .review, case .release = target else { throw HelperRouteValidationError.invalidPayload }
            }
            return .setTask(
                target, status: status, quote: quote, waits: waits, reason: reason, advice: advice,
                outcome: outcome, fieldsKnown: try nullable(payload[TrackerFields.markKey], flag) ?? false,
                files: files, composition: composition,
                copyAsked: try nullable(payload[TrackerFields.folderMarkKey], flag) ?? false)
        case .takeRelease:
            try requireKeys(payload, kind: kind, required: ["release"])
            return .takeRelease(release: try itemNumber(payload["release"]))
        case .setRelease:
            try requireKeys(payload, kind: kind, required: ["release"], optional: ["title", "closed"])
            let edit: TrackerReleaseEdit
            // Exactly one of the two, and closing only as `true`.
            switch (payload["title"], payload["closed"]) {
            case let (title?, nil): edit = .title(try releaseTitle(title))
            case (nil, .bool(true)?): edit = .close
            default: throw HelperRouteValidationError.invalidPayload
            }
            return .setRelease(release: try itemNumber(payload["release"]), edit: edit)
        case .setType:
            try requireKeys(payload, kind: kind, required: ["task", "type"])
            return .setType(task: try itemNumber(payload["task"]), type: try taskType(payload["type"]))
        case .addEpic:
            try requireKeys(payload, kind: kind, required: ["title"], optional: ["text", "slug"])
            return .addEpic(
                title: try trackerTitle(payload["title"]),
                text: try payload["text"].map(trackerText),
                slug: try payload["slug"].map(trackerSlug)
            )
        case .addRelease:
            try requireKeys(payload, kind: kind, required: ["title"])
            return .addRelease(title: try releaseTitle(payload["title"] ?? .null))
        case .moveTask:
            // Exactly one of `epic` and `release` (task 419), always said: 0
            // is out of the epics or of the releases, so a key a client lost
            // never reads as that. `after` places a task among an epic's.
            if payload["release"] != nil {
                try requireKeys(payload, kind: kind, required: ["task", "release"], optional: ["from", "add"])
                let release = try integer(payload["release"])
                guard release >= 0 else { throw HelperRouteValidationError.invalidPayload }
                let (from, add) = try releaseMove(payload, target: release == 0 ? .none : .number(release))
                return .moveToRelease(
                    task: try itemNumber(payload["task"]), release: release == 0 ? nil : release, from: from, add: add)
            }
            try requireKeys(payload, kind: kind, required: ["task", "epic"], optional: ["after"])
            let epic = try integer(payload["epic"])
            guard epic >= 0 else { throw HelperRouteValidationError.invalidPayload }
            return .moveTask(
                task: try itemNumber(payload["task"]),
                epic: epic == 0 ? nil : epic,
                after: try nullable(payload["after"], itemNumber)
            )
        case .setRequest:
            try requireKeys(payload, kind: kind, required: ["text", "reason"], optional: ["task", "epic"])
            let target = try trackerTarget(payload)
            if case .release = target { throw HelperRouteValidationError.invalidPayload }
            let text = try trackerText(payload["text"])
            // A request a session wipes is more likely a slip than a wish.
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setRequest(target, text: text, reason: try requestReason(payload["reason"]))
        case .setTitle:
            try requireKeys(
                payload, kind: kind, required: ["from", "title", "reason"], optional: ["task", "epic", "quote"])
            let target = try trackerTarget(payload)
            if case .release = target { throw HelperRouteValidationError.invalidPayload }
            let title = TrackerTitleWish.plain(try trackerTitle(payload["title"]))
            guard title.count <= TrackerTitleWish.longest else { throw HelperRouteValidationError.invalidPayload }
            return .setTitle(
                target, from: try trackerTitle(payload["from"]), title: title,
                reason: try requestReason(payload["reason"]), quote: try nullable(payload["quote"], skipReason))
        case .setFields:
            try requireKeys(payload, kind: kind, required: ["fields"], optional: ["task", "epic", "expected"])
            return .setFields(
                try trackerTarget(payload),
                fields: try fieldValues(payload["fields"]),
                expected: try nullable(payload["expected"], fieldValues))
        case .offerTask:
            // An offer says what it is, why not here and what it risks: a
            // title alone is no offer (task 167).
            try requireKeys(
                payload, kind: kind, required: ["title", "text"],
                optional: [
                    "task", "epic", "project", "recommend", "reason", "verdict", "finding", TrackerFields.markKey,
                ])
            let target = try trackerTarget(payload)
            if case .release = target { throw HelperRouteValidationError.invalidPayload }
            let text = try trackerText(payload["text"])
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw HelperRouteValidationError.invalidPayload
            }
            let (advice, reasonFits) = try offerAdvice(payload)
            let verdict = try offerLine(payload["verdict"])
            return .offerTask(
                target, title: try trackerTitle(payload["title"]), text: text,
                project: try nullable(payload["project"], anotherProject), advice: advice,
                verdict: verdict.line, finding: try nullable(payload["finding"], itemNumber),
                asked: try nullable(payload[TrackerFields.markKey], flag) ?? false,
                unfit: (verdict.fits ? [] : ["verdict"]) + (reasonFits ? [] : ["reason"]))
        case .askOwner:
            let asked = ["question", "text", "options", "recommend", "reason", "verdict", "optional"]
            try requireKeys(payload, kind: kind, required: [], optional: Set(asked + ["task", "epic", "show"]))
            let target = try trackerTarget(payload)
            if case .release = target { throw HelperRouteValidationError.invalidPayload }
            // The tracker's own question whether to show the change (task
            // 266): the route refuses it with any of the session's words.
            if try nullable(payload["show"], newFlag) == true {
                return .askOwner(
                    target, question: TrackerQuestion(number: 0, title: "", text: "", by: ""), optional: true,
                    show: asked.filter { payload[$0].map { $0 != .null } ?? false })
            }
            guard payload["question"] != nil else { throw HelperRouteValidationError.invalidPayload }
            // A recommendation the question cannot bear, and a verdict or
            // reason too long, reach the route, which says why it refuses
            // them (task 266).
            let (reason, reasonFits) = try offerLine(payload["reason"])
            let (verdict, verdictFits) = try offerLine(payload["verdict"])
            return .askOwner(
                target,
                question: TrackerQuestion(
                    number: 0, title: try oneLineReason(payload["question"], longest: longestQuestion),
                    text: try nullable(payload["text"], trackerText) ?? "", by: "",
                    options: try nullable(payload["options"], questionOptions) ?? [],
                    recommended: try nullable(payload["recommend"], itemNumber), reason: reason, verdict: verdict),
                optional: try nullable(payload["optional"], flag) ?? false,
                unfit: (verdictFits ? [] : ["verdict"]) + (reasonFits ? [] : ["reason"]))
        case .setQuestion:
            // The owner's words close it, or the session takes it back: one
            // of the two.
            try requireKeys(
                payload, kind: kind, required: ["question"], optional: ["task", "epic", "answer", "quote", "withdraw"])
            let target = try trackerTarget(payload)
            if case .release = target { throw HelperRouteValidationError.invalidPayload }
            let answer = try nullable(payload["answer"], questionLine)
            let quote = try nullable(payload["quote"], trackerText)
            let withdraw = try nullable(payload["withdraw"], questionLine)
            let end: TrackerSessionsEnd
            switch (answer, quote, withdraw) {
            case let (answer?, quote?, nil): end = .answer(answer, quote: quote)
            case let (nil, nil, reason?): end = .withdraw(reason)
            default: throw HelperRouteValidationError.invalidPayload
            }
            return .setQuestion(target, number: try itemNumber(payload["question"]), end: end)
        case .answerComments:
            // Of a task, or of the session's own changes: these are asked
            // what waits with no answers (task 453).
            if payload["task"] == nil {
                try requireKeys(payload, kind: kind, required: ["answers"], optional: ["changes"])
                return .answerSessionComments(
                    try nullable(payload["changes"]) { try string($0, maximum: 16) },
                    answers: payload["answers"] == .array([]) ? [] : try commentAnswers(payload["answers"]))
            }
            try requireKeys(payload, kind: kind, required: ["task", "answers"])
            return .answerComments(
                task: try itemNumber(payload["task"]), answers: try commentAnswers(payload["answers"]))
        case .setOffer:
            // A task for later on the owner's words (task 204): the task
            // made for it already, or none to have the tracker make it.
            try requireKeys(payload, kind: kind, required: ["offer", "quote"], optional: ["task", "epic", "added"])
            let target = try trackerTarget(payload)
            if case .release = target { throw HelperRouteValidationError.invalidPayload }
            return .setOffer(
                target, offer: try itemNumber(payload["offer"]), added: try nullable(payload["added"], itemNumber),
                quote: try trackerText(payload["quote"]))
        case .proposeEdit:
            // An edit of a periodic task (task 334): what is not given stays.
            try requireKeys(
                payload, kind: kind, required: ["reason"],
                optional: [
                    "routine", "task", "verdict", "recommend", "recommend_reason", "base", "title", "text", "settings",
                    "script",
                ])
            let routine = try routineOnly(payload)
            let (verdict, verdictFits) = try offerLine(payload["verdict"])
            let (recommendReason, reasonFits) = try offerLine(payload["recommend_reason"])
            let recommend = try nullable(payload["recommend"]) { value -> RoutineEditDecision in
                guard let decision = RoutineEditDecision(rawValue: try string(value, maximum: 16)) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return decision
            }
            return .proposeEdit(
                routine: routine,
                proposal: RoutineEditProposal(
                    reason: try oneLineReason(payload["reason"], longest: longestOfferLine),
                    verdict: verdict, recommend: recommend, recommendReason: recommendReason,
                    base: try nullable(payload["base"]) { try string($0, maximum: 64) },
                    title: try nullable(payload["title"], trackerTitle),
                    text: try nullable(payload["text"], trackerText),
                    settings: try nullable(payload["settings"], editSettings) ?? [:],
                    script: try nullable(payload["script"], script)),
                unfit: (verdictFits ? [] : ["verdict"]) + (reasonFits ? [] : ["recommend_reason"]))
        case .setEdit:
            try requireKeys(
                payload, kind: kind, required: ["edit", "decision", "quote"], optional: ["routine", "task"])
            let routine = try routineOnly(payload)
            guard let decision = RoutineEditDecision(rawValue: try string(payload["decision"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setEdit(
                routine: routine, edit: try itemNumber(payload["edit"]), decision: decision,
                quote: try trackerText(payload["quote"]))
        case .setStage:
            // A session started before task 170 may still send quote: the
            // tracker reads the owner's words itself, and the key is left
            // unread.
            try requireKeys(
                payload, kind: kind, required: ["stage"],
                optional: [
                    "task", "epic", "release", "skip", "quote", "rework", "outcome", "files", "tracker_fields_known",
                    "folder", TrackerFields.folderMarkKey,
                ])
            let target = try trackerTarget(payload)
            let files = try nullable(payload["files"], gateFiles)
            if files != nil {
                guard case .task = target else { throw HelperRouteValidationError.invalidPayload }
            }
            return .setStage(
                target, stage: try stageName(payload["stage"]),
                skip: try nullable(payload["skip"], skipReason),
                rework: try nullable(payload["rework"], flag) ?? false,
                outcome: try nullable(payload["outcome"], stageOutcome),
                fieldsKnown: try nullable(payload[TrackerFields.markKey], flag) ?? false,
                files: files,
                copy: TrackerCopyNaming(
                    folder: try nullable(payload["folder"], copyFolder),
                    asked: try nullable(payload[TrackerFields.folderMarkKey], flag) ?? false))
        case .startReview, .reviewBrief:
            try requireKeys(
                payload, kind: kind, required: ["task", "folder"], optional: ["files", "reason", "quote"])
            return .startReview(
                task: try itemNumber(payload["task"]), folder: try copyFolder(payload["folder"]),
                files: try nullable(payload["files"], gateFiles), reason: try nullable(payload["reason"], skipReason),
                quote: try nullable(payload["quote"], skipReason))
        case .judgeBrief:
            return .judgeBrief(task: try itemNumber(payload["task"]))
        case .postReview:
            // The route reads the kinds of the fields; what they say, the
            // desk checks and names the field (`TrackerDesk.agentReview`).
            // The verdicts a session started before task 390 hands are not
            // read: the desk says who writes them.
            let verdicts: Set = [
                "reviewer", "model", "effort", "judge", "author", "findings", "bar", "corrected", "brief", "judge_brief",
            ]
            try requireKeys(
                payload, kind: kind, required: ["task"],
                optional: verdicts.union(["round", "fates", "no_round", "tracker_fields_known"]))
            _ = try nullable(payload[TrackerFields.markKey], flag)
            return .postReview(
                task: try itemNumber(payload["task"]),
                review: TrackerReviewPost(
                    round: try nullable(payload["round"], integer),
                    fates: try nullable(payload["fates"], reviewFates),
                    noRound: try nullable(payload["no_round"]) { try string($0, maximum: 8 * 1_024) },
                    hasVerdicts: verdicts.contains { payload[$0].map { $0 != .null } ?? false }))
        case .addTask:
            // The schedule's script is its own key: the window's settings
            // have none.
            var schedule = payload["schedule"]
            var script: String?
            // And so is its key (task 426), which the desk checks.
            var scheduleKey: String?
            if case var .object(fields)? = schedule {
                if let given = fields.removeValue(forKey: "script") {
                    script = try nullable(given, Self.script)
                }
                if let given = fields.removeValue(forKey: "key") {
                    scheduleKey = try nullable(given) { try string($0, maximum: 256) }
                }
                schedule = .object(fields)
            }
            try requireKeys(
                payload, kind: kind, required: ["title"],
                optional: [
                    "epic", "text", "slug", "type", "tags", "deferred", "project", "quote", "routine", "periodic",
                    "schedule", "fields",
                ])
            return .addTask(
                epic: try payload["epic"].map(itemNumber),
                title: try trackerTitle(payload["title"]),
                text: try payload["text"].map(trackerText),
                slug: try payload["slug"].map(trackerSlug),
                type: try nullable(payload["type"], taskType),
                tags: try nullable(payload["tags"], tagList) ?? [],
                deferred: try nullable(payload["deferred"], flag) ?? false,
                project: try nullable(payload["project"], anotherProject),
                quote: try nullable(payload["quote"], skipReason),
                // A key since task 426; a number, the run's routine before
                // the move apart, and `periodic` too: a session's
                // saqlume-mcp started before.
                routine: try nullable(payload["routine"] ?? payload["periodic"]) { value -> RoutineName in
                    if case .string = value { return .key(try routineKey(value)) }
                    return .number(try itemNumber(value))
                },
                schedule: try nullable(schedule) { try routineSettings($0, kind: kind) },
                script: script, scheduleKey: scheduleKey,
                // The values of the new task's fields (task 425), as
                // `set_fields` takes them.
                fields: try nullable(payload["fields"], fieldValues) ?? [:]
            )
        case .finishRun:
            try requireKeys(
                payload, kind: kind, required: ["outcome", "report"],
                optional: ["routine", "task", "details", "state", "next", "next_reason"])
            let routine = try routineName(payload)
            // `failed` is the helper's: a session's end says what it found.
            guard let outcome = RoutineOutcome(rawValue: try string(payload["outcome"], maximum: 16)),
                [.nothing, .found, .stopped].contains(outcome)
            else { throw HelperRouteValidationError.invalidPayload }
            let state = try nullable(payload["state"]) { value -> Data in
                guard let value, case .object = value, let data = try? JSONEncoder().encode(value),
                    RoutineFormat.isState(data)
                else { throw HelperRouteValidationError.invalidPayload }
                return data
            }
            let next = try nullable(payload["next"]) { value -> Date in
                guard let moment = RoutineFormat.moment(try string(value, maximum: 64)) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return moment
            }
            return .finishRun(
                routine: routine,
                outcome: outcome,
                report: try characters(payload["report"], maximum: 4_096),
                details: try nullable(payload["details"], trackerText),
                state: state, next: next,
                nextReason: try nullable(payload["next_reason"]) { try characters($0, maximum: 1_024) })
        case .runRoutine:
            try requireKeys(payload, kind: kind, required: [], optional: ["routine", "task"])
            return .runRoutine(routine: try routineOnly(payload))
        case .putFile:
            // `note` was the flag that said the file in the feed; the feed
            // always says it now, and a session that still sends the flag is
            // not refused for it.
            try requireKeys(
                payload, kind: kind, required: ["name"],
                optional: ["task", "epic", "release", "routine", "path", "text", "note", "project"]
            )
            let source: TrackerFileSource
            switch (payload["path"], payload["text"]) {
            case let (path?, nil): source = .copy(path: try filePath(path))
            case let (nil, text?): source = .text(try fileText(text))
            default: throw HelperRouteValidationError.invalidPayload
            }
            return .putFile(
                try trackerTarget(payload),
                name: try string(payload["name"], maximum: 1_024),
                source: source,
                project: try nullable(payload["project"], anotherProject)
            )
        case .trackerChange:
            try requireKeys(
                payload, kind: kind, required: ["project", "change"], optional: ["typing", "typing_process"])
            guard case let .object(change)? = payload["change"] else {
                throw HelperRouteValidationError.invalidPayload
            }
            // Absent is delivered: a window older than the note sends none.
            let delivered = try change["delivered"].map(flag) ?? true
            // A session as a task's header names its holder.
            let typing = try payload["typing"].map { value in
                guard let holder = LiveHelperDaemon.trackerHolder(try string(value, maximum: 1_024)) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return holder
            }
            // The console's process, with the console alone.
            let typingProcess = try trackerProcess(payload["typing_process"])
            if typingProcess != nil, typing == nil { throw HelperRouteValidationError.invalidPayload }
            return .trackerChange(
                project: try projectPath(payload["project"]), change: try trackerChange(change),
                delivered: delivered, typing: typing, typingProcess: typingProcess
            )
        }
    }

    // MARK: - Tracker

    /// A project folder as a whole path: the window sends the folder of a
    /// session or of the project itself. Spelled once, so that `/a/b/` and
    /// `/a//b` are the project `/a/b` and one desk serves them; `..` is
    /// refused rather than read, since a path that climbs is not one the
    /// window has.
    /// `from` and `add` of a move between releases (task 420): `from`, a
    /// release's number, the one the task leaves; `add`, a boolean, into
    /// the target beside the releases it is in. `add` goes with no `from`
    /// and a release to go into.
    private static func releaseMove(
        _ payload: [String: JSONValue], target: TrackerReleaseTarget
    ) throws -> (from: Int?, add: Bool) {
        let from = try payload["from"].map { try itemNumber($0) }
        var add = false
        if let value = payload["add"] {
            guard case let .bool(flag) = value else { throw HelperRouteValidationError.invalidPayload }
            add = flag
        }
        if add, from != nil || target == .none { throw HelperRouteValidationError.invalidPayload }
        return (from, add)
    }

    /// Whose changes are asked for, and the keys that say so: a task by its
    /// project and number, or a session (task 453), with the name of its
    /// record where that [hasRecord].
    private static func changeSubject(
        _ payload: [String: JSONValue], hasRecord: Bool
    ) throws -> (subject: ChangeSubject, named: Set<String>) {
        guard payload["session"] != nil else {
            guard payload["project"] != nil, payload["number"] != nil else {
                throw HelperRouteValidationError.invalidPayload
            }
            return (
                .task(project: try projectPath(payload["project"]), number: try itemNumber(payload["number"])),
                ["project", "number"]
            )
        }
        let session = try string(payload["session"], maximum: 128)
        guard ChangeOwner.isSession(session) else { throw HelperRouteValidationError.invalidPayload }
        guard hasRecord else { return (.session(session, record: nil), ["session"]) }
        return (.session(session, record: try string(payload["record"], maximum: 16)), ["session", "record"])
    }

    /// A project's queue as the snapshot names it.
    private static func queueKey(_ value: JSONValue?) throws -> QueueKey {
        guard case let .object(fields)? = value, Set(fields.keys) == ["project", "name"] else {
            throw HelperRouteValidationError.invalidPayload
        }
        return .project(root: try projectPath(fields["project"]), name: try queueName(fields["name"]))
    }

    private static func queueName(_ value: JSONValue?) throws -> String {
        let name = try string(value, maximum: 1_024)
        guard LandingBranch.isQueue(name) else { throw HelperRouteValidationError.invalidPayload }
        return name
    }

    private static func projectPath(_ value: JSONValue?) throws -> String {
        let path = try string(value, maximum: 4_096)
        guard path.hasPrefix("/"), isPrintable(path) else {
            throw HelperRouteValidationError.invalidPayload
        }
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            guard part != ".." else { throw HelperRouteValidationError.invalidPayload }
            parts.append(part)
        }
        return "/" + parts.joined(separator: "/")
    }

    /// `tracker_workflow`: `scope` only with `replace_with_standard`, which
    /// needs it. `project` is required to copy, forget or replace the
    /// project's file; any other action takes one as the context of its
    /// answer — the files of that project described — and writes nothing
    /// by it: the ⋯ dialog's «View» and «Replace» over the owner's file
    /// keep the project's file in view (task 9, fix round 1).
    private static func trackerWorkflow(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
        let name = try string(payload["action"], maximum: 32)
        let scope = try payload["scope"].map { value -> TrackerWorkflowScope in
            guard let scope = TrackerWorkflowScope(rawValue: try string(value, maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return scope
        }
        let project = try payload["project"].map { try projectPath($0) }
        let action: TrackerWorkflowAction
        switch (name, scope) {
        case ("describe", nil): action = .describe
        case ("show_standard", nil): action = .showStandard
        case ("edit_user", nil): action = .editUser
        case ("copy_user", nil): action = .copyUser
        case ("extend_project", nil): action = .extendProject
        case ("show_effective", nil): action = .showEffective
        case ("reset_user", nil): action = .resetUser
        case ("copy_to_project", nil): action = .copyToProject
        case ("forget_project", nil): action = .forgetProject
        case ("replace_with_standard", let scope?): action = .replaceWithStandard(scope)
        case ("add_stage_note", nil): action = try stageNote(.add, payload)
        case ("drop_stage_note", nil): action = try stageNote(.drop, payload)
        case ("dismiss_return", nil): action = try stageNote(.dismiss, payload)
        case ("new_type", nil):
            action = .newType(
                name: try string(payload["name"], maximum: 1_024), base: try nullable(payload["base"], taskType),
                sign: try nullable(payload["sign"], typeSign), colour: try nullable(payload["colour"], typeColour),
                icon: try nullable(payload["icon"], filePath))
        case ("type_look", nil):
            action = .typeLook(
                key: try taskType(payload["key"]), sign: try nullable(payload["sign"], typeSign),
                colour: try nullable(payload["colour"], typeColour), icon: try nullable(payload["icon"], filePath))
        case ("type_use", nil): action = .typeUse(key: try taskType(payload["key"]))
        case ("drop_type", nil):
            guard case .bool(let erase)? = payload["erase"] else { throw HelperRouteValidationError.invalidPayload }
            action = .dropType(
                key: try taskType(payload["key"]), to: try nullable(payload["to"], taskType), erase: erase)
        case ("offer_type", nil): action = .offerType(key: try taskType(payload["key"]))
        case ("default_type", nil): action = .defaultType(key: try taskType(payload["key"]))
        case ("short_name", nil): action = .shortName(try nullable(payload["name"], shortName))
        default: throw HelperRouteValidationError.invalidPayload
        }
        if case .stageNote = action {
        } else if ["stage", "task", "at", "nth", "text"].contains(where: { payload[$0] != nil }) {
            throw HelperRouteValidationError.invalidPayload
        }
        let typeFields: [String]
        switch action {
        case .newType: typeFields = ["name", "base", "sign", "colour", "icon"]
        case .typeLook: typeFields = ["key", "sign", "colour", "icon"]
        case .typeUse, .offerType, .defaultType: typeFields = ["key"]
        case .dropType: typeFields = ["key", "to", "erase"]
        case .shortName: typeFields = ["name"]
        default: typeFields = []
        }
        if ["name", "base", "key", "sign", "colour", "icon", "to", "erase"].contains(where: {
            payload[$0] != nil && !typeFields.contains($0)
        }) {
            throw HelperRouteValidationError.invalidPayload
        }
        switch action {
        case .copyToProject, .extendProject, .forgetProject, .replaceWithStandard(.project), .stageNote, .newType,
            .typeLook, .typeUse, .dropType, .offerType, .defaultType, .shortName:
            guard project != nil else { throw HelperRouteValidationError.invalidPayload }
        case .describe, .showStandard, .showEffective, .editUser, .copyUser, .resetUser,
            .replaceWithStandard(.user):
            break
        }
        return .trackerWorkflow(project: project, action: action)
    }

    /// A project's short name (task 533), composed as the words that name
    /// its tasks are compared.
    private static func shortName(_ value: JSONValue?) throws -> String {
        let word = try string(value, maximum: 1_024).precomposedStringWithCanonicalMapping
        guard TrackerSessionNaming.isShortName(word) else { throw HelperRouteValidationError.invalidPayload }
        return word
    }

    /// A sign of the set by its name (task 424), as a type's file names it.
    private static func typeSign(_ value: JSONValue?) throws -> String {
        guard let sign = TrackerTypeSigns.table[try string(value, maximum: 64)] else {
            throw HelperRouteValidationError.invalidPayload
        }
        return sign
    }

    /// A colour of the palette of sections by its name (task 424).
    private static func typeColour(_ value: JSONValue?) throws -> String {
        let word = try string(value, maximum: 64)
        guard TrackerTypeColours.names.contains(word) else { throw HelperRouteValidationError.invalidPayload }
        return word
    }

    /// A press on a stage's notes (task 103): the stage's key, the return's
    /// task and its time as a feed writes it, and for a rule its text — as
    /// long as a file the window may send; its one line is checked by the
    /// desk's rules (`TrackerWorkflowNotes.note`).
    private static func stageNote(
        _ action: TrackerWorkflowNotes.Action, _ payload: [String: JSONValue]
    ) throws -> TrackerWorkflowAction {
        let stage = try string(payload["stage"], maximum: 64)
        guard TrackerStageRules.isKey(stage), case let .number(task)? = payload["task"], task >= 1,
            task == task.rounded(), task <= Double(Int32.max)
        else { throw HelperRouteValidationError.invalidPayload }
        let at = try string(payload["at"], maximum: 26)
        // Exactly as a feed writes it, `YYYY-MM-DD HH:MM:SS ±HH:MM`, from
        // before task 164 without the seconds and from before task 163
        // without the offset too, and a real time: a mark of
        // any other shape is read back by nothing (review of task 103,
        // finding 12).
        guard TrackerFormat.isEntryTime(at) else { throw HelperRouteValidationError.invalidPayload }
        // The return's number in its minute (task 163); none is the first.
        var nth = 1
        if let value = payload["nth"] {
            guard case let .number(number) = value, number >= 1, number == number.rounded(),
                number <= Double(Int32.max)
            else { throw HelperRouteValidationError.invalidPayload }
            nth = Int(number)
        }
        let text: String?
        switch (action, payload["text"]) {
        case (.add, let value?): text = try string(value, maximum: 4096)
        case (.add, nil): throw HelperRouteValidationError.invalidPayload
        case (_, nil): text = nil
        case (_, _?): throw HelperRouteValidationError.invalidPayload
        }
        return .stageNote(
            action, stage: stage, key: TrackerWorkflowNotes.Key(task: Int(task), at: at, nth: nth), text: text)
    }

    /// The number of a task or an epic: its folder's name begins with it.
    private static func itemNumber(_ value: JSONValue?) throws -> Int {
        let number = try integer(value)
        guard number > 0 else { throw HelperRouteValidationError.invalidPayload }
        return number
    }

    /// The version of the archive index the window read: a git blob hash.
    private static func archiveVersion(_ value: JSONValue?) throws -> String {
        let version = try string(value, maximum: 64)
        guard !version.isEmpty, version.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return version.lowercased()
    }

    /// What the owner typed into the archive's search; empty is every row.
    private static func archiveQuery(_ value: JSONValue?) throws -> String {
        let query = try characters(value, maximum: 1_024)
        guard !query.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
        return query
    }

    /// A position in the archive's ordered rows, as the last page said it:
    /// decimal digits in a string.
    private static func archiveCursor(_ value: JSONValue?) throws -> Int {
        let cursor = try string(value, maximum: 10)
        guard !cursor.isEmpty, cursor.allSatisfy({ $0.isASCII && $0.isNumber }), let position = Int(cursor)
        else { throw HelperRouteValidationError.invalidPayload }
        return position
    }

    /// Exactly one of `task`, `epic` and `release`; a route whose key list
    /// has no `release` never reads one.
    private static func trackerTarget(_ payload: [String: JSONValue]) throws -> TrackerTarget {
        switch (payload["task"], payload["epic"], payload["release"], payload["routine"]) {
        case let (task?, nil, nil, nil): .task(try itemNumber(task))
        case let (nil, epic?, nil, nil): .epic(try itemNumber(epic))
        case let (nil, nil, release?, nil): .release(try itemNumber(release))
        case let (nil, nil, nil, routine?): .routine(try routineKey(routine))
        default: throw HelperRouteValidationError.invalidPayload
        }
    }

    /// A routine's key (task 426): a string by `RoutineKey`'s rules. One
    /// that breaks them is refused as the tracker refuses it, the session
    /// told why.
    static func routineKey(_ value: JSONValue?) throws -> RoutineKey {
        let text = try string(value, maximum: 256)
        guard let key = RoutineKey(text) else { throw TrackerRefusal.routineBadKey(text) }
        return key
    }

    /// `routine` of a session's tool that names a routine, or the number of
    /// the run's routine before the move apart under `task` (`RoutineName`).
    private static func routineName(_ payload: [String: JSONValue]) throws -> RoutineName {
        switch (payload["routine"], payload["task"]) {
        case let (routine?, nil): .key(try routineKey(routine))
        case let (nil, task?): .number(try itemNumber(task))
        default: throw HelperRouteValidationError.invalidPayload
        }
    }

    /// `routine` of a tool only of routines; `task`, a session's
    /// `saqlume-mcp` of before task 426, is told to call by key.
    private static func routineOnly(_ payload: [String: JSONValue]) throws -> RoutineKey {
        if payload["task"] != nil { throw TrackerRefusal.routineByKey(nil) }
        return try routineKey(payload["routine"])
    }

    /// A release's title as `set_release` gives it, its version: trimmed,
    /// 1 to `TrackerReleaseEdit.longestTitle` characters, on one line, as
    /// the header holds it.
    private static func releaseTitle(_ value: JSONValue) throws -> String {
        let title = try string(value, maximum: 1_024).trimmingCharacters(in: .whitespaces)
        guard (1...TrackerReleaseEdit.longestTitle).contains(title.count), isPrintable(title) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return title
    }

    /// The most characters a session's entry has, trimmed.
    static let mostPostCharacters = 20_000

    /// A session's entry, trimmed: something, and at most
    /// `mostPostCharacters` characters. The desk takes it as it comes.
    private static func postText(_ value: JSONValue?) throws -> String {
        let text = try trackerText(value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...mostPostCharacters).contains(text.count) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return text
    }

    /// The epic's tasks on review the window asked the owner about before
    /// closing it: item numbers, as many as an epic may hold in a line.
    private static func seenTasks(_ value: JSONValue?) throws -> [Int] {
        guard case let .array(values)? = value, values.count <= 10_000 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map(itemNumber)
    }

    /// The tasks a task waits on (task 135): item numbers, at most 100.
    /// A working copy a session names, by its absolute path.
    private static func copyFolder(_ value: JSONValue?) throws -> String {
        let folder = try string(value, maximum: 4_096)
        guard folder.hasPrefix("/") else { throw HelperRouteValidationError.invalidPayload }
        return folder
    }

    /// The documents of a stage (task 388): names of the task's files, one
    /// to `TrackerDesk.mostGateFiles`; which of them the task has, the desk
    /// says by name.
    private static func gateFiles(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, !values.isEmpty, values.count <= TrackerDesk.mostGateFiles else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { try string($0, maximum: 1_024) }
    }

    /// A release's composition as its lead names it: task numbers, a
    /// release's worth.
    private static func compositionTasks(_ value: JSONValue?) throws -> [Int] {
        guard case let .array(values)? = value, values.count <= 1_000 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map(itemNumber)
    }

    private static func waitTasks(_ value: JSONValue?) throws -> [Int] {
        guard case let .array(values)? = value, values.count <= 100 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map(itemNumber)
    }

    /// A session as a task's header names its holder, `<vendor> <id>`.
    private static func sessionHolder(_ value: JSONValue?) throws -> LeaseHolder {
        guard let holder = LiveHelperDaemon.trackerHolder(try string(value, maximum: 1_024)) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return holder
    }

    /// The ids of the notes the window borrowed (`tracker_notes_take`):
    /// names of the box's files, at most 1 000 in one word.
    private static func noteIDs(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= 1_000 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { try noteID($0) }
    }

    private static func noteID(_ value: JSONValue?) throws -> String {
        let id = try string(value, maximum: 1_024)
        guard !id.isEmpty, !id.contains("/"), !id.hasPrefix(".") else {
            throw HelperRouteValidationError.invalidPayload
        }
        return id
    }

    /// The ids of calls about limits, as `LimitCallBook` makes them.
    private static func limitCallIDs(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= 1_000 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { try string($0, maximum: 1_024) }
    }

    /// The ids of a tracker's events the window printed: `<number>-<count>`,
    /// as `TrackerDesk` makes them, at most 1 000 in one word.
    private static func eventIDs(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= 1_000 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { value in
            let id = try string(value, maximum: RoutineKey.longest + 21)
            guard isRunID(id) else { throw HelperRouteValidationError.invalidPayload }
            return id
        }
    }

    /// The window's "Accept stage": the wait it was pressed in, as the
    /// header's `wait` said it.
    private static func waitNumber(_ value: JSONValue?) throws -> Int {
        let number = try integer(value)
        guard number >= 0 else { throw HelperRouteValidationError.invalidPayload }
        return number
    }

    /// The stage a session asks for: one printable line, at most 64 bytes,
    /// so that the refusal naming a stage the workflow lacks stays short.
    /// Whether the workflow has it is the desk's to say.
    private static func stageName(_ value: JSONValue?) throws -> String {
        let stage = try string(value, maximum: 64)
        guard !stage.isEmpty, isPrintable(stage) else { throw HelperRouteValidationError.invalidPayload }
        return stage
    }

    /// Why a session passes stages over. The desk takes at most
    /// `TrackerStageRules.longestReason` characters and says so; the route
    /// only bounds what it reads.
    private static func skipReason(_ value: JSONValue?) throws -> String {
        let reason = try string(value, maximum: 8 * 1_024)
        guard !reason.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
        return reason
    }

    /// Why a session edits a request (task 155): one line of at most
    /// `longestRequestReason` characters, its line breaks and tabs made
    /// spaces, as the note of the edit says it.
    private static func requestReason(_ value: JSONValue?) throws -> String {
        try oneLineReason(value, longest: longestRequestReason)
    }

    /// What was done on a stage (task 322): its line breaks and tabs made
    /// spaces, the ends trimmed. An empty one or one past
    /// `TrackerFields.longestOutcome` is the desk's to refuse by name
    /// (`tracker_stage_outcome`), so the route takes up to 8 KiB.
    private static func stageOutcome(_ value: JSONValue?) throws -> String {
        let given = try string(value, maximum: 8 * 1_024)
        guard !given.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
        return given.unicodeScalars.map { CharacterSet.whitespacesAndNewlines.contains($0) ? " " : String($0) }
            .joined().trimmingCharacters(in: .whitespaces)
    }

    /// Something of at most [longest] characters on one line: line breaks
    /// and tabs made spaces, the ends trimmed.
    private static func oneLineReason(_ value: JSONValue?, longest: Int) throws -> String {
        let given = try string(value, maximum: 8 * 1_024)
        let reason = given.unicodeScalars.map { CharacterSet.whitespacesAndNewlines.contains($0) ? " " : String($0) }
            .joined().trimmingCharacters(in: .whitespaces)
        guard (1...longest).contains(reason.count), !reason.contains("\u{0}") else {
            throw HelperRouteValidationError.invalidPayload
        }
        return reason
    }

    /// The longest reason of `set_request`, in characters.
    static let longestRequestReason = 500

    /// The recommendation of `offer_task` (task 185): `recommend`, one of
    /// the owner's three decisions, and `reason` (`offerLine`), empty the
    /// same as not given. Nil with no decision and with a reason alone; a
    /// reason that does not fit is left out, and `fits` says so: the route
    /// refuses the offer in words that name the field
    /// (`TrackerRefusal.offerLineUnfit`), where an invalid payload would
    /// leave the session guessing (task 266).
    private static func offerAdvice(
        _ payload: [String: JSONValue]
    ) throws -> (advice: TrackerOfferAdvice?, fits: Bool) {
        let (reason, fits) = try offerLine(payload["reason"])
        guard let recommend = try nullable(payload["recommend"], { try string($0, maximum: 16) }) else {
            return (nil, fits)
        }
        guard let decision = TrackerOfferState(rawValue: recommend),
              TrackerOfferState.decisions.contains(decision)
        else {
            throw HelperRouteValidationError.invalidPayload
        }
        return (TrackerOfferAdvice(decision: decision, reason: reason), fits)
    }

    /// A line an offer carries, its judge's verdict or the reason of its
    /// recommendation: its line breaks and tabs made spaces, nil when there
    /// is none, when it is empty or when it does not fit in
    /// `longestOfferLine` characters, which `fits` tells apart. Only what is
    /// no text at all is an invalid payload.
    private static func offerLine(_ value: JSONValue?) throws -> (line: String?, fits: Bool) {
        switch value {
        case nil, .null: return (nil, true)
        case let .string(given):
            let line = given.unicodeScalars.map {
                CharacterSet.whitespacesAndNewlines.contains($0) ? " " : String($0)
            }.joined().trimmingCharacters(in: .whitespaces)
            guard line.count <= longestOfferLine, !line.contains("\u{0}") else { return (nil, false) }
            return (line.isEmpty ? nil : line, true)
        default: throw HelperRouteValidationError.invalidPayload
        }
    }

    /// The settings an edit of a periodic task names (task 334): a header
    /// key with a string, a limit in seconds as a number too, or null to
    /// take one away. The desk refuses a key it does not know.
    private static func editSettings(_ value: JSONValue?) throws -> [String: String?] {
        guard case let .object(fields)? = value, fields.count <= RoutineEdits.keys.count else {
            throw HelperRouteValidationError.invalidPayload
        }
        var settings: [String: String?] = [:]
        for (key, field) in fields {
            switch field {
            case .null: settings[key] = .some(nil)
            case let .string(text) where text.utf8.count <= 8 * 1_024: settings[key] = text
            case .number where key == "limit": settings[key] = RoutineFormat.limitText(try integer(field))
            default: throw HelperRouteValidationError.invalidPayload
            }
        }
        return settings
    }

    /// The longest verdict of an offer's judge, and the longest reason of
    /// its recommendation, in characters.
    static let longestOfferLine = 300

    /// A line of a session's question (task 267), the reason of its
    /// recommendation, the owner's answer or why it is taken back: one line
    /// of at most `longestOfferLine` characters, never empty; any other is an
    /// invalid payload.
    private static func questionLine(_ value: JSONValue?) throws -> String {
        try oneLineReason(value, longest: longestOfferLine)
    }

    /// The longest question to the owner, in characters (task 267).
    static let longestQuestion = 300

    /// The answers a question offers: each one line, told apart, at most
    /// `TrackerQuestion.mostOptions` of them.
    private static func questionOptions(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= TrackerQuestion.mostOptions else {
            throw HelperRouteValidationError.invalidPayload
        }
        let options = try values.map { try oneLineReason($0, longest: TrackerQuestion.longestOption) }
        guard Set(options).count == options.count else { throw HelperRouteValidationError.invalidPayload }
        return options
    }

    /// The findings of `post_review` a session decides otherwise than the
    /// judge advised.
    /// The answers of `answer_comments`, one to a comment (task 382).
    private static func commentAnswers(_ value: JSONValue?) throws -> [TrackerCommentAnswer] {
        guard case let .array(list)? = value, (1...TrackerLineComments.mostComments).contains(list.count) else {
            throw HelperRouteValidationError.invalidPayload
        }
        let answers = try list.map { one in
            guard case let .object(fields) = one, Set(fields.keys).isSubset(of: ["comment", "packet", "fixed", "text"])
            else { throw HelperRouteValidationError.invalidPayload }
            let text = (try nullable(fields["text"], trackerText) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count <= TrackerLineComments.longestWords else { throw HelperRouteValidationError.invalidPayload }
            return TrackerCommentAnswer(
                comment: try itemNumber(fields["comment"]), packet: try itemNumber(fields["packet"]),
                fixed: try flag(fields["fixed"]), text: text)
        }
        guard Set(answers.map(\.comment)).count == answers.count else { throw HelperRouteValidationError.invalidPayload }
        return answers
    }

    private static func reviewFates(_ value: JSONValue?) throws -> [TrackerFateGiven] {
        guard case let .array(items)? = value, items.count <= 1_000 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try items.map { item in
            guard case let .object(fields) = item else { throw HelperRouteValidationError.invalidPayload }
            try requireKeys(
                fields, kind: .postReview, required: ["finding", "fate", "reason"], optional: ["task"])
            guard let fate = TrackerFindingFate(rawValue: try string(fields["fate"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return TrackerFateGiven(
                finding: try itemNumber(fields["finding"]), fate: fate,
                task: try nullable(fields["task"], itemNumber),
                reason: try string(fields["reason"], maximum: 8 * 1_024))
        }
    }

    /// Tags as the owner typed them between commas: the helper cuts each to
    /// a tag (`TrackerFormat.tags`), so a tag of `tagLength` characters, each
    /// of several scalars, fits.
    private static func tagList(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= 64 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { value in
            let tag = try string(value, maximum: 2048)
            guard !tag.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
            return tag
        }
    }

    /// The values of a task's fields as the window or a session gives them
    /// (task 425): an object of at most `TrackerTypeField.mostFields` keys,
    /// each by the rule of a field's key, a string and the strings of a list
    /// bounded. Whether a field takes a value is the desk's to say, by the
    /// type: a value of another kind, a number or an object, goes to it
    /// too, for its refusal to name the field and the form it takes
    /// (`tracker_bad_field_value`), and so does a list of them.
    static func fieldValues(_ value: JSONValue?) throws -> [String: JSONValue] {
        guard case let .object(fields)? = value, fields.count <= TrackerTypeField.mostFields else {
            throw HelperRouteValidationError.invalidPayload
        }
        for (key, field) in fields {
            guard TrackerTypeField.isValidKey(key) else { throw HelperRouteValidationError.invalidPayload }
            switch field {
            case .string(let text):
                guard text.utf8.count <= 4096, !text.contains("\u{0}") else {
                    throw HelperRouteValidationError.invalidPayload
                }
            case .array(let items):
                guard items.count <= TrackerTypeField.mostOptions else {
                    throw HelperRouteValidationError.invalidPayload
                }
                for case .string(let text) in items {
                    guard text.utf8.count <= 256, !text.contains("\u{0}") else {
                        throw HelperRouteValidationError.invalidPayload
                    }
                }
            case .null, .bool, .number, .object: continue
            }
        }
        return fields
    }

    /// The name a session gives a task's folder; the desk makes it a slug.
    private static func trackerSlug(_ value: JSONValue?) throws -> String {
        let slug = try string(value, maximum: 256)
        guard isPrintable(slug) else { throw HelperRouteValidationError.invalidPayload }
        return slug
    }

    /// A file to copy, as a whole path: the route resolves it and keeps it
    /// inside the project.
    private static func filePath(_ value: JSONValue?) throws -> String {
        let path = try string(value, maximum: 4_096)
        guard path.hasPrefix("/"), !path.contains("\u{0}") else {
            throw HelperRouteValidationError.invalidPayload
        }
        return path
    }

    /// Another project a session writes into (task 93), as the session
    /// gives it. A relative path or one that is no project is not the
    /// route's to refuse: the desk says `tracker_not_a_project` for it.
    private static func anotherProject(_ value: JSONValue?) throws -> String {
        let path = try string(value, maximum: 4_096)
        guard !path.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
        return path
    }

    /// The text of a file a session puts. Bounded by the socket's line; the
    /// desk holds it to a megabyte and says so.
    private static func fileText(_ value: JSONValue?) throws -> String {
        let text = try string(value, maximum: 2 * 1_024 * 1_024)
        guard !text.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
        return text
    }

    /// An entry of a feed as the window names it: its place and heading.
    private static func entryName(_ object: [String: JSONValue]) throws
        -> (entry: Int, at: String, author: String)
    {
        let entry = try integer(object["entry"])
        guard entry >= 0 else { throw HelperRouteValidationError.invalidPayload }
        return (
            entry, try string(object["at"], maximum: 64),
            try string(object["author"], maximum: 1_024)
        )
    }

    /// The pictures a comment takes at most, new and kept: `trackerMostPictures`
    /// of the window (the owner's word of 2026-11-20: «подними до 64 и пусть
    /// окно само говорит про предел»).
    static let mostCommentPictures = 64

    /// The names of pictures an entry shows, `img-N.ext`.
    private static func pictureNames(_ value: JSONValue?) throws -> [String] {
        guard case let .array(items)? = value, items.count <= mostCommentPictures else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try items.map { item in
            let name = try string(item, maximum: 64)
            guard name.hasPrefix("img-"), !name.contains("/") else {
                throw HelperRouteValidationError.invalidPayload
            }
            return name
        }
    }

    /// A title the owner typed: something, and short enough to be a title.
    /// The desk puts it on one line.
    private static func trackerTitle(_ value: JSONValue?) throws -> String {
        let title = try string(value, maximum: 1_024)
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !title.contains("\u{0}") else {
            throw HelperRouteValidationError.invalidPayload
        }
        return title
    }

    /// A holder as a task's header names it, `claude <id>` or
    /// `codex <thread>`: one line, a vendor, a space and an id.
    private static func trackerHolder(_ value: JSONValue?) throws -> String {
        let holder = try string(value, maximum: 256)
        let parts = holder.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 2, ["claude", "codex"].contains(parts[0]), !parts[1].isEmpty,
              isPrintable(holder)
        else { throw HelperRouteValidationError.invalidPayload }
        return holder
    }

    /// The process of a row as the window has it from the helper's events
    /// (`LiveHelperDaemon.processObject`): its pid and start time, of the
    /// helper's own user. Absent or null, none (task 179).
    private static func trackerProcess(_ value: JSONValue?) throws -> ProcessIdentity? {
        guard let value, value != .null else { return nil }
        guard case let .object(object) = value, Set(object.keys) == ["pid", "start_time"],
              let pid = Int32(exactly: try integer(object["pid"])), pid > 0,
              let start = UInt64(exactly: try integer(object["start_time"]))
        else { throw HelperRouteValidationError.invalidPayload }
        return ProcessIdentity(pid: pid, startTime: start, uid: getuid())
    }

    /// A request or a comment, lines and all. Bounded under the socket's line,
    /// which also carries the rest of the request.
    private static func trackerText(_ value: JSONValue?) throws -> String {
        let text = try string(value, maximum: 512 * 1_024)
        guard !text.contains("\u{0}") else { throw HelperRouteValidationError.invalidPayload }
        return text
    }

    /// The owner's comments on the lines a task changed, sent together (task
    /// 382). The window cuts the code and the words to the limits, so one
    /// past them is no packet of its making.
    private static func linePacket(_ value: JSONValue?, kind: HelperRouteKind) throws -> TrackerLinePacket {
        guard case let .object(packet)? = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(packet, kind: kind, required: ["id", "comments"], optional: ["words"])
        guard case let .array(comments)? = packet["comments"],
              (1...TrackerLineComments.mostComments).contains(comments.count)
        else { throw HelperRouteValidationError.invalidPayload }
        func words(_ value: JSONValue?) throws -> String {
            let words = try trackerText(value)
            guard words.count <= TrackerLineComments.longestWords else {
                throw HelperRouteValidationError.invalidPayload
            }
            return words
        }
        func id(_ value: JSONValue?) throws -> String {
            let id = try string(value, maximum: 64)
            guard !id.isEmpty, isPrintable(id) else { throw HelperRouteValidationError.invalidPayload }
            return id
        }
        return TrackerLinePacket(
            id: try id(packet["id"]), words: try nullable(packet["words"], words) ?? "",
            comments: try comments.map { value in
                guard case let .object(comment) = value else { throw HelperRouteValidationError.invalidPayload }
                let text = try words(comment["text"])
                guard text.contains(where: { !$0.isWhitespace }) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                // Words added to a comment sent before, or a new one.
                if comment["comment"] != nil {
                    try requireKeys(comment, kind: kind, required: ["comment", "text"])
                    return .init(what: .more(comment: try itemNumber(comment["comment"])), text: text)
                }
                try requireKeys(comment, kind: kind, required: ["id", "place", "text"])
                return .init(what: .new(id: try id(comment["id"]), place: try linePlace(comment["place"])), text: text)
            })
    }

    /// The most texts asked to be kept at once: two sides of as many
    /// comments as a packet has.
    private static let maximumKeptTexts = 2 * TrackerLineComments.mostComments

    private static func blobName(_ value: JSONValue?) throws -> String {
        let name = try string(value, maximum: 64)
        guard [40, 64].contains(name.count), name.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    private static func linePlace(_ value: JSONValue?) throws -> TrackerLinePlace {
        guard let value, let place = TrackerLinePlace(value), place.file.utf8.count <= 4_096,
              !place.file.contains("\u{0}"), place.code.count <= TrackerLineComments.mostCode,
              place.code.allSatisfy({
                  $0.count <= TrackerLineComments.longestCode && !$0.unicodeScalars.contains { $0 == "\n" || $0 == "\0" }
              }),
              [place.old, place.now].allSatisfy({ side in
                  side.map { $0.blob.count <= 64 && $0.blob.allSatisfy { $0.isASCII && $0.isHexDigit } } ?? true
              })
        else { throw HelperRouteValidationError.invalidPayload }
        return place
    }

    /// A periodic task's settings as the window sends them; what they do
    /// not take (`RoutineSettings.refusal`) the desk refuses with its code.
    private static func routineSettings(
        _ value: JSONValue?, kind: HelperRouteKind = .trackerChange
    ) throws -> RoutineSettings {
        guard case let .object(fields)? = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(
            fields, kind: kind, required: ["rule", "runner"],
            optional: ["zone", "command", "agent", "login", "model", "limit", "when", "on_return", "place"])
        guard let runner = RoutineRunner(rawValue: try string(fields["runner"], maximum: 32)) else {
            throw HelperRouteValidationError.invalidPayload
        }
        func text(_ key: String, _ maximum: Int) throws -> String? {
            try nullable(fields[key]) { try string($0, maximum: maximum) }
        }
        return RoutineSettings(
            rule: try string(fields["rule"], maximum: RoutineRule.longest), zone: try text("zone", 64), runner: runner,
            command: try text("command", 16 * 1_024), agent: try text("agent", 32),
            login: try text("login", 4_096), model: try text("model", 128),
            limit: try nullable(fields["limit"], integer),
            when: try text("when", 32), setsWhen: fields["when"] != nil,
            onReturn: try text("on_return", 32), setsOnReturn: fields["on_return"] != nil,
            place: try text("place", 32), setsPlace: fields["place"] != nil)
    }

    /// The kinds of a change of the owner's that name a routine by
    /// `routine` in the place of `number` (task 426), made on its feed and
    /// files as on a task's (`TrackerChange.routineFeed`).
    private static let routineFeedKinds: Set = ["edit", "comment", "edit_entry", "delete_entry", "delete_file"]

    private static func trackerChange(_ change: [String: JSONValue]) throws -> TrackerChange {
        let kind = HelperRouteKind.trackerChange
        guard case let .string(name)? = change["kind"] else {
            throw HelperRouteValidationError.invalidPayload
        }
        if let routine = change["routine"] {
            let key = try routineKey(routine)
            switch name {
            case _ where routineFeedKinds.contains(name):
                guard change["number"] == nil else { throw HelperRouteValidationError.invalidPayload }
                var inner = change
                inner["routine"] = nil
                // Read as a task's, then made out to the routine.
                inner["number"] = .number(1)
                guard let made = try trackerChange(inner).madeOut(to: TrackerDesk.routineFeedNumber) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return .routineFeed(key: key, change: made)
            case "remove":
                try requireKeys(change, kind: kind, required: ["kind", "routine"], optional: ["delivered"])
                return .removeRoutine(key: key)
            case "reopen":
                try requireKeys(change, kind: kind, required: ["kind", "routine"], optional: ["delivered"])
                return .reopenRoutine(key: key)
            case "forget":
                try requireKeys(change, kind: kind, required: ["kind", "routine"])
                return .forgetRoutine(key: key)
            case "decide_edit", "routine", "periodic":
                break
            default:
                throw HelperRouteValidationError.invalidPayload
            }
        }
        switch name {
        case "create":
            try requireKeys(change, kind: kind, required: ["kind"])
            return .create
        case "add_task":
            try requireKeys(
                change, kind: kind, required: ["kind", "title"],
                optional: ["epic", "body", "after", "delivered", "slug", "tags", "type", "deferred"])
            return .addTask(
                epic: try nullable(change["epic"], itemNumber),
                title: try trackerTitle(change["title"]),
                body: try nullable(change["body"], trackerText),
                after: try nullable(change["after"], itemNumber),
                slug: try nullable(change["slug"], trackerSlug),
                tags: try nullable(change["tags"], tagList) ?? [],
                type: try nullable(change["type"], taskType),
                deferred: try nullable(change["deferred"], flag) ?? false
            )
        case "add_epic":
            try requireKeys(
                change, kind: kind, required: ["kind", "title"], optional: ["body", "after", "slug"])
            return .addEpic(
                title: try trackerTitle(change["title"]), body: try nullable(change["body"], trackerText),
                after: try nullable(change["after"], itemNumber),
                slug: try nullable(change["slug"], trackerSlug)
            )
        case "edit":
            try requireKeys(change, kind: kind, required: ["kind", "number"], optional: ["title", "body"])
            return .edit(
                number: try itemNumber(change["number"]),
                title: try nullable(change["title"], trackerTitle),
                body: try nullable(change["body"], trackerText)
            )
        case "set_status":
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "status"], optional: ["delivered", "seen"])
            guard let status = TrackerStatus(rawValue: try string(change["status"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setStatus(
                number: try itemNumber(change["number"]), status: status,
                seen: try nullable(change["seen"], seenTasks))
        case "set_waits":
            // The owner's "Waits on…" (task 135).
            try requireKeys(change, kind: kind, required: ["kind", "number", "waits"], optional: ["delivered"])
            return .setWaits(number: try itemNumber(change["number"]), waits: try waitTasks(change["waits"]))
        case "decide_offer":
            // The owner's press under an offer (task 167): a task for later,
            // fix it here, or drop it.
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "offer", "decision"], optional: ["delivered"])
            guard let decision = TrackerOfferState(rawValue: try string(change["decision"], maximum: 16)),
                  TrackerOfferState.decisions.contains(decision)
            else { throw HelperRouteValidationError.invalidPayload }
            return .decideOffer(
                number: try itemNumber(change["number"]), offer: try itemNumber(change["offer"]),
                decision: decision)
        case "decide_edit":
            // The owner's press under a session's edit of a periodic task
            // (task 334); an accept of the runner, the command or the script
            // brings the print of the script its Allow showed.
            try requireKeys(
                change, kind: kind, required: ["kind", "routine", "edit", "decision", "base"],
                optional: ["script_print", "delivered"])
            guard let decision = RoutineEditDecision(rawValue: try string(change["decision"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .decideEdit(
                key: try routineKey(change["routine"]), edit: try itemNumber(change["edit"]), decision: decision,
                base: try string(change["base"], maximum: 64),
                scriptPrint: try nullable(change["script_print"]) { try string($0, maximum: 64) })
        // Under its name before task 393 too.
        case "add_routine", "add_periodic":
            // The owner's new periodic task (task 84).
            // Its key (task 426): the desk says why one is refused.
            try requireKeys(
                change, kind: kind, required: ["kind", "key", "title", "settings"], optional: ["body", "delivered"])
            return .addRoutine(
                key: try string(change["key"], maximum: 256),
                title: try trackerTitle(change["title"]), body: try nullable(change["body"], trackerText),
                settings: try routineSettings(change["settings"]))
        // Under its name before task 393 too.
        case "routine", "periodic":
            // The owner's change of a routine (task 84): only the
            // owner's; the schedule's are the helper's own.
            try requireKeys(
                change, kind: kind, required: ["kind", "routine", "action"],
                optional: ["settings", "script_print", "next", "reason", "status", "rule", "zone", "delivered"])
            let key = try routineKey(change["routine"])
            let action = try string(change["action"], maximum: 16)
            let routine: RoutineChange
            switch action {
            case "settings":
                // The print of the script the owner read before Allow.
                routine = .settings(
                    try routineSettings(change["settings"]),
                    allowing: try nullable(change["script_print"]) { try string($0, maximum: 64) })
            case "next_once":
                guard let next = RoutineFormat.moment(try string(change["next"], maximum: 64)) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                routine = .nextOnce(next, reason: try nullable(change["reason"]) { try string($0, maximum: 1_024) })
            case "once_at":
                // A new moment of a routine of one run (task 393).
                routine = .onceAt(
                    rule: try string(change["rule"], maximum: 64),
                    zone: try nullable(change["zone"]) { try string($0, maximum: 64) })
            case "pause":
                routine = .pause
            case "resume":
                routine = .resume(next: nil)
            case "close":
                guard let status = RoutineStatus(rawValue: try string(change["status"], maximum: 16)),
                    status.isClosed
                else { throw HelperRouteValidationError.invalidPayload }
                routine = .close(status)
            default:
                throw HelperRouteValidationError.invalidPayload
            }
            return .routine(key: key, change: routine)
        case "answer_question":
            // The owner's answer to a session's question (task 267): the
            // option pressed, counted from 1, or their own words.
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "offer"], optional: ["option", "text", "delivered"])
            let words = try nullable(change["text"], trackerText)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer: TrackerOwnersAnswer
            switch (try nullable(change["option"], itemNumber), words) {
            case let (option?, nil): answer = .option(option)
            case let (nil, words?) where !words.isEmpty: answer = .words(words)
            default: throw HelperRouteValidationError.invalidPayload
            }
            return .answerQuestion(
                number: try itemNumber(change["number"]), offer: try itemNumber(change["offer"]), answer: answer)
        case "looked_at":
            // The owner opened the task's tab: its woke goes (task 135).
            try requireKeys(change, kind: kind, required: ["kind", "number"])
            return .lookedAt(number: try itemNumber(change["number"]))
        case "set_mode":
            try requireKeys(change, kind: kind, required: ["kind", "number", "mode"], optional: ["delivered"])
            guard let mode = TrackerMode(rawValue: try string(change["mode"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .setMode(number: try itemNumber(change["number"]), mode: mode)
        case "accept_stage":
            // No `delivered`: the holder hears the event, which the answer
            // carries for the window to print (`tracker_events_seen`).
            // `composition`: the tasks the window showed of a release at
            // its gate before publishing. `skip`: the next stage, when the
            // owner lets the session pass it over (task 267).
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "stage", "since"],
                optional: ["composition", "skip"])
            return .acceptStage(
                number: try itemNumber(change["number"]), stage: try stageName(change["stage"]),
                since: try waitNumber(change["since"]),
                composition: try nullable(change["composition"], seenTasks),
                skip: try nullable(change["skip"], stageName))
        case "stage_limit":
            // The owner's answer to a stop at a stage's limit (task 72);
            // `since`, as with accept_stage, is the wait the window showed.
            try requireKeys(change, kind: kind, required: ["kind", "number", "stage", "since", "action"])
            guard let action = TrackerLimitAction(rawValue: try string(change["action"], maximum: 16)) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .stageLimit(
                number: try itemNumber(change["number"]), stage: try stageName(change["stage"]),
                since: try waitNumber(change["since"]), action: action)
        case "return_to_stage":
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "stage"], optional: ["text", "images", "files"])
            return .returnToStage(
                number: try itemNumber(change["number"]), stage: try stageName(change["stage"]),
                text: try nullable(change["text"], trackerText),
                images: try nullable(change["images"], commentImages) ?? [],
                files: try nullable(change["files"], commentImages) ?? [])
        case "line_comments":
            // Task 382. `returning`, a stage's key: the task is returned to
            // it with them.
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "packet"], optional: ["returning", "delivered"])
            return .lineComments(
                number: try itemNumber(change["number"]), packet: try linePacket(change["packet"], kind: kind),
                returning: try nullable(change["returning"], stageName))
        case "line_comment_closed":
            try requireKeys(change, kind: kind, required: ["kind", "number", "comment", "closed"])
            return .closeLineComment(
                number: try itemNumber(change["number"]), comment: try itemNumber(change["comment"]),
                closed: try flag(change["closed"]))
        case "set_tags":
            try requireKeys(change, kind: kind, required: ["kind", "number", "tags"])
            return .setTags(number: try itemNumber(change["number"]), tags: try tagList(change["tags"]))
        case "set_type":
            // `type` is there, null taking the type away.
            try requireKeys(change, kind: kind, required: ["kind", "number", "type"])
            return .setType(number: try itemNumber(change["number"]), type: try nullable(change["type"], taskType))
        case "set_fields":
            // Task 425: values as given, `expected` what the window showed;
            // the desk holds them to the type's fields.
            try requireKeys(change, kind: kind, required: ["kind", "number", "fields"], optional: ["expected"])
            return .setFields(
                number: try itemNumber(change["number"]), values: try fieldValues(change["fields"]),
                expected: try nullable(change["expected"], fieldValues))
        case "release":
            try requireKeys(change, kind: kind, required: ["kind", "epic"], optional: ["delivered"])
            return .letGo(epic: try itemNumber(change["epic"]))
        case "release_holder":
            try requireKeys(change, kind: kind, required: ["kind", "holder"], optional: ["process"])
            return .releaseHolder(
                holder: try trackerHolder(change["holder"]), process: try trackerProcess(change["process"]))
        case "new_release":
            try requireKeys(change, kind: kind, required: ["kind", "title"])
            return .newRelease(title: try trackerTitle(change["title"]))
        case "move_to_release":
            // `release`: a release's number, "next", or null for out of any;
            // `from`, the release it leaves, and `add`, into it beside them
            // (task 420).
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "release"], optional: ["from", "add"])
            let target: TrackerReleaseTarget
            switch change["release"] {
            case .string("next")?: target = .next
            case .null?: target = .none
            case let value: target = .number(try itemNumber(value))
            }
            let (from, add) = try releaseMove(change, target: target)
            return .moveToRelease(
                number: try itemNumber(change["number"]), release: target, from: from, add: add)
        case "set_found_in":
            try requireKeys(change, kind: kind, required: ["kind", "number", "release"])
            return .setFoundIn(
                number: try itemNumber(change["number"]), release: try nullable(change["release"], itemNumber))
        case "retitle_release":
            try requireKeys(change, kind: kind, required: ["kind", "number", "title"])
            return .retitleRelease(number: try itemNumber(change["number"]), title: try trackerTitle(change["title"]))
        case "remove":
            try requireKeys(
                change, kind: kind, required: ["kind", "number"], optional: ["with_tasks", "delivered"])
            return .remove(
                number: try itemNumber(change["number"]),
                withTasks: try change["with_tasks"].map(flag) ?? false)
        case "reopen":
            try requireKeys(change, kind: kind, required: ["kind", "number"], optional: ["delivered"])
            return .reopen(number: try itemNumber(change["number"]))
        case "forget":
            try requireKeys(change, kind: kind, required: ["kind", "number"], optional: ["with_tasks"])
            return .forget(
                number: try itemNumber(change["number"]),
                withTasks: try change["with_tasks"].map(flag) ?? false)
        case "comment":
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "text"],
                optional: ["images", "files", "reply", "delivered"])
            let number = try itemNumber(change["number"])
            let text = try trackerText(change["text"])
            let images = try nullable(change["images"], commentImages) ?? []
            let files = try nullable(change["files"], commentImages) ?? []
            if case let .object(reply)? = change["reply"] {
                let named = try entryName(reply)
                return .reply(
                    number: number, text: text, images: images, entry: named.entry, at: named.at,
                    author: named.author, files: files)
            }
            guard change["reply"] == nil || change["reply"] == .null else {
                throw HelperRouteValidationError.invalidPayload
            }
            return .comment(number: number, text: text, images: images, files: files)
        case "edit_entry":
            try requireKeys(
                change, kind: kind, required: ["kind", "number", "entry", "at", "author"],
                optional: ["text", "keep", "images", "files", "delivered"])
            let named = try entryName(change)
            let text = try nullable(change["text"], trackerText)
            let files = try nullable(change["files"], commentImages) ?? []
            // Files go with words: an edit that only takes pictures away
            // has none to put them after.
            guard text != nil || files.isEmpty else { throw HelperRouteValidationError.invalidPayload }
            return .editEntry(
                number: try itemNumber(change["number"]), entry: named.entry, at: named.at,
                author: named.author, text: text,
                keep: try nullable(change["keep"], pictureNames) ?? [],
                images: try nullable(change["images"], commentImages) ?? [], files: files)
        case "place":
            try requireKeys(change, kind: kind, required: ["kind", "number"], optional: ["epic", "after"])
            return .place(
                number: try itemNumber(change["number"]),
                epic: try nullable(change["epic"], itemNumber),
                after: try nullable(change["after"], itemNumber)
            )
        case "rename_folder":
            try requireKeys(change, kind: kind, required: ["kind", "number", "slug"])
            let slug = try string(change["slug"], maximum: 256)
            guard isPrintable(slug) else { throw HelperRouteValidationError.invalidPayload }
            return .renameFolder(number: try itemNumber(change["number"]), slug: slug)
        case "delete_entry":
            try requireKeys(change, kind: kind, required: ["kind", "number", "entry", "at", "author"])
            let named = try entryName(change)
            return .deleteEntry(
                number: try itemNumber(change["number"]), entry: named.entry, at: named.at,
                author: named.author)
        case "delete_file":
            try requireKeys(change, kind: kind, required: ["kind", "number", "name"])
            let name = try string(change["name"], maximum: 256)
            guard isPrintable(name) else { throw HelperRouteValidationError.invalidPayload }
            return .deleteFile(number: try itemNumber(change["number"]), name: name)
        case "import_todo":
            try requireKeys(change, kind: kind, required: ["kind", "epics", "tasks"])
            guard case let .array(epics)? = change["epics"], case let .array(tasks)? = change["tasks"] else {
                throw HelperRouteValidationError.invalidPayload
            }
            let importedEpics = try epics.map(importedEpic)
            let importedTasks = try tasks.map(importedTask)
            // Each one a folder: a To Do file of this size is not one the
            // window would read either.
            let folders = importedTasks.count + importedEpics.reduce(0) { $0 + 1 + $1.tasks.count }
            guard folders <= 1_000 else { throw HelperRouteValidationError.invalidPayload }
            return .importTodo(epics: importedEpics, tasks: importedTasks)
        default:
            throw HelperRouteValidationError.invalidPayload
        }
    }

    /// Pictures pasted into a comment, as whole paths to the temporary files
    /// the window wrote: the socket's line is too short for the pictures
    /// themselves. Whether each is a picture is the desk's to say. No more
    /// than [mostCommentPictures], which the window holds a comment to.
    /// The files of a comment come the same way, by their own paths.
    private static func commentImages(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= mostCommentPictures else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { value in
            let path = try string(value, maximum: 4_096)
            guard path.hasPrefix("/"), isPrintable(path) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return path
        }
    }

    private static func importedTask(_ value: JSONValue) throws -> TrackerImportTask {
        guard case let .object(task) = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(task, kind: .trackerChange, required: ["title"], optional: ["body"])
        return TrackerImportTask(
            title: try trackerTitle(task["title"]), body: try nullable(task["body"], trackerText)
        )
    }

    private static func importedEpic(_ value: JSONValue) throws -> TrackerImportEpic {
        guard case let .object(epic) = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(epic, kind: .trackerChange, required: ["title", "tasks"])
        guard case let .array(tasks)? = epic["tasks"] else {
            throw HelperRouteValidationError.invalidPayload
        }
        return TrackerImportEpic(title: try trackerTitle(epic["title"]), tasks: try tasks.map(importedTask))
    }

    /// A phone as adb or Xcode spells it, or as an iPhone calls itself
    /// (`Ivan's iPhone`), held to `LeasablePhone.isPhoneName` for every route
    /// that takes one. Only compared with names the helper itself read; a
    /// name of the right shape that no phone has simply matches none.
    private static func phoneName(_ value: JSONValue?) throws -> String {
        let name = try string(value, maximum: 256)
        guard LeasablePhone.isPhoneName(name) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    /// The most devices one call names.
    static let mostDevices = 16

    /// `devices` of a lease call: one to `mostDevices` names, and never beside
    /// `device`.
    private static func phoneNames(_ payload: [String: JSONValue]) throws -> [String]? {
        guard let value = payload["devices"] else { return nil }
        guard payload["device"] == nil, case let .array(names) = value, (1...mostDevices).contains(names.count) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try names.map(phoneName)
    }

    /// A line of a session's summary: one line once its white space is
    /// folded, not empty, at most `SessionSummary.longestLine` characters.
    private static func summaryLine(_ value: JSONValue) throws -> String {
        let text = try string(value, maximum: SessionSummary.longestLine * 4)
        guard let line = SessionSummary.line(text), line.count <= SessionSummary.longestLine else {
            throw HelperRouteValidationError.invalidPayload
        }
        return line
    }

    /// What a session says it waits for, as it wrote it. Whether it is one
    /// it may say is the route's to answer, in words the session reads.
    private static func waitWord(_ value: JSONValue) throws -> SessionWaitWord {
        guard case let .object(fields) = value, Set(fields.keys).isSubset(of: ["for", "what", "overdue_in"]) else {
            throw HelperRouteValidationError.invalidPayload
        }
        func text(_ key: String) throws -> String? {
            try fields[key].map { try string($0, maximum: SessionSummary.longestLine * 4) }
        }
        return SessionWaitWord(whom: try text("for"), what: try text("what"), overdueIn: try text("overdue_in"))
    }

    /// The ways a session offers the owner to go on: at most
    /// `SessionSummary.mostSuggestions`, each a line as `summaryLine` takes
    /// one, none twice. Empty takes the ones before away.
    private static func summarySuggestions(_ value: JSONValue) throws -> [String] {
        guard case let .array(values) = value, values.count <= SessionSummary.mostSuggestions else {
            throw HelperRouteValidationError.invalidPayload
        }
        let lines = try values.map(summaryLine)
        guard Set(lines).count == lines.count else { throw HelperRouteValidationError.invalidPayload }
        return lines
    }

    /// The ways a session marks — the ones it recommends, the drafts the owner
    /// finishes — named by their numbers in the same call's `suggestions`,
    /// counting from 1: «может, достаточно в recommended передавать номера,
    /// а не заново строки?» (the owner, 2026-11-13). Read back into the ways'
    /// own words, so the rest of the helper and the window keep words. A
    /// number on no way, or one with no ways in the call, is a session that
    /// lost count, and the call is refused.
    private static func markedWays(_ value: JSONValue, of ways: [String]?) throws -> [String] {
        guard case let .array(values) = value, let ways else {
            throw HelperRouteValidationError.invalidPayload
        }
        let numbers = try values.map { value -> Int in
            guard case let .number(number) = value,
                  let index = Int(exactly: number),
                  (1...ways.count).contains(index) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return index
        }
        guard Set(numbers).count == numbers.count else { throw HelperRouteValidationError.invalidPayload }
        return numbers.map { ways[$0 - 1] }
    }

    /// The name of an AVD, or the UDID of a simulator: ASCII letters, digits,
    /// `.`, `_` and `-`, the shape the window's channel takes an AVD in. Not
    /// `phoneName`, which lets an iPhone's own name through with its spaces
    /// and apostrophe: nothing pinned is called that.
    private static func pinnedDeviceName(_ value: JSONValue?) throws -> String {
        let name = try string(value, maximum: 128)
        guard !name.isEmpty,
              name.unicodeScalars.allSatisfy({
                  $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0))
              }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    /// A duration as the agent wrote it. Whether it is one the lease allows is
    /// the route's to say, under `bad_duration`; here it only has to be short
    /// text, so that a number sent where a word belongs is two sides built
    /// apart.
    private static func durationWord(_ value: JSONValue?) throws -> String {
        let word = try string(value, maximum: 64)
        guard isPrintable(word) else { throw HelperRouteValidationError.invalidPayload }
        return word
    }

    /// The application ids a holder declares: few, each on one line. A
    /// declaration of none is a choice, and an empty list says it.
    private static func applicationIDs(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, values.count <= 20 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try values.map { value in
            guard case let .string(id) = value, (1...200).contains(id.count), isPrintable(id) else {
                throw HelperRouteValidationError.invalidPayload
            }
            return id
        }
    }

    /// One touch of a command, with exactly the four keys the bridge sends:
    /// a fifth would be the bridge passing on more of the command than the
    /// outcome of its parse.
    private static func deviceTouch(_ value: JSONValue) throws -> DeviceCommandTouch {
        guard case let .object(touch) = value,
              Set(touch.keys).isSubset(of: ["what", "device", "package_only", "app"]),
              case let .string(what)? = touch["what"],
              (1...64).contains(what.count), isPrintable(what) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return DeviceCommandTouch(
            what: what,
            device: try nullable(touch["device"], phoneName),
            packageOnly: try flag(touch["package_only"]),
            app: try nullable(touch["app"]) { value in
                guard case let .string(id)? = value, (1...200).contains(id.count), isPrintable(id) else {
                    throw HelperRouteValidationError.invalidPayload
                }
                return id
            }
        )
    }

    /// Absent and `null` both read as nothing.
    private static func nullable<Value>(
        _ value: JSONValue?, _ read: (JSONValue?) throws -> Value
    ) throws -> Value? {
        switch value {
        case nil, .null?: nil
        default: try read(value)
        }
    }

    /// An app's name or bundle id, or a part of a window's title: what the
    /// plaque shows the owner on one line, so one line of something printable.
    private static func captureName(_ value: JSONValue) throws -> String {
        guard case let .string(name) = value, (1...200).contains(name.count), isPrintable(name) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    /// One pixel a point or two: what the screens of a Mac are. A third would be
    /// a picture larger than the screen it shows, drawn for nobody.
    private static func captureScale(_ value: JSONValue?) throws -> Int {
        let scale = try integer(value)
        guard scale == 1 || scale == 2 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return scale
    }

    /// `take_load_place` as `saqlume-run` sends it. The label and the command
    /// are for lines a person reads, so they are cut short and made one line
    /// rather than refused: a run is never kept out of the queue for the way
    /// its arguments are spelled.
    private static func loadPlaceRequest(
        _ payload: [String: JSONValue], kind: HelperRouteKind
    ) throws -> LoadPlaceRequest {
        try requireKeys(
            payload, kind: kind, required: ["label", "command", "cwd"],
            optional: ["since", "holding", "parked", "pauses", "inside", "class", "owner", "within"])
        let command = try loadCommand(payload["command"])
        let holding = try payload["holding"].map { try loadHolding($0, kind: kind) }
        var parked: LoadTake.Parked?
        if let value = payload["parked"] {
            guard case let .object(fields) = value, holding == nil else {
                throw HelperRouteValidationError.invalidPayload
            }
            try requireKeys(fields, kind: kind, required: ["token", "by", "since"], optional: ["share"])
            // A reason of a later build: it waits for a place, and whoever
            // paused it says so again.
            parked = LoadTake.Parked(
                token: try loadToken(fields["token"]),
                by: LoadPauseBy(rawValue: try string(fields["by"], maximum: 64)) ?? .yield,
                since: try moment(fields["since"]), share: try fields["share"].map(loadShare))
        }
        return LoadPlaceRequest(
            label: loadLine(try string(payload["label"], maximum: 65_536)),
            command: command,
            cwd: try string(payload["cwd"], maximum: 4_096),
            since: try payload["since"].map { try moment($0) },
            holding: holding,
            parked: parked,
            pauses: try payload["pauses"].map { try flag($0) } ?? false,
            inside: try payload["inside"].map(loadToken),
            loadClass: LoadClass(wire: try payload["class"].map { try string($0, maximum: 64) }),
            owner: try payload["owner"].map(processIdentifier),
            within: try loadWithin(payload["within"]))
    }

    private static func queuePlaceRequest(
        _ payload: [String: JSONValue], kind: HelperRouteKind
    ) throws -> QueuePlaceRequest {
        try requireKeys(
            payload, kind: kind, required: ["project", "queue", "label", "command", "cwd"],
            optional: ["since", "holding", "inside", "within", "onward", "waits_owner"])
        return QueuePlaceRequest(
            project: try projectPath(payload["project"]),
            queue: try queueName(payload["queue"]),
            label: loadLine(try string(payload["label"], maximum: 65_536)),
            command: try loadCommand(payload["command"]),
            cwd: try string(payload["cwd"], maximum: 4_096),
            since: try payload["since"].map { try moment($0) },
            holding: try payload["holding"].map { try loadHolding($0, kind: kind) },
            inside: try payload["inside"].map(loadToken),
            within: try loadWithin(payload["within"]),
            onward: try payload["onward"].map(queueName),
            waitsOwner: try payload["waits_owner"].map { try flag($0) } ?? false)
    }

    private static func loadWithin(_ value: JSONValue?) throws -> [String] {
        guard let value else { return [] }
        guard case let .array(tokens) = value, tokens.count <= QueuePlaceRequest.mostWithin else {
            throw HelperRouteValidationError.invalidPayload
        }
        return try tokens.map(loadToken)
    }

    private static func loadCommand(_ value: JSONValue?) throws -> [String] {
        guard case let .array(words)? = value else { throw HelperRouteValidationError.invalidPayload }
        return try words.prefix(LoadPlaceRequest.commandWords).map { loadLine(try string($0, maximum: 65_536)) }
    }

    private static func loadHolding(_ value: JSONValue, kind: HelperRouteKind) throws -> LoadTake.Holding {
        guard case let .object(fields) = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(fields, kind: kind, required: ["place", "token"], optional: ["held_since", "share"])
        let place = try integer(fields["place"])
        guard place > 0 else { throw HelperRouteValidationError.invalidPayload }
        return LoadTake.Holding(
            place: place, token: try loadToken(fields["token"]),
            heldSince: try fields["held_since"].map { try moment($0) },
            share: try fields["share"].map(loadShare))
    }

    private static func loadShare(_ value: JSONValue) throws -> LoadShare {
        guard case let .object(fields) = value else { throw HelperRouteValidationError.invalidPayload }
        let share = LoadShare(cpus: try integer(fields["cpus"]), memoryMB: try integer(fields["memory_mb"]))
        guard share.cpus > 0, share.memoryMB >= 0 else { throw HelperRouteValidationError.invalidPayload }
        return share
    }

    /// One line of at most `LoadPlaceRequest.wordCharacters` characters:
    /// control characters, line breaks among them, become spaces.
    private static func loadLine(_ text: String) -> String {
        let line = text.map { character -> Character in
            character.isNewline
                || character.unicodeScalars.contains { $0.properties.generalCategory == .control }
                ? " " : character
        }
        return String(line.prefix(LoadPlaceRequest.wordCharacters))
    }

    /// A token of the load desk as a wrapper shows it back. Its shape is the
    /// desk's to judge (`LoadToken.isWellFormed`); here only its size and
    /// its being a string.
    private static func loadToken(_ value: JSONValue?) throws -> String {
        let token = try string(value, maximum: 128)
        guard !token.isEmpty else { throw HelperRouteValidationError.invalidPayload }
        return token
    }

    /// A command as `exec` takes it: a program and its arguments, with no shell
    /// to read anything into them. Bounded in count and in size so that the call
    /// to the window still fits the frame the request came in, and free of NUL,
    /// which no argument can carry to a process. The program itself is not
    /// empty: there is nothing to start.
    private static func runArguments(_ value: JSONValue?) throws -> [String] {
        guard case let .array(values)? = value, (1...64).contains(values.count) else {
            throw HelperRouteValidationError.invalidPayload
        }
        let argv = try values.map { try string($0, maximum: 4_096) }
        guard !argv[0].isEmpty, !argv.contains(where: { $0.contains("\u{0}") }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return argv
    }

    /// Whole, because the window that runs the command has no folder of the
    /// agent's for a relative path to be relative to. Whether it exists is the
    /// window's to find out when it starts the run: a run that cannot start ends
    /// `spawn_failed` with a message, which tells the agent more than a refusal.
    private static func runFolder(_ value: JSONValue?) throws -> String {
        let path = try string(value, maximum: 4_096)
        guard path.hasPrefix("/"), !path.contains("\u{0}") else {
            throw HelperRouteValidationError.invalidPayload
        }
        return path
    }

    /// What the plaque tells the owner the run is for. One line, because it
    /// stands on one; something, because a plaque that asks him to allow a
    /// command and says nothing about why is a plaque he cannot answer; and short
    /// enough to be read rather than scrolled.
    private static func runReason(_ value: JSONValue?) throws -> String {
        guard case let .string(reason)? = value,
              (1...300).contains(reason.count),
              !reason.trimmingCharacters(in: .whitespaces).isEmpty,
              isPrintable(reason) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return reason
    }

    private static func identifier(
        _ payload: [String: JSONValue],
        kind: HelperRouteKind,
        key: String
    ) throws -> String {
        try requireKeys(payload, kind: kind, required: [key])
        return try identifierValue(payload[key])
    }

    /// The shape every identifier on this socket has to have, checked apart from
    /// the keys around it: a route that carries an identifier beside another field
    /// still wants the same shape and not a second copy of the rule.
    private static func identifierValue(_ value: JSONValue?) throws -> String {
        let value = try string(value, maximum: 256)
        guard !value.isEmpty,
              value.allSatisfy({ $0.isLetter || $0.isNumber || "-_.:".contains($0) }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return value
    }

    /// The id the big window gives a section of the owner's. Shorter than
    /// other identifiers, so that the panel's name for it —
    /// `agents_section:<id>` — is still one when it is folded or ordered.
    private static func sectionIdentifier(_ value: JSONValue?) throws -> String {
        let id = try identifierValue(value)
        guard id.utf8.count <= 64 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return id
    }

    /// A folder of sessions as the snapshot writes it: `~/…` under the home
    /// folder, a whole path outside it. A section is only ever compared with
    /// those, so a path of another shape is two sides built apart.
    private static func folderPath(_ value: JSONValue?) throws -> String {
        let path = try string(value, maximum: 1_024)
        guard path.hasPrefix("~") || path.hasPrefix("/"), isPrintable(path) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return path
    }

    /// The owner's word for a section — «регресс», «срочные баги». Any letters
    /// at all, on one line, and not only spaces: a heading of nothing would
    /// stand in the panel as a fold with no name.
    private static func sectionName(_ value: JSONValue?) throws -> String {
        let name = try string(value, maximum: 256)
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, isPrintable(name) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    private static func isPrintable(_ text: String) -> Bool {
        !text.contains(where: \.isNewline)
            && !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    }

    /// A process number, which is a number and a small one: the kernel's own
    /// range, and nothing below two — pid 1 is `launchd`, and nothing here may
    /// ever be pointed at it.
    private static func processIdentifier(_ value: JSONValue?) throws -> Int32 {
        guard case let .number(number)? = value,
              let pid = Int32(exactly: number.rounded()),
              pid > 1 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return pid
    }

    /// The processes of one row, each by its pair and none twice: a list the
    /// helper could not stop in one plan is a caller that lost track of the
    /// row, not a list to make sense of.
    private static func namedProcesses(_ value: JSONValue?) throws -> [NamedProcess] {
        guard case let .array(values)? = value,
              (1...StopValidator.maximumTargetCount).contains(values.count) else {
            throw HelperRouteValidationError.invalidPayload
        }
        let named = try values.map { value -> NamedProcess in
            guard case let .object(fields) = value,
                  Set(fields.keys) == ["pid", "started_at"] else {
                throw HelperRouteValidationError.invalidPayload
            }
            return NamedProcess(
                pid: try processIdentifier(fields["pid"]),
                startedAt: try moment(fields["started_at"])
            )
        }
        guard Set(named.map(\.pid)).count == named.count else {
            throw HelperRouteValidationError.invalidPayload
        }
        return named
    }

    /// A moment as the protocol writes them, refused rather than guessed at when
    /// it is written any other way.
    private static func moment(_ value: JSONValue?) throws -> Date {
        guard case let .string(text)? = value,
              let moment = ProtocolCodec.moment(from: text) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return moment
    }

    /// A program as the panel shows it, which is not an identifier: it can carry
    /// spaces and brackets — «Google Chrome Helper (Renderer)» — because that is
    /// what the machine calls it. Bounded and free of control characters, and
    /// nothing more: it is compared with names the helper itself derived, so a
    /// name of any other shape simply matches nothing.
    private static func programName(_ value: JSONValue?) throws -> String {
        let name = try string(value, maximum: 256)
        guard !name.isEmpty, !name.contains(where: \.isNewline),
              !name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    /// A terminal name as the kernel spells it — `ttys` and three digits on
    /// macOS, `pts/` and a number on Linux (`ProcFileSystem.terminalName`,
    /// task 111) — or `null` for none. It is compared with names the helper
    /// read from the kernel itself, so nothing of another shape can ever
    /// match; refusing it here keeps a caller's mistake from looking like an
    /// owner who is elsewhere.
    static func terminalName(_ value: JSONValue?) throws -> String? {
        if case .null? = value { return nil }
        let name = try string(value, maximum: 12)
        let digits: Substring
        if name.hasPrefix("ttys"), name.count == 7 {
            digits = name.dropFirst(4)
        } else if name.hasPrefix("pts/") {
            digits = name.dropFirst(4)
        } else {
            throw HelperRouteValidationError.invalidPayload
        }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return name
    }

    /// A run's id, `<number>-<count>`, of task [number].
    /// A run's id, `<base>-<count>`, its base a key or a number: a run begun
    /// before the move apart keeps its number (task 426). Whether it is the
    /// routine's run the desk reads in its header.
    private static func routineRunID(_ value: JSONValue?) throws -> String {
        guard case let .string(id)? = value, isRunID(id) else { throw HelperRouteValidationError.invalidPayload }
        return id
    }

    /// `<base>-<count>`: the base a routine's key or a number of at most 20
    /// digits, the count at most 20 digits.
    static func isRunID(_ id: String) -> Bool {
        guard let base = RoutineFormat.runBase(id), let dash = id.lastIndex(of: "-") else { return false }
        let count = id[id.index(after: dash)...]
        func digits(_ text: Substring) -> Bool {
            !text.isEmpty && text.count <= 20 && text.allSatisfy { $0.isASCII && $0.isNumber }
        }
        return digits(count) && (digits(Substring(base)) || RoutineKey(base) != nil)
    }

    /// A mode this build has never heard of is refused rather than read as
    /// absent.
    ///
    /// The opposite of what `update_settings` does with an unknown word, and the
    /// difference is what the word is doing there. In the settings object it is
    /// one field among twenty, and refusing the write threw away the other
    /// nineteen — a defect the owner met the day Kazakh arrived. Here the mode
    /// is the whole request: reading it as absent would leave him pressing a
    /// button that does nothing and says nothing, where a refusal reaches him as
    /// a message telling him to re-register the helper.
    private static func sleepMode(_ value: JSONValue?) throws -> SleepMode {
        guard case let .string(raw)? = value, let mode = SleepMode(rawValue: raw) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return mode
    }

    /// A key by the rule of keys (`TrackerTypeKey`); a word off it is
    /// refused, not taken for none. Whether the project has the type is the
    /// desk's to say (`badType`, task 424).
    private static func taskType(_ value: JSONValue?) throws -> TrackerTaskType {
        guard case let .string(word)? = value, let type = TrackerTaskType(rawValue: word) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return type
    }

    /// A flag new to a tool, which a session that read the tool before the
    /// update knows no type of and sends as a string: `"true"` and `"false"`
    /// are read too (task 266: `show` came from such a session as `"true"`).
    private static func newFlag(_ value: JSONValue?) throws -> Bool {
        switch value {
        case .string("true"): true
        case .string("false"): false
        default: try flag(value)
        }
    }

    private static func flag(_ value: JSONValue?) throws -> Bool {
        guard case let .bool(flag)? = value else {
            throw HelperRouteValidationError.invalidPayload
        }
        return flag
    }

    private static func requireEmpty(
        _ payload: [String: JSONValue],
        kind: HelperRouteKind
    ) throws {
        try requireKeys(payload, kind: kind, required: [])
    }

    /// [payload] without the list of fields its bridge says a helper built
    /// before them may pass over (`HookEvent.payload`), nor those of them
    /// this build cannot name. A field left off the list stays, and the
    /// strict route refuses it with the event, as the decision of
    /// 2026-08-24 has it; a list out of shape refuses the event too.
    private static func hookEventFields(_ payload: [String: JSONValue]) throws -> [String: JSONValue] {
        guard let list = payload[HookEvent.ignorableKey] else { return payload }
        guard case let .array(items) = list, (1...maximumIgnorableFields).contains(items.count) else {
            throw HelperRouteValidationError.invalidPayload
        }
        var ignorable = Set<String>()
        for item in items {
            guard case let .string(name) = item, isFieldName(name), ignorable.insert(name).inserted else {
                throw HelperRouteValidationError.invalidPayload
            }
        }
        return payload.filter { key, _ in
            key != HookEvent.ignorableKey && (HookEvent.wireFields.contains(key) || !ignorable.contains(key))
        }
    }

    /// More fields than a hook event has ever carried twice over.
    private static let maximumIgnorableFields = 32

    /// A field's name as the encoder writes one: lower snake case.
    private static func isFieldName(_ value: String) -> Bool {
        guard let first = value.unicodeScalars.first, value.unicodeScalars.count <= 64 else { return false }
        return ("a"..."z").contains(first)
            && value.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }

    private static func requireKeys(
        _ payload: [String: JSONValue],
        kind: HelperRouteKind,
        required: Set<String>,
        optional: Set<String> = []
    ) throws {
        let keys = Set(payload.keys)
        guard required.isSubset(of: keys) else {
            throw HelperRouteValidationError.invalidPayload
        }
        guard kind.acceptsUnknownFields || keys.isSubset(of: required.union(optional)) else {
            throw HelperRouteValidationError.invalidPayload
        }
    }

    /// A serial as the server prints it, and it goes back out inside a service
    /// name — so nothing that could end a frame or start another service.
    private static func deviceSerial(_ value: JSONValue?) throws -> String {
        let text = try string(value, maximum: 128)
        guard !text.isEmpty,
              text.allSatisfy({ !$0.isWhitespace && !$0.isNewline }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return text
    }

    /// `<host>:<port>`, where the host is an address rather than a name: the
    /// panel only ever sends back what the server or the phone gave it.
    private static func deviceAddress(_ value: JSONValue?) throws -> String {
        let text = try string(value, maximum: 128)
        guard let colon = text.lastIndex(of: ":"), colon != text.startIndex else {
            throw HelperRouteValidationError.invalidPayload
        }
        let host = text[text.startIndex..<colon]
        let port = text[text.index(after: colon)...]
        guard let number = UInt16(port), number > 0,
              host.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == ":" }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return text
    }

    /// Where the server reaches a phone on the network: an address, or the
    /// service name of a phone on «Wireless debugging» — see
    /// `AdbDeviceListing.isWirelessDebugging(_:)`. Only the press that
    /// disconnects takes the name: no press connects a phone by it, so none
    /// remembers it.
    private static func transportAddress(_ value: JSONValue?) throws -> String {
        if case let .string(text)? = value, AdbDeviceListing.isWirelessDebugging(text) {
            return try string(value, maximum: 128)
        }
        return try deviceAddress(value)
    }

    /// A UDID as `usbmuxd` gives it — `00008110-001600DE0E0B801E`, or forty
    /// hex digits from an older phone. The panel only ever sends back one the
    /// helper gave it, so anything else is two sides built apart.
    ///
    /// Never starting with a hyphen: `prepare_ios_device` hands it to Xcode's
    /// tool as the value of `--device`, and `--json-output` there would be a
    /// flag rather than a phone.
    private static func deviceUdid(_ value: JSONValue?) throws -> String {
        let text = try string(value, maximum: 128)
        guard let first = text.first, first != "-",
              text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return text
    }

    /// The vendor of a picker: Claude Code alone asks one this way.
    private static func pickerVendor(_ value: JSONValue?) throws -> AgentVendor {
        guard AgentVendor(rawValue: try string(value, maximum: 16)) == .claude else {
            throw HelperRouteValidationError.invalidPayload
        }
        return .claude
    }

    /// A question of a picker as the guard cleaned it (`PickerGuard.question`).
    private static func pickerQuestion(_ value: JSONValue) throws -> PickerQuestion {
        guard case let .object(object) = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(object, kind: .askPicker, required: ["question", "options", "multi_select"], optional: ["header"])
        guard case let .array(options)? = object["options"], options.count <= PickerQuestion.mostOptions else {
            throw HelperRouteValidationError.invalidPayload
        }
        return PickerQuestion(
            question: try pickerText(object["question"], longest: PickerQuestion.longestText),
            header: try object["header"].map { try pickerName($0) },
            options: try options.map { option in
                guard case let .object(option) = option else { throw HelperRouteValidationError.invalidPayload }
                try requireKeys(option, kind: .askPicker, required: ["label"], optional: ["description"])
                return PickerOption(
                    label: try pickerName(option["label"]),
                    description: try option["description"].map {
                        try pickerText($0, longest: PickerQuestion.longestText)
                    }
                )
            },
            multiSelect: try flag(object["multi_select"])
        )
    }

    /// An answer the guard offers to a question of permission: a kind it
    /// knows, and what it allows on one line, shown whole, where the kind
    /// says what (`PermissionOption.needsText`).
    private static func permissionOption(_ value: JSONValue) throws -> PermissionOption {
        guard case let .object(object) = value else { throw HelperRouteValidationError.invalidPayload }
        try requireKeys(object, kind: .askPermission, required: ["kind"], optional: ["text"])
        guard let kind = PermissionOption.Kind(rawValue: try string(object["kind"], maximum: 32)) else {
            throw HelperRouteValidationError.invalidPayload
        }
        let option = PermissionOption(
            kind: kind,
            text: try object["text"].map { try string($0, maximum: PermissionAsk.longestWhat * 4) }
        )
        guard (option.text != nil) == option.needsText,
              option.text.map({ PermissionGuard.isShownWhole($0) }) ?? true
        else { throw HelperRouteValidationError.invalidPayload }
        return option
    }

    /// Words of a picker kept whole, its lines as broken: what
    /// `SessionSummary.answerText` keeps, no longer than [longest].
    private static func pickerText(_ value: JSONValue?, longest: Int) throws -> String {
        let text = try string(value, maximum: longest * 4)
        guard SessionSummary.answerText(text) == text, text.count <= longest else {
            throw HelperRouteValidationError.invalidPayload
        }
        return text
    }

    /// The owner's answer to a question as he typed it: not blank, no
    /// longer than `PickerQuestion.longestAnswer`, and nothing taken out —
    /// Claude Code reads it as written. Cleaned as the agent's words are,
    /// an emoji of several joined by U+200D was refused, and the card took
    /// the refusal for the terminal's answer. `null` is a question he left
    /// unanswered, sending «Submit» as the terminal's sends it (the owner,
    /// 2026-12-10).
    private static func pickerAnswer(_ value: JSONValue) throws -> String? {
        if value == .null { return nil }
        let text = try string(value, maximum: PickerQuestion.longestAnswer * 16)
        guard text.count <= PickerQuestion.longestAnswer,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw HelperRouteValidationError.invalidPayload }
        return text
    }

    /// A name of a picker on one line: what `SessionSummary.line` keeps.
    private static func pickerName(_ value: JSONValue?) throws -> String {
        let text = try string(value, maximum: PickerQuestion.longestName * 4)
        guard SessionSummary.line(text) == text, text.count <= PickerQuestion.longestName else {
            throw HelperRouteValidationError.invalidPayload
        }
        return text
    }

    private static func devicePort(_ value: JSONValue?) throws -> UInt16 {
        let number = try integer(value)
        guard number > 0, number <= Int(UInt16.max) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return UInt16(number)
    }

    private static func string(_ value: JSONValue?, maximum: Int) throws -> String {
        guard case let .string(string)? = value,
              string.utf8.count <= maximum else {
            throw HelperRouteValidationError.invalidPayload
        }
        return string
    }

    /// A text of a tool's field at most [maximum] characters long, counted as
    /// the `maxLength` of its schema counts them, not in bytes: a Russian
    /// letter is two (task 485).
    private static func characters(_ value: JSONValue?, maximum: Int) throws -> String {
        guard case let .string(string)? = value, string.unicodeScalars.count <= maximum else {
            throw HelperRouteValidationError.invalidPayload
        }
        return string
    }

    /// The owner's message as the bridge cuts it (`SessionSummary.armedText`),
    /// counted in the characters it is cut by: an emoji of several scalars is
    /// one.
    private static func armedText(_ value: JSONValue?) throws -> String {
        guard case let .string(string)? = value, string.count <= SessionSummary.longestAnswer else {
            throw HelperRouteValidationError.invalidPayload
        }
        return string
    }

    /// A routine's script, as long as its schema lets it: the bound in bytes
    /// is the desk's, whose refusal names it (`scriptRefusal`).
    private static func script(_ value: JSONValue?) throws -> String {
        try characters(value, maximum: RoutineFormat.scriptLimit)
    }

    private static func integer(_ value: JSONValue?) throws -> Int {
        guard case let .number(number)? = value,
              number.isFinite,
              number.rounded() == number,
              // Not `<= Double(Int.max)`: that rounds up to 2^63, and
              // `Int(_:)` traps on it (codex review 2026-11-30, finding 10).
              let integer = Int(exactly: number) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return integer
    }

    /// A window of the limits: a percentage, which may be fractional, and the
    /// whole second of Unix time at which it resets. The bridge clamps both; a
    /// number outside the range here is a bridge built apart.
    private static func rateLimitWindow(_ value: JSONValue) throws -> RateLimitWindow {
        guard case let .object(fields) = value,
              Set(fields.keys) == ["used_percentage", "resets_at"],
              case let .number(percentage)? = fields["used_percentage"],
              percentage.isFinite, (0...100).contains(percentage) else {
            throw HelperRouteValidationError.invalidPayload
        }
        let seconds = try integer(fields["resets_at"])
        guard seconds > 0, seconds < 1 << 40 else {
            throw HelperRouteValidationError.invalidPayload
        }
        return RateLimitWindow(
            usedPercentage: percentage, resetsAt: Date(timeIntervalSince1970: Double(seconds)))
    }

    /// A session's context: its percentage, which may be fractional, and two
    /// whole numbers of tokens, the window not empty. The bridge clamps and
    /// checks them all; one outside here is a bridge built apart.
    /// The login a status line names, as the bridge writes it: an object of
    /// the two folders that pick the store, each there only when its
    /// variable is set, and a folder the bridge would send
    /// (`ClaudeLogin.isSendable`).
    private static func claudeLogin(_ value: JSONValue) throws -> ClaudeLogin {
        guard case let .object(fields) = value,
              Set(fields.keys).isSubset(of: ["storage", "config_directory"]) else {
            throw HelperRouteValidationError.invalidPayload
        }
        func folder(_ key: String) throws -> String? {
            guard let value = fields[key] else { return nil }
            let folder = try string(value, maximum: ClaudeLogin.maximumFolderByteCount)
            guard ClaudeLogin.isSendable(folder) else { throw HelperRouteValidationError.invalidPayload }
            return folder
        }
        return ClaudeLogin(storage: try folder("storage"), configDirectory: try folder("config_directory"))
    }

    private static func contextWindow(_ value: JSONValue) throws -> ContextWindow {
        guard case let .object(fields) = value,
              Set(fields.keys) == ["used_percentage", "total_input_tokens", "context_window_size"],
              case let .number(percentage)? = fields["used_percentage"],
              percentage.isFinite, (0...100).contains(percentage) else {
            throw HelperRouteValidationError.invalidPayload
        }
        let tokens = try integer(fields["total_input_tokens"])
        let size = try integer(fields["context_window_size"])
        guard (0...ContextWindow.maximumTokens).contains(tokens),
              (1...ContextWindow.maximumTokens).contains(size) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return ContextWindow(usedPercentage: percentage, totalInputTokens: tokens, contextWindowSize: size)
    }

    private static func date(_ value: JSONValue?) throws -> Date {
        let text = try string(value, maximum: 64)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        guard let date = wholeSeconds.date(from: text) else {
            throw HelperRouteValidationError.invalidPayload
        }
        return date
    }

    /// Exactly what Saqlume asks the agents to send, asked of the one place that
    /// knows. Written out here as its own copy of the same eight words, this door
    /// refused the first event ever added to that list — silently, because a
    /// refused route is a dropped event and nothing else.
    private static let supportedHookEvents: Set<String> = Set(
        AgentVendor.allCases.flatMap { HookConfigurationEditor.supportedEvents(for: $0) }
    )

    private static func isSafeHookEvent(_ event: HookEvent) -> Bool {
        // The guard's own word stands beside the agents': agy has no guard.
        let named = event.event == HookEvent.stopSentBack
            ? event.vendor != .agy && event.subagentID == nil
            : supportedHookEvents.contains(event.event)
        guard named,
              isSafeToken(event.sessionID, maximum: 256),
              isSafeDirectory(event.cwdBasename, of: event.vendor) else { return false }
        // The owner's message whole, as an answer is, but for the marks of a
        // picker's questions; the armed words as the field keeps them.
        if let prompt = event.prompt {
            let plain = SessionSummary.withoutQuestionMarks(prompt)
            guard SessionSummary.answerText(plain) == plain,
                  prompt.count <= SessionSummary.longestAnswer else { return false }
        }
        // The picker's questions, the agent's words, with the answer to them;
        // codex's, with the owner's message that answers them (task 518).
        if let question = event.question {
            guard event.event == "PostToolUse" || event.answeredQuestions != nil,
                  SessionSummary.answerText(question) == question,
                  question.count <= SessionSummary.longestAnswer else { return false }
        }
        if let names = event.answeredQuestions {
            guard event.event == "UserPromptSubmit", event.vendor == .codex, event.prompt != nil,
                  event.question != nil, CodexQuestionReply.areNames(names) else { return false }
        }
        if let armed = event.scheduledPrompt {
            guard SessionSummary.armedText(armed) == armed,
                  armed.count <= SessionSummary.longestAnswer else { return false }
        }
        if event.tookStep != nil, event.event != "PostToolUse" { return false }
        // As the bridge takes them: from Claude Code's `StopFailure` alone,
        // the kind in its letters of ASCII (the codex review of task 130).
        if let failure = event.failure {
            guard event.event == "StopFailure", event.vendor == .claude,
                  HookSanitizer.isSafeToken(failure, maximumByteCount: HookSanitizer.maximumFailureByteCount)
            else { return false }
        }
        if event.startedByNotice != nil, event.event != "UserPromptSubmit" || event.prompt != nil {
            return false
        }
        if let failureText = event.failureText {
            guard event.event == "StopFailure", event.vendor == .claude,
                  SessionSummary.answerText(failureText) == failureText,
                  failureText.count <= SessionSummary.longestAnswer else { return false }
        }
        // As the bridge takes them: from a question of permission alone, the
        // tool's name in its letters, not the picker's, and the line as the
        // bridge cuts it (the owner's task 195).
        if event.askedTool != nil || event.askedWhat != nil {
            guard event.event == "PermissionRequest", event.vendor != .agy,
                  let tool = event.askedTool, tool != PermissionAsk.pickerTool,
                  HookSanitizer.isSafeToken(tool, maximumByteCount: PermissionAsk.longestTool)
            else { return false }
            if let what = event.askedWhat, PermissionAsk.cut(what) != what { return false }
        }
        // As the bridge takes it, never a subagent's (task 453).
        if let cwd = event.cwd {
            guard event.subagentID == nil, ["UserPromptSubmit", "PostToolUse", "Stop"].contains(event.event),
                  HookSanitizer.folder(cwd) == cwd else { return false }
        }
        // As the bridge takes it: from Claude Code's `Interrupt` alone, a
        // word in the letters of an id (task 189).
        if let source = event.interruptSource {
            guard event.event == "Interrupt", event.vendor == .claude,
                  HookSanitizer.isSafeToken(source, maximumByteCount: HookSanitizer.maximumInterruptWordByteCount)
            else { return false }
        }
        // As the bridge takes it: from a compaction's own two events, in
        // the agent's words (task 318).
        if let compaction = event.compaction {
            guard HookSanitizer.compactionEvents.contains(event.event),
                  HookSanitizer.compactionTriggers.contains(compaction) else { return false }
        }
        // As the bridge takes it: the session's own, never a subagent's,
        // checked as a command line's model is (task 329).
        if let model = event.model {
            guard event.vendor != .agy, event.subagentID == nil,
                  !HookSanitizer.subagentEvents.contains(event.event),
                  event.event != HookEvent.stopSentBack,
                  DarwinEphemeralArgumentReader.sanitizedModel(model) == model else { return false }
        }
        // As the bridge takes them: beside the owner's words to Claude Code
        // alone, whole paths, no more than it sends (task 401).
        if let pictures = event.pictures {
            guard event.event == "UserPromptSubmit", event.vendor == .claude, event.prompt != nil,
                  (1...HookSanitizer.maximumPictures).contains(pictures.count),
                  pictures.allSatisfy(HookSanitizer.isPicturePath) else { return false }
        }
        // As the bridge takes it: from a call about to start, two digests or
        // none (task 463).
        if let run = event.run {
            guard event.event == "PreToolUse", event.vendor != .agy, run.isWellFormed else { return false }
        }
        // As the bridge takes them: from the end of a turn, the tasks and the
        // timers from Claude Code's alone (task 529).
        if event.outTasks != nil || event.timers != nil {
            let tasks = event.outTasks ?? []
            guard event.event == "Stop", event.vendor == .claude, Set(tasks).count == tasks.count,
                  tasks.count <= HookSanitizer.maximumOutTasks,
                  tasks.allSatisfy({
                      HookSanitizer.isSafeToken($0, maximumByteCount: HookSanitizer.maximumTaskIDByteCount)
                  }),
                  event.timers.map((1...HookSanitizer.maximumTimers).contains) ?? true else { return false }
        }
        if event.silent != nil || event.resumed != nil, event.event != "Stop" { return false }
        if let answer = event.answer {
            guard event.event == "Stop",
                  SessionSummary.answerText(answer) == answer,
                  answer.count <= SessionSummary.longestAnswer else { return false }
        }
        return [event.permission, event.stopReason, event.subagentID, event.subagentType]
            .compactMap { $0 }
            .allSatisfy { isSafeToken($0, maximum: 256) }
    }

    /// agy's payload carries no directory and the bridge invents none, so an
    /// empty one is exactly what an agy event has — and anything else in it is
    /// not an event of ours. For the other two the directory is half of how an
    /// event finds its process, and an empty one would match every session.
    private static func isSafeDirectory(_ value: String, of vendor: AgentVendor) -> Bool {
        vendor == .agy ? value.isEmpty : isSafeBasename(value)
    }

    private static func isSafeBasename(_ value: String) -> Bool {
        !value.isEmpty
            && value.utf8.count <= 255
            && value != "."
            && value != ".."
            && !value.contains("/")
            && !value.contains("\u{0}")
    }

    private static func isSafeToken(_ value: String, maximum: Int) -> Bool {
        !value.isEmpty
            && value.utf8.count <= maximum
            && value.allSatisfy { $0.isLetter || $0.isNumber || "-_.:".contains($0) }
    }
}

struct HelperRouteResponse: Equatable, Sendable {
    let type: String
    let payload: [String: JSONValue]

    init(type: String, payload: [String: JSONValue]) {
        self.type = type
        self.payload = payload
    }
}

protocol HelperRequestHandling: Sendable {
    func handle(_ request: HelperRouteRequest, context: RequestContext) async throws -> HelperRouteResponse
    /// A request the socket took longer than its threshold to answer, said
    /// once its answer is written. See `UnixSocketServer`.
    func noteSlowRoute(_ route: SlowRoute) async
    /// The socket accepted connection `connection`, before any request of it.
    func connectionOpened(_ connection: UInt64)
    /// The socket's connection `connection` ended, its peer gone or let go
    /// (`ConnectionRelease`): what it held at the load desk goes with it,
    /// and a request of it still being answered is not to stand there.
    func connectionClosed(_ connection: UInt64) async
    /// The load desk's events for `connection`, after its `take_load_place`
    /// was answered; nil when the answer opened none.
    func loadEvents(connection: UInt64) -> LoadEventOutlet?
}

extension HelperRequestHandling {
    func noteSlowRoute(_ route: SlowRoute) async {}
    func connectionOpened(_ connection: UInt64) {}
    func connectionClosed(_ connection: UInt64) async {}
    func loadEvents(connection: UInt64) -> LoadEventOutlet? { nil }
}

/// A request that was answered late: its route, the time from its line read
/// to its answer written, and whether it left the line or held it.
///
/// `waited` is the part of that time before its handler began — the queue of
/// the daemon's actor, which a sampling cycle holds; nil for a route the
/// router answers itself. `answered` is false when the answer could not be
/// written: the window had given up and closed the line. On 2026-10-27 a
/// line of thirty seconds could not be told apart into the two, and a route
/// the window had left went unnoted.
struct SlowRoute: Equatable, Sendable {
    let type: String
    let took: Duration
    let outOfLine: Bool
    var waited: Duration? = nil
    var answered = true
}

/// When a request's handler began, for `SlowRoute.waited`. The socket hands
/// one to each request through `current`; the handler marks it as it starts.
final class RouteTiming: @unchecked Sendable {
    @TaskLocal static var current: RouteTiming?

    private let lock = NSLock()
    private var entered: ContinuousClock.Instant?

    /// Marks the request the current task carries, if any, the first time.
    static func markEntered() {
        current?.markEntered()
    }

    func markEntered() {
        lock.withLock {
            if entered == nil { entered = .now }
        }
    }

    var enteredAt: ContinuousClock.Instant? {
        lock.withLock { entered }
    }
}

extension Snapshot {
    init(payload: [String: JSONValue]) throws {
        self = try ProtocolCodec.decodeDomain(Snapshot.self, from: payload)
    }
}
