import Foundation
import XCTest
@testable import SaqlumeCore

/// Which remembered addresses travel to the panel beside the live list.
///
/// A phone answers to two names, and the switch to Wi-Fi is where they part:
/// on the cable the server calls it `RZCX61HDS1H`, on the network it calls it
/// `192.168.14.184:5555` — the same string as its address. Whoever drops the
/// rows that would say the same thing twice has to know both names.
final class AdbFactsTests: XCTestCase {
    private let address = "192.168.14.184:5555"
    private let serial = "RZCX61HDS1H"

    /// The defect the owner met on 2026-09-22, the morning after the switch
    /// started working: the block showed «SM_A556E · on Wi-Fi» and
    /// «SM_A556E · last at 192.168.14.184:5555» one under the other. The memory
    /// was compared by serial, and the switch remembers the phone under the
    /// serial it had on the cable, so the row standing at that very address
    /// never matched anything.
    func testAPhoneAnsweringAtTheRememberedAddressLeavesNoMemoryRow() {
        let facts = AdbFacts(
            devices: [onTheNetwork(at: address)],
            version: 41,
            remembered: [memory(serial: serial, address: address)]
        )

        XCTAssertEqual(facts.remembered, [])
    }

    /// The cable is the other way the same phone is present, and it was the
    /// only one the first build knew.
    func testAPhoneOnTheCableHidesItsOwnRememberedAddress() {
        let facts = AdbFacts(
            devices: [onTheCable(serial: serial)],
            version: 41,
            remembered: [memory(serial: serial, address: address)]
        )

        XCTAssertEqual(facts.remembered, [])
    }

    /// The same phone at another address: DHCP moved it overnight, and the
    /// memory of where it used to answer is a row for a phone that is right
    /// here. Only the serial the phone itself gives can say so — the address
    /// does not match, and the model is «SM_A556E» on every one of them.
    func testAPhoneThatCameBackAtAnotherAddressLeavesNoMemoryRow() {
        let facts = AdbFacts(
            devices: [onTheNetwork(at: "192.168.15.157:5555", phoneSerial: serial)],
            version: 41,
            remembered: [memory(serial: serial, address: address)]
        )

        XCTAssertEqual(facts.remembered, [])
    }

    /// And the other phone of the same model keeps its row: it is somewhere
    /// else, and the address it last answered at is the only way back to it.
    func testTheOtherPhoneOfTheSameModelKeepsItsRow() {
        let elsewhere = memory(serial: "RZCXC0LYZ8Y", address: "192.168.15.157:5555")
        let facts = AdbFacts(
            devices: [onTheNetwork(at: address, phoneSerial: serial)],
            version: 41,
            remembered: [elsewhere]
        )

        XCTAssertEqual(facts.remembered, [elsewhere])
    }

    func testTheAddressOfAPhoneThatIsNotHereTravels() {
        let elsewhere = memory(serial: "PIXEL", address: "192.168.14.9:5555")
        let facts = AdbFacts(
            devices: [onTheNetwork(at: address)],
            version: 41,
            remembered: [memory(serial: serial, address: address), elsewhere]
        )

        XCTAssertEqual(facts.remembered, [elsewhere])
    }

    /// The minute the memory exists for: no server, so nothing is present and
    /// every address the database holds is worth offering.
    func testWithoutAServerEveryAddressTravels() {
        let kept = memory(serial: serial, address: address)
        let facts = AdbFacts(devices: [], version: nil, remembered: [kept])

        XCTAssertFalse(facts.server.live)
        XCTAssertEqual(facts.remembered, [kept])
    }

    /// The defect the owner met on 2026-09-23, an hour after pressing «Wi-Fi»:
    /// three rows for one phone, the second of them marked as not answering.
    /// The press worked, the phone moved to another network a minute later, and
    /// the server kept the transport it could no longer reach — `offline` until
    /// someone disconnects it. A dead socket is not a phone, and the phone it
    /// was about is lying on the cable.
    func testADeadAddressOfAPhoneOnTheCableIsNotADevice() {
        let facts = AdbFacts(
            devices: [
                onTheCable(serial: serial),
                onTheNetwork(at: address, phoneSerial: serial, state: .offline),
            ],
            version: 41,
            remembered: []
        )

        XCTAssertEqual(facts.devices.map(\.serial), [serial])
    }

    /// Live elsewhere is not only the cable: a phone that came back at another
    /// address is as present as one on the cable, and the address it stopped
    /// answering at says nothing about it either.
    func testADeadAddressOfAPhoneLivingAtAnotherAddressIsNotADevice() {
        let here = onTheNetwork(at: "192.168.15.157:5555", phoneSerial: serial)
        let facts = AdbFacts(
            devices: [here, onTheNetwork(at: address, phoneSerial: serial, state: .offline)],
            version: 41,
            remembered: []
        )

        XCTAssertEqual(facts.devices, [here])
    }

    /// The same phone answering in two places at once keeps both rows. Right
    /// after a press on «Wi-Fi» the cable still holds one while the network
    /// brings the other, and that second row is how the owner sees the press
    /// worked. Only a dead one is dropped.
    func testAPhoneAnsweringOnBothKeepsBothRows() {
        let devices = [onTheCable(serial: serial), onTheNetwork(at: address, phoneSerial: serial)]
        let facts = AdbFacts(devices: devices, version: 41, remembered: [])

        XCTAssertEqual(facts.devices, devices)
    }

    /// A dead address of a phone that is nowhere else is all there is to say
    /// about that phone, so it stays — with its mark, and with the one press
    /// that clears it.
    func testADeadAddressOfAPhoneThatIsNotHereStays() {
        let dead = onTheNetwork(at: address, phoneSerial: serial, state: .offline)
        let facts = AdbFacts(devices: [dead], version: 41, remembered: [])

        XCTAssertEqual(facts.devices, [dead])
    }

    /// And a dead address nobody could put a name to stays as well: it might
    /// belong to the phone on the cable and it might not, and a row dropped on
    /// a guess is a phone hidden on a guess.
    func testADeadAddressWithoutANameStays() {
        let dead = onTheNetwork(at: address, state: .offline)
        let facts = AdbFacts(
            devices: [onTheCable(serial: serial), dead],
            version: 41,
            remembered: []
        )

        XCTAssertEqual(facts.devices.map(\.serial), [serial, address])
    }

    /// Dropping the dead row must not hand the same address back as a memory:
    /// the phone is present, both of its names are taken, and one row saying
    /// «last at» in place of the row just removed is the same sentence again.
    func testADroppedDeadAddressDoesNotComeBackAsAMemory() {
        let facts = AdbFacts(
            devices: [
                onTheCable(serial: serial),
                onTheNetwork(at: address, phoneSerial: serial, state: .offline),
            ],
            version: 41,
            remembered: [memory(serial: address, address: address)]
        )

        XCTAssertEqual(facts.devices.map(\.serial), [serial])
        XCTAssertEqual(facts.remembered, [])
    }

    /// The panel tells the two ways onto the network apart by this field
    /// alone, so it is checked as it travels: under its wire name, and
    /// not at all on a phone at `<host>:<port>`.
    func testAPhoneOnWirelessDebuggingSaysSoOnTheWire() throws {
        let service = "adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp"
        let debugging = AdbDeviceFact(AdbDevice(
            serial: service,
            state: .device,
            link: .network,
            model: "RMX3760",
            address: service
        ))

        XCTAssertEqual(
            try ProtocolCodec.encodeDomain(debugging)["wireless_debugging"],
            .bool(true)
        )
        XCTAssertNil(try ProtocolCodec.encodeDomain(onTheNetwork(at: address))["wireless_debugging"])
        XCTAssertNil(try ProtocolCodec.encodeDomain(onTheCable(serial: serial))["wireless_debugging"])
    }

    private func onTheNetwork(
        at address: String,
        phoneSerial: String? = nil,
        state: AdbDeviceState = .device
    ) -> AdbDeviceFact {
        AdbDeviceFact(
            AdbDevice(
                serial: address,
                state: state,
                link: .network,
                model: "SM_A556E",
                address: address
            ),
            askedSerial: phoneSerial
        )
    }

    private func onTheCable(serial: String) -> AdbDeviceFact {
        AdbDeviceFact(AdbDevice(
            serial: serial,
            state: .device,
            link: .usb,
            model: "SM_A556E",
            address: nil
        ))
    }

    private func memory(serial: String, address: String) -> RememberedAdbAddress {
        RememberedAdbAddress(
            serial: serial,
            model: "SM_A556E",
            address: address,
            rememberedAt: Date(timeIntervalSince1970: 1)
        )
    }
}
