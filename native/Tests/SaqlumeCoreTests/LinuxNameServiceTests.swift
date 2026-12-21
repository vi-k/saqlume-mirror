#if os(Linux)
import Foundation
import XCTest

@testable import SaqlumeCore

/// The name servers of systemd-resolved over the system bus (task 433),
/// against a bus a case plays itself and against the stand's own.
final class LinuxNameServiceTests: XCTestCase {
    private static func server(link: Int32, family: Int32, _ bytes: [UInt8]) -> DBusValue {
        .structure([.int32(link), .int32(family), .bytes(bytes)])
    }

    private static func dns(_ servers: [DBusValue]) -> DBusMessage {
        DBusMessage(kind: .reply, body: [.variant(.array(element: "(iiay)", servers))])
    }

    // MARK: - The reply

    func testAServerOfALinkOrTheGlobalOnesIsAServer() {
        XCTAssertEqual(LinuxNameService.servers(in: Self.dns([Self.server(link: 2, family: 2, [192, 168, 150, 1])])), true)
        XCTAssertEqual(LinuxNameService.servers(in: Self.dns([Self.server(link: 0, family: 2, [1, 1, 1, 1])])), true)
        XCTAssertEqual(
            LinuxNameService.servers(in: Self.dns([Self.server(link: 3, family: 10, [UInt8](repeating: 1, count: 16))])),
            true)
    }

    func testNoServerIsNone() {
        XCTAssertEqual(LinuxNameService.servers(in: Self.dns([])), false)
        // An address of the wrong length is no server.
        XCTAssertEqual(LinuxNameService.servers(in: Self.dns([Self.server(link: 2, family: 2, [192, 168, 1])])), false)
        XCTAssertEqual(LinuxNameService.servers(in: Self.dns([Self.server(link: 2, family: 10, [1, 2, 3, 4])])), false)
    }

    func testAnotherShapeIsNoAnswer() {
        XCTAssertNil(LinuxNameService.servers(in: DBusMessage(kind: .reply, body: [.variant(.string("192.168.1.1"))])))
        XCTAssertNil(LinuxNameService.servers(in: DBusMessage(kind: .reply, body: [])))
        XCTAssertNil(LinuxNameService.servers(
            in: DBusMessage(kind: .reply, body: [.variant(.array(element: "(iay)", []))])))
    }

    // MARK: - The bus

    /// Buses a case plays, one per connection the service opens.
    private final class Buses: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [StubDBus] = []
        private var connections: [DBusConnection] = []
        let answer: @Sendable (DBusMessage) -> [DBusMessage]

        init(answer: @escaping @Sendable (DBusMessage) -> [DBusMessage]) { self.answer = answer }

        func connect() throws -> DBusConnection {
            let bus = StubDBus(answer: answer)
            let connection = try DBusConnection(descriptor: bus.client, uid: 1000)
            lock.withLock {
                made.append(bus)
                connections.append(connection)
            }
            return connection
        }

        var buses: [StubDBus] { lock.withLock { made } }
        var opened: [DBusConnection] { lock.withLock { connections } }
    }

    private func service(_ buses: Buses, resolvConf: String? = nil) -> LinuxNameService {
        LinuxNameService(connect: { try buses.connect() }, resolvConf: { resolvConf })
    }

    private static func isGet(_ message: DBusMessage) -> Bool { message.member == "Get" }

    func testResolvedIsAskedWithoutStartingIt() throws {
        let buses = Buses { Self.isGet($0) ? [Self.dns([Self.server(link: 2, family: 2, [10, 0, 0, 1])])] : [] }
        let names = service(buses)

        XCTAssertEqual(names.hasNameService(), true)
        let get = try XCTUnwrap(buses.buses.first?.messages.first(where: Self.isGet))
        XCTAssertEqual(get.destination, "org.freedesktop.resolve1")
        XCTAssertEqual(get.path, "/org/freedesktop/resolve1")
        XCTAssertEqual(get.interface, "org.freedesktop.DBus.Properties")
        XCTAssertEqual(get.body, [.string("org.freedesktop.resolve1.Manager"), .string("DNS")])
        XCTAssertEqual(get.flags & DBusMessage.noAutoStart, DBusMessage.noAutoStart)
    }

    func testResolvedWithNoServerIsNone() {
        let buses = Buses { Self.isGet($0) ? [Self.dns([])] : [] }
        // Its word stands over the file's.
        XCTAssertEqual(service(buses, resolvConf: "nameserver 1.1.1.1").hasNameService(), false)
    }

    /// No resolved on this bus: every cycle hears so, on one connection.
    func testAnErrorReplyGoesToTheFileAndKeepsTheConnection() {
        let buses = Buses {
            Self.isGet($0)
                ? [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.ServiceUnknown")] : []
        }
        let names = service(buses, resolvConf: "nameserver 192.168.1.1\n")

        XCTAssertEqual(names.hasNameService(), true)
        XCTAssertEqual(names.hasNameService(), true)
        XCTAssertEqual(buses.opened.count, 1)
        XCTAssertFalse(buses.opened[0].isClosed)
    }

    /// resolved holds the file and its bus said nothing: the stub is no «none».
    func testAStubFileAfterAnErrorIsUnknown() {
        let buses = Buses {
            Self.isGet($0)
                ? [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.ServiceUnknown")] : []
        }
        XCTAssertNil(service(buses, resolvConf: "nameserver 127.0.0.53\n").hasNameService())
    }

    /// A stuck resolved: the cycle waits a second, not five, and the
    /// connection is shut, its reader gone, before the next one is made.
    func testATimeoutShutsTheConnectionAndTheNextCycleMakesANewOne() {
        let buses = Buses { _ in [] }
        let names = service(buses, resolvConf: "nameserver 127.0.0.53\n")

        let started = Date()
        XCTAssertNil(names.hasNameService())
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
        let first = buses.opened[0]
        let ended = expectation(description: "the first connection ended")
        first.onClose { ended.fulfill() }
        wait(for: [ended], timeout: 5)
        XCTAssertTrue(first.isClosed)

        XCTAssertNil(names.hasNameService())
        XCTAssertEqual(buses.opened.count, 2)
    }

    func testAnswerInAnotherShapeShutsTheConnection() {
        let buses = Buses { Self.isGet($0) ? [DBusMessage(kind: .reply, body: [.variant(.string("x"))])] : [] }
        let names = service(buses, resolvConf: "# Generated by NetworkManager\n")

        XCTAssertEqual(names.hasNameService(), false)
        let ended = expectation(description: "ended")
        buses.opened[0].onClose { ended.fulfill() }
        wait(for: [ended], timeout: 5)
    }

    func testABusThatWentAwayIsMadeAgain() {
        let buses = Buses { Self.isGet($0) ? [Self.dns([Self.server(link: 2, family: 2, [10, 0, 0, 1])])] : [] }
        let names = service(buses)
        XCTAssertEqual(names.hasNameService(), true)
        let ended = expectation(description: "ended")
        buses.opened[0].onClose { ended.fulfill() }
        buses.buses[0].hangUp()
        wait(for: [ended], timeout: 5)

        XCTAssertEqual(names.hasNameService(), true)
        XCTAssertEqual(buses.opened.count, 2)
    }

    func testNoBusAtAllGoesToTheFile() {
        let names = LinuxNameService(connect: { throw DBusError.noBus }, resolvConf: { "nameserver 9.9.9.9" })
        XCTAssertEqual(names.hasNameService(), true)
    }

    // MARK: - The real bus

    /// The stand's resolved answers; a machine without one is skipped.
    func testTheSystemBusResolvedAnswers() throws {
        let connection: DBusConnection
        do {
            connection = try DBusConnection.system()
        } catch DBusError.noBus {
            throw XCTSkip("no system bus")
        }
        defer { connection.close() }
        var message = DBusMessage.call(
            destination: "org.freedesktop.resolve1", path: "/org/freedesktop/resolve1",
            interface: "org.freedesktop.DBus.Properties", member: "Get",
            body: [.string("org.freedesktop.resolve1.Manager"), .string("DNS")])
        message.flags |= DBusMessage.noAutoStart
        let reply: DBusMessage
        do {
            reply = try connection.call(message)
        } catch DBusError.remote {
            throw XCTSkip("no systemd-resolved on this machine")
        }
        XCTAssertNotNil(LinuxNameService.servers(in: reply), "the reply of a real resolved reads as servers or none")
    }
}
#endif
