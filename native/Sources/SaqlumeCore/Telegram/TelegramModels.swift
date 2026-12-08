import Foundation

enum TelegramChatType: String, Codable, Equatable, Sendable {
    case `private`
    case group
    case supergroup
    case channel
}

struct TelegramIdentity: Codable, Equatable, Hashable, Sendable {
    let chatID: Int64
    let senderUserID: Int64

    init(chatID: Int64, senderUserID: Int64) {
        self.chatID = chatID
        self.senderUserID = senderUserID
    }
}

struct TelegramUser: Codable, Equatable, Sendable {
    let id: Int64

    init(id: Int64) {
        self.id = id
    }

    private enum CodingKeys: String, CodingKey { case id }
}

struct TelegramChat: Codable, Equatable, Sendable {
    let id: Int64
    let type: TelegramChatType

    init(id: Int64, type: TelegramChatType) {
        self.id = id
        self.type = type
    }
}

struct TelegramMessageEntity: Codable, Equatable, Sendable {
    let type: String
    let offset: Int
    let length: Int

    init(type: String, offset: Int, length: Int) {
        self.type = type
        self.offset = offset
        self.length = length
    }
}

struct TelegramMessage: Codable, Equatable, Sendable {
    let messageID: Int64
    let sender: TelegramUser?
    let chat: TelegramChat
    let text: String?
    let entities: [TelegramMessageEntity]

    init(
        messageID: Int64,
        sender: TelegramUser?,
        chat: TelegramChat,
        text: String? = nil,
        entities: [TelegramMessageEntity] = []
    ) {
        self.messageID = messageID
        self.sender = sender
        self.chat = chat
        self.text = text
        self.entities = entities
    }

    private enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case sender = "from"
        case chat
        case text
        case entities
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        messageID = try container.decode(Int64.self, forKey: .messageID)
        sender = try container.decodeIfPresent(TelegramUser.self, forKey: .sender)
        chat = try container.decode(TelegramChat.self, forKey: .chat)
        let decodedText = try container.decodeIfPresent(String.self, forKey: .text)
        guard decodedText?.utf8.count ?? 0 <= 4_096 else {
            throw DecodingError.dataCorruptedError(
                forKey: .text,
                in: container,
                debugDescription: "Message text exceeds the supported bound."
            )
        }
        text = decodedText
        let decodedEntities = try container.decodeIfPresent(
            [TelegramMessageEntity].self,
            forKey: .entities
        ) ?? []
        guard decodedEntities.count <= 32 else {
            throw DecodingError.dataCorruptedError(
                forKey: .entities,
                in: container,
                debugDescription: "Message entities exceed the supported bound."
            )
        }
        entities = decodedEntities
    }
}

struct TelegramCallbackQuery: Codable, Equatable, Sendable {
    let id: String
    let sender: TelegramUser
    let message: TelegramMessage?
    let data: String?

    init(
        id: String,
        sender: TelegramUser,
        message: TelegramMessage?,
        data: String?
    ) {
        self.id = id
        self.sender = sender
        self.message = message
        self.data = data
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case sender = "from"
        case message
        case data
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        sender = try container.decode(TelegramUser.self, forKey: .sender)
        message = try container.decodeIfPresent(TelegramMessage.self, forKey: .message)
        data = try container.decodeIfPresent(String.self, forKey: .data)
        guard !id.isEmpty, id.utf8.count <= 256, data?.utf8.count ?? 0 <= 64 else {
            throw DecodingError.dataCorruptedError(
                forKey: .id,
                in: container,
                debugDescription: "Callback data exceeds the supported bound."
            )
        }
    }
}

struct TelegramUpdate: Codable, Equatable, Sendable {
    let updateID: Int64
    let message: TelegramMessage?
    let callbackQuery: TelegramCallbackQuery?

    init(
        updateID: Int64,
        message: TelegramMessage? = nil,
        callbackQuery: TelegramCallbackQuery? = nil
    ) {
        self.updateID = updateID
        self.message = message
        self.callbackQuery = callbackQuery
    }

    private enum CodingKeys: String, CodingKey {
        case updateID = "update_id"
        case message
        case callbackQuery = "callback_query"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedUpdateID = try container.decode(Int64.self, forKey: .updateID)
        let decodedMessage = try container.decodeIfPresent(TelegramMessage.self, forKey: .message)
        let decodedCallback = try container.decodeIfPresent(
            TelegramCallbackQuery.self,
            forKey: .callbackQuery
        )
        guard decodedUpdateID >= 0,
              decodedMessage == nil || decodedCallback == nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .updateID,
                in: container,
                debugDescription: "The update payload is invalid."
            )
        }
        updateID = decodedUpdateID
        message = decodedMessage
        callbackQuery = decodedCallback
    }
}

struct AuthorizedUpdate: Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case message(text: String, entities: [TelegramMessageEntity])
        case callback(id: String, data: String)
    }

    let updateID: Int64
    let identity: TelegramIdentity
    let content: Content

    init(updateID: Int64, identity: TelegramIdentity, content: Content) {
        self.updateID = updateID
        self.identity = identity
        self.content = content
    }

    static func message(
        updateID: Int64,
        identity: TelegramIdentity,
        text: String,
        commandUTF16Length: Int
    ) -> AuthorizedUpdate {
        AuthorizedUpdate(
            updateID: updateID,
            identity: identity,
            content: .message(
                text: text,
                entities: [TelegramMessageEntity(
                    type: "bot_command",
                    offset: 0,
                    length: commandUTF16Length
                )]
            )
        )
    }
}

enum BotAction: Equatable, Sendable {
    case none
    case message(String)
    case stop(sessionID: String, identity: TelegramIdentity)
    /// The buttons carry their own words: a question asked in Russian under a
    /// `Confirm` button is the half-translated bot this wave exists to avoid.
    case confirmation(
        message: String,
        confirmCallbackData: String,
        cancelCallbackData: String,
        confirmLabel: String,
        cancelLabel: String
    )
}

struct TelegramSecurityEvent: Codable, Equatable, Sendable {
    let id: String
    let category: String
    let occurredAt: Date

    init(id: String, category: String, occurredAt: Date) {
        self.id = id
        self.category = category
        self.occurredAt = occurredAt
    }
}

struct TelegramUpdateOutcome: Equatable, Sendable {
    let action: BotAction
    let acceptedCallbackQueryID: String?

    init(action: BotAction, acceptedCallbackQueryID: String? = nil) {
        self.action = action
        self.acceptedCallbackQueryID = acceptedCallbackQueryID
    }
}
