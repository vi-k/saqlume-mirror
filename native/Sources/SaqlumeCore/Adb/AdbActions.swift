import Foundation

/// What can stop an action over a device, in words the panel can translate.
///
/// A closed vocabulary rather than a passed-through string: the panel speaks
/// three languages, and a sentence assembled here could only ever be in one.
/// The server's own words ride along inside the cases that carry a string, but
/// they stop at the wire — see the extension below for where they go instead.
enum AdbActionFailure: Error, Equatable, Sendable {
    case noServer
    /// `tcpip` goes down a transport, and a phone already on the network has no
    /// cable to restart.
    case notOnUsb
    /// The server no longer lists the device the press was about.
    case deviceGone
    case tcpipRejected(String)
    /// The phone has no IPv4 address on `wlan0` to connect back to.
    case addressUnknown
    /// Nothing on the network holds that address: `Host is down`, `No route to
    /// host` after a real wait, or adb's own ten seconds running out. The phone
    /// is away, asleep off Wi-Fi, or on another network under another address.
    /// Named since 2026-09-24, when a plain refusal was all the owner was told
    /// about a phone that had simply left.
    case unreachable(String)
    /// Nothing answered at an address that is on none of the Mac's own
    /// networks: the Mac and the phone are apart, whichever of them moved. Met
    /// by the owner on 2026-10-19 with the Mac on an iPhone's hotspot and the
    /// phone on the office Wi-Fi.
    case anotherNetwork(String)
    /// A phone on the cable, moved to TCP mode, that does not answer at its own
    /// Wi-Fi address on the Mac's network. Not a phone that left — the cable is
    /// in the owner's hand — so it is not sent back to the cable for a new
    /// address, which is what `unreachable` would tell him.
    case wifiSilent(String)
    /// The phone answered, at once, and nothing listens on the port —
    /// `Connection refused`. adbd leaves TCP mode when the phone restarts.
    case portClosed(String)
    case refused(String)
    /// Refused by the network policy of macOS rather than by the network: the
    /// server was started in a context that is not allowed onto the local
    /// network. Measured 2026-09-21 — `No route to host` in 15 ms while `ping`
    /// to the same address went through.
    case policyBlocked
    case timedOut
    case malformedAnswer
}

/// Why the panel could not do what it was asked, in one fixed word each.
///
/// The words adb itself said are deliberately **not** here. A route failure's
/// sentence has to be a literal no payload can reach — the rule and the reason
/// are in `IPC/HelperRouteFailure.swift` — and adb's own sentence quotes the
/// address it was handed, which came from the payload. So the code travels, the
/// panel says it in the owner's language, and adb's words go to the system log
/// at `notice`, where an hour later they can still be read.
extension AdbActionFailure: HelperRouteFailure {
    var routeFailureCode: String {
        switch self {
        case .noServer: "adb_no_server"
        case .notOnUsb: "adb_not_on_usb"
        case .deviceGone: "adb_device_gone"
        case .tcpipRejected: "adb_tcpip_rejected"
        case .addressUnknown: "adb_address_unknown"
        case .unreachable: "adb_phone_unreachable"
        case .anotherNetwork: "adb_another_network"
        case .wifiSilent: "adb_wifi_silent"
        case .portClosed: "adb_port_closed"
        case .refused: "adb_refused"
        case .policyBlocked: "adb_policy_blocked"
        case .timedOut: "adb_timed_out"
        case .malformedAnswer: "adb_malformed_answer"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .noServer: "No adb server is running."
        case .notOnUsb: "That device is not on the cable."
        case .deviceGone: "The adb server no longer lists that device."
        case .tcpipRejected: "The phone refused to restart adb in TCP mode."
        case .addressUnknown: "The phone has no IPv4 address on wlan0."
        case .unreachable: "Nothing on the network answers at that address."
        case .anotherNetwork: "The Mac and the phone are on different networks."
        case .wifiSilent: "The phone does not answer at its Wi-Fi address."
        case .portClosed: "The phone is there, but adb on it is not listening."
        case .refused: "The adb server refused."
        case .policyBlocked:
            "macOS keeps this adb server off the local network."
        case .timedOut: "The adb server did not answer in time."
        case .malformedAnswer: "The adb server answered in a way we cannot read."
        }
    }

    /// The words adb said, for the journal rather than for the wire.
    var spokenByAdb: String? {
        switch self {
        case let .refused(words), let .tcpipRejected(words),
             let .unreachable(words), let .anotherNetwork(words),
             let .wifiSilent(words), let .portClosed(words): words
        default: nil
        }
    }

    /// One value per case, so the fixture both sides read can be held to what
    /// this build can actually refuse with. Nothing else uses it.
    static let everyFailureForFixtures: [AdbActionFailure] = [
        .noServer, .notOnUsb, .deviceGone, .tcpipRejected(""), .addressUnknown,
        .unreachable(""), .anotherNetwork(""), .wifiSilent(""), .portClosed(""),
        .refused(""), .policyBlocked,
        .timedOut, .malformedAnswer,
    ]
}

extension AdbLaunchFailure: HelperRouteFailure {
    var routeFailureCode: String {
        switch self {
        case .binaryNotFound: "adb_binary_not_found"
        case .commandFailed: "adb_launch_failed"
        }
    }

    var routeFailureMessage: String {
        switch self {
        case .binaryNotFound: "No adb binary where saqlume looks for one."
        case .commandFailed: "The adb binary could not start a server."
        }
    }

    /// Where it looked, or what the binary said — for the journal.
    var spokenByAdb: String? {
        switch self {
        case let .binaryNotFound(paths): paths.joined(separator: ", ")
        case let .commandFailed(words): words
        }
    }

    /// One value per case, for the fixture. See the note on the other one.
    static let everyFailureForFixtures: [AdbLaunchFailure] = [
        .binaryNotFound([]), .commandFailed(""),
    ]
}

/// A device that answers at an address.
struct AdbConnectedDevice: Equatable, Sendable {
    let serial: String
    let address: String
}

/// Everything the panel can ask to be done to a device.
///
/// Each step has its own deadline, so each opens its own conversation: listing
/// is instant, the phone answers in tens of milliseconds, and `host:connect`
/// can sit for ten seconds — measured 2026-09-21.
struct AdbActions: Sendable {
    /// How long to wait for the phone after the restart, and in what steps.
    ///
    /// `tcpip` restarts adbd, and for a few seconds afterwards the phone is on
    /// neither the cable nor the port. The wait is on a fact rather than on a
    /// guess: the phone is back in the server's list, which is the same moment
    /// it starts listening. The connect keeps a couple of tries of its own as a
    /// backstop.
    private static let waitSteps = 12
    private static let connectAttempts = 3
    private static let betweenAttempts: TimeInterval = 0.5

    private let serverPort: UInt16
    private let connectDeadline: TimeInterval
    private let now: @Sendable () -> Date
    private let pause: @Sendable (TimeInterval) -> Void
    private let localNetworks: (@Sendable () -> [IPv4Network])?

    /// `connectDeadline` is how long `host:connect` may take. Twelve seconds by
    /// the design of 2026-09-21, which counted on adb giving up after ten — and
    /// the server on this machine does not: measured 2026-09-24 against an
    /// address nobody holds, it answered «Operation timed out» after 75.00 s,
    /// the kernel's own limit. So this deadline is the one that ends a press on
    /// a silent address, and it is kept short on purpose: the panel shows the
    /// press as under way for exactly this long.
    ///
    /// `localNetworks` are the Mac's own, asked once an address has not
    /// answered — see `AdbActionFailure.anotherNetwork`. Nothing means they are
    /// not known, and a silent address is then said as before; the helper
    /// hands in `IPv4Network.local`.
    init(
        serverPort: UInt16 = 5037,
        connectDeadline: TimeInterval = 12,
        now: @escaping @Sendable () -> Date = Date.init,
        pause: @escaping @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
        localNetworks: (@Sendable () -> [IPv4Network])? = nil
    ) {
        self.serverPort = serverPort
        self.connectDeadline = connectDeadline
        self.now = now
        self.pause = pause
        self.localNetworks = localNetworks
    }

    /// The version the server answers with, and nothing when none is running.
    func serverVersion() throws -> Int {
        try translating {
            let answer = try conversation(deadline: 1).hostService("host:version")
            guard let version = Int(answer, radix: 16) else {
                throw AdbActionFailure.malformedAnswer
            }
            return version
        }
    }

    func devices() throws -> [AdbDevice] {
        try translating {
            AdbDeviceListing.parse(
                try conversation(deadline: 1).hostService("host:devices-l")
            )
        }
    }

    /// The serial printed on the phone itself, asked of the phone.
    ///
    /// On the network the server has no other name for a device than the
    /// address it answers at, and an address is not an identity: DHCP moves it,
    /// and two phones of one model then read as one row — met by the owner on
    /// 2026-09-22, when two `SM_A556E` stood in the block under the same name.
    /// `ro.serialno` is what the sticker on the back says; it answered in about
    /// a tenth of a second, measured the same day.
    ///
    /// Nothing rather than a word when the phone says something that is not a
    /// serial: a shell can answer an error, and an error under a phone's name
    /// would be worse than no name at all.
    func phoneSerial(onTransport serial: String) throws -> String? {
        let answer = try translating {
            try conversation(deadline: 2)
                .deviceService("shell:getprop ro.serialno", onTransport: serial)
        }
        return Self.serial(in: answer)
    }

    /// What the phone says about itself that the server's list does not: who
    /// made it, the name it goes by and which Android it runs.
    ///
    /// The server's list carries a model, and a model can say nothing to a
    /// person: the owner had «24117RN76O» standing in his block as a phone's
    /// whole name. On 2026-10-14 he asked for the maker on its card, and then
    /// took the name and the version — «берём имя и версию». The maker is
    /// `ro.product.manufacturer`, the maker rather than the brand — Xiaomi
    /// rather than Redmi — because that is what he asked for: «вендора».
    ///
    /// The name is `device_name`, the one under «About phone» that its owner
    /// can change. His Samsung answered «Galaxy A55 5G» there the same day and
    /// nothing for `ro.product.marketname`, which other makers fill with the
    /// name they sell under — so that one stands in when the setting is empty.
    ///
    /// One ask rather than five, because each ask is a connection and a shell
    /// on the phone, and these stand in front of the panel's answer. `getprop`
    /// prints a line even for a property the phone does not have, so the
    /// answers come back in the order they were asked; `settings` goes last,
    /// because it is the one that can answer with more than a line.
    func whatThePhoneSays(onTransport serial: String) throws -> AdbPhoneSays {
        let answer = try translating {
            try conversation(deadline: 2)
                .deviceService(Self.aboutThePhone, onTransport: serial)
        }
        return Self.phoneSays(in: answer)
    }

    /// An emulator is asked the name of its AVD in the same ask: its
    /// `ro.serialno` is no name, the same `EMULATOR36X1X9X0` on both the
    /// owner's AVDs on 2026-11-05, and its port is only where it runs today.
    /// A recent image keeps the name under `ro.boot.qemu`, an API 30 one under
    /// `ro.kernel.qemu`; a phone answers both with an empty line.
    static let aboutThePhone = "shell:" + [
        "getprop ro.product.manufacturer",
        "getprop ro.product.marketname",
        "getprop ro.build.version.release",
        "getprop ro.build.version.sdk",
        "getprop ro.boot.qemu.avd_name",
        "getprop ro.kernel.qemu.avd_name",
        "settings get global device_name",
    ].joined(separator: ";")

    /// Cable to Wi-Fi, in the order the steps have to happen.
    ///
    /// The address is read off the phone every time rather than remembered:
    /// DHCP moves it, and a remembered address belongs to the other button.
    func switchToWifi(serial: String, tcpPort: UInt16) throws -> AdbConnectedDevice {
        let listed = try devices()
        guard let device = listed.first(where: { $0.serial == serial }) else {
            throw AdbActionFailure.deviceGone
        }
        guard device.link == .usb else { throw AdbActionFailure.notOnUsb }

        // The address before the restart, not after it: `tcpip` takes this very
        // transport down, and until the phone comes back there is nothing to
        // ask. Read in the other order, this cost the whole action on
        // 2026-09-21 — the phone moved to Wi-Fi and nothing connected to it.
        let addresses = try translating {
            try conversation(deadline: 5)
                .deviceService("shell:ip -f inet addr show wlan0", onTransport: serial)
        }
        guard let address = Self.firstIPv4(in: addresses) else {
            throw AdbActionFailure.addressUnknown
        }

        try restartInTcpMode(serial: serial, port: tcpPort)
        waitForThePhoneToComeBack(serial: serial)

        let target = "\(address):\(tcpPort)"
        var last = AdbActionFailure.timedOut
        for attempt in 0..<Self.connectAttempts {
            if attempt > 0 { pause(Self.betweenAttempts) }
            do {
                return AdbConnectedDevice(
                    serial: serial,
                    address: try connect(address: target).address
                )
            } catch let failure as AdbActionFailure {
                // Only a refusal from the phone is worth trying again: a closed
                // port is a phone not listening yet. The policy of macOS answers
                // in fifteen milliseconds and would answer the same way all day,
                // and a phone off the network costs the whole deadline per try.
                switch failure {
                case .portClosed, .refused: last = failure
                // The phone is on the cable: silence at its own address on the
                // Mac's network is the network keeping them apart.
                case let .unreachable(words): throw AdbActionFailure.wifiSilent(words)
                default: throw failure
                }
            }
        }
        throw last
    }

    /// The address that already worked once: one service, no cable.
    ///
    /// A silence at an address on none of the Mac's networks is said as the
    /// two being apart. Only after the silence: an address off the Mac's own
    /// subnet may still be routed to, and the office the owner's phones live in
    /// hands out three of them.
    func connect(address: String) throws -> AdbConnectedDevice {
        do {
            return try connectOnce(address: address)
        } catch let AdbActionFailure.unreachable(words) {
            guard let networks = localNetworks?(),
                  !networks.contains(where: { $0.contains(address) }) else {
                throw AdbActionFailure.unreachable(words)
            }
            throw AdbActionFailure.anotherNetwork(words)
        }
    }

    private func connectOnce(address: String) throws -> AdbConnectedDevice {
        let started = now()
        let answer: String
        do {
            answer = try conversation(deadline: connectDeadline)
                .hostService("host:connect:\(address)")
        } catch AdbConversationFailure.answerOverdue {
            // The server took the request at once and waited on the address:
            // the silence is the phone's. Said as what adb itself says, a
            // minute later, about the same address.
            throw AdbActionFailure.unreachable(
                "no answer from '\(address)' before the deadline; adb waits 75 s"
            )
        } catch {
            throw Self.translated(error)
        }
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard spoken.hasPrefix("connected to") || spoken.hasPrefix("already connected to") else {
            throw Self.refusal(spoken, after: now().timeIntervalSince(started))
        }
        return AdbConnectedDevice(serial: address, address: address)
    }

    func disconnect(address: String) throws {
        let answer = try translating {
            try conversation(deadline: 5).hostService("host:disconnect:\(address)")
        }
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard spoken.isEmpty || spoken.hasPrefix("disconnected") else {
            throw AdbActionFailure.refused(spoken)
        }
    }
}

private extension AdbActions {
    /// Restarting adbd on the phone, which ends the transport it was asked
    /// through.
    ///
    /// So the server's report of that ending is the success, not a refusal:
    /// measured 2026-09-21, the live server answered `FAIL closed` and the
    /// first build read it as «the phone said no» — after the phone had already
    /// moved to Wi-Fi. A connection that simply ends mid-answer is the same
    /// event seen from the other side.
    func restartInTcpMode(serial: String, port: UInt16) throws {
        let outcome: Result<String, any Error>
        do {
            outcome = .success(
                try conversation(deadline: 5)
                    .deviceService("tcpip:\(port)", onTransport: serial)
            )
        } catch {
            outcome = .failure(error)
        }

        switch outcome {
        case let .success(answer):
            guard !answer.lowercased().contains("error") else {
                throw AdbActionFailure.tcpipRejected(answer)
            }
        case let .failure(error):
            guard Self.isTheRestartEndingItsOwnTransport(error) else {
                throw Self.translated(error)
            }
        }
    }

    /// Waits until the server lists that phone again, which is when adbd has
    /// finished restarting. A phone that never comes back is not an error here:
    /// the connect that follows says what happened, in its own words.
    func waitForThePhoneToComeBack(serial: String) {
        for _ in 0..<Self.waitSteps {
            pause(Self.betweenAttempts)
            let listed = (try? devices()) ?? []
            if listed.contains(where: { $0.serial == serial }) { return }
        }
    }

    static func isTheRestartEndingItsOwnTransport(_ error: any Error) -> Bool {
        switch error {
        case let AdbConversationFailure.rejected(words):
            words.contains("closed") || words.contains("device offline")
        case AdbConversationFailure.malformed:
            true
        default:
            false
        }
    }

    func conversation(deadline: TimeInterval) -> AdbHostConversation {
        AdbHostConversation(port: serverPort, deadline: deadline)
    }

    /// The conversation's failures said in the vocabulary of an action.
    func translating<Value>(_ work: () throws -> Value) throws -> Value {
        do {
            return try work()
        } catch {
            throw Self.translated(error)
        }
    }

    static func translated(_ error: any Error) -> any Error {
        switch error {
        case AdbConversationFailure.noServer: AdbActionFailure.noServer
        case AdbConversationFailure.deadlineExceeded,
             AdbConversationFailure.answerOverdue: AdbActionFailure.timedOut
        case let AdbConversationFailure.rejected(words): AdbActionFailure.refused(words)
        case is AdbConversationFailure: AdbActionFailure.malformedAnswer
        default: error
        }
    }

    /// What adb's refusal means, read from the `strerror` it ends with.
    ///
    /// `No route to host` that quickly is the policy and not the network. The
    /// threshold is far from both measurements it separates: the refusal took
    /// 15 ms, and an address that truly does not answer holds the connection
    /// for ten seconds.
    ///
    /// The rest are the words of macOS itself, which adb passes on after
    /// «failed to connect to '<address>':». Anything not named here stays a
    /// plain refusal, with its words in the journal.
    static func refusal(_ words: String, after seconds: TimeInterval) -> AdbActionFailure {
        if words.contains("No route to host") {
            return seconds < 0.3 ? .policyBlocked : .unreachable(words)
        }
        if words.contains("Host is down") || words.contains("Operation timed out") {
            return .unreachable(words)
        }
        if words.contains("Connection refused") { return .portClosed(words) }
        return .refused(words)
    }

    /// One word of a plausible length, or nothing.
    ///
    /// A serial is a short run of letters and digits — `RZCXC0LYZ8Y` is eleven
    /// characters — and anything else the shell may have said is not one.
    static func serial(in answer: String) -> String? {
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty, spoken.count <= 64,
              spoken.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }
        return spoken
    }

    /// A short name, or nothing.
    ///
    /// Looser than a serial, because a maker's name can hold a space and a dot
    /// — `HMD Global`. Not so loose as to take a shell's complaint for one:
    /// `/system/bin/sh: getprop: not found` has a slash and a colon, and no
    /// maker does.
    static func maker(in answer: String) -> String? {
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty, spoken.count <= 64,
              spoken.allSatisfy({
                  $0.isLetter || $0.isNumber || " -_.&".contains($0)
              })
        else { return nil }
        return spoken
    }

    /// The answer to `aboutThePhone`, a line per ask in the order asked.
    ///
    /// Split on any line end rather than on `\n`: an older adbd ends its lines
    /// with `\r\n`, and Swift holds that pair as one character, not two.
    static func phoneSays(in answer: String) -> AdbPhoneSays {
        let lines = answer
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map(String.init)
        func line(_ index: Int) -> String { index < lines.count ? lines[index] : "" }
        // The setting is the rest of the answer rather than the seventh line: a
        // `settings` that fails says so over several, and then none of them is
        // a name.
        let setting = lines.dropFirst(6)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return AdbPhoneSays(
            maker: maker(in: line(0)),
            name: (setting.count == 1 ? name(in: setting[0]) : nil) ?? name(in: line(1)),
            release: release(in: line(2)),
            sdk: sdk(in: line(3)),
            avdName: avdName(in: line(4)) ?? avdName(in: line(5))
        )
    }

    /// The name of an emulator's AVD, or nothing: what `avdmanager` lets one
    /// be — Latin letters, numbers, dot, underscore and dash — and no longer
    /// than a name of the panel's other devices.
    static func avdName(in answer: String) -> String? {
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty, spoken.count <= 64,
              spoken.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0))
              })
        else { return nil }
        return spoken
    }

    /// A name a phone goes by, or nothing.
    ///
    /// Looser than a maker, because a person names the phone — «Redmi Note 13
    /// Pro+», «Mum's phone». Still no slash and no colon, which a shell's
    /// complaint has and a name hardly ever does, and not `null`, which is
    /// what `settings` says of a setting nobody made.
    static func name(in answer: String) -> String? {
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty, spoken.count <= 64, spoken != "null",
              spoken.allSatisfy({
                  $0.isLetter || $0.isNumber || " -_.&+'’()".contains($0)
              })
        else { return nil }
        return spoken
    }

    /// `16`, `8.1.0` — or a preview's code name, which is a word.
    static func release(in answer: String) -> String? {
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty, spoken.count <= 16,
              spoken.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." })
        else { return nil }
        return spoken
    }

    /// An API level: a whole number, and a small one.
    static func sdk(in answer: String) -> Int? {
        let spoken = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let level = Int(spoken), (1...999).contains(level) else { return nil }
        return level
    }

    /// `inet 192.168.14.184/23 brd …` — the address without its mask.
    static func firstIPv4(in text: String) -> String? {
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ", omittingEmptySubsequences: true)
            guard let marker = words.firstIndex(of: "inet"),
                  words.index(after: marker) < words.endIndex else { continue }
            let value = words[words.index(after: marker)]
            let address = value.split(separator: "/").first.map(String.init)
            if let address, !address.isEmpty { return address }
        }
        return nil
    }
}
