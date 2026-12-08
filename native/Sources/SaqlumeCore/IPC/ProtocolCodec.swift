import Foundation

enum ProtocolCodecError: Error, Equatable, Sendable {
    case unsupportedProtocolVersion(Int)
    case invalidMessage
}

enum ProtocolCodec {
    static func encodeRequest(_ request: RequestEnvelope) throws -> Data {
        try validate(protocolVersion: request.protocolVersion)
        guard !request.requestID.isEmpty, !request.type.isEmpty else {
            throw ProtocolCodecError.invalidMessage
        }
        return try encoder.encode(request)
    }

    static func decodeRequest(_ line: Data) throws -> RequestEnvelope {
        let request = try decodeRequestAllowingUnsupportedVersion(line)
        try validate(protocolVersion: request.protocolVersion)
        return request
    }

    static func decodeRequestAllowingUnsupportedVersion(_ line: Data) throws -> RequestEnvelope {
        let request = try decoder.decode(RequestEnvelope.self, from: line)
        guard !request.requestID.isEmpty, !request.type.isEmpty else {
            throw ProtocolCodecError.invalidMessage
        }
        return request
    }

    static func decodeResponse(_ line: Data) throws -> ResponseEnvelope {
        let response = try decoder.decode(ResponseEnvelope.self, from: line)
        try validate(protocolVersion: response.protocolVersion)
        guard !response.type.isEmpty else {
            throw ProtocolCodecError.invalidMessage
        }
        return response
    }

    static func encodeResponse(_ response: ResponseEnvelope) throws -> Data {
        try validate(protocolVersion: response.protocolVersion)
        return try encoder.encode(response)
    }

    static func decodeEvent(_ line: Data) throws -> ServerEventEnvelope {
        let event = try decoder.decode(ServerEventEnvelope.self, from: line)
        try validate(protocolVersion: event.protocolVersion)
        return event
    }

    static func encodeEvent(_ event: ServerEventEnvelope) throws -> Data {
        try validate(protocolVersion: event.protocolVersion)
        return try encoder.encode(event)
    }

    static func decodeDomain<T: Decodable>(_ type: T.Type, from payload: [String: JSONValue]) throws -> T {
        try decoder.decode(type, from: encoder.encode(payload))
    }

    static func encodeDomain<T: Encodable>(_ value: T) throws -> [String: JSONValue] {
        try decoder.decode([String: JSONValue].self, from: encoder.encode(value))
    }

    private static func validate(protocolVersion: Int) throws {
        guard protocolVersion == SaqlumeCore.protocolVersion else {
            throw ProtocolCodecError.unsupportedProtocolVersion(protocolVersion)
        }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard let date = ProtocolCodec.moment(from: value) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Expected an ISO-8601 timestamp."
                )
            }
            return date
        }
        return decoder
    }()

    /// A moment as the protocol writes it.
    ///
    /// Named rather than inlined because a payload is not always built by
    /// encoding a type: the handshake assembles one by hand, and a second
    /// spelling of a timestamp is a second thing the other side has to be able to
    /// read.
    /// The same moment read back, in both spellings the protocol accepts.
    ///
    /// Named for the same reason as [wireMoment], and used by the decoder itself:
    /// a route that reads a timestamp out of a payload by hand must accept
    /// exactly what a decoded type accepts, and two readings would drift.
    static func moment(from text: String) -> Date? {
        if let date = fractional.date(from: text) { return date }
        return wholeSeconds.date(from: text)
    }

    static func wireMoment(_ date: Date) -> String {
        fractional.string(from: date)
    }

    /// One formatter per spelling for the life of the process. A new one per
    /// moment opened ICU's calendar data every time, and on 2026-11-06 the two
    /// thousand rows of an hour's `query_history` took nine seconds to encode,
    /// on the daemon's actor, while every other request waited for it.
    private static let fractional = SharedMomentFormatter(
        [.withInternetDateTime, .withFractionalSeconds]
    )
    private static let wholeSeconds = SharedMomentFormatter([.withInternetDateTime])

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ProtocolCodec.wireMoment(date))
        }
        return encoder
    }()
}

/// An `ISO8601DateFormatter` behind a lock. Foundation does not promise the
/// formatter is safe to share between threads, and the codec is called from
/// any of them.
private final class SharedMomentFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: ISO8601DateFormatter

    init(_ options: ISO8601DateFormatter.Options) {
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = options
    }

    func string(from date: Date) -> String {
        lock.withLock { formatter.string(from: date) }
    }

    func date(from text: String) -> Date? {
        lock.withLock { formatter.date(from: text) }
    }
}
