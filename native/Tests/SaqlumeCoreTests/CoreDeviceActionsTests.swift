import Foundation
import XCTest
@testable import SaqlumeCore

/// How Saqlume asks Xcode about an iPhone, and how it does not.
///
/// Nothing here runs the CoreDevice of the machine running the tests: every
/// case builds an Xcode of its own out of empty files in a scratch directory
/// and hands in a `run` that writes the answer a real `devicectl` would.
final class CoreDeviceActionsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-coredevice-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - What `xcdevice` lists

    /// 2026-10-07 10:23: the Mac, the owner's phone that CoreDevice reached
    /// and `xcdevice` did not, and a simulator, which is no phone.
    func testTheListIsReadByWhatItCallsAvailable() throws {
        let listed = try CoreDeviceActions.listed(from: Data("""
        [{"identifier": "MAC", "available": true, "simulator": false},
         {"identifier": "PHONE", "available": false, "simulator": false,
          "error": {"code": -27, "description": "Browsing on the local area network for iPhone."}},
         {"identifier": "NO-WORD", "simulator": false},
         {"identifier": "SIMULATOR", "available": true, "simulator": true}]
        """.utf8))

        XCTAssertEqual(listed, ["MAC": true, "PHONE": false, "NO-WORD": false])
    }

    func testAListThatIsNotOneIsUnreadable() {
        XCTAssertThrowsError(try CoreDeviceActions.listed(from: Data("{}".utf8))) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .unreadable)
        }
    }

    /// The binary inside the developer directory, with the timeout Flutter's
    /// own first look uses — never `xcrun`.
    func testXcdeviceIsRunFromTheDeveloperDirectory() throws {
        let listing = try ListingLog(["PHONE": true])
        let actions = try stagedCoreDevice(in: root, runs: RunLog(), listing: listing)

        XCTAssertEqual(try actions.listed(), ["PHONE": true])

        XCTAssertEqual(listing.calls.map(\.binary), [
            root.appendingPathComponent("Xcode.app/Contents/Developer/usr/bin/xcdevice").path,
        ])
        XCTAssertEqual(listing.calls.map(\.arguments), [["list", "--timeout", "2"]])
        XCTAssertEqual(listing.calls.map(\.timeout), [10])
        // The answer file is gone again.
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(left.filter { $0.hasPrefix("saqlume-xcdevice-") }, [])
    }

    /// The runner the helper ships with, on a tool that really prints: the
    /// answer travels through a file, and every other case hands in a
    /// stand-in for that.
    func testTheAnswerOfARealProcessIsRead() throws {
        _ = try stagedCoreDevice(in: root, runs: RunLog(), listing: try ListingLog([:]))
        let developer = root.appendingPathComponent("Xcode.app/Contents/Developer")
        try Data("""
        #!/bin/sh
        echo '[{"identifier": "PHONE", "available": true, "simulator": false}]'
        echo "$@" >&2
        """.utf8).write(to: developer.appendingPathComponent("usr/bin/xcdevice"))
        let actions = CoreDeviceActions(
            paths: .init(
                binary: root.appendingPathComponent("CoreDevice/devicectl").path,
                selectedDeveloperDirectory: root.appendingPathComponent("no-link").path,
                defaultDeveloperDirectory: developer.path
            ),
            scratch: root
        )

        XCTAssertEqual(try actions.listed(), ["PHONE": true])
    }

    func testAnXcodeWithoutXcdeviceHasNothingToSay() throws {
        let actions = try stagedCoreDevice(in: root, runs: RunLog())

        XCTAssertThrowsError(try actions.listed()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .noXcode)
        }
    }

    func testAnXcdeviceThatFailsIsRefusedInItsOwnWords() throws {
        let listing = ListingLog(outcome: CommandOutcome(exitStatus: 1, standardError: "no"))
        let actions = try stagedCoreDevice(in: root, runs: RunLog(), listing: listing)

        XCTAssertThrowsError(try actions.listed()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .refused("no"))
        }
    }

    // MARK: - Which simulators there are

    /// The owner's Mac on 2026-11-06, cut down: iOS 26.5 with his own booted
    /// simulator and a stopped one, iOS 18.6 whose runtime is gone, and a
    /// watch, which is no phone.
    func testTheSimulatorsAreTheAvailableOnesOfIos() throws {
        let simulators = try CoreDeviceActions.simulators(from: Data("""
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
            {"udid": "BENCH", "name": "HisBible bench", "state": "Booted", "isAvailable": true},
            {"udid": "SEVENTEEN", "name": "iPhone 17", "state": "Shutdown", "isAvailable": true}
          ],
          "com.apple.CoreSimulator.SimRuntime.iOS-18-6": [
            {"udid": "GONE", "name": "iPad (A16)", "state": "Shutdown", "isAvailable": false,
             "availabilityError": "runtime profile not found"}
          ],
          "com.apple.CoreSimulator.SimRuntime.watchOS-26-0": [
            {"udid": "WATCH", "name": "Apple Watch Series 11", "state": "Booted", "isAvailable": true}
          ]
        }}
        """.utf8))

        XCTAssertEqual(simulators, [
            IosSimulatorFact(udid: "BENCH", name: "HisBible bench", systemVersion: "26.5", booted: true),
            IosSimulatorFact(udid: "SEVENTEEN", name: "iPhone 17", systemVersion: "26.5", booted: false),
        ])
    }

    /// A version of three parts, and a simulator without the fields this
    /// reads, which is skipped while the rest is kept.
    func testTheVersionIsReadFromTheRuntimeKey() throws {
        let simulators = try CoreDeviceActions.simulators(from: Data("""
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-17-0-1": [
          {"udid": "OLD", "name": "iPhone 15", "state": "Booted", "isAvailable": true},
          {"name": "No UDID", "state": "Booted", "isAvailable": true}
        ]}}
        """.utf8))

        XCTAssertEqual(simulators, [
            IosSimulatorFact(udid: "OLD", name: "iPhone 15", systemVersion: "17.0.1", booted: true),
        ])
    }

    func testAListOfSimulatorsThatIsNotOneIsUnreadable() {
        XCTAssertThrowsError(try CoreDeviceActions.simulators(from: Data("[]".utf8))) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .unreadable)
        }
    }

    /// The tool inside the CoreSimulator framework, run directly: Xcode's
    /// `simctl` beside `devicectl` is a script that may run
    /// `xcodebuild -runFirstLaunch`, and `xcrun` stays shut.
    func testSimctlIsRunFromCoreSimulatorItself() throws {
        let listing = ListingLog(answer: Data(#"{"devices": {}}"#.utf8))
        let actions = try stagedCoreDevice(in: root, runs: RunLog(), listing: listing, simctl: true)

        XCTAssertEqual(try actions.simulators(), [])

        XCTAssertEqual(listing.calls.map(\.binary), [
            root.appendingPathComponent("CoreSimulator/simctl").path,
        ])
        XCTAssertEqual(listing.calls.map(\.arguments), [["list", "devices", "--json"]])
        XCTAssertEqual(listing.calls.map(\.timeout), [3])
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(left.filter { $0.hasPrefix("saqlume-simctl-") }, [])
    }

    func testAnXcodeWithoutCoreSimulatorHasNoSimulators() throws {
        let listing = ListingLog(answer: Data(#"{"devices": {}}"#.utf8))
        let actions = try stagedCoreDevice(in: root, runs: RunLog(), listing: listing)

        XCTAssertThrowsError(try actions.simulators()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .noXcode)
        }
        XCTAssertEqual(listing.calls.count, 0)
    }

    /// No Xcode, no question: the simulator framework an uninstalled Xcode
    /// left behind does not make a Mac one with Xcode.
    func testAMacWithoutXcodeAsksNoSimulators() {
        XCTAssertThrowsError(try CoreDeviceActions.absent.simulators()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .noXcode)
        }
    }

    func testASimctlThatFailsIsRefusedInItsOwnWords() throws {
        let listing = ListingLog(outcome: CommandOutcome(exitStatus: 2, standardError: "no"))
        let actions = try stagedCoreDevice(in: root, runs: RunLog(), listing: listing, simctl: true)

        XCTAssertThrowsError(try actions.simulators()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .refused("no"))
        }
    }

    // MARK: - What the answer says

    /// The four devices of 2026-09-26 23:08, with other names: the owner's
    /// phone, ready and without a tunnel; two phones gone for months, which
    /// CoreDevice still lists; and a watch.
    func testTheAnswerOf2026_09_26IsReadAsFlutterWouldReadIt() throws {
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            Self.device("PHONE-READY", mode: "enabled", tunnel: "disconnected", transport: "localNetwork"),
            Self.device("PHONE-GONE", mode: "enabled", tunnel: "unavailable", transport: nil),
            Self.device("PHONE-OLD", mode: "enabled", tunnel: "unavailable", transport: nil),
            Self.device("WATCH", mode: "disabled", tunnel: "unavailable", transport: nil),
        ]))

        XCTAssertEqual(facts["PHONE-READY"], XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: .network
        ))
        // Developer Mode is kept, not measured: a phone gone since 2025 still
        // says `enabled`. Only the missing transport says it is gone.
        XCTAssertEqual(facts["PHONE-GONE"], XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: nil
        ))
        XCTAssertEqual(facts["WATCH"]?.developerMode, "disabled")
        XCTAssertEqual(facts.count, 4)
    }

    /// The identifier CoreDevice keeps a phone under is read beside the facts,
    /// by UDID, for the phone lease; a device without one is still read.
    func testTheCoreDeviceIdentifierIsReadByUdid() throws {
        var named = Self.device("PHONE-READY", mode: "enabled", tunnel: "disconnected", transport: "wired")
        named["identifier"] = "5D3C8F0A-1B2C-4D5E-8F90-A1B2C3D4E5F6"
        let listing = try CoreDeviceActions.coreDeviceListing(from: Self.listing([
            named,
            Self.device("PHONE-GONE", mode: "enabled", tunnel: "unavailable", transport: nil),
        ]))

        XCTAssertEqual(listing.identifiers, ["PHONE-READY": "5D3C8F0A-1B2C-4D5E-8F90-A1B2C3D4E5F6"])
        XCTAssertEqual(listing.facts.count, 2)
        XCTAssertEqual(listing.facts["PHONE-READY"], XcodeDeviceFacts(
            developerMode: "enabled", paired: true, reach: .usb
        ))
    }

    /// The rest of what `devicectl --device` takes, read by UDID for the
    /// phone lease's guard: the ECID, the serial number, the name and the
    /// DNS names. A field of a shape this build does not expect is skipped,
    /// and loses neither the device nor the listing.
    func testEveryNameDevicectlTakesIsReadByUdid() throws {
        var named = Self.device("PHONE-READY", mode: "enabled", tunnel: "disconnected", transport: "wired")
        named["hardwareProperties"] = [
            "udid": "PHONE-READY", "platform": "iOS", "ecid": 0x001A_2B3C_4D5E_6F70,
            "serialNumber": "F2LXK0ABCDEF",
        ]
        named["deviceProperties"] = ["name": "Ivan's iPhone", "developerModeStatus": "enabled"]
        named["connectionProperties"] = [
            "pairingState": "paired", "tunnelState": "disconnected", "transportType": "wired",
            "potentialHostnames": ["Ivans-iPhone.coredevice.local", "PHONE-READY.coredevice.local"],
        ]
        var odd = Self.device("PHONE-ODD", mode: "enabled", tunnel: "disconnected", transport: "wired")
        odd["hardwareProperties"] = ["udid": "PHONE-ODD", "ecid": "0x2A", "serialNumber": 7]
        odd["connectionProperties"] = ["pairingState": "paired", "potentialHostnames": "one"]
        let listing = try CoreDeviceActions.coreDeviceListing(from: Self.listing([
            named, odd,
            Self.device("PHONE-GONE", mode: "enabled", tunnel: "unavailable", transport: nil),
        ]))

        XCTAssertEqual(listing.spellings["PHONE-READY"], [
            "7365887390543728", "1a2b3c4d5e6f70", "0x1a2b3c4d5e6f70", "001a2b3c4d5e6f70",
            "0x001a2b3c4d5e6f70", "F2LXK0ABCDEF", "Ivan's iPhone", "Ivans-iPhone.coredevice.local",
            "Ivans-iPhone", "PHONE-READY.coredevice.local", "PHONE-READY",
        ])
        XCTAssertEqual(listing.spellings["PHONE-ODD"], ["0x2A", "a phone"])
        XCTAssertEqual(listing.spellings["PHONE-GONE"], ["a phone"])
        XCTAssertEqual(listing.facts.count, 3)
        XCTAssertEqual(listing.facts["PHONE-ODD"]?.paired, true)
    }

    /// Flutter takes a missing `developerModeStatus` as off, and so is this
    /// read: the refusal of 2026-09-26 came from exactly such a phone, as far as
    /// Flutter's code says.
    func testAPhoneWithoutADeveloperModeStatusIsUnknownRatherThanEnabled() throws {
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            Self.device("PHONE", mode: nil, tunnel: "disconnected", transport: "localNetwork"),
        ]))

        XCTAssertEqual(facts["PHONE"]?.developerMode, "unknown")
    }

    func testAWordThisBuildDoesNotKnowIsUnknownToo() throws {
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            Self.device("PHONE", mode: "enabledLater", tunnel: "disconnected", transport: "wired"),
        ]))

        XCTAssertEqual(facts["PHONE"]?.developerMode, "unknown")
    }

    func testTheCableIsUsbAndATunnelUpIsReachable() throws {
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            Self.device("PHONE", mode: "enabled", tunnel: "connected", transport: "wired"),
        ]))

        XCTAssertEqual(facts["PHONE"]?.reach, .usb)
    }

    /// Both halves of «reachable»: a transport alone does not make it so while
    /// CoreDevice calls the tunnel `unavailable`.
    func testATunnelUnavailableIsNotReachableWhateverTheTransport() throws {
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            Self.device("PHONE", mode: "enabled", tunnel: "unavailable", transport: "localNetwork"),
        ]))

        XCTAssertNil(facts["PHONE"]?.reach)
    }

    func testAnUnpairedPhoneIsSaidToBeSo() throws {
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            Self.device("PHONE", mode: "enabled", tunnel: "disconnected", transport: "localNetwork", pairing: "unpaired"),
        ]))

        XCTAssertEqual(facts["PHONE"]?.paired, false)
    }

    func testADeviceWithoutAUdidIsSkippedAndTheRestKept() throws {
        var nameless = Self.device("X", mode: "enabled", tunnel: "disconnected", transport: "wired")
        nameless["hardwareProperties"] = [:]
        let facts = try CoreDeviceActions.facts(from: Self.listing([
            nameless,
            Self.device("PHONE", mode: "enabled", tunnel: "disconnected", transport: "wired"),
        ]))

        XCTAssertEqual(Array(facts.keys), ["PHONE"])
    }

    func testAnAnswerThisBuildCannotReadIsAFailureNotAnEmptyList() {
        XCTAssertThrowsError(try CoreDeviceActions.facts(from: Data("not json".utf8))) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .unreadable)
        }
        XCTAssertThrowsError(try CoreDeviceActions.facts(from: Data(#"{"info":{}}"#.utf8))) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .unreadable)
        }
    }

    // MARK: - Whether there is an Xcode, from files alone

    func testAnXcodeChosenWithXcodeSelectIsFound() throws {
        let actions = try stage(select: "Xcode-beta.app/Contents/Developer")

        XCTAssertTrue(actions.xcodeIsHere)
    }

    func testTheDefaultXcodeIsFoundWhenNobodyChose() throws {
        let actions = try stage(select: nil)

        XCTAssertTrue(actions.xcodeIsHere)
    }

    /// The Command Line Tools are not an Xcode: no CoreDevice, and no Flutter
    /// on an iPhone either.
    func testTheCommandLineToolsAreNotAnXcode() throws {
        let actions = try stage(select: "CommandLineTools", developerTool: true)

        XCTAssertFalse(actions.xcodeIsHere)
    }

    /// An Xcode older than 15 ships no `devicectl`, and Flutter asks it nothing.
    func testAnXcodeWithoutDevicectlIsNotAsked() throws {
        let actions = try stage(select: "Xcode.app/Contents/Developer", developerTool: false)

        XCTAssertFalse(actions.xcodeIsHere)
    }

    /// CoreDevice's own tool can move with a later Xcode; then there is simply
    /// nothing to ask.
    func testAnXcodeWhoseCoreDeviceIsElsewhereIsNotAsked() throws {
        let actions = try stage(select: "Xcode.app/Contents/Developer", binary: false)

        XCTAssertFalse(actions.xcodeIsHere)
    }

    /// The owner's condition of 2026-09-26: no Xcode, nothing started at all.
    func testWithoutXcodeNothingIsRun() throws {
        let runs = RunLog()
        let actions = try stage(select: "CommandLineTools", developerTool: true, runs: runs)

        XCTAssertThrowsError(try actions.devices()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .noXcode)
        }
        XCTAssertThrowsError(try actions.prepare(udid: "PHONE")) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .noXcode)
        }
        XCTAssertThrowsError(try actions.pair(udid: "PHONE")) {
            XCTAssertEqual(($0 as? CoreDevicePairingFailure)?.cause, .noXcode)
            XCTAssertEqual(($0 as? any HelperRouteFailure)?.routeFailureCode, "xcode_unavailable")
        }
        XCTAssertEqual(runs.calls.count, 0)
        XCTAssertEqual(CoreDeviceActions.absent.xcodeIsHere, false)
    }

    // MARK: - Running it

    /// The tool inside the framework, not Xcode's script around it — that one
    /// runs `xcodebuild -runFirstLaunch` when versions differ — and its answer
    /// read from a file of its own that is gone afterwards.
    func testTheListIsAskedOfTheFrameworkToolAndItsFileIsRemoved() throws {
        let runs = RunLog(writing: try Self.listing([
            Self.device("PHONE", mode: "enabled", tunnel: "disconnected", transport: "localNetwork"),
        ]))
        let actions = try stage(select: "Xcode.app/Contents/Developer", runs: runs)

        let facts = try actions.devices()

        XCTAssertEqual(facts["PHONE"]?.reach, .network)
        let call = try XCTUnwrap(runs.calls.first)
        XCTAssertEqual(call.binary, root.appendingPathComponent("CoreDevice/devicectl").path)
        XCTAssertEqual(Array(call.arguments.prefix(4)), ["list", "devices", "--quiet", "--json-output"])
        XCTAssertEqual(call.timeout, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: call.arguments[4]))
        XCTAssertTrue(call.arguments[4].hasPrefix(root.appendingPathComponent("scratch").path))
    }

    func testPreparingAPhoneIsTheDetailsXcodeLoadsBeforeABuild() throws {
        let runs = RunLog(writing: Data(#"{"result":{}}"#.utf8))
        let actions = try stage(select: "Xcode.app/Contents/Developer", runs: runs)

        try actions.prepare(udid: "00008110-001600DE0E0B801E")

        let call = try XCTUnwrap(runs.calls.first)
        XCTAssertEqual(Array(call.arguments.prefix(7)), [
            "device", "info", "details", "--device", "00008110-001600DE0E0B801E",
            "--quiet", "--json-output",
        ])
        XCTAssertEqual(call.timeout, 30)
    }

    /// The command measured on 2026-10-05: a phone on the cable that already
    /// trusted this Mac was paired by it in 0.27 s.
    func testPairingAPhoneIsCoreDevicesOwnPairing() throws {
        let runs = RunLog(writing: Data(#"{"info":{"outcome":"success"}}"#.utf8))
        let actions = try stage(select: "Xcode.app/Contents/Developer", runs: runs)

        try actions.pair(udid: "00008101-001E74441E03001E")

        let call = try XCTUnwrap(runs.calls.first)
        XCTAssertEqual(Array(call.arguments.prefix(6)), [
            "manage", "pair", "--device", "00008101-001E74441E03001E",
            "--quiet", "--json-output",
        ])
        XCTAssertEqual(call.timeout, 60)
    }

    /// Codes of their own, because what the owner does about them is his
    /// phone's business and not Developer Mode's.
    func testAPairingThatDidNotGoThroughSaysSoByItsOwnCodes() throws {
        let refusing = RunLog(outcome: CommandOutcome(
            exitStatus: 1, standardError: "ERROR: The specified device was not found."
        ))
        let refused = try stage(select: "Xcode.app/Contents/Developer", runs: refusing)
        XCTAssertThrowsError(try refused.pair(udid: "PHONE")) {
            XCTAssertEqual(
                ($0 as? CoreDevicePairingFailure)?.cause,
                .refused("ERROR: The specified device was not found.")
            )
            XCTAssertEqual(($0 as? any HelperRouteFailure)?.routeFailureCode, "xcode_pair_refused")
        }
    }

    /// Most likely a phone waiting for its owner: sixty seconds went by.
    func testAPairingThatOutstaysItsTimeSaysSoByItsOwnCode() throws {
        let late = try stage(
            select: "Xcode.app/Contents/Developer",
            runs: RunLog(error: BoundedCommandError.timedOut)
        )

        XCTAssertThrowsError(try late.pair(udid: "PHONE")) {
            XCTAssertEqual(($0 as? any HelperRouteFailure)?.routeFailureCode, "xcode_pair_timed_out")
        }
    }

    func testARefusalCarriesWhatTheToolSaid() throws {
        let runs = RunLog(outcome: CommandOutcome(exitStatus: 1, standardError: "ERROR: The device is locked"))
        let actions = try stage(select: "Xcode.app/Contents/Developer", runs: runs)

        XCTAssertThrowsError(try actions.prepare(udid: "PHONE")) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .refused("ERROR: The device is locked"))
            XCTAssertEqual(($0 as? CoreDeviceFailure)?.routeFailureCode, "xcode_refused")
        }
    }

    func testAToolThatOutstaysItsTimeIsSaidToHave() throws {
        let runs = RunLog(error: BoundedCommandError.timedOut)
        let actions = try stage(select: "Xcode.app/Contents/Developer", runs: runs)

        XCTAssertThrowsError(try actions.devices()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .timedOut)
            XCTAssertEqual(($0 as? CoreDeviceFailure)?.routeFailureCode, "xcode_timed_out")
        }
    }

    func testASuccessThatLeftNoAnswerIsUnreadable() throws {
        let runs = RunLog()
        let actions = try stage(select: "Xcode.app/Contents/Developer", runs: runs)

        XCTAssertThrowsError(try actions.devices()) {
            XCTAssertEqual($0 as? CoreDeviceFailure, .unreadable)
        }
    }

    // MARK: - Support

    /// An Xcode made of empty files: the developer directory `select` names
    /// (or the default one when nil), with or without `usr/bin/devicectl`, and
    /// CoreDevice's tool, present or not.
    private func stage(
        select: String?,
        developerTool: Bool = true,
        binary: Bool = true,
        runs: RunLog = RunLog()
    ) throws -> CoreDeviceActions {
        let files = FileManager.default
        let developer = root.appendingPathComponent(select ?? "Xcode.app/Contents/Developer")
        let tools = developer.appendingPathComponent("usr/bin")
        try files.createDirectory(at: tools, withIntermediateDirectories: true)
        if developerTool { try Self.executable(at: tools.appendingPathComponent("devicectl")) }
        let tool = root.appendingPathComponent("CoreDevice/devicectl")
        try files.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        if binary { try Self.executable(at: tool) }
        let link = root.appendingPathComponent("xcode_select_link")
        if let select {
            try files.createSymbolicLink(
                atPath: link.path,
                withDestinationPath: root.appendingPathComponent(select).path
            )
        }
        let scratch = root.appendingPathComponent("scratch")
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        return CoreDeviceActions(
            paths: .init(
                binary: tool.path,
                selectedDeveloperDirectory: link.path,
                defaultDeveloperDirectory: root.appendingPathComponent("Xcode.app/Contents/Developer").path
            ),
            scratch: scratch,
            run: runs.run
        )
    }

    private static func executable(at url: URL) throws {
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    static func device(
        _ udid: String,
        mode: String?,
        tunnel: String,
        transport: String?,
        pairing: String = "paired"
    ) -> [String: Any] {
        var connection: [String: Any] = ["pairingState": pairing, "tunnelState": tunnel]
        if let transport { connection["transportType"] = transport }
        var properties: [String: Any] = ["name": "a phone", "bootState": "booted"]
        if let mode { properties["developerModeStatus"] = mode }
        return [
            "hardwareProperties": ["udid": udid, "platform": "iOS"],
            "deviceProperties": properties,
            "connectionProperties": connection,
            "visibilityClass": "default",
        ]
    }

    static func listing(_ devices: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "info": ["outcome": "success", "jsonVersion": 3],
            "result": ["devices": devices],
        ])
    }
}

/// A stand-in for running the tool: records each call and, when told to,
/// writes the answer where `--json-output` points, as the real one does.
final class RunLog: @unchecked Sendable {
    struct Call {
        let binary: String
        let arguments: [String]
        let timeout: TimeInterval
    }

    private let lock = NSLock()
    private var recorded: [Call] = []
    private var answer: Data?
    private let outcome: CommandOutcome
    private let error: (any Error)?

    init(
        writing answer: Data? = nil,
        outcome: CommandOutcome = CommandOutcome(exitStatus: 0, standardError: ""),
        error: (any Error)? = nil
    ) {
        self.answer = answer
        self.outcome = outcome
        self.error = error
    }

    var calls: [Call] { lock.withLock { recorded } }

    /// Any other answer, as the tool would write it.
    func say(_ said: Data) { lock.withLock { answer = said } }

    var run: CoreDeviceActions.Run {
        { [self] binary, arguments, timeout in
            let said = lock.withLock {
                recorded.append(Call(binary: binary.path, arguments: arguments, timeout: timeout))
                return answer
            }
            if let error { throw error }
            if let answer = said,
               let flag = arguments.firstIndex(of: "--json-output"),
               arguments.indices.contains(flag + 1) {
                try answer.write(to: URL(fileURLWithPath: arguments[flag + 1]))
            }
            return outcome
        }
    }
}

/// An Xcode of empty files under [root] whose CoreDevice answers through
/// [runs], for a case about the daemon rather than about the tool.
/// A stand-in for `xcdevice list`: records each call and writes what it was
/// last told to say where the real one's standard output would go.
final class ListingLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [RunLog.Call] = []
    private var answer: Data?
    private var outcome = CommandOutcome(exitStatus: 0, standardError: "")
    private var timingOut = false
    private var meanwhile: (@Sendable () -> Void)?

    /// `available` by UDID, as the tool would list those devices.
    init(_ devices: [String: Bool]) throws {
        answer = try Self.listing(devices)
    }

    init(outcome: CommandOutcome) {
        self.outcome = outcome
    }

    /// Any answer, as the tool would print it.
    init(answer: Data) {
        self.answer = answer
    }

    var calls: [RunLog.Call] { lock.withLock { recorded } }

    func say(_ devices: [String: Bool]) throws {
        let said = try Self.listing(devices)
        lock.withLock { answer = said }
    }

    /// Any other answer, as the tool would print it.
    func say(answer said: Data) { lock.withLock { answer = said } }

    /// What happens while the tool is asked, from now on.
    func during(_ event: @escaping @Sendable () -> Void) { lock.withLock { meanwhile = event } }

    /// From now on the tool does not answer in time, as `simctl` did on a
    /// loaded Mac on 2026-11-06.
    func timeOut() {
        lock.withLock { timingOut = true }
    }

    var run: CoreDeviceActions.RunToFile {
        { [self] binary, arguments, output, timeout in
            let (said, late, event) = lock.withLock {
                recorded.append(.init(binary: binary.path, arguments: arguments, timeout: timeout))
                return (answer, timingOut, meanwhile)
            }
            event?()
            if late { throw BoundedCommandError.timedOut }
            try said?.write(to: output)
            return outcome
        }
    }

    /// The shape of 2026-10-07: an available device has no `error`, and one
    /// the tool cannot find carries the sentence Flutter prints.
    static func listing(_ devices: [String: Bool]) throws -> Data {
        try JSONSerialization.data(withJSONObject: devices.map { udid, available in
            var device: [String: Any] = [
                "identifier": udid, "available": available, "simulator": false,
                "interface": "usb", "platform": "com.apple.platform.iphoneos",
            ]
            if !available {
                device["error"] = [
                    "code": -27,
                    "description": "Browsing on the local area network for a phone.",
                ]
            }
            return device
        })
    }
}

func stagedCoreDevice(
    in root: URL,
    runs: RunLog,
    listing: ListingLog? = nil,
    simctl: Bool = false
) throws -> CoreDeviceActions {
    let files = FileManager.default
    let tools = root.appendingPathComponent("Xcode.app/Contents/Developer/usr/bin")
    let tool = root.appendingPathComponent("CoreDevice/devicectl")
    let simulators = root.appendingPathComponent("CoreSimulator/simctl")
    try files.createDirectory(at: tools, withIntermediateDirectories: true)
    try files.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.createDirectory(at: simulators.deletingLastPathComponent(), withIntermediateDirectories: true)
    // An Xcode whose `xcdevice` or CoreSimulator nobody staged is one without it.
    let staged = [tools.appendingPathComponent("devicectl"), tool]
        + (listing == nil ? [] : [tools.appendingPathComponent("xcdevice")])
        + (simctl ? [simulators] : [])
    for url in staged {
        try Data("#!/bin/sh\n".utf8).write(to: url)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    return CoreDeviceActions(
        paths: .init(
            binary: tool.path,
            selectedDeveloperDirectory: root.appendingPathComponent("no-link").path,
            defaultDeveloperDirectory: root.appendingPathComponent("Xcode.app/Contents/Developer").path,
            simulatorBinary: simulators.path
        ),
        scratch: root,
        run: runs.run,
        runToFile: listing?.run
    )
}
