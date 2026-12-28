import Foundation

// A change of a setting under the owner's lock (task 560): a session asks, a
// line of the settings file proposes, and the owner's press on the plaque
// answers either. Nothing changes before it.

/// The owner's answer on its way to the session that asked: about a setting,
/// or about a queue (task 544).
struct OwnerAnswer: Equatable, Sendable {
    enum Stage: Equatable, Sendable {
        case none
        case boxed(SessionNote)
        /// The window was asked to type it and has not answered.
        case sending
    }

    let id: UUID
    /// The session's row, and the holder it asked as.
    let row: String
    let holder: String
    let text: String
    var stage = Stage.none
    /// When the window last refused to type it.
    var refusedAt: Date?
}

extension LiveHelperDaemon {
    // MARK: - Asking

    /// `set_setting` of a setting under the lock: puts the change before the
    /// owner and lets the session go on.
    func askForSetting(
        _ asked: SettingChangeRequest, _ spec: SettingSpec, by caller: JSONValue, context: RequestContext
    ) async throws -> HelperRouteResponse {
        let desk = try requireFoundation().settings
        let host = await desk.values.catalog.host
        let byDefault = spec.byDefault(host)
        let wanted = try await askedValue(asked) ?? byDefault
        guard let field = HelperSettings.field(spec.key) else { throw SettingRefusal.unknown(spec.key) }
        var values = try await settingValues()
        let was = field.get(shared.settings())
        values.changed[spec.key] = wanted
        let idle = spec.idle?(values, settingSurroundings())

        var payload: [String: JSONValue] = [
            "key": .string(spec.key), "was": was.json, "default": byDefault.json,
            "applies": .string(spec.applies.words),
        ]
        payload["no_effect"] = idle.map(JSONValue.string)
        if let effect = spec.effect {
            payload["effect_was"] = .string(effect(was, values))
            payload["effect_now"] = .string(effect(wanted, values))
        }
        if asked.preview || was == wanted {
            payload["now"] = wanted.json
            payload["changed"] = .bool(false)
            payload["in_effect"] = .bool(!asked.preview && idle == nil)
            if asked.preview { payload["preview"] = .bool(true) }
            payload["note"] = .string(
                was == wanted
                    ? "It is so already: there is nothing to change."
                    : "Nothing changed: this is what it would do. The owner decides it with a press in saqlume, "
                        + "which set_setting without preview asks them for.")
            return HelperRouteResponse(type: "setting_set", payload: payload)
        }

        let agent = try await trackerAgent(context)
        if let refused = refusal(of: spec.key, wanted, to: agent.holder, process: agent.process) {
            throw SettingRefusal.refused(spec.key, refused.at)
        }
        guard let why = Self.reason(asked.why) else { throw SettingRefusal.noReason(spec.key) }
        guard case let .object(session) = caller, case let .string(row)? = session["id"] else {
            throw AppCallFailure.notAnAgentSession
        }
        func text(_ key: String) -> String? {
            if case let .string(text)? = session[key] { text } else { nil }
        }
        // Another Codex thread may follow in the same process.
        let isCodex = agent.holder.hasPrefix("\(AgentVendor.codex.rawValue) ")
        let ask = settingAsks.ask(
            spec.key, to: wanted,
            by: SettingAsk.Session(
                row: row, name: text("name"), cwd: text("cwd"), holder: agent.holder,
                process: isCodex ? nil : agent.process),
            why: why, at: dependencies.clock())
        keepAsks()
        await publishIncidentSnapshot()
        payload["state"] = .string("awaiting_owner")
        payload["asked"] = ask.value.json
        payload["note"] = .string(
            "Nothing changed yet: the owner is asked in saqlume's window, and their press decides. Tell them what you "
                + "asked for and go on: the answer comes to you by itself. Do not ask again while it waits; another "
                + "ask of yours takes its place.")
        return HelperRouteResponse(type: "setting_asked", payload: payload)
    }

    /// The reason as the plaque shows it, in one line; nil for none.
    private static func reason(_ given: String?) -> String? {
        let line = (given ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        guard line.count > SettingAsks.longestReason else { return line }
        return line.prefix(SettingAsks.longestReason - 1) + "…"
    }

    // MARK: - What waits

    /// Brings the asks in line with the file and with what is in force, and
    /// tells whoever asked for what came true by itself. Whether anything
    /// changed for the window.
    func refreshSettingAsks(of desk: SettingsDesk) async -> Bool {
        let before = settingAsks
        let offered = await desk.offered
        let keys = await desk.values.catalog.specs.map(\.key)
        settingAsks.offer(offered, keys: keys, at: dependencies.clock())
        let settings = shared.settings()
        for ask in settingAsks.settle({ HelperSettings.field($0)?.get(settings) }) {
            tell(ask, "\(ask.key) is already \(ask.value.literal): nothing is left to ask.")
        }
        keepAsks()
        sayAnswers()
        return settingAsks != before
    }

    /// How long after a start a session that asked before it may stay unseen:
    /// it is recognised, and known for the owner's own, on the first cycle or
    /// a few after it.
    static let recalledAskPatience: TimeInterval = 600

    /// Keeps what the sessions ask for with the state, when it changed. A
    /// writing that failed is tried again once a cycle: the session was told
    /// that its ask waits.
    private func keepAsks() {
        let kept = settingAsks.kept
        guard settingLocks.waiting != kept || settingLocksUnkept, let foundation else { return }
        settingLocks.waiting = kept
        keepLocks(in: HelperStateFile(data: foundation.paths.baseDirectory))
    }

    var settingAsksShown: [SettingAskShown]? {
        let settings = shared.settings()
        let shown = settingAsks.all.prefix(SettingAskShown.shown).compactMap { ask in
            HelperSettings.field(ask.key).map { SettingAskShown(ask, now: $0.get(settings)) }
        }
        return shown.isEmpty ? nil : shown
    }

    var settingAsksUnshown: Int? {
        let more = settingAsks.all.count - SettingAskShown.shown
        return more > 0 ? more : nil
    }

    // MARK: - The answer

    /// `answer_setting_ask`: the owner pressed a button of the plaque.
    func answerSettingAsk(_ id: String, change: Bool, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        let foundation = try requireFoundation()
        let desk = foundation.settings
        if settingAsks[id]?.asker == .file {
            // They agree to what the plaque says, not to what was written
            // since.
            await desk.look(now: true)
            _ = await refreshSettingAsks(of: desk)
        }
        guard let ask = settingAsks.take(id) else {
            await publishIncidentSnapshot()
            throw SettingRefusal.askGone
        }
        do {
            if change {
                let outcome = try await changeSetting(ask.key, to: ask.value, by: .window, askedBy: ask.asked)
                tell(ask, outcome.changed
                    ? "the owner agreed: \(ask.key) is now \(outcome.now.literal) (it was \(outcome.was.literal))."
                    : "\(ask.key) is already \(outcome.now.literal): nothing is left to ask.")
            } else {
                try await keepSetting(ask, desk: desk, files: HelperStateFile(data: foundation.paths.baseDirectory))
            }
        } catch {
            settingAsks.answered(ask, failed: true)
            _ = await refreshSettingAsks(of: desk)
            await publishIncidentSnapshot()
            throw error
        }
        settingAsks.answered(ask, failed: false)
        _ = await refreshSettingAsks(of: desk)
        await publishIncidentSnapshot()
        // Now, not at the next cycle: monitoring turned off by this very press
        // leaves no session to tell then.
        sayAnswers()
        return HelperRouteResponse(type: "setting_ask_answered", payload: ["changed": .bool(change)])
    }

    /// The owner chose not to change what `ask` asks.
    private func keepSetting(_ ask: SettingAsk, desk: SettingsDesk, files: HelperStateFile) async throws {
        guard let field = HelperSettings.field(ask.key), let spec = await desk.values.catalog[ask.key] else {
            throw SettingRefusal.unknown(ask.key)
        }
        let stays = field.get(shared.settings())
        if let session = ask.session {
            settingLocks.refuse(RefusedSetting(
                holder: session.holder, process: session.process?.written, key: ask.key, value: ask.value.json,
                at: dependencies.clock()))
        } else {
            settingLocks.owed = (settingLocks.owed ?? []).union([ask.key])
        }
        keepLocks(in: files)
        let kept = stays == spec.byDefault(await desk.values.catalog.host) ? nil : stays
        await desk.note(ask.key, was: kept, now: kept, by: .window, askedBy: ask.asked, refused: ask.value)
        if ask.session == nil {
            await payLines(desk: desk, files: files)
        } else {
            tell(ask, "the owner chose not to change \(ask.key): it stays \(stays.literal). Do not ask for the same "
                + "again until they write to you.")
        }
    }

    // MARK: - Refusals

    func refusal(
        of key: String, _ value: SettingValue? = nil, to holder: String, process: ProcessIdentity?
    ) -> RefusedSetting? {
        settingLocks.refused.last {
            $0.key == key && (value == nil || $0.value == value?.json) && $0.isOf(holder, process: process?.written)
        }
    }

    /// The owner wrote to the session: what they refused it may be asked again.
    func forgetRefusals(of holder: String, process: ProcessIdentity?, before moment: Date) {
        dropRefusals { $0.isOf(holder, process: process?.written) && $0.at <= moment }
    }

    private func dropRefusals(_ isGone: (RefusedSetting) -> Bool) {
        let left = settingLocks.refused.filter { !isGone($0) }
        guard left != settingLocks.refused, let foundation else { return }
        settingLocks.refused = left
        keepLocks(in: HelperStateFile(data: foundation.paths.baseDirectory))
    }

    // MARK: - The sessions

    /// Once a cycle, after the sessions were looked at: what those that are
    /// gone asked for goes with them, and the rest are told what is still to
    /// be told.
    func settleSettingSessions() async {
        let watching = shared.settings().monitoringEnabled
        guard !watching || sessionRegistry.hasCycled else { return }
        let (tracked, shape) = sessionRegistry.sessionsAndShape()
        let sessions = watching ? tracked : []
        let before = settingAsks
        let recalling = watching && settingAsksRecalledUntil.map { dependencies.clock() < $0 } ?? false
        settingAsks.follow { ask in
            guard let asked = ask.session else { return nil }
            let session = Self.asker(asked.holder, row: asked.row, among: sessions, shape: shape)
            if let session, isOwn(session) { return session.id }
            let ended = asked.process.map { !sessionRegistry.running($0) } ?? false
            return recalling && before.isRecalled(ask) && !ended ? asked.row : nil
        }
        keepAsks()
        if !recalling {
            ownerAnswers.removeAll { Self.asker($0.holder, row: $0.row, among: sessions, shape: shape) == nil }
        }
        if watching, !settingLocks.refused.isEmpty {
            let registry = sessionRegistry
            let live = Set(Self.liveHolders(
                sessions: sessions, shape: shape, rows: shared.snapshot()?.agents ?? []))
            dropRefusals { refused in
                if let process = refused.process.flatMap(ProcessIdentity.init(written:)) {
                    return !registry.running(process)
                }
                return !live.contains(refused.holder)
            }
        }
        sayAnswers()
        if settingAsks != before { await publishIncidentSnapshot() }
    }

    /// The session that asked as `holder` from `row`, where it is now: after
    /// `/clear` on its row under another id, and started anew, on another row
    /// under its id.
    static func asker(
        _ holder: String, row: String, among sessions: [TrackedAgentSession], shape: ProcessTreeShape
    ) -> TrackedAgentSession? {
        guard case let .session(vendor, id)? = trackerHolder(holder) else { return sessions.first { $0.id == row } }
        let named = tracked(vendor, id, sessions: sessions, shape: shape)
        return vendor == .codex ? named : sessions.first { $0.id == row } ?? named
    }

    private func tell(_ ask: SettingAsk, _ words: String) {
        guard let session = ask.session else { return }
        ownerAnswers.append(OwnerAnswer(
            id: UUID(), row: session.row, holder: session.holder, text: Self.windowsMark + words))
    }

    /// Brings the owner's answers to the sessions: a note while the turn goes,
    /// the window's words once it is over, a note not read by then among them.
    func sayAnswers() {
        guard !ownerAnswers.isEmpty else { return }
        let (sessions, shape) = sessionRegistry.sessionsAndShape()
        let box = settingNoticeBox
        let now = dependencies.clock()
        for var word in ownerAnswers {
            guard let session = Self.asker(word.holder, row: word.row, among: sessions, shape: shape) else { continue }
            // A codex thread stays who asked; another agent's session goes on
            // under a new id after `/clear`, and its notes with it.
            let holder = session.vendor == .codex
                ? word.holder
                : session.agentSessionID.map { "\(session.vendor.rawValue) \($0)" } ?? word.holder
            var note: SessionNote?
            if case let .boxed(boxed) = word.stage {
                let moved = SessionNote(text: boxed.text, holder: holder, process: boxed.process)
                word.stage = .boxed(moved)
                guard isWaiting(moved, in: box) else {
                    ownerAnswers.removeAll { $0.id == word.id }
                    continue
                }
                note = moved
            }
            // One that waits for a permission reads a note with its next call,
            // and after monitoring is turned off there is no later to wait for.
            // The window types into no session that is not the owner's.
            let ear = session.state == .waitingPermission || (session.state != .ended && !isOwn(session))
                ? .note : session.state.ear
            switch (word.stage, ear) {
            case (.sending, _), (_, .shut), (.boxed, .note): break
            case (.none, .note):
                guard let owner = Self.trackerHolder(holder) else { break }
                let process = session.vendor == .codex ? nil : session.ownProcess
                if Self.tell(owner, word.text, in: box, process: process) {
                    word.stage = .boxed(SessionNote(text: word.text, holder: holder, process: process))
                }
            case (_, .console):
                if let note, !takeBack(note, from: box) {
                    ownerAnswers.removeAll { $0.id == word.id }
                    continue
                }
                word.stage = .none
                if let refused = word.refusedAt, now.timeIntervalSince(refused) < Self.sessionAskAgain { break }
                word.stage = .sending
                let (id, text, process) = (word.id, word.text, session.ownProcess)
                answerSaying[id] = Task { [weak self] in
                    guard let self else { return }
                    let answer = await self.askWindowToTell(holder, process: process, text)
                    await self.answerSaid(id, answer)
                }
            }
            if let place = ownerAnswers.firstIndex(where: { $0.id == word.id }) { ownerAnswers[place] = word }
        }
    }

    private func answerSaid(_ id: UUID, _ answer: SessionSaying) {
        answerSaying[id] = nil
        guard let place = ownerAnswers.firstIndex(where: { $0.id == id }) else { return }
        guard answer == .refused else {
            ownerAnswers.remove(at: place)
            return
        }
        ownerAnswers[place].stage = .none
        ownerAnswers[place].refusedAt = dependencies.clock()
    }

    /// The box of the owner's answers about settings, taken by the session's
    /// own calls only; nil before the helper has its folders.
    var settingNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.settingFolder) }
    }
}
