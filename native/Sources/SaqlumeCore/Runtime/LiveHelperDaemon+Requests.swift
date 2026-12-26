import Foundation

// The routes the socket delivers, and the small pieces that only serve
// them: shaping a response, sharing a history budget, writing settings back.
//
// A route arriving before its stage has come up is the normal case, not an
// exception — launchd starts the helper and the app connects when it likes — which
// is why these ask for a stage rather than assume one.

extension LiveHelperDaemon {
    func ensureStopCoordinator() {
        guard stopCoordinator == nil, let persistence = store?.persistence else { return }
        stopCoordinator = StopCoordinator(
            sessions: sessionRegistry,
            processes: LiveStopProcessProvider(
                provider: processProvider,
                sessions: sessionRegistry,
                processGroup: dependencies.stopProcessGroup
            ),
            signals: dependencies.stopSignals,
            audits: persistence,
            effectiveUID: getuid(),
            // The daemon already owns a clock, and a stop that escalates on a
            // different one cannot be driven by a case that controls the daemon's.
            monotonicNow: dependencies.monotonicClock,
            wallClock: dependencies.clock,
            sleeper: dependencies.stopSleeper
        )
    }

    /// A refused route left no trace at all: the panel showed one sentence and the
    /// journal showed nothing, so an export could not say what had happened either.
    ///
    /// `context` names the caller for the agent routes that lend it something —
    /// see `LiveHelperDaemon+AgentDesk.swift`. It defaults to `.unknown` for the
    /// same reason as the router's, since tests call the daemon directly, and
    /// is as safe to forget.
    ///
    /// Outside this actor, for the one route that must not wait for it: the
    /// hook bridge asks `check_device_command` before every command that
    /// touches a phone and gives up after a second, while a sampling cycle
    /// holds this actor up to three. That route reads only what is kept
    /// under locks and the desk's own actor; every other enters here.
    nonisolated func handle(
        _ request: HelperRouteRequest,
        context: RequestContext = .unknown
    ) async throws -> HelperRouteResponse {
        if request.isTheLoadDesks {
            // Outside this actor too: `saqlume-run` gives up on an answer
            // after five seconds and runs outside the queue, while a cycle
            // holds this actor up to eight under load. The desk is an actor of
            // its own, and the routes read only what is kept under locks.
            RouteTiming.markEntered()
            do {
                return try await loadRoute(request, context: context)
            } catch {
                Task { await self.logFailure(component: "ipc", operation: request.kind.rawValue, error: error) }
                throw error
            }
        }
        guard case let .checkDeviceCommand(check) = request else {
            return try await handleOnActor(request, context: context)
        }
        RouteTiming.markEntered()
        do {
            return try await checkDeviceCommand(check)
        } catch {
            // Written down beside the answer, not before it: the journal is
            // this actor's, and the answer must not wait for it.
            Task { await self.logFailure(component: "ipc", operation: request.kind.rawValue, error: error) }
            throw error
        }
    }

    private func handleOnActor(
        _ request: HelperRouteRequest,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        // In this actor at last: the time until here is the queue a sampling
        // cycle holds, `SlowRoute.waited`.
        RouteTiming.markEntered()
        do {
            return try await route(request, context: context)
        } catch {
            logFailure(component: "ipc", operation: request.kind.rawValue, error: error)
            throw error
        }
    }

    /// A late answer left no trace either: a route that held the window's line
    /// for half a minute looked, in the journal, like nothing at all.
    ///
    /// Each says how much of its time went waiting for this actor, and
    /// whether the answer reached anyone: see `SlowRoute`.
    func noteSlowRoute(_ route: SlowRoute) async {
        var fields: [String: DiagnosticLogValue] = [
            "component": .string("ipc"),
            "operation": .string(route.type),
            "status": .string(route.outOfLine ? "slow_out_of_line" : "slow_on_the_line"),
            "duration_ms": .number(Self.milliseconds(route.took)),
            "answered": .bool(route.answered),
        ]
        if let waited = route.waited {
            fields["waited_ms"] = .number(Self.milliseconds(waited))
        }
        try? foundation?.logger.log(level: .warning, event: "runtime.operation.slow", fields: fields)
    }

    /// A sampling cycle that took longer than `slowCycleThreshold`, said as a
    /// slow route is. `held` is the part before its first await, when no
    /// route could enter this actor: the window's `set_owner_terminal` waited
    /// behind such cycles on 2026-10-27, when they ran 40 to 118 seconds and
    /// the journal could not say how much of it was held.
    func noteIfSlowCycle(took: Duration, held: Duration?, steps: [String: Duration] = [:]) {
        guard took >= dependencies.slowCycleThreshold else { return }
        var fields: [String: DiagnosticLogValue] = [
            "component": .string("sampling"),
            "operation": .string("cycle"),
            "status": .string("slow_cycle"),
            "duration_ms": .number(Self.milliseconds(took)),
        ]
        if let held {
            fields["held_ms"] = .number(Self.milliseconds(held))
        }
        for (step, duration) in steps {
            fields[step] = .number(Self.milliseconds(duration))
        }
        try? foundation?.logger.log(level: .warning, event: "runtime.operation.slow", fields: fields)
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds * 1000 + attoseconds / 1_000_000_000_000_000)
    }

    private func route(
        _ request: HelperRouteRequest,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        switch request {
        case let .rateLimits(report):
            try await takeRateLimits(report)
            return HelperRouteResponse(type: "rate_limits_accepted", payload: [:])
        case let .hookEvent(said):
            // Claude Code's word of a turn the owner cut from the window is
            // the owner's, whoever it names.
            let event = ownersCuts.owned(said)
            // Before the tracker hears the event: a cycle between the two
            // would call for a stop whose word it had not read.
            await noteWaits(of: event)
            guard sessions?.acceptHookEvent(event) == true else {
                throw LiveHelperDaemonError.stageUnavailable
            }
            if let run = event.run {
                heavyRunCalls.note(run, vendor: event.vendor, sessionID: event.sessionID, at: event.timestamp)
            } else if event.event == "SessionEnd" {
                heavyRunCalls.drop(vendor: event.vendor, sessionID: event.sessionID)
            }
            // The copy it works in is taken from here on (task 453).
            let saidPlace = noteSessionTurn(event)
            defer { saidPlace?.say(nil) }
            await takeModel(of: event)
            // Every end of the main agent's turn, a cut one too: the prompt
            // after Esc is a new turn's (the codex review of task 130,
            // 2026-12-06). A subagent's end is the subagent's.
            if ["Stop", "StopFailure", "Interrupt", "SessionEnd"].contains(event.event), event.subagentID == nil {
                sessionSummaries.turnEnded(vendor: event.vendor, sessionID: event.sessionID)
            }
            // A turn the bridge's end may have cut: No in the terminal says
            // nothing else, and the next prompt starts a turn of its own.
            settleTheCutGuess(event)
            if Self.letsThePickerGo(event) {
                let key = PickerDesk.Key(vendor: event.vendor, sessionID: event.sessionID)
                pickerDesk.release(key, at: event.timestamp)
                await dropConsoleQuestions(key)
            }
            if Self.letsThePermissionGo(event) {
                permissionDesk.release(
                    PermissionDesk.Key(vendor: event.vendor, sessionID: event.sessionID), at: event.timestamp
                )
            }
            // `/clear` ends the conversation: «/clear очищает» (the owner,
            // 2026-11-12). The agent leaving does not: Claude Code and Codex
            // take the same conversation up again under its id (`--resume`,
            // a background job started again), and History lost all of it
            // before that — «старых записей нет» (the owner, 2026-11-25). A
            // conversation nobody adds to is forgotten in time instead.
            if event.event == "SessionEnd", event.stopReason == "clear" {
                sessionConversations.drop(vendor: event.vendor, sessionID: event.sessionID)
                forgetSessionChanges(vendor: event.vendor, sessionID: event.sessionID)
            }
            let moment = dependencies.clock()
            // A working session whose line «Сейчас» stands still is told so at
            // its next command: the bridge's guard takes the reminder.
            if event.event == "PreToolUse" || event.event == "PostToolUse",
               event.vendor != .agy, event.subagentID == nil,
               let stale = sessionSummaries.staleStep(
                   vendor: event.vendor, sessionID: event.sessionID,
                   tookStep: event.tookStep == true, at: moment
               ) {
                Self.tell(
                    .session(vendor: event.vendor, sessionID: event.sessionID),
                    Self.staleStepNotice(stale, at: moment, in: resolvedLanguage()),
                    in: summaryNoticeBox
                )
            }
            // Read at every event of the session itself, so that a command
            // stands before the steps of the turn it started; not at its end,
            // when nothing more is said.
            if event.vendor != .agy, event.subagentID == nil, event.event != "SessionEnd" {
                // The error the turn before ended on stands before the
                // prompt that follows it.
                if event.vendor == .codex {
                    takeCodexTurnFailures(
                        threadID: event.sessionID, cwdBasename: event.cwdBasename, atEvent: true
                    )
                }
                takeOwnerCommands(
                    vendor: event.vendor, sessionID: event.sessionID, turn: Self.turnMoment(of: event), atEvent: true
                )
            }
            if event.subagentID == nil, event.event == HookEvent.stopSentBack {
                noteSentBack(stoppedAt: event.timestamp, vendor: event.vendor, sessionID: event.sessionID)
            } else if event.subagentID == nil, ["UserPromptSubmit", "Interrupt", "StopFailure"].contains(event.event) {
                forgetTurnAnswer(vendor: event.vendor, sessionID: event.sessionID)
                if event.event == "UserPromptSubmit" {
                    noteTurnStart(at: event.timestamp, vendor: event.vendor, sessionID: event.sessionID)
                    await takeBackReadiness(vendor: event.vendor, sessionID: event.sessionID)
                }
            }
            if event.subagentID == nil, ["Stop", "Interrupt", "StopFailure"].contains(event.event) {
                await settleReadiness(after: event)
            }
            if let answer = event.answer {
                // The text right before the turn's last, read just now, is
                // the summary's answer with it when it is the longer, as the
                // page shows it: «последний всегда белый. если перед ним
                // ответ больше его по длине, то тоже белый» (the owner on
                // the trial of task 340). The answer stands in the book
                // even when it is that text, said before a call: the page
                // shows it once, as the turn's end (`turnTextsInPlace`).
                let turnSoFar = sessionConversations.turnSoFar(vendor: event.vendor, sessionID: event.sessionID)
                let texts = Self.textsBefore(answer, in: turnSoFar)
                sessionConversations.add(
                    .answer, text: answer, vendor: event.vendor, sessionID: event.sessionID, at: moment
                )
                // The ways to go on under it, as the field shows them under
                // the answer: «добавь подсказки в историю» (the owner,
                // 2026-11-26). Under each answer they still go with: over
                // the whole agent History is where they are seen, «не вижу
                // подсказок» (the owner, 2026-11-27, after two answers
                // with the same ways had them under the first alone).
                // Under a report only ways passed since the turn began:
                // those of the turn before were for its report, and a turn
                // the owner did not start keeps them (task 437, the review's
                // finding 1: under the new report stood the old ways). A
                // quiet answer, which the guard does not send back for ways,
                // keeps them under it: after a line of the window, whose
                // prompt spends the ways above, History had none to press
                // (round 2, finding 1).
                if let summary = sessionSummaries.summary(vendor: event.vendor, ids: [event.sessionID]),
                   let ways = summary.suggestions,
                   passedThisTurn(summary, vendor: event.vendor, sessionID: event.sessionID)
                       || SummaryStopGuard.quiet(answer) {
                    sessionConversations.addUnlessSaid(
                        .suggestions, text: ways.joined(separator: "\n"), vendor: event.vendor,
                        sessionID: event.sessionID, at: moment, sinceAnswer: true
                    )
                }
                await noteAgentsAnswer(
                    answer, texts: texts,
                    stoppedAt: event.timestamp, vendor: event.vendor, sessionID: event.sessionID
                )
            }
            // The error that ended the turn, in History as Claude Code wrote
            // it: «мне было бы интересно увидеть саму ошибку в Беседе» (the
            // owner, 2026-12-06). Not an answer: neither the summary nor the
            // ways to go on take it.
            if let failureText = event.failureText, event.subagentID == nil {
                sessionConversations.add(
                    .failure, text: failureText, vendor: event.vendor, sessionID: event.sessionID, at: moment
                )
            }
            // A turn Claude Code cut itself stays in History where it was
            // cut, after the next prompt too: the book keeps who cut it, and
            // the window says it in its language (task 344). Another
            // session stops a turn on purpose, and its stop stays as it was.
            if let cut = event.cutKind, cut != HookEvent.cutBySession {
                sessionConversations.add(.cut, text: cut, vendor: event.vendor, sessionID: event.sessionID, at: moment)
            }
            if event.startedByNotice == true, event.subagentID == nil {
                noteNoticeTurn(vendor: event.vendor, sessionID: event.sessionID)
            } else if event.event == "UserPromptSubmit", event.subagentID == nil, event.prompt == nil {
                // A turn the agent's own scheduler starts (`/loop`) owes
                // nothing; a notice left by a turn before it, as one heard
                // after its own end, is not this turn's.
                _ = summaryDueBox?.withdraw(
                    SummaryStopGuard.noticeTurnMark, vendor: event.vendor, sessionID: event.sessionID)
            }
            // A turn the owner cut short owes nothing: Codex and Claude Code
            // say so with `Interrupt` and no `Stop`, and the notice would
            // send back the next turn, whatever started it (task 57's
            // review). Nor does a turn an API error ended: no guard stands
            // on its `StopFailure` to take the notice (task 130).
            if event.event == "Interrupt" || event.event == "StopFailure", event.subagentID == nil {
                summaryDueBox?.remove(vendor: event.vendor, sessionID: event.sessionID)
                feedDueBox?.remove(vendor: event.vendor, sessionID: event.sessionID)
            }
            if let armed = event.scheduledPrompt {
                sessionSummaries.armed(armed, vendor: event.vendor, sessionID: event.sessionID, at: moment)
            }
            // The message comes whole; the field keeps its own cut of it. A
            // turn the scheduler fires comes as a typed message, never as a
            // picker's answer, whose folded marks could read as armed words
            // (task 132's second review).
            let firing = event.event == "UserPromptSubmit"
                && (event.prompt.flatMap(SessionSummary.armedText).map {
                    sessionSummaries.isArmed($0, vendor: event.vendor, sessionID: event.sessionID)
                } ?? false)
            if let prompt = event.prompt, let ask = SessionSummary.askText(prompt, keepingQuestions: true),
               !firing {
                // The picker's questions right before the owner's answer.
                if let question = event.question {
                    sessionConversations.add(
                        .question, text: question, vendor: event.vendor, sessionID: event.sessionID, at: moment
                    )
                }
                // Its pictures stand with it in History, as in a task's
                // feed: copies of the book's own, since the agent's files
                // may go before the message does (task 405).
                let pictures = event.event == "UserPromptSubmit" && event.subagentID == nil
                    ? sessionConversations.keepPictures(
                        copiesOf: event.pictures ?? [], vendor: event.vendor, sessionID: event.sessionID)
                    : []
                sessionConversations.add(
                    .prompt, text: prompt, vendor: event.vendor, sessionID: event.sessionID, at: moment,
                    pictures: pictures
                )
                saidPlace?.say(sessionConversations.lastPrompt(vendor: event.vendor, sessionID: event.sessionID))
                if Self.isWindowsLine(prompt) {
                    noteNoticeTurn(vendor: event.vendor, sessionID: event.sessionID)
                } else {
                    await noteOwnersMessage(
                        ask, whole: prompt, answering: event.event != "UserPromptSubmit", vendor: event.vendor,
                        sessionID: event.sessionID)
                }
                // Typed words alone: a picker's answer comes by another hook.
                if event.event == "UserPromptSubmit", event.subagentID == nil {
                    await putOwnersWordsIntoTheFeeds(
                        prompt, vendor: event.vendor, sessionID: event.sessionID, process: event.process?.identity,
                        at: event.timestamp, pictures: event.pictures ?? [])
                }
            } else if event.prompt == nil, let question = event.question {
                // The picker sent with no answer: its questions alone, for
                // the window to say none came (`HookSanitizer.answeredNothing`).
                sessionConversations.add(
                    .question, text: question, vendor: event.vendor, sessionID: event.sessionID, at: moment
                )
            }
            return HelperRouteResponse(type: "hook_event_accepted", payload: [:])
        case let .updateSettings(sent):
            try await refuseOwnerOnlyChange(from: shared.settings(), to: sent, context: context)
            // Read after the check, which may await a scan of the processes: a
            // silence, a section or a mark written meanwhile is kept, not undone.
            // The verdict holds for what is read now: it awaits only for a
            // change it judged a loosening, and then the caller either is the
            // window, which may change anything, or is refused.
            let previous = shared.settings()
            // The owner's sections and silences are written only by their own
            // routes and by the helper: the window sends the whole object back
            // from what it last saw, and a move made in the panel since would be
            // undone by it.
            let settings = sent.keepingAgentSections(of: previous)
                .keepingMutedSessions(of: previous)
                .keepingOwnSessions(of: previous)
            if previous.telegramEnabled, !settings.telegramEnabled {
                try await transitionTelegramToDisabled(settings)
            } else {
                try persist(settings: settings)
                shared.set(settings: settings)
            }
            let activeAgentCount = settings.monitoringEnabled
                ? shared.snapshot()?.agents.count ?? 0
                : 0
            applySleep(settings: settings, activeAgentCount: activeAgentCount)
            // The language the standard workflow speaks may have changed:
            // the lists the window reads carry it again. The mark goes out
            // with `publishIncidentSnapshot()` below, beside the new settings.
            await noticeTrackerWorkflowChange(publishing: false)
            if settings.telegramEnabled {
                do {
                    try await startTelegram()
                } catch KeychainStoreError.locked {
                    // The channel stays on: the cycle starts it once the
                    // wallet opens, as the answer promises. A channel already
                    // waiting so is no reason to refuse another setting
                    // (task 109).
                    await publishIncidentSnapshot()
                    if !previous.telegramEnabled { throw KeychainStoreError.locked }
                    return try response(type: "settings_updated", value: settings)
                } catch {
                    // The start awaited the network: the sections as they are now.
                    let disabled = Self.withTelegramEnabled(false, from: settings)
                        .keepingAgentSections(of: shared.settings())
                        .keepingMutedSessions(of: shared.settings())
                        .keepingOwnSessions(of: shared.settings())
                    try? persist(settings: disabled)
                    shared.set(settings: disabled)
                    // The window sees the channel off, and the workflow mark
                    // noticed above, now rather than on the next publish.
                    await publishIncidentSnapshot()
                    throw error
                }
            }
            // The snapshot stream is the UI's source of truth for state. Answering a
            // mutation without republishing leaves a window where the reply carries
            // the new value and the last event still carries the old one.
            await publishIncidentSnapshot()
            return try response(type: "settings_updated", value: settings)
        case let .queryHistory(query):
            let persistence = try requireStore().persistence
            let page = try await persistence.query(from: query.from, to: query.to)
            return try response(type: "history", value: limited(page, to: query.limit))
        case let .queryHostSeries(query):
            let persistence = try requireStore().persistence
            // The width is the daemon's to choose: the caller knows how many
            // points its chart can show, not how long the window turned out.
            let seconds = HostSeries.bucketSeconds(
                window: query.to.timeIntervalSince(query.from),
                buckets: query.buckets
            )
            return try response(
                type: "host_series",
                value: HostSeries(
                    bucketSeconds: seconds,
                    buckets: try await persistence.hostSeries(
                        from: query.from,
                        to: query.to,
                        bucketSeconds: seconds
                    )
                )
            )
        case let .queryIncidents(query):
            let persistence = try requireStore().persistence
            return try response(
                type: "incidents",
                value: IncidentPage(
                    incidents: try await persistence.incidents(
                        from: query.from,
                        to: query.to,
                        limit: query.limit
                    )
                )
            )
        case .describeAdb:
            return try await describeAdbFacts()
        case .describeIos:
            return try await describeIosFacts()
        case let .connectDeviceOverWifi(serial, port):
            return try await connectDeviceOverWifi(serial: serial, port: port)
        case let .connectDeviceAtAddress(address):
            return try await connectDeviceAtAddress(address: address)
        case let .forgetAdbAddress(address):
            return try await forgetAdbAddress(address: address)
        case let .forgetIosDevice(udid):
            return try await forgetIosDevice(udid: udid)
        case let .prepareIosDevice(udid):
            return try await prepareIosDevice(udid: udid)
        case let .pairIosDevice(udid):
            return try await pairIosDevice(udid: udid)
        case let .disconnectDevice(address):
            return try await disconnectDevice(address: address)
        case .startAdbServer:
            return try await startAdbServer()
        case let .appCallDone(callID, result, error):
            guard let socket else { throw LiveHelperDaemonError.stageUnavailable }
            // Noted whether or not anything still waited: a late answer is not
            // the window's mistake, and a refusal would leave it nothing to do.
            await socket.appCalls.complete(callID: callID, result: result, error: error)
            return HelperRouteResponse(type: "app_call_noted", payload: [:])
        case let .captureScreen(target, scale):
            return try await captureScreen(target, scale: scale, context: context)
        case .describeApp:
            return try await describeApp(context: context)
        case .describeCaller:
            return try await describeCaller(context: context)
        case let .runInApp(run):
            try Self.refuseRunsWhereTheWindowStartsNone(onLinux: !dependencies.windowStartsRuns)
            return try await runInApp(run, context: context)
        case let .describeRun(runID):
            try Self.refuseRunsWhereTheWindowStartsNone(onLinux: !dependencies.windowStartsRuns)
            return try await askAboutRun("describe_run", runID: runID, context: context)
        case let .stopRun(runID):
            try Self.refuseRunsWhereTheWindowStartsNone(onLinux: !dependencies.windowStartsRuns)
            return try await askAboutRun("stop_run", runID: runID, context: context)
        case let .takeDevice(take):
            return try await takeDevice(take, context: context)
        case let .dropDevice(device):
            return try await dropDevice(device, context: context)
        case .describeDevices:
            return try await describeDevices(context: context)
        case let .setDeviceLease(device):
            return try await setDeviceLease(device, context: context)
        case let .dropDeviceLease(device):
            return try await dropDeviceLease(device, context: context)
        case let .seizeDeviceLease(device):
            return try await seizeDeviceLease(device, context: context)
        case let .handOverDeviceLease(device, target):
            return try await handOverDeviceLease(device, to: target, context: context)
        case let .takeLeaseNotice(device, holder, process, back):
            return try await takeLeaseNotice(device, of: holder, process: process, back: back, context: context)
        case let .grantNoticeTake(device, holder, process, again):
            return try await grantNoticeTake(device, of: holder, process: process, again: again, context: context)
        case let .grantNoticeDone(id):
            return try await grantNoticeDone(id, context: context)
        case let .grantNoticeReturn(id):
            return try await grantNoticeReturn(id, context: context)
        case let .leaveDeviceQueues(holder, process):
            return try await leaveDeviceQueues(holder, process: process, context: context)
        case let .checkDeviceCommand(check):
            return try await checkDeviceCommand(check)
        case let .checkHeavyRun(check):
            return checkHeavyRun(check)
        case let .checkTurnEnd(check):
            return await checkTurnEnd(check)
        case .readyToEnd:
            return try await readyToEnd(context: context)
        case let .askPicker(ask):
            return await askPicker(ask)
        case let .pollLimits(target):
            return try await pollLimits(target, context: context)
        case let .answerPicker(answer):
            return try await answerPicker(answer, context: context)
        case let .declinePicker(decline):
            return try await declinePicker(decline, context: context)
        case let .askPermission(ask):
            return await askPermission(ask)
        case let .answerPermission(answer):
            return try await answerPermission(answer, context: context)
        case let .setSummary(overall, now, suggestions, recommended, drafts, folder, waiting, knowsWaiting):
            return try await setSummary(
                overall: overall, now: now, suggestions: suggestions, recommended: recommended, drafts: drafts,
                folder: folder, waiting: waiting, knowsWaiting: knowsWaiting, context: context
            )
        case .describeHooks:
            await initialHookSetup?.value
            // Reading files and hashing seven megabytes of bridge, so it goes the
            // same way installation does: off the actor, where a wait would stall
            // sampling, IPC and Telegram for its whole length.
            let answer = try await Self.offActor(foundation?.hookManager) { manager in
                HookStates(
                    hooks: AgentVendor.installationOrder.map(manager.state(vendor:)),
                    mcpServer: manager.publishedMCPPath()
                )
            }
            return try response(type: "hook_states", value: answer ?? HookStates(hooks: []))
        case let .installHook(vendor):
            await initialHookSetup?.value
            // Publication runs an external binary and waits for it. Doing that on the
            // actor would stall sampling, IPC and Telegram for the whole wait.
            try await Self.offActor(foundation?.hookManager) { try $0.install(vendor: vendor) }
            return HelperRouteResponse(type: "hook_installed", payload: ["vendor": .string(vendor.rawValue)])
        case let .removeHook(vendor):
            await initialHookSetup?.value
            try await Self.offActor(foundation?.hookManager) { try $0.remove(vendor: vendor) }
            return HelperRouteResponse(type: "hook_removed", payload: ["vendor": .string(vendor.rawValue)])
        case let .setTelegramToken(token):
            if shared.settings().telegramEnabled {
                try await replaceTelegramToken(with: token)
            } else {
                let persistence = try requireStore().persistence
                _ = try makeTelegramSession(token: token, persistence: persistence)
                try credentials.setToken(token)
            }
            return HelperRouteResponse(type: "telegram_token_set", payload: [:])
        case .beginBinding:
            // A chat bound is written to the store: a locked or missing one
            // is said now, not after the owner has typed the code (task 109).
            try credentials.checkWritable()
            let challenge = try await binding.beginBinding()
            return HelperRouteResponse(type: "binding_challenge", payload: [
                "display_code": .string(challenge.displayCode),
                "expires_at": .string(Self.timestamp(challenge.expiresAt)),
            ])
        case let .prepareStop(sessionID):
            let stopCoordinator = try requireStopCoordinator()
            return try response(
                type: "stop_challenge",
                value: await stopCoordinator.prepare(sessionID: sessionID, channel: .local)
            )
        case let .prepareProcessStop(pid, startedAt):
            let stopCoordinator = try requireStopCoordinator()
            return try response(
                type: "stop_challenge",
                value: await stopCoordinator.prepare(
                    pid: pid,
                    startedAt: startedAt,
                    channel: .local
                )
            )
        case let .prepareProcessesStop(processes):
            let stopCoordinator = try requireStopCoordinator()
            return try response(
                type: "stop_challenge",
                value: await stopCoordinator.prepare(processes: processes, channel: .local)
            )
        case let .checkStop(challengeID):
            let stopCoordinator = try requireStopCoordinator()
            return try response(
                type: "stop_check",
                value: try await stopCoordinator.check(challengeID: challengeID)
            )
        case let .confirmStop(challengeID):
            let stopCoordinator = try requireStopCoordinator()
            return try response(type: "stop_result", value: await stopCoordinator.confirm(challengeID: challengeID))
        case let .prepareForceStop(resultID):
            let stopCoordinator = try requireStopCoordinator()
            return try response(type: "stop_challenge", value: await stopCoordinator.prepareForce(previousResultID: resultID))
        case .previewDiagnostics:
            let exporter = try requireFoundation().exporter
            return try response(type: "diagnostic_preview", value: exporter.preview())
        case let .exportDiagnostics(hash, destination):
            let exporter = try requireFoundation().exporter
            let output = try exporter.export(approvedManifestHash: hash, to: destination)
            return HelperRouteResponse(type: "diagnostic_exported", payload: [
                "filename": .string(output.lastPathComponent),
            ])
        case let .describeConversation(key, since, run):
            return describeConversation(key: key, since: since, run: run)
        case let .trackerList(project):
            return try await trackerList(project: project, context: context)
        case let .trackerTask(project, number):
            return try await trackerTask(project: project, number: number, context: context)
        case let .trackerRoutine(project, key):
            return try await trackerRoutine(project: project, key: key, context: context)
        case let .trackerArchivedRoutine(project, key):
            return try await trackerArchivedRoutine(project: project, key: key, context: context)
        case .trackerDirectory:
            return try await trackerDirectory(context: context)
        case let .trackerArchive(project, page):
            return try await trackerArchive(project: project, page: page, context: context)
        case let .trackerArchivedTask(project, number):
            return try await trackerArchivedTask(project: project, number: number, context: context)
        case let .describeTaskChanges(.task(project, number), renames, kept):
            return try await describeTaskChanges(
                project: project, number: number, renames: renames, kept: kept, context: context)
        case let .describeTaskChanges(.session(session, _), renames, kept):
            return try await describeSessionChanges(session, renames: renames, kept: kept, context: context)
        case let .keepChangeTexts(.task(project, number), blobs):
            return try await keepChangeTexts(project: project, number: number, blobs: blobs, context: context)
        case let .keepChangeTexts(.session(session, record), blobs):
            return try await keepSessionTexts(session, record: record, blobs: blobs, context: context)
        case let .taskChangesFiles(.task(project, number), range, offset):
            return try await taskChangesFiles(
                project: project, number: number, range: range, offset: offset, context: context)
        case let .taskChangesFiles(.session(session, record), range, offset):
            return try await sessionChangesFiles(
                session, record: record, range: range, offset: offset, context: context)
        case let .sessionComments(session, record):
            return try await sessionComments(session, record: record, context: context)
        case let .sendSessionComments(session, record, packet, process, isTyped):
            return try await sendSessionComments(
                session, record: record, packet: packet, process: process, isTyped: isTyped, context: context)
        case let .closeSessionComment(session, record, comment, closed):
            return try await closeSessionComment(
                session, record: record, comment: comment, closed: closed, context: context)
        case let .trackerAnalytics(project, asked, type):
            return try await trackerAnalytics(project: project, asked: asked, type: type, context: context)
        case let .trackerEventsSeen(project, ids):
            return try await trackerEventsSeen(project: project, ids: ids, context: context)
        case let .trackerEventsMissed(project, ids):
            return try await trackerEventsMissed(project: project, ids: ids, context: context)
        case let .trackerEventsWait(project, ids):
            return try await trackerEventsWait(project: project, ids: ids, context: context)
        case let .trackerEndSession(project, number, action):
            return try await trackerEndSession(project: project, number: number, action: action, context: context)
        case let .routineRun(project, routine):
            return try await routineRun(project: project, routine: routine, context: context)
        case let .reviewStop(project, number):
            return try await ownersReview(project: project, number: number, again: false, context: context)
        case let .reviewAgain(project, number):
            return try await ownersReview(project: project, number: number, again: true, context: context)
        case let .limitCallsAnnounced(ids):
            return try await limitCallsAnnounced(ids, context: context)
        case let .settingsProblemsAnnounced(id):
            return try await settingsProblemsAnnounced(id, context: context)
        case let .routineAnnounced(project, routine, ids, through):
            return try await routineAnnounced(
                project: project, routine: routine, ids: ids, through: through, context: context)
        case let .trackerNotesTake(holder):
            return try await trackerNotesTake(holder: holder, context: context)
        case let .trackerNotesDone(holder, ids):
            return try await trackerNotesDone(holder: holder, ids: ids, context: context)
        case let .trackerNotesReturn(holder, ids):
            return try await trackerNotesReturn(holder: holder, ids: ids, context: context)
        case let .trackerWorkflow(project, action):
            return try await trackerWorkflowFiles(project: project, action: action, context: context)
        case let .describeTracker(epic, task, archive, release, deferred, feed, routine, routineArchive, words):
            // A run launched before the move apart reads its routine by the
            // number it had (task 426, «Идущий запуск»).
            var former: RoutineKey?
            if let task { former = try await formerRoutine(task, context: context) }
            return try await describeTracker(
                epic: epic, task: former == nil ? task : nil, archive: archive, release: release, deferred: deferred,
                feed: feed, routine: former ?? routine, routineArchive: routineArchive, words: words, context: context)
        case let .takeRelease(release):
            return try await takeRelease(release, context: context)
        case let .setRelease(release, edit):
            return try await setRelease(release, edit: edit, context: context)
        case let .setType(task, type):
            return try await setTaskType(task, type: type, context: context)
        case let .addEpic(title, text, slug):
            return try await addEpic(title: title, text: text, slug: slug, context: context)
        case let .moveTask(task, epic, after):
            return try await moveTask(task, epic: epic, after: after, context: context)
        case let .moveToRelease(task, release, from, add):
            return try await moveTaskToRelease(task, release: release, from: from, add: add, context: context)
        case let .addRelease(title):
            return try await addRelease(title: title, context: context)
        case let .setRequest(target, text, reason):
            return try await setRequest(target, text: text, reason: reason, context: context)
        case let .setFields(task, fields, expected):
            return try await setTaskFields(task, fields: fields, expected: expected, context: context)
        case let .postTask(target, text):
            return try await postTask(try await formerTarget(target, context: context), text: text, context: context)
        case let .takeTask(target, slug, folder):
            if case let .routine(key) = target { return try await takeRoutine(key, context: context) }
            // A run launched before the move apart takes its routine by the
            // number it had (task 426, «Идущий запуск»).
            if case let .routine(key) = try await formerTarget(target, context: context) {
                return try await takeRoutine(key, context: context)
            }
            return try await setTaskStatus(
                target, status: .working, slug: slug, copy: TrackerCopyNaming(folder: folder, asked: false),
                taking: true, context: context)
        case let .setTask(target, status, quote, waits, reason, advice, outcome, known, files, composition, copyAsked):
            return try await setTaskStatus(
                target, status: status, slug: nil, quote: quote, waits: waits, reason: reason,
                advice: advice, outcome: TrackerStageOutcome(text: outcome, asked: known), files: files,
                composition: composition, copy: TrackerCopyNaming(folder: nil, asked: copyAsked), context: context)
        case let .setStage(target, stage, skip, rework, outcome, known, files, copy):
            return try await setStage(
                target, stage: stage, skip: skip, rework: rework,
                outcome: TrackerStageOutcome(text: outcome, asked: known), files: files, copy: copy, context: context)
        case let .startReview(task, folder, files, reason, quote):
            return try await startReview(
                task: task, folder: folder, files: files, reason: reason, quote: quote, context: context)
        case let .judgeBrief(task):
            throw TrackerRefusal.reviewByApp(task)
        case let .postReview(task, review):
            return try await postReview(task: task, review: review, context: context)
        case .takeLoadPlace, .takeQueuePlace, .loadPlaceLocked, .loadPlaceMissed, .loadPlacePaused, .setLoadHold, .setLoadOrder,
             .stopLoadRun, .pauseLoadRun, .routinePauseRun, .routineReturnAnswer, .describeLoad:
            // `handle` sends these past this actor; a call made here goes the
            // same way.
            return try await loadRoute(request, context: context)
        case let .addTask(
            epic, title, text, slug, type, tags, deferred, project, quote, routine, schedule, script, scheduleKey,
            fields):
            if let schedule {
                return try await addRoutineTask(
                    key: scheduleKey, title: title, text: text, slug: slug, settings: schedule, script: script,
                    quote: quote,
                    alone: epic == nil && type == nil && tags.isEmpty && !deferred && project == nil
                        && routine == nil && fields.isEmpty,
                    context: context)
            }
            return try await addTask(
                epic: epic, title: title, text: text, slug: slug, type: type, tags: tags, deferred: deferred,
                project: project, quote: quote, routine: try await addedFor(routine, context: context),
                fields: fields, context: context)
        case let .finishRun(routine, outcome, report, details, state, next, nextReason):
            return try await finishRun(
                try await routineKey(routine, context: context), outcome: outcome, report: report,
                details: details, state: state, next: next, nextReason: nextReason, context: context)
        case let .runRoutine(routine):
            return try await runRoutine(routine, context: context)
        case let .offerTask(target, title, text, project, advice, verdict, finding, asked, unfit):
            return try await offerTask(
                target, title: title, text: text, project: project, advice: advice, verdict: verdict,
                finding: finding, asked: asked, unfit: unfit, context: context)
        case let .askOwner(target, question, optional, show, unfit):
            return try await askOwner(
                target, question: question, optional: optional, show: show, unfit: unfit, context: context)
        case let .setQuestion(target, number, end):
            return try await setQuestion(target, question: number, end: end, context: context)
        case let .answerComments(task, answers):
            return try await answerComments(task, answers: answers, context: context)
        case let .answerSessionComments(record, answers):
            return try await answerSessionComments(record, answers: answers, context: context)
        case let .setQueue(asked):
            return try await setQueue(asked, context: context)
        case .describeQueues:
            return try await describeQueues(context: context)
        case let .describeSettings(asked):
            return try await describeSettings(asked, context: context)
        case let .setSetting(asked):
            return try await setSetting(asked, context: context)
        case let .setOffer(target, offer, added, quote):
            return try await setOffer(target, offer: offer, added: added, quote: quote, context: context)
        case let .proposeEdit(routine, proposal, unfit):
            return try await proposeEdit(routine: routine, proposal: proposal, unfit: unfit, context: context)
        case let .setEdit(routine, edit, decision, quote):
            return try await setEdit(routine: routine, edit: edit, decision: decision, quote: quote, context: context)
        case let .putFile(target, name, source, project):
            return try await putFile(
                try await formerTarget(target, context: context), name: name, source: source, project: project,
                context: context)
        case let .trackerChange(project, change, delivered, typing, typingProcess):
            return try await trackerChange(
                project: project, change: change, delivered: delivered, typing: typing,
                typingProcess: typingProcess, context: context)
        case .describeRules:
            // Read from the engine that actually runs rather than rebuilt from the
            // default set, so the catalogue cannot describe rules other than these.
            return try response(
                type: "rule_catalogue",
                value: RuleCatalogue(
                    rules: await requireStore().incidents
                        .ruleDescriptions(settings: shared.settings())
                )
            )
        case .checkForUpdates:
            let releaseChecks = try requireFoundation().releaseChecks
            return try response(type: "release_status", value: try await releaseChecks.check())
        case let .acknowledgeSession(sessionID, since):
            // Not a refusal when nothing was waiting: the owner may have clicked in
            // the second the agent answered. The answer says whether anything moved.
            let changed = sessions?.acknowledgeSession(id: sessionID, since: since) ?? false
            if changed {
                keepSeenWaits()
                await noteSeenByPress(sessionID)
                // Republished now rather than on the next tick: he clicked, and the
                // row should step down while his hand is still on the mouse.
                await republishAgents { $0.id == sessionID ? $0.marked(attention: .seen) : $0 }
            }
            return HelperRouteResponse(
                type: "session_acknowledged",
                payload: ["changed": .bool(changed)]
            )
        case let .setOwnerTerminal(tty):
            // Where he is looking, as a terminal name; the helper neither knows
            // nor asks which program shows it. Republished when an episode was
            // seen by it, for the same reason a click is — and when the terminal
            // itself moved, because the panel marks the row he is sitting in and
            // a mark that waited for the next sampling cycle would follow him
            // several seconds late. Focus is switched by a person and the watcher
            // already coalesces bursts, so this costs few publications.
            let moved = sessions?.ownerTerminal != tty
            let changed = sessions?.setOwnerTerminal(tty, at: dependencies.clock()) ?? false
            if changed { keepSeenWaits() }
            if changed, let tty {
                await republishAgents {
                    $0.tty == tty && $0.attention == SessionAttention.unseen.rawValue
                        ? $0.marked(attention: .seen) : $0
                }
            } else if moved {
                await republishAgents { $0 }
            }
            await noteOwnersVisit()
            return HelperRouteResponse(
                type: "owner_terminal_set",
                payload: ["changed": .bool(changed)]
            )
        case let .setSessionOwn(key, own):
            return try await setSessionOwn(key, own: own, context: context)
        case let .setSessionTracking(sessionID, muted):
            // The one settings write the helper makes on the owner's behalf. Written
            // here rather than sent whole by a window, so the compact panel — where
            // he mutes — never becomes a second writer racing the first.
            let settings = shared.settings().withSession(
                sessionID, muted: muted, since: dependencies.clock())
            try persist(settings: settings)
            shared.set(settings: settings)
            // Silenced at work, it is silenced for the stop that work ends in:
            // the work already going on must not release it on the next cycle.
            if muted, sessionRegistry.session(id: sessionID)?.isAtWork == true {
                silencedAtWork.insert(sessionID)
            } else {
                silencedAtWork.remove(sessionID)
            }
            // Its conversation from the press rather than from the next cycle,
            // which the row may not live to see.
            if muted, let conversation = rowConversations[sessionID] {
                silencedConversations[sessionID] = conversation
            }
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "session_tracking_set", payload: [:])
        case let .setProcessPin(programName, pinned):
            // The other settings write the helper makes on the owner's behalf, and
            // for the same reason as the one above: he pins from the panel, and a
            // window sending the whole settings object back would race it.
            let settings = shared.settings().withProgram(programName, pinned: pinned)
            try persist(settings: settings)
            shared.set(settings: settings)
            await republishPins()
            return HelperRouteResponse(type: "process_pin_set", payload: [:])
        case let .setPanelFold(name, folded):
            // The fourth settings write the helper makes on the owner's behalf,
            // and for the same reason as the three above: he folds from the
            // panel, and a window sending the whole settings object back would
            // race it.
            let settings = shared.settings().withFold(name, folded: folded)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "panel_fold_set", payload: [:])
        case let .setDevicePin(device, pinned):
            // Another settings write the helper makes on the owner's behalf, for
            // the fold's reason: he pins from the panel.
            let settings = shared.settings().withDevice(device, pinned: pinned)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "device_pin_set", payload: [:])
        case let .setFolderPin(folder, pinned):
            // A pin of the agents block, written for the device pin's reason.
            let settings = shared.settings().withFolder(folder, pinned: pinned)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "folder_pin_set", payload: [:])
        case let .setAgentSection(section):
            // The owner's sections, their places and their order are written
            // here and nowhere else — `update_settings` keeps what the helper
            // has — for the reason the fold is: he moves from the panel.
            let settings = try shared.settings().withAgentSection(section)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "agent_section_set", payload: [:])
        case let .deleteAgentSection(id):
            let settings = shared.settings().withoutAgentSection(id)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "agent_section_set", payload: [:])
        case let .setSessionSection(sessionID, sectionID):
            let current = shared.settings()
            if let sectionID {
                // A section belongs to the folder it was made in, and a session
                // goes only into a section of the folder it works in now — read
                // off the last snapshot, the one the panel drew the press from —
                // or of the checkout that folder is a worktree of.
                guard let section = current.agentSections.first(where: { $0.id == sectionID })
                else { throw AgentSectionRefusal.unknownSection }
                // A session with no folder known has no section to go into. A
                // conversation Claude Code unloaded is a row of its folder too.
                let snapshot = shared.snapshot()
                let folders: [String?]
                if let session = snapshot?.agents.first(where: { $0.id == sessionID }) {
                    folders = [session.cwd, session.project]
                } else if let unloaded = snapshot?.unloadedSessions.first(where: { $0.id == sessionID }) {
                    folders = [unloaded.cwd, unloaded.project]
                } else {
                    throw AgentSectionRefusal.unknownSession
                }
                guard folders.contains(section.folder) else { throw AgentSectionRefusal.anotherFolder }
            }
            let settings = current.withSessionSection(sessionID, sectionID)
            try persist(settings: settings)
            shared.set(settings: settings)
            // As a silence takes its conversation: from the press.
            if sectionID != nil, let conversation = rowConversations[sessionID] {
                placedConversations[sessionID] = conversation
            }
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "session_section_set", payload: [:])
        case let .setSectionOrder(names):
            let settings = shared.settings().withSectionOrder(names)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "section_order_set", payload: [:])
        case let .setSectionColour(name, colour):
            let settings = shared.settings().withSectionColour(name, colour)
            try persist(settings: settings)
            shared.set(settings: settings)
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "section_colour_set", payload: [:])
        case let .setProcessRows(rows):
            // The fifth, and the only one of the family that changes how much the
            // cycle composes rather than only what the panel draws. The rows come
            // back with the answer rather than with the next cycle: every cycle
            // composes the longest length the panel offers, so a new length is a
            // cut of what is already in hand. See `republishConsumerRows()`.
            let settings = shared.settings().withProcessRows(rows)
            try persist(settings: settings)
            shared.set(settings: settings)
            await republishConsumerRows()
            return HelperRouteResponse(type: "process_rows_set", payload: [:])
        case let .setSleepChoices(mode, lidHoldEnabled):
            // The third settings write the helper makes on the owner's behalf,
            // and for the same reason as the two above: he switches sleep from
            // the panel now, and a window sending the whole settings object back
            // would race it.
            let settings = shared.settings().withSleepChoices(
                mode: mode,
                lidHoldEnabled: lidHoldEnabled
            )
            try persist(settings: settings)
            shared.set(settings: settings)
            // At once rather than at the next sampling cycle: the owner pressed
            // a button about sleep, and five seconds of the old answer is five
            // seconds of a Mac doing what he has just told it not to.
            applySleep(
                settings: settings,
                activeAgentCount: settings.monitoringEnabled
                    ? shared.snapshot()?.agents.count ?? 0
                    : 0
            )
            await publishIncidentSnapshot()
            return HelperRouteResponse(type: "sleep_choices_set", payload: [:])
        case .prepareUninstall:
            return HelperRouteResponse(type: "uninstall_plan", payload: [
                // Every hook `remove_integrations` takes out, then Telegram.
                "integrations": .array(
                    AgentVendor.installationOrder.map { .string("\($0.rawValue)_hook") } + [.string("telegram")]
                ),
                "data_directory_basename": .string(baseDirectory.lastPathComponent),
                // The whole folder, links resolved: on Linux the window takes
                // it to the Trash too when it is not its own, a helper set up
                // under another XDG_DATA_HOME (task 431).
                "data_directory": .string(baseDirectory.resolvingSymlinksInPath().path),
                "service_management_owned_by_ui": .bool(true),
            ])
        case .removeIntegrations:
            // Here rather than on the stop below. This is the route that empties
            // the installation, so this is the moment after which the data
            // folder is on its way to the Trash — and a stop is a stop whoever
            // asked for it. Setting it on the stop silenced the journal for the
            // registration cycle too, which stops the running helper the same
            // way and is not a removal at all.
            isStoppingForUninstall = true
            // The hooks first (task 110): a secret store that is locked or
            // missing must not leave them standing.
            await initialHookSetup?.value
            for vendor in AgentVendor.installationOrder {
                try await Self.offActor(foundation?.hookManager) { try $0.remove(vendor: vendor) }
            }
            var payload: [String: JSONValue] = [:]
            if let left = try await removeTelegramForUninstall() { payload["telegram_left"] = .string(left) }
            return HelperRouteResponse(type: "integrations_removed", payload: payload)
        case .shutdownHelper:
            Task { [termination] in
                try? await Task.sleep(for: .milliseconds(250))
                await termination.requestShutdown()
            }
            return HelperRouteResponse(type: "shutdown_accepted", payload: [:])
        }
    }

    /// What a Claude Code status line said of the limits of its session's
    /// login, kept by that login: sessions of one account share them.
    ///
    /// The login is the one the report names, taken by the status line from
    /// its own process (`RateLimitReport.login`). The session's row in the
    /// last snapshot names it only for a bridge that does not say it: a job
    /// moved to another login runs its next line under the new one while the
    /// row still says the old, and a report put under the wrong login stands
    /// there up to a week — the merge keeps the larger number, and takes a
    /// later reset as the next window whole, which put `c2`'s week at 52% in
    /// place of `c1`'s at 100% (task 246). A session without a row yet is
    /// skipped all the same, and the next answer of the model sends its
    /// numbers again. Not the session the registry tracks: its login is the
    /// process's as it was started, without the login a job's spare is
    /// given at the handover.
    ///
    /// The book merges what the sessions of a login say, each the numbers of
    /// its own last answer (`RateLimitBook.apply`). What a session says is
    /// weighed against its own last word first (`SessionLimitsBook`): its
    /// changed windows are a new answer's, taken as they are — a lower
    /// number after a change of plan too, and a window it no longer says
    /// gone (task 262); its changed context alone sets them only where no
    /// other session's new numbers did (`RateLimitBook.Source.newContext`);
    /// its repeat is left out; its first word is merged by the larger
    /// number. Only a change is written
    /// and published: a status line says the same numbers after every
    /// answer, and with `refreshInterval: 1` every second, and an idle
    /// session repeats old ones. Hearing them again moves nothing, the
    /// moment of the last change included.
    ///
    /// The context the report carries is the session's own, not its
    /// login's: it is kept by conversation whether or not the cycle has the
    /// session's row yet, put on the row at once when it has, and published
    /// on a change; a report that says the session has none now takes the
    /// number off. A report with no windows — a key login's, or a session's
    /// before its first answer — leaves the limits alone.
    /// The model a session's hook named (task 329), kept by conversation
    /// whether or not the tracker takes the event for a row; a change is
    /// put on the rows at once, not a cycle later.
    func takeModel(of event: HookEvent) async {
        guard let model = event.model,
              sessionModelBook.apply(model, vendor: event.vendor, sessionID: event.sessionID, at: event.timestamp),
              let current = shared.snapshot(),
              current.agents.map(withHeardContext) != current.agents else { return }
        await republishAgents(withHeardContext)
    }

    func takeRateLimits(_ report: RateLimitReport) async throws {
        guard let persistence = store?.persistence else { throw LiveHelperDaemonError.stageUnavailable }
        let contextChanged = report.context != nil || report.contextCleared
            ? sessionContextBook.apply(
                report.context, vendor: .claude, sessionID: report.sessionID, at: report.timestamp)
            : false
        let row = shared.snapshot()?.agents.first(where: {
            $0.vendor == .claude && $0.conversationId.map { Self.same($0, report.sessionID) } == true
        })
        guard let row else { return }
        var limitsChanged = false
        let accountSlot = if let login = report.login { login.accountSlot } else { row.accountSlot }
        let hearing = sessionLimitsBook.hear(
            report.windows, context: report.context, sessionID: report.sessionID,
            accountSlot: accountSlot, at: report.timestamp)
        let source: RateLimitBook.Source? = switch hearing {
        case .first: .firstWord
        case .fresh: .newNumbers(session: report.sessionID)
        case .freshContext: .newContext(session: report.sessionID)
        case .repeated: nil
        }
        if !report.windows.isEmpty, let source {
            let outcome = rateLimitBook.apply(
                accountSlot: accountSlot, windows: report.windows, receivedAt: report.timestamp,
                source: source)
            if outcome != .confirmed {
                await writeRateLimits(of: accountSlot, to: persistence)
                limitsChanged = true
            }
        }
        guard contextChanged || limitsChanged, let current = shared.snapshot() else { return }
        // Read now, after the write's wait, in which another report may have
        // come and published what this one changed: only what the last
        // snapshot does not say yet is published. The limits, if they
        // changed too, travel in the same snapshot as the rows.
        if current.agents.map(withHeardContext) != current.agents {
            await republishAgents(withHeardContext)
        } else if current.rateLimits != rateLimitBook.entries {
            await publishIncidentSnapshot()
        }
    }

    /// Writes the login's entry until the database holds the entry memory
    /// does. Another report may change it while a write is under way, and
    /// two writes reach the database in no promised order: a writer goes
    /// again while what it last wrote is not what memory holds, so the last
    /// write to land is memory's.
    func writeRateLimits(of accountSlot: String?, to persistence: PersistenceMode) async {
        var written: LoginRateLimits?
        while let entry = rateLimitBook.entries.first(where: { $0.accountSlot == accountSlot }),
              entry != written {
            do {
                try await persistence.saveRateLimits(entry)
                written = entry
            } catch {
                logFailure(component: "persistence", operation: "rate_limits_write", error: error)
                return
            }
        }
    }

    static func offActor(
        _ manager: StableHookManager?,
        _ body: @escaping @Sendable (StableHookManager) throws -> Void
    ) async throws {
        _ = try await offActor(manager) { manager -> Bool in
            try body(manager)
            return true
        }
    }

    static func offActor<Value: Sendable>(
        _ manager: StableHookManager?,
        _ body: @escaping @Sendable (StableHookManager) throws -> Value
    ) async throws -> Value? {
        guard let manager else { return nil }
        return try await Task.detached { try body(manager) }.value
    }

    func limited(_ page: HistoryPage, to limit: Int) -> HistoryPage {
        // Host samples used to take the whole budget, so a day-wide query returned
        // no agent samples and no incidents at all. The cursor was dropped too,
        // which left the caller with no way to reach the rest of the window.
        let shares = Self.share(
            limit: limit,
            demands: [page.hostSamples.count, page.agentSamples.count, page.incidents.count]
        )
        return HistoryPage(
            hostSamples: Array(page.hostSamples.prefix(shares[0])),
            agentSamples: Array(page.agentSamples.prefix(shares[1])),
            incidents: Array(page.incidents.prefix(shares[2])),
            nextCursor: page.nextCursor
        )
    }

    static func share(limit: Int, demands: [Int]) -> [Int] {
        guard limit > 0 else { return demands.map { _ in 0 } }
        var granted = demands.map { _ in 0 }
        var remaining = limit
        var hungry = demands.indices.filter { demands[$0] > 0 }
        while remaining > 0, !hungry.isEmpty {
            let portion = max(remaining / hungry.count, 1)
            for index in hungry where remaining > 0 {
                let take = min(portion, demands[index] - granted[index], remaining)
                granted[index] += take
                remaining -= take
            }
            hungry = hungry.filter { granted[$0] < demands[$0] }
        }
        return granted
    }

    func response<Value: Encodable>(
        type: String,
        value: Value
    ) throws -> HelperRouteResponse {
        HelperRouteResponse(type: type, payload: try ProtocolCodec.encodeDomain(value))
    }

    /// The largest settings file the helper reads back. Anything larger is
    /// not a settings file it wrote, so it is refused at load — and therefore
    /// never written either: see `LiveHelperDaemonError.settingsTooLarge`.
    static let maximumSettingsBytes = 16_384

    func persist(settings: Settings) throws {
        let url = try requireFoundation().paths.baseDirectory
            .appendingPathComponent("settings.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(settings)
        guard data.count <= Self.maximumSettingsBytes else {
            throw LiveHelperDaemonError.settingsTooLarge
        }
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func loadSettings(from url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var status = stat()
        guard lstat(url.path, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG else {
            throw LiveHelperDaemonError.settingsUnreadable
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= Self.maximumSettingsBytes else {
            throw LiveHelperDaemonError.settingsUnreadable
        }
        shared.set(settings: try JSONDecoder().decode(Settings.self, from: Data(contentsOf: url)))
    }
}

/// Where a sampling cycle's time went, step by step, for its line in the
/// journal when it is slow: each mark closes the step since the one before.
struct CycleSteps {
    private var last: ContinuousClock.Instant
    private(set) var durations: [String: Duration] = [:]

    init(began: ContinuousClock.Instant) {
        last = began
    }

    mutating func mark(_ step: String) {
        let now = ContinuousClock.now
        durations[step] = now - last
        last = now
    }
}

extension LiveHelperDaemon {
    /// The window on Linux starts no command as itself (task 111): the call
    /// is refused before any check of the caller, in words that say so
    /// rather than that the caller is in no session.
    static func refuseRunsWhereTheWindowStartsNone(onLinux: Bool = isLinux) throws {
        if onLinux { throw AppCallFailure.unsupportedOnThisSystem }
    }

    static var isLinux: Bool {
        #if os(Linux)
        true
        #else
        false
        #endif
    }
}
