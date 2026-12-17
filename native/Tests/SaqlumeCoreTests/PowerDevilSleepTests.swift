#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// Sleep held at PowerDevil (task 109), against a bus the case plays.
final class PowerDevilSleepTests: XCTestCase {
    /// PowerDevil as the stub plays it: a cookie per inhibition, counted
    /// from `first`, or a refusal when it is not on the bus.
    private final class PowerDevil: @unchecked Sendable {
        private let lock = NSLock()
        private var next: UInt32
        var present = true
        init(first: UInt32 = 40) { next = first }

        func answer(_ message: DBusMessage) -> [DBusMessage] {
            lock.withLock {
                guard present else {
                    return [DBusMessage(
                        kind: .error, errorName: "org.freedesktop.DBus.Error.ServiceUnknown",
                        body: [.string("The name is not activatable")])]
                }
                switch message.member {
                case "AddInhibition":
                    next += 1
                    return [DBusMessage(kind: .reply, body: [.uint32(next)])]
                default:
                    return [DBusMessage(kind: .reply)]
                }
            }
        }

        func setPresent(_ value: Bool) { lock.withLock { present = value } }
    }

    private final class Buses: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [StubDBus] = []
        let devil: PowerDevil
        init(_ devil: PowerDevil) { self.devil = devil }

        func connect() throws -> DBusConnection {
            let bus = StubDBus { [devil] in devil.answer($0) }
            lock.withLock { made.append(bus) }
            return try DBusConnection(descriptor: bus.client, uid: 1000)
        }

        var all: [StubDBus] { lock.withLock { made } }
        var calls: [DBusMessage] {
            all.flatMap(\.messages).filter { $0.destination == PowerDevilInhibitions.service }
        }
    }

    private func eventually(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    func testAHoldIsAnInhibitionAndALetGoReleasesIt() throws {
        let buses = Buses(PowerDevil())
        let controller = SleepController(assertions: PowerDevilInhibitions(connect: { try buses.connect() }))

        let held = try controller.apply(intent: SleepIntent(holdIdle: true, holdLid: false, lidRefusal: .notEnabled))
        XCTAssertTrue(held.isPreventingSystemSleep)
        XCTAssertNil(held.lastError)
        let add = try XCTUnwrap(buses.calls.first)
        XCTAssertEqual(add.member, "AddInhibition")
        XCTAssertEqual(add.path, PowerDevilInhibitions.path)
        XCTAssertEqual(add.body, [.uint32(1), .string("Saqlume"), .string(SleepController.assertionReason)])

        let free = try controller.apply(intent: SleepIntent(holdIdle: false, holdLid: false, lidRefusal: .notEnabled))
        XCTAssertFalse(free.isPreventingSystemSleep)
        XCTAssertEqual(buses.calls.last?.member, "ReleaseInhibition")
        XCTAssertEqual(buses.calls.last?.body, [.uint32(41)])
    }

    /// No PowerDevil (another desktop, or it is not running): the helper
    /// says it cannot hold sleep and goes on, and asks again next cycle.
    func testNoPowerDevilIsSaidAndAskedAgain() throws {
        let devil = PowerDevil()
        devil.setPresent(false)
        let buses = Buses(devil)
        let controller = SleepController(assertions: PowerDevilInhibitions(connect: { try buses.connect() }))
        let intent = SleepIntent(holdIdle: true, holdLid: false, lidRefusal: .notEnabled)

        XCTAssertThrowsError(try controller.apply(intent: intent)) { error in
            XCTAssertTrue(error.localizedDescription.contains("PowerDevil"), error.localizedDescription)
        }
        devil.setPresent(true)
        XCTAssertTrue(try controller.apply(intent: intent).isPreventingSystemSleep)
    }

    /// PowerDevil restarted and forgot its cookies: the hold is asked for
    /// again of the new one.
    func testARestartedPowerDevilIsAskedAgain() throws {
        let buses = Buses(PowerDevil())
        let inhibitions = PowerDevilInhibitions(connect: { try buses.connect() })
        _ = try inhibitions.create(kind: .idle, reason: "agents")
        XCTAssertEqual(inhibitions.cookies, [41])

        let bus = try XCTUnwrap(buses.all.first)
        func owner(_ old: String, _ new: String) -> DBusMessage {
            DBusMessage(
                kind: .signal, path: "/org/freedesktop/DBus", interface: "org.freedesktop.DBus",
                member: "NameOwnerChanged", body: [.string(PowerDevilInhibitions.service), .string(old), .string(new)])
        }
        bus.write(owner(":1.5", ""))
        XCTAssertTrue(eventually { inhibitions.cookies == [nil] })
        bus.write(owner("", ":1.6"))
        XCTAssertTrue(eventually { inhibitions.cookies == [42] })
        XCTAssertEqual(buses.calls.filter { $0.member == "AddInhibition" }.count, 2)
    }

    /// The bus connection broke: PowerDevil let go of the hold with it, and
    /// a new connection takes it again.
    func testABrokenConnectionTakesTheHoldAgain() throws {
        let buses = Buses(PowerDevil())
        let inhibitions = PowerDevilInhibitions(connect: { try buses.connect() }, retry: 0.1)
        _ = try inhibitions.create(kind: .idle, reason: "agents")

        buses.all.first?.hangUp()

        XCTAssertTrue(eventually { buses.all.count == 2 && inhibitions.cookies == [42] })
        XCTAssertEqual(buses.all.last?.messages.filter { $0.member == "AddInhibition" }.count, 1)
    }

    /// No lid is read on Linux yet (task 113), and none is taken for shut:
    /// the sleep cycle reads «unknown» as shut, and every sample said so and
    /// silenced the battery rule. To presence the lid stays unknown.
    func testNoLidReadIsNoLidShut() {
        let clamshell = SystemServices.clamshellState()
        XCTAssertEqual(clamshell.isClosed(), false)
        XCTAssertNil(SystemServices.presenceFacts(clamshell: clamshell).read(onWallPower: nil).lidClosed)
    }

    /// The stand's own Plasma, when someone is logged in to it: a hold is
    /// taken and let go.
    func testTheRealPowerDevilTakesAndLetsGo() throws {
        let inhibitions = PowerDevilInhibitions()
        let handle: UInt32
        do {
            handle = try inhibitions.create(kind: .idle, reason: "Saqlume test, released at once")
        } catch is PowerDevilInhibitions.Unavailable {
            throw XCTSkip("no PowerDevil on this machine's session bus")
        }
        XCTAssertNotNil(inhibitions.cookies.first ?? nil)
        try inhibitions.release(id: handle)
        XCTAssertEqual(inhibitions.cookies, [])
    }
}
#endif
