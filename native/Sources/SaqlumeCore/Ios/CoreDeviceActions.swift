import Foundation

/// What Xcode says about one iPhone, in the three words `flutter run` decides by.
///
/// Flutter refuses a phone for being unpaired, for Developer Mode, or for not
/// being connected, in that order (`runner/target_devices.dart`), and it asks
/// CoreDevice for the second of those. So the panel asks CoreDevice too: a row
/// drawn from `usbmuxd` alone was lit on 2026-09-26 22:29 while Flutter refused
/// the phone, and dim at 23:12 while Xcode could reach it. See
/// `docs/records/2026-09-26-an-iphone-ready-for-debugging-design.md`.
struct XcodeDeviceFacts: Codable, Equatable, Sendable {
    /// `enabled`, `disabled`, or `unknown` when CoreDevice has not said. Flutter
    /// takes anything but `enabled` as off, a missing field included — which is
    /// the refusal of 2026-09-26 — so `unknown` is a «no» to the panel too.
    let developerMode: String

    let paired: Bool

    /// How Xcode reaches the phone right now: `usb` or `network`, and nothing
    /// when it cannot. Not the tunnel: CoreDevice takes that down ten seconds
    /// after its last use, and a ready phone is almost always without one.
    let reach: IosDeviceLink?

    /// Whether `xcdevice list` calls the phone available — the list
    /// `flutter devices` is drawn from. Nothing when it has not been asked or
    /// did not answer. A second word because the two disagree: on 2026-10-07
    /// 10:23–10:31 CoreDevice reached the owner's phone the whole time, and
    /// `xcdevice` said «Browsing on the local area network … (code -27)», so
    /// Flutter listed no wireless device under a lit row.
    var listed: Bool? = nil
}

/// One answer of `devicectl list devices`: the facts the panel shows, and the
/// identifier CoreDevice keeps each phone under, both by UDID.
///
/// The identifier stays out of `XcodeDeviceFacts`, which travels to the
/// panel: only the phone lease reads it, as one more name an agent may call
/// an iPhone by — `devicectl device install app --device <identifier>`.
struct CoreDeviceListing: Equatable, Sendable {
    let facts: [String: XcodeDeviceFacts]
    let identifiers: [String: String]
    /// The rest of what `devicectl --device` takes, for the guard alone
    /// (`LeasablePhone.spellings`): the ECID every way it is written, the
    /// serial number, the phone's own name and its DNS names.
    var spellings: [String: Set<String>] = [:]
}

/// Why CoreDevice could not be asked, or would not do what it was asked.
enum CoreDeviceFailure: Error, Equatable, Sendable {
    /// No Xcode on this Mac, or none that ships CoreDevice's tool. Said of a
    /// Mac rather than of a moment: nothing was started to find it out.
    case noXcode
    case timedOut
    /// The tool ran and said no, in its own words; those go to the system log
    /// and never over the wire.
    case refused(String)
    /// It said yes and left nothing this build can read.
    case unreadable
}

extension CoreDeviceFailure: HelperRouteFailure {
    var routeFailureCode: String {
        switch self {
        case .noXcode: "xcode_unavailable"
        case .timedOut: "xcode_timed_out"
        case .refused, .unreadable: "xcode_refused"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .noXcode: "Xcode is not installed, and this goes through it."
        case .timedOut: "Xcode did not finish in time."
        case .refused, .unreadable: "Xcode could not do it. The system log says what it said."
        }
    }

    var spokenByXcode: String? {
        if case let .refused(words) = self { return words }
        return nil
    }
}

/// The same failures when the press was «pair», under codes of their own: the
/// panel says a code in the owner's language, and what to do about a pairing
/// that did not go through — unlock the phone, answer it — is not what to do
/// about a preparation that did not.
struct CoreDevicePairingFailure: Error, Equatable, Sendable {
    let cause: CoreDeviceFailure

    init(_ cause: CoreDeviceFailure) {
        self.cause = cause
    }
}

extension CoreDevicePairingFailure: HelperRouteFailure {
    var routeFailureCode: String {
        switch cause {
        case .noXcode: cause.routeFailureCode
        case .timedOut: "xcode_pair_timed_out"
        case .refused, .unreadable: "xcode_pair_refused"
        }
    }

    var routeFailureMessage: String {
        switch cause {
        case .noXcode: cause.routeFailureMessage
        case .timedOut: "Xcode did not pair the phone in time."
        case .refused, .unreadable:
            "Xcode could not pair the phone. The system log says what it said."
        }
    }
}

/// The one place Saqlume asks Xcode anything.
///
/// **Only when Xcode is there, and only by files to find that out** — the
/// owner's condition of 2026-09-26 23:28: a Mac without Xcode is not to be
/// reached into at all, and its row stays what it was. Two doors are shut for
/// that reason. `/usr/bin/xcrun` on a Mac without
/// developer tools opens the window that offers to install them. And Xcode's
/// own `devicectl` is a zsh script that runs `xcodebuild -runFirstLaunch` — an
/// installation of packages — whenever CoreDevice is not the version it
/// expects; a helper asking every three seconds must not be the thing that does
/// that. So this runs the tool inside the CoreDevice framework directly, which
/// answers the same in 0.03 s, and only after the selected developer directory
/// has been seen to be an Xcode that ships `devicectl` at all.
struct CoreDeviceActions: Sendable {
    typealias Run = @Sendable (_ binary: URL, _ arguments: [String], _ timeout: TimeInterval)
        throws -> CommandOutcome

    /// The same for a tool that answers on its standard output, which is
    /// written into `output`.
    typealias RunToFile = @Sendable (
        _ binary: URL, _ arguments: [String], _ output: URL, _ timeout: TimeInterval
    ) throws -> CommandOutcome

    /// Where to look. The framework path is Apple's private one and may move
    /// with a later Xcode; then there is simply nothing to ask.
    struct Paths: Sendable {
        var binary: String
        /// What `xcode-select -s` writes, read as a link rather than by running
        /// `xcode-select`.
        var selectedDeveloperDirectory: String
        /// Where `xcode-select` looks when nobody has chosen.
        var defaultDeveloperDirectory: String
        /// The `simctl` inside the CoreSimulator framework. Nowhere unless
        /// said: a case must never list the simulators of the machine
        /// running it.
        var simulatorBinary: String = "/nonexistent/simctl"

        static let system = Paths(
            binary: "/Library/Developer/PrivateFrameworks/CoreDevice.framework"
                + "/Versions/A/Resources/bin/devicectl",
            selectedDeveloperDirectory: "/var/db/xcode_select_link",
            defaultDeveloperDirectory: "/Applications/Xcode.app/Contents/Developer",
            simulatorBinary: "/Library/Developer/PrivateFrameworks/CoreSimulator.framework"
                + "/Versions/A/Resources/bin/simctl"
        )
    }

    /// A Mac without Xcode, which is also what every test is unless it says
    /// otherwise: a case must never ask the CoreDevice of the machine running
    /// it.
    static let absent = CoreDeviceActions(
        paths: Paths(
            binary: "/nonexistent/devicectl",
            selectedDeveloperDirectory: "/nonexistent/xcode_select_link",
            defaultDeveloperDirectory: "/nonexistent/Xcode.app/Contents/Developer"
        )
    )

    /// Three seconds for the list, which answered in 0.03–0.08 s every time it
    /// was measured; thirty for preparing, which took 3.0 s on 2026-09-26 with
    /// the disk image already mounted and mounts one when it is not. Sixty for
    /// pairing: 0.27 s on 2026-10-05 with a phone that already trusted this
    /// Mac, and a phone that does not has an owner to unlock it and answer.
    static let listTimeout: TimeInterval = 3
    static let prepareTimeout: TimeInterval = 30
    static let pairTimeout: TimeInterval = 60
    /// How long `xcdevice` itself looks for phones on the network, in its own
    /// seconds, and how long it is given to do that. Measured 2026-10-07: the
    /// tool returns 0.6 s after its own timeout whatever that is, and found
    /// the owner's phone on Wi-Fi with one second as readily as with five.
    static let xcdeviceSearch = 2
    static let xcdeviceTimeout: TimeInterval = 10

    private let paths: Paths
    private let scratch: URL
    private let run: Run
    private let runToFile: RunToFile

    init(
        paths: Paths = .system,
        scratch: URL = FileManager.default.temporaryDirectory,
        run: Run? = nil,
        runToFile: RunToFile? = nil
    ) {
        self.paths = paths
        self.scratch = scratch
        self.run = run ?? { binary, arguments, timeout in
            try BoundedCommand(executable: binary, timeout: timeout).run(arguments)
        }
        self.runToFile = runToFile ?? { binary, arguments, output, timeout in
            try BoundedCommand(executable: binary, timeout: timeout)
                .run(arguments, standardOutput: output)
        }
    }

    /// Whether there is an Xcode to ask, found out without starting anything.
    ///
    /// The Command Line Tools are not one: they have no CoreDevice and no
    /// `flutter run` on an iPhone either. An Xcode older than 15 has no
    /// `devicectl`, and neither does Flutter's question about Developer Mode.
    var xcodeIsHere: Bool { developerDirectory != nil }

    /// The developer directory of that Xcode, and nothing when there is none.
    private var developerDirectory: String? {
        let files = FileManager.default
        let chosen = (try? files.destinationOfSymbolicLink(atPath: paths.selectedDeveloperDirectory))
            ?? paths.defaultDeveloperDirectory
        let developer = chosen.hasSuffix("/") ? String(chosen.dropLast()) : chosen
        guard developer.hasSuffix(".app/Contents/Developer"),
              files.isExecutableFile(atPath: developer + "/usr/bin/devicectl"),
              files.isExecutableFile(atPath: paths.binary)
        else { return nil }
        return developer
    }

    /// What CoreDevice says of every device it knows, by UDID.
    ///
    /// That includes phones gone for a year — it remembers them, which is one
    /// reason it is not where the list comes from — but it tells them apart:
    /// a phone it cannot reach has no transport and a tunnel `unavailable`.
    func devices() throws -> [String: XcodeDeviceFacts] {
        try coreDeviceListing().facts
    }

    /// The same answer, with the identifier CoreDevice keeps each phone under
    /// beside it. One question for both: the devices block asks this every
    /// three seconds already, and a phone lease must not start `devicectl`
    /// of its own (see `LiveHelperDaemon+DeviceLease.swift`).
    func coreDeviceListing() throws -> CoreDeviceListing {
        let said = try asking(["list", "devices"], timeout: Self.listTimeout)
        return try Self.coreDeviceListing(from: said)
    }

    /// Which devices `xcdevice list` calls available, by UDID — the list
    /// `flutter devices` is drawn from, asked the way Flutter asks it.
    ///
    /// The tool inside the developer directory, run directly: unlike
    /// `devicectl` beside it, it is a binary and installs nothing, and
    /// `/usr/bin/xcrun` stays shut for the reason given above. An Xcode
    /// without it is an Xcode that has nothing to say here.
    func listed() throws -> [String: Bool] {
        guard let developer = developerDirectory else { throw CoreDeviceFailure.noXcode }
        let tool = developer + "/usr/bin/xcdevice"
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            throw CoreDeviceFailure.noXcode
        }
        let answer = scratch.appendingPathComponent("saqlume-xcdevice-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: answer) }
        let outcome: CommandOutcome
        do {
            outcome = try runToFile(
                URL(fileURLWithPath: tool),
                ["list", "--timeout", String(Self.xcdeviceSearch)],
                answer,
                Self.xcdeviceTimeout
            )
        } catch BoundedCommandError.timedOut {
            throw CoreDeviceFailure.timedOut
        } catch {
            throw CoreDeviceFailure.refused("could not start: \(error)")
        }
        guard outcome.exitStatus == 0 else {
            throw CoreDeviceFailure.refused(
                outcome.standardError.isEmpty ? "exit \(outcome.exitStatus)" : outcome.standardError
            )
        }
        guard let said = try? Data(contentsOf: answer) else {
            throw CoreDeviceFailure.unreadable
        }
        return try Self.listed(from: said)
    }

    static func listed(from json: Data) throws -> [String: Bool] {
        guard let entries = try? JSONDecoder().decode([Listed].self, from: json) else {
            throw CoreDeviceFailure.unreadable
        }
        var listed: [String: Bool] = [:]
        for entry in entries where entry.simulator != true {
            guard let udid = entry.identifier, !udid.isEmpty else { continue }
            listed[udid] = entry.available == true
        }
        return listed
    }

    /// The part of `xcdevice list` this reads. A device without `available`
    /// is one Flutter does not list either.
    private struct Listed: Decodable {
        let identifier: String?
        let available: Bool?
        let simulator: Bool?
    }

    /// Every iOS simulator this Mac can start, booted or not.
    ///
    /// The `simctl` inside the CoreSimulator framework, run directly, for the
    /// reason `devicectl` is: Xcode's own `simctl` is a script that runs
    /// `xcodebuild -runFirstLaunch` when CoreSimulator is not the version it
    /// expects, and `/usr/bin/xcrun` stays shut. Measured 2026-11-06: 0.15 s
    /// for 24 simulators, and the same answer with an empty environment.
    func simulators() throws -> [IosSimulatorFact] {
        guard xcodeIsHere, FileManager.default.isExecutableFile(atPath: paths.simulatorBinary) else {
            throw CoreDeviceFailure.noXcode
        }
        let answer = scratch.appendingPathComponent("saqlume-simctl-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: answer) }
        let outcome: CommandOutcome
        do {
            outcome = try runToFile(
                URL(fileURLWithPath: paths.simulatorBinary),
                ["list", "devices", "--json"],
                answer,
                Self.listTimeout
            )
        } catch BoundedCommandError.timedOut {
            throw CoreDeviceFailure.timedOut
        } catch {
            throw CoreDeviceFailure.refused("could not start: \(error)")
        }
        guard outcome.exitStatus == 0 else {
            throw CoreDeviceFailure.refused(
                outcome.standardError.isEmpty ? "exit \(outcome.exitStatus)" : outcome.standardError
            )
        }
        guard let said = try? Data(contentsOf: answer) else {
            throw CoreDeviceFailure.unreadable
        }
        return try Self.simulators(from: said)
    }

    /// Turns a booted simulator off and waits until it is, as Simulator's own
    /// menu does. One that is off already is what was asked for.
    func shutDownSimulator(_ udid: String) throws {
        guard xcodeIsHere, FileManager.default.isExecutableFile(atPath: paths.simulatorBinary) else {
            throw CoreDeviceFailure.noXcode
        }
        let outcome: CommandOutcome
        do {
            outcome = try run(
                URL(fileURLWithPath: paths.simulatorBinary), ["shutdown", udid], DeviceShutter.patience)
        } catch BoundedCommandError.timedOut {
            throw CoreDeviceFailure.timedOut
        } catch {
            throw CoreDeviceFailure.refused("could not start: \(error)")
        }
        guard outcome.exitStatus == 0 || outcome.standardError.contains("current state: Shutdown") else {
            throw CoreDeviceFailure.refused(
                outcome.standardError.isEmpty ? "exit \(outcome.exitStatus)" : outcome.standardError)
        }
    }

    /// The simulators of `simctl list devices --json` that are iPhones and
    /// iPads and can be started: a runtime `…SimRuntime.iOS-26-5`, and
    /// `isAvailable` — false when the runtime is gone. Sorted by name, then
    /// UDID, because names repeat from one iOS to the next.
    static func simulators(from json: Data) throws -> [IosSimulatorFact] {
        guard let listing = try? JSONDecoder().decode(SimulatorListing.self, from: json) else {
            throw CoreDeviceFailure.unreadable
        }
        let prefix = "com.apple.CoreSimulator.SimRuntime.iOS-"
        var simulators: [IosSimulatorFact] = []
        for (runtime, devices) in listing.devices where runtime.hasPrefix(prefix) {
            let version = runtime.dropFirst(prefix.count).replacingOccurrences(of: "-", with: ".")
            for device in devices where device.isAvailable == true {
                guard let udid = device.udid, !udid.isEmpty, let name = device.name else { continue }
                simulators.append(IosSimulatorFact(
                    udid: udid, name: name, systemVersion: version, booted: device.state == "Booted"
                ))
            }
        }
        return simulators.sorted { ($0.name, $0.udid) < ($1.name, $1.udid) }
    }

    /// The part of `simctl list devices --json` this reads.
    private struct SimulatorListing: Decodable {
        let devices: [String: [Simulator]]

        struct Simulator: Decodable {
            let udid: String?
            let name: String?
            let state: String?
            let isAvailable: Bool?
        }
    }

    /// What Xcode does before a build, done now: a usage assertion on the phone,
    /// which raises the tunnel, checks Developer Mode, mounts the developer disk
    /// image if it is not, and loads what CoreDevice keeps about the phone. The
    /// last is what Flutter was missing on 2026-09-26.
    func prepare(udid: String) throws {
        _ = try asking(
            ["device", "info", "details", "--device", udid],
            timeout: Self.prepareTimeout
        )
    }

    /// Pairs the phone with this Mac's CoreDevice — what Xcode does when a
    /// phone is first opened in its Devices window, and what Flutter refuses a
    /// phone for the lack of. The phone may ask its owner whether to trust this
    /// Mac, which is why this is only ever a press. On 2026-10-05 a phone on
    /// the cable that already trusted the Mac was paired in 0.27 s and asked
    /// nothing.
    func pair(udid: String) throws {
        do {
            _ = try asking(["manage", "pair", "--device", udid], timeout: Self.pairTimeout)
        } catch let failure as CoreDeviceFailure {
            throw CoreDevicePairingFailure(failure)
        }
    }

    /// One run of the tool, and what it wrote.
    ///
    /// Into a file of its own, because the tool writes its JSON nowhere else —
    /// `/dev/stdout` is refused with `NSCocoaErrorDomain 512` — and the file is
    /// gone again before this returns, whatever happened.
    private func asking(_ arguments: [String], timeout: TimeInterval) throws -> Data {
        guard xcodeIsHere else { throw CoreDeviceFailure.noXcode }
        let answer = scratch.appendingPathComponent("saqlume-coredevice-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: answer) }
        let outcome: CommandOutcome
        do {
            outcome = try run(
                URL(fileURLWithPath: paths.binary),
                arguments + ["--quiet", "--json-output", answer.path],
                timeout
            )
        } catch BoundedCommandError.timedOut {
            throw CoreDeviceFailure.timedOut
        } catch {
            throw CoreDeviceFailure.refused("could not start: \(error)")
        }
        guard outcome.exitStatus == 0 else {
            throw CoreDeviceFailure.refused(
                outcome.standardError.isEmpty ? "exit \(outcome.exitStatus)" : outcome.standardError
            )
        }
        guard let said = try? Data(contentsOf: answer) else {
            throw CoreDeviceFailure.unreadable
        }
        return said
    }

    static func facts(from json: Data) throws -> [String: XcodeDeviceFacts] {
        try coreDeviceListing(from: json).facts
    }

    static func coreDeviceListing(from json: Data) throws -> CoreDeviceListing {
        guard let listing = try? JSONDecoder().decode(Listing.self, from: json),
              let devices = listing.result?.devices
        else { throw CoreDeviceFailure.unreadable }
        var facts: [String: XcodeDeviceFacts] = [:]
        var identifiers: [String: String] = [:]
        var spellings: [String: Set<String>] = [:]
        for device in devices {
            guard let udid = device.hardwareProperties?.udid, !udid.isEmpty else { continue }
            if let identifier = device.identifier, !identifier.isEmpty {
                identifiers[udid] = identifier
            }
            let spelled = Self.spellings(of: device)
            if !spelled.isEmpty { spellings[udid] = spelled }
            let connection = device.connectionProperties
            let developerMode = switch device.deviceProperties?.developerModeStatus {
            case "enabled": "enabled"
            case "disabled": "disabled"
            default: "unknown"
            }
            facts[udid] = XcodeDeviceFacts(
                developerMode: developerMode,
                paired: connection?.pairingState == "paired",
                reach: reach(of: connection)
            )
        }
        return CoreDeviceListing(facts: facts, identifiers: identifiers, spellings: spellings)
    }

    private static func spellings(of device: Listing.Device) -> Set<String> {
        var spelled: Set<String> = []
        switch device.hardwareProperties?.ecid {
        case let .number(value)?: spelled.formUnion(PhoneSpelling.ecid(value))
        case let .text(text)? where !text.isEmpty: spelled.insert(text)
        default: break
        }
        if let serial = device.hardwareProperties?.serialNumber, !serial.isEmpty { spelled.insert(serial) }
        if let name = device.deviceProperties?.name, !name.isEmpty { spelled.insert(name) }
        spelled.formUnion(PhoneSpelling.hostnames(device.connectionProperties?.potentialHostnames ?? []))
        return spelled
    }

    /// A transport, and a tunnel that is not `unavailable`. `disconnected` is
    /// the ordinary state of a ready phone and counts as reachable.
    private static func reach(of connection: Listing.Connection?) -> IosDeviceLink? {
        guard let transport = connection?.transportType,
              connection?.tunnelState != "unavailable"
        else { return nil }
        return switch transport {
        case "wired": .usb
        case "localNetwork": .network
        default: .other
        }
    }

    /// The part of `devicectl list devices --json-output` this reads. Every
    /// field optional: a device CoreDevice knows little about is still one to
    /// skip rather than a reason to lose the rest.
    private struct Listing: Decodable {
        let result: Result?

        struct Result: Decodable {
            let devices: [Device]?
        }

        struct Device: Decodable {
            /// CoreDevice's own name for the phone, a UUID unlike the UDID:
            /// what `devicectl --device` and Xcode's logs print.
            let identifier: String?
            let hardwareProperties: Hardware?
            let deviceProperties: Properties?
            let connectionProperties: Connection?
        }

        struct Hardware: Decodable {
            let udid: String?
            let ecid: Ecid?
            let serialNumber: String?

            private enum CodingKeys: String, CodingKey { case udid, ecid, serialNumber }

            /// The guard's names are read leniently: one of a shape this
            /// build does not expect is left out, never the device with it.
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                udid = try container.decodeIfPresent(String.self, forKey: .udid)
                ecid = try? container.decodeIfPresent(Ecid.self, forKey: .ecid)
                serialNumber = try? container.decodeIfPresent(String.self, forKey: .serialNumber)
            }
        }

        /// A number in Xcode 26.5; kept as written should one be a string.
        enum Ecid: Decodable {
            case number(UInt64)
            case text(String)

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let value = try? container.decode(UInt64.self) {
                    self = .number(value)
                } else {
                    self = .text(try container.decode(String.self))
                }
            }
        }

        struct Properties: Decodable {
            let developerModeStatus: String?
            let name: String?

            private enum CodingKeys: String, CodingKey { case developerModeStatus, name }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                developerModeStatus = try container.decodeIfPresent(String.self, forKey: .developerModeStatus)
                name = try? container.decodeIfPresent(String.self, forKey: .name)
            }
        }

        struct Connection: Decodable {
            let pairingState: String?
            let transportType: String?
            let tunnelState: String?
            let potentialHostnames: [String]?

            private enum CodingKeys: String, CodingKey {
                case pairingState, transportType, tunnelState, potentialHostnames
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                pairingState = try container.decodeIfPresent(String.self, forKey: .pairingState)
                transportType = try container.decodeIfPresent(String.self, forKey: .transportType)
                tunnelState = try container.decodeIfPresent(String.self, forKey: .tunnelState)
                potentialHostnames = try? container.decodeIfPresent([String].self, forKey: .potentialHostnames)
            }
        }
    }
}
