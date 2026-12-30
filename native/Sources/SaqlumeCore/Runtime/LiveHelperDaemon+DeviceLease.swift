import Foundation

/// The six routes of the phone lease: an agent takes, gives back and looks at
/// test phones, the owner takes and frees them from the panel, and the hook
/// bridge asks whether a command may touch one. See
/// `docs/records/2026-11-04-device-lease-design.md`.
///
/// The rules are `DeviceLeaseBook`'s and the order of decisions is the desk's
/// (`DeviceLeaseDesk`); what is here is who the caller is, which phone a name
/// means, and how an answer reads. A lease is for every session, the owner's
/// or not: unlike `run_in_app` it lends nothing, it only tells sessions apart.
extension LiveHelperDaemon {
    // MARK: - Lifecycle

    /// Makes the desk over `store` and reads what the last run left.
    ///
    /// The desk is subscribed to before it loads, so the leases the load
    /// settles reach the snapshot like any other change. A load that fails
    /// leaves an empty desk standing: leasing must not wait on a database the
    /// rest of the helper already works without. The sampling cycle reads the
    /// store again until it can (`settleTheDeviceLeases`).
    ///
    /// The journal of installs made without a lease starts the same way, over
    /// `journalStore`, and a load of it that fails leaves an empty journal.
    func startDeviceLeases(
        in store: any DeviceLeaseStore, journal journalStore: any DeviceLeaseJournalStore
    ) async {
        let registry = sessionRegistry
        let box = grantNoticeBox
        let preferred = dependencies.preferredLanguages.preferredLanguages
        let language: @Sendable () -> AppLanguage.Resolved = { [shared] in
            shared.settings().language.resolved(preferring: preferred)
        }
        let desk = DeviceLeaseDesk(
            store: store,
            clock: dependencies.clock,
            isLive: { [shared] in Self.isLive($0, in: registry, rows: shared.snapshot()?.agents ?? []) },
            oneCaller: { Self.oneCaller($0, $1, in: registry) },
            isRunning: { registry.running($0) },
            fate: { Self.fate(of: $0, in: registry) },
            window: { [state = deviceLeaseState, clock = dependencies.clock] in state.window(at: clock()) },
            reaches: { [state = deviceLeaseState, clock = dependencies.clock] in state.reaches($0, at: clock()) },
            granted: { given in
                for (lease, ofSeveral) in given {
                    Self.tell(
                        lease.holder, Self.grantNotice(lease, ofSeveral: ofSeveral, in: language()), in: box,
                        process: lease.process)
                }
            },
            returned: { leases in
                for lease in leases {
                    guard case let .session(vendor, sessionID) = lease.holder else { continue }
                    box?.forget(
                        vendor: vendor, sessionID: sessionID, process: lease.process,
                        running: { registry.running($0) }
                    ) { AgentNotices.isGrant($0, of: lease.device) }
                }
            }
        )
        deviceLeaseState.startWatchingWindow(at: dependencies.clock())
        let journal = DeviceLeaseJournal(
            store: journalStore, keptFor: tuned.seconds(.leaseJournal, per: SettingValues.day), clock: dependencies.clock)
        try? await desk.setTerms(DeviceLeaseTerms(tuned))
        let changes = await desk.changes()
        let recorded = await journal.changes()
        do {
            try await loadDeviceLeases(into: desk)
        } catch {
            logFailure(component: "device_lease", operation: "load", error: error)
        }
        do {
            try await journal.load()
        } catch {
            logFailure(component: "device_lease_journal", operation: "load", error: error)
        }
        deviceLeaseState.set(desk: desk, journal: journal)
        await foundation?.settings.follow(DeviceLeaseTerms.settings + [.leaseJournal]) { [weak self] values in
            do { try await desk.setTerms(DeviceLeaseTerms(values)) } catch {
                await self?.logFailure(component: "device_lease", operation: "set_terms", error: error)
            }
            await journal.keep(for: values.seconds(.leaseJournal, per: SettingValues.day))
        }
        deviceLeaseWatch = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                await self.republishDeviceLeases()
            }
        }
        deviceLeaseJournalWatch = Task { [weak self] in
            for await _ in recorded {
                guard let self else { return }
                await self.republishDeviceLeases()
            }
        }
    }

    /// Reads what the last run left into `desk` and drops the leases kept
    /// under an emulator's port.
    private func loadDeviceLeases(into desk: DeviceLeaseDesk) async throws {
        try await desk.load()
        let ports = try await desk.dropLeases {
            $0.platform == .android && LeasablePhone.isEmulatorSerial($0.device)
        }
        if !ports.isEmpty {
            // Kept by a build that leased an emulator by its port: the
            // port names whichever emulator runs there now, not the one
            // taken (2026-11-05).
            try? foundation?.logger.log(
                level: .info,
                event: "runtime.device_lease.port_leases_dropped",
                fields: [
                    "component": .string("device_lease"),
                    "operation": .string("load"),
                    "status": .string("dropped"),
                    "count": .number(Double(ports.count)),
                ]
            )
        }
    }

    func stopDeviceLeases() {
        deviceLeaseWatch?.cancel()
        deviceLeaseWatch = nil
        deviceLeaseJournalWatch?.cancel()
        deviceLeaseJournalWatch = nil
        deviceLeaseState.set(desk: nil, journal: nil)
    }

    // MARK: - Routes

    func takeDevice(_ take: DeviceTakeRequest, context: RequestContext) async throws -> HelperRouteResponse {
        let term = try Self.leaseDuration(take.term, longest: tuned.seconds(.leaseLongest))
        // Any wait queues: a place lasts while the phone is held ahead of it,
        // however long the caller meant to wait (the owner's word of
        // 2026-12-01, «бери вариант 3»). The word is still checked as a
        // duration, so a typo is told and not taken for a wish to queue.
        let queue = try Self.leaseDuration(take.wait, longest: .infinity) != nil
        let (holder, process) = try await callerHolderAndProcess(context)
        let desk = try requireDeviceLeaseDesk()
        let phone: LeasablePhone
        let listing: LeaseListing
        let outcome: TakeOutcome
        let stored: Bool
        let several = try await phonesNamed(take.devices, at: desk)
        if let (phones, listed) = several, phones.count > 1 {
            let (any, kept) = try await saved {
                try await desk.take(
                    anyOf: phones, by: holder, process: process, for: term, apps: take.apps, queue: queue)
            }
            guard case let .got(device, got) = any, let one = phones.first(where: { $0.key == device }) else {
                return Self.marked(
                    await noneAnswer(any, phones: phones, listing: listed, caller: holder, process: process, desk: desk),
                    saved: kept)
            }
            (phone, listing, outcome, stored) = (one, listed, got, kept)
        } else {
            // Several names of one device are a call for it.
            (phone, listing) = try await self.phone(named: take.devices?.first ?? take.device, at: desk, for: holder)
            (outcome, stored) = try await saved {
                try await desk.take(phone, by: holder, process: process, for: term, apps: take.apps, queue: queue)
            }
        }
        // The desk took it for the id the caller lives under now, which a
        // cycle between the naming and the desk may have changed, or for
        // another id of the same session that holds or waits for the phone.
        let caller = await desk.caller(holder, at: phone.key, process: process)
        switch outcome {
        // It knows of the phone: the note that it is its would come after,
        // with the end the claim had (task 468).
        case .taken, .extended, .kept: forgetGrant(of: phone.key, to: caller, process: process)
        case .held, .queued: break
        }
        let answer = await takeAnswer("device_take", outcome, device: phone.key, caller: caller, desk: desk)
        let hints = await takeHints(
            outcome, phone: phone, listing: listing, caller: caller, process: process, desk: desk)
        return Self.marked(
            HelperRouteResponse(type: answer.type, payload: answer.payload.merging(hints) { said, _ in said }),
            saved: stored)
    }

    /// `devices` are let go of, or their queues left, one after another; the
    /// answer is then `devices`, each with what a call for it alone answers.
    func dropDevice(
        _ device: String?, _ devices: [String]? = nil, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard let devices else { return try await dropDevice(device, context: context) }
        let desk = try requireDeviceLeaseDesk()
        // Every name is known before anything is let go of.
        var keys: [String] = []
        for name in devices {
            guard let key = try await leaseKey(named: name, at: desk) else {
                throw DeviceLeaseRefusal.noSuchDevices([name])
            }
            if !keys.contains(key) { keys.append(key) }
        }
        var answers: [JSONValue] = []
        var stored = true
        for key in keys {
            var said = try await dropDevice(key, context: context).payload
            if said.removeValue(forKey: "saved") != nil { stored = false }
            said["device"] = .string(key)
            answers.append(.object(said))
        }
        return Self.marked(
            HelperRouteResponse(type: "device_drop", payload: ["devices": .array(answers)]), saved: stored)
    }

    private func dropDevice(_ device: String?, context: RequestContext) async throws -> HelperRouteResponse {
        let (holder, process) = try await callerHolderAndProcess(context)
        let desk = try requireDeviceLeaseDesk()
        guard let device else {
            let (choice, stored) = try await saved { try await desk.dropOnly(by: holder, process: process) }
            switch choice {
            case let .success(dropped):
                return Self.marked(Self.dropAnswer("device_drop", dropped: dropped), saved: stored)
            case let .failure(.whichDevice(candidates)):
                throw DeviceLeaseRefusal.whichLease(candidates)
            }
        }
        guard let key = try await leaseKey(named: device, at: desk) else {
            throw DeviceLeaseRefusal.noSuchDevice
        }
        let among = await desk.snapshot().queues[key]?
            .first { ours($0.holder, process: $0.process, holder, process: process) }?.among ?? []
        let (outcome, stored) = try await saved {
            try await desk.dropOrUnqueue(device: key, by: holder, process: process)
        }
        guard case let .dropped(dropped) = outcome else {
            // A place in the queue, not a lease: the phone is still whoever's
            // it was, and the agent waits for it no more.
            var payload: [String: JSONValue] = ["result": .string("unqueued"), "device": .string(key)]
            let left = await desk.snapshot().queues
            let still = left.keys.sorted().filter { other in
                left[other, default: []].contains {
                    among.contains(other) && ours($0.holder, process: $0.process, holder, process: process)
                }
            }
            if !still.isEmpty { payload["still_waiting_for"] = .array(still.map(JSONValue.string)) }
            return Self.marked(HelperRouteResponse(type: "device_drop", payload: payload), saved: stored)
        }
        if dropped == nil,
           let other = await desk.snapshot().leases.first(where: { $0.device == key }),
           !ours(other.holder, process: other.process, holder, process: process) {
            // Someone else's: the lease stands, and the agent is told whose it
            // is rather than told it dropped something it never held.
            let namer = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
            return Self.marked(HelperRouteResponse(type: "device_drop", payload: [
                "result": .string("held"),
                "device": .string(key),
                "holder": Self.wire(namer.holding(other)),
                "until": .string(Self.leaseMoment(other.until)),
                "until_local": .string(Self.leaseClock(other.until)),
            ]), saved: stored)
        }
        return Self.marked(Self.dropAnswer("device_drop", dropped: dropped), saved: stored)
    }

    func describeDevices(context: RequestContext) async throws -> HelperRouteResponse {
        let (holder, process) = try await callerHolderAndProcess(context)
        let desk = try requireDeviceLeaseDesk()
        let phones = try await leasablePhones()
        let (leases, queues, handovers, platforms) = await desk.snapshot()
        let namer = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
        let held = Dictionary(leases.map { ($0.device, $0) }, uniquingKeysWith: { first, _ in first })
        // A leased phone the helper no longer sees is still on the list: the
        // lease stands, and an agent looking for whose it is must find it.
        let seen = Set(phones.map(\.key))
        let unseen = leases.filter { !seen.contains($0.device) }.map {
            LeasablePhone(key: $0.device, platform: $0.platform, names: [$0.device], title: nil, connected: false)
        }
        // So is one that only sessions waiting for it still name.
        let titles = deviceLeaseState.titles
        let known = seen.union(unseen.map(\.key))
        let waitedFor = queues.keys.filter { !known.contains($0) }.compactMap { device in
            platforms[device].map { platform in
                LeasablePhone(
                    key: device, platform: platform, names: [device], title: titles[device], connected: false,
                    simulator: platform == .ios && deviceLeaseState.isVirtual(device))
            }
        }
        let devices = (phones + unseen + waitedFor).sorted { $0.key < $1.key }.map { phone -> JSONValue in
            var entry: [String: JSONValue] = [
                "device": .string(phone.key),
                "platform": .string(phone.platform.rawValue),
                "connected": .bool(phone.connected),
            ]
            if let title = phone.title { entry["title"] = .string(title) }
            if phone.simulator { entry["kind"] = .string("simulator") }
            if let lease = held[phone.key] {
                entry["lease"] = .object([
                    "holder": Self.wire(namer.holding(lease)),
                    "until": .string(Self.leaseMoment(lease.until)),
                    "until_local": .string(Self.leaseClock(lease.until)),
                    "apps": .array(lease.apps.map(JSONValue.string)),
                    "yours": .bool(ours(lease.holder, process: lease.process, holder, process: process)),
                ].merging(Self.handoverField(handovers[phone.key])) { $1 })
            }
            let queue = queues[phone.key] ?? []
            if held[phone.key] == nil, !phone.connected, !queue.isEmpty { entry["state"] = .string("out_of_reach") }
            entry["waiting"] = .array(queue.map { Self.waiterEntry($0, namer: namer) })
            if let index = queue.firstIndex(where: { ours($0.holder, process: $0.process, holder, process: process) }) {
                entry["place"] = .number(Double(index + 1))
            }
            return .object(entry)
        }
        return HelperRouteResponse(type: "devices", payload: ["devices": .array(devices)])
    }

    /// The owner's press: the phone is his for the panel's term. A phone a
    /// session holds is answered `held`, not taken from it: freeing it is the
    /// other press, and the owner makes it knowing whose lease it ends.
    func setDeviceLease(_ device: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        let (phone, _) = try await phone(named: device, at: desk, for: .owner)
        try refuseGoingDown(phone.key)
        let (outcome, stored) = try await saved {
            try await desk.take(phone, by: .owner, for: tuned.seconds(.leaseTerm), apps: nil, queue: false)
        }
        let answer = await takeAnswer("device_lease_set", outcome, device: phone.key, caller: .owner, desk: desk)
        return Self.marked(answer, saved: stored)
    }

    /// The owner's other press: the phone is free, whoever held it. A name
    /// the helper cannot place is taken as the key itself, so a lease on a
    /// phone that has since left every list can still be ended.
    func dropDeviceLease(_ device: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        let key = try await leaseKey(named: device, at: desk) ?? device
        try refuseGoingDown(key)
        let (dropped, stored) = try await saved { try await desk.drop(device: key, by: nil) }
        return Self.marked(Self.dropAnswer("device_lease_dropped", dropped: dropped), saved: stored)
    }

    /// «Забрать»: the phone is the owner's now for the panel's term, whoever
    /// held it and whoever waits. A session that held it is told on its next
    /// tool call that its commands to the phone will be refused, and the
    /// answer carries those words as `notice` for the panel to type into the
    /// session as the owner's prompt, and whose box they are in
    /// ([noticeHolder]) for the panel to take them out of first
    /// (`take_lease_notice`).
    func seizeDeviceLease(_ device: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        let (phone, _) = try await phone(named: device, at: desk, for: .owner)
        try refuseGoingDown(phone.key)
        let before = await desk.snapshot().leases.first { $0.device == phone.key }
        let (lease, stored) = try await saved { try await desk.seize(device: phone.key, platform: phone.platform) }
        var notice: [String: JSONValue] = [:]
        if let before, case .session = before.holder {
            let words = Self.seizeNotice(lease, in: resolvedLanguage())
            forgetGrant(of: phone.key, to: before.holder, process: before.process)
            Self.tell(before.holder, words, in: leaseNoticeBox, process: before.process)
            notice = Self.noticeHolder(before.holder, process: before.process)
                .merging(["notice": .string(words)]) { $1 }
        }
        let answer = Self.marked(await takeAnswer(
            "device_lease_seized", .taken(lease), device: phone.key, caller: .owner, desk: desk), saved: stored)
        guard !notice.isEmpty else { return answer }
        return HelperRouteResponse(type: answer.type, payload: answer.payload.merging(notice) { $1 })
    }

    /// Turns off a simulator or an emulator (task 606). It is the owner's at
    /// once, so that the queue does not get a device going down, and the
    /// session that held it is told in the words of `notice`, as from
    /// «Забрать». The answer does not wait for the device: how it goes is in
    /// the snapshot (`deviceShutdowns`), and the owner's lease ends with it
    /// either way.
    func shutDownDevice(
        _ device: String, lease shown: Date?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        guard let target = await virtualDevice(device, at: desk) else { throw DeviceLeaseRefusal.noSuchDevice }
        let platform: DevicePlatform = if case .simulator = target { .ios } else { .android }
        let (seized, stored) = try await saved {
            try await desk.seize(device: device, platform: platform, asTakenAt: shown)
        }
        guard let (lease, before) = seized else { throw DeviceLeaseRefusal.leaseChanged }
        var payload: [String: JSONValue] = ["device": .string(device)]
        deviceShutdowns.begin(device)
        if let before, case .session = before.holder {
            let words = AgentNotices.shutDown(
                device: device, at: Self.leaseClock(lease.takenAt), in: resolvedLanguage())
            forgetGrant(of: device, to: before.holder, process: before.process)
            Self.tell(before.holder, words, in: leaseNoticeBox, process: before.process)
            deviceShutdowns.notices[device] = words
            payload.merge(Self.noticeHolder(before.holder, process: before.process)) { $1 }
            payload["notice"] = .string(words)
        }
        let shutter = dependencies.deviceShutter
        Task { [weak self] in
            let failure = await Task.detached { () -> (any Error)? in
                do { try shutter.shutDown(target) } catch { return error }
                return nil
            }.value
            await self?.deviceWentDown(device, lease: lease, failure: failure)
        }
        if let current = shared.snapshot() { await publish(current) }
        return Self.marked(HelperRouteResponse(type: "device_shutting_down", payload: payload), saved: stored)
    }

    /// While a device goes down its lease is the owner's, and no other press
    /// moves it: let go of, it would go to the next session in the line, and
    /// off under it (task 606).
    private func refuseGoingDown(_ device: String) throws {
        if deviceShutdowns.isGoing(device) { throw DeviceLeaseRefusal.shuttingDown }
    }

    private func deviceWentDown(_ device: String, lease: DeviceLease, failure: (any Error)?) async {
        deviceShutdowns.end(device, failed: failure != nil)
        if let failure { logFailure(component: "device_lease", operation: "shut_down", error: failure) }
        do {
            try await deviceLeaseDesk?.endOwners(device: device, takenAt: lease.takenAt)
        } catch {
            logFailure(component: "device_lease", operation: "save", error: error)
        }
        if let current = shared.snapshot() { await publish(current) }
    }

    /// The simulator or the emulator running under the name its lease goes
    /// by, found among the processes: one adb does not see is turned off too.
    private func virtualDevice(_ device: String, at desk: DeviceLeaseDesk) async -> DeviceShutTarget? {
        let found = await Task.detached {
            [provider = processProvider, lines = dependencies.commandLines] () -> (simulator: Bool, [ProcessIdentity]) in
            var simulator = false
            var emulators: [ProcessIdentity] = []
            for process in (try? provider.snapshot()) ?? [] {
                if process.basename == VirtualDevices.simulatorRoot {
                    let line = lines.commandLine(of: process.identity)
                    simulator = simulator || VirtualDevices.simulatorID(in: line) == device
                } else if process.basename.hasPrefix(VirtualDevices.emulatorPrefix),
                          VirtualDevices.avd(in: lines.commandLine(of: process.identity)) == device {
                    emulators.append(process.identity)
                }
            }
            return (simulator, emulators)
        }.value
        if found.simulator { return .simulator(udid: device) }
        guard !found.1.isEmpty else { return nil }
        let names = (try? await phone(named: device, at: desk, for: .owner))?.0.names ?? []
        return .emulator(ports: names.compactMap(EmulatorConsole.port).sorted(), processes: found.1)
    }

    /// The window types into a session's console a note about a phone that
    /// the helper left in its box (tasks 45 and 48 of the tracker): the same
    /// note comes out of the box, so that it does not come twice, and its
    /// words are the answer's `notice` for the window to type. No `notice`
    /// when no such note is in the box: the session's own call took it, and
    /// it knows, or the lease has moved on since and the note with it.
    ///
    /// With `back` the console did not take the words after all: the note
    /// goes back into the box, once, when it is still one of the notes the
    /// helper would leave the session about the phone ([leaseNotices]). Other
    /// words are not the helper's to post.
    ///
    /// The window names the holder its answer named; since then `/clear`
    /// may have renamed the holder of the phone, and its notes with it: the
    /// id its process goes by now (`DeviceLeaseDesk.current`).
    ///
    /// [named] of [process], the process the answer named the note for: a
    /// note for another process under the same id stays, and one that goes
    /// back goes back for that process (task 179). A window before it names
    /// none, and the lease's process stands for it.
    func takeLeaseNotice(
        _ device: String, of named: LeaseHolder, process given: ProcessIdentity? = nil, back: String?,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        let (key, holder, process) = try await noticeAddressee(device, of: named, process: given, at: desk)
        var payload: [String: JSONValue] = ["device": .string(key)]
        guard case let .session(vendor, sessionID) = holder, let box = leaseNoticeBox else {
            return HelperRouteResponse(type: "lease_notice", payload: payload)
        }
        let notices = await leaseNotices(about: key, for: holder, process: process, at: desk)
        let registry = sessionRegistry
        let running = { registry.running($0) }
        if let back {
            if notices.contains(back) {
                _ = box.withdraw(back, vendor: vendor, sessionID: sessionID, process: process, running: running)
                _ = try? box.post(back, vendor: vendor, sessionID: sessionID, process: process)
            }
        } else if let notice = notices.first(where: {
            box.withdraw($0, vendor: vendor, sessionID: sessionID, process: process, running: running)
        }) {
            payload["notice"] = .string(notice)
        }
        return HelperRouteResponse(type: "lease_notice", payload: payload)
    }

    /// The phone, the holder and the process a request of the window about a
    /// note means, by the names it was told: the holder under the id it goes
    /// by now (`DeviceLeaseDesk.current`).
    private func noticeAddressee(
        _ device: String, of named: LeaseHolder, process given: ProcessIdentity?, at desk: DeviceLeaseDesk
    ) async throws -> (key: String, holder: LeaseHolder, process: ProcessIdentity?) {
        let key = try await leaseKey(named: device, at: desk) ?? device
        let standing = await desk.snapshot().leases.first { $0.device == key }?.process
        // The window names a row's process by its start to the millisecond:
        // the session's own (task 179).
        let process = given.map { Self.rowProcess($0, among: sessionRegistry.sessions()) } ?? standing
        return (key, await desk.current(named, process: process), process)
    }

    /// The window borrows the note that the phone `device` is the session's,
    /// to type it into its console (task 468): `notice`, with the `id` the
    /// window names it by when it says what became of it, and the `text`. It
    /// is lent as the tracker's notes are (`trackerNotesTake`): an answer lost
    /// on its way loses no words.
    ///
    /// `lent` instead while the note is lent already and nobody said what
    /// became of it: the window asks again later. Neither when there is no
    /// note: the session's own call took it, or the phone is its claim no
    /// more.
    ///
    /// With [again] the session was unloaded since it had the note and may
    /// have dropped the turn it began on it: a note gone is written anew,
    /// unless the owner has asked for the phone (task 480).
    func grantNoticeTake(
        _ device: String, of named: LeaseHolder, process given: ProcessIdentity? = nil, again: Bool = false,
        context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        let (key, holder, process) = try await noticeAddressee(device, of: named, process: given, at: desk)
        var payload: [String: JSONValue] = ["device": .string(key)]
        let (leases, _, handovers, _) = await desk.snapshot()
        let lease = leases.first { $0.device == key }
        let registry = sessionRegistry
        let theirs = lease?.process.flatMap { held in
            process.map { held != $0 && registry.running(held) }
        } ?? false
        if case let .session(vendor, sessionID) = holder, let box = grantNoticeBox,
           let lease, lease.claim, Self.same(lease.holder, holder), !theirs {
            let picks = { AgentNotices.isGrant($0, of: key) }
            func lend() -> (id: String, text: String)? {
                box.lendNewest(
                    vendor: vendor, sessionID: sessionID, process: process,
                    at: Self.nanoseconds(dependencies.clock()), by: trackerState.lender,
                    running: { registry.running($0) }, where: picks)
            }
            var note = lend()
            if note == nil {
                if box.isLent(
                    vendor: vendor, sessionID: sessionID, process: process, running: { registry.running($0) },
                    where: picks) {
                    payload["lent"] = .bool(true)
                } else if again, handovers[key] == nil {
                    Self.tell(
                        holder,
                        Self.grantNotice(
                            lease, ofSeveral: await desk.isOfSeveral(lease), in: resolvedLanguage()),
                        in: box,
                        process: process ?? lease.process)
                    note = lend()
                }
            }
            if let note { payload["notice"] = .object(["id": .string(note.id), "text": .string(note.text)]) }
        }
        return HelperRouteResponse(type: "grant_notice_take", payload: payload)
    }

    /// The window typed the note [id] it borrowed: it goes for good.
    func grantNoticeDone(_ id: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        grantNoticeBox?.finish([id])
        return HelperRouteResponse(type: "grant_notice_done", payload: [:])
    }

    /// The window could not type the note [id] it borrowed: it waits in the
    /// box again as it was.
    func grantNoticeReturn(_ id: String, context: RequestContext) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        grantNoticeBox?.giveBack([id])
        return HelperRouteResponse(type: "grant_notice_return", payload: [:])
    }

    /// Once a cycle: the notes of a grant lent past `trackerNoteLoan`, or by
    /// a helper before this one, go back into the box. The window that
    /// borrowed them quit, or its word was lost.
    func giveBackLentGrants() {
        let now = Self.nanoseconds(dependencies.clock())
        let lender = trackerState.lender
        let loan = UInt64(Self.trackerNoteLoan * 1_000_000_000)
        grantNoticeBox?.giveBackLent { $0.lender != lender || now > $0.lentAt && now - $0.lentAt > loan }
    }

    /// The note that the phone `key` is [holder]'s goes unread, lent or not:
    /// the session took the phone and knows, or was just told of the owner's
    /// wish, which the note would speak against.
    private func forgetGrant(of key: String, to holder: LeaseHolder, process: ProcessIdentity?) {
        guard case let .session(vendor, sessionID) = holder else { return }
        let registry = sessionRegistry
        grantNoticeBox?.forget(
            vendor: vendor, sessionID: sessionID, process: process, running: { registry.running($0) }
        ) { AgentNotices.isGrant($0, of: key) }
    }

    /// The notes about the phone `key` the helper leaves `holder` for the
    /// panel to type, as the leases stand now: it is asked to give the phone
    /// up ([handoverNotice]), or the owner took it ([seizeNotice]: the
    /// owner's lease now, taken when the note says). That the phone is its
    /// claim is a note of its own (`grantNoticeTake`).
    ///
    /// A lease of another process than [process] under the same id is not
    /// [holder]'s (task 179).
    func leaseNotices(
        about key: String, for holder: LeaseHolder, process: ProcessIdentity? = nil, at desk: DeviceLeaseDesk
    ) async -> [String] {
        let (leases, _, handovers, _) = await desk.snapshot()
        // The owner's lease ends with the device, and the note outlives it.
        var notices = deviceShutdowns.notices[key].map { [$0] } ?? []
        guard let lease = leases.first(where: { $0.device == key }) else { return notices }
        let language = resolvedLanguage()
        let registry = sessionRegistry
        let theirs = lease.process.flatMap { held in
            process.map { held != $0 && registry.running(held) }
        } ?? false
        if Self.same(lease.holder, holder), !theirs {
            if let handover = handovers[key] { notices.append(Self.handoverNotice(lease, handover, in: language)) }
        }
        if case .owner = lease.holder { notices.append(Self.seizeNotice(lease, in: language)) }
        return notices
    }

    /// «Забрать после» and «Отпустить»: the session holding the phone is
    /// given `DeviceLeaseBook.handoverGrace` to finish and told so, after
    /// which the phone goes to the owner or to the next in line. A holder
    /// that is gone, or the owner, gives it up at once. The words it is told
    /// come back as `notice`, as from «Забрать».
    func handOverDeviceLease(
        _ device: String, to target: HandoverTarget, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let desk = try requireDeviceLeaseDesk()
        let key = try await leaseKey(named: device, at: desk) ?? device
        try refuseGoingDown(key)
        let (outcome, stored) = try await saved { try await desk.handOver(device: key, to: target) }
        let type = "device_lease_handover"
        let answer: HelperRouteResponse
        switch outcome {
        case let .handingOver(lease, handover):
            let notice = Self.handoverNotice(lease, handover, in: resolvedLanguage())
            forgetGrant(of: lease.device, to: lease.holder, process: lease.process)
            Self.tell(lease.holder, notice, in: leaseNoticeBox, process: lease.process)
            var payload: [String: JSONValue] = [
                "result": .string("handing_over"),
                "device": .string(lease.device),
                "until": .string(Self.leaseMoment(lease.until)),
                "until_local": .string(Self.leaseClock(lease.until)),
            ]
            if case .session = lease.holder {
                payload["notice"] = .string(notice)
                payload.merge(Self.noticeHolder(lease.holder, process: lease.process)) { $1 }
            }
            payload.merge(Self.handoverField(handover)) { $1 }
            answer = HelperRouteResponse(type: type, payload: payload)
        case let .seized(lease):
            answer = await takeAnswer(type, .taken(lease), device: lease.device, caller: .owner, desk: desk)
        case let .dropped(lease):
            answer = Self.dropAnswer(type, dropped: lease)
        case .free:
            answer = Self.dropAnswer(type, dropped: nil)
        }
        return Self.marked(answer, saved: stored)
    }

    /// The guard's question, ported from the `verdict` and `package_blocker`
    /// of the device-lease skill's hook, with the reasons in English and the
    /// advice in the words of the tools Saqlume gives.
    ///
    /// Never in this actor (see `handle(_:context:)`): it reads the desk, the
    /// sessions the last cycle saw and the phones last listed, each under a
    /// lock or an actor of its own, and lists nothing itself. The bridge waits
    /// a second in all; a cycle holds this actor up to three, and adb asked
    /// afresh can take longer than both. A phone the last take, describe or
    /// cycle listed is found by any of its names; one never listed is matched
    /// by the name as written, the spelling a lease on it would be kept under.
    ///
    /// The guard demands only a lease take_device could give. With monitoring
    /// off none can be taken, so every command goes. A name no phone listed
    /// goes by and no lease is kept under (a stopped simulator, a name
    /// take_device would answer `no_such_device` to) is no phone the lease
    /// guards: any
    /// command on it goes, but an install or uninstall, which may be a held
    /// phone in another spelling, is checked against every lease someone else
    /// holds. A command naming no phone goes to a connected phone its tool
    /// reaches (`reaches(_:_:)`): adb's an Android one, flutter's any. From a
    /// session that holds none, it goes while the helper lists no such phone:
    /// a phone only remembered, or known only from a lease, cannot receive
    /// it. With one connected it needs the lease. A session's own lease
    /// covers it while none of those phones is someone else's and one is the
    /// session's; among free phones alone it needs the lease of one, as it
    /// would without a lease. The bridge's placeholder is denied as before,
    /// except an install or uninstall no other lease stands in the way of:
    /// the agent can name the phone plainly.
    ///
    /// A Claude Code session the last cycle saw run no `saqlume-mcp` has no
    /// take_device to call, so it is demanded no lease: only a phone someone
    /// else holds is closed to it, and its denials send it to the owner. A
    /// command naming no phone is judged on the one its tool reaches; with
    /// several and one held, it is asked to name the phone.
    ///
    /// A command that goes leaves its installs and uninstalls onto a phone the
    /// caller holds no lease on in the journal (`DeviceLeaseJournal`), handed
    /// over without waiting. Only on a phone the guard knows: by a name it
    /// resolves, or, for a command naming none, the one phone connected that
    /// its tool reaches.
    nonisolated func checkDeviceCommand(_ check: DeviceCommandCheck) async throws -> HelperRouteResponse {
        let allow = HelperRouteResponse(type: "device_command_verdict", payload: ["verdict": .string("allow")])
        let settings = shared.settings()
        guard settings.monitoringEnabled else { return allow }
        // Said in the window's language, as the notices to sessions are.
        let language = settings.language.resolved(preferring: dependencies.preferredLanguages.preferredLanguages)
        func refuse(_ refusal: AgentNotices.Refusal, _ touch: DeviceCommandTouch) -> HelperRouteResponse {
            Self.deny(AgentNotices.refusal(refusal, of: touch.what, in: language))
        }
        let desk = try requireDeviceLeaseDesk()
        let leases = await desk.snapshot().leases
        let held = Dictionary(leases.map { ($0.device, $0) }, uniquingKeysWith: { first, _ in first })
        let caller = LeaseHolder.session(vendor: check.vendor, sessionID: check.sessionID)
        // A lease of another id of the caller's session is its own: a Codex
        // window on two threads after `/new` (`oneCaller(_:_:in:)`). One of
        // another running process under the caller's id is not (`heldBy`,
        // task 179).
        let registry = sessionRegistry
        func ours(_ lease: DeviceLease) -> Bool {
            Self.ours(lease.holder, process: lease.process, caller, process: check.process, in: registry)
        }
        let mine = Set(leases.filter(ours).map(\.device))
        let others = leases.filter { !ours($0) }
        let listed = deviceLeaseState.phones
        let phones = Self.guardPhones(
            listed: listed, leases: leases,
            identifiers: deviceLeaseState.coreDeviceIdentifiers,
            spellings: deviceLeaseState.coreDeviceSpellings
        )
        let namer = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
        let connected = phones.filter(\.connected)
        let now = dependencies.clock()
        var journal: [DeviceLeaseJournalRecord] = []
        // A session with no take_device to call: a free phone is its to use,
        // and no denial asks it for a tool it does not have.
        let tools = !Self.hasNoLeaseTools(check, registry: sessionRegistry, state: deviceLeaseState)

        let booted = phones.filter { $0.simulator && $0.connected }
        for original in check.touches {
            let touch = Self.readingBooted(original, booted: booted)
            // The connected phones a command naming none may go to: those its
            // tool reaches (`reaches(_:_:)`).
            let reach = touch.device == nil ? connected.filter { Self.reaches(touch.what, $0) } : []
            var key: String?
            var unknown = false
            // The phone a journal record would be written on: one the guard
            // knows by this name, or the one connected phone a command naming
            // none can go to. Never a name the helper does not know, nor the
            // bridge's placeholder.
            var known: LeasablePhone?
            if let name = touch.device {
                var found = await Self.key(of: name, among: phones, desk: desk)
                // A name no phone goes by exactly may be one in the spelling
                // the tool takes: flutter's case-blind prefix, adb's address
                // without its port, a devicectl ECID. One phone it fits is
                // that phone; several are denied while someone else holds
                // one of them, the tool's choice among them being unknown.
                if found == nil, held[name] == nil {
                    let fits = PhoneSpelling.phones(
                        named: name, by: PhoneSpelling.reader(of: touch.what), among: phones
                    )
                    if fits.count == 1 {
                        found = fits[0].key
                    } else if let busy = others.first(where: { lease in fits.contains { $0.key == lease.device } }) {
                        return refuse(Self.severalPhonesReason(
                            name: name, fits: fits.map(\.key), lease: busy, namer: namer
                        ), touch)
                    }
                }
                key = found ?? name
                unknown = found == nil && held[name] == nil
                if let found, found != DeviceCommandParser.unreadablePhone {
                    known = phones.first { $0.key == found }
                }
            } else if reach.count == 1 {
                known = reach[0]
            }
            // Written down only if the whole command goes: a denial returns
            // below, and these are dropped with it.
            if touch.packageOnly, let known, !mine.contains(known.key) {
                journal.append(DeviceLeaseJournalRecord(
                    device: known.key, platform: known.platform, at: now, what: touch.what,
                    app: touch.app, vendor: check.vendor, sessionID: check.sessionID
                ))
            }
            // The bridge's placeholder is some phone the bridge could not
            // name, whatever a phone or a lease happens to be called: no
            // lease of the caller's covers it. An install or uninstall is
            // checked against every lease someone else holds, as one that
            // names no phone is; anything else needs a phone named.
            if key == DeviceCommandParser.unreadablePhone {
                if touch.packageOnly {
                    if Self.packageBlocker(
                        touch, key: nil, held: [:], leases: others, namer: namer, tools: tools
                    ) == nil {
                        continue
                    }
                }
                return refuse(.unreadablePhone(tools: tools), touch)
            }
            // A name no phone goes by in any spelling its tool takes, and no
            // lease is kept under, may still be a held phone the helper has
            // not listed: one listed by no one yet right after the helper
            // started, or an iPhone by an ECID Xcode has not been asked for.
            // Before the first listing, while someone else holds a lease,
            // the command waits for it. An install or uninstall is checked as
            // one on the placeholder is. Anything else goes: take_device
            // could not lease a phone by that name, so none is demanded.
            if unknown, let name = touch.device {
                if listed == nil, !touch.packageOnly, !others.isEmpty {
                    return refuse(.unlistedPhones(name: name), touch)
                }
                guard touch.packageOnly else { continue }
                if Self.packageBlocker(
                    touch, key: nil, held: [:], leases: others, namer: namer, tools: tools
                ) == nil {
                    continue
                }
                return refuse(.unknownPhone(name: name, tools: tools), touch)
            }
            if let key, mine.contains(key) { continue }
            // Nor can a command naming no phone be placed before the first
            // listing: the helper knows no phone its tool reaches, and while
            // someone else holds a lease the one it goes to may be theirs.
            // It waits for the listing, as an unknown name does. An install
            // or uninstall is checked against every lease below.
            if key == nil, listed == nil, !touch.packageOnly, !others.isEmpty {
                return refuse(.unlistedPhones(name: nil), touch)
            }
            // A command naming no phone, from a session that holds one, goes
            // to a phone its tool reaches: one of the session's own is
            // covered, one someone else holds stays closed, as an install
            // that would disturb its holder does. Among phones nobody holds
            // it is judged as for a session holding none.
            if key == nil, !mine.isEmpty {
                let theirs = reach.compactMap { held[$0.key] }.filter { !mine.contains($0.device) }
                if touch.packageOnly {
                    if let reason = Self.packageBlocker(
                        touch, key: nil, held: [:], leases: theirs, namer: namer, tools: tools
                    ) {
                        return refuse(reason, touch)
                    }
                    continue
                }
                if let lease = theirs.first {
                    if reach.count == 1 {
                        return refuse(
                            Self.heldReason(key: lease.device, lease: lease, namer: namer, tools: tools), touch)
                    }
                    return refuse(Self.severalConnectedReason(lease: lease, namer: namer), touch)
                }
                if reach.isEmpty || reach.contains(where: { mine.contains($0.key) }) { continue }
            }
            // No phone named and none connected that its tool reaches: a
            // remembered phone cannot take the command, and take_device would
            // only ask which, with nothing to pick.
            if key == nil, !touch.packageOnly, reach.isEmpty { continue }
            if touch.packageOnly {
                if let reason = Self.packageBlocker(
                    touch, key: key, held: held, leases: leases, namer: namer, tools: tools
                ) {
                    return refuse(reason, touch)
                }
                continue
            }
            if let key, let lease = held[key] {
                return refuse(Self.heldReason(key: key, lease: lease, namer: namer, tools: tools), touch)
            }
            // No lease to take: a phone nobody holds goes. A command naming
            // none goes to the one its tool reaches, or asks to be named when
            // one of several is someone else's.
            if !tools {
                guard key == nil,
                      let busy = reach.first(where: { held[$0.key] != nil && !mine.contains($0.key) }),
                      let lease = held[busy.key] else { continue }
                if reach.count == 1 {
                    return refuse(
                        Self.heldReason(key: busy.key, lease: lease, namer: namer, tools: false), touch)
                }
                return refuse(Self.severalConnectedReason(lease: lease, namer: namer), touch)
            }
            // A command naming none, with one phone its tool reaches, goes
            // to that one: the take names it.
            return refuse(.noLease(target: key ?? (reach.count == 1 ? reach[0].key : nil)), touch)
        }
        record(journal)
        return allow
    }

    /// Hands what the guard let through to the journal without waiting for
    /// it: the bridge waits a second for the verdict, and the journal's write
    /// is no part of it. Behind a slow store these records reach the snapshot
    /// late (`DeviceLeaseState.chainRecording(_:)`); the verdict never waits.
    private nonisolated func record(_ records: [DeviceLeaseJournalRecord]) {
        guard !records.isEmpty, let journal = deviceLeaseJournal else { return }
        deviceLeaseState.chainRecording { [weak self] in
            do {
                try await journal.record(records)
            } catch {
                await self?.logFailure(component: "device_lease_journal", operation: "record", error: error)
            }
        }
    }

    /// Waits until every record the guard has handed over so far is in the
    /// journal and written to its store. Nothing in the helper waits on this;
    /// a test does, to say what the journal holds after a check.
    nonisolated func settleDeviceLeaseJournal() async {
        await deviceLeaseState.lastRecording?.value
        await deviceLeaseJournal?.drained()
    }

    // MARK: - The caller

    /// Hands what a Claude Code session held and waited for to the session its
    /// process went on as. `/clear` and `/resume` give the process another id
    /// in place; the lease stayed under the old one, and the guard refused the
    /// holder its own phone while the panel called the session ended. A cycle
    /// late at most: the guard reads the book, not the tracker. See
    /// `ClaudeRowConversations`.
    ///
    /// [moves] are `claudeConversationMoves(of:now:)` of the same cycle, told
    /// to the registry with its sessions: the old ids stay live there until
    /// the cycle has renamed what they held, and then no longer.
    ///
    /// Each move renames what its process holds (`heldBy`): an id one
    /// process leaves and another takes up in the same cycle — `/clear`
    /// there, `/resume` of that conversation here — keeps what the second
    /// holds, in whatever order the moves come (task 179).
    ///
    /// A Codex window's `/new` and `/resume` go the same way, by the thread
    /// the window showed (`threadMoves`, `CodexWindowThreads`), told to the
    /// registry with the moves of Claude Code: no window shows the old
    /// thread by then, yet it stays live until this hands what it held on.
    /// Otherwise its phone would have gone to the queue `goneGrace` later,
    /// away from the window that still works with it, and another session
    /// could take its task in between (tool/tracker_model, rule 4).
    func handTheLeasesToTheirNewSessions(
        _ moves: [ClaudeRowConversations.Move],
        threadMoves: [CodexWindowThreads.Move] = [],
        sessions: [TrackedAgentSession], processes: [ProcessSnapshot], projects: Set<String> = []
    ) async {
        guard !moves.isEmpty || !threadMoves.isEmpty else { return }
        let all = moves.map { (AgentVendor.claude, $0) } + threadMoves.map { (AgentVendor.codex, $0) }
        func bare(_ vendor: AgentVendor, _ move: ClaudeRowConversations.Move) -> Bool {
            !Self.carriedElsewhere(move.from, vendor: vendor, than: move.process, in: sessions)
        }
        // First, before any wait: a note told to the old id meanwhile goes
        // to the new one, whose calls read it.
        for (vendor, move) in all {
            handNotices(vendor: vendor, from: move.from, to: move.to, process: move.process, bare: bare(vendor, move))
            handWakingsOn(vendor: vendor, from: move.from, to: move.to)
        }
        if let desk = deviceLeaseDesk {
            for (vendor, move) in all {
                do {
                    _ = try await desk.rekey(
                        from: .session(vendor: vendor, sessionID: move.from),
                        to: .session(vendor: vendor, sessionID: move.to),
                        process: move.process,
                        bare: bare(vendor, move))
                } catch {
                    logFailure(component: "device_lease", operation: "rekey", error: error)
                }
            }
            // The desk told the old id of a phone granted it until the rekey
            // (`granted`, outside the helper's turn): that note goes too.
            let registry = sessionRegistry
            for (vendor, move) in all {
                for box in [leaseNoticeBox, grantNoticeBox] {
                    box?.handOn(
                        vendor: vendor, from: move.from, to: move.to, process: move.process,
                        running: { registry.running($0) }, bare: bare(vendor, move))
                }
            }
        }
        // One change a tracker for all the cycle's moves: who held its items
        // before is renamed by one mapping, so a ring of moves swaps them
        // (task 179).
        let rekeys = all.map { vendor, move in
            TrackerRekey(
                from: "\(vendor.rawValue) \(move.from)", to: "\(vendor.rawValue) \(move.to)",
                process: move.process, bare: bare(vendor, move))
        }
        let own = Set(all.compactMap { vendor, move in
            trackerProjectOfTheMove(move, vendor: vendor, sessions: sessions, processes: processes)
        }).union(projects)
        await handTheTrackerToTheNewSessions(rekeys, own: own)
    }

    /// Whether a session of another process than [process] carries [id]
    /// now: the conversation one process left, `/resume`d in another. What
    /// stands under [id] with no process is then not the leaving process's
    /// to take along (task 179).
    nonisolated static func carriedElsewhere(
        _ id: String, vendor: AgentVendor, than process: ProcessIdentity?, in sessions: [TrackedAgentSession]
    ) -> Bool {
        guard let process else { return false }
        return sessions.contains {
            $0.vendor == vendor && $0.agentSessionID == id && $0.ownProcess.map { $0 != process } ?? false
        }
    }

    /// Tells the registry who of Saqlume's sleeps this cycle and of whom it
    /// is not known yet, and the lease desk whether the window is there to
    /// wake them (task 480). [jobs] are Claude Code's as its files say,
    /// [asleep] the conversations of the owner's that are unloaded.
    func settleTheSleepers(
        _ delta: SessionDelta, jobs: [ClaudeJob], asleep jobsAsleep: [ClaudeJob],
        threads: [CodexThreadMemory.Unloaded], own: Set<OwnSessionKey>
    ) async {
        let claude = { (jobs: [ClaudeJob]) in
            Set(jobs.filter { own.contains(.job($0.id)) }.compactMap(\.sessionID).map { Self.holderKey(.claude, $0) })
        }
        let codex = { (ids: [String]) in
            Set(ids.filter { own.contains(.thread($0)) }.map { Self.holderKey(.codex, $0) })
        }
        let asleep = claude(jobsAsleep).union(codex(threads.map(\.id)))
        let unsure = leaseSleeperWatch.unsure(
            known: claude(jobs).union(codex(codexThreadMemory.threads.map(\.id))),
            asleep: asleep,
            live: Set(Self.liveHolders(sessions: delta.sessions, shape: delta.treeShape, rows: [])))
        sessionRegistry.settleSleepers(asleep: asleep, unsure: unsure)
        if await routineWindowOpen() { deviceLeaseState.sawWindow(at: dependencies.clock()) } else {
            deviceLeaseState.missedWindow()
        }
    }

    /// The window's word that a session is over for good: it ended one of
    /// its own, and nothing brings it back. Its places in the queues go.
    func leaveDeviceQueues(
        _ holder: LeaseHolder, process: ProcessIdentity?, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw DeviceLeaseRefusal.ownerOnly }
        let process = process.map { Self.rowProcess($0, among: sessionRegistry.sessions()) }
        try await requireDeviceLeaseDesk().leave(holder, process: process)
        return HelperRouteResponse(type: "leave_device_queues", payload: [:])
    }

    /// The desk's turn in the cycle, once the registry knows this cycle's
    /// sessions: a holder the tracker no longer sees is counted gone, and its
    /// phones go to the queue `goneGrace` later; a waiter that died since goes
    /// from the queue, and what failed to be written is written again.
    func settleTheDeviceLeases() async {
        guard let desk = deviceLeaseDesk else { return }
        if await desk.unread {
            // The start could not read the store: read it again. Its failure
            // was logged at the start, so a read that fails again is not.
            do {
                try await loadDeviceLeases(into: desk)
                try? foundation?.logger.log(
                    level: .info,
                    event: "runtime.device_lease.loaded_late",
                    fields: [
                        "component": .string("device_lease"),
                        "operation": .string("load"),
                        "status": .string("loaded"),
                    ]
                )
            } catch {}
        }
        do {
            try await desk.tick()
            deviceLeaseTickFailing = false
        } catch {
            if !deviceLeaseTickFailing {
                logFailure(component: "device_lease", operation: "tick", error: error)
            }
            deviceLeaseTickFailing = true
        }
    }

    /// The Codex windows of this cycle that went on under another thread
    /// since the last, with `codexWindowThreads` brought up to them.
    func codexThreadMoves(
        of sessions: [TrackedAgentSession], shape: ProcessTreeShape
    ) -> [CodexWindowThreads.Move] {
        let windows = sessions.filter { $0.vendor == .codex }
        // What a thread of the shared server holds is held by its id alone
        // (`TrackedAgentSession.ownProcess`), and goes by it.
        let onServer = Set(windows.filter(\.onSharedServer).map(\.rootIdentity))
        return codexWindowThreads.moves(windows: windows.map(\.rootIdentity), shape: shape).map { move in
            guard let window = move.process, onServer.contains(window) else { return move }
            return CodexWindowThreads.Move(from: move.from, to: move.to, process: nil)
        }
    }

    /// The Claude Code rows of this cycle that went on under another id since
    /// the last, with `claudeRowConversations` brought up to them, and to the
    /// [jobs] the rows run (`SessionDelta.jobs`).
    func claudeConversationMoves(
        of sessions: [TrackedAgentSession], jobs: [String: String] = [:], now: Date
    ) -> [ClaudeRowConversations.Move] {
        claudeRowConversations.moves(
            of: sessions.map {
                ClaudeRowConversations.Row(
                    id: $0.id, vendor: $0.vendor, conversation: $0.agentSessionID, process: $0.ownProcess,
                    job: jobs[$0.id])
            },
            now: now)
    }

    /// The tracker's project of [folder], when that project has a `.saqlume`
    /// or a desk: a job's grey row's, whose move has no process to look in.
    func trackerProjectOfTheFolder(_ folder: String) -> String? {
        guard let project = Self.trackerProject(of: folder),
              trackerState.desks[project] != nil || TrackerScan.hasHome(project: project)
        else { return nil }
        return project
    }

    /// The project of the folder the session that moved is in, when that
    /// project has a `.saqlume` or a desk: the moves are handed on there even
    /// when the helper has had no desk for it yet.
    private func trackerProjectOfTheMove(
        _ move: ClaudeRowConversations.Move, vendor: AgentVendor,
        sessions: [TrackedAgentSession], processes: [ProcessSnapshot]
    ) -> String? {
        let (_, shape) = sessionRegistry.sessionsAndShape()
        guard let session = move.process.flatMap({ process in sessions.first { $0.ownProcess == process } })
                ?? Self.tracked(vendor, move.to, sessions: sessions, shape: shape),
              let folder = shape.folder(of: session.rootIdentity, among: processes),
              let project = Self.trackerProject(of: folder),
              trackerState.desks[project] != nil || TrackerScan.hasHome(project: project)
        else { return nil }
        return project
    }

    /// What the old sessions held in the trackers, tasks and epics alike, goes
    /// to the new ones, a cycle's moves at once (`TrackerChange.rekeyHolders`,
    /// task 179): a lead keeps its epic through `/clear`, and a Codex window's
    /// through `/new`; and what it held and let go of, or held when it closed,
    /// live or in the archive, names the new one too (task 182). In the
    /// trackers of the projects the moving sessions' folders are in ([own]),
    /// and in every other one the helper has had a desk for, in this run or one
    /// before (`TrackerState.projects`): a session holds or closes tasks of
    /// another project too, and its Conversation reads all the window's
    /// trackers (the first review of task 182, finding 3). A project a
    /// restarted helper has not opened yet gets its desk here and the old ids
    /// go on in it at once, as in the open ones: a desk that took the hand-over
    /// only when first opened would take it again after the next restart, from
    /// the old conversation `/resume`d since (the second review, finding 2). A
    /// project without a `.saqlume` has nothing to hand over, and none is made
    /// for it; a known one whose `.saqlume` is gone is forgotten, not one with
    /// routines and no tracker (task 616). One whose folder is not there, a
    /// disk away, is not: the moves are owed to it, and written once it is
    /// back, before anything reads or changes its tracker
    /// (`TrackerDesk.owe(handOvers:)`; the third review, finding 2). A known
    /// one with no desk gets one only when its tracker names an old id, read
    /// without a write: a desk's first preparation commits what it finds
    /// uncommitted, and stays in the cycle's rounds (the third review, finding
    /// 3).
    private func handTheTrackerToTheNewSessions(_ moves: [TrackerRekey], own: Set<String>) async {
        guard !moves.isEmpty else { return }
        let projects = Set(trackerState.desks.keys).union(trackerState.projects).union(own)
        for project in projects.sorted() {
            let open = trackerState.desks[project]
            guard TrackerScan.projectIsThere(project) else {
                if let open {
                    await open.owe(handOvers: moves)
                } else {
                    trackerState.owedHandOvers[project, default: []].append(moves)
                }
                continue
            }
            if open == nil, !own.contains(project) {
                guard TrackerScan.hasHome(project: project) else {
                    trackerState.projects.remove(project)
                    trackerState.owedHandOvers.removeValue(forKey: project)
                    continue
                }
                guard trackerState.owedHandOvers[project] != nil
                    || moves.contains(where: { TrackerDesk.names($0, project: project) })
                else { continue }
            }
            do {
                let desk = try sessionTrackerDesk(project: project)
                _ = try await desk.apply(.rekeyHolders(moves))
                await noteTrackerRevision(project: project, revision: await desk.revision)
            } catch {
                logFailure(component: "tracker", operation: "rekey_holder", error: error)
            }
        }
    }

    /// The name of the program that gives a session its lease tools.
    static let leaseToolsProgram = "saqlume-mcp"

    /// The rows of Claude Code sessions with no `saqlume-mcp` among the
    /// children of their root: Claude Code starts every MCP server of a
    /// session as a child of its own, and one without this server — taken
    /// out of its configuration, or run with `--strict-mcp-config` — has no
    /// take_device to call. Codex is not judged by its tree: the servers of
    /// threads on a shared server hang under the server, not under a window.
    /// It is judged by its configuration instead
    /// (`codexHasLeaseTools(_:)`).
    nonisolated static func sessionsWithoutLeaseTools(
        _ sessions: [TrackedAgentSession], processes: [ProcessSnapshot], tree: ProcessTreeBuilder
    ) -> Set<String> {
        let tools = Set(processes.filter { $0.basename == leaseToolsProgram }.map(\.identity))
        return Set(sessions.filter { session in
            session.vendor == .claude
                && !tree.children(of: session.rootIdentity).contains(where: tools.contains)
        }.map(\.id))
    }

    /// Whether Codex's sessions have the lease tools, by what Codex's
    /// configuration says of the server: Codex starts the servers its
    /// `config.toml` lists for every conversation, on the shared server as
    /// in a window of its own, so none without `[mcp_servers.saqlume]` has
    /// take_device to call. A server of that name that is not ours gives
    /// none either. A state nobody can tell — a double that models no
    /// files — leaves Codex judged as having them, as before the rule.
    ///
    /// The configuration now, not the one a session started with: a session
    /// started before the server was installed is taken to have it, and one
    /// given the server on its command line (`-c mcp_servers.saqlume…`)
    /// with none in the file is taken to have none.
    nonisolated static func codexHasLeaseTools(_ state: MCPServerState) -> Bool {
        switch state {
        case .installed, .unsupported: true
        case .missing, .conflict: false
        }
    }

    /// Codex's server state read again only when the hook configurations
    /// moved (`configurationStamp()`): the file is read and parsed at most
    /// once a change, not once a cycle.
    func readCodexLeaseTools() {
        let editor = dependencies.hookEditor
        let stamp = hookStamp
        if codexLeaseToolsReading == stamp { return }
        guard let serverURL = foundation?.hookManager.mcpURL else { return }
        let tools = Self.codexHasLeaseTools(editor.serverState(vendor: .codex, serverURL: serverURL))
        // A folder of settings of its own has a list of its own (task 590).
        var folders: [String: Bool] = [:]
        for folder in agentFolders.present where folder.vendor == .codex {
            folders[folder.path] = !Self.codexHasLeaseTools(
                HookConfigurationEditor(folder: folder.url, of: .codex)
                    .serverState(vendor: .codex, serverURL: serverURL))
        }
        codexLeaseToolsReading = stamp
        deviceLeaseState.set(codexWithoutLeaseTools: !tools, folders: folders)
    }

    /// The holder the caller takes a lease as: the session it runs in, named
    /// the way its agent names it, so that the hook the agent fires later
    /// names the same holder.
    ///
    /// A caller under Codex's shared server with a thread named is that
    /// thread, whether or not a window shows it. Nothing else is a holder: a
    /// program in no session cannot be told apart from the next one.
    ///
    /// With monitoring off the helper sees no sessions to tell apart, as
    /// `standingWithJob` finds for the agent desk, and says so rather than
    /// calling a session's agent nobody.
    ///
    /// A session the helper sees under no id yet is a session all the same:
    /// a helper just restarted knows its id only once the session's hook or
    /// its file names it, and its caller is told to ask again, not that it is
    /// in none (`sessionNotNamed`).
    func callerLeaseHolder(_ context: RequestContext) async throws -> LeaseHolder {
        try await callerHolderAndProcess(context).holder
    }

    /// The caller's session, as `callerLeaseHolder` names it, and the root of
    /// its process: a session's window or Claude Code, nil for a thread on
    /// Codex's shared server. What a holder holds is the caller's by the
    /// process (`heldBy`, task 179): a conversation `/resume`d here while
    /// another process left it with `/clear` calls as itself at once.
    func callerHolderAndProcess(_ context: RequestContext) async throws -> (holder: LeaseHolder, process: ProcessIdentity?) {
        guard shared.settings().monitoringEnabled else { throw DeviceLeaseRefusal.monitoringOff }
        guard sessionRegistry.hasCycled else { throw LiveHelperDaemonError.stageUnavailable }
        guard let (place, _) = try await placeOfCaller(context) else {
            throw DeviceLeaseRefusal.notInASession
        }
        let holder: LeaseHolder
        let process: ProcessIdentity?
        switch place {
        case let .session(found):
            process = found.ownProcess
            // A Codex caller that names its thread is that thread: the hook it
            // fires later names the thread it runs in, while the session's id
            // is what the tracker last read of the process, which a thread
            // switched within the same process leaves behind.
            if found.vendor == .codex, let thread = context.thread {
                holder = .session(vendor: .codex, sessionID: thread)
            } else {
                guard let sessionID = found.agentSessionID else { throw DeviceLeaseRefusal.sessionNotNamed }
                holder = .session(vendor: found.vendor, sessionID: sessionID)
            }
        case .threadServer:
            guard let thread = context.thread else { throw DeviceLeaseRefusal.notInASession }
            return (.session(vendor: .codex, sessionID: thread), nil)
        case .nowhere:
            throw DeviceLeaseRefusal.notInASession
        case .unsettled:
            throw LiveHelperDaemonError.sessionUnsettled
        }
        return (holder, process)
    }

    /// Whether a holder is still somewhere the helper can see it, as of the
    /// last sampling cycle: a session of that vendor under that id, a Codex
    /// thread a window or a row shows, or an id the cycle under way hands on
    /// (`LiveStopSessionRegistry.isGoingOn`). Read without waiting for a cycle.
    /// `rows` are the last snapshot's, for a thread the shape does not place:
    /// one two windows show.
    nonisolated static func isLive(
        _ holder: LeaseHolder, in registry: LiveStopSessionRegistry, rows: [AgentSession] = []
    ) -> Bool {
        let (sessions, shape) = registry.sessionsAndShape()
        return isLive(holder, sessions: sessions, shape: shape, rows: rows, goingOn: registry.isGoingOn)
    }

    /// The one answer to «is this holder still there», for the desk and the
    /// panel alike: what the book keeps a phone or a place for is what the
    /// card calls live (2026-11-28; the card had called a thread with a row
    /// of its own ended while the book kept it).
    nonisolated static func isLive(
        _ holder: LeaseHolder, sessions: [TrackedAgentSession], shape: ProcessTreeShape,
        rows: [AgentSession], goingOn: (String) -> Bool
    ) -> Bool {
        guard case let .session(vendor, sessionID) = holder else { return true }
        if goingOn(sessionID) { return true }
        if tracked(vendor, sessionID, sessions: sessions, shape: shape) != nil { return true }
        guard vendor == .codex else { return false }
        let thread = sessionID.lowercased()
        if (shape.rootByThread[thread] ?? shape.rowByThread[thread]) != nil { return true }
        return rows.contains { $0.vendor == .codex && $0.threadId.map { same($0, sessionID) } == true }
    }

    /// What became of a holder whose process is gone, as of the last cycle
    /// (`LeaseFate`): its conversation goes on in another process, sleeps,
    /// or is no more. Only Saqlume's own sleep: the window brings back no
    /// other.
    nonisolated static func fate(of holder: LeaseHolder, in registry: LiveStopSessionRegistry) -> LeaseFate {
        guard case let .session(vendor, sessionID) = holder else { return .gone }
        let (sessions, shape) = registry.sessionsAndShape()
        if let session = tracked(vendor, sessionID, sessions: sessions, shape: shape) {
            return .live(session.ownProcess)
        }
        if registry.isGoingOn(sessionID) { return .unsure }
        let id = sessionID.lowercased()
        if vendor == .codex, (shape.rootByThread[id] ?? shape.rowByThread[id]) != nil { return .live(nil) }
        return registry.rest(of: holderKey(vendor, id))
    }

    /// A holder as a tracker writes it, in lower case.
    nonisolated static func holderKey(_ vendor: AgentVendor, _ id: String) -> String {
        "\(vendor.rawValue) \(id.lowercased())"
    }

    /// Every holder `isLive` calls live but for an id a cycle under way hands
    /// on, written as a tracker writes its holder and in lower case, sorted:
    /// a session by the id its agent gave it, and for Codex a thread a window
    /// or a row of its own shows, or a row of `rows` names. The snapshot
    /// names them (`Snapshot.liveSessions`) for the window to judge a holder
    /// by.
    nonisolated static func liveHolders(
        sessions: [TrackedAgentSession], shape: ProcessTreeShape, rows: [AgentSession]
    ) -> [String] {
        let holder = holderKey
        var live = Set<String>()
        for session in sessions {
            if let id = session.agentSessionID { live.insert(holder(session.vendor, id)) }
        }
        for thread in Array(shape.rootByThread.keys) + Array(shape.rowByThread.keys) {
            live.insert(holder(.codex, thread))
        }
        for row in rows where row.vendor == .codex {
            if let thread = row.threadId { live.insert(holder(.codex, thread)) }
        }
        return live.sorted()
    }

    /// The tracked session a holder names: by the id its agent gave it, or for
    /// Codex by the thread a window or a row shows.
    nonisolated static func tracked(
        _ vendor: AgentVendor, _ sessionID: String,
        sessions: [TrackedAgentSession], shape: ProcessTreeShape
    ) -> TrackedAgentSession? {
        let named = sessions
            .filter { $0.vendor == vendor && $0.agentSessionID.map { same($0, sessionID) } == true }
            .min { $0.id < $1.id }
        if let named { return named }
        guard vendor == .codex else { return nil }
        let thread = sessionID.lowercased()
        guard let root = shape.rootByThread[thread] ?? shape.rowByThread[thread] else { return nil }
        return sessions.filter { $0.rootIdentity == root }.min { $0.id < $1.id }
    }

    /// Whether two holders are one session now, for the lease desk and its
    /// guard: the id the cycle under way hands one on to is the other, or
    /// both are threads of one Codex window. A window stands on its old
    /// thread beside the new one after `/new` for a cycle or more, and what
    /// either holds is the window's own: the phone of one is not another's
    /// for the other to queue behind or be kept off (tool/lease_model,
    /// `OneCaller`; the tracker's rule is the same, `heldElsewhere`).
    nonisolated static func oneCaller(
        _ one: LeaseHolder, _ other: LeaseHolder, in registry: LiveStopSessionRegistry
    ) -> Bool {
        goesOn(one, to: other, in: registry) || goesOn(other, to: one, in: registry)
            || onOneWindow(one, other, in: registry)
    }

    /// Whether what [held] of [heldProcess] holds is [caller]'s, from
    /// [process]: by `heldBy` where both processes are known — its process's
    /// under any id, and not another running process's under the same —
    /// else by `ours(_:_:in:)` (task 179).
    func ours(
        _ held: LeaseHolder, process heldProcess: ProcessIdentity?, _ caller: LeaseHolder,
        process: ProcessIdentity?
    ) -> Bool {
        Self.ours(held, process: heldProcess, caller, process: process, in: sessionRegistry)
    }

    /// `ours` by the processes too, where both are known (`heldBy`).
    nonisolated static func ours(
        _ held: LeaseHolder, process heldProcess: ProcessIdentity?, _ caller: LeaseHolder,
        process: ProcessIdentity?, in registry: LiveStopSessionRegistry
    ) -> Bool {
        guard let heldProcess, let process else { return ours(held, caller, in: registry) }
        return heldBy(
            (id: held, process: heldProcess), caller: (id: caller, process: process),
            running: { registry.running($0) })
    }

    /// Whether what `holder` holds is `caller`'s: the same id, or another id
    /// of the same session (`oneCaller(_:_:in:)`).
    nonisolated static func ours(
        _ holder: LeaseHolder, _ caller: LeaseHolder, in registry: LiveStopSessionRegistry
    ) -> Bool {
        same(holder, caller) || oneCaller(holder, caller, in: registry)
    }

    /// Session ids compared without case: Codex writes its threads in lower
    /// case and the router lowers a thread it is told, but nothing promises
    /// that a hook does.
    nonisolated static func same(_ one: String, _ other: String) -> Bool {
        one.caseInsensitiveCompare(other) == .orderedSame
    }

    nonisolated static func same(_ one: LeaseHolder, _ other: LeaseHolder) -> Bool {
        switch (one, other) {
        case (.owner, .owner):
            true
        case let (.session(vendor, id), .session(otherVendor, otherID)):
            vendor == otherVendor && same(id, otherID)
        default:
            false
        }
    }

    // MARK: - Phones

    /// Every phone the helper knows, attached or remembered, each under the
    /// key its lease is kept by.
    ///
    /// Android from what `describe_adb` answers: the server's list, what the
    /// phones said of themselves, and the addresses a press remembered. The
    /// key is the serial printed on the phone where it is known — the cable's
    /// name for it, or what a phone on the network answered — so a cable and
    /// an address are one phone. iOS from what `usbmuxd` lists and what the
    /// helper remembers of phones it has seen, without asking Xcode: a lease
    /// must not start `devicectl`, and the UDID is all a lease needs. What
    /// Xcode last said, when the devices block asked it, still counts for
    /// whether an iPhone is within reach, and gives the phone its CoreDevice
    /// identifier as one more name.
    ///
    /// The answer is kept for the guard, which lists nothing itself.
    func leasablePhones() async throws -> [LeasablePhone] {
        try await leaseListing().phones
    }

    /// `leasablePhones()`, with what a take says of the devices that do not
    /// run (task 472).
    private func leaseListing() async throws -> LeaseListing {
        // As old as its beginning: a Mac asleep in the middle of it wakes to
        // what adb said before.
        let (listing, began) = (deviceLeaseState.beginPhoneListing(), dependencies.clock())
        let facts = await adbFacts()
        let android = Self.androidPhones(facts)
        let actions = dependencies.iosActions
        let attached = await Self.awayFromActor { (try? actions.devices()) ?? [] }
        let remembered = (try? await requireStore().persistence.rememberedIosDevices()) ?? []
        var titles: [String: String] = [:]
        for row in remembered { titles[row.udid] = row.details.name }
        for (udid, memory) in iosDetails { titles[udid] = memory.details?.name ?? titles[udid] }
        let present = Set(attached.map(\.udid))
        let reached = deviceLeaseState.xcodeReach
        let udids = present.union(titles.keys).union(remembered.map(\.udid))
        let iPhones = udids.sorted().map { udid in
            LeasablePhone(
                key: udid,
                platform: .ios,
                names: [udid],
                title: titles[udid],
                connected: present.contains(udid) || reached.contains(udid)
            )
        }
        let leased = Set(await deviceLeaseDesk?.snapshot().leases.map(\.device) ?? [])
        // Beside the iPhones, so that a name an iPhone and a simulator share
        // names neither.
        let simulators = await self.simulators()
        let ios = Self.namedByTitle(iPhones + Self.simulatorPhones(simulators, leased: leased))
        let phones = Self.naming(
            android + ios, identifiers: deviceLeaseState.coreDeviceIdentifiers,
            spellings: deviceLeaseState.coreDeviceSpellings
        )
        deviceLeaseState.note(
            virtual: Set(facts.avds).union(simulators.map(\.udid)), attached: present,
            titles: Dictionary(simulators.map { ($0.udid, $0.name) }, uniquingKeysWith: { first, _ in first }))
        deviceLeaseState.set(phones: phones, at: began, till: dependencies.clock(), listing: listing)
        return LeaseListing(
            phones: phones, avds: Set(facts.avds),
            idleSimulators: simulators.filter { !$0.booted && !leased.contains($0.udid) }
        )
    }

    /// How old the last listing may grow while no lease or queue stands
    /// before the cycle lists the phones again.
    static let idlePhoneRelisting: TimeInterval = 60

    /// The phones listed again beside the cycle, so that the guard finds a
    /// phone by a name it learned since the last take: a cable plugged in,
    /// an address connected.
    ///
    /// Every cycle while a lease or a queue stands. While none does, once
    /// the last listing is `idlePhoneRelisting` old, or there has been none:
    /// the lease journal writes down an install onto a free phone only when
    /// the guard knows the phone, and a helper nobody has asked about phones
    /// since it started would know none (2026-11-05).
    ///
    /// Never awaited by the cycle, and one at a time: adb may take longer
    /// than a cycle, and a listing that waits for the one before it is a
    /// listing nobody needs.
    func relistLeasablePhones(for book: DeviceLeaseDesk.Book?) {
        guard let book else { return }
        if book.leases.isEmpty && book.queues.isEmpty {
            if let listed = deviceLeaseState.listedAt,
               dependencies.clock().timeIntervalSince(listed) < Self.idlePhoneRelisting { return }
        }
        guard deviceLeaseState.beginListing() else { return }
        let state = deviceLeaseState
        let iPhones = book.leases.filter { $0.platform == .ios }.map(\.device)
        let named = Set(book.queues.values.joined().flatMap(\.among))
        state.noteListing(Task { [weak self] in
            defer { state.endListing() }
            await self?.askXcode(ofHeld: iPhones, named: named)
            _ = try? await self?.leasablePhones()
        })
    }

    /// CoreDevice's names of each held iPhone, asked of Xcode when it has
    /// not said one's identifier since the helper started. Until then the
    /// guard knows such an iPhone by its UDID and its own name alone, and a
    /// command naming it by its identifier, ECID or DNS name went by. The
    /// panel's block asks Xcode every three seconds while it is open; this
    /// asks at most once a minute, only while a held iPhone lacks its
    /// identifier, and before the listing, so that the first listing after
    /// a start already carries what Xcode said.
    ///
    /// A simulator is skipped: CoreDevice does not list one. An iPhone
    /// CoreDevice does not know is asked of once a minute while it is held.
    ///
    /// One that a session waiting for any of several [named] is asked of as
    /// often while the cable does not show it: whether it can be used is then
    /// Xcode's to say, and the queue goes by that (task 549).
    func askXcode(ofHeld held: [String], named: Set<String> = []) async {
        let phones = deviceLeaseState.phones ?? []
        let simulators = Set(phones.filter(\.simulator).map(\.key))
        let known = deviceLeaseState.coreDeviceIdentifiers
        let nameless = held.contains { !simulators.contains($0) && known[$0] == nil }
        guard nameless || phones.contains(where: { named.contains($0.key) && isAwayFromTheCable($0) }),
              deviceLeaseState.beginXcodeAsk(at: dependencies.clock(), every: Self.idlePhoneRelisting)
        else { return }
        await askXcode()
    }

    /// Whether `phone` is an iPhone that only Xcode may still reach.
    private func isAwayFromTheCable(_ phone: LeasablePhone) -> Bool {
        phone.platform == .ios && !phone.simulator && !deviceLeaseState.isAttached(phone.key)
    }

    private func askXcode() async {
        let (coreDevice, asked) = (dependencies.coreDevice, dependencies.clock())
        guard case let .success(said) = await Self.awayFromActor({ Result { try coreDevice.coreDeviceListing() } })
        else { return }
        deviceLeaseState.note(said, at: asked)
    }

    /// What the guard matches names against: the phones last listed, or none
    /// yet, and every leased phone among them — a lease outlives the phone's
    /// place on any list — each with the CoreDevice identifier it is known by.
    nonisolated static func guardPhones(
        listed: [LeasablePhone]?, leases: [DeviceLease], identifiers: [String: String],
        spellings: [String: Set<String>] = [:]
    ) -> [LeasablePhone] {
        let listed = listed ?? []
        let known = Set(listed.map(\.key))
        let unlisted = leases.filter { !known.contains($0.device) }.map {
            LeasablePhone(key: $0.device, platform: $0.platform, names: [$0.device], title: nil, connected: false)
        }
        return naming(listed + unlisted, identifiers: identifiers, spellings: spellings)
    }

    /// Each iPhone with its own name (`Ivan's iPhone`) among its names, as
    /// `flutter run -d` and `devicectl --device` take it. Only a name one
    /// iPhone alone goes by: two phones called `iPhone` would otherwise let
    /// a command to one be judged against the lease of the other, so such a
    /// name names neither and the agent is sent to the UDID. Nor the bridge's
    /// `DeviceCommandParser.unreadablePhone`, which must name no phone.
    ///
    /// The names are as of the last listing: an iPhone renamed since is
    /// found by its old name, and a second iPhone given that name is judged
    /// as the first until the phones are listed again.
    nonisolated static func namedByTitle(_ phones: [LeasablePhone]) -> [LeasablePhone] {
        var count: [String: Int] = [:]
        for title in phones.compactMap(\.title) { count[title, default: 0] += 1 }
        return phones.map { phone in
            guard let title = phone.title, count[title] == 1, LeasablePhone.isPhoneName(title),
                  title != DeviceCommandParser.unreadablePhone,
                  !phone.names.contains(title) else { return phone }
            return phone.adding(name: title)
        }
    }

    /// Each iPhone with its CoreDevice identifier among its names, where
    /// Xcode has said one, and the rest Xcode said of it among its
    /// spellings. An agent copies whichever `devicectl` printed.
    nonisolated static func naming(
        _ phones: [LeasablePhone], identifiers: [String: String], spellings: [String: Set<String>] = [:]
    ) -> [LeasablePhone] {
        phones.map { phone in
            guard phone.platform == .ios else { return phone }
            var named = phone
            if let identifier = identifiers[phone.key], !phone.names.contains(identifier) {
                named = named.adding(name: identifier)
            }
            if let spelled = spellings[phone.key] { named = named.adding(spellings: spelled) }
            return named
        }
    }

    /// The iOS simulators the lease knows: every booted one, by the owner's
    /// choice of 2026-11-05 («запущенные и арендованные»), and a stopped one
    /// while a lease is kept under it, so that its answers still give its
    /// name. Each is kept under its UDID: names repeat from one iOS to the
    /// next, and `namedByTitle` adds a name only one device goes by.
    nonisolated static func simulatorPhones(
        _ simulators: [IosSimulatorFact], leased: Set<String>
    ) -> [LeasablePhone] {
        simulators
            .filter { $0.booted || leased.contains($0.udid) }
            .sorted { $0.udid < $1.udid }
            .map {
                LeasablePhone(
                    key: $0.udid, platform: .ios, names: [$0.udid], title: $0.name,
                    connected: $0.booted, simulator: true
                )
            }
    }

    /// One phone per key, every name it goes by gathered under it.
    ///
    /// An emulator is kept under its AVD (`Pixel_4`), which stays the same
    /// from one run to the next, and goes by its port too. One that has not
    /// named its AVD is no phone yet: the port alone would let a lease
    /// outlive the emulator and fall to the next one started on that port.
    static func androidPhones(_ facts: AdbFacts) -> [LeasablePhone] {
        var order: [String] = []
        var names: [String: Set<String>] = [:]
        var titles: [String: String] = [:]
        var connected: [String: Bool] = [:]
        var spellings: [String: Set<String>] = [:]
        func add(key: String, names more: [String?], title: String?, live: Bool, spelled: Set<String>) {
            if names[key] == nil { order.append(key) }
            names[key, default: []].formUnion(more.compactMap { $0 }.filter { !$0.isEmpty })
            if titles[key] == nil, let title { titles[key] = title }
            connected[key] = (connected[key] ?? false) || live
            spellings[key, default: []].formUnion(spelled)
        }
        for device in facts.devices {
            let emulator = device.link == AdbDeviceLink.other.rawValue
                && LeasablePhone.isEmulatorSerial(device.serial)
            if emulator && device.avdName == nil { continue }
            add(
                key: device.avdName ?? device.phoneSerial ?? device.serial,
                names: [device.serial, device.address, device.phoneSerial, device.avdName],
                title: device.avdName ?? device.phoneName ?? device.model,
                live: device.state == AdbDeviceState.device.wireName,
                spelled: PhoneSpelling.android(
                    model: device.model, devpath: device.devpath, product: device.product,
                    codename: device.codename
                )
            )
        }
        for row in facts.remembered {
            add(
                key: row.serial, names: [row.serial, row.address], title: row.phoneName ?? row.model,
                live: false, spelled: PhoneSpelling.android(model: row.model)
            )
        }
        return order.sorted().map {
            LeasablePhone(
                key: $0, platform: .android, names: names[$0] ?? [$0],
                title: titles[$0], connected: connected[$0] ?? false, spellings: spellings[$0] ?? []
            )
        }
    }

    /// The phone a take means. A name the helper cannot place is still a
    /// phone when a lease is kept under it: the phone has left every list, and
    /// its holder may extend or its waiters queue all the same. A simulator
    /// or an emulator that does not run is refused with what to do first.
    private func phone(
        named name: String?, at desk: DeviceLeaseDesk, for holder: LeaseHolder
    ) async throws -> (LeasablePhone, LeaseListing) {
        let listing = try await leaseListing()
        do {
            if let found = try await desk.resolve(name, among: listing.phones, holder: holder) {
                return (found, listing)
            }
        } catch let DeviceChoiceError.whichDevice(candidates) {
            throw DeviceLeaseRefusal.whichDevice(candidates)
        }
        if let name, let lease = await desk.snapshot().leases.first(where: { $0.device == name }) {
            let phone = LeasablePhone(
                key: lease.device, platform: lease.platform, names: [lease.device],
                title: nil, connected: false
            )
            return (phone, listing)
        }
        if let idle = name.flatMap(listing.idle(named:)) { throw DeviceLeaseRefusal.notRunning(idle) }
        throw DeviceLeaseRefusal.noSuchDevice
    }

    /// The phones a take of any of several means (task 549), each once, in the
    /// order named. One that cannot be used now is among them, a simulator or
    /// an emulator that does not run included: it is waited for. A name of no
    /// phone refuses the whole call. So does a list none of whose devices can
    /// be used or is held: such a wait would have no end, and nobody would see
    /// it.
    private func phonesNamed(
        _ names: [String]?, at desk: DeviceLeaseDesk
    ) async throws -> ([LeasablePhone], LeaseListing)? {
        guard let names, names.count > 1 else { return nil }
        var (phones, listing) = try await self.phones(named: names, at: desk)
        guard phones.count > 1 else { return (phones, listing) }
        let leased = Set(await desk.snapshot().leases.map(\.device))
        var hopeless: Bool { !phones.contains { $0.connected || leased.contains($0.key) } }
        // One Xcode reached a while ago may be unplugged since: with the
        // devices block shut nobody has asked again.
        let old = !deviceLeaseState.xcodeSaidLately(at: dependencies.clock())
        if phones.filter(isAwayFromTheCable).contains(where: { hopeless || old && $0.connected }) {
            await askXcode()
            (phones, listing) = try await self.phones(named: names, at: desk)
        }
        guard !hopeless else { throw DeviceLeaseRefusal.outOfReach(phones.map(\.key)) }
        return (phones, listing)
    }

    private func phones(
        named names: [String], at desk: DeviceLeaseDesk
    ) async throws -> ([LeasablePhone], LeaseListing) {
        let listing = try await leaseListing()
        // A phone that left every list goes by its key while a lease or a
        // queue stands under it.
        let (leases, _, _, platforms) = await desk.snapshot()
        let kept = Dictionary(leases.map { ($0.device, $0.platform) }, uniquingKeysWith: { first, _ in first })
            .merging(platforms) { leased, _ in leased }
        var phones: [LeasablePhone] = []
        var unknown: [String] = []
        for name in names {
            let found: LeasablePhone
            if let listed = try await desk.resolve(name, among: listing.phones, holder: nil) {
                found = listed
            } else if let idle = listing.idle(named: name) {
                switch idle {
                case let .emulator(avd):
                    found = LeasablePhone(key: avd, platform: .android, names: [avd], title: avd, connected: false)
                case let .simulators(udids) where udids.count == 1:
                    found = LeasablePhone(
                        key: udids[0], platform: .ios, names: [udids[0]],
                        title: deviceLeaseState.titles[udids[0]], connected: false, simulator: true)
                case .simulators:
                    throw DeviceLeaseRefusal.notRunning(idle)
                }
            } else if let platform = kept[name] {
                found = LeasablePhone(
                    key: name, platform: platform, names: [name], title: deviceLeaseState.titles[name],
                    connected: false)
            } else {
                unknown.append(name)
                continue
            }
            if !phones.contains(where: { $0.key == found.key }) { phones.append(found) }
        }
        guard unknown.isEmpty else { throw DeviceLeaseRefusal.noSuchDevices(unknown) }
        return (phones, listing)
    }

    /// The key a name means for a drop: a phone the helper knows, or a lease
    /// or a queue kept under the name itself or under the one phone last
    /// listed by that name; nil for none.
    private func leaseKey(named name: String, at desk: DeviceLeaseDesk) async throws -> String? {
        let phones = try await leasablePhones()
        if let found = try? await desk.resolve(name, among: phones, holder: nil) { return found.key }
        let (leases, queues, _, _) = await desk.snapshot()
        let kept = Set(leases.map(\.device)).union(queues.keys)
        if kept.contains(name) { return name }
        let titles = deviceLeaseState.titles
        let called = kept.filter { titles[$0] == name }
        return called.count == 1 ? called.first : nil
    }

    /// The guard's key for a name: the phone's key, or a lease kept under the
    /// name (every leased phone is among `phones`); nil for a name no phone
    /// the guard knows goes by, which the guard then keys as written. The
    /// bridge's `DeviceCommandParser.unreadablePhone` stays itself and names
    /// no phone.
    private static func key(
        of name: String, among phones: [LeasablePhone], desk: DeviceLeaseDesk
    ) async -> String? {
        if name == DeviceCommandParser.unreadablePhone { return name }
        return (try? await desk.resolve(name, among: phones, holder: nil))??.key
    }

    private nonisolated func requireDeviceLeaseDesk() throws -> DeviceLeaseDesk {
        guard let deviceLeaseDesk else { throw LiveHelperDaemonError.stageUnavailable }
        return deviceLeaseDesk
    }

    /// A desk call, and whether its decision reached the store. One whose
    /// phone's row was not written stands all the same, until the helper
    /// restarts, so the caller is answered what was decided, marked
    /// `saved: false` ([marked]), rather than refused: a refusal left it not
    /// knowing whether it held the phone, waited for it or found it held, and
    /// left a session the owner took the phone from untold (the lease store
    /// model's `NoBlindAnswer`).
    private func saved<Value: Sendable>(
        _ body: () async throws -> Value
    ) async throws -> (value: Value, saved: Bool) {
        do {
            return (try await body(), true)
        } catch let unsaved as DeviceLeaseUnsaved<Value> {
            logFailure(component: "device_lease", operation: "save", error: unsaved.cause)
            return (unsaved.outcome, false)
        }
    }

    /// `answer`, with `saved: false` when its decision was not written.
    private static func marked(_ answer: HelperRouteResponse, saved: Bool) -> HelperRouteResponse {
        guard !saved else { return answer }
        return HelperRouteResponse(
            type: answer.type, payload: answer.payload.merging(["saved": .bool(false)]) { $1 })
    }

    // MARK: - The snapshot

    /// The leases in force as the snapshot carries them, holders named from
    /// `rows`, and each phone by the name a listing last gave it.
    ///
    /// The name rides with the lease because the panel lists the phones by a
    /// question of its own, and that answer can be missing while the snapshot
    /// is not: on 2026-11-18 a stalled helper left the window with the lease
    /// of the simulator «HisBible bench» and no list to find its name in, and
    /// the row said only its UDID.
    func deviceLeaseEntries(
        _ book: DeviceLeaseDesk.Book?,
        rows: [AgentSession],
        unloaded: [UnloadedSession]? = nil
    ) -> [DeviceLeaseEntry] {
        guard let book else { return [] }
        let namer = leaseHolderNamer(rows: rows, unloaded: unloaded)
        let titles = deviceLeaseState.titles
        let names = Self.namesApart(book, titles: titles)
        return book.leases.map { lease in
            DeviceLeaseEntry(
                device: lease.device,
                title: titles[lease.device],
                platform: lease.platform,
                holder: namer.holding(lease, process: lease.process),
                until: lease.until,
                takenAt: lease.takenAt,
                apps: lease.apps,
                waiting: Self.waiterEntries(book.queues[lease.device], namer: namer, names: names),
                handover: book.handovers[lease.device].map {
                    LeaseHandoverEntry(to: $0.to, until: $0.until)
                },
                claim: lease.claim ? true : nil
            )
        }
    }

    private static func waiterEntries(
        _ queue: [LeaseWaiter]?, namer: LeaseHolderNamer, names: [String: String]
    ) -> [LeaseWaiterEntry] {
        (queue ?? []).map { waiter in
            LeaseWaiterEntry(
                holder: namer.waiting(waiter.holder, process: waiter.process), until: waiter.until,
                among: waiter.among.count > 1 ? waiter.among.map { names[$0] ?? $0 } : nil)
        }
    }

    /// What each device somebody holds or waits for is called: its title, and
    /// its key after it when another of them goes by the same one, as the
    /// window heads their queues (`names_apart.dart`).
    private static func namesApart(_ book: DeviceLeaseDesk.Book, titles: [String: String]) -> [String: String] {
        let devices = Set(book.leases.map(\.device)).union(book.queues.keys)
        let shared = Dictionary(grouping: devices) { titles[$0] ?? $0 }.filter { $0.value.count > 1 }
        return Dictionary(uniqueKeysWithValues: devices.map { device in
            let title = titles[device] ?? device
            return (device, shared[title] != nil && title != device ? "\(title) · \(device)" : title)
        })
    }

    /// The queues for devices nobody holds and nobody can use now, for the
    /// snapshot: a lease would name them, and there is none.
    func deviceQueueEntries(
        _ book: DeviceLeaseDesk.Book?, rows: [AgentSession], unloaded: [UnloadedSession]? = nil
    ) -> [DeviceQueueEntry] {
        guard let book else { return [] }
        let leased = Set(book.leases.map(\.device))
        let state = deviceLeaseState
        let away = book.queues.keys.filter { !leased.contains($0) && state.isAway($0) }.sorted()
        guard !away.isEmpty else { return [] }
        let namer = leaseHolderNamer(rows: rows, unloaded: unloaded)
        let titles = state.titles
        let names = Self.namesApart(book, titles: titles)
        return away.compactMap { device in
            guard let platform = book.platforms[device] else { return nil }
            return DeviceQueueEntry(
                device: device, title: titles[device], platform: platform, off: state.isVirtual(device),
                waiting: Self.waiterEntries(book.queues[device], namer: namer, names: names))
        }
    }

    /// The lease journal as the snapshot carries it, newest first, each
    /// session named from `rows` as a lease holder is.
    func deviceLeaseJournalEntries(
        _ records: [DeviceLeaseJournalRecord]?, rows: [AgentSession]
    ) -> [DeviceLeaseJournalEntry] {
        guard let records, !records.isEmpty else { return [] }
        let namer = leaseHolderNamer(rows: rows)
        return records.map { record in
            DeviceLeaseJournalEntry(
                device: record.device,
                platform: record.platform,
                at: record.at,
                what: record.what,
                app: record.app,
                holder: namer.view(record.holder)
            )
        }
    }

    /// The desk's book and the journal's records for a snapshot, read in turn.
    ///
    /// The two are two actor hops, and three tasks publish them: the cycle
    /// and the two watches. Two that overlap can publish in the wrong order:
    /// the journal watch reads the old book and waits on the journal, the
    /// lease watch publishes the new book, and the journal watch then puts the
    /// old one back up until the next change. So one task reads at a time, and
    /// keeps the turn until what it read is published: the caller hands it on
    /// with `releaseLeaseTurn()`, to the waiters in the order they asked. The
    /// turn orders what the helper keeps as the newest snapshot; the order in
    /// which the router gets them is kept by the number `publish(_:)` gives
    /// each, the same for every publisher.
    func takeLeaseTurn() async -> (
        book: DeviceLeaseDesk.Book?,
        journal: [DeviceLeaseJournalRecord]?
    ) {
        if leaseTurnTaken {
            await withCheckedContinuation { leaseTurnWaiters.append($0) }
        } else {
            leaseTurnTaken = true
        }
        let book = await deviceLeaseDesk?.snapshot()
        let journal = await deviceLeaseJournal?.snapshot()
        return (book, journal)
    }

    /// Ends a turn `takeLeaseTurn()` gave, handing it to the next waiter.
    func releaseLeaseTurn() {
        if leaseTurnWaiters.isEmpty {
            leaseTurnTaken = false
        } else {
            leaseTurnWaiters.removeFirst().resume()
        }
    }

    /// The same cycle again with the leases as the desk has them now: a take,
    /// a drop, or a hand-over the desk's timer made with no route to answer;
    /// or with a record the journal has gained. The desk and the journal are
    /// read in turn (`takeLeaseTurn()`), and the turn is kept until the
    /// snapshot is published; nothing awaits between reading the last
    /// snapshot and publishing the new one.
    func republishDeviceLeases() async {
        let (book, journal) = await takeLeaseTurn()
        defer { releaseLeaseTurn() }
        guard let current = shared.snapshot() else { return }
        let snapshot = Snapshot(
            capturedAt: current.capturedAt,
            host: current.host,
            agents: current.agents,
            incidents: current.incidents,
            settings: shared.settings(),
            telegram: shared.telegramChannel(),
            sleep: shared.sleepState(),
            topConsumers: current.topConsumers,
            systemProcessesVisible: current.systemProcessesVisible,
            pinned: current.pinned,
            ownerTerminal: sessions?.ownerTerminal,
            hookConfigurationStamp: current.hookConfigurationStamp,
            unloadedSessions: current.unloadedSessions,
            viewers: current.viewers,
            deviceLeases: deviceLeaseEntries(book, rows: current.agents),
            deviceQueues: deviceQueueEntries(book, rows: current.agents),
            deviceLeaseJournal: deviceLeaseJournalEntries(journal, rows: current.agents),
            trackers: trackerEntries,
            trackerWorkflowMark: trackerState.workflowMark,
            trackerDirectoryMark: trackerState.directory.mark,
            rateLimits: rateLimitBook.entries
        )
        await publish(snapshot)
    }

    /// [unloaded] are the last snapshot's grey rows unless given.
    nonisolated func leaseHolderNamer(
        rows: [AgentSession], unloaded: [UnloadedSession]? = nil
    ) -> LeaseHolderNamer {
        let registry = sessionRegistry
        let (sessions, shape) = registry.sessionsAndShape()
        return LeaseHolderNamer(
            sessions: sessions, shape: shape, rows: rows, goingOn: registry.isGoingOn,
            unloaded: unloaded ?? shared.snapshot()?.unloadedSessions ?? [],
            fate: { Self.fate(of: $0, in: registry) })
    }

    // MARK: - Notices

    /// The box the hook bridge's guard reads, beside the socket; nil before
    /// the helper has its folders.
    var leaseNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL) }
    }

    /// The box of the notes that a phone waited for is the session's, beside
    /// the lease's; nil before the helper has its folders (task 468).
    var grantNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.grantFolder) }
    }

    /// The box of the reminders of a session's line «Сейчас», beside the
    /// lease's; nil before the helper has its folders.
    var summaryNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.summaryFolder) }
    }

    /// The box of what the owner did in the tracker, for the session it
    /// concerns (`trackerNote`); nil before the helper has its folders.
    var trackerNoticeBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.trackerFolder) }
    }

    /// The box of the writing systems of the owner's last messages
    /// (`SummaryStopGuard`).
    var ownerScriptBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.ownerScriptFolder) }
    }

    /// The box of the summaries due at the end of a turn (`SummaryStopGuard`).
    var summaryDueBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.summaryDueFolder) }
    }

    /// The box of what sessions owe the tracker's feeds (`FeedDue`).
    var feedDueBox: LeaseNoticeBox? {
        foundation.map { LeaseNoticeBox(boxes: $0.paths.runURL, folder: LeaseNoticeBox.feedDueFolder) }
    }

    /// What a session is told of its line «Сейчас» standing still
    /// (`SessionSummaryBook.staleStep`): in its own words, as the reminder
    /// of the owner's message is, in the language of the window.
    static func staleStepNotice(
        _ stale: StaleStep, at moment: Date, in language: AppLanguage.Resolved = .en
    ) -> String {
        AgentNotices.staleStep(stale, at: moment, in: language)
    }

    /// Session [old] went on as [new]: the notes of the lease and the
    /// tracker waiting for it go to the new id, an event the window did not
    /// print among them (tool/event_model, world clear). [process] is the
    /// root of the process [new] lives in, when known: only what it holds by
    /// `heldBy` goes, and a note for another process that runs stays with
    /// the conversation `/resume`d there (task 179). A note told the old id
    /// after this is for its process still, and its bridge takes it under
    /// any id (`LeaseNoticeBox.take`).
    /// [bare] false keeps under [old] the notes of no process
    /// (`LeaseNoticeBox.handOn`).
    func handNotices(
        vendor: AgentVendor, from old: String, to new: String, process: ProcessIdentity? = nil, bare: Bool = true
    ) {
        let registry = sessionRegistry
        let running = { @Sendable (process: ProcessIdentity) in registry.running(process) }
        leaseNoticeBox?.handOn(vendor: vendor, from: old, to: new, process: process, running: running, bare: bare)
        grantNoticeBox?.handOn(vendor: vendor, from: old, to: new, process: process, running: running, bare: bare)
        // A Codex run stays with its thread, not with the window that went on
        // to another (`nameRuns`): so do the note about its place and the
        // answer about a setting it asked for.
        if vendor != .codex {
            placeNoticeBox?.handOn(vendor: vendor, from: old, to: new, process: process, running: running, bare: bare)
            settingNoticeBox?.handOn(vendor: vendor, from: old, to: new, process: process, running: running, bare: bare)
        }
        trackerNoticeBox?.handOn(vendor: vendor, from: old, to: new, process: process, running: running, bare: bare)
        // An event the window has not said it printed waits under the id the
        // holder had when it was told: the holder's, and it went on. Kept
        // under the old id, it would be told to whoever names that id when
        // the patience is over — a conversation `/resume`d in another
        // process (the first review of task 179).
        trackerState.unseenEvents = Self.handOn(
            trackerState.unseenEvents, vendor: vendor, from: old, to: new, process: process,
            running: running, bare: bare)
    }

    /// [events] the window has not said it printed, with those of session
    /// [old] gone on as [new], by the rule of the notes
    /// (`LeaseNoticeBox.handOn`): an event for another process that runs
    /// stays, one of no process stays unless [bare], and an event of
    /// [process] goes under any id it waits under — one told the id the
    /// process left a moment after it went on (the fifth review of task
    /// 179).
    nonisolated static func handOn(
        _ events: [String: [String: TrackerStageEvent]], vendor: AgentVendor, from old: String, to new: String,
        process: ProcessIdentity?, running: (ProcessIdentity) -> Bool, bare: Bool
    ) -> [String: [String: TrackerStageEvent]] {
        let oldSession = trackerSessionKey(trackerSession(vendor: vendor, id: old))
        let newSession = trackerSession(vendor: vendor, id: new)
        var handed = events
        for (project, waiting) in events {
            for (id, event) in waiting {
                let key = event.session.map(trackerSessionKey)
                let under = key == oldSession
                let mine = process != nil && event.process == process && key != trackerSessionKey(newSession)
                    && key?.hasPrefix(vendor.rawValue + " ") == true
                guard under || mine else { continue }
                if under, let process, let addressee = event.process, addressee != process, running(addressee) {
                    continue
                }
                if under, event.process == nil, !bare, process != nil { continue }
                handed[project]?[id] = TrackerStageEvent(
                    id: event.id, number: event.number, session: newSession, text: event.text,
                    process: event.process)
            }
        }
        return handed
    }

    /// The `session` a tracker writes for [id] of [vendor].
    nonisolated static func trackerSession(vendor: AgentVendor, id: String) -> String {
        "\(vendor.rawValue) \(id)"
    }

    /// A tracker `session` as compared: spaces folded, case ignored.
    nonisolated static func trackerSessionKey(_ session: String) -> String {
        session.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// Leaves `text` for a session's next tool call. The owner reads the
    /// panel, not notices. A notice that cannot be written is not sent: the
    /// lease's own end still holds, and the guard's refusal says the rest.
    /// Whether the note reached the box: a box that cannot be written
    /// leaves the holder none (codex review of task 181, round 4).
    /// With [wake], the notice wakes the holder asleep (`LeaseNoticeBox.wakeMark`).
    @discardableResult
    nonisolated static func tell(
        _ holder: LeaseHolder, _ text: String, in box: LeaseNoticeBox?, process: ProcessIdentity? = nil,
        wake: Int? = nil
    ) -> Bool {
        guard case let .session(vendor, sessionID) = holder, let box else { return false }
        return (try? box.post(text, vendor: vendor, sessionID: sessionID, process: process, wake: wake)) != nil
    }

    /// Whose box a notice of an answer went to: `notice_vendor` and
    /// `notice_session_id`, as `take_lease_notice` asks for them, and
    /// `notice_process`, the process it was left for, when known (task 179).
    static func noticeHolder(_ holder: LeaseHolder, process: ProcessIdentity? = nil) -> [String: JSONValue] {
        guard case let .session(vendor, sessionID) = holder else { return [:] }
        var fields: [String: JSONValue] = [
            "notice_vendor": .string(vendor.rawValue), "notice_session_id": .string(sessionID),
        ]
        if let process { fields["notice_process"] = processObject(process) }
        return fields
    }

    static func handoverNotice(
        _ lease: DeviceLease, _ handover: LeaseHandover, in language: AppLanguage.Resolved = .en
    ) -> String {
        AgentNotices.handover(
            device: lease.device, toOwner: handover.to == .owner, until: leaseClock(handover.until), in: language
        )
    }

    static func seizeNotice(_ lease: DeviceLease, in language: AppLanguage.Resolved = .en) -> String {
        AgentNotices.seize(device: lease.device, at: leaseClock(lease.takenAt), in: language)
    }

    static func grantNotice(
        _ lease: DeviceLease, ofSeveral: Bool = false, in language: AppLanguage.Resolved = .en
    ) -> String {
        AgentNotices.grant(
            device: lease.device, until: leaseClock(lease.until), ofSeveral: ofSeveral, in: language)
    }

    // MARK: - Answers

    private func takeAnswer(
        _ type: String, _ outcome: TakeOutcome, device: String, caller: LeaseHolder, desk: DeviceLeaseDesk
    ) async -> HelperRouteResponse {
        let namer = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
        var payload: [String: JSONValue] = ["device": .string(device)]
        let handover = await desk.snapshot().handovers[device]
        func describe(_ lease: DeviceLease) {
            payload["until"] = .string(Self.leaseMoment(lease.until))
            payload["until_local"] = .string(Self.leaseClock(lease.until))
            payload["apps"] = .array(lease.apps.map(JSONValue.string))
            if !Self.same(lease.holder, caller) { payload["holder"] = Self.wire(namer.holding(lease)) }
            payload.merge(Self.handoverField(handover)) { $1 }
        }
        func queue(_ waiting: [LeaseWaiter]) {
            payload["waiting"] = .array(waiting.map { Self.waiterEntry($0, namer: namer) })
        }
        /// How far the caller can extend, while others wait and the owner has
        /// not asked for the phone back (task 601).
        func limit(_ lease: DeviceLease, _ waiting: [LeaseWaiter]) {
            guard !waiting.isEmpty, handover == nil else { return }
            payload["extend_until"] = .string(Self.leaseMoment(lease.queuedLimit))
            payload["extend_until_local"] = .string(Self.leaseClock(lease.queuedLimit))
        }
        switch outcome {
        case let .taken(lease):
            payload["result"] = .string("taken")
            describe(lease)
            queue(await desk.snapshot().queues[device] ?? [])
        case let .extended(lease):
            payload["result"] = .string("extended")
            describe(lease)
            let waiting = await desk.snapshot().queues[device] ?? []
            queue(waiting)
            limit(lease, waiting)
        case let .kept(lease, waiting):
            payload["result"] = .string("kept")
            describe(lease)
            queue(waiting)
            limit(lease, waiting)
        case let .held(lease, waiting):
            payload["result"] = .string("held")
            if let lease { describe(lease) }
            queue(waiting)
        case let .queued(place, waiting):
            payload["result"] = .string("queued")
            payload["place"] = .number(Double(place))
            if let lease = await desk.snapshot().leases.first(where: { $0.device == device }) {
                describe(lease)
            }
            queue(waiting)
        }
        return HelperRouteResponse(type: type, payload: payload)
    }

    /// The answer to a take of any of several none of which the caller can
    /// have: `queued` or `held`, with each device it named in `any_of`.
    private func noneAnswer(
        _ any: AnyTakeOutcome, phones: [LeasablePhone], listing: LeaseListing,
        caller: LeaseHolder, process: ProcessIdentity?, desk: DeviceLeaseDesk
    ) async -> HelperRouteResponse {
        guard case let .none(answers) = any else { return HelperRouteResponse(type: "device_take", payload: [:]) }
        let namer = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
        let (leases, queues, handovers, _) = await desk.snapshot()
        let held = Dictionary(leases.map { ($0.device, $0) }, uniquingKeysWith: { first, _ in first })
        var queued = false
        let entries = answers.map { answer -> JSONValue in
            let phone = phones.first { $0.key == answer.device }
            var entry: [String: JSONValue] = [
                "device": .string(answer.device),
                "waiting_count": .number(Double(queues[answer.device]?.count ?? 0)),
            ]
            if let title = phone?.title { entry["title"] = .string(title) }
            if phone?.connected == false { entry["connected"] = .bool(false) }
            if case let .queued(place, _) = answer.outcome {
                queued = true
                entry["place"] = .number(Double(place))
            }
            if let lease = held[answer.device] {
                entry["holder"] = Self.wire(namer.holding(lease))
                entry["until"] = .string(Self.leaseMoment(lease.until))
                entry["until_local"] = .string(Self.leaseClock(lease.until))
                entry["apps"] = .array(lease.apps.map(JSONValue.string))
                entry.merge(Self.handoverField(handovers[answer.device])) { $1 }
            }
            return .object(entry)
        }
        var payload: [String: JSONValue] = [
            "result": .string(queued ? "queued" : "held"), "any_of": .array(entries),
        ]
        if !queued {
            let others = await otherDevices(than: phones, listing: listing, caller: caller, process: process, desk: desk)
            if !others.isEmpty { payload["others"] = .array(others) }
        }
        return HelperRouteResponse(type: "device_take", payload: payload)
    }

    /// The running devices of the kinds of `named`, those not among them, for
    /// `others`.
    private func otherDevices(
        than named: [LeasablePhone], listing: LeaseListing, caller: LeaseHolder, process: ProcessIdentity?,
        desk: DeviceLeaseDesk
    ) async -> [JSONValue] {
        let (leases, queues, _, _) = await desk.snapshot()
        let namer = leaseHolderNamer(rows: shared.snapshot()?.agents ?? [])
        let held = Dictionary(leases.map { ($0.device, $0) }, uniquingKeysWith: { first, _ in first })
        let kinds = named.compactMap(listing.kind(of:))
        let keys = Set(named.map(\.key))
        return listing.phones
            .filter { phone in
                phone.connected && !keys.contains(phone.key)
                    && listing.kind(of: phone).map(kinds.contains) == true
            }
            .sorted { $0.key < $1.key }
            .map { other in
                var said = Self.deviceEntry(other.key, title: other.title, queues: queues)
                guard let lease = held[other.key] else {
                    said["free"] = .bool(true)
                    return .object(said)
                }
                said["until_local"] = .string(Self.leaseClock(lease.until))
                if ours(lease.holder, process: lease.process, caller, process: process) {
                    said["yours"] = .bool(true)
                } else {
                    said["holder"] = Self.wire(namer.holding(lease))
                }
                return .object(said)
            }
    }

    private static func deviceEntry(
        _ key: String, title: String?, queues: [String: [LeaseWaiter]]
    ) -> [String: JSONValue] {
        var entry: [String: JSONValue] = [
            "device": .string(key), "waiting_count": .number(Double(queues[key]?.count ?? 0)),
        ]
        if let title { entry["title"] = .string(title) }
        return entry
    }

    /// What a take tells a session beside its outcome (task 472), nothing
    /// where there is nothing to tell:
    ///
    /// - `connected` false, when the phone is not within reach;
    /// - `others`, when someone else has the phone: the running devices of its
    ///   kind, each free or with its holder and how many wait for it. Whether
    ///   one suits, saqlume cannot tell and does not say. Beside it `hint`:
    ///   how to wait for any of them;
    /// - `you_hold` and `note`, when the phone is the caller's: what else it
    ///   holds, and a word to give back what it does not use.
    private func takeHints(
        _ outcome: TakeOutcome, phone: LeasablePhone, listing: LeaseListing,
        caller: LeaseHolder, process: ProcessIdentity?, desk: DeviceLeaseDesk
    ) async -> [String: JSONValue] {
        let (leases, queues, _, _) = await desk.snapshot()
        var hints: [String: JSONValue] = [:]
        if !phone.connected { hints["connected"] = .bool(false) }
        switch outcome {
        case .taken, .extended, .kept:
            let titles = Dictionary(
                listing.phones.map { ($0.key, $0.title) }, uniquingKeysWith: { first, _ in first })
            let mine = leases
                .filter { $0.device != phone.key }
                .filter { ours($0.holder, process: $0.process, caller, process: process) }
                .sorted { $0.device < $1.device }
            guard !mine.isEmpty else { break }
            hints["you_hold"] = .array(mine.map { .object(Self.deviceEntry($0.device, title: titles[$0.device] ?? nil, queues: queues)) })
            hints["note"] = .string(Self.holdsMoreNote)
        case .held, .queued:
            let others = await otherDevices(than: [phone], listing: listing, caller: caller, process: process, desk: desk)
            guard !others.isEmpty else { break }
            hints["others"] = .array(others)
            hints["hint"] = .string(Self.anyOfHint)
        }
        return hints
    }

    /// Said beside `you_hold`.
    static let holdsMoreNote = "You also hold the devices in you_hold. Call drop_device for each one nothing "
        + "of yours runs on now: other sessions may need it. Take it again when you are ready to run."

    /// Said beside `others`.
    static let anyOfHint = "If any of several devices will do, call take_device with devices, all their names, and "
        + "wait: you stand in the queue of each and get the first that comes free."

    /// The hand-over of a lease as an agent reads it: `handover` with whom
    /// the phone goes to and when, or nothing while none is under way.
    private static func handoverField(_ handover: LeaseHandover?) -> [String: JSONValue] {
        guard let handover else { return [:] }
        return ["handover": .object([
            "to": .string(handover.to.rawValue),
            "until": .string(leaseMoment(handover.until)),
            "until_local": .string(leaseClock(handover.until)),
        ])]
    }

    private static func dropAnswer(_ type: String, dropped: DeviceLease?) -> HelperRouteResponse {
        var payload: [String: JSONValue] = ["result": .string("dropped")]
        if let dropped { payload["device"] = .string(dropped.device) }
        return HelperRouteResponse(type: type, payload: payload)
    }

    private static func waiterEntry(_ waiter: LeaseWaiter, namer: LeaseHolderNamer) -> JSONValue {
        var entry: [String: JSONValue] = [
            "holder": wire(namer.waiting(waiter.holder)),
            "until": .string(leaseMoment(waiter.until)),
            "until_local": .string(leaseClock(waiter.until)),
        ]
        if waiter.among.count > 1 { entry["any_of"] = .array(waiter.among.map(JSONValue.string)) }
        return .object(entry)
    }

    private static func wire(_ view: LeaseHolderView) -> JSONValue {
        (try? ProtocolCodec.encodeDomain(view)).map(JSONValue.object) ?? .object(["kind": .string(view.kind)])
    }

    private static func deny(_ reason: String) -> HelperRouteResponse {
        HelperRouteResponse(type: "device_command_verdict", payload: [
            "verdict": .string("deny"), "reason": .string(reason),
        ])
    }

    /// Why an install or uninstall would disturb whoever holds the phone, or
    /// nil when it cannot: a holder who declared the applications it works
    /// with is disturbed only by the same one. A touch that names no phone is
    /// checked against every lease, as the skill's guard did; one on the
    /// bridge's placeholder, or on a name the helper does not know, is asked
    /// with `key` nil and the leases of others.
    ///
    /// `tools` false: the caller has no take_device, and is sent to the owner.
    private static func packageBlocker(
        _ touch: DeviceCommandTouch, key: String?, held: [String: DeviceLease],
        leases: [DeviceLease], namer: LeaseHolderNamer, tools: Bool
    ) -> AgentNotices.Refusal? {
        let concerned = key.map { held[$0].map { [$0] } ?? [] } ?? leases
        for lease in concerned {
            let who = who(lease.holder, namer: namer)
            let until = leaseClock(lease.until)
            if lease.apps.isEmpty {
                return .heldWithNoApps(device: lease.device, holder: who, until: until, tools: tools)
            }
            guard let app = touch.app else {
                return .heldWithAppUnread(device: lease.device, holder: who, apps: lease.apps, until: until)
            }
            if lease.apps.contains(app) {
                return .heldWithSameApp(device: lease.device, holder: who, until: until, app: app, tools: tools)
            }
        }
        return nil
    }

    /// A `simctl` touch on `booted` as the simulator it means: the one booted
    /// simulator, the placeholder when several are booted (`simctl` picks
    /// any of them), and `booted` as written — a name no phone goes by —
    /// when none is.
    nonisolated static func readingBooted(
        _ touch: DeviceCommandTouch, booted: [LeasablePhone]
    ) -> DeviceCommandTouch {
        guard touch.device == "booted", touch.what.hasPrefix("simctl "), !booted.isEmpty else { return touch }
        let device = booted.count == 1 ? booted[0].key : DeviceCommandParser.unreadablePhone
        return DeviceCommandTouch(what: touch.what, device: device, packageOnly: touch.packageOnly, app: touch.app)
    }

    /// Why a name that fits several phones, one of them someone else's, is
    /// denied: which of them the tool goes to is the tool's choice.
    private static func severalPhonesReason(
        name: String, fits: [String], lease: DeviceLease, namer: LeaseHolderNamer
    ) -> AgentNotices.Refusal {
        .severalPhones(
            name: name, fits: fits, device: lease.device,
            holder: who(lease.holder, namer: namer), until: leaseClock(lease.until)
        )
    }

    /// Why a phone someone else holds is closed to the caller.
    private static func heldReason(
        key: String, lease: DeviceLease, namer: LeaseHolderNamer, tools: Bool
    ) -> AgentNotices.Refusal {
        .held(device: key, holder: who(lease.holder, namer: namer), until: leaseClock(lease.until), tools: tools)
    }

    /// Why a command naming no phone is denied while several phones its tool
    /// reaches are connected and `lease` holds one of them for someone else.
    private static func severalConnectedReason(lease: DeviceLease, namer: LeaseHolderNamer) -> AgentNotices.Refusal {
        .severalConnected(
            device: lease.device, holder: who(lease.holder, namer: namer), until: leaseClock(lease.until)
        )
    }

    /// Whether `phone` is one a command of `what`'s tool naming no phone can
    /// go to: adb and Gradle reach Android phones and emulators, devicectl
    /// iPhones, simctl simulators, flutter and the rest any phone.
    nonisolated static func reaches(_ what: String, _ phone: LeasablePhone) -> Bool {
        if what.hasPrefix("adb ") || what.hasPrefix("gradlew ") { return phone.platform == .android }
        if what.hasPrefix("devicectl ") { return phone.platform == .ios && !phone.simulator }
        if what.hasPrefix("simctl ") { return phone.simulator }
        return true
    }

    /// Whether the session the hook names is a Claude Code session the last
    /// cycle saw run no `saqlume-mcp`, or a Codex session while Codex's
    /// configuration lists no `saqlume` server of ours.
    nonisolated private static func hasNoLeaseTools(
        _ check: DeviceCommandCheck, registry: LiveStopSessionRegistry, state: DeviceLeaseState
    ) -> Bool {
        if check.vendor == .codex, !state.hasCodexFolders { return state.codexWithoutLeaseTools }
        guard check.vendor != .agy else { return false }
        let toolless = state.sessionsWithoutLeaseTools
        guard check.vendor == .codex || !toolless.isEmpty else { return false }
        let (sessions, shape) = registry.sessionsAndShape()
        guard let session = tracked(check.vendor, check.sessionID, sessions: sessions, shape: shape) else {
            return check.vendor == .codex && state.codexWithoutLeaseTools
        }
        if check.vendor == .codex { return state.codexWithoutLeaseTools(in: session.codexHome) }
        return toolless.contains(session.id)
    }

    /// A holder as a refusal names it to another agent.
    private static func who(_ holder: LeaseHolder, namer: LeaseHolderNamer) -> AgentNotices.Holder {
        let view = namer.view(holder)
        if view.kind == "owner" { return .owner }
        if let name = view.name { return .session(name) }
        return .unnamed(vendor: view.vendor?.rawValue)
    }

    // MARK: - Durations and moments

    /// A duration as the lease takes it: a whole number of seconds, minutes
    /// or hours, `^\d+[smh]$`, above nought and within `longest`. Absent is
    /// nil, for the book's default.
    static func leaseDuration(_ word: String?, longest: TimeInterval) throws -> TimeInterval? {
        let bad = DeviceLeaseRefusal.badDuration(longest: longest)
        guard let word else { return nil }
        guard let unit = word.last, "smh".contains(unit) else { throw bad }
        let digits = word.dropLast()
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let count = Double(digits), count > 0 else {
            throw bad
        }
        let seconds = count * (unit == "s" ? 1 : unit == "m" ? 60 : 3_600)
        guard seconds <= longest else { throw bad }
        return seconds
    }

    /// A moment as an agent reads it: ISO 8601 with this Mac's own offset,
    /// because the agent compares it with the clock it sees, not with UTC.
    static func leaseMoment(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// The same moment as a person says it: `14:05`, this Mac's time.
    static func leaseClock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

/// Names lease holders from one cycle's sessions and one snapshot's rows.
struct LeaseHolderNamer {
    let sessions: [TrackedAgentSession]
    let shape: ProcessTreeShape
    let rows: [AgentSession]
    /// The registry's word on a Claude Code id or a Codex window's thread
    /// whose holdings have not followed it to its new one yet
    /// (`LiveStopSessionRegistry.isGoingOn`).
    var goingOn: (String) -> Bool = { _ in false }
    /// The rows of the conversations that sleep, and what became of a holder
    /// no process runs: who waits asleep is named by its grey row.
    var unloaded: [UnloadedSession] = []
    var fate: (LeaseHolder) -> LeaseFate = { _ in .gone }

    /// The holder of [lease]: one handed the phone and yet to take it waits
    /// still (`waiting`).
    func holding(_ lease: DeviceLease, process: ProcessIdentity? = nil) -> LeaseHolderView {
        lease.claim ? waiting(lease.holder, process: process) : view(lease.holder, process: process)
    }

    /// One that waits for a phone, or was handed one and has not taken it: a
    /// session asleep waits as any other does, and the window wakes it
    /// (task 480). One that holds a phone is `view`'s, gone when it is.
    func waiting(_ holder: LeaseHolder, process: ProcessIdentity? = nil) -> LeaseHolderView {
        let view = view(holder, process: process)
        guard view.live == false, [.asleep, .unsure].contains(fate(holder)) else { return view }
        let row = LiveHelperDaemon.sleepingRow(of: holder, among: unloaded)
        return LeaseHolderView(
            kind: view.kind, vendor: view.vendor, name: row?.name ?? row?.forgottenName ?? view.name,
            cwd: row?.cwd ?? view.cwd, rowId: row?.id ?? view.rowId, live: true)
    }

    /// A session's row is found through its tracked session; a Codex thread
    /// no tracked session claims is still found by the thread its row shows.
    /// [process], the lease's or the place's, finds the session of that
    /// process first: two rows of one conversation are two processes, and
    /// the panel types the holder's notes into the row named here (the
    /// fifth review of task 179).
    func view(_ holder: LeaseHolder, process: ProcessIdentity? = nil) -> LeaseHolderView {
        guard case let .session(vendor, sessionID) = holder else { return .owner }
        let own = process.flatMap { process in
            sessions.filter { $0.vendor == vendor && $0.ownProcess == process }.min { $0.id < $1.id }
        }
        let tracked = own ?? LiveHelperDaemon.tracked(vendor, sessionID, sessions: sessions, shape: shape)
        let row = tracked.flatMap { session in rows.first { $0.id == session.id } }
            ?? (vendor == .codex
                ? rows.first { $0.vendor == .codex && $0.threadId.map { LiveHelperDaemon.same($0, sessionID) } == true }
                : nil)
        return LeaseHolderView(
            kind: "session",
            vendor: vendor,
            name: row?.name ?? tracked?.name,
            cwd: row?.cwd,
            rowId: row?.id,
            live: LiveHelperDaemon.isLive(
                holder, sessions: sessions, shape: shape, rows: rows, goingOn: goingOn)
        )
    }
}

/// What the phone lease keeps outside the daemon's actor, for the guard.
///
/// The hook bridge asks before each command that touches a phone and waits a
/// second; a sampling cycle holds the actor up to three. So the guard reads
/// the desk (an actor of its own), the phones last listed and the CoreDevice
/// identifiers from here, and the actor only writes them.
final class DeviceLeaseState: @unchecked Sendable {
    private let lock = NSLock()
    private var heldDesk: DeviceLeaseDesk?
    private var heldJournal: DeviceLeaseJournal?
    private var listedPhones: [LeasablePhone]?
    private var listedMoment: Date?
    /// The number of the last listing begun, and of the one `phones` came
    /// from (`beginPhoneListing()`).
    private var listingsBegun = 0
    private var listedNumber = 0
    private var knownTitles: [String: String] = [:]
    /// The keys of the simulators and emulators of this machine, running or
    /// not, and the iPhones on the cable or the network, by the last listing.
    private var virtual: Set<String> = []
    private var attached: Set<String> = []
    /// The iPhones CoreDevice reached when it last answered.
    private var reachedByXcode: Set<String> = []
    private var xcodeSaidAt: Date?
    private var pace = WatchPace()
    /// When `reaches` first found no fresh listing.
    private var unlistedSince: Date?
    private var identifiers: [String: String] = [:]
    private var spelled: [String: Set<String>] = [:]
    private var xcodeAskedAt: Date?
    private var listing = false
    private var listingClosed = false
    private var listingUnderWay: Task<Void, Never>?
    private var recordingTail: Task<Void, Never>?
    private var toolless: Set<String> = []
    private var codexToolless = false
    private var codexFolders: [String: Bool] = [:]
    private var windowIsOpen = false
    private var windowSeenAt = Date.distantPast

    /// How long a window that is gone is waited for: a restart of it takes
    /// that long at most, and so does its coming to a helper that started.
    static let windowPatience: TimeInterval = 120

    /// Whether the window is there to bring a sleeping session back.
    func window(at now: Date) -> LeaseWindow {
        lock.withLock {
            if windowIsOpen { return .open }
            return now.timeIntervalSince(windowSeenAt) < Self.windowPatience ? .away : .closed
        }
    }

    /// The helper starts: the window has yet to come to it.
    func startWatchingWindow(at now: Date) { lock.withLock { windowSeenAt = now } }

    func sawWindow(at now: Date) {
        lock.withLock {
            windowIsOpen = true
            windowSeenAt = now
        }
    }

    func missedWindow() { lock.withLock { windowIsOpen = false } }

    var desk: DeviceLeaseDesk? { lock.withLock { heldDesk } }

    var journal: DeviceLeaseJournal? { lock.withLock { heldJournal } }

    func set(desk: DeviceLeaseDesk?, journal: DeviceLeaseJournal?) {
        lock.withLock {
            heldDesk = desk
            heldJournal = journal
            if desk == nil {
                listedPhones = nil
                listedMoment = nil
            }
        }
    }

    /// The last answer of `leasablePhones()`; nil until the first.
    var phones: [LeasablePhone]? { lock.withLock { listedPhones } }

    /// When that answer was asked for; nil until the first.
    var listedAt: Date? { lock.withLock { listedMoment } }

    /// Keeps `phones` as a listing begun now: a list a case sets by hand.
    func set(phones: [LeasablePhone], at moment: Date) {
        set(phones: phones, at: moment, listing: beginPhoneListing())
    }

    /// The number of a listing about to ask adb and usbmuxd, for
    /// `set(phones:at:listing:)`.
    func beginPhoneListing() -> Int {
        lock.withLock {
            listingsBegun += 1
            return listingsBegun
        }
    }

    /// Keeps what listing `number` found, unless a listing begun after it
    /// has already been kept: listings run side by side (a take, the cycle,
    /// `describe_devices`), and one that asked adb earlier but answered
    /// later would put back a phone already unplugged. Returns whether it
    /// was kept.
    ///
    /// The listing is as old as `moment`, when it began. One that took too
    /// long to be fresh at its end does not begin the wait for a fresh one
    /// anew: `adb` slow each time would hold the queues for good.
    @discardableResult
    func set(phones: [LeasablePhone], at moment: Date, till end: Date? = nil, listing number: Int) -> Bool {
        lock.withLock {
            guard number > listedNumber else { return false }
            listedNumber = number
            listedPhones = phones
            listedMoment = moment
            if (end ?? moment).timeIntervalSince(moment) <= freshness { unlistedSince = nil }
            for phone in phones {
                if let title = phone.title { knownTitles[phone.key] = title }
            }
            return true
        }
    }

    func set(pace: WatchPace) { lock.withLock { self.pace = pace } }

    /// How old a listing may be for the queues to go by it, and no less than
    /// two cycles, which list the phones while anybody waits.
    static let listingFreshness: TimeInterval = 30
    /// How long a fresh listing is waited for: `adb` may hang.
    static let listingPatience: TimeInterval = 60

    private var freshness: TimeInterval { max(Self.listingFreshness, 2 * pace.every) }

    /// Whether the phone of [key] can be used now, by the last listing; nil
    /// while that listing is too old to say, as after a start or a Mac's
    /// sleep: the queue then waits for a new one. After `listingPatience`
    /// the old one says, and with none every phone is taken to be there.
    func reaches(_ key: String, at now: Date) -> Bool? {
        lock.withLock {
            let connected = { self.listedPhones?.first { $0.key == key }?.connected ?? false }
            if let listedMoment, now.timeIntervalSince(listedMoment) <= freshness {
                unlistedSince = nil
                return connected()
            }
            let since = unlistedSince ?? now
            unlistedSince = since
            guard now.timeIntervalSince(since) >= Self.listingPatience else { return nil }
            return listedPhones == nil ? true : connected()
        }
    }

    /// Whether the last listing had the phone of [key] out of reach.
    func isAway(_ key: String) -> Bool {
        lock.withLock { listedPhones.map { !$0.contains { $0.key == key && $0.connected } } ?? false }
    }

    func note(virtual: Set<String>, attached: Set<String>, titles: [String: String]) {
        lock.withLock {
            self.virtual = virtual
            self.attached = attached
            knownTitles.merge(titles) { _, new in new }
        }
    }

    /// Whether [key] is a simulator or an emulator of this machine.
    func isVirtual(_ key: String) -> Bool { lock.withLock { virtual.contains(key) } }

    /// Whether `usbmuxd` last listed the iPhone.
    func isAttached(_ key: String) -> Bool { lock.withLock { attached.contains(key) } }

    /// What CoreDevice said when asked at `moment`, whoever asked: every
    /// iPhone it reaches, in place of what it said before, and the names it
    /// calls each by.
    func note(_ said: CoreDeviceListing, at moment: Date) {
        lock.withLock {
            reachedByXcode = Set(said.facts.filter { $0.value.reach != nil }.keys)
            xcodeSaidAt = moment
        }
        noteCoreDeviceIdentifiers(said.identifiers)
        noteCoreDeviceSpellings(said.spellings)
    }

    var xcodeReach: Set<String> { lock.withLock { reachedByXcode } }

    /// Whether that is as new as a listing the queues go by.
    func xcodeSaidLately(at now: Date) -> Bool {
        lock.withLock { xcodeSaidAt.map { now.timeIntervalSince($0) <= Self.listingFreshness } ?? false }
    }

    /// The name each phone went by when a listing last named it, by the key
    /// its lease is kept under. A phone gone from every list since keeps the
    /// name it had: its lease still stands, and the panel names its row by it.
    var titles: [String: String] { lock.withLock { knownTitles } }

    /// Whether a listing beside the cycle is under way.
    var isListing: Bool { lock.withLock { listing } }

    /// The rows of Claude Code sessions the last cycle saw run no
    /// `saqlume-mcp`: they have no take_device to call. Empty until the
    /// first cycle, so a session not seen yet is one with the tools. See
    /// `LiveHelperDaemon.sessionsWithoutLeaseTools`.
    var sessionsWithoutLeaseTools: Set<String> { lock.withLock { toolless } }

    func set(sessionsWithoutLeaseTools rows: Set<String>) {
        lock.withLock { toolless = rows }
    }

    /// Whether Codex's configuration lists no `saqlume` server of ours, so
    /// that no Codex session has take_device to call. False until the first
    /// cycle reads it. See `LiveHelperDaemon.codexHasLeaseTools(_:)`.
    var codexWithoutLeaseTools: Bool { lock.withLock { codexToolless } }

    /// Whether a Codex session run with [folder] of settings has none: a
    /// folder the helper keeps has a list of its own, any other is judged by
    /// the usual one.
    func codexWithoutLeaseTools(in folder: String?) -> Bool {
        let real = folder.flatMap(AgentFolderRules.real)
        return lock.withLock { real.flatMap { codexFolders[$0] } ?? codexToolless }
    }

    /// Whether any folder of settings of its own is kept for Codex.
    var hasCodexFolders: Bool { lock.withLock { !codexFolders.isEmpty } }

    /// [folders] is by the real path of each kept folder.
    func set(codexWithoutLeaseTools toolless: Bool, folders: [String: Bool] = [:]) {
        lock.withLock {
            codexToolless = toolless
            codexFolders = folders
        }
    }

    /// Runs `body` after the journal records handed over before it, so the
    /// journal gets them in the order the guard let them through, and keeps
    /// the task as the one `settleDeviceLeaseJournal()` waits for.
    ///
    /// Each `body` returns once the store has its records, so a slow store
    /// delays when the records handed over after them reach the snapshot. It
    /// never delays the guard's answer: the guard hands over and returns.
    func chainRecording(_ body: @escaping @Sendable () async -> Void) {
        lock.withLock {
            let previous = recordingTail
            recordingTail = Task {
                await previous?.value
                await body()
            }
        }
    }

    /// The last record handed over, done or not.
    var lastRecording: Task<Void, Never>? { lock.withLock { recordingTail } }

    /// CoreDevice's identifier of each iPhone, by UDID, as `devicectl list
    /// devices` last said. A failed question keeps what the last one said:
    /// an identifier does not change, and a lease guarded by it should not
    /// lose it to one slow answer.
    var coreDeviceIdentifiers: [String: String] { lock.withLock { identifiers } }

    func noteCoreDeviceIdentifiers(_ said: [String: String]) {
        lock.withLock { identifiers.merge(said) { _, new in new } }
    }

    /// The rest of what `devicectl --device` takes for each iPhone, by UDID
    /// (`CoreDeviceListing.spellings`), kept as the identifiers are. A
    /// phone renamed keeps its old name here too: a denial too many is
    /// the cheaper mistake.
    var coreDeviceSpellings: [String: Set<String>] { lock.withLock { spelled } }

    func noteCoreDeviceSpellings(_ said: [String: Set<String>]) {
        lock.withLock { spelled.merge(said) { old, new in old.union(new) } }
    }

    /// Whether the cycle may ask Xcode of a held iPhone now: false within
    /// `interval` of its last question (`LiveHelperDaemon.askXcode(ofHeld:)`).
    func beginXcodeAsk(at now: Date, every interval: TimeInterval) -> Bool {
        lock.withLock {
            if let asked = xcodeAskedAt, now.timeIntervalSince(asked) < interval { return false }
            xcodeAskedAt = now
            return true
        }
    }

    /// Whether a listing beside the cycle may start: false while one runs,
    /// and for good once the sampling stopped (`closeListing()`).
    func beginListing() -> Bool {
        lock.withLock {
            guard !listing, !listingClosed else { return false }
            listing = true
            return true
        }
    }

    func endListing() {
        lock.withLock { listing = false }
    }

    /// The listing just begun, for `closeListing()` to hand to the shutdown.
    func noteListing(_ task: Task<Void, Never>) {
        lock.withLock { listingUnderWay = task }
    }

    /// No listing beside the cycle starts from now on; the one last begun
    /// is returned, for the shutdown to wait for. The last pass of a
    /// shutdown (`LiveHelperDaemon.flushSampling()`) is a sampling cycle
    /// too, and while a lease stood it started a listing that asked Xcode
    /// of the held iPhone after the helper had stopped, for nobody; so did
    /// a listing the cycle had begun just before. The cycle does not await
    /// its listing, and the question came after the shutdown returned.
    func closeListing() -> Task<Void, Never>? {
        lock.withLock {
            listingClosed = true
            return listingUnderWay
        }
    }
}

/// Why a lease route refused. Fixed sentences, apart from the phones named in
/// `which_device` and for a device that cannot be used now, only keys the
/// helper read itself, and the names of the call's own that no phone goes by.
enum DeviceLeaseRefusal: Error, Equatable, Sendable {
    case notInASession
    /// The caller is in a session the helper sees, under no id yet.
    case sessionNotNamed
    /// No phone named, and not exactly one connected.
    case whichDevice([String])
    /// No phone named to give back, and the caller holds several.
    case whichLease([String])
    case badDuration(longest: TimeInterval)
    case noSuchDevice
    /// Of the several the call named, these are no phone's names.
    case noSuchDevices([String])
    /// None of the devices named can be used now, and none is held.
    case outOfReach([String])
    /// The name is of a simulator or an emulator of this machine that does
    /// not run. The code is `no_such_device` still: the window reads it.
    case notRunning(IdleDevices)
    /// Saqlume watches no sessions, so it cannot tell whose a lease is.
    case monitoringOff
    /// A lease route of the owner's window, asked by someone else.
    case ownerOnly
    /// The device's lease is not the one the owner was asked about.
    case leaseChanged
    /// The owner turned the device off and it is not off yet.
    case shuttingDown
}

extension DeviceLeaseRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .notInASession: "not_in_a_session"
        case .sessionNotNamed: "session_not_named"
        case .whichDevice, .whichLease: "which_device"
        case .badDuration: "bad_duration"
        case .noSuchDevice, .noSuchDevices, .notRunning: "no_such_device"
        case .outOfReach: "devices_out_of_reach"
        case .monitoringOff: "monitoring_off"
        case .ownerOnly: "owner_only"
        case .leaseChanged: "lease_changed"
        case .shuttingDown: "device_shutting_down"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .notInASession:
            "Phone leases are for agent sessions, and this caller is in none that saqlume sees."
        case .sessionNotNamed:
            "saqlume sees this session but has not learnt its id yet, as just after the helper "
                + "starts. Ask again after your next tool call: its hook names the session."
        case let .whichDevice(candidates) where candidates.isEmpty:
            "No phone is connected. Name one with `device`: describe_devices lists the phones saqlume knows."
        case let .whichDevice(candidates):
            "Several phones are connected. Name one with `device`: \(candidates.joined(separator: ", "))."
        case let .whichLease(candidates):
            "This session holds several phones. Name one with `device`: \(candidates.joined(separator: ", "))."
        case let .badDuration(longest):
            "A duration is a whole number with s, m or h, like 90m: above zero"
                + (longest.isFinite ? ", and at most \(SettingValues.span(longest))" : "") + "."
        case .noSuchDevice:
            "saqlume knows no phone by that name. describe_devices lists the ones it knows."
        case let .noSuchDevices(names):
            "saqlume knows no phone by the name \(names.joined(separator: ", ")), so nothing was done. "
                + "describe_devices lists the ones it knows."
        case let .outOfReach(keys):
            "None of these can be used now, and nobody holds one: \(keys.joined(separator: ", ")). "
                + "Connect or start one, then call take_device again."
        case let .notRunning(.emulator(avd)):
            "The emulator \(avd) is not running, or has not finished booting. Start it, wait until it "
                + "has booted, then call take_device again."
        case let .notRunning(.simulators(udids)) where udids.count == 1:
            "The simulator \(udids[0]) is shut down. Boot it first, then call take_device again."
        case let .notRunning(.simulators(udids)):
            "Several simulators go by that name, all shut down: \(udids.joined(separator: ", ")). "
                + "Boot one first, then call take_device with its UDID."
        case .monitoringOff:
            "Saqlume's monitoring is off; the owner can turn it on"
        case .ownerOnly:
            "only the owner's window may change a lease by hand"
        case .leaseChanged:
            "the device has another lease than the one asked about"
        case .shuttingDown:
            "the device is being turned off, and its lease ends with it"
        }
    }

    var diagnosticReason: String { routeFailureCode }
}
