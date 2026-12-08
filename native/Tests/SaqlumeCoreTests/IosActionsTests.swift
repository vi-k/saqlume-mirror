import Foundation
import XCTest
@testable import SaqlumeCore

/// What saqlume asks `usbmuxd` and what it will accept for an answer.
final class IosActionsTests: XCTestCase {
    private static let phone = UsbmuxDeviceEntry(
        id: 13, udid: "00008110-001600DE0E0B801E", link: .usb
    )

    /// A machine with no `usbmuxd` is not a breakage. It is the state of every
    /// Mac with nothing plugged in as far as the panel is concerned, and the
    /// failure has a name of its own so that nothing reads it as a fault.
    func testAMissingDaemonIsRefusedByName() {
        let actions = IosActions(socketPath: "/nonexistent/saqlume-usbmuxd")

        XCTAssertThrowsError(try actions.devices()) { error in
            XCTAssertEqual(error as? UsbmuxConversationFailure, .noService)
        }
    }

    func testTheListingCarriesTheUdidAndWhereTheDeviceIsAttached() throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([Self.phone])])
        defer { usbmux.stop() }

        let listed = try IosActions(socketPath: usbmux.path).devices()

        XCTAssertEqual(listed, [Self.phone])
    }

    /// `usbmuxd` lists connections; the panel draws devices. A phone with Wi-Fi
    /// sync on and the cable in is two of the first and one of the second, and
    /// it is the cable that is kept: it is the live half, and the row turns to
    /// Wi-Fi by itself when the cable goes.
    func testAPhoneOnTheCableAndOnWifiAtOnceIsOneDevice() throws {
        let overWifi = UsbmuxDeviceEntry(id: 14, udid: Self.phone.udid, link: .network)
        let usbmux = try UsbmuxDouble(answers: [.devices([overWifi, Self.phone])])
        defer { usbmux.stop() }

        let listed = try IosActions(socketPath: usbmux.path).devices()

        XCTAssertEqual(listed, [Self.phone])
    }

    /// A device that went away between the listing and the question is refused
    /// by `usbmuxd` itself, and that refusal travels with its own number.
    func testAClosedChannelIsRefusedWithTheDaemonsOwnNumber() throws {
        let usbmux = try UsbmuxDouble(answers: [.connectRefused(2)])
        defer { usbmux.stop() }

        XCTAssertThrowsError(
            try IosActions(socketPath: usbmux.path).details(onDevice: 13)
        ) { error in
            XCTAssertEqual(error as? UsbmuxConversationFailure, .refused(2))
        }
    }

    /// A device names itself, so the name can hold spaces, brackets and any
    /// alphabet at all — everything a serial cannot. What it cannot hold is a
    /// second line: a row has one, and half a name drawn is worse than a UDID.
    func testANameWithASecondLineInItIsNotAName() throws {
        let usbmux = try UsbmuxDouble(answers: [
            .lockdown([
                "DeviceName": "iPhone\nbottom half",
                "MarketingName": "  iPhone 13 mini  ",
                "ProductVersion": String(repeating: "9", count: 65),
            ]),
        ])
        defer { usbmux.stop() }

        let said = try IosActions(socketPath: usbmux.path).details(onDevice: 13)

        XCTAssertNil(said.name)
        XCTAssertEqual(said.model, "iPhone 13 mini")
        XCTAssertNil(said.systemVersion)
    }

    /// A device that gives nothing at all says so as a whole, so the caller has
    /// one thing to ask rather than three.
    func testADeviceThatGivesNothingIsEmptyRatherThanBlank() throws {
        let usbmux = try UsbmuxDouble(answers: [.lockdown([:])])
        defer { usbmux.stop() }

        let said = try IosActions(socketPath: usbmux.path).details(onDevice: 13)

        XCTAssertTrue(said.isEmpty)
    }
}
