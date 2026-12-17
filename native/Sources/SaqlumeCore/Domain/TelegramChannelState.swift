import Foundation

/// What the panel is allowed to know about the Telegram channel.
///
/// Two facts and nothing else: neither the token nor the chat id ever leaves the
/// keychain. They are deliberately not part of `Settings` — settings are what the
/// owner decides, and the panel sends the whole settings object back on every
/// change. Facts sent back would be the panel telling the helper what the helper
/// told it.
struct TelegramChannelState: Codable, Equatable, Sendable {
    var hasToken: Bool
    var chatLinked: Bool
    /// Whether a bind code handed to the panel is still waiting to be used. The
    /// panel cannot see this for itself: a bind is answered in Telegram, and
    /// relinking an already linked chat changes nothing else it could watch.
    var bindPending: Bool
    /// The secret store is locked, so whether a token is kept cannot be
    /// read: KWallet on Linux before it is opened (task 109). Not «no
    /// token»: the helper starts the channel once the store opens. macOS's
    /// Keychain is never locked to the helper, and says false.
    var storeLocked: Bool

    init(hasToken: Bool = false, chatLinked: Bool = false, bindPending: Bool = false, storeLocked: Bool = false) {
        self.hasToken = hasToken
        self.chatLinked = chatLinked
        self.bindPending = bindPending
        self.storeLocked = storeLocked
    }

    private enum CodingKeys: String, CodingKey {
        case hasToken
        case chatLinked
        case bindPending
        case storeLocked
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hasToken = try container.decodeIfPresent(Bool.self, forKey: .hasToken) ?? false
        chatLinked = try container.decodeIfPresent(Bool.self, forKey: .chatLinked) ?? false
        bindPending = try container.decodeIfPresent(Bool.self, forKey: .bindPending) ?? false
        storeLocked = try container.decodeIfPresent(Bool.self, forKey: .storeLocked) ?? false
    }
}
