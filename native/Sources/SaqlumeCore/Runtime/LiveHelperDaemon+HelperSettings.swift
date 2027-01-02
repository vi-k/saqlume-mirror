import Foundation

// The settings the helper lives by (task 559): how they are read when it
// starts, moved out of `settings.json`, changed one at a time, and what
// follows a change whoever made it.

extension LiveHelperDaemon {
    // MARK: - Reading and moving

    /// Assembles `Settings` out of the state and what the settings file says.
    func loadSettings(desk: SettingsDesk, files: HelperStateFile, logger: DiagnosticsLogger) async throws {
        if let state = try files.read() {
            await moveSectionColours(of: state, desk: desk, logger: logger)
            shared.set(settings: assembled(state, await desk.values))
            settingLocks = files.readLocks()
            // A setting this version no longer has is asked for by nobody.
            settingAsks.recall(settingLocks.waiting.filter { HelperSettings.field($0.key) != nil })
            settingAsksRecalledUntil = settingAsks.all.isEmpty
                ? nil : dependencies.clock().addingTimeInterval(Self.recalledAskPatience)
            await settleLocks(desk: desk, files: files)
            return
        }
        guard let former = try files.readFormer() else {
            await moveSectionColours(of: shared.settings(), desk: desk, logger: logger)
            let settings = assembled(shared.settings(), await desk.values)
            shared.set(settings: settings)
            try files.write(settings, locks: settingLocks)
            await settleLocks(desk: desk, files: files)
            return
        }
        shared.set(settings: former)
        settingsStayBehind = true
        await moveSectionColours(of: former, desk: desk, logger: logger)
        await moveSettings(desk: desk, files: files, logger: logger)
    }

    /// Tried again once a cycle while something is in the way: a full disk, a
    /// folder in the file's place.
    func moveSettings() async {
        guard settingsStayBehind, let foundation else { return }
        await moveSettings(
            desk: foundation.settings, files: HelperStateFile(data: foundation.paths.baseDirectory),
            logger: foundation.logger)
        guard !settingsStayBehind else { return }
        followUp(HelperSettings.fields.map(\.key))
    }

    /// Moves what differs from the defaults into the settings file, and the
    /// rest into the state's own. That one is written last: it is what says
    /// the move is done, so one cut short is begun anew. Until then everything
    /// is kept in `settings.json` as before.
    private func moveSettings(desk: SettingsDesk, files: HelperStateFile, logger: DiagnosticsLogger) async {
        do {
            try await desk.adopt(HelperSettings.changed(in: shared.settings(), host: desk.values.catalog.host))
            let values = await desk.values
            // Another call may have done it meanwhile.
            guard settingsStayBehind else { return }
            let settings = assembled(shared.settings(), values)
            try files.write(settings, locks: settingLocks)
            shared.set(settings: settings)
            settingsStayBehind = false
            settingsMoveTrouble = nil
            await settleLocks(desk: desk, files: files)
            try? logger.log(level: .info, event: "runtime.settings.moved", fields: [
                "component": .string("settings"), "status": .string("moved"),
            ])
        } catch {
            let reason = (error as? SettingsStore.Failure)?.words ?? error.localizedDescription
            guard settingsMoveTrouble != reason else { return }
            settingsMoveTrouble = reason
            try? logger.log(level: .error, event: "runtime.settings.not_moved", fields: [
                "component": .string("settings"), "status": .string("waiting"), "reason": .string(reason),
            ])
        }
    }

    // MARK: - Changing

    /// Changes one setting, for the window and for a session alike, and
    /// answers once what follows from it is done. By whom `author` says, as
    /// `SettingsDesk.change` asks it. A setting under the owner's lock is
    /// changed here only for the window: whoever calls for a session asks the
    /// owner first, and `askedBy` is who proposed what they then agreed to.
    @discardableResult
    func changeSetting(
        _ key: String, to value: SettingValue?, from: SettingValue? = nil, chosen: Date? = nil,
        askedBy: SettingChange.Asker? = nil, keepNumbers: Bool = false, swap: String? = nil, merging: Bool = false,
        by author: @Sendable (SettingChange?) -> SettingChange.Author?
    ) async throws -> SettingsDesk.Outcome {
        let desk = try requireFoundation().settings
        let catalog = await desk.values.catalog
        guard let spec = catalog[key] else { throw SettingRefusal.unknown(key) }
        if settingsStayBehind, HelperSettings.field(key) != nil {
            await moveSettings()
            if settingsStayBehind { throw SettingRefusal.file(settingsMoveTrouble ?? "settings.json was not moved") }
        }
        if key == SectionColours.key, sectionColoursStayBehind {
            await moveSectionColours()
            if sectionColoursStayBehind { throw SettingRefusal.file(settingsMoveTrouble ?? "the colours were not moved") }
        }
        let outcome: SettingsDesk.Outcome
        if let field = HelperSettings.ofState.first(where: { $0.key == key }) {
            outcome = try await changeLocked(field, of: spec, to: value, askedBy: askedBy, by: author, host: catalog.host, desk: desk)
        } else {
            do {
                outcome = try await desk.change(
                    key, to: value, from: from, chosen: chosen, keepNumbers: keepNumbers, swap: swap, merging: merging,
                    by: author)
            } catch let refusal as SettingsDesk.Refusal {
                if case .needs(_, .telegramToken) = refusal { throw LiveHelperDaemonError.telegramTokenMissing }
                throw SettingRefusal(refusal)
            }
        }
        // Whoever changed it was let to by the person: there is no more to ask.
        if key == Self.updatesKey, outcome.changed { await updateChecksAnswered() }
        let telegram = telegramSettling
        await followingUp?.value
        if key == "telegram.on", outcome.changed { try await telegram?.value }
        return outcome
    }

    @discardableResult
    func changeSetting(
        _ key: String, to value: SettingValue?, by author: SettingChange.Author, askedBy: SettingChange.Asker? = nil
    ) async throws -> SettingsDesk.Outcome {
        try await changeSetting(key, to: value, askedBy: askedBy) { _ in author }
    }

    /// The helper keeps these with its state: a line of the settings file,
    /// which any session can write, moves none of them. In force as soon as the
    /// state is written, whether or not the file can be: what the owner forbids
    /// holds on a full disk too, once the state took it.
    private func changeLocked(
        _ field: HelperField, of spec: SettingSpec, to value: SettingValue?, askedBy: SettingChange.Asker?,
        by author: @Sendable (SettingChange?) -> SettingChange.Author?, host: SettingHost, desk: SettingsDesk
    ) async throws -> SettingsDesk.Outcome {
        let byDefault = spec.byDefault(host)
        let kind = spec.kind(host)
        guard let wanted = value.map(kind.taking) ?? byDefault else {
            throw SettingRefusal.notAllowed(spec.key, kind.allowed)
        }
        guard let author = author(nil) else { throw SettingRefusal.ownerWord(spec.key) }
        var settings = shared.settings()
        let was = field.get(settings)
        guard was != wanted else { return SettingsDesk.Outcome(was: was, now: wanted, changed: false) }
        field.set(&settings, wanted)
        let before = settingLocks
        settingLocks.owed = (settingLocks.owed ?? []).union([spec.key])
        do { try persist(settings: settings) } catch {
            settingLocks = before
            throw error
        }
        shared.set(settings: settings)
        followUp([spec.key])
        await desk.note(
            spec.key, was: was == byDefault ? nil : was, now: wanted == byDefault ? nil : wanted, by: author,
            askedBy: askedBy)
        await payLines(desk: desk, files: HelperStateFile(data: try requireFoundation().paths.baseDirectory))
        if await refreshSettingAsks(of: desk) { await publishIncidentSnapshot() }
        return SettingsDesk.Outcome(was: was, now: wanted, changed: true)
    }

    /// The settings desk found the settings `keys` changed: by the window, a
    /// session or a hand in the file.
    func settingsMoved(_ keys: [String], _ values: SettingValues) {
        windowSettingsShown = Self.windowSettings(values)
        helperValuesShown = Self.helperValues(values)
        windowValuesShown = values.windowValues
        moveLidRelease(from: tuned[.lidReleaseCharge], to: values[.lidReleaseCharge], at: dependencies.clock())
        shared.set(tuned: values)
        // The helper's own still lie elsewhere, and are taken when they are
        // moved.
        if !settingsStayBehind { shared.set(settings: assembled(shared.settings(), values)) }
        switchResumes()
        let said = Set(SettingCatalog.saidByWindow.map(\.key) + [Setting.lidResumeCharge.key])
        followUp(keys.filter {
            SettingCatalog.isOfWindow($0) || SettingCatalog.isWindowValue($0) || said.contains($0) || $0 == SectionColours.key
                || values.catalog[$0]?.rule != nil
                || (!settingsStayBehind && HelperSettings.field($0) != nil)
        })
    }

    /// The values in force.
    nonisolated var tuned: SettingValues { shared.tuned() }
    nonisolated var inForce: SettingsInForce { { [shared] in shared.tuned() } }

    // MARK: - What follows

    /// Does what the settings `keys` ask for now that they moved. Sleep at
    /// once: the owner pressed a button about it, and a cycle of the old
    /// answer is a Mac doing what it was just told not to. The rest in turn,
    /// and nobody at the settings desk waits for it. What is not here reads
    /// the settings where it needs them.
    private func followUp(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        if keys.contains(where: { $0.hasPrefix("sleep.") || $0 == "agents.watch" }) {
            applySleep(activeAgentCount: shared.settings().monitoringEnabled ? shared.snapshot()?.agents.count ?? 0 : 0)
        }
        if keys.contains("telegram.on") { settleTelegram() }
        settingsToFollow.formUnion(keys)
        let earlier = followingUp
        followingUp = Task {
            await earlier?.value
            await follow()
        }
    }

    private func follow() async {
        let keys = settingsToFollow
        settingsToFollow = []
        guard !keys.isEmpty else { return }
        // The language the standard workflow speaks: the lists the window
        // reads carry it again, and the mark goes out with the snapshot.
        if keys.contains("app.language") { await noticeTrackerWorkflowChange(publishing: false) }
        if keys.contains("processes.rows") { await republishConsumerRows() }
        // Which events the routines will never hear of: with the monitoring
        // off no cycle comes round to say it (task 383).
        if keys.contains(where: { $0 == "agents.watch" || $0.hasPrefix(SettingCatalog.incidentKey("")) }) {
            await noteRoutineSummary()
        }
        await publishIncidentSnapshot()
    }

    // MARK: - The window's routes

    /// `change_setting`: a press in the window. Whoever else sends it is
    /// refused, so the journal never lays on the owner what a session did.
    func changeSetting(_ asked: SettingChangeRequest, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        let value = try await askedValue(asked)
        let outcome = try await changeSetting(asked.key, to: value, keepNumbers: asked.keepNumbers) { _ in .window }
        return HelperRouteResponse(
            type: "setting_changed", payload: ["was": outcome.was.json, "now": outcome.now.json])
    }

    /// The value asked for, one the setting may have; nil for the default.
    func askedValue(_ asked: SettingChangeRequest) async throws -> SettingValue? {
        let catalog = try await requireFoundation().settings.values.catalog
        guard let spec = catalog[asked.key] else { throw SettingRefusal.unknown(asked.key) }
        switch (asked.value, asked.reset) {
        case (nil, true): return nil
        case let (json?, false):
            let kind = spec.kind(catalog.host)
            guard let read = kind.reading(json) else {
                throw SettingRefusal.notAllowed(asked.key, kind.allowed(instead: SettingValue(json)))
            }
            return read
        default: throw SettingRefusal.noValue
        }
    }

    /// `update_settings`: the whole of the settings from a window of an
    /// earlier build, which goes on beside a newer helper until it is
    /// restarted. Each setting that differs is changed on its own; the rest is
    /// the state, but for what its own routes and the helper alone write.
    func updateSettings(_ sent: Settings, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        // Read after the check, which awaits a scan of the processes.
        let previous = shared.settings()
        var state = sent.keepingAgentSections(of: previous)
            .keepingMutedSessions(of: previous)
            .keepingOwnSessions(of: previous)
        state.ruleSensitivities = previous.ruleSensitivities
        for field in HelperSettings.fields { field.set(&state, field.get(previous)) }
        if state != previous {
            try persist(settings: state)
            shared.set(settings: state)
        }
        var failure: (any Error)?
        // What follows a change goes out with a snapshot, the state in it.
        var published = false
        // The builds that send the settings whole know no delay of the buttons:
        // the default they send is not the owner's word. Nor do they know on
        // what a session defers a task (task 665).
        for field in HelperSettings.fields
        where ![HelperSettings.armDelay, HelperSettings.deferTasks].contains(field.key) && field.get(sent) != field.get(previous) {
            do {
                if try await changeSetting(field.key, to: field.get(sent), by: .window).changed { published = true }
            } catch { failure = failure ?? error }
        }
        if !published { await publishIncidentSnapshot() }
        if let failure { throw failure }
        return try response(type: "settings_updated", value: shared.settings())
    }

    /// Every setting's value in force, those the helper keeps with its state
    /// among them.
    func settingValues() async throws -> SettingValues {
        var values = try await requireFoundation().settings.values
        let settings = shared.settings()
        for field in settingsStayBehind ? HelperSettings.fields : HelperSettings.ofState {
            let value = field.get(settings)
            values.changed[field.key] = value == values.catalog[field.key]?.byDefault(values.catalog.host) ? nil : value
        }
        return values
    }

    /// What decides whether a setting does anything here.
    func settingSurroundings() -> SettingSurroundings {
        #if os(Linux)
        let (linux, hasLid) = (true, shared.sleepState().lidPresent ?? true)
        #else
        let (linux, hasLid) = (false, dependencies.clamshellState.isClosed() != nil)
        #endif
        return SettingSurroundings(linux: linux, hasLid: hasLid, chatLinked: shared.telegramChannel().chatLinked)
    }
}
