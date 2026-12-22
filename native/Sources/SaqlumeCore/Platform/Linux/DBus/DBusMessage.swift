#if os(Linux)
import Foundation

/// A value on the D-Bus wire (task 109): the basic types, arrays,
/// dictionaries (arrays of entries), structures and variants, and Unix
/// descriptors by their place among the message's (task 113: logind hands
/// its inhibitor over as one).
indirect enum DBusValue: Equatable, Sendable {
    case byte(UInt8)
    case boolean(Bool)
    case int16(Int16)
    case uint16(UInt16)
    case int32(Int32)
    case uint32(UInt32)
    case int64(Int64)
    case uint64(UInt64)
    case double(Double)
    case string(String)
    /// The descriptor at this index of the message's `descriptors` (`h`).
    case unixDescriptor(UInt32)
    case objectPath(String)
    case signature(String)
    case variant(DBusValue)
    /// The element's signature says what an empty array holds.
    case array(element: String, [DBusValue])
    case dictEntry(DBusValue, DBusValue)
    case structure([DBusValue])

    var signature: String {
        switch self {
        case .byte: "y"
        case .boolean: "b"
        case .int16: "n"
        case .uint16: "q"
        case .int32: "i"
        case .uint32: "u"
        case .int64: "x"
        case .uint64: "t"
        case .double: "d"
        case .string: "s"
        case .unixDescriptor: "h"
        case .objectPath: "o"
        case .signature: "g"
        case .variant: "v"
        case let .array(element, _): "a" + element
        case let .dictEntry(key, value): "{" + key.signature + value.signature + "}"
        case let .structure(fields): "(" + fields.map(\.signature).joined() + ")"
        }
    }

    // MARK: Reading values back

    var string: String? {
        switch self {
        case let .string(text), let .objectPath(text), let .signature(text): text
        case let .variant(inner): inner.string
        default: nil
        }
    }

    var uint32: UInt32? {
        switch self {
        case let .uint32(number): number
        case let .variant(inner): inner.uint32
        default: nil
        }
    }

    /// The index of an `h` among the message's descriptors.
    var descriptorIndex: UInt32? {
        switch self {
        case let .unixDescriptor(index): index
        case let .variant(inner): inner.descriptorIndex
        default: nil
        }
    }

    var bool: Bool? {
        switch self {
        case let .boolean(flag): flag
        case let .variant(inner): inner.bool
        default: nil
        }
    }

    var elements: [DBusValue]? {
        switch self {
        case let .array(_, values): values
        case let .structure(fields): fields
        case let .variant(inner): inner.elements
        default: nil
        }
    }

    /// An `ay` as bytes.
    var bytes: [UInt8]? {
        guard case let .array("y", values) = self else {
            if case let .variant(inner) = self { return inner.bytes }
            return nil
        }
        return values.compactMap { if case let .byte(byte) = $0 { byte } else { nil } }
    }

    static func bytes(_ data: some Sequence<UInt8>) -> DBusValue {
        .array(element: "y", data.map(DBusValue.byte))
    }

    static func strings(_ texts: [String]) -> DBusValue {
        .array(element: "s", texts.map(DBusValue.string))
    }

    static func dictionary(_ entries: [(String, DBusValue)], value: String = "v") -> DBusValue {
        .array(
            element: "{s" + value + "}",
            entries.map { .dictEntry(.string($0.0), $0.1) })
    }
}

enum DBusError: Error, Equatable, Sendable, LocalizedError {
    /// No bus to be found: neither the address nor the usual socket.
    case noBus
    case authenticationRefused(String)
    case disconnected
    case timedOut
    case malformed(String)
    /// The other end answered with an error.
    case remote(name: String, message: String?)
    /// The bus did not agree to pass descriptors, and the call answers one.
    case noDescriptors

    var errorDescription: String? {
        switch self {
        case .noBus: "There is no D-Bus bus to connect to."
        case let .authenticationRefused(line): "The D-Bus bus refused this process: \(line)"
        case .disconnected: "The D-Bus connection closed."
        case .timedOut: "The D-Bus bus did not answer in time."
        case let .malformed(what): "A D-Bus message could not be read: \(what)"
        case let .remote(name, message): message.map { "\(name): \($0)" } ?? name
        case .noDescriptors: "The D-Bus bus does not pass file descriptors."
        }
    }
}

/// The alignment of each type, by the first letter of its signature.
private func alignment(of code: UInt8) -> Int {
    switch code {
    case UInt8(ascii: "y"), UInt8(ascii: "g"), UInt8(ascii: "v"): 1
    case UInt8(ascii: "n"), UInt8(ascii: "q"): 2
    case UInt8(ascii: "x"), UInt8(ascii: "t"), UInt8(ascii: "d"),
         UInt8(ascii: "("), UInt8(ascii: "{"): 8
    default: 4
    }
}

/// Writes values little-endian, aligned from the first byte written.
struct DBusWriter {
    private(set) var bytes: [UInt8] = []

    mutating func pad(to boundary: Int) {
        while bytes.count % boundary != 0 { bytes.append(0) }
    }

    private mutating func put<T: FixedWidthInteger>(_ number: T) {
        pad(to: MemoryLayout<T>.size)
        withUnsafeBytes(of: number.littleEndian) { bytes.append(contentsOf: $0) }
    }

    private mutating func putText(_ text: String) throws {
        let utf8 = Array(text.utf8)
        guard !utf8.contains(0) else { throw DBusError.malformed("a string with a NUL") }
        put(UInt32(utf8.count))
        bytes.append(contentsOf: utf8)
        bytes.append(0)
    }

    private mutating func putSignature(_ text: String) throws {
        let utf8 = Array(text.utf8)
        guard utf8.count <= 255 else { throw DBusError.malformed("a signature over 255 bytes") }
        bytes.append(UInt8(utf8.count))
        bytes.append(contentsOf: utf8)
        bytes.append(0)
    }

    mutating func write(_ value: DBusValue) throws {
        switch value {
        case let .byte(byte): bytes.append(byte)
        case let .boolean(flag): put(UInt32(flag ? 1 : 0))
        case let .int16(number): put(number)
        case let .uint16(number): put(number)
        case let .int32(number): put(number)
        case let .uint32(number): put(number)
        case let .int64(number): put(number)
        case let .uint64(number): put(number)
        case let .double(number): put(number.bitPattern)
        case let .string(text), let .objectPath(text): try putText(text)
        case let .unixDescriptor(index): put(index)
        case let .signature(text): try putSignature(text)
        case let .variant(inner):
            try putSignature(inner.signature)
            try write(inner)
        case let .array(element, values):
            pad(to: 4)
            let lengthAt = bytes.count
            put(UInt32(0))
            pad(to: alignment(of: element.utf8.first ?? 0))
            let start = bytes.count
            for value in values {
                guard value.signature == element else {
                    throw DBusError.malformed("an array of \(element) holding \(value.signature)")
                }
                try write(value)
            }
            let length = UInt32(bytes.count - start)
            withUnsafeBytes(of: length.littleEndian) { raw in
                for (offset, byte) in raw.enumerated() { bytes[lengthAt + offset] = byte }
            }
        case let .dictEntry(key, value):
            pad(to: 8)
            try write(key)
            try write(value)
        case let .structure(fields):
            pad(to: 8)
            for field in fields { try write(field) }
        }
    }
}

/// Reads values in either byte order, aligned from the first byte given.
struct DBusReader {
    private let bytes: [UInt8]
    private let littleEndian: Bool
    private(set) var offset = 0
    /// Arrays and structures inside each other, at most: a message nested
    /// deeper is not one Saqlume asked for.
    private static let deepest = 64

    init(_ bytes: [UInt8], littleEndian: Bool) {
        self.bytes = bytes
        self.littleEndian = littleEndian
    }

    var atEnd: Bool { offset >= bytes.count }

    mutating func skip(to boundary: Int) throws {
        let next = (offset + boundary - 1) / boundary * boundary
        guard next <= bytes.count else { throw DBusError.malformed("padding past the end") }
        offset = next
    }

    private mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, offset + count <= bytes.count else { throw DBusError.malformed("a value past the end") }
        defer { offset += count }
        return bytes[offset..<offset + count]
    }

    mutating func integer<T: FixedWidthInteger>(_: T.Type) throws -> T {
        try skip(to: MemoryLayout<T>.size)
        let raw = try take(MemoryLayout<T>.size)
        var value: T = 0
        for (index, byte) in raw.enumerated() {
            let shift = littleEndian ? index * 8 : (MemoryLayout<T>.size - 1 - index) * 8
            value |= T(truncatingIfNeeded: byte) << shift
        }
        return value
    }

    private mutating func text() throws -> String {
        let length = Int(try integer(UInt32.self))
        let raw = try take(length + 1)
        guard raw.last == 0 else { throw DBusError.malformed("a string without its NUL") }
        return String(decoding: raw.dropLast(), as: UTF8.self)
    }

    private mutating func signatureText() throws -> String {
        let length = Int(try take(1).first ?? 0)
        let raw = try take(length + 1)
        guard raw.last == 0 else { throw DBusError.malformed("a signature without its NUL") }
        return String(decoding: raw.dropLast(), as: UTF8.self)
    }

    /// Every complete type of `signature`, one after the other.
    mutating func read(signature: String) throws -> [DBusValue] {
        let codes = Array(signature.utf8)
        var index = 0
        var values: [DBusValue] = []
        while index < codes.count {
            values.append(try read(codes, &index, depth: 0))
        }
        return values
    }

    /// The end of the complete type that starts at `index`.
    private static func end(of codes: [UInt8], from index: Int, depth: Int = 0) throws -> Int {
        guard depth < deepest else { throw DBusError.malformed("nested too deep") }
        guard index < codes.count else { throw DBusError.malformed("a signature cut short") }
        switch codes[index] {
        case UInt8(ascii: "a"):
            return try end(of: codes, from: index + 1, depth: depth + 1)
        case UInt8(ascii: "("), UInt8(ascii: "{"):
            let close: UInt8 = codes[index] == UInt8(ascii: "(") ? UInt8(ascii: ")") : UInt8(ascii: "}")
            var next = index + 1
            while next < codes.count, codes[next] != close {
                next = try end(of: codes, from: next, depth: depth + 1)
            }
            guard next < codes.count else { throw DBusError.malformed("an unclosed \(Character(UnicodeScalar(codes[index])))") }
            return next + 1
        default:
            return index + 1
        }
    }

    private mutating func read(_ codes: [UInt8], _ index: inout Int, depth: Int) throws -> DBusValue {
        guard depth < Self.deepest else { throw DBusError.malformed("nested too deep") }
        guard index < codes.count else { throw DBusError.malformed("a signature cut short") }
        let code = codes[index]
        index += 1
        switch code {
        case UInt8(ascii: "y"): return .byte(try take(1).first ?? 0)
        case UInt8(ascii: "b"):
            let raw = try integer(UInt32.self)
            guard raw <= 1 else { throw DBusError.malformed("a boolean of \(raw)") }
            return .boolean(raw == 1)
        case UInt8(ascii: "n"): return .int16(try integer(Int16.self))
        case UInt8(ascii: "q"): return .uint16(try integer(UInt16.self))
        case UInt8(ascii: "i"): return .int32(try integer(Int32.self))
        case UInt8(ascii: "u"): return .uint32(try integer(UInt32.self))
        case UInt8(ascii: "x"): return .int64(try integer(Int64.self))
        case UInt8(ascii: "t"): return .uint64(try integer(UInt64.self))
        case UInt8(ascii: "d"): return .double(Double(bitPattern: try integer(UInt64.self)))
        case UInt8(ascii: "s"): return .string(try text())
        case UInt8(ascii: "h"): return .unixDescriptor(try integer(UInt32.self))
        case UInt8(ascii: "o"): return .objectPath(try text())
        case UInt8(ascii: "g"): return .signature(try signatureText())
        case UInt8(ascii: "v"):
            let inner = Array(try signatureText().utf8)
            var innerIndex = 0
            let value = try read(inner, &innerIndex, depth: depth + 1)
            guard innerIndex == inner.count else { throw DBusError.malformed("a variant of more than one type") }
            return .variant(value)
        case UInt8(ascii: "a"):
            let elementEnd = try Self.end(of: codes, from: index, depth: depth)
            let element = Array(codes[index..<elementEnd])
            let length = Int(try integer(UInt32.self))
            guard length <= 64 << 20 else { throw DBusError.malformed("an array of \(length) bytes") }
            try skip(to: alignment(of: element.first ?? 0))
            let stop = offset + length
            guard stop <= bytes.count else { throw DBusError.malformed("an array past the end") }
            var values: [DBusValue] = []
            while offset < stop {
                var elementIndex = 0
                values.append(try read(element, &elementIndex, depth: depth + 1))
            }
            guard offset == stop else { throw DBusError.malformed("an array whose length is wrong") }
            index = elementEnd
            return .array(element: String(decoding: element, as: UTF8.self), values)
        case UInt8(ascii: "("):
            try skip(to: 8)
            var fields: [DBusValue] = []
            while index < codes.count, codes[index] != UInt8(ascii: ")") {
                fields.append(try read(codes, &index, depth: depth + 1))
            }
            guard index < codes.count else { throw DBusError.malformed("an unclosed structure") }
            index += 1
            return .structure(fields)
        case UInt8(ascii: "{"):
            try skip(to: 8)
            let key = try read(codes, &index, depth: depth + 1)
            let value = try read(codes, &index, depth: depth + 1)
            guard index < codes.count, codes[index] == UInt8(ascii: "}") else {
                throw DBusError.malformed("a dictionary entry of more than two")
            }
            index += 1
            return .dictEntry(key, value)
        default:
            throw DBusError.malformed("the type code \(code)")
        }
    }
}

/// One message: a call, a reply, an error or a signal.
struct DBusMessage: Equatable, Sendable {
    enum Kind: UInt8, Sendable {
        case call = 1
        case reply = 2
        case error = 3
        case signal = 4
    }

    /// The caller expects no reply.
    static let noReplyExpected: UInt8 = 0x1
    /// The bus is not to start the service the call goes to (task 433).
    static let noAutoStart: UInt8 = 0x2
    /// The largest message read: twice what Secret Service sends for a
    /// whole collection, far under the spec's 128 MiB.
    static let largest = 16 << 20

    var kind: Kind
    var flags: UInt8 = 0
    var serial: UInt32 = 0
    var path: String?
    var interface: String?
    var member: String?
    var errorName: String?
    var replySerial: UInt32?
    var destination: String?
    var sender: String?
    var body: [DBusValue] = []
    /// The descriptors that came with the message, or go with it: the
    /// receiver's to close.
    var descriptors: [Int32] = []
    /// How many descriptors the header (`UNIX_FDS`) says came with the
    /// message; the connection gives it as many of those the socket passed.
    var descriptorCount: UInt32 = 0

    static func call(
        destination: String, path: String, interface: String, member: String, body: [DBusValue] = []
    ) -> DBusMessage {
        DBusMessage(
            kind: .call, path: path, interface: interface, member: member, destination: destination, body: body)
    }

    func encoded(serial: UInt32) throws -> [UInt8] {
        var bodyWriter = DBusWriter()
        for value in body { try bodyWriter.write(value) }
        let signature = body.map(\.signature).joined()

        var fields: [DBusValue] = []
        func field(_ code: UInt8, _ value: DBusValue?) {
            if let value { fields.append(.structure([.byte(code), .variant(value)])) }
        }
        field(1, path.map(DBusValue.objectPath))
        field(2, interface.map(DBusValue.string))
        field(3, member.map(DBusValue.string))
        field(4, errorName.map(DBusValue.string))
        field(5, replySerial.map(DBusValue.uint32))
        field(6, destination.map(DBusValue.string))
        field(7, sender.map(DBusValue.string))
        field(8, signature.isEmpty ? nil : .signature(signature))
        field(9, descriptors.isEmpty ? nil : .uint32(UInt32(descriptors.count)))

        var writer = DBusWriter()
        try writer.write(.byte(UInt8(ascii: "l")))
        try writer.write(.byte(kind.rawValue))
        try writer.write(.byte(flags))
        try writer.write(.byte(1))
        try writer.write(.uint32(UInt32(bodyWriter.bytes.count)))
        try writer.write(.uint32(serial))
        try writer.write(.array(element: "(yv)", fields))
        writer.pad(to: 8)
        return writer.bytes + bodyWriter.bytes
    }

    /// How long the message that starts with `prefix` is, once its first
    /// sixteen bytes are in; nothing before.
    static func length(ofFrameStarting prefix: ArraySlice<UInt8>) throws -> Int? {
        guard prefix.count >= 16 else { return nil }
        let head = Array(prefix.prefix(16))
        guard head[0] == UInt8(ascii: "l") || head[0] == UInt8(ascii: "B") else {
            throw DBusError.malformed("the byte order \(head[0])")
        }
        var reader = DBusReader(head, littleEndian: head[0] == UInt8(ascii: "l"))
        _ = try reader.integer(UInt32.self)
        let bodyLength = Int(try reader.integer(UInt32.self))
        _ = try reader.integer(UInt32.self)
        let fieldsLength = Int(try reader.integer(UInt32.self))
        let headerEnd = (16 + fieldsLength + 7) / 8 * 8
        let total = headerEnd + bodyLength
        guard bodyLength <= largest, fieldsLength <= largest, total <= largest else {
            throw DBusError.malformed("a message of \(total) bytes")
        }
        return total
    }

    static func decode(_ bytes: [UInt8]) throws -> DBusMessage {
        guard let first = bytes.first else { throw DBusError.malformed("an empty message") }
        let little = first == UInt8(ascii: "l")
        var reader = DBusReader(bytes, littleEndian: little)
        let head = try reader.read(signature: "yyyyuua(yv)")
        guard case let .byte(rawKind) = head[1], let kind = Kind(rawValue: rawKind),
              case let .byte(flags) = head[2], case let .uint32(bodyLength) = head[4],
              case let .uint32(serial) = head[5], let fields = head[6].elements
        else { throw DBusError.malformed("the header") }
        var message = DBusMessage(kind: kind, flags: flags, serial: serial)
        var signature = ""
        for entry in fields {
            guard let parts = entry.elements, parts.count == 2, case let .byte(code) = parts[0] else { continue }
            let value = parts[1]
            switch code {
            case 1: message.path = value.string
            case 2: message.interface = value.string
            case 3: message.member = value.string
            case 4: message.errorName = value.string
            case 5: message.replySerial = value.uint32
            case 6: message.destination = value.string
            case 7: message.sender = value.string
            case 8: signature = value.string ?? ""
            case 9: message.descriptorCount = value.uint32 ?? 0
            default: continue
            }
        }
        try reader.skip(to: 8)
        let bodyStart = reader.offset
        guard bodyStart + Int(bodyLength) == bytes.count else { throw DBusError.malformed("the body's length") }
        var bodyReader = DBusReader(Array(bytes[bodyStart...]), littleEndian: little)
        message.body = try bodyReader.read(signature: signature)
        guard bodyReader.atEnd else { throw DBusError.malformed("bytes after the body") }
        return message
    }
}
#endif
