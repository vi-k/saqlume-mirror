import Foundation
import XCTest
@testable import SaqlumeCore

/// The one iOS route as the daemon answers it.
///
/// The fixture points at a path with no socket on it, so a case that says
/// nothing about `usbmuxd` is about a machine with nothing plugged in — and can
/// never reach the daemon of the machine running the tests. A case that needs
/// one hands the fixture the path of its own `UsbmuxDouble`.
final class LiveHelperDaemonIosTests: XCTestCase {
    private static let udid = "00008110-001600DE0E0B801E"
    private static let phone = UsbmuxDeviceEntry(id: 13, udid: udid, link: .usb)
    /// The same phone on Wi-Fi sync, where `usbmuxd` hands it a new number on
    /// every attachment and the panel keeps knowing it by the UDID.
    private static let overTheAir = UsbmuxDeviceEntry(id: 14, udid: udid, link: .network)
    private static let said = [
        "DeviceName": "iPhone (nashol)",
        "MarketingName": "iPhone 13 mini",
        "ProductType": "iPhone14,4",
        "ProductVersion": "26.6.2",
    ]

    private static func facts(in response: HelperRouteResponse) throws -> IosFacts {
        try ProtocolCodec.decodeDomain(IosFacts.self, from: response.payload)
    }

    func testDescribeIosSaysNothingWhenNothingIsAttached() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let response = try await running.daemon.handle(.describeIos)

        XCTAssertEqual(response.type, "ios_facts")
        XCTAssertEqual(try Self.facts(in: response).devices, [])
        await running.runtime.shutdown()
    }

    /// The name is the phone's own, which is where iOS differs from adb: an
    /// Android phone has a model and a sticker, an iPhone has what its owner
    /// called it. The model comes from the phone too — `MarketingName` — so
    /// nothing here ships a table of model codes that would go stale.
    func testAnAttachedPhoneIsNamedByWhatItSaysOfItself() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .lockdown(Self.said),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.udid), [Self.udid])
        XCTAssertEqual(facts.devices.map(\.link), ["usb"])
        XCTAssertEqual(facts.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(facts.devices.map(\.model), ["iPhone 13 mini"])
        XCTAssertEqual(facts.devices.map(\.systemVersion), ["26.6.2"])
        XCTAssertEqual(usbmux.requests, [["ListDevices"], [
            "Connect", "DeviceName", "MarketingName", "ProductType", "ProductVersion",
        ]])
        await running.runtime.shutdown()
    }

    /// A phone too old for a marketing name is called by the model code, which
    /// is the only other thing it has to offer.
    func testAPhoneWithoutAMarketingNameKeepsItsModelCode() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]),
            .lockdown(["DeviceName": "iPhone", "ProductType": "iPhone11,2"]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.model), ["iPhone11,2"])
        XCTAssertNil(facts.devices.first?.systemVersion)
        await running.runtime.shutdown()
    }

    /// Asked once per device: the block asks these facts every three seconds
    /// while the panel is open, and a name does not change under a phone lying
    /// on the desk.
    func testThePhoneIsAskedForItsNameOncePerDevice() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .lockdown(Self.said),
            .devices([Self.phone]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let first = try Self.facts(in: await running.daemon.handle(.describeIos))
        let again = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(first.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(again.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(usbmux.requests.map(\.first), ["ListDevices", "Connect", "ListDevices"])
        await running.runtime.shutdown()
    }

    /// And a phone on the cable that said nothing is asked again at once.
    ///
    /// Its silence is the ordinary temporary kind — locked, or not yet told to
    /// trust this Mac — so the name appears by itself the moment its owner
    /// unlocks the phone. Down the cable that costs nothing but the six
    /// milliseconds of the question. Over the network it costs the row itself,
    /// which is why the network half waits instead:
    /// `testASilentPhoneOnTheNetworkIsLeftAloneForAMinute`.
    func testAPhoneOnTheCableThatSaidNothingIsAskedAgain() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .connectRefused(2),
            .devices([Self.phone]), .lockdown(Self.said),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let silent = try Self.facts(in: await running.daemon.handle(.describeIos))
        let spoken = try Self.facts(in: await running.daemon.handle(.describeIos))

        // Still a row, because the UDID is a device whatever it says of itself.
        XCTAssertEqual(silent.devices.map(\.udid), [Self.udid])
        XCTAssertNil(silent.devices.first?.name)
        XCTAssertEqual(spoken.devices.map(\.name), ["iPhone (nashol)"])
        await running.runtime.shutdown()
    }

    /// A phone that left the list for a moment keeps the name it already gave.
    ///
    /// The memory used to be cleared by absence, and over Wi-Fi that turned one
    /// lost conversation into a loop: `usbmuxd` drops a network device the
    /// moment a conversation with it is abandoned, Bonjour brings it back
    /// seconds later, the cleared memory asks again, the sleeping phone misses
    /// the two-second deadline, and the drop repeats. The owner's iPhone spent
    /// 2026-09-23 attaching 323 times and was off the panel for an hour, until
    /// a cable made macOS resolve it afresh. Discussed in
    /// `docs/records/2026-09-23-an-iphone-that-only-the-cable-brought-back-report.md`.
    func testAPhoneThatLeftForAMomentKeepsTheNameItGave() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .lockdown(Self.said),
            .devices([]),
            .devices([Self.phone]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeIos)
        let away = try Self.facts(in: await running.daemon.handle(.describeIos))
        let back = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(away.devices, [])
        XCTAssertEqual(back.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(
            usbmux.requests.map(\.first),
            ["ListDevices", "Connect", "ListDevices", "ListDevices"]
        )
        await running.runtime.shutdown()
    }

    /// A phone on the network is never spoken to at all, whatever is or is not
    /// known about it.
    ///
    /// Over Wi-Fi a question is not free: `usbmuxd` reaches the phone through a
    /// Bonjour record, and one that goes unanswered takes the record down with
    /// it — the row leaves the panel until the network says something new,
    /// which was an hour on 2026-09-23. So the row is drawn from what the cable
    /// once learnt, and from nothing else. A phone never plugged into this Mac
    /// is drawn by its UDID, which is at least true.
    func testAPhoneOnTheNetworkIsNeverSpokenTo() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.overTheAir]),
            .devices([Self.overTheAir]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let first = try Self.facts(in: await running.daemon.handle(.describeIos))
        fixture.clock.advance(by: 3_600)
        let later = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(first.devices.map(\.udid), [Self.udid])
        XCTAssertNil(first.devices.first?.name)
        XCTAssertNil(later.devices.first?.name)
        XCTAssertEqual(usbmux.requests.map(\.first), ["ListDevices", "ListDevices"])
        await running.runtime.shutdown()
    }

    /// And a name learnt on the cable outlives the run that learnt it: it is
    /// written to the database, and the next helper draws the Wi-Fi row from
    /// there without a word to the phone.
    func testANameRememberedBeforeThisRunIsDrawnOverWiFi() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([Self.overTheAir])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        let earlier = try await PersistentPersistence.open(at: fixture.databaseURL)
        try await earlier.rememberIosDevice(RememberedIosDevice(
            udid: Self.udid,
            details: IosDeviceDetails(
                name: "iPhone (nashol)",
                model: "iPhone 13 mini",
                systemVersion: "26.6.2"
            ),
            rememberedAt: Date(timeIntervalSince1970: 1_000)
        ))
        await earlier.close()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(facts.devices.map(\.model), ["iPhone 13 mini"])
        XCTAssertEqual(facts.devices.map(\.link), ["network"])
        XCTAssertEqual(usbmux.requests.map(\.first), ["ListDevices"])
        await running.runtime.shutdown()
    }

    /// What the cable learns is written down as it is learnt.
    func testWhatThePhoneSaidOnTheCableIsWrittenDown() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .lockdown(Self.said),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeIos)
        // Read back through a connection of this case's own, which is what the
        // next run of the helper will be.
        let later = try await PersistentPersistence.open(at: fixture.databaseURL)
        let remembered = try await later.rememberedIosDevices()
        await later.close()

        XCTAssertEqual(remembered.map(\.udid), [Self.udid])
        XCTAssertEqual(remembered.first?.details.name, "iPhone (nashol)")
        XCTAssertEqual(remembered.first?.details.model, "iPhone 13 mini")
        await running.runtime.shutdown()
    }

    /// A rename arrives down the cable, five minutes after the last question.
    /// Sooner would mean asking a phone on every question of the panel's;
    /// later is a stale name under a phone nobody renamed.
    func testAPhoneRenamedOnTheCableIsAskedAgainAfterFiveMinutes() async throws {
        var renamed = Self.said
        renamed["DeviceName"] = "iPhone Виктора"
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .lockdown(Self.said),
            .devices([Self.phone]),
            .devices([Self.phone]), .lockdown(renamed),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeIos)
        fixture.clock.advance(by: 299)
        let tooSoon = try Self.facts(in: await running.daemon.handle(.describeIos))
        fixture.clock.advance(by: 2)
        let asked = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(tooSoon.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(asked.devices.map(\.name), ["iPhone Виктора"])
        await running.runtime.shutdown()
    }

    /// A phone that has gone stays in the answer, apart from the attached ones,
    /// with what it said — and leaves that list the moment it is back.
    ///
    /// By the owner's word of 2026-09-25: a phone on Wi-Fi sync attached 111
    /// times between 14:27 and 15:17 that day, and its row came and went with
    /// it. One row per phone either way, as with adb — a remembered row beside
    /// the attached one would say the same thing twice.
    func testAPhoneThatHasGoneIsRememberedUntilItIsBack() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.phone]), .lockdown(Self.said),
            .devices([]),
            .devices([Self.overTheAir]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let attached = try Self.facts(in: await running.daemon.handle(.describeIos))
        let away = try Self.facts(in: await running.daemon.handle(.describeIos))
        let back = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(attached.remembered, [])
        XCTAssertEqual(away.devices, [])
        XCTAssertEqual(away.remembered, [RememberedIosDeviceFact(
            udid: Self.udid,
            details: IosDeviceDetails(
                name: "iPhone (nashol)", model: "iPhone 13 mini", systemVersion: "26.6.2"
            )
        )])
        XCTAssertEqual(back.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(back.remembered, [])
        await running.runtime.shutdown()
    }

    /// And one remembered by an earlier run stands there before it has been
    /// seen at all in this one — which is the ordinary morning.
    func testAPhoneRememberedBeforeThisRunStandsWhileAway() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        try await Self.remember(Self.udid, named: "iPhone (nashol)", in: fixture)
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.remembered.map(\.udid), [Self.udid])
        XCTAssertEqual(facts.remembered.map(\.name), ["iPhone (nashol)"])
        await running.runtime.shutdown()
    }

    /// A phone that never said anything is not kept: there is nothing to draw
    /// it by but a UDID, and nothing to write down.
    func testAPhoneThatNeverSaidItsNameIsNotRemembered() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([Self.overTheAir]),
            .devices([]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeIos)
        let away = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(away.devices, [])
        XCTAssertEqual(away.remembered, [])
        await running.runtime.shutdown()
    }

    /// The press that takes an iPhone out of the block: its row in the
    /// database goes, the phone leaves the answer, and another phone stays.
    func testForgettingAPhoneTakesItOutAndLeavesTheRest() async throws {
        let other = "00008030-000A1B2C3D4E5F60"
        let usbmux = try UsbmuxDouble(answers: [.devices([]), .devices([])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        try await Self.remember(Self.udid, named: "iPhone (nashol)", in: fixture)
        try await Self.remember(other, named: "iPad", in: fixture)
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let before = try Self.facts(in: await running.daemon.handle(.describeIos))
        let response = try await running.daemon.handle(.forgetIosDevice(udid: Self.udid))
        let after = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(before.remembered.map(\.udid), [other, Self.udid])
        XCTAssertEqual(response.type, "ios_forgotten")
        XCTAssertEqual(after.remembered.map(\.udid), [other])
        let later = try await PersistentPersistence.open(at: fixture.databaseURL)
        let kept = try await later.rememberedIosDevices()
        await later.close()
        XCTAssertEqual(kept.map(\.udid), [other])
        await running.runtime.shutdown()
    }

    /// And forgotten in the memory the rows are drawn from, not only in the
    /// table: a phone still about comes back by its UDID, having said nothing
    /// to this Mac since it was forgotten, and does not stay once it goes.
    func testAForgottenPhoneComesBackWithoutItsName() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([]),
            .devices([Self.overTheAir]),
            .devices([]),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        try await Self.remember(Self.udid, named: "iPhone (nashol)", in: fixture)
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await running.daemon.handle(.describeIos)
        _ = try await running.daemon.handle(.forgetIosDevice(udid: Self.udid))
        let back = try Self.facts(in: await running.daemon.handle(.describeIos))
        let gone = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(back.devices.map(\.udid), [Self.udid])
        XCTAssertNil(back.devices.first?.name)
        XCTAssertEqual(gone.remembered, [])
        await running.runtime.shutdown()
    }

    /// A press on a phone nobody remembers any more changes nothing, and a
    /// press that changed nothing has nothing to report.
    func testForgettingAPhoneNobodyRemembersIsQuiet() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let response = try await running.daemon.handle(.forgetIosDevice(udid: Self.udid))

        XCTAssertEqual(response.type, "ios_forgotten")
        await running.runtime.shutdown()
    }

    /// What a cable once taught this Mac, written the way the helper writes it,
    /// before the helper under test starts.
    private static func remember(
        _ udid: String,
        named name: String,
        in fixture: DaemonFixture
    ) async throws {
        let earlier = try await PersistentPersistence.open(at: fixture.databaseURL)
        try await earlier.rememberIosDevice(RememberedIosDevice(
            udid: udid,
            details: IosDeviceDetails(name: name, model: nil, systemVersion: nil),
            rememberedAt: Date(timeIntervalSince1970: 1_000)
        ))
        await earlier.close()
    }

    /// A phone on Wi-Fi sync is the same phone in another place, and the mark in
    /// its row is the only thing that differs.
    func testADeviceOverTheNetworkIsMarkedAsSuch() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([Self.overTheAir])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.link), ["network"])
        await running.runtime.shutdown()
    }

    /// And the same phone in both places at once is one row all the same.
    ///
    /// This is what the owner's Mac answered the moment he ticked Wi-Fi sync in
    /// Finder with the cable still in: two entries under one UDID. Rows are
    /// keyed by the UDID, so the second one did not double the phone — it
    /// blanked the block. The cable is the one kept, and the phone is asked its
    /// name once rather than down both channels.
    func testAPhoneInBothPlacesAtOnceIsOneRowAskedOnce() async throws {
        let usbmux = try UsbmuxDouble(answers: [
            .devices([
                UsbmuxDeviceEntry(id: 14, udid: Self.udid, link: .network),
                Self.phone,
            ]),
            .lockdown(Self.said),
        ])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.udid), [Self.udid])
        XCTAssertEqual(facts.devices.map(\.link), ["usb"])
        XCTAssertEqual(facts.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(usbmux.requests.map(\.first), ["ListDevices", "Connect"])
        await running.runtime.shutdown()
    }

    // MARK: - What Xcode says

    private static func xcodeSays(
        tunnel: String,
        transport: String?,
        mode: String? = "enabled"
    ) throws -> RunLog {
        RunLog(writing: try CoreDeviceActionsTests.listing([
            CoreDeviceActionsTests.device(udid, mode: mode, tunnel: tunnel, transport: transport),
        ]))
    }

    /// Every simulator the panel may draw a row for, stopped ones too: a
    /// pinned or leased simulator keeps its row and its name while off.
    func testTheSimulatorsTravelBesideThePhones() async throws {
        let fixture = try DaemonFixture()
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(), listing: ListingLog(answer: Self.twoSimulators), simctl: true
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices, [])
        XCTAssertEqual(facts.simulators, [
            IosSimulatorFact(udid: "BENCH", name: "HisBible bench", systemVersion: "26.5", booted: true),
            IosSimulatorFact(udid: "SEVENTEEN", name: "iPhone 17", systemVersion: "26.5", booted: false),
        ])
        await running.runtime.shutdown()
    }

    /// A `simctl` that fails before it ever answered is no simulators, and
    /// the phones are drawn all the same.
    func testASimctlThatFailsLeavesNoSimulators() async throws {
        let fixture = try DaemonFixture()
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(),
            listing: ListingLog(outcome: CommandOutcome(exitStatus: 1, standardError: "no")), simctl: true
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.simulators, [])
        await running.runtime.shutdown()
    }

    /// A `simctl` that answered once and then misses its time keeps what it
    /// said: a pinned simulator that is off has a row only while it is
    /// listed, and on 2026-11-06 it went from the panel and came back with
    /// every `xcode_timed_out` — 38 of them in three hours on a loaded Mac.
    func testASimctlThatTimesOutKeepsTheSimulatorsItListed() async throws {
        let fixture = try DaemonFixture()
        let listing = ListingLog(answer: Self.twoSimulators)
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(), listing: listing, simctl: true
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        let listed = try Self.facts(in: await running.daemon.handle(.describeIos)).simulators

        listing.timeOut()
        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(listed.count, 2)
        XCTAssertEqual(facts.simulators, listed)
        await running.runtime.shutdown()
    }

    static let twoSimulators = Data("""
    {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
      {"udid": "SEVENTEEN", "name": "iPhone 17", "state": "Shutdown", "isAvailable": true},
      {"udid": "BENCH", "name": "HisBible bench", "state": "Booted", "isAvailable": true}
    ]}}
    """.utf8)

    /// What `flutter run` decides by, beside the row it is about.
    func testAnAttachedPhoneCarriesWhatXcodeSaysOfIt() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([Self.overTheAir])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        let runs = try Self.xcodeSays(tunnel: "disconnected", transport: "localNetwork", mode: nil)
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.xcode), [XcodeDeviceFacts(
            developerMode: "unknown", paired: true, reach: .network
        )])
        XCTAssertEqual(runs.calls.count, 1)
        await running.runtime.shutdown()
    }

    /// 2026-09-26 23:12: `usbmuxd` had dropped the phone at 23:05:17 and
    /// CoreDevice still reached it. The row is about debugging, by the owner's
    /// word of that day, so the phone is lit, by the link Xcode uses.
    func testARememberedPhoneXcodeReachesIsLit() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        try await Self.remember(Self.udid, named: "iPhone (nashol)", in: fixture)
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root,
            runs: try Self.xcodeSays(tunnel: "disconnected", transport: "localNetwork")
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.remembered, [])
        XCTAssertEqual(facts.devices.map(\.udid), [Self.udid])
        XCTAssertEqual(facts.devices.map(\.link), ["network"])
        XCTAssertEqual(facts.devices.map(\.name), ["iPhone (nashol)"])
        XCTAssertEqual(facts.devices.first?.xcode?.developerMode, "enabled")
        // Lit, and never spoken to: it is not on the cable.
        XCTAssertEqual(usbmux.requests.map(\.first), ["ListDevices"])
        await running.runtime.shutdown()
    }

    /// One Xcode cannot reach stays dim, and says what Xcode knows of it.
    func testARememberedPhoneXcodeCannotReachStaysRemembered() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        try await Self.remember(Self.udid, named: "iPhone (nashol)", in: fixture)
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root,
            runs: try Self.xcodeSays(tunnel: "unavailable", transport: nil)
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices, [])
        XCTAssertEqual(facts.remembered.map(\.xcode), [XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: nil
        )])
        await running.runtime.shutdown()
    }

    /// A phone this helper has never known is not drawn, however well Xcode
    /// knows it: the list is `usbmuxd`'s and the helper's memory, as decided on
    /// 2026-09-22 — CoreDevice remembers phones gone for a year.
    func testAPhoneOnlyXcodeKnowsIsNotDrawn() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([Self.phone]), .lockdown(Self.said)])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root,
            runs: RunLog(writing: try CoreDeviceActionsTests.listing([
                CoreDeviceActionsTests.device(
                    "00008101-001E74441E03001E", mode: "enabled",
                    tunnel: "disconnected", transport: "localNetwork"
                ),
            ]))
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.udid), [Self.udid])
        XCTAssertEqual(facts.devices.map(\.xcode), [nil])
        XCTAssertEqual(facts.remembered, [])
        await running.runtime.shutdown()
    }

    // MARK: - What `xcdevice` lists

    /// A remembered phone CoreDevice reaches over the network, an Xcode with
    /// `xcdevice`, and enough empty listings from `usbmuxd` for every question
    /// a case asks.
    private func reachedPhone(
        listing: ListingLog,
        tunnel: String = "disconnected",
        transport: String? = "localNetwork"
    ) async throws -> (DaemonFixture, UsbmuxDouble) {
        let usbmux = try UsbmuxDouble(answers: Array(repeating: .devices([]), count: 8))
        let fixture = try DaemonFixture()
        try await Self.remember(Self.udid, named: "iPhone (nashol)", in: fixture)
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root,
            runs: try Self.xcodeSays(tunnel: tunnel, transport: transport),
            listing: listing
        )
        return (fixture, usbmux)
    }

    private static func listed(_ daemon: LiveHelperDaemon) async throws -> Bool? {
        let said = try facts(in: await daemon.handle(.describeIos))
        return (said.devices.first?.xcode ?? said.remembered.first?.xcode)?.listed
    }

    /// 2026-10-07 10:23–10:31: CoreDevice reached the phone, `xcdevice` did
    /// not, and Flutter listed no wireless device under a lit row. The word
    /// is not waited for — the tool takes seconds — so the first answer goes
    /// without it and the next one has it.
    func testAPhoneXcodeReachesAndDoesNotListSaysSo() async throws {
        let listing = try ListingLog([Self.udid: false])
        let (fixture, usbmux) = try await reachedPhone(listing: listing)
        defer { usbmux.stop() }
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let first = try Self.facts(in: await running.daemon.handle(.describeIos))
        XCTAssertEqual(first.devices.map(\.xcode), [XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: .network
        )])
        await running.daemon.xcdeviceQuestion?.value

        let second = try Self.facts(in: await running.daemon.handle(.describeIos))
        XCTAssertEqual(second.devices.map(\.xcode), [XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: .network, listed: false
        )])
        XCTAssertEqual(listing.calls.count, 1)
        await running.runtime.shutdown()
    }

    /// The list is the whole of what Flutter draws from: a phone it does not
    /// mention at all is not listed.
    func testAPhoneTheListDoesNotMentionIsNotListed() async throws {
        let listing = try ListingLog(["ANOTHER": true])
        let (fixture, usbmux) = try await reachedPhone(listing: listing)
        defer { usbmux.stop() }
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        _ = try await Self.listed(running.daemon)
        await running.daemon.xcdeviceQuestion?.value

        let listed = try await Self.listed(running.daemon)
        XCTAssertEqual(listed, false)
        await running.runtime.shutdown()
    }

    /// The word is kept, and a kept word has a life: asked again only after
    /// `xcdeviceRefresh`, what the phone does meanwhile arrives with the next
    /// question, and a panel opened after its freshness is past says nothing
    /// rather than what was true then.
    func testTheListIsAskedAgainOnlyWhenItsWordIsOld() async throws {
        let listing = try ListingLog([Self.udid: false])
        let (fixture, usbmux) = try await reachedPhone(listing: listing)
        defer { usbmux.stop() }
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        _ = try await Self.listed(running.daemon)
        await running.daemon.xcdeviceQuestion?.value

        // Three seconds later nothing is started, and the word stands.
        try listing.say([Self.udid: true])
        fixture.clock.advance(by: 3)
        var listed = try await Self.listed(running.daemon)
        XCTAssertEqual(listed, false)
        XCTAssertEqual(listing.calls.count, 1)

        // Past the refresh the old word is still the answer, and the question
        // that goes out beside it brings the new one.
        fixture.clock.advance(by: 12)
        listed = try await Self.listed(running.daemon)
        XCTAssertEqual(listed, false)
        await running.daemon.xcdeviceQuestion?.value
        listed = try await Self.listed(running.daemon)
        XCTAssertEqual(listed, true)
        XCTAssertEqual(listing.calls.count, 2)

        // A panel shut for an hour: nothing first, then the word again.
        fixture.clock.advance(by: 3_600)
        listed = try await Self.listed(running.daemon)
        XCTAssertNil(listed)
        await running.daemon.xcdeviceQuestion?.value
        listed = try await Self.listed(running.daemon)
        XCTAssertEqual(listed, true)
        XCTAssertEqual(listing.calls.count, 3)
        await running.runtime.shutdown()
    }

    /// A phone CoreDevice does not reach is refused by Flutter already: no
    /// process is started to hear it twice.
    func testTheListIsNotAskedAboutAPhoneXcodeDoesNotReach() async throws {
        let listing = try ListingLog([Self.udid: false])
        let (fixture, usbmux) = try await reachedPhone(
            listing: listing, tunnel: "unavailable", transport: nil
        )
        defer { usbmux.stop() }
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let listed = try await Self.listed(running.daemon)

        XCTAssertNil(listed)
        let asking = await running.daemon.xcdeviceQuestion
        XCTAssertNil(asking)
        XCTAssertEqual(listing.calls.count, 0)
        await running.runtime.shutdown()
    }

    /// A list that could not be had leaves the row what CoreDevice made it.
    func testAnXcdeviceThatFailsLeavesTheWordOut() async throws {
        let listing = ListingLog(outcome: CommandOutcome(exitStatus: 1, standardError: "no"))
        let (fixture, usbmux) = try await reachedPhone(listing: listing)
        defer { usbmux.stop() }
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }
        _ = try await Self.listed(running.daemon)
        await running.daemon.xcdeviceQuestion?.value

        let said = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(said.devices.map(\.xcode), [XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: .network
        )])
        await running.runtime.shutdown()
    }

    /// No iPhone in the block, no question to Xcode: a process every three
    /// seconds for nobody is not a cost worth paying.
    func testXcodeIsNotAskedWhenThereIsNoIphone() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        let runs = try Self.xcodeSays(tunnel: "disconnected", transport: "localNetwork")
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertTrue(facts.devices.isEmpty && facts.remembered.isEmpty)
        XCTAssertEqual(runs.calls.count, 0)
        await running.runtime.shutdown()
    }

    /// Xcode failing leaves the block as it was without Xcode, rather than
    /// empty.
    func testAnXcodeThatFailsLeavesTheRowsAsTheyWere() async throws {
        let usbmux = try UsbmuxDouble(answers: [.devices([Self.overTheAir])])
        defer { usbmux.stop() }
        let fixture = try DaemonFixture()
        fixture.iosSocketPath = usbmux.path
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root,
            runs: RunLog(outcome: CommandOutcome(exitStatus: 1, standardError: "no"))
        )
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let facts = try Self.facts(in: await running.daemon.handle(.describeIos))

        XCTAssertEqual(facts.devices.map(\.udid), [Self.udid])
        XCTAssertEqual(facts.devices.map(\.xcode), [nil])
        await running.runtime.shutdown()
    }

    func testPreparingAPhoneAsksXcodeForItsDetails() async throws {
        let fixture = try DaemonFixture()
        let runs = RunLog(writing: Data(#"{"result":{}}"#.utf8))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let response = try await running.daemon.handle(.prepareIosDevice(udid: Self.udid))

        XCTAssertEqual(response.type, "ios_prepared")
        XCTAssertEqual(
            runs.calls.first.map { Array($0.arguments.prefix(5)) },
            ["device", "info", "details", "--device", Self.udid]
        )
        await running.runtime.shutdown()
    }

    func testPairingAPhoneAsksCoreDeviceToPairIt() async throws {
        let fixture = try DaemonFixture()
        let runs = RunLog(writing: Data(#"{"info":{"outcome":"success"}}"#.utf8))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        let response = try await running.daemon.handle(.pairIosDevice(udid: Self.udid))

        XCTAssertEqual(response.type, "ios_paired")
        XCTAssertEqual(
            runs.calls.first.map { Array($0.arguments.prefix(4)) },
            ["manage", "pair", "--device", Self.udid]
        )
        await running.runtime.shutdown()
    }

    /// The phone's owner did not answer, or said no: the press says it was the
    /// pairing that failed, not a preparation.
    func testAPairingXcodeRefusesIsRefusedByItsOwnCode() async throws {
        let fixture = try DaemonFixture()
        let runs = RunLog(outcome: CommandOutcome(exitStatus: 1, standardError: "ERROR: no"))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        do {
            _ = try await running.daemon.handle(.pairIosDevice(udid: Self.udid))
            XCTFail("paired a phone Xcode refused")
        } catch {
            XCTAssertEqual((error as? any HelperRouteFailure)?.routeFailureCode, "xcode_pair_refused")
        }
        await running.runtime.shutdown()
    }

    /// Without Xcode the press has nothing to go through, and says so by name.
    func testPreparingWithoutXcodeIsRefusedByName() async throws {
        let fixture = try DaemonFixture()
        let running = try await fixture.start()
        defer { Task { await running.runtime.shutdown() } }

        do {
            _ = try await running.daemon.handle(.prepareIosDevice(udid: Self.udid))
            XCTFail("prepared without Xcode")
        } catch {
            XCTAssertEqual((error as? any HelperRouteFailure)?.routeFailureCode, "xcode_unavailable")
        }
        await running.runtime.shutdown()
    }
}
