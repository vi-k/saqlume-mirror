import Foundation

enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .number(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

struct RequestEnvelope: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let requestID: String
    let type: String
    let payload: [String: JSONValue]

    init(
        protocolVersion: Int = SaqlumeCore.protocolVersion,
        requestID: String,
        type: String,
        payload: [String: JSONValue]
    ) {
        self.protocolVersion = protocolVersion
        self.requestID = requestID
        self.type = type
        self.payload = payload
    }

    private enum CodingKeys: String, CodingKey {
        case protocolVersion
        case requestID = "requestId"
        case type
        case payload
    }
}

struct ProtocolErrorPayload: Codable, Equatable, Sendable {
    let code: String
    let message: String

    init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

struct ResponseEnvelope: Codable, Equatable, Sendable {
    let protocolVersion: Int
    let requestID: String
    let type: String
    let payload: [String: JSONValue]?
    let error: ProtocolErrorPayload?

    init(
        protocolVersion: Int = SaqlumeCore.protocolVersion,
        requestID: String,
        type: String,
        payload: [String: JSONValue]? = nil,
        error: ProtocolErrorPayload? = nil
    ) throws {
        guard !requestID.isEmpty, (payload == nil) != (error == nil) else {
            throw ProtocolCodecError.invalidMessage
        }
        self.protocolVersion = protocolVersion
        self.requestID = requestID
        self.type = type
        self.payload = payload
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case protocolVersion
        case requestID = "requestId"
        case type
        case payload
        case error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hasPayload = container.contains(.payload)
        let hasError = container.contains(.error)
        guard hasPayload != hasError else {
            throw ProtocolCodecError.invalidMessage
        }

        protocolVersion = try container.decode(Int.self, forKey: .protocolVersion)
        requestID = try container.decode(String.self, forKey: .requestID)
        type = try container.decode(String.self, forKey: .type)
        payload = hasPayload ? try container.decode([String: JSONValue].self, forKey: .payload) : nil
        error = hasError ? try container.decode(ProtocolErrorPayload.self, forKey: .error) : nil
        guard !requestID.isEmpty else {
            throw ProtocolCodecError.invalidMessage
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(protocolVersion, forKey: .protocolVersion)
        try container.encode(requestID, forKey: .requestID)
        try container.encode(type, forKey: .type)
        if let payload {
            try container.encode(payload, forKey: .payload)
        } else if let error {
            try container.encode(error, forKey: .error)
        } else {
            throw ProtocolCodecError.invalidMessage
        }
    }
}

struct ServerEventEnvelope: Codable, Equatable, Sendable {
    let protocolVersion: Int
    var requestID: String? { nil }
    let type: String
    let payload: [String: JSONValue]

    init(
        protocolVersion: Int = SaqlumeCore.protocolVersion,
        type: String,
        payload: [String: JSONValue]
    ) throws {
        guard !type.isEmpty else { throw ProtocolCodecError.invalidMessage }
        self.protocolVersion = protocolVersion
        self.type = type
        self.payload = payload
    }

    private enum CodingKeys: String, CodingKey {
        case protocolVersion
        case requestID = "requestId"
        case type
        case payload
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard container.contains(.requestID), try container.decodeNil(forKey: .requestID) else {
            throw ProtocolCodecError.invalidMessage
        }
        protocolVersion = try container.decode(Int.self, forKey: .protocolVersion)
        type = try container.decode(String.self, forKey: .type)
        payload = try container.decode([String: JSONValue].self, forKey: .payload)
        guard !type.isEmpty else { throw ProtocolCodecError.invalidMessage }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(protocolVersion, forKey: .protocolVersion)
        try container.encodeNil(forKey: .requestID)
        try container.encode(type, forKey: .type)
        try container.encode(payload, forKey: .payload)
    }
}
