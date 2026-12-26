import Foundation

// Everything the daemon does with Telegram: owning a session, moving ownership to
// a new token, giving it up, and answering the stop button it draws.
//
// The daemon is one actor by design — its stages share pending buffers and a
// single settings snapshot, and splitting them into separate actors would put two
// hops on the sampling path. What was wrong was not that the state is shared but
// that twenty areas were written out in one file, so any change here meant reading
// all of it. These are the same actor; only the reading is separated.

extension LiveHelperDaemon {
    /// Where a rule transition is announced. Telegram is the only one, by decision
    /// rather than by oversight, and this is the whole of what the fan-out needs to
    /// know about it.
    ///
    /// The remaining barrier to a second channel is not here: the outbox has no
    /// channel dimension, and acknowledging a row removes it for everyone. A
    /// transition delivered to one channel and refused by another would be lost or
    /// repeated. Adding a second channel means migrating that table first.
    var notificationChannels: [any NotificationChannel] {
        guard shared.settings().telegramEnabled else { return [] }
        // Resolved here, where the settings are, and carried: the channel is
        // built once per fan-out, so this is the moment the owner's current
        // choice becomes the language of everything this fan-out sends.
        return [TelegramNotificationChannel(
            session: telegramSession,
            language: resolvedLanguage()
        )]
    }

    /// The store was locked when the channel was to start: the helper's
    /// service starts at login, before KWallet opens (task 109). Asked again
    /// once a cycle while the channel is on and the store still says
    /// locked; `startTelegram` refuses a second poller as it always has.
    func retryTelegramWhileStoreLocked() async {
        guard shared.telegramChannel().storeLocked, shared.settings().telegramEnabled,
              telegramSession == nil, !isStartingTelegram
        else { return }
        do {
            try await startTelegram()
        } catch {
            // Still locked, or a failure the next cycle meets again.
        }
    }

    func startTelegram() async throws {
        // Before the guard, deliberately. What the keychain holds is worth showing
        // whether or not the owner has the channel switched on — a token saved and
        // then forgotten about is exactly the state the panel used to hide.
        await credentials.publishChannelState()
        await weighTelegramToken()
        guard shared.settings().telegramEnabled else { return }
        // The actor suspends inside `session.start()`, so without an explicit
        // in-progress flag a second caller passes the nil check and starts a
        // parallel poller on the same token.
        guard telegramSession == nil, !isStartingTelegram else { return }
        guard let token = try credentials.token() else { throw LiveHelperDaemonError.telegramTokenMissing }
        let persistence = try requireStore().persistence
        isStartingTelegram = true
        defer { isStartingTelegram = false }
        let session = try makeTelegramSession(token: token, persistence: persistence)
        try await startTelegramSession(session)
    }

    /// Puts `session` in place before it starts, not after. The start waits,
    /// and a stop arriving in that wait has to find what it stops: a session
    /// put in place after its start would poll on unseen by any stop, and one
    /// stopped while it started would be put back (task 438).
    func startTelegramSession(_ session: any LiveTelegramRuntimeSession) async throws {
        telegramSessionStamp &+= 1
        let stamp = telegramSessionStamp
        telegramSession = session
        do {
            try await session.start()
        } catch {
            if telegramSessionStamp == stamp { telegramSession = nil }
            throw error
        }
    }

    func makeTelegramSession(
        token: String,
        persistence: PersistenceMode
    ) throws -> any LiveTelegramRuntimeSession {
        if let factory = dependencies.makeTelegramSession {
            return try factory(token)
        }
        ensureStopCoordinator()
        let api = try TelegramAPI(token: token)
        let queue = TelegramDeliveryQueue(persistence: persistence)
        // The language is a closure rather than a value: the session outlives any
        // one setting, and a bot that answered in the language the channel was
        // opened in would ignore the owner until he restarted the helper. The
        // shared state is safe to read from anywhere; the preference list is
        // fixed for the life of the process.
        let preferred = dependencies.preferredLanguages.preferredLanguages
        let language: @Sendable () -> AppLanguage.Resolved = { [shared] in
            shared.settings().language.resolved(preferring: preferred)
        }
        let commandRouter = TelegramCommandRouter(
            provider: LiveTelegramDataProvider(shared: shared, language: language),
            bindingStore: credentials,
            securityEvents: persistence,
            language: language
        )
        let processor = LiveTelegramProcessor(
            router: commandRouter,
            binding: binding,
            prepareStop: { [weak self] sessionID, identity in
                await self?.prepareTelegramStop(sessionID: sessionID, identity: identity)
                    ?? .message(TelegramPhrasebook.say(.stopUnpreparable, in: language()))
            },
            handleCallback: { [weak self] data, identity in
                await self?.handleTelegramStopCallback(data: data, identity: identity)
            },
            language: language
        )
        let poller = TelegramPoller(api: api, queue: queue, processor: processor)
        return DefaultLiveTelegramRuntimeSession(
            poller: poller,
            queue: queue,
            sender: TelegramAPIDeliverySender(api: api),
            binding: { [credentials] in try await credentials.binding() }
        )
    }

    func stopTelegramInput() async {
        await telegramSession?.stopAccepting()
        await invalidateTelegramCallbacks()
    }

    func flushTelegramAccepted() async throws {
        try await telegramSession?.flushAccepted()
    }

    func shutdownTelegramOwnership() async {
        await telegramSession?.shutdown()
        telegramSession = nil
    }

    func stopTelegramOwnership() async throws {
        guard telegramSession != nil else {
            await invalidateTelegramCallbacks()
            return
        }
        await stopTelegramInput()
        do {
            try await flushTelegramAccepted()
        } catch {
            await shutdownTelegramOwnership()
            throw error
        }
        await shutdownTelegramOwnership()
    }

    func invalidateTelegramCallbacks() async {
        let challengeIDs = await telegramCallbacks.invalidateAll()
        for challengeID in challengeIDs {
            await stopCoordinator?.invalidate(challengeID: challengeID)
        }
        await binding.cancelPending()
    }

    func prepareTelegramStop(
        sessionID: String,
        identity: TelegramIdentity
    ) async -> BotAction {
        guard let stopCoordinator else { return .message(say(.stopUnpreparable)) }
        let challenge = await stopCoordinator.prepare(
            sessionID: sessionID,
            channel: .telegram(identity)
        )
        guard challenge.state == .ready,
              let challengeID = challenge.id,
              let expiresAt = challenge.expiresAt,
              let summary = challenge.summary else {
            return .message(say(.stopRejected))
        }
        do {
            let confirm = try await telegramCallbacks.issue(
                sessionID: challengeID,
                identity: identity,
                expiresAt: expiresAt
            )
            let cancel = try await telegramCallbacks.issueCancellation(
                sessionID: challengeID,
                identity: identity,
                expiresAt: expiresAt
            )
            return .confirmation(
                message: say(.stopQuestion(
                    processes: summary.processCount,
                    memory: Self.byteCount(summary.residentBytes)
                )),
                confirmCallbackData: confirm,
                cancelCallbackData: cancel,
                confirmLabel: say(.confirmButton),
                cancelLabel: say(.cancelButton)
            )
        } catch {
            await stopCoordinator.invalidate(challengeID: challengeID)
            return .message(say(.stopUnconfirmable))
        }
    }

    func handleTelegramStopCallback(
        data: String,
        identity: TelegramIdentity
    ) async -> String? {
        guard let stopCoordinator else { return nil }
        if let challengeID = await telegramCallbacks.consumeCancellation(
            data: data,
            identity: identity
        ) {
            await stopCoordinator.invalidate(challengeID: challengeID)
            return say(.stopCancelled)
        }
        guard let result = await stopCoordinator.confirmTelegramCallback(
            data: data,
            identity: identity,
            registry: telegramCallbacks
        ) else { return nil }
        return switch result.state {
        case .completed:
            say(.stopCompleted(exited: result.exited.count))
        case .partial:
            say(.stopPartial(
                exited: result.exited.count,
                remaining: result.remaining.count
            ))
        case .rejected:
            say(.stopRefused)
        case .cancelled:
            say(.stopCancelled)
        }
    }

    func replaceTelegramToken(with token: String) async throws {
        let persistence = try requireStore().persistence
        let candidate = try makeTelegramSession(token: token, persistence: persistence)
        let oldToken = try credentials.token()
        do {
            try await stopTelegramOwnership()
            try credentials.setToken(token)
            if Self.botIdentity(of: oldToken) != Self.botIdentity(of: token) {
                // Update identifiers are private to a bot and start over for a new
                // one. Keeping the old cursor would acknowledge and discard every
                // update below it, leaving the new bot silent.
                try await persistence.commitTelegramNextOffset(0, deliveredUpdateIDs: [])
            }
            try await startTelegramSession(candidate)
        } catch {
            let transitionError = error
            await candidate.shutdown()
            telegramSession = nil
            guard await restoreTelegramOwnership(token: oldToken, persistence: persistence) else {
                await turnTelegramOff()
                throw LiveHelperDaemonError.telegramTransitionFailed
            }
            throw transitionError
        }
    }

    static func botIdentity(of token: String?) -> String? {
        guard let token, let separator = token.firstIndex(of: ":") else { return nil }
        return String(token[token.startIndex..<separator])
    }

    /// Whether a bot token is there for `telegram.on` to take effect. A store
    /// that is locked may hold one: the channel starts once it opens.
    func weighTelegramToken() async {
        let channel = shared.telegramChannel()
        await foundation?.settings.hold("telegram.on", channel.hasToken || channel.storeLocked ? nil : .telegramToken)
    }

    /// Brings the channel to what `telegram.on` says, after whatever is still
    /// under way: a change made in the middle of another is not lost. The task
    /// ends with what kept the channel from starting.
    func settleTelegram() {
        let earlier = telegramSettling
        telegramSettling = Task {
            _ = await earlier?.result
            try await bringTelegram()
        }
    }

    private func bringTelegram() async throws {
        guard shared.settings().telegramEnabled else {
            // The choice stands whatever the bot says of being let go: what it
            // had accepted waits in the store for the next start.
            do {
                try await stopTelegramOwnership()
            } catch {
                logFailure(component: "telegram", operation: "stop", error: error)
            }
            return
        }
        do {
            try await startTelegram()
        } catch KeychainStoreError.locked {
            // The channel stays on: the cycle starts it once the wallet opens
            // (task 109).
            await publishIncidentSnapshot()
            throw KeychainStoreError.locked
        } catch {
            // Turned off meanwhile: nothing failed to be as it is chosen.
            guard shared.settings().telegramEnabled else { return }
            await turnTelegramOff()
            throw error
        }
    }

    /// Saqlume turns the channel off itself: on, it would promise delivery
    /// through a session there is not.
    func turnTelegramOff() async {
        do {
            _ = try await foundation?.settings.change("telegram.on", to: nil, by: .helper)
        } catch {
            logFailure(component: "telegram", operation: "turn_off", error: error)
        }
        await followingUp?.value
    }

    /// Telegram taken out of an installation being removed (task 110,
    /// design §4): the bot stopped, the channel written off without reading
    /// the token, so that an installation on the same data does not start
    /// the old bot again, then the token and the binding removed. What may
    /// be left in the secret store is said, not thrown: `locked` whenever
    /// the store is locked, as nothing then tells that no token is in it;
    /// `unavailable` when there is no store at all and the channel was on.
    /// Nil when nothing is left.
    func removeTelegramForUninstall() async throws -> String? {
        // With no store the setting is held off, and the owner's choice is what
        // the file says.
        let asked = await foundation?.settings.asked("telegram.on")
        let wasEnabled = shared.settings().telegramEnabled || asked == .flag(true)
        try? await stopTelegramOwnership()
        try await changeSetting("telegram.on", to: nil, by: .helper)
        _ = await telegramSettling?.result
        var left: String?
        do {
            try credentials.checkWritable()
        } catch KeychainStoreError.locked {
            left = "locked"
        } catch KeychainStoreError.unavailable {
            return wasEnabled ? "unavailable" : nil
        }
        do {
            try credentials.removeToken()
            try await credentials.removeBinding()
        } catch KeychainStoreError.locked {
            left = "locked"
        } catch KeychainStoreError.unavailable {
            return wasEnabled ? "unavailable" : left
        }
        return left
    }

    func restoreTelegramOwnership(
        token: String?,
        persistence: PersistenceMode
    ) async -> Bool {
        guard let token else {
            try? credentials.removeToken()
            return false
        }
        do {
            try credentials.setToken(token)
            let restored = try makeTelegramSession(token: token, persistence: persistence)
            try await startTelegramSession(restored)
            return true
        } catch {
            telegramSession = nil
            return false
        }
    }

    /// What language to write in right now.
    ///
    /// Read at the moment a sentence is composed rather than held: the owner may
    /// move the setting between one notification and the next, and the one he
    /// gets after moving it should be in the language he just chose.
    /// One phrase in the language the owner has chosen right now.
    func say(_ phrase: BotPhrase) -> String {
        TelegramPhrasebook.say(phrase, in: resolvedLanguage())
    }

    func resolvedLanguage() -> AppLanguage.Resolved {
        shared.settings().language.resolved(
            preferring: dependencies.preferredLanguages.preferredLanguages
        )
    }
}

protocol NotificationChannel: Sendable {
    func announce(_ transition: RuleTransition) async throws
    /// A call about a limit of Claude or codex (task 446).
    func announce(_ call: LimitCall) async throws
}

/// Announcing through the Telegram session the daemon currently owns. A missing
/// session while Telegram is enabled is a failure to report, not a reason to stay
/// quiet: the transition stays in the outbox and the log says the fan-out failed.
struct TelegramNotificationChannel: NotificationChannel {
    let session: (any LiveTelegramRuntimeSession)?
    /// Carried rather than read here: only the daemon holds the settings, and a
    /// channel that reached for them would need the daemon anyway.
    let language: AppLanguage.Resolved

    func announce(_ transition: RuleTransition) async throws {
        guard let session else { throw LiveHelperDaemonError.telegramTransitionFailed }
        try await session.accept(transition: transition, language: language)
    }

    func announce(_ call: LimitCall) async throws {
        guard let session else { throw LiveHelperDaemonError.telegramTransitionFailed }
        try await session.accept(limitCall: call, language: language)
    }
}
