import Foundation
#if canImport(os)
import os
#endif

/// The four routes the iOS half of the devices block asks, and the one place
/// this helper touches `usbmuxd` or Xcode.
///
/// Everything here leaves the actor first, for the reason the adb routes do: a
/// conversation with a system daemon is a socket, a question to Xcode is a
/// process, and this actor also serves sampling, IPC and Telegram.
extension LiveHelperDaemon {
    func describeIosFacts() async throws -> HelperRouteResponse {
        try response(type: "ios_facts", value: await iosFacts())
    }

    func iosFacts() async -> IosFacts {
        let actions = dependencies.iosActions
        let attached = await Self.awayFromActor { (try? actions.devices()) ?? [] }
        let known = await details(of: attached)
        let present = Set(attached.map(\.udid))
        // What the helper knows of phones `usbmuxd` does not list right now,
        // by the owner's word of 2026-09-25: a phone on Wi-Fi sync comes and
        // goes by the minute — 111 times between 14:27 and 15:17 that day —
        // and a row that came and went with it made the block jump each
        // time. Out of memory rather than the table, because this is asked
        // every three seconds and this helper is the only writer. See
        // `docs/records/2026-09-25-an-iphone-that-stays-on-the-list-design.md`.
        let away = known
            .filter { !present.contains($0.key) }
            .sorted { $0.key < $1.key }
        let xcode = await xcodeFacts(about: attached.map(\.udid) + away.map(\.key))

        var devices = attached.map {
            IosDeviceFact($0, details: known[$0.udid], xcode: xcode[$0.udid])
        }
        var remembered: [RememberedIosDeviceFact] = []
        for (udid, details) in away {
            // A phone Xcode reaches is one that can be debugged, and that is
            // what the row is about — by the owner's word of 2026-09-26. Only a
            // phone this helper already knows: the list still comes from
            // `usbmuxd` and its memory, as decided on 2026-09-22.
            if let said = xcode[udid], let reach = said.reach {
                devices.append(IosDeviceFact(udid: udid, reachedBy: said, link: reach, details: details))
            } else {
                remembered.append(RememberedIosDeviceFact(udid: udid, details: details, xcode: xcode[udid]))
            }
        }
        return IosFacts(devices: devices, remembered: remembered, simulators: await simulators())
    }

    /// What `simctl` lists, and what it listed last when it cannot be asked.
    /// A failure is written down once, when it starts: this is asked every
    /// three seconds. No Xcode is no failure — nothing was asked.
    ///
    /// A failure is not an empty list. A stopped simulator the owner pinned
    /// has a row only while it is listed, and on 2026-11-06, with `simctl`
    /// missing its three seconds 38 times in three hours on a loaded Mac, the
    /// row went and came back: «почему периодически пропадает симулятор, хотя
    /// я его закрепил?». A list that is a few seconds old is what was true a
    /// moment ago; an empty one never was.
    func simulators() async -> [IosSimulatorFact] {
        let coreDevice = dependencies.coreDevice
        switch await Self.awayFromActor({ Result { try coreDevice.simulators() } }) {
        case let .success(listed):
            simulatorsUnreadable = false
            simulatorsListed = listed
            return listed
        case let .failure(error):
            if case CoreDeviceFailure.noXcode = error { return [] }
            if !simulatorsUnreadable { IosActionLog.simulatorsUnreadable(error) }
            simulatorsUnreadable = true
            return simulatorsListed
        }
    }

    /// The press that does what Xcode does before a build, for a phone Flutter
    /// would refuse over Developer Mode. The first thing Saqlume does to an
    /// iPhone itself, and only ever from a press: see
    /// `docs/records/2026-09-26-an-iphone-ready-for-debugging-design.md`.
    func prepareIosDevice(udid: String) async throws -> HelperRouteResponse {
        let coreDevice = dependencies.coreDevice
        do {
            try await Self.awayFromActor { Result { try coreDevice.prepare(udid: udid) } }.get()
            IosActionLog.done("prepare_ios_device")
        } catch {
            IosActionLog.refused("prepare_ios_device", error: error)
            throw error
        }
        return HelperRouteResponse(type: "ios_prepared", payload: [:])
    }

    /// The press that pairs a phone with Xcode, for one Flutter would refuse
    /// as unpaired. Only ever from a press, like the one above, and for one
    /// more reason: the phone may ask its owner whether to trust this Mac. See
    /// `docs/records/2026-10-05-an-iphone-paired-from-the-panel-design.md`.
    func pairIosDevice(udid: String) async throws -> HelperRouteResponse {
        let coreDevice = dependencies.coreDevice
        do {
            try await Self.awayFromActor { Result { try coreDevice.pair(udid: udid) } }.get()
            IosActionLog.done("pair_ios_device")
        } catch {
            IosActionLog.refused("pair_ios_device", error: error)
            throw error
        }
        return HelperRouteResponse(type: "ios_paired", payload: [:])
    }

    /// What Xcode says of the phones the block is about to show.
    ///
    /// Nothing at all is asked when there are none, and nothing when there is
    /// no Xcode — which is found out from files, see `CoreDeviceActions`. A
    /// failure is written down once, when it starts, and a change in what is
    /// said once per change: this is asked every three seconds, and the change
    /// is what the next refusal from Flutter has to be read against.
    private func xcodeFacts(about udids: [String]) async -> [String: XcodeDeviceFacts] {
        guard !udids.isEmpty else { return [:] }
        let coreDevice = dependencies.coreDevice
        let asked = await Self.awayFromActor { Result { try coreDevice.coreDeviceListing() } }
        let everything: [String: XcodeDeviceFacts]
        switch asked {
        case let .success(said):
            everything = said.facts
            // Beside the cached answer, for the phone lease: one more name of
            // each iPhone, read from the question already asked.
            deviceLeaseState.noteCoreDeviceIdentifiers(said.identifiers)
            deviceLeaseState.noteCoreDeviceSpellings(said.spellings)
            xcodeUnreadable = false
        case let .failure(error):
            if case CoreDeviceFailure.noXcode = error { return [:] }
            if !xcodeUnreadable { IosActionLog.unreadable(error) }
            xcodeUnreadable = true
            return [:]
        }
        // Only for a phone CoreDevice reaches: one it does not is refused
        // by Flutter already, and a process for nobody is not worth starting.
        let listing = listing(wanted: udids.contains { everything[$0]?.reach != nil })
        var shown: [String: XcodeDeviceFacts] = [:]
        for udid in udids {
            guard var said = everything[udid] else { continue }
            // A phone the answer does not mention is one Flutter does not
            // list either.
            if said.reach != nil { said.listed = listing.map { $0[udid] ?? false } }
            shown[udid] = said
            if xcodeSaid[udid] != said { IosActionLog.xcodeSays(said, of: udid) }
            xcodeSaid[udid] = said
        }
        return shown
    }

    /// What `xcdevice list` says, as far as this helper has heard.
    ///
    /// Never waited for: the tool takes 2.6 s and the block asks every three,
    /// so an answer that waited would be late every time. The question goes
    /// out beside the answer, at most once in `xcdeviceRefresh`, and what it
    /// brings is in the answers that follow. An answer older than
    /// `xcdeviceFreshness` is no answer — that is a panel opened after hours
    /// shut, and its first row must not repeat what was true then.
    private func listing(wanted: Bool) -> [String: Bool]? {
        let age = xcdeviceAskedAt.map { dependencies.monotonicClock() - $0 }
        if wanted, xcdeviceQuestion == nil, age.map({ $0 >= Self.xcdeviceRefresh }) ?? true {
            let coreDevice = dependencies.coreDevice
            xcdeviceQuestion = Task {
                let asked = await Self.awayFromActor { Result { try coreDevice.listed() } }
                heard(asked)
            }
        }
        guard let age, age < Self.xcdeviceFreshness else { return nil }
        return xcdeviceSaid
    }

    private func heard(_ asked: Result<[String: Bool], any Error>) {
        xcdeviceSaid = try? asked.get()
        xcdeviceAskedAt = dependencies.monotonicClock()
        xcdeviceQuestion = nil
    }

    /// The one press that takes an iPhone out of the block for good.
    ///
    /// The database and this helper's memory both, because the memory is what
    /// the rows are drawn from: a phone forgotten in the table alone would stand
    /// in the block until the next restart. It touches no phone and no
    /// `usbmuxd` — which is why it is answered in the connection's line.
    ///
    /// A phone still around is listed again the next time `usbmuxd` has it, by
    /// its UDID, and gets its name back from the next cable: forgetting it is
    /// forgetting what it said.
    func forgetIosDevice(udid: String) async throws -> HelperRouteResponse {
        do {
            try await requireStore().persistence.forgetIosDevice(udid)
        } catch {
            logFailure(component: "ios", operation: "forget_device", error: error)
            throw error
        }
        iosDetails[udid] = nil
        return HelperRouteResponse(type: "ios_forgotten", payload: [:])
    }

    /// What each attached device has said about itself.
    ///
    /// **Only a phone on the cable is ever spoken to.** `usbmuxd` reaches a
    /// phone on Wi-Fi sync through a Bonjour record, and a question that phone
    /// does not answer takes the record down with it: the device detaches, the
    /// row leaves the panel, and it returns only when the network says
    /// something new — 2026-09-23 that was an hour, and only a cable ended it.
    /// Down a cable the same question costs six milliseconds and disturbs
    /// nothing. So the cable asks and the database remembers, and a row drawn
    /// over Wi-Fi is drawn from that memory. The evidence is in
    /// `docs/records/2026-09-23-an-iphone-that-only-the-cable-brought-back-report.md`,
    /// the choice in
    /// `docs/records/2026-09-23-an-ios-name-that-outlives-the-helper-design.md`.
    ///
    /// What that costs is one row: a phone that has never been on the cable of
    /// this Mac is drawn by its UDID until it is plugged in once. What it buys
    /// is that Saqlume never again knocks a phone off its own panel.
    ///
    /// On the cable the appetite is the old one. A phone that said nothing is
    /// asked again at once — that silence is a locked phone, and the name
    /// should appear the moment its owner unlocks it. A name in hand is asked
    /// again after five minutes, which is how a rename arrives.
    private func details(of attached: [UsbmuxDeviceEntry]) async -> [String: IosDeviceDetails] {
        await loadRememberedIosNames()
        let now = dependencies.monotonicClock()
        let unasked = attached.filter { isWorthAsking($0, at: now) }
        guard !unasked.isEmpty else { return answersKnown() }

        let actions = dependencies.iosActions
        let asked = await Self.awayFromActor { () -> [String: IosDeviceDetails] in
            var found: [String: IosDeviceDetails] = [:]
            for device in unasked {
                guard let said = try? actions.details(onDevice: device.id),
                      !said.isEmpty
                else { continue }
                found[device.udid] = said
            }
            return found
        }
        for device in unasked {
            iosDetails[device.udid] = IosDeviceMemory(
                // A question that came back empty keeps what the phone said
                // before: the row is about the phone, not about the moment the
                // question happened to miss.
                details: asked[device.udid] ?? iosDetails[device.udid]?.details,
                askedAt: now
            )
            if let said = asked[device.udid] {
                await remember(said, of: device.udid)
            }
        }
        return answersKnown()
    }

    /// Whether this device is worth a conversation now.
    ///
    /// Never over the network, whatever is or is not known about it: see
    /// `details(of:)`.
    private func isWorthAsking(_ entry: UsbmuxDeviceEntry, at now: TimeInterval) -> Bool {
        guard entry.link == .usb else { return false }
        guard let memory = iosDetails[entry.udid], memory.details != nil else { return true }
        return now - memory.askedAt >= Self.iosNameRefresh
    }

    /// Only what devices actually said. A remembered silence is a reason not to
    /// ask again this minute, never a fact for the panel.
    private func answersKnown() -> [String: IosDeviceDetails] {
        iosDetails.compactMapValues(\.details)
    }

    /// The table, read once into memory.
    ///
    /// Once, because this helper is the only writer of it: nothing can change
    /// underneath. A read that failed is not remembered as done, so a database
    /// that was not up yet is tried again on the next question.
    ///
    /// The age of a row travels into the memory as if the question had been
    /// asked that long ago, so a name learnt yesterday is refreshed by the
    /// first cable and one learnt a minute ago is not asked twice.
    private func loadRememberedIosNames() async {
        guard !hasLoadedIosNames else { return }
        guard let remembered = try? await requireStore()
            .persistence.rememberedIosDevices() else { return }
        hasLoadedIosNames = true
        let now = dependencies.monotonicClock()
        let wall = dependencies.clock()
        for row in remembered where iosDetails[row.udid] == nil {
            let age = max(0, wall.timeIntervalSince(row.rememberedAt))
            iosDetails[row.udid] = IosDeviceMemory(details: row.details, askedAt: now - age)
        }
    }

    /// What the phone said, kept for the next run of this helper.
    private func remember(_ details: IosDeviceDetails, of udid: String) async {
        let remembered = RememberedIosDevice(
            udid: udid,
            details: details,
            rememberedAt: dependencies.clock()
        )
        do {
            try await requireStore().persistence.rememberIosDevice(remembered)
        } catch {
            // The row is drawn either way, and a name that failed to be written
            // costs one question down the next cable. So this is said and not
            // raised.
            logFailure(component: "ios", operation: "remember_name", error: error)
        }
    }
}

/// What one iOS device said about itself, and when it was asked.
struct IosDeviceMemory: Sendable {
    /// Nothing when the device was asked and would not say — a remembered
    /// silence, which is a fact about the question rather than about the phone.
    var details: IosDeviceDetails?
    /// Monotonic seconds rather than a date: this is the rate of asking, and a
    /// rate that moved with the wall clock would fire a burst of questions at a
    /// phone the moment the machine's time was corrected.
    var askedAt: TimeInterval
}

extension LiveHelperDaemon {
    /// How long a name from a phone on the cable stands before it is asked
    /// again.
    static let iosNameRefresh: TimeInterval = 300

    /// How often `xcdevice` is asked while an iPhone Xcode reaches is on
    /// screen, and how long its answer stands.
    static let xcdeviceRefresh: TimeInterval = 15
    static let xcdeviceFreshness: TimeInterval = 60
}

/// Where the iOS half's own words go: the system log at `notice`, for the reason
/// `AdbActionLog` gives — a press, and a change in what Xcode says, are each one
/// event worth reading hours later, and that level lands on disk.
enum IosActionLog {
    private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "ios")

    static func done(_ operation: String) {
        log.notice("ios \(operation, privacy: .public): done")
    }

    static func refused(_ operation: String, error: any Error) {
        let code = (error as? any HelperRouteFailure)?.routeFailureCode ?? "unknown"
        let cause = (error as? CoreDeviceFailure) ?? (error as? CoreDevicePairingFailure)?.cause
        let spoken = cause?.spokenByXcode ?? ""
        log.notice(
            """
            ios \(operation, privacy: .public) refused: \
            \(code, privacy: .public) \(spoken, privacy: .public)
            """
        )
    }

    /// The UDID in the clear: it is the name `flutter run -d` is given, and a
    /// line that cannot be matched to the phone Flutter refused is no evidence.
    static func xcodeSays(_ said: XcodeDeviceFacts, of udid: String) {
        log.notice(
            """
            ios xcode \(udid, privacy: .public): \
            developer_mode=\(said.developerMode, privacy: .public) \
            paired=\(said.paired, privacy: .public) \
            reach=\(said.reach?.rawValue ?? "none", privacy: .public) \
            listed=\(said.listed.map(String.init) ?? "unknown", privacy: .public)
            """
        )
    }

    static func unreadable(_ error: any Error) {
        let code = (error as? any HelperRouteFailure)?.routeFailureCode ?? "unknown"
        let spoken = (error as? CoreDeviceFailure)?.spokenByXcode ?? ""
        log.notice(
            "ios xcode unreadable: \(code, privacy: .public) \(spoken, privacy: .public)"
        )
    }

    static func simulatorsUnreadable(_ error: any Error) {
        let code = (error as? any HelperRouteFailure)?.routeFailureCode ?? "unknown"
        let spoken = (error as? CoreDeviceFailure)?.spokenByXcode ?? ""
        log.notice(
            "ios simulators unreadable: \(code, privacy: .public) \(spoken, privacy: .public)"
        )
    }
}
