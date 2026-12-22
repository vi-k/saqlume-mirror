#if os(Linux)
import Foundation
import XCTest
@testable import SaqlumeCore

/// The owner's session as logind tells it (task 397), against a bus the
/// case plays: the user, its graphical session, and that session's lock
/// and activity.
final class LogindSessionTests: XCTestCase {
    private func logind(
        display: (String, String)? = ("2", "/org/freedesktop/login1/session/_32"),
        session: [(String, DBusValue)]? = [("LockedHint", .boolean(false)), ("Active", .boolean(true))]
    ) -> (StubDBus, LogindSession) {
        let bus = StubDBus { message in
            switch message.member {
            case "GetUser":
                return [DBusMessage(kind: .reply, body: [.objectPath("/org/freedesktop/login1/user/_1000")])]
            case "Get":
                guard let display else {
                    return [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.UnknownObject")]
                }
                return [DBusMessage(kind: .reply, body: [
                    .variant(.structure([.string(display.0), .objectPath(display.1)])),
                ])]
            case "GetAll":
                guard let session else {
                    return [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.UnknownObject")]
                }
                return [DBusMessage(kind: .reply, body: [.dictionary(session.map { ($0.0, .variant($0.1)) })])]
            default:
                return []
            }
        }
        let shared = SharedDBusConnection { try DBusConnection(descriptor: bus.client, uid: 1000) }
        return (bus, LogindSession(bus: shared, uid: 1000))
    }

    func testTheGraphicalSessionsLockAndActivityAreRead() {
        let (bus, here) = logind()
        XCTAssertEqual(here.read()?.locked, false)
        XCTAssertEqual(here.read()?.active, true)
        let asked = bus.messages.filter { $0.destination == "org.freedesktop.login1" }
        XCTAssertEqual(asked.first?.member, "GetUser")
        XCTAssertEqual(asked.first?.body, [.uint32(1000)])
        XCTAssertTrue(asked.contains { $0.member == "GetAll" && $0.path == "/org/freedesktop/login1/session/_32" })

        let (_, locked) = logind(session: [("LockedHint", .boolean(true)), ("Active", .boolean(true))])
        XCTAssertEqual(SessionPresence(dictionary: locked.dictionary()).locked, true)
        XCTAssertEqual(
            Presence.decide(PresenceFacts(
                locked: SessionPresence(dictionary: locked.dictionary()).locked, onConsole: true,
                lidClosed: false, externalDisplay: false, idleSeconds: nil, threshold: nil)).why,
            .locked)

        let (_, switched) = logind(session: [("LockedHint", .boolean(false)), ("Active", .boolean(false))])
        XCTAssertEqual(SessionPresence(dictionary: switched.dictionary()).onConsole, false)
    }

    /// No graphical session, a session that would not answer, or a half
    /// answer: both facts unknown, rather than a lock key missing read as
    /// «unlocked».
    func testWhatWouldNotReadIsUnknown() {
        for (_, reader) in [
            logind(display: ("", "/")),
            logind(display: nil),
            logind(session: nil),
            logind(session: [("Active", .boolean(true))]),
        ] {
            XCTAssertNil(reader.read())
            XCTAssertNil(reader.dictionary())
            XCTAssertEqual(SessionPresence(dictionary: reader.dictionary()), SessionPresence(dictionary: nil))
        }
    }

    /// The stand's own logind, when someone is logged in to it graphically.
    func testTheRealLogindAnswers() throws {
        guard let session = LogindSession().read() else { throw XCTSkip("no graphical session") }
        print("logind: locked \(session.locked), active \(session.active)")
    }
}
#endif
