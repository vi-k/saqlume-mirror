import Foundation
import XCTest
@testable import SaqlumeCore

/// What the retry waited, without a case having to wait it.
private final class RecordedWaits: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: [TimeInterval] = []

    var all: [TimeInterval] { lock.withLock { seconds } }

    func add(_ value: TimeInterval) {
        lock.withLock { seconds.append(value) }
    }
}

/// A clock that moves a fixed step every time it is asked, so a case can say
/// how long an answer took without waiting for it.
private final class StepClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = Date(timeIntervalSince1970: 0)
    private let step: TimeInterval

    init(step: TimeInterval) {
        self.step = step
    }

    func tick() -> Date {
        lock.withLock {
            instant.addTimeInterval(step)
            return instant
        }
    }
}

final class AdbActionsTests: XCTestCase {
    /// The address is read **before** `tcpip`, because `tcpip` takes the
    /// transport down with it: it restarts adbd on the phone, and there is
    /// nothing left to ask afterwards until the phone comes back.
    func testSwitchingToWifiAsksTheCableFirstAndTheAddressBeforeTheRestart() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenStream("restarting in TCP mode port: 5555\n"),
            // The phone is gone while adbd restarts, then it is back — and only
            // then is there any point in connecting.
            .host(""),
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .host("connected to 192.168.14.184:5555"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        let connected = try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)

        XCTAssertEqual(connected.address, "192.168.14.184:5555")
        XCTAssertEqual(connected.serial, "RZCX61HDS1H")
        XCTAssertEqual(server.requests.map(\.last), [
            "host:devices-l",
            "shell:ip -f inet addr show wlan0",
            "tcpip:5555",
            "host:devices-l",
            "host:devices-l",
            "host:connect:192.168.14.184:5555",
        ])
    }

    /// What the live server actually answered on 2026-09-21, and what the first
    /// build got wrong: `tcpip` kills the transport it travels down, and the
    /// server reports that as `FAIL closed`. Read as a refusal, it aborted the
    /// switch after the phone had already restarted in TCP mode — the phone
    /// went to Wi-Fi and Saqlume never connected to it.
    func testTheCloseThatTcpipCausesIsNotARefusal() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenFail("closed"),
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .host("connected to 192.168.14.184:5555"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        let connected = try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)

        XCTAssertEqual(connected.address, "192.168.14.184:5555")
        XCTAssertEqual(server.requests.map(\.last).last, "host:connect:192.168.14.184:5555")
    }

    /// The phone needs a moment to start listening after the restart, so the
    /// first connect can be refused by a port that is not open yet.
    func testConnectIsTriedAgainWhileThePhoneIsStillComingUp() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenFail("closed"),
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .host("failed to connect to '192.168.14.184:5555': Connection refused"),
            .host("connected to 192.168.14.184:5555"),
        ])
        defer { server.stop() }
        let waited = RecordedWaits()
        let actions = AdbActions(serverPort: server.port, pause: waited.add)

        let connected = try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)

        XCTAssertEqual(connected.address, "192.168.14.184:5555")
        XCTAssertEqual(
            server.requests.map(\.last).filter { $0 == "host:connect:192.168.14.184:5555" }.count,
            2
        )
        XCTAssertFalse(waited.all.isEmpty, "it has to wait between tries, not spin")
    }

    /// A refusal that is not the phone coming up is not retried: the policy of
    /// macOS answers in fifteen milliseconds and will answer the same way all
    /// day.
    func testAPolicyRefusalIsNotRetried() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenFail("closed"),
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .host("failed to connect to '192.168.14.184:5555': No route to host"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(
            try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)
        ) { failure in
            XCTAssertEqual(failure as? AdbActionFailure, .policyBlocked)
        }
        XCTAssertEqual(
            server.requests.map(\.last).filter { $0?.hasPrefix("host:connect") == true }.count,
            1,
            "a policy refusal is the same answer every time"
        )
    }

    /// The second assertion is the one that matters: `tcpip` must not be sent
    /// at all. It goes down a transport, and a phone already on the network has
    /// no cable to restart.
    func testAPhoneThatIsNotOnUsbCannotBeSwitched() throws {
        let server = try AdbServerDouble(answers: [
            .host("192.168.14.184:5555  device model:SM_A556E"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(
            try actions.switchToWifi(serial: "192.168.14.184:5555", tcpPort: 5555)
        ) { failure in
            XCTAssertEqual(failure as? AdbActionFailure, .notOnUsb)
        }
        XCTAssertEqual(server.requests.count, 1)
    }

    func testAnUnknownSerialIsSaidPlainlyRatherThanAsNotOnUsb() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(
            try actions.switchToWifi(serial: "SOMEONE-ELSE", tcpPort: 5555)
        ) { failure in
            XCTAssertEqual(failure as? AdbActionFailure, .deviceGone)
        }
    }

    /// The measured signature: those words in under 300 ms are the policy of
    /// macOS, not the network. Both cases below are handed the same words, and
    /// only the time between them differs.
    func testNoRouteToHostThatAnswersInstantlyIsThePolicyAndNotTheNetwork() throws {
        let server = try AdbServerDouble(answers: [
            .host("failed to connect to '192.168.14.184:5555': No route to host"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.14.184:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .policyBlocked)
        }
    }

    func testTheSameWordsAfterALongSilenceAreTheNetwork() throws {
        let server = try AdbServerDouble(answers: [
            .host("failed to connect to '192.168.14.184:5555': No route to host"),
        ])
        defer { server.stop() }
        let clock = StepClock(step: 5)
        let actions = AdbActions(serverPort: server.port, now: clock.tick, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.14.184:5555")) {
            XCTAssertEqual(
                $0 as? AdbActionFailure,
                .unreachable("failed to connect to '192.168.14.184:5555': No route to host")
            )
        }
    }

    /// The answer the owner met on 2026-09-24 18:23:34, pressing «connect
    /// again» on an address the phone had left: nothing on the network held
    /// it — ARP stayed `incomplete` and ping went unanswered. As a plain
    /// refusal it said «the system log has adb's words» and was cut off
    /// before even that, so the panel has to know this one by name.
    func testAHostThatIsDownIsAPhoneOffTheNetwork() throws {
        let words = "failed to connect to '192.168.15.157:5555': Host is down"
        let server = try AdbServerDouble(answers: [.host(words)])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.15.157:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .unreachable(words))
        }
    }

    /// adb gives up on an address after ten seconds of silence and says so
    /// itself — the same absence as a host that is down, only slower.
    func testAnAddressThatTimesOutIsAPhoneOffTheNetwork() throws {
        let words = "failed to connect to '192.168.15.157:5555': Operation timed out"
        let server = try AdbServerDouble(answers: [.host(words)])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.15.157:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .unreachable(words))
        }
    }

    /// What the owner met at 18:46 and 18:53 on 2026-09-24: «the adb server did
    /// not answer in time», about a server that had answered at once. It took
    /// the request and waited on the phone, which said nothing — and adb itself
    /// gives up on such an address only after the kernel's seventy-five seconds,
    /// measured the same evening. So the silence is the phone's, and it is said
    /// as a phone that is not there. It is not tried again, either: three tries
    /// of it would hold the press for over half a minute.
    func testAnAddressTheServerWaitsOnIsAPhoneOffTheNetwork() throws {
        let server = try AdbServerDouble(answers: [.okayThenSilence])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, connectDeadline: 0.2, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.15.157:5555")) {
            guard case .unreachable = $0 as? AdbActionFailure else {
                return XCTFail("\($0) is not a phone off the network")
            }
        }
    }

    func testAPhoneOffTheNetworkIsNotTriedAgainAfterTheSwitch() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenFail("closed"),
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .host("failed to connect to '192.168.14.184:5555': Host is down"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)) {
            guard case .wifiSilent = $0 as? AdbActionFailure else {
                return XCTFail("\($0) is not a phone silent over Wi-Fi")
            }
        }
        XCTAssertEqual(
            server.requests.map(\.last).filter { $0?.hasPrefix("host:connect") == true }.count,
            1
        )
    }

    /// What the owner met at 10:39 on 2026-10-19: the Mac sat on an iPhone's
    /// hotspot, `172.20.10.13/28`, and the phone on the office Wi-Fi at
    /// `192.168.15.157`. Nothing answered, and the panel told him the phone was
    /// off the network and that the cable would give a new address — about a
    /// phone that was on the cable. An address that is on none of the Mac's own
    /// networks and does not answer is said as what it is.
    func testASilentAddressOffEveryNetworkOfTheMacIsAnotherNetwork() throws {
        let words = "failed to connect to '192.168.15.157:5555': Host is down"
        let server = try AdbServerDouble(answers: [.host(words)])
        defer { server.stop() }
        let actions = AdbActions(
            serverPort: server.port,
            pause: { _ in },
            localNetworks: { [try! XCTUnwrap(IPv4Network(address: "172.20.10.13", prefix: 28))] }
        )

        XCTAssertThrowsError(try actions.connect(address: "192.168.15.157:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .anotherNetwork(words))
        }
    }

    /// On a network of the Mac's own the silence is the phone's, as before.
    /// An address on another subnet may still be routed to — the office the
    /// owner's phones live in hands out `192.168.14`, `15` and `16` — so the
    /// word is said only of an address that did not answer.
    func testASilentAddressOnTheMacsNetworkIsStillAPhoneOffIt() throws {
        let words = "failed to connect to '192.168.15.157:5555': Host is down"
        let server = try AdbServerDouble(answers: [.host(words)])
        defer { server.stop() }
        let actions = AdbActions(
            serverPort: server.port,
            pause: { _ in },
            localNetworks: { [try! XCTUnwrap(IPv4Network(address: "192.168.14.20", prefix: 23))] }
        )

        XCTAssertThrowsError(try actions.connect(address: "192.168.15.157:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .unreachable(words))
        }
    }

    /// A phone on the cable that does not answer at its own Wi-Fi address,
    /// with the Mac on the same network, is not a phone that left: the cable
    /// is in the owner's hand. The network is keeping the two apart.
    func testAPhoneOnTheCableSilentOverWifiIsNotSentBackToTheCable() throws {
        let words = "failed to connect to '192.168.14.184:5555': Host is down"
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenFail("closed"),
            .host("RZCX61HDS1H  device usb:0-1 model:SM_A556E"),
            .host(words),
        ])
        defer { server.stop() }
        let actions = AdbActions(
            serverPort: server.port,
            pause: { _ in },
            localNetworks: { [try! XCTUnwrap(IPv4Network(address: "192.168.14.20", prefix: 23))] }
        )

        XCTAssertThrowsError(try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)) {
            XCTAssertEqual($0 as? AdbActionFailure, .wifiSilent(words))
        }
    }

    /// And the case of 2026-10-19 itself, from the cable row.
    func testAPhoneOnTheCableOnAnotherNetworkIsSaidSo() throws {
        let words = "failed to connect to '192.168.15.157:5555': Host is down"
        let server = try AdbServerDouble(answers: [
            .host("RZCXC0LYZ8Y  device usb:0-1 model:SM_A556E"),
            .transportThenStream("    inet 192.168.15.157/23 brd 192.168.15.255\n"),
            .transportThenFail("closed"),
            .host("RZCXC0LYZ8Y  device usb:0-1 model:SM_A556E"),
            .host(words),
        ])
        defer { server.stop() }
        let actions = AdbActions(
            serverPort: server.port,
            pause: { _ in },
            localNetworks: { [try! XCTUnwrap(IPv4Network(address: "172.20.10.13", prefix: 28))] }
        )

        XCTAssertThrowsError(try actions.switchToWifi(serial: "RZCXC0LYZ8Y", tcpPort: 5555)) {
            XCTAssertEqual($0 as? AdbActionFailure, .anotherNetwork(words))
        }
    }

    func testANetworkHoldsItsOwnAddressesAndNoOthers() throws {
        let hotspot = try XCTUnwrap(IPv4Network(address: "172.20.10.13", prefix: 28))
        XCTAssertTrue(hotspot.contains("172.20.10.1"))
        XCTAssertTrue(hotspot.contains("172.20.10.14"))
        XCTAssertFalse(hotspot.contains("172.20.10.17"))
        XCTAssertFalse(hotspot.contains("192.168.15.157"))
        XCTAssertFalse(hotspot.contains("not an address"))
        XCTAssertNil(IPv4Network(address: "300.1.1.1", prefix: 24))
        XCTAssertNil(IPv4Network(address: "10.0.0.1", prefix: 33))
    }

    /// The phone is there — its network stack answered, and at once — but
    /// nothing listens on the port. adbd leaves TCP mode when the phone
    /// restarts, and only the cable can put it back.
    func testARefusedPortIsAPhoneWhoseAdbIsNotListening() throws {
        let words = "failed to connect to '192.168.14.184:5555': Connection refused"
        let server = try AdbServerDouble(answers: [.host(words)])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.14.184:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .portClosed(words))
        }
    }

    func testAPhoneWithoutAnIPv4AddressOnWlanIsSaidPlainly() throws {
        let server = try AdbServerDouble(answers: [
            .host("RZCX61HDS1H  device usb:0-1"),
            .transportThenStream("restarting in TCP mode port: 5555\n"),
            .transportThenStream("Device \"wlan0\" does not exist.\n"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.switchToWifi(serial: "RZCX61HDS1H", tcpPort: 5555)) {
            XCTAssertEqual($0 as? AdbActionFailure, .addressUnknown)
        }
    }

    func testConnectingToAnAddressThatAnswersIsTheWholeAction() throws {
        let server = try AdbServerDouble(answers: [
            .host("already connected to 192.168.14.184:5555"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        let connected = try actions.connect(address: "192.168.14.184:5555")

        XCTAssertEqual(connected.address, "192.168.14.184:5555")
        XCTAssertEqual(server.requests, [["host:connect:192.168.14.184:5555"]])
    }

    func testDisconnectAsksTheServerAndSaysNothingOnSuccess() throws {
        let server = try AdbServerDouble(answers: [
            .host("disconnected 192.168.14.184:5555"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertNoThrow(try actions.disconnect(address: "192.168.14.184:5555"))
        XCTAssertEqual(server.requests, [["host:disconnect:192.168.14.184:5555"]])
    }

    func testDisconnectingSomethingTheServerDoesNotHoldCarriesItsWords() throws {
        let server = try AdbServerDouble(answers: [
            .host("error: no such device '192.168.14.9:5555'"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertThrowsError(try actions.disconnect(address: "192.168.14.9:5555")) {
            XCTAssertEqual(
                $0 as? AdbActionFailure,
                .refused("error: no such device '192.168.14.9:5555'")
            )
        }
    }

    /// What the owner met on 2026-09-22: two `SM_A556E` in the block, one live
    /// and one remembered, and nothing to tell them apart by. On the network the
    /// server has no name for a phone but the address it answers at, and DHCP
    /// moves that — so the phone is asked what its own back says.
    func testAPhoneIsAskedForTheSerialOnItsBack() throws {
        let server = try AdbServerDouble(answers: [
            .transportThenStream("RZCXC0LYZ8Y\n"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        let serial = try actions.phoneSerial(onTransport: "192.168.15.157:5555")

        XCTAssertEqual(serial, "RZCXC0LYZ8Y")
        XCTAssertEqual(server.requests, [[
            "host:transport:192.168.15.157:5555",
            "shell:getprop ro.serialno",
        ]])
    }

    /// A shell answers with whatever it likes, and a phone that has no such
    /// property answers with nothing at all. Either is a name the block must not
    /// show: a sentence under a phone's name is worse than no name.
    func testAnAnswerThatIsNotASerialNamesNothing() throws {
        let server = try AdbServerDouble(answers: [
            .transportThenStream("/system/bin/sh: getprop: not found\n"),
            .transportThenStream("\n"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        XCTAssertNil(try actions.phoneSerial(onTransport: "192.168.15.157:5555"))
        XCTAssertNil(try actions.phoneSerial(onTransport: "192.168.15.157:5555"))
    }

    /// Who made the phone, its name and its Android, by the owner's words of
    /// 2026-10-14: «24117RN76O» stood in his block as a phone's whole name, and
    /// the server's list says nothing more about it. One ask, a line per
    /// question, in this order — the answer is read by position.
    ///
    /// The answer is the one his Samsung gave that day, when he asked it the
    /// same questions himself: «Galaxy A55 5G», no `marketname`, Android 16.
    func testAPhoneIsAskedAboutItselfInOneAsk() throws {
        let server = try AdbServerDouble(answers: [
            .transportThenStream("samsung\n\n16\n36\n\n\nGalaxy A55 5G\n"),
        ])
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })

        let said = try actions.whatThePhoneSays(onTransport: "RZCX61HDS1H")

        XCTAssertEqual(said, AdbPhoneSays(
            maker: "samsung", name: "Galaxy A55 5G", release: "16", sdk: 36
        ))
        XCTAssertEqual(server.requests, [[
            "host:transport:RZCX61HDS1H",
            "shell:getprop ro.product.manufacturer;getprop ro.product.marketname;"
                + "getprop ro.build.version.release;getprop ro.build.version.sdk;"
                + "getprop ro.boot.qemu.avd_name;getprop ro.kernel.qemu.avd_name;"
                + "settings get global device_name",
        ]])
    }

    /// A phone whose owner gave it no name says `null` for the setting, and the
    /// name it is sold under stands in — which is where other makers than
    /// Samsung keep it.
    func testAPhoneWithoutANameGoesByTheOneItIsSoldUnder() throws {
        let said = try Self.said(
            "Xiaomi\nRedmi Note 14\n15\n35\n\n\nnull\n",
            "Xiaomi\nRedmi Note 14\n15\n35\n\n\nMum's phone\n"
        )

        XCTAssertEqual(
            said[0],
            AdbPhoneSays(maker: "Xiaomi", name: "Redmi Note 14", release: "15", sdk: 35)
        )
        // And the setting wins where both are there: it is what the phone's
        // owner calls it.
        XCTAssertEqual(said[1].name, "Mum's phone")
    }

    /// A maker's name can hold a space — `HMD Global` — so it is read more
    /// loosely than a serial. A shell's own complaint still names nobody: a
    /// sentence over a phone's model is worse than no maker at all.
    func testAnAnswerThatIsNotAMakerNamesNobody() throws {
        let complaint = "/system/bin/sh: getprop: not found\n"
        let said = try Self.said(
            "HMD Global\n\n\n\n\n\n\n",
            String(repeating: complaint, count: 6) + "/system/bin/sh: settings: not found\n",
            ""
        )

        XCTAssertEqual(said.map(\.maker), ["HMD Global", nil, nil])
        XCTAssertEqual(said[1], .nothing)
        XCTAssertEqual(said[2], .nothing)
    }

    /// `settings` answers a failure over several lines, and none of them is a
    /// name — nor is any of them taken for the lines before it.
    func testASettingThatFailsNamesNobody() throws {
        let said = try Self.said("""
            samsung

            16
            36


            Exception occurred while executing 'get':
            java.lang.SecurityException: Permission denial
            """)

        XCTAssertEqual(said, [AdbPhoneSays(maker: "samsung", name: nil, release: "16", sdk: 36)])
    }

    /// An older adbd ends its lines with `\r\n`, which Swift holds as one
    /// character: split on `\n` alone, the whole answer was one line.
    func testAnAnswerWithCarriageReturnsIsReadTheSame() throws {
        XCTAssertEqual(
            try Self.said("samsung\r\n\r\n8.1.0\r\n27\r\n\r\n\r\nGalaxy J7\r\n"),
            [AdbPhoneSays(maker: "samsung", name: "Galaxy J7", release: "8.1.0", sdk: 27)]
        )
    }

    /// An API level is a small whole number; anything else is not one.
    func testAnAnswerThatIsNotAnApiLevelIsNone() throws {
        let said = try Self.said("samsung\n\n16\nthirty-six\n\n\n\n", "samsung\n\n16\n0\n\n\n\n")

        XCTAssertEqual(said.map(\.sdk), [nil, nil])
    }

    /// An emulator says the name of its AVD, the one name that tells two
    /// emulators apart: their `ro.serialno` is the same, `EMULATOR36X1X9X0` on
    /// both the owner's AVDs on 2026-11-05. A recent image keeps it under
    /// `ro.boot.qemu`, an API 30 one under `ro.kernel.qemu`; each answered
    /// the other with an empty line.
    func testAnEmulatorSaysTheNameOfItsAvd() throws {
        let said = try Self.said(
            "Google\n\n16\n36\nMedium_Phone_API_36.1\n\nsdk_gphone64_arm64\n",
            "Google\n\n11\n30\n\nPixel_4\nsdk_gphone_arm64\n"
        )

        XCTAssertEqual(said, [
            AdbPhoneSays(
                maker: "Google", name: "sdk_gphone64_arm64", release: "16", sdk: 36,
                avdName: "Medium_Phone_API_36.1"
            ),
            AdbPhoneSays(
                maker: "Google", name: "sdk_gphone_arm64", release: "11", sdk: 30,
                avdName: "Pixel_4"
            ),
        ])
    }

    /// A phone says no AVD at all, and is no less whole for it: `isWhole`
    /// asks only what every phone can say.
    func testAPhoneSaysNoAvdAndIsStillWhole() throws {
        let said = try Self.said("samsung\n\n16\n36\n\n\nGalaxy A55 5G\n")

        XCTAssertNil(said[0].avdName)
        XCTAssertTrue(said[0].isWhole)
    }

    /// An AVD's name is what `avdmanager` lets one be: Latin letters, numbers,
    /// dot, underscore and dash. Anything else is not one.
    func testAnAnswerThatIsNotAnAvdNameNamesNoAvd() throws {
        let names = ["Pixel_4", "x.y-z_1", "Pixel 4", "a/b", "Пиксель", String(repeating: "a", count: 65)]
        let said = try names.map { try Self.said("Google\n\n16\n36\n\($0)\n\nsdk\n")[0] }

        XCTAssertEqual(said.map(\.avdName), ["Pixel_4", "x.y-z_1", nil, nil, nil, nil])
    }

    /// What the phone says to each answer in turn, asked through a server that
    /// gives them in that order.
    private static func said(_ answers: String...) throws -> [AdbPhoneSays] {
        let server = try AdbServerDouble(answers: answers.map { .transportThenStream($0) })
        defer { server.stop() }
        let actions = AdbActions(serverPort: server.port, pause: { _ in })
        return try answers.map { _ in try actions.whatThePhoneSays(onTransport: "RZCX61HDS1H") }
    }

    /// Nobody listening is the state the panel meets most often, so it must not
    /// arrive as a breakage.
    func testWithoutAServerEveryActionSaysSo() throws {
        let server = try AdbServerDouble(answers: [])
        let port = server.port
        server.stop()
        let actions = AdbActions(serverPort: port, pause: { _ in })

        XCTAssertThrowsError(try actions.connect(address: "192.168.14.184:5555")) {
            XCTAssertEqual($0 as? AdbActionFailure, .noServer)
        }
        XCTAssertThrowsError(try actions.devices()) {
            XCTAssertEqual($0 as? AdbActionFailure, .noServer)
        }
    }
}
