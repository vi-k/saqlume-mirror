import Foundation

/// One JSON-RPC 2.0 message from an MCP client, as the stdio transport sends
/// it: one object on one line.
///
/// A response from the client has no place here: this server asks the client
/// nothing, so a line that answers something is dropped unread.
enum MCPMessage: Equatable, Sendable {
    case request(id: JSONValue, method: String, params: [String: JSONValue])
    case notification(method: String, params: [String: JSONValue])
    case response
}

/// Why a line is not a message, with the error JSON-RPC answers it with.
enum MCPLineError: Error, Equatable, Sendable {
    /// Not JSON at all: answered with no id, since none could be read.
    case parse
    /// JSON, but no request of JSON-RPC: answered with the id when one was
    /// read.
    case invalidRequest(id: JSONValue)
}

/// The JSON-RPC frames the server reads and writes. Every frame it writes is
/// one line without a line break in it, as the stdio transport requires; the
/// caller adds the line's end.
enum MCPFrame {
    static let parseError = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let internalError = -32603
    /// MCP's own, for `resources/read`.
    static let resourceNotFound = -32002

    static func read(_ line: Data) throws(MCPLineError) -> MCPMessage {
        guard let value = try? decoder.decode(JSONValue.self, from: line) else {
            throw .parse
        }
        guard case let .object(message) = value else { throw .invalidRequest(id: .null) }
        let id = message["id"]
        if let id, !isIdentifier(id) { throw .invalidRequest(id: .null) }
        guard case let .string(method)? = message["method"] else {
            if id != nil, message["result"] != nil || message["error"] != nil {
                return .response
            }
            throw .invalidRequest(id: id ?? .null)
        }
        let params: [String: JSONValue]
        switch message["params"] {
        case nil, .null?: params = [:]
        case let .object(object)?: params = object
        default: throw .invalidRequest(id: id ?? .null)
        }
        guard let id else { return .notification(method: method, params: params) }
        return .request(id: id, method: method, params: params)
    }

    static func result(id: JSONValue, _ result: [String: JSONValue]) -> Data {
        encode(["jsonrpc": .string("2.0"), "id": id, "result": .object(result)])
    }

    static func error(id: JSONValue, code: Int, message: String) -> Data {
        encode([
            "jsonrpc": .string("2.0"),
            "id": id,
            "error": .object(["code": .number(Double(code)), "message": .string(message)]),
        ])
    }

    static func notification(_ method: String) -> Data {
        encode(["jsonrpc": .string("2.0"), "method": .string(method)])
    }

    /// A string or a number, as JSON-RPC allows; `null` is for the server's
    /// own answers to lines it could not read.
    private static func isIdentifier(_ id: JSONValue) -> Bool {
        switch id {
        case .string, .number: true
        default: false
        }
    }

    private static func encode(_ frame: [String: JSONValue]) -> Data {
        // A dictionary of these values always encodes; the empty object stands
        // for a frame that somehow did not, rather than a line with nothing.
        (try? encoder.encode(frame)) ?? Data("{}".utf8)
    }

    private static let decoder = JSONDecoder()

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
}
