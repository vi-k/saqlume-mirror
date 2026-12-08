import Foundation
import XCTest
@testable import SaqlumeCore

/// The answer as the live server gave it 2026-09-21, spacing and all. The
/// header line every guide shows («List of devices attached») is printed by the
/// `adb` client and never travels on the socket.
final class AdbDeviceListingTests: XCTestCase {
    func testUsbDeviceCarriesItsModelAndNoAddress() {
        let devices = AdbDeviceListing.parse(
            "RZCX61HDS1H            device usb:0-1 product:a55xnsxx "
                + "model:SM_A556E device:a55x transport_id:2"
        )

        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices[0].serial, "RZCX61HDS1H")
        XCTAssertEqual(devices[0].state, .device)
        XCTAssertEqual(devices[0].link, .usb)
        XCTAssertEqual(devices[0].model, "SM_A556E")
        XCTAssertNil(devices[0].address)
    }

    /// adb's `-s` takes a phone by its path on the bus and by the three
    /// names the list gives it, so the phone lease's guard reads them too.
    func testThePathAndTheProductNamesAreRead() {
        let devices = AdbDeviceListing.parse(
            """
            RZCX61HDS1H device usb:0-1 product:a55xnsxx model:SM_A556E device:a55x transport_id:2
            192.168.14.184:5555 offline model:SM_A556E
            """
        )

        XCTAssertEqual(devices.map(\.devpath), ["usb:0-1", nil])
        XCTAssertEqual(devices.map(\.product), ["a55xnsxx", nil])
        XCTAssertEqual(devices.map(\.codename), ["a55x", nil])
    }

    /// The server numbers every connection anew, so a number tells this
    /// connection from the one before it under the same name: an emulator
    /// stopped and another started on its port, which the name does not.
    func testTheConnectionsNumberIsRead() {
        let devices = AdbDeviceListing.parse(
            """
            RZCX61HDS1H device usb:0-1 model:SM_A556E transport_id:2
            192.168.14.184:5555 offline model:SM_A556E
            """
        )

        XCTAssertEqual(devices.map(\.transportID), ["2", nil])
    }

    /// An emulator is a device the server names `emulator-<port>` and reaches
    /// on its own; nothing else is, a name that only looks like one included.
    func testAnEmulatorIsTheServersEmulatorName() {
        let devices = AdbDeviceListing.parse(
            """
            emulator-5554 device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 transport_id:3
            emulator-55a4 device
            RZCX61HDS1H device usb:0-1 model:SM_A556E
            192.168.14.184:5555 device
            emulator- device
            """
        )

        XCTAssertEqual(devices.map(\.isEmulator), [true, false, false, false, false])
        XCTAssertTrue(LeasablePhone.isEmulatorSerial("emulator-5554"))
        XCTAssertFalse(LeasablePhone.isEmulatorSerial("emulator-5554x"))
        XCTAssertFalse(LeasablePhone.isEmulatorSerial("Pixel_4"))
    }

    func testNetworkDeviceIsRecognisedByItsSerialAndCarriesTheAddress() {
        let devices = AdbDeviceListing.parse(
            "192.168.14.184:5555    offline product:a55xnsxx model:SM_A556E"
        )

        XCTAssertEqual(devices[0].link, .network)
        XCTAssertEqual(devices[0].address, "192.168.14.184:5555")
        XCTAssertEqual(devices[0].state, .offline)
    }

    /// A phone on Android's «Wireless debugging» is found by the server itself
    /// and named by the service it announces, not by `<host>:<port>` — measured
    /// on the owner's realme C53 2026-10-15. It is on the network all the same,
    /// and that name is where the server disconnects it: `adb disconnect` with
    /// it answered «disconnected», and the server did not take the phone back.
    func testAPhoneOnWirelessDebuggingIsOnTheNetworkAtItsServiceName() {
        let name = "adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp"
        let devices = AdbDeviceListing.parse(
            "\(name) device product:RMX3760 model:RMX3760 device:RE5C6CL1 transport_id:5"
        )

        XCTAssertEqual(devices[0].serial, name)
        XCTAssertEqual(devices[0].link, .network)
        XCTAssertEqual(devices[0].address, name)
        XCTAssertEqual(devices[0].model, "RMX3760")
    }

    /// An emulator is reached by the server on its own, and there is nothing on
    /// the network to disconnect; nor is a name that only looks like the
    /// service one.
    func testAnEmulatorAndALookAlikeNameStayWithoutALink() {
        let devices = AdbDeviceListing.parse(
            """
            emulator-5554 device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64
            adb-RZCX._adb-tls-pairing._tcp device
            adb-RZ.CX._adb-tls-connect._tcp device
            ._adb-tls-connect._tcp device
            """
        )

        XCTAssertEqual(devices.map(\.link), [.other, .other, .other, .other])
        XCTAssertEqual(devices.compactMap(\.address), [])
    }

    /// A helper newer than the panel is a case the project has met before, so
    /// an unknown state keeps the server's own word instead of being dropped.
    func testUnknownStateKeepsItsOwnWord() {
        let devices = AdbDeviceListing.parse("R3CX1  weird-new-state usb:0-1")

        XCTAssertEqual(devices[0].state, .other("weird-new-state"))
        XCTAssertEqual(devices[0].link, .usb)
    }

    func testEmptyAnswerIsAnEmptyListAndNotAFailure() {
        XCTAssertEqual(AdbDeviceListing.parse(""), [])
        XCTAssertEqual(AdbDeviceListing.parse("\n"), [])
    }

    /// The header belongs to the `adb` client and does not travel on the
    /// socket. The guard against it exists anyway, so here is its case: without
    /// one, the line would parse into a device named «List».
    func testTheClientsHeaderIsNotADevice() {
        XCTAssertEqual(
            AdbDeviceListing.parse(
                "List of devices attached\nRZCX61HDS1H  device usb:0-1"
            ).map(\.serial),
            ["RZCX61HDS1H"]
        )
    }

    /// `no permissions` is two words, so the state is what stands between the
    /// serial and the first `key:value` field — not the first word after it.
    func testEveryStateTheServerCanSayHasItsOwnCase() {
        let spellings: [(String, AdbDeviceState)] = [
            ("device", .device), ("offline", .offline),
            ("unauthorized", .unauthorized), ("authorizing", .authorizing),
            ("connecting", .connecting), ("bootloader", .bootloader),
            ("recovery", .recovery), ("sideload", .sideload),
            ("no permissions", .noPermissions),
        ]

        for (spelling, expected) in spellings {
            XCTAssertEqual(
                AdbDeviceListing.parse("SERIAL  \(spelling) usb:0-1")[0].state,
                expected,
                spelling
            )
        }
    }
}
