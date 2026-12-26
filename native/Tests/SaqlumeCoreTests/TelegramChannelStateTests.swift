import Foundation
import Testing
@testable import SaqlumeCore

/// What the panel is allowed to know about the Telegram channel: that a token is
/// there, and that a chat is linked. Neither the token nor the chat id travels.
///
/// The cases below are about where those two facts come from. They are not read
/// from the keychain on the sampling path — that runs every five seconds for a
/// pair that changes twice a year — so every write has to publish, including the
/// one the panel never sees: `/bind`, which succeeds inside the command router.
@Suite("Telegram channel state")
struct TelegramChannelStateTests {
    private func make() -> (ObservedTelegramCredentialStore, LiveHelperSharedState, FixtureCredentialStore) {
        let shared = LiveHelperSharedState()
        let inner = FixtureCredentialStore(events: FixtureEventLog())
        let store = ObservedTelegramCredentialStore(wrapping: inner, shared: shared)
        return (store, shared, inner)
    }

    @Test("Nothing stored reads as no token and no chat")
    func emptyChannelReportsNeither() {
        let (_, shared, _) = make()
        #expect(shared.telegramChannel() == TelegramChannelState(hasToken: false, chatLinked: false))
    }

    @Test("Saving a token publishes that there is one")
    func savingTokenPublishes() throws {
        let (store, shared, _) = make()
        try store.setToken("100000:example")
        #expect(shared.telegramChannel().hasToken)
        #expect(!shared.telegramChannel().chatLinked)
    }

    @Test("Removing the token publishes that it is gone")
    func removingTokenPublishes() throws {
        let (store, shared, _) = make()
        try store.setToken("100000:example")
        try store.removeToken()
        #expect(!shared.telegramChannel().hasToken)
    }

    /// The case the owner actually hit: the bind succeeds in Telegram, and the
    /// panel went on telling him to send `/bind`.
    @Test("Binding a chat publishes that one is linked")
    func bindingPublishes() async throws {
        let (store, shared, _) = make()
        try await store.setBinding(TelegramBinding(chatID: 42, senderUserID: 7))
        #expect(shared.telegramChannel().chatLinked)
    }

    @Test("Removing the binding publishes that no chat is linked")
    func removingBindingPublishes() async throws {
        let (store, shared, _) = make()
        try await store.setBinding(TelegramBinding(chatID: 42, senderUserID: 7))
        try await store.removeBinding()
        #expect(!shared.telegramChannel().chatLinked)
    }

    /// Startup: the keychain already holds both from a previous run, and nothing
    /// is written this time. Without this read the panel would show an empty
    /// channel until the owner touched something.
    @Test("Publishing once reads what the keychain already holds")
    func publishReadsExistingState() async throws {
        let shared = LiveHelperSharedState()
        let inner = FixtureCredentialStore(events: FixtureEventLog())
        try inner.seed(token: "100000:example")
        try await inner.setBinding(TelegramBinding(chatID: 42, senderUserID: 7))
        let store = ObservedTelegramCredentialStore(wrapping: inner, shared: shared)

        await store.publishChannelState()

        #expect(shared.telegramChannel() == TelegramChannelState(hasToken: true, chatLinked: true))
    }

    /// A keychain that refuses to answer is not a channel that has nothing. It is
    /// worth keeping apart from the empty case: the panel should not tell the
    /// owner his token is gone because a read failed.
    @Test("Writes still reach the wrapped store")
    func writesReachTheWrappedStore() async throws {
        let (store, _, inner) = make()
        try store.setToken("100000:example")
        try await store.setBinding(TelegramBinding(chatID: 42, senderUserID: 7))
        let storedToken = try inner.token()
        let storedBinding = try await inner.binding()
        #expect(storedToken == "100000:example")
        #expect(storedBinding == TelegramBinding(chatID: 42, senderUserID: 7))
    }
}

/// Whether a bind code is outstanding. The panel hands the owner a code and then
/// has no way to learn it was used: the helper answers that in Telegram. Without
/// this the panel guessed from a link appearing, which relinking never produces —
/// the chat was linked before and after.
@Suite("Outstanding bind code")
struct TelegramBindPendingTests {
    private func make() -> (TelegramBindingCoordinator, LiveHelperSharedState, FixtureCredentialStore) {
        let shared = LiveHelperSharedState()
        let inner = FixtureCredentialStore(events: FixtureEventLog())
        let coordinator = TelegramBindingCoordinator(
            store: inner,
            clock: { Date(timeIntervalSince1970: 2_000_000_000) },
            onPendingChanged: { pending in
                shared.mutateTelegramChannel { $0.bindPending = pending }
            }
        )
        return (coordinator, shared, inner)
    }

    @Test("No code has been asked for")
    func nothingOutstandingAtRest() {
        let (_, shared, _) = make()
        #expect(!shared.telegramChannel().bindPending)
    }

    @Test("Asking for a code says one is outstanding")
    func beginningPublishes() async throws {
        let (coordinator, shared, _) = make()
        _ = try await coordinator.beginBinding()
        #expect(shared.telegramChannel().bindPending)
    }

    /// The case relinking depends on: the code is used, the chat was already
    /// linked, and the only thing that changed is that the code is spent.
    @Test("Using the code says none is outstanding")
    func consumingPublishes() async throws {
        let (coordinator, shared, _) = make()
        let challenge = try await coordinator.beginBinding()

        let accepted = try await coordinator.consume(
            displayCode: challenge.displayCode,
            chatID: 42,
            senderUserID: 7,
            chatType: .private
        )

        #expect(accepted)
        #expect(!shared.telegramChannel().bindPending)
    }

    @Test("A wrong code leaves the outstanding one alone")
    func wrongCodeKeepsItOutstanding() async throws {
        let (coordinator, shared, _) = make()
        _ = try await coordinator.beginBinding()

        let accepted = try await coordinator.consume(
            displayCode: "00000000-00000000-00000000-00000000",
            chatID: 42,
            senderUserID: 7,
            chatType: .private
        )

        #expect(!accepted)
        #expect(shared.telegramChannel().bindPending)
    }

    @Test("Giving up the Telegram channel says no code is outstanding")
    func cancellingPublishes() async throws {
        let (coordinator, shared, _) = make()
        _ = try await coordinator.beginBinding()

        await coordinator.cancelPending()

        #expect(!shared.telegramChannel().bindPending)
    }
}

/// The same two facts, but reached the way the panel reaches them: through a
/// started daemon and the snapshot it publishes.
@Suite("Telegram channel state reaches the panel")
struct TelegramChannelStateSnapshotTests {
    private static let settings = Settings(
        sleepMode: .off,
        monitoringEnabled: true,
        telegramEnabled: true
    )

    @Test("A started daemon reports the credentials the keychain already holds")
    func startedDaemonReportsStoredCredentials() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:example")

        let channel = await running.daemon.shared.telegramChannel()

        await running.runtime.shutdown()
        #expect(channel == TelegramChannelState(hasToken: true, chatLinked: true))
    }

    @Test("A daemon with no credentials reports an empty channel")
    func startedDaemonWithoutCredentialsReportsEmptyChannel() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let running = try await fixture.start()

        let channel = await running.daemon.shared.telegramChannel()

        await running.runtime.shutdown()
        #expect(channel == TelegramChannelState(hasToken: false, chatLinked: false))
    }

    /// The panel reads the snapshot and nothing else. A pair kept only in the
    /// daemon's own state would be right and invisible.
    @Test("The snapshot the panel reads carries the channel state")
    func snapshotCarriesChannelState() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:example")

        await running.daemon.runSamplingCycle()
        let snapshot = await running.daemon.shared.snapshot()

        await running.runtime.shutdown()
        #expect(snapshot?.telegram == TelegramChannelState(hasToken: true, chatLinked: true))
    }

    /// Asking for a code through the route the panel actually calls. This is what
    /// proves the daemon wired the coordinator's report in at all.
    @Test("Asking for a bind code shows up in the next snapshot")
    func beginningBindingReachesSnapshot() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let running = try await fixture.start(token: "100000:example")

        _ = try await running.daemon.handle(.beginBinding, context: .inProcess)
        await running.daemon.runSamplingCycle()
        let snapshot = await running.daemon.shared.snapshot()

        await running.runtime.shutdown()
        #expect(snapshot?.telegram.bindPending == true)
    }

    /// Saving a token through the route the panel actually calls, rather than
    /// through the store directly: this is what proves the daemon wired the
    /// observing store in at all.
    @Test("Saving a token through the route shows up in the next snapshot")
    func savingTokenThroughRouteReachesSnapshot() async throws {
        let fixture = try DaemonFixture(settings: Self.settings)
        defer { fixture.remove() }
        let running = try await fixture.start()

        _ = try await running.daemon.handle(.setTelegramToken("100000:example"), context: .inProcess)
        await running.daemon.runSamplingCycle()
        let snapshot = await running.daemon.shared.snapshot()

        await running.runtime.shutdown()
        #expect(snapshot?.telegram.hasToken == true)
    }
}
