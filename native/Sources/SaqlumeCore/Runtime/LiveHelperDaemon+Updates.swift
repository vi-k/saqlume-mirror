import Foundation

/// A question to GitHub under way: the schedule's and the button's are one.
struct RunningUpdateCheck {
    let task: Task<ReleaseStatus, any Error>
    /// Somebody pressed the button: the answer is wanted with the checks off.
    var pressed: Bool
}

/// Looking for a new release (task 520).
extension LiveHelperDaemon {
    static let updatesKey = "updates.check"

    func readUpdateMemory(in directory: URL, logger: DiagnosticsLogger) {
        do {
            updateMemory = try UpdateMemory.read(from: UpdateMemory.url(in: directory)) ?? UpdateMemory()
        } catch {
            updateMemory = UpdateMemory()
            logUpdates("runtime.updates.memoryUnreadable", error, to: logger)
        }
    }

    /// What the window shows of updates. A build with no address to ask has
    /// nothing to ask the person either.
    var updatesShown: UpdatesShown {
        let current = releaseVersion
        return UpdatesShown(
            ask: !updateMemory.answered && !shared.settings().updateChecksEnabled && releaseFeed != nil,
            currentVersion: current,
            checkedAt: updateMemory.checkedAt,
            newer: updateMemory.newer(than: current).map {
                .init(version: $0.version, url: $0.url, dismissed: $0.version == updateMemory.dismissed)
            })
    }

    private var releaseFeed: URL? { dependencies.releases.feedURL(bundle) }
    private var releaseVersion: String { dependencies.releases.version(bundle) ?? "0.0.0" }

    // MARK: - The schedule

    /// Looks at the clock once a minute rather than sleeping for a day: a day
    /// slept through or a clock moved puts itself right.
    func updateLoop() async {
        while !Task.isCancelled {
            do { try await dependencies.releases.sleep(60) } catch { return }
            guard !Task.isCancelled else { return }
            await checkForUpdatesWhenDue()
        }
    }

    func checkForUpdatesWhenDue() async {
        guard shared.settings().updateChecksEnabled else { return }
        // Turned on in the settings file: turned off again, it is not asked.
        await updateChecksAnswered()
        guard updateCheck == nil, releaseFeed != nil,
              UpdateSchedule.isDue(
                now: dependencies.clock(), triedAt: updateMemory.triedAt, checkedAt: updateMemory.checkedAt)
        else { return }
        do {
            _ = try await checkForUpdates(pressed: false)
        } catch {
            guard !Task.isCancelled, let logger = foundation?.logger else { return }
            logUpdates("runtime.updates.checkFailed", error, to: logger)
        }
    }

    /// Asks GitHub, or waits for the answer to a question already asked.
    private func checkForUpdates(pressed: Bool) async throws -> ReleaseStatus {
        if let running = updateCheck {
            if pressed { updateCheck?.pressed = true }
            return try await running.task.value
        }
        guard let feed = releaseFeed else { return ReleaseStatus(state: .unavailable) }
        let now = dependencies.clock()
        var trying = updateMemory
        trying.triedAt = now
        if let checkedAt = trying.checkedAt, checkedAt > now { trying.checkedAt = nil }
        // Written before the question: a helper that dies on the answer does
        // not ask at every start. Unwritten, only a press goes on.
        if !remember(trying), !pressed { return ReleaseStatus(state: .unavailable) }
        let task = Task { try await askForRelease(at: feed) }
        updateCheck = RunningUpdateCheck(task: task, pressed: pressed)
        return try await task.value
    }

    private func askForRelease(at feed: URL) async throws -> ReleaseStatus {
        defer { updateCheck = nil }
        let status = try await dependencies.releases.checker.check(feedURL: feed, currentVersion: releaseVersion)
        // Turned off while GitHub was thinking, and nobody pressed the button.
        guard updateCheck?.pressed == true || shared.settings().updateChecksEnabled else { return status }
        updateMemory.checkedAt = dependencies.clock()
        if let version = status.latestVersion, let url = status.releaseURL {
            updateMemory.latest = .init(version: version, url: url)
        }
        remember(updateMemory)
        await publishIncidentSnapshot()
        return status
    }

    func stopUpdates() async {
        updateTask?.cancel()
        updateCheck?.task.cancel()
        await updateTask?.value
        updateTask = nil
    }

    // MARK: - The window's requests

    /// `check_for_updates`: the button. The press is the permission, whatever
    /// the setting says, so it is the window's alone.
    func checkForUpdates(context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        return try response(type: "release_status", value: try await checkForUpdates(pressed: true))
    }

    /// `answer_update_checks`: the person's answer to the question.
    func answerUpdateChecks(_ on: Bool, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        let outcome = try await changeSetting(Self.updatesKey, to: .flag(on), by: .window)
        if !outcome.changed {
            // «No» over an off setting changes nothing, and the desk writes
            // nothing down. Unwritten, words said before it could still turn
            // the checks on (`SettingPermission.words`).
            let stood: SettingValue? = on ? .flag(true) : nil
            await (try requireFoundation()).settings.note(Self.updatesKey, was: stood, now: stood, by: .window)
        }
        await updateChecksAnswered()
        return HelperRouteResponse(type: "update_checks_answered", payload: [:])
    }

    /// Nothing is asked from here on.
    func updateChecksAnswered() async {
        guard !updateMemory.answered else { return }
        updateMemory.answered = true
        remember(updateMemory)
        await publishIncidentSnapshot()
    }

    /// `dismiss_release`: puts away the line about `version`. A late press
    /// about an earlier one leaves the line about the newer one.
    func dismissRelease(_ version: String, context: RequestContext) async throws -> HelperRouteResponse {
        try await requireWindow(context)
        if updateMemory.latest?.version == version, updateMemory.dismissed != version {
            updateMemory.dismissed = version
            remember(updateMemory)
            await publishIncidentSnapshot()
        }
        return HelperRouteResponse(type: "release_dismissed", payload: [:])
    }

    // MARK: - The memory

    /// Keeps `memory` and writes it down; whether it was written. Said in the
    /// journal once, not at every minute of a full disk.
    @discardableResult
    private func remember(_ memory: UpdateMemory) -> Bool {
        guard let foundation else { return false }
        do {
            try memory.write(to: UpdateMemory.url(in: foundation.paths.baseDirectory))
        } catch {
            if !updateMemoryUnsaved { logUpdates("runtime.updates.memoryUnsaved", error, to: foundation.logger) }
            updateMemoryUnsaved = true
            return false
        }
        updateMemory = memory
        updateMemoryUnsaved = false
        return true
    }

    private func logUpdates(_ event: String, _ error: any Error, to logger: DiagnosticsLogger) {
        try? logger.log(level: .warning, event: event, fields: [
            "component": .string("updates"),
            "reason": .string(Self.diagnosticReason(for: error)),
        ])
    }
}
