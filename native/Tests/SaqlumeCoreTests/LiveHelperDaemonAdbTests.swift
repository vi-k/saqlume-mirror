import Foundation
import XCTest
@testable import SaqlumeCore

/// The five routes as the daemon answers them.
///
/// The fixture points at port 1, where nothing listens, so a case that said
/// nothing about phones is about a machine with no adb server — the state the
/// panel meets most often, since the real one vanished three times in the
/// afternoon this was measured. A case that needs a server hands the fixture
/// the port of its own `AdbServerDouble`.
final class LiveHelperDaemonAdbTests: XCTestCase {
    /// `host:version` answers in hexadecimal; 0029 is the 41 the live server
    /// on this machine reports.
    private static let version = "0029"
    private static let address = "192.168.15.157:5555"
    private static let listing =
        "192.168.15.157:5555   device product:a55xnsxx model:SM_A556E"
    /// What the owner's Samsung said about itself on 2026-10-14, when he asked
    /// it himself — see `AdbActions.whatThePhoneSays(onTransport:)`.
    private static let samsungSays = "samsung\n\n16\n36\n\n\nGalaxy A55 5G\n"
    private static let xiaomiSays = "Xiaomi\nRedmi Note 14\n15\n35\n\n\nnull\n"

    private static func facts(in response: HelperRouteResponse) throws -> AdbFacts {
        try ProtocolCodec.decodeDomain(AdbFacts.self, from: response.payload)
    }

    func testDescribeAdbSaysThereIsNoServerAndStartsNothing() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let response = try await running.daemon.handle(.describeAdb)

        XCTAssertEqual(response.type, "adb_facts")
        let facts = try ProtocolCodec.decodeDomain(AdbFacts.self, from: response.payload)
        XCTAssertFalse(facts.server.live)
        XCTAssertNil(facts.server.version)
        XCTAssertEqual(facts.devices, [])
        XCTAssertEqual(facts.remembered, [])
        await running.runtime.shutdown()
    }

    /// Nobody listening is a refusal with a name, not a generic failure: the
    /// panel has a sentence for it and a button beside it.
    func testAnActionWithoutAServerIsRefusedByName() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        do {
            _ = try await running.daemon.handle(
                .connectDeviceAtAddress(address: "192.168.14.184:5555")
            )
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(
                (error as? any HelperRouteFailure)?.routeFailureCode,
                "adb_no_server"
            )
        }
        await running.runtime.shutdown()
    }

    /// The press the owner makes when the server has gone. The fixture hands in
    /// no candidates at all, so what comes back is the honest «nowhere to look»
    /// rather than a server started behind his back.
    func testStartingAServerWithoutABinarySaysSo() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        do {
            _ = try await running.daemon.handle(.startAdbServer)
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(
                (error as? any HelperRouteFailure)?.routeFailureCode,
                "adb_binary_not_found"
            )
        }
        await running.runtime.shutdown()
    }

    /// The name a phone on the network cannot give itself.
    ///
    /// The server calls it by the address it answers at, and two phones of one
    /// model then stand in the block under one name — the owner's report of
    /// 2026-09-22. So the phone is asked for the serial on its back, **once per
    /// address**: the block asks for these facts every three seconds while the
    /// panel is open, and the phone takes about a tenth of a second to answer.
    func testThePhoneIsAskedForItsSerialOncePerAddress() async throws {
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(Self.listing),
            .transportThenStream("RZCXC0LYZ8Y\n"),
            .transportThenStream(Self.samsungSays),
            .host(Self.version), .host(Self.listing),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let first = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let again = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(first.devices.map(\.phoneSerial), ["RZCXC0LYZ8Y"])
        XCTAssertEqual(again.devices.map(\.phoneSerial), ["RZCXC0LYZ8Y"])
        XCTAssertEqual(again.devices.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(again.devices.map(\.phoneName), ["Galaxy A55 5G"])
        XCTAssertEqual(again.devices.map(\.androidRelease), ["16"])
        XCTAssertEqual(again.devices.map(\.androidSdk), [36])
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", "shell:getprop ro.serialno",
            AdbActions.aboutThePhone,
            "host:version", "host:devices-l",
        ])
        await running.runtime.shutdown()
    }

    /// An ask that failed — the phone dropped off mid-question, or the deadline
    /// passed — is no answer, and the phone is asked again, but not at every
    /// listing: once `serialRetry` has passed. Kept as «said nothing», the
    /// address stood in for the serial for as long as it stayed listed, and a
    /// lease taken over the network and one over the cable named one phone
    /// under two keys (`2026-11-05-device-lease-report.md`, final review).
    func testAFailedSerialAskIsAskedAgainAfterAWhile() async throws {
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(Self.listing),
            .transportThenFail("device offline"),
            .transportThenStream(Self.samsungSays),
            .host(Self.version), .host(Self.listing),
            .host(Self.version), .host(Self.listing),
            .transportThenStream("RZCXC0LYZ8Y\n"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let failed = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let soon = try Self.facts(in: await running.daemon.handle(.describeAdb))
        fixture.clock.advance(by: LiveHelperDaemon.serialRetry + 1)
        let later = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(failed.devices.map(\.phoneSerial), [nil])
        XCTAssertEqual(soon.devices.map(\.phoneSerial), [nil])
        XCTAssertEqual(later.devices.map(\.phoneSerial), ["RZCXC0LYZ8Y"])
        XCTAssertEqual(later.devices.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", "shell:getprop ro.serialno",
            AdbActions.aboutThePhone,
            "host:version", "host:devices-l",
            "host:version", "host:devices-l", "shell:getprop ro.serialno",
        ])
        await running.runtime.shutdown()
    }

    /// A phone that answered and named no serial has answered: it is not asked
    /// again however long it stays.
    func testAPhoneThatSaidNoSerialIsNotAskedAgain() async throws {
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(Self.listing),
            .transportThenStream("\n"),
            .transportThenStream(Self.samsungSays),
            .host(Self.version), .host(Self.listing),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeAdb)
        fixture.clock.advance(by: LiveHelperDaemon.serialRetry + 1)
        let later = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(later.devices.map(\.phoneSerial), [nil])
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", "shell:getprop ro.serialno",
            AdbActions.aboutThePhone,
            "host:version", "host:devices-l",
        ])
        await running.runtime.shutdown()
    }

    /// And the address is forgotten the moment it leaves the list, because DHCP
    /// can hand it to another phone — which is the very confusion the serial is
    /// asked for. Here the same address comes back as the other phone.
    func testAnAddressThatLeftIsAskedAgainWhenItComesBack() async throws {
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(Self.listing),
            .transportThenStream("RZCXC0LYZ8Y\n"),
            .transportThenStream(Self.samsungSays),
            .host(Self.version), .host(""),
            .host(Self.version), .host(Self.listing),
            .transportThenStream("RZCX61HDS1H\n"),
            .transportThenStream(Self.xiaomiSays),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeAdb)
        let away = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let back = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(away.devices, [])
        XCTAssertEqual(back.devices.map(\.phoneSerial), ["RZCX61HDS1H"])
        XCTAssertEqual(back.devices.map(\.manufacturer), ["Xiaomi"])
        XCTAssertEqual(back.devices.map(\.phoneName), ["Redmi Note 14"])
        await running.runtime.shutdown()
    }

    /// Who made it is asked of a phone on the cable as well, and once there
    /// too — by the owner's word of 2026-10-14, «в карточке писать вендора». The
    /// serial is not: on the cable the server already calls it by the serial.
    func testAPhoneOnTheCableIsAskedWhoMadeItOnce() async throws {
        let listing = "RZCX61HDS1H            device usb:0-1 product:a55xnsxx model:SM_A556E"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing),
            .transportThenStream(Self.samsungSays),
            .host(Self.version), .host(listing),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let first = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let again = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(first.devices.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(again.devices.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
            "host:version", "host:devices-l",
        ])
        await running.runtime.shutdown()
    }

    /// What the phone says about itself is no answer when the ask failed, and
    /// the phone is asked again once `serialRetry` has passed. Kept as «said
    /// nothing», its card stood without a maker, a name and an Android for as
    /// long as it stayed listed (`2026-11-05-serialno-retry-handoff-archive.md`).
    func testAFailedAskOfWhatThePhoneSaysIsAskedAgainAfterAWhile() async throws {
        let listing = "RZCX61HDS1H            device usb:0-1 product:a55xnsxx model:SM_A556E"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing),
            .transportThenFail("device offline"),
            .host(Self.version), .host(listing),
            .host(Self.version), .host(listing),
            .transportThenStream(Self.samsungSays),
            .host(Self.version), .host(listing),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let failed = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let soon = try Self.facts(in: await running.daemon.handle(.describeAdb))
        fixture.clock.advance(by: LiveHelperDaemon.serialRetry + 1)
        let later = try Self.facts(in: await running.daemon.handle(.describeAdb))
        fixture.clock.advance(by: LiveHelperDaemon.serialRetry + 1)
        let kept = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(failed.devices.map(\.manufacturer), [nil])
        XCTAssertEqual(soon.devices.map(\.manufacturer), [nil])
        XCTAssertEqual(later.devices.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(kept.devices.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
            "host:version", "host:devices-l",
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
            "host:version", "host:devices-l",
        ])
        await running.runtime.shutdown()
    }

    /// An emulator travels to the panel with the name of its AVD, which is
    /// what tells it from another emulator: the server lists both as
    /// `sdk_gphone…` on a port, and their serials are one and the same.
    func testAnEmulatorTravelsWithItsAvdName() async throws {
        let listing = "emulator-5554 device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 transport_id:3"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing),
            .transportThenStream("Google\n\n16\n36\nMedium_Phone_API_36.1\n\nsdk_gphone64_arm64\n"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let response = try await running.daemon.handle(.describeAdb)
        let facts = try Self.facts(in: response)

        XCTAssertEqual(facts.devices.map(\.avdName), ["Medium_Phone_API_36.1"])
        XCTAssertEqual(facts.devices.map(\.phoneSerial), [nil])
        guard case let .array(devices)? = response.payload["devices"],
              case let .object(device)? = devices.first else {
            return XCTFail("no devices on the wire")
        }
        XCTAssertEqual(device["avd_name"], .string("Medium_Phone_API_36.1"))
        await running.runtime.shutdown()
    }

    /// An emulator stopped and another started on its port between two
    /// listings keeps the name `emulator-5554`, and only the connection's
    /// number says it is another device. What the first one said must not be
    /// the second one's: its AVD is the key of a lease.
    func testAnotherEmulatorOnThePortIsAskedAgain() async throws {
        let first = "emulator-5554 device product:sdk_gphone_arm64 model:sdk_gphone_arm64 transport_id:3"
        let second = "emulator-5554 device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 transport_id:4"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(first),
            .transportThenStream("Google\n\n11\n30\n\nPixel_4\nsdk_gphone_arm64\n"),
            .host(Self.version), .host(first),
            .transportThenStream("Google\n\n11\n30\n\nPixel_4\nsdk_gphone_arm64\n"),
            .host(Self.version), .host(second),
            .transportThenStream("Google\n\n16\n36\nMedium_Phone_API_36.1\n\nsdk_gphone64_arm64\n"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let pixel = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let still = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let medium = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(pixel.devices.map(\.avdName), ["Pixel_4"])
        XCTAssertEqual(still.devices.map(\.avdName), ["Pixel_4"])
        XCTAssertEqual(medium.devices.map(\.avdName), ["Medium_Phone_API_36.1"])
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
        ])
        await running.runtime.shutdown()
    }

    /// A new adb server numbers its connections from 1 again, so an emulator
    /// swapped on its port while the server restarted can come back under the
    /// very connection the old one had. Only asking tells them apart, and an
    /// emulator is asked at every listing: it is on this Mac and answers at
    /// once.
    func testAnEmulatorIsAskedAtEveryListing() async throws {
        let listing = "emulator-5554 device product:sdk_gphone_arm64 model:sdk_gphone_arm64 transport_id:1"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing),
            .transportThenStream("Google\n\n11\n30\n\nPixel_4\nsdk_gphone_arm64\n"),
            .host(Self.version), .host(listing),
            .transportThenStream("Google\n\n16\n36\nMedium_Phone_API_36.1\n\nsdk_gphone64_arm64\n"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let pixel = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let medium = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(pixel.devices.map(\.avdName), ["Pixel_4"])
        XCTAssertEqual(medium.devices.map(\.avdName), ["Medium_Phone_API_36.1"])
        await running.runtime.shutdown()
    }

    /// The panel keeps a row for a leased AVD that is not running, and offers
    /// to show an emulator's window only where there is one: both come with
    /// the facts, from the AVD folder and the emulator's own command line.
    func testTheFactsNameTheAvdsAndWhichEmulatorHasAWindow() async throws {
        let listing = "emulator-5554 device product:sdk_gphone_arm64 model:sdk_gphone_arm64 transport_id:1"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing),
            .transportThenStream("Google\n\n11\n30\n\nPixel_4\nsdk_gphone_arm64\n"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        fixture.virtualDevices = VirtualDevices(
            avdNames: { ["Medium_Phone_API_36.1", "Pixel_4"] },
            avdWindows: { ["Pixel_4": true] }
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(facts.avds, ["Medium_Phone_API_36.1", "Pixel_4"])
        XCTAssertEqual(facts.devices.map(\.avdWindow), [true])
        await running.runtime.shutdown()
    }

    /// An emulator that has not said its AVD — still booting, or slower than
    /// the ask's deadline — is asked again at the next listing rather than
    /// remembered as having nothing to say: without the name it cannot be
    /// leased at all.
    func testAnEmulatorThatSaidNoAvdIsAskedAgain() async throws {
        let listing = "emulator-5554 device product:sdk_gphone_arm64 model:sdk_gphone_arm64 transport_id:3"
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing),
            .transportThenStream(""),
            .host(Self.version), .host(listing),
            .transportThenStream("Google\n\n11\n30\n\nPixel_4\nsdk_gphone_arm64\n"),
            .host(Self.version), .host(listing),
            .transportThenStream(""),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let silent = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let named = try Self.facts(in: await running.daemon.handle(.describeAdb))
        let again = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(silent.devices.map(\.avdName), [nil])
        XCTAssertEqual(named.devices.map(\.avdName), ["Pixel_4"])
        // An ask that came back empty takes nothing away: the connection is
        // the same, and the row keeps its name rather than flickering.
        XCTAssertEqual(again.devices.map(\.avdName), ["Pixel_4"])
        XCTAssertEqual(server.requests.filter { $0.last == AdbActions.aboutThePhone }.count, 3)
        await running.runtime.shutdown()
    }

    /// The press that moves a phone off the cable writes down who made it, so
    /// the row it leaves behind says it after the phone has gone. Asked on the
    /// cable, where the phone has just come back from its restart.
    func testTheSwitchToWifiRemembersWhoMadeThePhone() async throws {
        let cable = "RZCX61HDS1H  device usb:0-1 model:SM_A556E"
        let server = try AdbServerDouble(answers: [
            .host(cable),
            .transportThenStream("    inet 192.168.14.184/23 brd 192.168.15.255\n"),
            .transportThenStream("restarting in TCP mode port: 5555\n"),
            .host(cable),
            .host("connected to 192.168.14.184:5555"),
            .host(cable),
            .transportThenStream(Self.samsungSays),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(
            .connectDeviceOverWifi(serial: "RZCX61HDS1H", port: 5555)
        )

        let store = try await running.daemon.requireStore().persistence
        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered.map(\.serial), ["RZCX61HDS1H"])
        XCTAssertEqual(remembered.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(remembered.map(\.phoneName), ["Galaxy A55 5G"])
        XCTAssertEqual(remembered.map(\.androidRelease), ["16"])
        XCTAssertEqual(remembered.map(\.androidSdk), [36])
        XCTAssertEqual(server.requests.last, [
            "host:transport:RZCX61HDS1H", AdbActions.aboutThePhone,
        ])
        await running.runtime.shutdown()
    }

    /// And the press that reconnects at a known address asks too, because what
    /// it writes down outlives the connection.
    ///
    /// The server names a device reached this way by its address, so without
    /// this the row it leaves behind is called by an IP — which is exactly what
    /// the owner found in the block on 2026-09-22, beside a second phone of the
    /// same model called by its serial.
    func testAReconnectRemembersThePhoneBySerialRatherThanItsAddress() async throws {
        let server = try AdbServerDouble(answers: [
            .host("connected to \(Self.address)"),
            .host(Self.listing),
            .transportThenStream("RZCXC0LYZ8Y\n"),
            .transportThenStream(Self.samsungSays),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.connectDeviceAtAddress(address: Self.address))

        let store = try await running.daemon.requireStore().persistence
        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered.map(\.serial), ["RZCXC0LYZ8Y"])
        XCTAssertEqual(remembered.map(\.address), [Self.address])
        XCTAssertEqual(remembered.map(\.model), ["SM_A556E"])
        XCTAssertEqual(remembered.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(remembered.map(\.phoneName), ["Galaxy A55 5G"])
        await running.runtime.shutdown()
    }

    /// A phone that will not say its serial keeps the address for a name: that
    /// is at least where it answered, and the press it came from worked.
    func testAPhoneThatSaysNoSerialIsRememberedByItsAddress() async throws {
        let server = try AdbServerDouble(answers: [
            .host("connected to \(Self.address)"),
            .host(Self.listing),
            .transportThenFail("device offline"),
            .transportThenFail("device offline"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.connectDeviceAtAddress(address: Self.address))

        let store = try await running.daemon.requireStore().persistence
        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered.map(\.serial), [Self.address])
        XCTAssertEqual(remembered.map(\.address), [Self.address])
        await running.runtime.shutdown()
    }

    /// A phone that already has a name keeps it when the press cannot learn
    /// one.
    ///
    /// What the press asks of the phone can go unanswered — a shell that says
    /// nothing, a transport that dies mid-question — and the address is then
    /// the only name left to write. But the row being reconnected already
    /// carried a name, learnt at this very address, and a press that learnt
    /// nothing has no business erasing it. That is how the owner's phone lost
    /// its own serial on 2026-09-22: the build of the morning did not ask at
    /// all, and the write put an IP where `RZCXC0LYZ8Y` had stood.
    func testAPhoneThatSaysNoSerialKeepsTheNameItIsKnownBy() async throws {
        let server = try AdbServerDouble(answers: [
            .host("connected to \(Self.address)"),
            .host(Self.listing),
            .transportThenFail("device offline"),
            .transportThenFail("device offline"),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        let store = try await running.daemon.requireStore().persistence
        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y",
            model: "SM_A556E",
            manufacturer: "samsung",
            phoneName: "Galaxy A55 5G",
            androidRelease: "16",
            androidSdk: 36,
            address: Self.address,
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))

        _ = try await running.daemon.handle(.connectDeviceAtAddress(address: Self.address))

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered.map(\.serial), ["RZCXC0LYZ8Y"])
        XCTAssertEqual(remembered.map(\.address), [Self.address])
        // And so does what it said of itself: the same phone, by the same name,
        // was not made by somebody else since, nor renamed by a press that
        // heard nothing.
        XCTAssertEqual(remembered.map(\.manufacturer), ["samsung"])
        XCTAssertEqual(remembered.map(\.phoneName), ["Galaxy A55 5G"])
        XCTAssertEqual(remembered.map(\.androidSdk), [36])
        // The name is the old one, the moment is this press: it worked, and
        // that is what the memory is for.
        XCTAssertEqual(
            remembered.map(\.rememberedAt),
            [Date(timeIntervalSince1970: 2_000_000_000)]
        )
        await running.runtime.shutdown()
    }

    /// The three rows of one phone the owner met on 2026-09-23.
    ///
    /// He pressed «Wi-Fi», the phone moved to another network a minute later,
    /// and the server went on listing the transport it could no longer reach.
    /// The phone is on the cable; the dead address is not a second phone.
    ///
    /// Which phone that address was for comes from the memory here rather than
    /// from the answer the phone gave — the ask is only ever made of a device
    /// the server calls `device`, and a helper started after the address died
    /// never heard it speak. The memory outlives both.
    func testADeadAddressOfAPhoneOnTheCableDoesNotStandInTheList() async throws {
        let listing = """
            RZCXC0LYZ8Y            device usb:0-1 product:a55xnsxx model:SM_A556E
            192.168.16.224:5555    offline product:a55xnsxx model:SM_A556E
            """
        let server = try AdbServerDouble(answers: [
            .host(Self.version), .host(listing), .transportThenStream(Self.samsungSays),
        ])
        defer { server.stop() }
        let fixture = try DaemonFixture()
        fixture.adbServerPort = server.port
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        let store = try await running.daemon.requireStore().persistence
        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y",
            model: "SM_A556E",
            address: "192.168.16.224:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))

        let facts = try Self.facts(in: await running.daemon.handle(.describeAdb))

        XCTAssertEqual(facts.devices.map(\.serial), ["RZCXC0LYZ8Y"])
        XCTAssertEqual(facts.remembered, [])
        // Nor is a dead address asked who it is: it has no shell to answer
        // with, and the question would stand its deadline in front of the
        // panel's next one. The phone on the cable is asked who made it.
        XCTAssertEqual(server.requests.map(\.last), [
            "host:version", "host:devices-l", AdbActions.aboutThePhone,
        ])
        XCTAssertEqual(server.requests.map(\.first)[2], "host:transport:RZCXC0LYZ8Y")
        await running.runtime.shutdown()
    }

    /// The press that takes a phone out of the block, by the owner's word of
    /// 2026-09-23. Nothing else prunes these rows, so without it a phone he has
    /// finished with stands in the list as long as saqlume is installed.
    ///
    /// No adb server is touched: what it undoes is a row in the database, and
    /// the press is worth having exactly when the server is gone — that is when
    /// the block is nothing but remembered rows.
    func testForgettingAnAddressTakesItsRowAndLeavesTheRest() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        let store = try await running.daemon.requireStore().persistence
        let kept = RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y",
            model: "SM_A556E",
            address: Self.address,
            rememberedAt: Date(timeIntervalSince1970: 2)
        )
        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        try await store.rememberAdbAddress(kept)

        let response = try await running.daemon.handle(
            .forgetAdbAddress(address: "192.168.14.184:5555")
        )

        XCTAssertEqual(response.type, "adb_forgotten")
        let facts = try Self.facts(in: await running.daemon.handle(.describeAdb))
        XCTAssertEqual(facts.remembered, [kept])
        await running.runtime.shutdown()
    }

    /// An address that worked once travels back to the panel beside the live
    /// list, and only while that phone is missing from it.
    func testARememberedAddressRidesAlongWhileItsPhoneIsAway() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        let remembered = RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        )
        let store = try await running.daemon.requireStore().persistence
        try await store.rememberAdbAddress(remembered)

        let response = try await running.daemon.handle(.describeAdb)

        let facts = try ProtocolCodec.decodeDomain(AdbFacts.self, from: response.payload)
        XCTAssertEqual(facts.remembered, [remembered])
        await running.runtime.shutdown()
    }
}
