import Foundation
#if canImport(os)
import os
#endif

/// The six routes the devices block asks, and the one place they touch adb.
///
/// Everything here leaves the actor first. A conversation with the adb server
/// is a socket to a foreign daemon that can sit for twelve seconds, and this
/// actor also serves sampling, IPC and Telegram — the same reason
/// `describeHooks` hops off it before reading files.
extension LiveHelperDaemon {
    func describeAdbFacts() async throws -> HelperRouteResponse {
        try response(type: "adb_facts", value: await adbFacts())
    }

    func connectDeviceOverWifi(
        serial: String,
        port: UInt16
    ) async throws -> HelperRouteResponse {
        let actions = dependencies.adbActions
        let connected = try await askingAdb("connect_device_over_wifi") {
            try actions.switchToWifi(serial: serial, tcpPort: port)
        }
        // On the cable the server's name for the phone is the serial printed on
        // it, so there is nothing to ask here but what the phone says about
        // itself — asked on the cable, where it has just come back from its
        // restart.
        let model = await modelOf(serial: connected.serial)
        await remember(
            address: connected.address,
            of: connected.serial,
            model: model,
            said: await whatItSays(transport: connected.serial)
        )
        return try response(type: "adb_connected", value: AdbConnection(connected))
    }

    func connectDeviceAtAddress(address: String) async throws -> HelperRouteResponse {
        let actions = dependencies.adbActions
        let connected = try await askingAdb("connect_device_at_address") {
            try actions.connect(address: address)
        }
        // The server's name for a device reached this way is the address, and a
        // row remembered under an address says nothing about which phone it is:
        // on 2026-09-22 two SM_A556E stood in the block, one called by its
        // serial and one by an IP, and the owner asked why. So the phone is
        // asked for the serial on its back — the same ask the live list makes,
        // once, off a press rather than off the panel's three-second question.
        // One that does not answer keeps the address for a name: that is at
        // least where it answered. Whichever name wins, the older one at this
        // address goes with the write — see `SQLiteAdbAddressStore.remember`.
        let model = await modelOf(serial: connected.serial)
        let printed = await Self.awayFromActor {
            (try? actions.phoneSerial(onTransport: connected.serial)) ?? nil
        }
        let said = await whatItSays(transport: connected.serial)
        // The database is read only when the phone would not answer, which is
        // the rare half of this press. What it said of itself before stays only
        // with the name it was known by: a phone that said another serial is
        // another phone, made by whoever made it and called whatever it is
        // called.
        let known = printed == nil || !said.isWhole
            ? await knownRow(at: connected.address)
            : nil
        let name = printed ?? known?.serial ?? connected.serial
        let kept = known?.serial == name ? known?.said : nil
        await remember(
            address: connected.address,
            of: name,
            model: model,
            said: kept.map(said.filled(from:)) ?? said
        )
        return try response(type: "adb_connected", value: AdbConnection(connected))
    }

    /// The one press that takes a phone out of the block for good.
    ///
    /// It touches no adb server at all — what it undoes is a row in the
    /// database — and that is deliberate: the remembered rows are the whole
    /// block when the server is gone, which is exactly the minute the owner is
    /// most likely to be looking at a phone he has finished with.
    ///
    /// Forgetting what nobody remembers is not a failure. The row can go
    /// between the press and the write, and a press that changed nothing has
    /// nothing to report.
    func forgetAdbAddress(address: String) async throws -> HelperRouteResponse {
        do {
            try await requireStore().persistence.forgetAdbAddress(address)
        } catch {
            logFailure(component: "adb", operation: "forget_address", error: error)
            throw error
        }
        return HelperRouteResponse(type: "adb_forgotten", payload: [:])
    }

    func disconnectDevice(address: String) async throws -> HelperRouteResponse {
        let actions = dependencies.adbActions
        try await askingAdb("disconnect_device") {
            try actions.disconnect(address: address)
        }
        return HelperRouteResponse(type: "adb_disconnected", payload: [:])
    }

    /// Only ever from a press of the owner's, and the answer is the same picture
    /// the block already draws: he pressed to see a server, so he is shown one.
    func startAdbServer() async throws -> HelperRouteResponse {
        let launcher = dependencies.adbLauncher
        let binary = try await askingAdb("start_adb_server") { try launcher.start() }
        AdbActionLog.started(binary: binary.path)
        return try response(type: "adb_facts", value: await adbFacts())
    }
}

extension LiveHelperDaemon {
    func adbFacts() async -> AdbFacts {
        let actions = dependencies.adbActions
        let seen = await Self.awayFromActor { () -> (Int?, [AdbDevice]) in
            let version = try? actions.serverVersion()
            // Nothing else is asked when no server answered: the list would ask
            // the same dead socket a second time.
            guard version != nil else { return (nil, []) }
            return (version, (try? actions.devices()) ?? [])
        }
        let said = await whatPhonesSay(of: seen.1)
        let remembered = (try? await requireStore().persistence.rememberedAdbAddresses()) ?? []
        let virtual = dependencies.virtualDevices
        let (avds, windows) = await Self.awayFromActor { (virtual.avdNames(), virtual.avdWindows()) }
        return AdbFacts(
            devices: seen.1.map {
                var fact = AdbDeviceFact(
                    $0,
                    askedSerial: said.serials[Self.connection($0)] ?? nil,
                    said: said.says[Self.connection($0)] ?? .nothing
                )
                fact.avdWindow = fact.avdName.flatMap { windows[$0] }
                return fact
            },
            version: seen.0,
            remembered: remembered,
            avds: avds
        )
    }

    /// How long a phone whose serial ask failed waits before it is asked
    /// again. See `whatPhonesSay(of:)`.
    static let serialRetry: TimeInterval = 30

    /// The serial printed on each phone the server names by address, and what
    /// each phone the server lists at all says about itself.
    ///
    /// Asked once per name: the block asks for these facts every three seconds
    /// while the panel is open, and the phone answers in about a tenth of a
    /// second — a cost worth paying when an address first appears and worth
    /// nothing at all twenty times a minute.
    ///
    /// The moment a name leaves the list its entries go with it, because DHCP
    /// can hand that address to another phone, and a kept pair would then name
    /// the wrong one — which is the very confusion the serial answers.
    ///
    /// A serial ask that failed is no answer: kept as «said nothing», the
    /// address stood in for the serial while it stayed listed, and a phone on
    /// the network and on the cable could carry two leases. It is asked again
    /// once `serialRetry` has passed (`phoneSerialFailures`). So is a phone's
    /// failed ask of what it says about itself (`phoneSaysFailures`): kept as
    /// «said nothing», its card stood without a maker, a name and an Android.
    ///
    /// The serial is asked only on the network: on the cable the server already
    /// calls the phone by it. The rest is asked on both, because the server's
    /// list has no word for it on either.
    ///
    /// Only a device the server calls `device` is asked. A phone that is offline
    /// or not yet allowed has no shell to answer with, and the ask would sit on
    /// its deadline in front of the panel's next question.
    ///
    /// Two questions in flight at once would ask the phone twice and then agree,
    /// because the answer is written after the asking. That is worth a tenth of
    /// a second rather than a lock: the panel asks one at a time, and what comes
    /// back is the same answer either way.
    ///
    /// Kept under the connection rather than the name alone (see
    /// `connection(_:)`): an emulator stopped and another started on its port
    /// between two listings keeps the name `emulator-5554`, and what the first
    /// said — the AVD a lease is kept under — must not become the second's.
    /// An emulator that has not said its AVD is asked again at every listing:
    /// one still booting, or slower than the deadline, cannot be leased
    /// without it.
    private func whatPhonesSay(
        of devices: [AdbDevice]
    ) async -> (serials: [String: String?], says: [String: AdbPhoneSays]) {
        let listed = Set(devices.map(Self.connection))
        phoneSerials = phoneSerials.filter { listed.contains($0.key) }
        phoneSerialFailures = phoneSerialFailures.filter { listed.contains($0.key) }
        phoneSays = phoneSays.filter { listed.contains($0.key) }
        phoneSaysFailures = phoneSaysFailures.filter { listed.contains($0.key) }
        let answering = devices.filter { $0.state == .device }
        let now = dependencies.clock()
        // A failed ask waits `serialRetry` rather than a listing: a phone that
        // keeps failing would otherwise sit on its deadline in front of every
        // question of the panel's.
        let unaskedSerials = answering
            .filter { $0.link == .network }
            .map(Self.connection)
            .filter { phoneSerials[$0] == nil }
            .filter { Self.due(phoneSerialFailures[$0], now: now) }
        // An emulator is asked at every listing. A new adb server numbers its
        // connections from 1 again, so an emulator swapped on its port across
        // a restart of the server can stand under the old one's connection,
        // and its AVD is the key of a lease. It is on this Mac and answers at
        // once; a phone is asked only once per connection, and after a failed
        // ask once `serialRetry` has passed.
        let unaskedSays = answering
            .filter { device in
                let connection = Self.connection(device)
                return device.isEmulator
                    || (phoneSays[connection] == nil && Self.due(phoneSaysFailures[connection], now: now))
            }
            .map(Self.connection)
        guard !unaskedSerials.isEmpty || !unaskedSays.isEmpty else {
            return (phoneSerials, phoneSays)
        }

        let actions = dependencies.adbActions
        let asked = await Self.awayFromActor {
            () -> (
                serials: [String: String?], failed: Set<String>,
                says: [String: AdbPhoneSays], silent: Set<String>
            ) in
            var serials: [String: String?] = [:]
            var failed: Set<String> = []
            var says: [String: AdbPhoneSays] = [:]
            var silent: Set<String> = []
            // Each phone is asked its serial and then about itself, so that two
            // asks of one phone stand together.
            for device in answering {
                let name = device.serial
                let connection = Self.connection(device)
                if unaskedSerials.contains(connection) {
                    do {
                        serials.updateValue(
                            try actions.phoneSerial(onTransport: name), forKey: connection)
                    } catch {
                        failed.insert(connection)
                    }
                }
                if unaskedSays.contains(connection) {
                    do {
                        says[connection] = try actions.whatThePhoneSays(onTransport: name)
                    } catch {
                        silent.insert(connection)
                    }
                }
            }
            return (serials, failed, says, silent)
        }
        for (connection, serial) in asked.serials {
            phoneSerials.updateValue(serial, forKey: connection)
            phoneSerialFailures[connection] = nil
        }
        for connection in asked.failed {
            phoneSerialFailures[connection] = now
        }
        for connection in asked.says.keys {
            phoneSaysFailures[connection] = nil
        }
        // An emulator is asked at every listing whatever its last ask did,
        // and a failed one keeps what it said before, as one that named no
        // AVD does.
        for connection in asked.silent {
            phoneSaysFailures[connection] = now
        }
        // An emulator's ask that named no AVD — it timed out — keeps what the
        // same connection said before, so the row does not lose its name.
        phoneSays.merge(asked.says) { known, asked in
            asked.avdName == nil && known.avdName != nil ? known : asked
        }
        return (phoneSerials, phoneSays)
    }

    /// Whether an ask that last failed at `failed` is due again: never failed,
    /// or `serialRetry` ago.
    static func due(_ failed: Date?, now: Date) -> Bool {
        failed.map { now.timeIntervalSince($0) >= serialRetry } ?? true
    }

    /// The key a device's answers are kept under: its name and the number the
    /// server gave this connection, or the name alone where the server printed
    /// no number.
    static func connection(_ device: AdbDevice) -> String {
        device.transportID.map { "\(device.serial)#\($0)" } ?? device.serial
    }

    /// What the phone says about itself, asked of it at a press — see
    /// `AdbActions.whatThePhoneSays(onTransport:)`.
    private func whatItSays(transport: String) async -> AdbPhoneSays {
        let actions = dependencies.adbActions
        return await Self.awayFromActor {
            (try? actions.whatThePhoneSays(onTransport: transport)) ?? .nothing
        }
    }

    /// The model the server prints for that device, when it prints one — worth
    /// remembering beside the address, because «SM_A556E» is a phone and
    /// «RZCX61HDS1H» is a sticker on its back.
    private func modelOf(serial: String) async -> String? {
        let actions = dependencies.adbActions
        let devices = await Self.awayFromActor { (try? actions.devices()) ?? [] }
        return devices.first { $0.serial == serial }?.model
    }

    /// The row this address was already filed under, for a press that could
    /// not learn the name itself, or what the phone says about itself.
    ///
    /// A phone answers `ro.serialno` in about a tenth of a second, but a shell
    /// can say nothing at all and a transport can die mid-question. The row
    /// being reconnected already carried a name, learnt at this very address,
    /// and a press that learnt nothing has no business erasing it.
    ///
    /// That loss has happened once already, by a shorter road: the build of
    /// 2026-09-22 did not ask at all, and one press put `192.168.15.157:5555`
    /// where `RZCXC0LYZ8Y` had stood. The row it left stood in the owner's
    /// block for a day as a phone nobody could name. Asking closed that road;
    /// this closes the one a silent phone leaves open.
    ///
    /// A name can go out of date — another phone may hold that address by now —
    /// and it is rewritten the moment one answers there again.
    private func knownRow(at address: String) async -> RememberedAdbAddress? {
        let remembered = (try? await requireStore().persistence.rememberedAdbAddresses()) ?? []
        return remembered.first { $0.address == address }
    }

    /// The phone under the name it is to be called by later, which is not
    /// always the name the server used to reach it.
    private func remember(
        address: String,
        of serial: String,
        model: String?,
        said: AdbPhoneSays
    ) async {
        let remembered = RememberedAdbAddress(
            serial: serial,
            model: model,
            said: said,
            address: address,
            rememberedAt: dependencies.clock()
        )
        do {
            try await requireStore().persistence.rememberAdbAddress(remembered)
        } catch {
            // The connection is made either way, and a forgotten address costs
            // one cable rather than a wrong connection. So this is said and not
            // raised.
            logFailure(component: "adb", operation: "remember_address", error: error)
        }
    }

    /// Runs the work off the actor and says out loud whatever adb answered.
    private func askingAdb<Value: Sendable>(
        _ operation: String,
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        do {
            let value = try await Self.awayFromActor { Result { try work() } }.get()
            AdbActionLog.done(operation)
            return value
        } catch {
            AdbActionLog.refused(operation, error: error)
            throw error
        }
    }

    static func awayFromActor<Value: Sendable>(
        _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        await Task.detached(operation: work).value
    }
}

/// One device's connection, as the answer carries it.
struct AdbConnection: Codable, Equatable, Sendable {
    let serial: String
    let address: String

    init(_ connected: AdbConnectedDevice) {
        serial = connected.serial
        address = connected.address
    }
}

/// Where an action's own words go.
///
/// The system log at `notice`, because that level lands on disk and because
/// every line here describes one press of the owner's — including an ordinary
/// refusal, which is not a breakage. The words adb said cannot travel over the
/// wire (`IPC/HelperRouteFailure.swift` says why), so this is the place they
/// can still be read an hour later.
enum AdbActionLog {
    private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "adb")

    static func done(_ operation: String) {
        log.notice("adb \(operation, privacy: .public): done")
    }

    static func refused(_ operation: String, error: any Error) {
        let code = (error as? any HelperRouteFailure)?.routeFailureCode ?? "unknown"
        let spoken = Self.spoken(in: error) ?? ""
        log.notice(
            """
            adb \(operation, privacy: .public) refused: \
            \(code, privacy: .public) \(spoken, privacy: .public)
            """
        )
    }

    static func started(binary: String) {
        log.notice("adb server started by \(binary, privacy: .public)")
    }

    private static func spoken(in error: any Error) -> String? {
        if let failure = error as? AdbActionFailure { return failure.spokenByAdb }
        if let failure = error as? AdbLaunchFailure { return failure.spokenByAdb }
        return nil
    }
}
