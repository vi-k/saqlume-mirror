#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The session bus client (task 109), against a bus a case plays itself
/// over a socket pair, and against the stand's real bus.
final class DBusClientTests: XCTestCase {
    // MARK: - The wire

    func testAMessageReadsBackAsItWasWritten() throws {
        var message = DBusMessage.call(
            destination: "org.freedesktop.secrets", path: "/org/freedesktop/secrets",
            interface: "org.freedesktop.Secret.Service", member: "SearchItems",
            body: [
                .dictionary([("xdg:schema", .string("com.saqlume.Saqlume.Secret"))], value: "s"),
                .structure([.objectPath("/s/1"), .bytes([]), .bytes([1, 2, 3]), .string("text/plain")]),
                .array(element: "o", [.objectPath("/a"), .objectPath("/b")]),
                .dictionary([("Label", .variant(.string("Saqlume"))), ("Locked", .variant(.boolean(true)))]),
                .variant(.variant(.uint64(1 << 40))),
                .byte(7), .int16(-2), .uint16(3), .int32(-4), .int64(-5), .double(1.5), .signature("a{sv}"),
            ])
        message.flags = 0
        let bytes = try message.encoded(serial: 42)

        XCTAssertEqual(try DBusMessage.length(ofFrameStarting: bytes[...]), bytes.count)
        var decoded = try DBusMessage.decode(bytes)
        XCTAssertEqual(decoded.serial, 42)
        decoded.serial = 0
        XCTAssertEqual(decoded, message)
    }

    /// `ay` after a byte: the array's length aligns to four, its bytes do
    /// not; a structure aligns to eight.
    func testValuesAreAlignedAsTheSpecificationSays() throws {
        var writer = DBusWriter()
        try writer.write(.byte(1))
        try writer.write(.bytes([9, 9]))
        try writer.write(.structure([.byte(5)]))
        XCTAssertEqual(writer.bytes, [1, 0, 0, 0, 2, 0, 0, 0, 9, 9, 0, 0, 0, 0, 0, 0, 5])
    }

    func testABigEndianBodyIsRead() throws {
        var reader = DBusReader([0, 0, 0, 3, 0x61, 0x62, 0x63, 0, 0, 0, 0, 7], littleEndian: false)
        XCTAssertEqual(try reader.read(signature: "su"), [.string("abc"), .uint32(7)])
    }

    func testABrokenMessageIsRefusedNotTrusted() {
        XCTAssertThrowsError(try DBusMessage.length(ofFrameStarting: [UInt8](repeating: 0x5A, count: 16)[...]))
        var huge = DBusWriter()
        try? huge.write(.byte(UInt8(ascii: "l")))
        try? huge.write(.byte(2))
        try? huge.write(.byte(0))
        try? huge.write(.byte(1))
        try? huge.write(.uint32(UInt32.max))
        try? huge.write(.uint32(1))
        try? huge.write(.uint32(0))
        XCTAssertThrowsError(try DBusMessage.length(ofFrameStarting: huge.bytes[...]))
        var deep = DBusReader([UInt8](repeating: 0, count: 8), littleEndian: true)
        XCTAssertThrowsError(try deep.read(signature: String(repeating: "a", count: 100) + "y"))
    }

    func testAnAddressGivesItsSocket() {
        XCTAssertEqual(
            DBusAddress.unixPaths("unix:path=/run/user/1000/bus,guid=abc;tcp:host=x"),
            [.path("/run/user/1000/bus")])
        XCTAssertEqual(DBusAddress.unixPaths("unix:abstract=/tmp/dbus-%41b"), [.abstract("/tmp/dbus-Ab")])
        XCTAssertEqual(DBusAddress.unixPaths(""), [])
    }

    // MARK: - A bus played by the case

    func testTheConnectionSaysWhoItIsAndHello() throws {
        let bus = StubDBus { _ in [] }
        let connection = try DBusConnection(descriptor: bus.client, uid: 1000)
        defer { connection.close() }

        XCTAssertEqual(bus.authentication, "\0AUTH EXTERNAL 31303030")
        XCTAssertEqual(connection.uniqueName, ":1.42")
        XCTAssertEqual(bus.messages.first?.member, "Hello")
        XCTAssertEqual(bus.messages.first?.destination, "org.freedesktop.DBus")
    }

    func testACallGetsItsReplyAndAnErrorIsThrown() throws {
        let bus = StubDBus { message in
            message.member == "Fail"
                ? [DBusMessage(kind: .error, errorName: "org.example.Nope", body: [.string("no, not that")])]
                : [DBusMessage(kind: .reply, body: [.uint32(7), .string(message.member ?? "")])]
        }
        let connection = try DBusConnection(descriptor: bus.client, uid: 1000)
        defer { connection.close() }

        let reply = try connection.call(.call(destination: "org.example", path: "/", interface: "org.example.I", member: "Add"))
        XCTAssertEqual(reply.body, [.uint32(7), .string("Add")])
        XCTAssertThrowsError(
            try connection.call(.call(destination: "org.example", path: "/", interface: "org.example.I", member: "Fail"))
        ) { error in
            XCTAssertEqual(error as? DBusError, .remote(name: "org.example.Nope", message: "no, not that"))
        }
    }

    func testACallNobodyAnswersRunsOutOfTime() throws {
        let bus = StubDBus { _ in [] }
        let connection = try DBusConnection(descriptor: bus.client, uid: 1000)
        defer { connection.close() }
        let started = Date()
        XCTAssertThrowsError(
            try connection.call(.call(destination: "a.b", path: "/", interface: "a.b", member: "Wait"), timeout: 0.3)
        ) { XCTAssertEqual($0 as? DBusError, .timedOut) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    func testASignalReachesTheSubscriberWhoseRuleItMatches() throws {
        let bus = StubDBus { _ in [] }
        let connection = try DBusConnection(descriptor: bus.client, uid: 1000)
        defer { connection.close() }
        let heard = expectation(description: "the owner changed")
        let rule = DBusMatch(
            sender: "org.freedesktop.DBus", interface: "org.freedesktop.DBus", member: "NameOwnerChanged",
            firstArgument: "org.kde.Solid.PowerManagement.PolicyAgent")
        try connection.subscribe(rule) { message in
            XCTAssertEqual(message.body.last, .string(":1.9"))
            heard.fulfill()
        }
        XCTAssertTrue(bus.messages.contains { $0.member == "AddMatch" && $0.body == [.string(rule.text)] })

        func changed(_ name: String) -> DBusMessage {
            DBusMessage(
                kind: .signal, path: "/org/freedesktop/DBus", interface: "org.freedesktop.DBus",
                member: "NameOwnerChanged", body: [.string(name), .string(""), .string(":1.9")])
        }
        bus.write(changed("org.other"))
        bus.write(changed("org.kde.Solid.PowerManagement.PolicyAgent"))
        wait(for: [heard], timeout: 5)
    }

    /// The bus went away with half a message sent: the call waiting fails
    /// at once, and whoever keeps state on the connection is told.
    func testABusThatGoesMidMessageFailsTheWaitingCall() throws {
        let bus = StubDBus { _ in [] }
        let connection = try DBusConnection(descriptor: bus.client, uid: 1000)
        let closed = expectation(description: "closed")
        connection.onClose { closed.fulfill() }
        let half = try DBusMessage(kind: .reply, replySerial: 2, body: [.string("cut")]).encoded(serial: 5)
        let started = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            bus.write(Array(half.prefix(half.count / 2)))
            bus.hangUp()
        }

        XCTAssertThrowsError(
            try connection.call(.call(destination: "a.b", path: "/", interface: "a.b", member: "Wait"), timeout: 10)
        ) { XCTAssertEqual($0 as? DBusError, .disconnected) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        wait(for: [closed], timeout: 5)
        XCTAssertTrue(connection.isClosed)
        XCTAssertThrowsError(try connection.call(.call(destination: "a.b", path: "/", interface: "a.b", member: "X")))
    }

    /// An ended connection keeps its descriptor till it goes: its number
    /// is not handed to the next socket and then shut down by `close()`.
    /// It was, and every new bus connection of the PowerDevil client broke
    /// the moment it was made.
    func testAnEndedConnectionLeavesTheNextSocketAlone() throws {
        let bus = StubDBus { _ in [] }
        var connection: DBusConnection? = try DBusConnection(descriptor: bus.client, uid: 1000)
        let closed = expectation(description: "closed")
        connection?.onClose { closed.fulfill() }
        bus.hangUp()
        wait(for: [closed], timeout: 5)

        var pair: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        defer { pair.forEach { _ = close($0) } }
        XCTAssertFalse(pair.contains(bus.client), "the ended connection's number was free")
        connection?.close()
        connection = nil

        var byte: UInt8 = 7
        XCTAssertEqual(write(pair[0], &byte, 1), 1)
        byte = 0
        XCTAssertEqual(read(pair[1], &byte, 1), 1)
        XCTAssertEqual(byte, 7)
    }

    func testARefusedHandshakeIsSaid() throws {
        var pair: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        defer { close(pair[1]) }
        let refusal = Array("REJECTED EXTERNAL\r\n".utf8)
        _ = refusal.withUnsafeBytes { write(pair[1], $0.baseAddress, $0.count) }
        XCTAssertThrowsError(try DBusConnection(descriptor: pair[0], uid: 1000)) {
            XCTAssertEqual($0 as? DBusError, .authenticationRefused("REJECTED EXTERNAL"))
        }
    }

    // MARK: - The real bus

    func testTheSessionBusAnswersPingAndNamesItsOwner() throws {
        let connection: DBusConnection
        do {
            connection = try DBusConnection.session()
        } catch DBusError.noBus {
            throw XCTSkip("no session bus for this user: nobody is logged in")
        }
        defer { connection.close() }
        XCTAssertTrue(connection.uniqueName.hasPrefix(":"))
        _ = try connection.call(.call(
            destination: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
            interface: "org.freedesktop.DBus.Peer", member: "Ping"))
        let owner = try connection.call(.call(
            destination: "org.freedesktop.DBus", path: "/org/freedesktop/DBus",
            interface: "org.freedesktop.DBus", member: "GetNameOwner", body: [.string(connection.uniqueName)]))
        XCTAssertEqual(owner.body.first?.string, connection.uniqueName)
    }
}
#endif
