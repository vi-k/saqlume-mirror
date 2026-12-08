import Foundation

protocol TelegramCommandDataProviding: Sendable {
    func status() async throws -> String
    func agents() async throws -> String
    func history() async throws -> String
    func processes(sessionID: String) async throws -> String
}

protocol TelegramSecurityEventPersisting: Sendable {
    func record(_ event: TelegramSecurityEvent) async throws
}


enum TelegramRoutingError: Error, Equatable, LocalizedError, Sendable {
    case auditUnavailable

    var errorDescription: String? {
        "The Telegram security audit is unavailable."
    }
}

actor SQLiteTelegramSecurityEventStore: TelegramSecurityEventPersisting {
    private let connection: SQLiteConnection

    init(connection: SQLiteConnection) {
        self.connection = connection
    }

    func record(_ event: TelegramSecurityEvent) async throws {
        guard Self.isValid(event) else { throw TelegramPersistenceError.invalidState }
        try await connection.execute(
            "INSERT OR IGNORE INTO events (id, type, occurred_at) VALUES (?, ?, ?)",
            parameters: [
                .text(event.id),
                .text(event.category),
                .double(event.occurredAt.timeIntervalSince1970),
            ]
        )
    }

    static func isValid(_ event: TelegramSecurityEvent) -> Bool {
        let prefix = "telegram.security.unauthorized."
        guard event.category == "telegram_unauthorized",
              event.id.hasPrefix(prefix),
              let updateID = Int64(event.id.dropFirst(prefix.count)),
              updateID >= 0 else {
            return false
        }
        return true
    }
}

actor TelegramCommandRouter {
    private static let maximumResponseBytes = 4_096

    private let provider: any TelegramCommandDataProviding
    private let bindingStore: (any TelegramBindingStoring)?
    private let securityEvents: (any TelegramSecurityEventPersisting)?
    private let expectedBotUsername: String?
    private let clock: @Sendable () -> Date
    private let language: @Sendable () -> AppLanguage.Resolved

    init(
        provider: any TelegramCommandDataProviding,
        bindingStore: (any TelegramBindingStoring)? = nil,
        securityEvents: (any TelegramSecurityEventPersisting)? = nil,
        expectedBotUsername: String? = nil,
        clock: @escaping @Sendable () -> Date = Date.init,
        language: @escaping @Sendable () -> AppLanguage.Resolved = { .en }
    ) {
        self.provider = provider
        self.bindingStore = bindingStore
        self.securityEvents = securityEvents
        self.expectedBotUsername = expectedBotUsername
        self.clock = clock
        self.language = language
    }

    private var genericFailure: String {
        TelegramPhrasebook.say(.dataUnavailable, in: language())
    }

    func handle(update: AuthorizedUpdate) async -> BotAction {
        switch update.content {
        case let .message(text, entities):
            guard let command = Self.parse(
                text: text,
                entities: entities,
                expectedBotUsername: expectedBotUsername
            ) else { return .none }
            switch command {
            case .status:
                return await response { try await provider.status() }
            case .agents:
                return await response { try await provider.agents() }
            case .history:
                return await response { try await provider.history() }
            case let .processes(sessionID):
                return await response { try await provider.processes(sessionID: sessionID) }
            case let .stop(sessionID):
                return .stop(sessionID: sessionID, identity: update.identity)
            }
        case .callback:
            return .none
        }
    }

    func handle(update: TelegramUpdate) async throws -> BotAction {
        guard let authorized = try await authorize(update) else { return .none }
        return await handle(update: authorized)
    }

    func authorize(_ update: TelegramUpdate) async throws -> AuthorizedUpdate? {
        let identity: TelegramIdentity
        let chatType: TelegramChatType
        let content: AuthorizedUpdate.Content
        if let message = update.message,
           let sender = message.sender,
           let text = message.text {
            identity = TelegramIdentity(chatID: message.chat.id, senderUserID: sender.id)
            chatType = message.chat.type
            content = .message(text: text, entities: message.entities)
        } else if let callback = update.callbackQuery,
                  let message = callback.message,
                  let data = callback.data {
            identity = TelegramIdentity(chatID: message.chat.id, senderUserID: callback.sender.id)
            chatType = message.chat.type
            content = .callback(id: callback.id, data: data)
        } else {
            try await recordUnauthorized(updateID: update.updateID)
            return nil
        }

        guard let bindingStore else {
            try await recordUnauthorized(updateID: update.updateID)
            return nil
        }
        let authorized = try await TelegramBindingAuthorizer(store: bindingStore).isAuthorized(
            chatID: identity.chatID,
            senderUserID: identity.senderUserID,
            chatType: chatType
        )
        guard authorized else {
            try await recordUnauthorized(updateID: update.updateID)
            return nil
        }
        return AuthorizedUpdate(updateID: update.updateID, identity: identity, content: content)
    }

    private func response(_ operation: () async throws -> String) async -> BotAction {
        do {
            let text = try await operation()
            guard !text.isEmpty, text.utf8.count <= Self.maximumResponseBytes else {
                return .message(genericFailure)
            }
            return .message(text)
        } catch {
            return .message(genericFailure)
        }
    }

    private func recordUnauthorized(updateID: Int64) async throws {
        guard let securityEvents else { throw TelegramRoutingError.auditUnavailable }
        try await securityEvents.record(TelegramSecurityEvent(
            id: "telegram.security.unauthorized.\(updateID)",
            category: "telegram_unauthorized",
            occurredAt: clock()
        ))
    }

    private enum ParsedCommand: Equatable {
        case status
        case agents
        case history
        case processes(String)
        case stop(String)
    }

    private static func parse(
        text: String,
        entities: [TelegramMessageEntity],
        expectedBotUsername: String?
    ) -> ParsedCommand? {
        guard text.utf8.count <= 256,
              text.unicodeScalars.allSatisfy(\.isASCII),
              text == text.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.contains("\n"),
              !text.contains("\r"),
              entities.count == 1,
              let entity = entities.first,
              entity.type == "bot_command",
              entity.offset == 0,
              entity.length > 1 else { return nil }

        let components = text.split(separator: " ", omittingEmptySubsequences: false)
        guard let commandToken = components.first,
              commandToken.utf16.count == entity.length,
              commandToken.first == "/" else { return nil }
        let addressed = commandToken.dropFirst().split(
            separator: "@",
            maxSplits: 1,
            omittingEmptySubsequences: false
        )
        guard let command = addressed.first, !command.isEmpty else { return nil }
        if addressed.count == 2 {
            guard let expectedBotUsername,
                  addressed[1] == Substring(expectedBotUsername),
                  !addressed[1].isEmpty else { return nil }
        }

        switch (command, Array(components.dropFirst())) {
        case ("status", []): return .status
        case ("agents", []): return .agents
        case ("history", []): return .history
        case ("processes", let arguments) where arguments.count == 1:
            guard let sessionID = validSessionID(String(arguments[0])) else { return nil }
            return .processes(sessionID)
        case ("stop", let arguments) where arguments.count == 1:
            guard let sessionID = validSessionID(String(arguments[0])) else { return nil }
            return .stop(sessionID)
        default:
            return nil
        }
    }

    private static func validSessionID(_ value: String) -> String? {
        guard (1...64).contains(value.utf8.count),
              value.unicodeScalars.allSatisfy(\.isASCII),
              value.first?.isLetter == true || value.first?.isNumber == true else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._:-"))
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return value
    }
}
