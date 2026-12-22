#if os(Linux)
import Foundation
import XCTest
@testable import SaqlumeCore

/// The lid and the screens on Linux (task 113): UPower on a bus the case
/// plays, the DRM connectors in a folder it writes, and Plasma's «Turn Off
/// Screen».
final class LinuxLidTests: XCTestCase {
    private func upower(_ properties: [(String, DBusValue)]?) -> (StubDBus, SharedDBusConnection) {
        let bus = StubDBus { message in
            guard message.member == "GetAll" else { return [] }
            guard let properties else {
                return [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.ServiceUnknown")]
            }
            return [DBusMessage(kind: .reply, body: [.dictionary(properties.map { ($0.0, .variant($0.1)) })])]
        }
        return (bus, SharedDBusConnection { try DBusConnection(descriptor: bus.client, uid: 1000) })
    }

    func testTheLidIsReadFromUPower() throws {
        let (bus, shared) = upower([("LidIsPresent", .boolean(true)), ("LidIsClosed", .boolean(true))])
        let lid = LinuxClamshellState(bus: shared)
        XCTAssertEqual(lid.isClosed(), true)
        XCTAssertEqual(lid.isPresent(), true)
        let asked = bus.messages.first { $0.member == "GetAll" }
        XCTAssertEqual(asked?.destination, "org.freedesktop.UPower")
        XCTAssertEqual(asked?.body, [.string("org.freedesktop.UPower")])

        let (_, open) = upower([("LidIsPresent", .boolean(true)), ("LidIsClosed", .boolean(false))])
        XCTAssertEqual(LinuxClamshellState(bus: open).isClosed(), false)
    }

    /// A desktop: UPower says there is no lid, and whatever it says of
    /// one shut is nothing to go by.
    func testAMachineWithoutALidIsNeverShut() {
        let (_, shared) = upower([("LidIsPresent", .boolean(false)), ("LidIsClosed", .boolean(true))])
        let lid = LinuxClamshellState(bus: shared)
        XCTAssertEqual(lid.isClosed(), false)
        XCTAssertEqual(lid.isPresent(), false)
    }

    /// No UPower is no lid to read, which is not «unknown»: the sleep
    /// cycle reads «unknown» as shut and would silence the battery rule.
    func testNoUPowerIsNoLidButASilentOneIsUnknown() {
        let (_, gone) = upower(nil)
        XCTAssertEqual(LinuxClamshellState(bus: gone).isClosed(), false)
        XCTAssertEqual(LinuxClamshellState(bus: gone).isPresent(), false)

        let (_, half) = upower([("LidIsPresent", .boolean(true))])
        XCTAssertNil(LinuxClamshellState(bus: half).isClosed())
        XCTAssertNil(LinuxClamshellState(bus: half).isPresent())
    }

    /// A logind that answers nothing: the session unknown.
    private var noSession: LogindSession {
        let bus = StubDBus { _ in
            [DBusMessage(kind: .error, errorName: "org.freedesktop.DBus.Error.ServiceUnknown")]
        }
        addTeardownBlock { _ = bus }
        return LogindSession(bus: SharedDBusConnection { try DBusConnection(descriptor: bus.client, uid: 1000) }, uid: 1000)
    }

    private func drm(_ connectors: [String: (status: String, dpms: String)]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("drm-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("card0"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("renderD128"), withIntermediateDirectories: true)
        try "".write(to: root.appendingPathComponent("version"), atomically: true, encoding: .utf8)
        for (name, state) in connectors {
            let folder = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try (state.status + "\n").write(to: folder.appendingPathComponent("status"), atomically: true, encoding: .utf8)
            // «-» is a connector without the file.
            if state.dpms != "-" {
                try (state.dpms + "\n").write(to: folder.appendingPathComponent("dpms"), atomically: true, encoding: .utf8)
            }
        }
        return root
    }

    func testTheScreensAreTheConnectedConnectors() throws {
        let root = try drm([
            "card0-eDP-1": ("connected", "Off"),
            "card0-HDMI-A-1": ("disconnected", "Off"),
            "card1-DP-2": ("connected", "On"),
            "card0-LVDS-1": ("connected", "On"),
        ])
        let (_, shared) = upower(nil)
        let screens = try LinuxDisplaySleep(drm: root, session: shared).onlineDisplays()
        // In the folder's order: `card0-LVDS-1`, `card0-eDP-1`, `card1-DP-2`.
        XCTAssertEqual(screens.map(\.isBuiltIn), [true, true, false])
        XCTAssertEqual(screens.map(\.isAsleep), [false, true, false])
    }

    /// The stand's only screen: a virtual one is no laptop panel, and the
    /// closed-lid sleep of the screen leaves it alone, as it leaves an
    /// external one.
    func testAVirtualScreenIsNotBuiltIn() throws {
        let root = try drm(["card0-Virtual-1": ("connected", "On")])
        let (_, shared) = upower(nil)
        let screens = try LinuxDisplaySleep(drm: root, session: shared).onlineDisplays()
        XCTAssertEqual(screens.map(\.isBuiltIn), [false])
    }

    func testNoConnectorFolderIsAnError() {
        let (_, shared) = upower(nil)
        XCTAssertThrowsError(
            try LinuxDisplaySleep(drm: URL(fileURLWithPath: "/nonexistent-\(UUID())"), session: shared).onlineDisplays())
    }

    func testTheScreenIsPutToSleepByPlasmasShortcut() throws {
        let bus = StubDBus { message in
            message.member == "invokeShortcut" ? [DBusMessage(kind: .reply)] : []
        }
        let shared = SharedDBusConnection { try DBusConnection(descriptor: bus.client, uid: 1000) }
        try LinuxDisplaySleep(drm: URL(fileURLWithPath: "/"), session: shared).sleepDisplays()
        let asked = bus.messages.first { $0.member == "invokeShortcut" }
        XCTAssertEqual(asked?.destination, "org.kde.kglobalaccel")
        XCTAssertEqual(asked?.path, "/component/org_kde_powerdevil")
        XCTAssertEqual(asked?.interface, "org.kde.kglobalaccel.Component")
        XCTAssertEqual(asked?.body, [.string("Turn Off Screen")])
    }

    /// The stand's UPower and its virtual lid switch (`measure.md`): read
    /// without a right, «present» there.
    func testTheRealUPowerAnswers() throws {
        let lid = LinuxClamshellState()
        guard let present = lid.isPresent() else {
            return XCTFail("UPower did not answer")
        }
        if !present { throw XCTSkip("no lid on this machine") }
        XCTAssertNotNil(lid.isClosed())
    }

    /// Presence gets the lid and the screens (task 113): a shut lid with
    /// only the built-in screen is the owner away, as on the Mac; an outside
    /// screen, or a lid up, is not.
    func testAShutLidWithNoOutsideScreenIsTheOwnerAway() throws {
        let (_, shared) = upower(nil)
        let alone = try LinuxDisplaySleep(drm: drm(["card0-eDP-1": ("connected", "On")]), session: shared)
        let docked = try LinuxDisplaySleep(
            drm: drm(["card0-eDP-1": ("connected", "On"), "card0-HDMI-A-1": ("connected", "On")]),
            session: shared)
        let shut = FixtureClamshell(closed: true)

        let away = Presence.decide(linuxPresenceFacts(clamshell: shut, displays: alone, session: noSession).read(onWallPower: nil))
        XCTAssertEqual(away.away, true)
        XCTAssertEqual(away.why, .lid)
        XCTAssertEqual(
            Presence.decide(linuxPresenceFacts(clamshell: shut, displays: docked, session: noSession).read(onWallPower: nil)).away,
            false)
        XCTAssertEqual(
            Presence.decide(linuxPresenceFacts(clamshell: FixtureClamshell(closed: false), displays: alone, session: noSession)
                .read(onWallPower: nil)).away,
            false)
    }

    /// Linux idle (task 397): every connected screen turned off by the
    /// system; one on, or one whose state would not read, or none at all,
    /// is not «every screen off».
    func testScreensOffIsEveryConnectedScreenDark() throws {
        let (_, shared) = upower(nil)
        func off(_ connectors: [String: (status: String, dpms: String)]) throws -> Bool? {
            try LinuxDisplaySleep(drm: drm(connectors), session: shared).screensOff()
        }
        XCTAssertEqual(try off([
            "card0-eDP-1": ("connected", "Off"), "card0-HDMI-A-1": ("connected", "Standby"),
            "card0-DP-1": ("disconnected", "On"),
        ]), true)
        XCTAssertEqual(try off(["card0-eDP-1": ("connected", "Off"), "card0-HDMI-A-1": ("connected", "On")]), false)
        XCTAssertNil(try off(["card0-eDP-1": ("connected", "Off"), "card0-HDMI-A-1": ("connected", "-")]))
        XCTAssertNil(try off(["card0-DP-1": ("disconnected", "Off")]))
        XCTAssertNil(LinuxDisplaySleep(drm: URL(fileURLWithPath: "/nonexistent-drm"), session: shared).screensOff())

        let shut = FixtureClamshell(closed: false)
        let dark = try LinuxDisplaySleep(drm: drm(["card0-eDP-1": ("connected", "Off")]), session: shared)
        XCTAssertEqual(Presence.decide(linuxPresenceFacts(clamshell: shut, displays: dark, session: noSession).read(onWallPower: nil)).why, .idle)
    }
}
#endif
