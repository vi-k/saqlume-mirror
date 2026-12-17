import Foundation

/// The credential store the daemon hands to everything that touches Telegram
/// credentials, wrapped so that every successful write says so.
///
/// The alternative was to read the keychain while building each snapshot. That
/// runs every five seconds on the path the sampler calls hot, for a pair of
/// booleans that changes about as often as the owner changes bots.
///
/// Wrapping the store rather than notifying from each call site is what makes the
/// case that matters work: `/bind` succeeds inside `TelegramCommandRouter`, which
/// holds this as its binding store and knows nothing about panels or snapshots.
final class ObservedTelegramCredentialStore: TelegramCredentialStore, @unchecked Sendable {
    private let wrapped: any TelegramCredentialStore
    private let shared: LiveHelperSharedState

    init(wrapping wrapped: any TelegramCredentialStore, shared: LiveHelperSharedState) {
        self.wrapped = wrapped
        self.shared = shared
    }

    /// The one read of the keychain, taken when the daemon starts. Everything
    /// after it is carried by the writes below.
    ///
    /// A keychain that refuses to answer reads here as "nothing stored". That is
    /// the honest answer for a panel: a channel the helper cannot open is one the
    /// owner has to look at either way.
    func publishChannelState() async {
        var locked = false
        let hasToken: String?
        do {
            hasToken = try wrapped.token()
        } catch KeychainStoreError.locked {
            hasToken = nil
            locked = true
        } catch {
            hasToken = nil
        }
        let binding = try? await wrapped.binding()
        shared.set(telegramChannel: TelegramChannelState(
            hasToken: hasToken != nil,
            chatLinked: binding != nil,
            storeLocked: locked
        ))
    }

    func setToken(_ token: String) throws {
        try wrapped.setToken(token)
        shared.mutateTelegramChannel {
            $0.hasToken = true
            $0.storeLocked = false
        }
    }

    func token() throws -> String? {
        try wrapped.token()
    }

    func checkWritable() throws {
        try wrapped.checkWritable()
    }

    func removeToken() throws {
        try wrapped.removeToken()
        shared.mutateTelegramChannel { $0.hasToken = false }
    }

    func setBinding(_ binding: TelegramBinding) async throws {
        try await wrapped.setBinding(binding)
        shared.mutateTelegramChannel { $0.chatLinked = true }
    }

    func binding() async throws -> TelegramBinding? {
        try await wrapped.binding()
    }

    func removeBinding() async throws {
        try await wrapped.removeBinding()
        shared.mutateTelegramChannel { $0.chatLinked = false }
    }
}
