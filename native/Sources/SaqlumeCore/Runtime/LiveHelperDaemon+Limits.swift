import Foundation

/// The limits asked of the programs themselves (task 385): the window says
/// whose and when, `LimitsProbe` asks, and the books of the sessions' words
/// take the answer.
extension LiveHelperDaemon {
    func limitsProbe() -> any LimitsAsking {
        if let madeLimitsProbe { return madeLimitsProbe }
        let path = trackerState.terminalPath
        let home = FileManager.default.homeDirectoryForCurrentUser
        let probe = dependencies.limitsProbe ?? LimitsProbe(
            root: baseDirectory.appendingPathComponent("limit-polls", isDirectory: true),
            home: home, path: { path.path() }, forgetPath: { path.forget() },
            settings: home.appendingPathComponent(".claude/settings.json"))
        madeLimitsProbe = probe
        return probe
    }

    /// Asks the program of `target` and says how that went; the numbers
    /// travel in the snapshot. Only the window may: a program started and a
    /// request of the server's are not for an agent to order.
    func pollLimits(_ target: LimitsTarget, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw LiveHelperDaemonError.ownerOnlySetting }
        guard let persistence = store?.persistence else { throw LiveHelperDaemonError.stageUnavailable }
        let asked = dependencies.clock()
        let began = ContinuousClock.now
        let answer = await limitsProbe().ask(target)
        let took = ContinuousClock.now - began
        let outcome: String
        switch answer {
        case let .limits(numbers):
            outcome = "answered"
            await take(numbers, of: target, askedAt: asked, persistence: persistence)
        case .none: outcome = "none"
        case .failed: outcome = "failed"
        }
        logPoll(of: target, outcome: outcome, took: took)
        return HelperRouteResponse(type: "limits_polled", payload: ["outcome": .string(outcome)])
    }

    // MARK: - What the owner is told (task 446)

    /// One step of the book of calls, once a cycle, before the rules look:
    /// what it says stands is what `limit_low` reads. Written before anything
    /// is sent, so a helper that falls after it does not call again.
    func stepLimitCalls(at now: Date) -> LimitStandings {
        let settings = shared.settings()
        let standings = limitCallBook.step(
            LimitReading.readings(claude: rateLimitBook, codex: codexRateLimitBook),
            band: RuleSettings(settings, tuned).grade(of: DefaultRules.limitLow).map(DefaultRules.limitBand),
            slack: tuned[.limitStepBack], now: now)
        if !settings.telegramEnabled {
            // Nor later: turned on in an hour, it would bring what is over.
            for call in limitCallBook.calls where !call.telegram { limitCallBook.toldTelegram(call.id) }
        }
        saveLimitCalls()
        return standings
    }

    /// Hands Telegram what it was not told. With the channel on and no session
    /// yet — a store still locked, a token being changed — the next cycle
    /// asks again, for as long as there is something to say.
    func tellTelegramOfLimits() async {
        for call in limitCallBook.calls where !call.telegram {
            guard telegramSession != nil else { return }
            do {
                for channel in notificationChannels { try await channel.announce(call) }
            } catch {
                logFailure(component: "limits", operation: "telegram", error: error)
                return
            }
            limitCallBook.toldTelegram(call.id)
            saveLimitCalls()
        }
    }

    /// The window showed the banners of `ids`.
    func limitCallsAnnounced(_ ids: [String], context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw LiveHelperDaemonError.ownerOnlySetting }
        limitCallBook.announced(Set(ids))
        saveLimitCalls()
        await publishIncidentSnapshot()
        return HelperRouteResponse(type: "limit_calls_announced", payload: [:])
    }

    private func saveLimitCalls() {
        guard limitCallBook.unsaved, let base = foundation?.paths.baseDirectory else { return }
        do {
            try limitCallBook.save(to: Self.limitCallsURL(in: base))
        } catch {
            logFailure(component: "limits", operation: "calls_save", error: error)
        }
    }

    private func take(
        _ numbers: LimitsNumbers, of target: LimitsTarget, askedAt asked: Date, persistence: PersistenceMode
    ) async {
        let polled = numbers.polled(at: asked)
        switch target {
        case let .claude(storage):
            let accountSlot = ClaudeLogin(storage: storage).accountSlot
            guard rateLimitBook.apply(poll: numbers.windows, polled: polled, accountSlot: accountSlot) != .confirmed
            else { return }
            await writeRateLimits(of: accountSlot, to: persistence)
        case .codex:
            guard codexRateLimitBook.apply(poll: numbers.windows, polled: polled) != .confirmed else { return }
            // Written by the cycle as well, which does not go with monitoring off.
            saveSessionContext()
        }
        await publishIncidentSnapshot()
    }

    /// Which program, how it ended and how long it took. The login is not said:
    /// its word is a part of a folder's name, which the log does not take.
    private func logPoll(of target: LimitsTarget, outcome: String, took: Duration) {
        let vendor = switch target {
        case .claude: "claude"
        case .codex: "codex"
        }
        try? foundation?.logger.log(level: .info, event: "limits.poll", fields: [
            "component": .string("limits"),
            "vendor": .string(vendor),
            "status": .string(outcome),
            "duration_ms": .number(Self.milliseconds(took)),
        ])
    }
}
