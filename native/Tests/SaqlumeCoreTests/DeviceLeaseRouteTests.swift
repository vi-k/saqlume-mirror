#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The six routes of the phone lease, from the socket's side: who may ask
/// what, what the answer says, and what the snapshot shows afterwards.
///
/// The phone is one the helper remembers from a press of the owner's, so no
/// case talks to an adb server: the fixture's server is on port 1, where
/// nothing listens.
final class DeviceLeaseRouteTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let sessionA = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5b"
    private static let sessionB = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a5c"
    /// The serial printed on the phone, and the key its lease is kept under.
    private static let phone = "R5CX61HDS1H"
    private static let address = "192.168.1.5:5555"
    /// A second phone, for the guard's cases about which phone a command names.
    private static let phone2 = "R5CX61HDS2J"
    private static let address2 = "192.168.1.6:5555"
    private static let sessionC = "5b2e6f1a-8c3d-4e7f-9a0b-1c2d3e4f5a6b"
    /// An iPhone the helper remembers, and the name CoreDevice gives it.
    private static let udid = "00008110-001A2B3C4D5E6F70"
    private static let coreDeviceIdentifier = "5D3C8F0A-1B2C-4D5E-8F90-A1B2C3D4E5F6"
    /// The iPhone's own name, the one `flutter run -d` and `devicectl
    /// --device` take, apostrophe and space as iOS writes them.
    private static let iPhoneName = "Ivan's iPhone"

    // MARK: - Decoding

    func testEveryLeaseRouteDecodes() throws {
        let read: [(HelperRouteKind, [String: JSONValue], HelperRouteRequest)] = [
            (.takeDevice, [:], .takeDevice(DeviceTakeRequest(device: nil, term: nil, apps: nil, wait: nil))),
            (.takeDevice, [
                "device": .string(Self.address), "for": .string("90m"),
                "apps": .array([.string("com.a"), .string("com.b")]), "wait": .string("10m"),
            ], .takeDevice(DeviceTakeRequest(
                device: Self.address, term: "90m", apps: ["com.a", "com.b"], wait: "10m"
            ))),
            (.takeDevice, ["apps": .array([])], .takeDevice(DeviceTakeRequest(
                device: nil, term: nil, apps: [], wait: nil
            ))),
            (.dropDevice, [:], .dropDevice(device: nil)),
            (.dropDevice, ["device": .string(Self.phone)], .dropDevice(device: Self.phone)),
            (.describeDevices, [:], .describeDevices),
            (.setDeviceLease, ["device": .string(Self.phone)], .setDeviceLease(device: Self.phone)),
            (.dropDeviceLease, ["device": .string(Self.phone)], .dropDeviceLease(device: Self.phone)),
            (.seizeDeviceLease, ["device": .string(Self.phone)], .seizeDeviceLease(device: Self.phone)),
            (.shutDownDevice, ["device": .string("Pixel_9"), "lease": .null],
             .shutDownDevice(device: "Pixel_9", lease: nil)),
            (.shutDownDevice, [
                "device": .string("Pixel_9"), "lease": .string(ProtocolCodec.wireMoment(Self.now)),
            ], .shutDownDevice(device: "Pixel_9", lease: Self.now)),
            (.handOverDeviceLease, ["device": .string(Self.phone), "to": .string("owner")],
             .handOverDeviceLease(device: Self.phone, to: .owner)),
            (.handOverDeviceLease, ["device": .string(Self.phone), "to": .string("queue")],
             .handOverDeviceLease(device: Self.phone, to: .queue)),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
            ], .takeLeaseNotice(
                device: Self.phone, holder: .session(vendor: .claude, sessionID: Self.sessionA), back: nil)),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("codex"), "session_id": .string(Self.sessionB),
                "back": .string("Saqlume: the phone is yours"),
            ], .takeLeaseNotice(
                device: Self.phone, holder: .session(vendor: .codex, sessionID: Self.sessionB),
                back: "Saqlume: the phone is yours")),
            // Task 179: the process the answer named the note for.
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "process": .object(["pid": .number(77), "start_time": .number(5)]),
            ], .takeLeaseNotice(
                device: Self.phone, holder: .session(vendor: .claude, sessionID: Self.sessionA),
                process: ProcessIdentity(pid: 77, startTime: 5, uid: getuid()), back: nil)),
            // Task 468: the window borrows the note of a grant.
            (.grantNoticeTake, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "process": .object(["pid": .number(77), "start_time": .number(5)]),
            ], .grantNoticeTake(
                device: Self.phone, holder: .session(vendor: .claude, sessionID: Self.sessionA),
                process: ProcessIdentity(pid: 77, startTime: 5, uid: getuid()))),
            (.grantNoticeTake, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "again": .bool(true),
            ], .grantNoticeTake(
                device: Self.phone, holder: .session(vendor: .claude, sessionID: Self.sessionA), again: true)),
            (.grantNoticeDone, ["id": .string("claude-ab.notice-1")], .grantNoticeDone(id: "claude-ab.notice-1")),
            (.grantNoticeReturn, ["id": .string("claude-ab.notice-1")], .grantNoticeReturn(id: "claude-ab.notice-1")),
            // Task 642: the owner stopped it.
            (.endSessionWait, [
                "vendor": .string("codex"), "session_id": .string(Self.sessionB),
            ], .endSessionWait(vendor: .codex, sessionID: Self.sessionB)),
            // Task 480: the window ended the session for good.
            (.leaveDeviceQueues, [
                "vendor": .string("codex"), "session_id": .string(Self.sessionB),
            ], .leaveDeviceQueues(holder: .session(vendor: .codex, sessionID: Self.sessionB))),
            (.leaveDeviceQueues, [
                "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "process": .object(["pid": .number(77), "start_time": .number(5)]),
            ], .leaveDeviceQueues(
                holder: .session(vendor: .claude, sessionID: Self.sessionA),
                process: ProcessIdentity(pid: 77, startTime: 5, uid: getuid()))),
            (.checkDeviceCommand, [
                "vendor": .string("claude"),
                "session_id": .string(Self.sessionA),
                "touches": .array([
                    .object([
                        "what": .string("adb install"), "device": .string(Self.address),
                        "package_only": .bool(true), "app": .string("com.a"),
                    ]),
                    .object(["what": .string("flutter run"), "package_only": .bool(false)]),
                    .object([
                        "what": .string("adb shell"), "device": .null,
                        "package_only": .bool(false), "app": .null,
                    ]),
                ]),
            ], .checkDeviceCommand(DeviceCommandCheck(
                vendor: .claude,
                sessionID: Self.sessionA,
                touches: [
                    DeviceCommandTouch(what: "adb install", device: Self.address, packageOnly: true, app: "com.a"),
                    DeviceCommandTouch(what: "flutter run", device: nil, packageOnly: false, app: nil),
                    DeviceCommandTouch(what: "adb shell", device: nil, packageOnly: false, app: nil),
                ]
            ))),
        ]
        for (kind, payload, expected) in read {
            XCTAssertEqual(try HelperRouteRequest.decode(kind: kind, payload: payload), expected, "\(kind)")
            XCTAssertTrue(kind.leavesTheLine, "\(kind)")
            XCTAssertFalse(kind.acceptsUnknownFields, "\(kind)")
        }
    }

    func testAMalformedLeaseRequestIsRefused() {
        let touch: JSONValue = .object(["what": .string("adb shell"), "package_only": .bool(false)])
        let refused: [(HelperRouteKind, [String: JSONValue])] = [
            (.takeDevice, ["extra": .bool(true)]),
            (.takeDevice, ["device": .string("")]),
            (.takeDevice, ["device": .string("R5CX\n61")]),
            (.takeDevice, ["device": .string(" Ivan's iPhone")]),
            (.takeDevice, ["device": .string("Ivan's iPhone ")]),
            (.takeDevice, ["device": .string("Ivan's  iPhone")]),
            (.takeDevice, ["device": .string("Ivan's\tiPhone")]),
            (.takeDevice, ["device": .string("Ivan's\u{A0}iPhone")]),
            (.dropDevice, ["device": .string("a  b")]),
            (.setDeviceLease, ["device": .string(" a")]),
            (.dropDeviceLease, ["device": .string("a\u{2028}b")]),
            (.checkDeviceCommand, [
                "vendor": .string("claude"), "session_id": .string("s"),
                "touches": .array([.object([
                    "what": .string("flutter run"), "device": .string("iPhone  15"), "package_only": .bool(false),
                ])]),
            ]),
            (.takeDevice, ["device": .number(1)]),
            (.takeDevice, ["for": .number(30)]),
            (.takeDevice, ["apps": .string("com.a")]),
            (.takeDevice, ["apps": .array([.string("")])]),
            (.takeDevice, ["apps": .array([.string(String(repeating: "a", count: 201))])]),
            (.takeDevice, ["apps": .array(Array(repeating: .string("com.a"), count: 21))]),
            (.takeDevice, ["apps": .array([.string("com\u{7}a")])]),
            (.dropDevice, ["extra": .bool(true)]),
            (.describeDevices, ["extra": .bool(true)]),
            (.setDeviceLease, [:]),
            (.setDeviceLease, ["device": .string(Self.phone), "extra": .bool(true)]),
            (.dropDeviceLease, [:]),
            (.dropDeviceLease, ["device": .string(Self.phone), "extra": .bool(true)]),
            (.seizeDeviceLease, [:]),
            (.shutDownDevice, ["device": .string(Self.phone)]),
            (.shutDownDevice, ["device": .string(Self.phone), "lease": .string("noon")]),
            (.seizeDeviceLease, ["device": .string(Self.phone), "extra": .bool(true)]),
            (.takeLeaseNotice, ["device": .string(Self.phone), "vendor": .string("claude")]),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("owner"), "session_id": .string(Self.sessionA),
            ]),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string("a b"),
            ]),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "back": .bool(true),
            ]),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "back": .string(String(repeating: "a", count: LeaseNoticeBox.maximumBytes + 1)),
            ]),
            (.takeLeaseNotice, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "extra": .bool(true),
            ]),
            (.grantNoticeTake, ["device": .string(Self.phone), "vendor": .string("claude")]),
            (.grantNoticeTake, [
                "device": .string(Self.phone), "vendor": .string("owner"), "session_id": .string(Self.sessionA),
            ]),
            (.grantNoticeTake, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "extra": .bool(true),
            ]),
            (.grantNoticeTake, [
                "device": .string(Self.phone), "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                "again": .number(1),
            ]),
            (.leaveDeviceQueues, ["vendor": .string("claude")]),
            (.leaveDeviceQueues, ["vendor": .string("owner"), "session_id": .string(Self.sessionA)]),
            (.leaveDeviceQueues, [
                "vendor": .string("claude"), "session_id": .string(Self.sessionA), "extra": .bool(true),
            ]),
            (.grantNoticeDone, [:]),
            (.grantNoticeDone, ["id": .string("../helper.sock")]),
            (.grantNoticeReturn, ["id": .string(".lent-1")]),
            (.grantNoticeReturn, ["id": .string("claude-ab.notice-1"), "extra": .bool(true)]),
            (.handOverDeviceLease, ["device": .string(Self.phone)]),
            (.handOverDeviceLease, ["to": .string("owner")]),
            (.handOverDeviceLease, ["device": .string(Self.phone), "to": .string("session")]),
            (.handOverDeviceLease, ["device": .string(Self.phone), "to": .number(1)]),
            (.handOverDeviceLease, [
                "device": .string(Self.phone), "to": .string("owner"), "extra": .bool(true),
            ]),
            (.checkDeviceCommand, ["vendor": .string("claude"), "session_id": .string("s")]),
            (.checkDeviceCommand, [
                "vendor": .string("cursor"), "session_id": .string("s"), "touches": .array([touch]),
            ]),
            (.checkDeviceCommand, [
                "vendor": .string("claude"), "session_id": .string("../s"), "touches": .array([touch]),
            ]),
            (.checkDeviceCommand, [
                "vendor": .string("claude"), "session_id": .string("s"), "touches": .array([]),
            ]),
            (.checkDeviceCommand, [
                "vendor": .string("claude"), "session_id": .string("s"), "touches": .array([touch]),
                "command": .string("adb shell"),
            ]),
            // The bridge sends what the command does, never the command line.
            (.checkDeviceCommand, [
                "vendor": .string("claude"), "session_id": .string("s"),
                "touches": .array([.object([
                    "what": .string("adb install"), "package_only": .bool(true),
                    "artifact": .string("/Users/owner/app.apk"),
                ])]),
            ]),
            (.checkDeviceCommand, [
                "vendor": .string("claude"), "session_id": .string("s"),
                "touches": .array([.object(["what": .string("adb shell")])]),
            ]),
        ]
        for (kind, payload) in refused {
            XCTAssertThrowsError(try HelperRouteRequest.decode(kind: kind, payload: payload), "\(kind) \(payload)")
        }
    }

    /// An iPhone's own name has spaces in it, and every route that takes a
    /// phone takes it: one check, `LeasablePhone.isPhoneName`, for them all.
    func testEveryPhoneRouteTakesANameWithSingleSpaces() throws {
        for name in [Self.iPhoneName, "iPhone 15", "Ivan\u{2019}s iPhone 15 Pro", Self.address, Self.udid] {
            XCTAssertTrue(LeasablePhone.isPhoneName(name), name)
            XCTAssertEqual(
                try Self.take(["device": .string(name)]),
                .takeDevice(DeviceTakeRequest(device: name, term: nil, apps: nil, wait: nil))
            )
            XCTAssertEqual(
                try HelperRouteRequest.decode(kind: .dropDevice, payload: ["device": .string(name)]),
                .dropDevice(device: name)
            )
            XCTAssertEqual(
                try HelperRouteRequest.decode(kind: .setDeviceLease, payload: ["device": .string(name)]),
                .setDeviceLease(device: name)
            )
            XCTAssertEqual(
                try HelperRouteRequest.decode(kind: .dropDeviceLease, payload: ["device": .string(name)]),
                .dropDeviceLease(device: name)
            )
            XCTAssertEqual(
                try HelperRouteRequest.decode(kind: .checkDeviceCommand, payload: [
                    "vendor": .string("claude"), "session_id": .string(Self.sessionA),
                    "touches": .array([.object([
                        "what": .string("flutter run"), "device": .string(name), "package_only": .bool(false),
                    ])]),
                ]),
                .checkDeviceCommand(DeviceCommandCheck(
                    vendor: .claude, sessionID: Self.sessionA,
                    touches: [Self.touch("flutter run", device: name)]
                ))
            )
        }
        for name in ["", " a", "a ", "a  b", "a\tb", "a\nb", "a\u{A0}b", "a\u{7}b", String(repeating: "a", count: 257)] {
            XCTAssertFalse(LeasablePhone.isPhoneName(name), name.debugDescription)
        }
        XCTAssertTrue(LeasablePhone.isPhoneName(String(repeating: "a", count: 256)))
    }

    /// Codex names the thread a tool call is made for; only the three tools
    /// an agent calls carry it.
    func testOnlyTheAgentsLeaseToolsNameAThread() {
        XCTAssertTrue(HelperRouteKind.takeDevice.namesAThread)
        XCTAssertTrue(HelperRouteKind.dropDevice.namesAThread)
        XCTAssertTrue(HelperRouteKind.describeDevices.namesAThread)
        XCTAssertFalse(HelperRouteKind.setDeviceLease.namesAThread)
        XCTAssertFalse(HelperRouteKind.dropDeviceLease.namesAThread)
        XCTAssertFalse(HelperRouteKind.seizeDeviceLease.namesAThread)
        XCTAssertFalse(HelperRouteKind.handOverDeviceLease.namesAThread)
        XCTAssertFalse(HelperRouteKind.checkDeviceCommand.namesAThread)
    }

    // MARK: - Taking and dropping

    func testAgentTakesAndSnapshotShowsLease() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        let answer = try await running.daemon.handle(
            try Self.take(["device": .string(Self.address), "apps": .array([.string("com.a")])]),
            context: Self.callerA
        )

        XCTAssertEqual(answer.type, "device_take")
        XCTAssertEqual(answer.payload["result"], .string("taken"))
        XCTAssertEqual(answer.payload["device"], .string(Self.phone))
        XCTAssertEqual(answer.payload["apps"], .array([.string("com.a")]))
        XCTAssertNil(answer.payload["holder"], "the caller is told of a holder only when it is not the caller")
        guard case let .string(until)? = answer.payload["until"],
              case let .string(local)? = answer.payload["until_local"] else {
            return XCTFail("the answer says no end: \(answer.payload)")
        }
        let end = try XCTUnwrap(ISO8601DateFormatter().date(from: until))
        XCTAssertEqual(end, Self.now.addingTimeInterval(4 * 3600))
        XCTAssertFalse(until.hasSuffix("Z") && TimeZone.current.secondsFromGMT() != 0)
        XCTAssertNotNil(local.range(of: #"^\d\d:\d\d$"#, options: .regularExpression))

        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeases.first?.device == Self.phone
        }
        XCTAssertTrue(shown, "the snapshot never showed the lease")
        let snapshot = await running.daemon.shared.snapshot()
        let lease = try XCTUnwrap(snapshot?.deviceLeases.first)
        let row = try XCTUnwrap(snapshot?.agents.first { $0.pid == Self.agentA.identity.pid })
        XCTAssertEqual(lease.platform, .android)
        XCTAssertEqual(lease.title, "SM_A556E", "the lease names its phone as the take listed it")
        XCTAssertEqual(lease.until, Self.now.addingTimeInterval(4 * 3600))
        XCTAssertEqual(lease.apps, ["com.a"])
        XCTAssertEqual(lease.waiting, [])
        XCTAssertEqual(lease.holder, LeaseHolderView(
            kind: "session", vendor: .codex, name: "lease-a", cwd: "/private/project",
            rowId: row.id, live: true
        ))
        // And on the wire, by the names the panel reads.
        let wire = try ProtocolCodec.encodeDomain(try XCTUnwrap(snapshot))
        guard case let .array(leases)? = wire["device_leases"],
              case let .object(first)? = leases.first,
              case let .object(holder)? = first["holder"] else {
            return XCTFail("no device_leases on the wire: \(wire.keys.sorted())")
        }
        XCTAssertEqual(first["device"], .string(Self.phone))
        XCTAssertEqual(first["platform"], .string("android"))
        XCTAssertEqual(first["title"], .string("SM_A556E"))
        XCTAssertEqual(holder["kind"], .string("session"))
        XCTAssertEqual(holder["row_id"], .string(row.id))
        XCTAssertEqual(holder["live"], .bool(true))
        await running.runtime.shutdown()
    }

    /// A phone gone from every list keeps the name it had: its lease stands,
    /// and the panel names the lease's row by it (2026-11-18).
    func testLeaseStateKeepsANameOnceListed() {
        let state = DeviceLeaseState()
        state.set(phones: [
            LeasablePhone(key: "SIM", platform: .ios, names: ["SIM"], title: "HisBible bench", connected: true),
            LeasablePhone(key: "NONE", platform: .ios, names: ["NONE"], title: nil, connected: true),
        ], at: Self.now)
        state.set(phones: [], at: Self.now)

        XCTAssertEqual(state.titles, ["SIM": "HisBible bench"])
    }

    /// Two rows carry one conversation: the lease names the row of its own
    /// process, the one the panel types the holder's notes into (the fifth
    /// review of task 179).
    func testTheProcessUnderAnIdIsTheOneRunningThere() {
        func session(_ id: String, pid: Int32) -> TrackedAgentSession {
            TrackedAgentSession(
                id: id, agentSessionID: "conv", vendor: .claude,
                rootIdentity: ProcessIdentity(pid: pid, startTime: 1, uid: 501),
                state: .waitingInput, stateSource: .hook, cwdBasename: "p", lastSeenAt: Self.now)
        }
        let one = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let other = ProcessIdentity(pid: 20, startTime: 1, uid: 501)
        let holder = LeaseHolder.session(vendor: .claude, sessionID: "conv")
        let registry = LiveStopSessionRegistry()

        registry.replace(with: [session("a", pid: 10), session("b", pid: 20)], seen: [one])
        let alone = LiveHelperDaemon.processUnder(holder, in: registry)
        // The id in another case is the same session, as `tracked` finds it
        // (the ninth review of task 179).
        let upper = LiveHelperDaemon.processUnder(.session(vendor: .claude, sessionID: "CONV"), in: registry)
        registry.replace(with: [session("a", pid: 10), session("b", pid: 20)], seen: [one, other])
        let two = LiveHelperDaemon.processUnder(holder, in: registry)

        XCTAssertEqual(alone, one)
        XCTAssertEqual(upper, one)
        XCTAssertNil(two)
        XCTAssertNil(LiveHelperDaemon.processUnder(.session(vendor: .codex, sessionID: "conv"), in: registry))
    }

    /// A Codex window that went on with `/new` still shows the thread it
    /// left, its session under the new one: the process under the old
    /// thread is the window's (the eighth review of task 179).
    func testTheProcessUnderAThreadAWindowKeepsAfterNewIsTheWindows() {
        let window = ProcessIdentity(pid: 10, startTime: 1, uid: 501)
        let session = TrackedAgentSession(
            id: "w", agentSessionID: "t-new", vendor: .codex, rootIdentity: window,
            state: .waitingInput, stateSource: .hook, cwdBasename: "p", lastSeenAt: Self.now)
        let registry = LiveStopSessionRegistry()
        registry.replace(
            with: [session], shape: ProcessTreeShape(rootByThread: ["t-old": window, "t-new": window]),
            seen: [window])

        let old = LiveHelperDaemon.processUnder(.session(vendor: .codex, sessionID: "T-OLD"), in: registry)
        let new = LiveHelperDaemon.processUnder(.session(vendor: .codex, sessionID: "t-new"), in: registry)
        registry.replace(
            with: [session], shape: ProcessTreeShape(rootByThread: ["t-old": window, "t-new": window]), seen: [])
        let gone = LiveHelperDaemon.processUnder(.session(vendor: .codex, sessionID: "t-old"), in: registry)

        XCTAssertEqual(old, window)
        XCTAssertEqual(new, window)
        XCTAssertNil(gone)
    }

    func testALeaseNamesTheRowOfItsProcess() {
        func session(_ id: String, pid: Int32) -> TrackedAgentSession {
            TrackedAgentSession(
                id: id, agentSessionID: "conv", vendor: .claude,
                rootIdentity: ProcessIdentity(pid: pid, startTime: 1, uid: 501),
                state: .waitingInput, stateSource: .hook, cwdBasename: "p", lastSeenAt: Self.now)
        }
        func row(_ id: String, pid: Int32) -> AgentSession {
            AgentSession(id: id, vendor: .claude, state: "waitingInput", cwdBasename: "p", startedAt: Self.now, pid: pid)
        }
        let namer = LeaseHolderNamer(
            sessions: [session("a", pid: 10), session("b", pid: 20)], shape: ProcessTreeShape(),
            rows: [row("a", pid: 10), row("b", pid: 20)])
        let holder = LeaseHolder.session(vendor: .claude, sessionID: "conv")

        let second = namer.view(holder, process: ProcessIdentity(pid: 20, startTime: 1, uid: 501))

        XCTAssertEqual(second.rowId, "b")
        XCTAssertEqual(namer.view(holder).rowId, "a")
    }

    /// The card calls a holder live exactly when the book keeps its phone and
    /// its place: a Codex thread no window shows but a row of its own does,
    /// and one two windows show, which the shape places in neither.
    func testTheCardAndTheBookAgreeOnWhoIsLive() {
        let threadRow = ProcessIdentity(pid: 0, startTime: 1, uid: 501)
        let rowOnly = LeaseHolder.session(vendor: .codex, sessionID: "thread-row")
        let twoWindows = LeaseHolder.session(vendor: .codex, sessionID: "thread-two")
        let gone = LeaseHolder.session(vendor: .codex, sessionID: "thread-gone")
        let shape = ProcessTreeShape(rowByThread: ["thread-row": threadRow])
        let window = AgentSession(
            id: "codex-window", vendor: .codex, state: "working", cwdBasename: "p",
            startedAt: Self.now, pid: 4_242, threadId: "thread-two")
        let namer = LeaseHolderNamer(sessions: [], shape: shape, rows: [window])
        for (holder, live) in [(rowOnly, true), (twoWindows, true), (gone, false)] {
            XCTAssertEqual(namer.view(holder).live, live, "\(holder)")
            XCTAssertEqual(
                LiveHelperDaemon.isLive(
                    holder, sessions: [], shape: shape, rows: [window], goingOn: { _ in false }),
                live, "\(holder)")
        }
        // A Claude Code id handed on this cycle is live for both until it follows.
        let cleared = LeaseHolder.session(vendor: .claude, sessionID: "old-id")
        let moving = LeaseHolderNamer(sessions: [], shape: shape, rows: [], goingOn: { $0 == "old-id" })
        XCTAssertEqual(moving.view(cleared).live, true)
    }

    /// Listings run side by side; one that asked adb before another but
    /// answered after it does not put back what the later one no longer saw.
    func testAnEarlierListingAnsweringLateKeepsTheLaterOne() {
        let state = DeviceLeaseState()
        let early = state.beginPhoneListing()
        let late = state.beginPhoneListing()
        let unplugged = LeasablePhone(
            key: "R5CX", platform: .android, names: ["R5CX"], title: "Galaxy", connected: true)
        let plugged = LeasablePhone(
            key: "R5CY", platform: .android, names: ["R5CY"], title: "Pixel", connected: true)

        XCTAssertTrue(state.set(phones: [plugged], at: Self.now, listing: late))
        XCTAssertFalse(state.set(phones: [unplugged, plugged], at: Self.now, listing: early))
        XCTAssertEqual(state.phones?.map(\.key), ["R5CY"])
        XCTAssertEqual(state.titles, ["R5CY": "Pixel"], "nor the names it heard")
        // A listing begun after both is kept.
        XCTAssertTrue(state.set(phones: [], at: Self.now, listing: state.beginPhoneListing()))
        XCTAssertEqual(state.phones?.count, 0)
    }

    func testCallerOutsideSessionIsRefused() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        for context in [RequestContext(callerIdentity: Self.stranger.identity), .unknown] {
            for request in [
                try Self.take([:]), .dropDevice(device: nil), .describeDevices,
            ] {
                let code = await Self.failureCode {
                    try await running.daemon.handle(request, context: context)
                }
                XCTAssertEqual(code, "not_in_a_session", "\(request.kind) \(context)")
            }
        }
        await running.runtime.shutdown()
    }

    /// A caller in a session whose id the helper has not learnt yet — just
    /// restarted, before the session's hook has named it — is in a session,
    /// and is told to ask again rather than that it is in none
    /// (`2026-11-05-device-lease-report.md`, the live check).
    func testACallerInASessionNotNamedYetIsToldToAskAgain() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        fixture.sessionMetadataByPID[Self.agentC.identity.pid] = AgentSessionMetadata(
            name: "lease-c", reportedState: nil, sessionID: nil)
        let running = try await Self.start(fixture)

        for request in [try Self.take([:]), .dropDevice(device: nil), .describeDevices] {
            do {
                _ = try await running.daemon.handle(request, context: Self.callerC)
                XCTFail("\(request.kind) went")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "session_not_named", "\(request.kind)")
                XCTAssertTrue(failure.routeFailureMessage.contains("again"), failure.routeFailureMessage)
            }
        }
        await running.runtime.shutdown()
    }

    func testAgentCannotUseOwnersRoutes() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        for context in [Self.callerA, Self.callerB, RequestContext(callerIdentity: Self.stranger.identity)] {
            for request: HelperRouteRequest in [
                .setDeviceLease(device: Self.phone), .dropDeviceLease(device: Self.phone),
                .seizeDeviceLease(device: Self.phone),
                .handOverDeviceLease(device: Self.phone, to: .owner),
                .handOverDeviceLease(device: Self.phone, to: .queue),
            ] {
                let code = await Self.failureCode {
                    try await running.daemon.handle(request, context: context)
                }
                XCTAssertEqual(code, "owner_only", "\(request.kind) \(context)")
            }
        }
        // And B's own drop leaves A's lease standing.
        let dropped = try await running.daemon.handle(
            .dropDevice(device: Self.phone), context: Self.callerB
        )
        XCTAssertEqual(dropped.payload["result"], .string("held"))
        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: Self.sessionA))
        await running.runtime.shutdown()
    }

    func testWindowTakesForOwner() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)

        let set = try await running.daemon.handle(.setDeviceLease(device: Self.phone), context: window)
        XCTAssertEqual(set.type, "device_lease_set")
        XCTAssertEqual(set.payload["result"], .string("taken"))

        let held = try await running.daemon.handle(try Self.take([:].merging(
            ["device": .string(Self.phone)], uniquingKeysWith: { $1 }
        )), context: Self.callerA)
        XCTAssertEqual(held.payload["result"], .string("held"))
        XCTAssertEqual(held.payload["holder"], .object(["kind": .string("owner")]))

        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeases.first?.holder.kind == "owner"
        }
        XCTAssertTrue(shown)

        let dropped = try await running.daemon.handle(.dropDeviceLease(device: Self.phone), context: window)
        XCTAssertEqual(dropped.type, "device_lease_dropped")
        XCTAssertEqual(dropped.payload["result"], .string("dropped"))
        XCTAssertEqual(dropped.payload["device"], .string(Self.phone))

        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        // The owner's hand drops any lease, an agent's too.
        _ = try await running.daemon.handle(.dropDeviceLease(device: Self.phone), context: window)
        let left = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(left, [])
        await running.runtime.shutdown()
    }

    /// Every code the owner's two presses can be refused with, made by the
    /// routes themselves, is one the panel has a sentence for: the fixture
    /// it reads them from names each, and nothing else.
    func testEveryOwnerRefusalIsInTheFixture() async throws {
        let fixture = try Self.fixture(emulator: true)
        defer { fixture.remove() }
        let held = HeldShutter()
        fixture.deviceShutter = held.shutter
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        let presses: [HelperRouteRequest] = [
            .setDeviceLease(device: Self.phone), .dropDeviceLease(device: Self.phone),
            .seizeDeviceLease(device: Self.phone), .handOverDeviceLease(device: Self.phone, to: .owner),
        ]
        var produced: Set<String> = []
        func refusal(_ request: HelperRouteRequest, _ context: RequestContext) async {
            let code = await Self.failureCode { try await running.daemon.handle(request, context: context) }
            XCTAssertNotNil(code, "\(request.kind) went through")
            if let code { produced.insert(code) }
        }

        for request in presses { await refusal(request, Self.callerA) }
        await refusal(.setDeviceLease(device: "emulator-5554"), window)
        _ = try await running.daemon.handle(.shutDownDevice(device: Self.avd, lease: nil), context: window)
        await refusal(.dropDeviceLease(device: Self.avd), window)
        held.letGo()
        await running.daemon.stopDeviceLeases()
        for request in presses { await refusal(request, window) }

        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("protocol/fixtures/device-lease-owner-failures.json")
        let payload = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
        let named = try XCTUnwrap((payload as? [String: Any])?["failures"] as? [String])
        XCTAssertEqual(
            Set(named), produced,
            "an owner's lease refusal was added on one side and forgotten on the other"
        )
        XCTAssertEqual(named.count, Set(named).count, "the fixture names one twice")
        await running.runtime.shutdown()
    }

    /// A decision whose row did not reach SQLite stands until the helper
    /// restarts, and the caller is answered what it was, marked
    /// `saved: false`: an agent took the phone, waits for it or let it go,
    /// and the session the owner took it from is told (the lease store
    /// model's `NoBlindAnswer`). Before, a bare `lease_not_saved` told
    /// neither, and the seize left the session's note unwritten.
    func testAnUnsavedDecisionIsAnsweredWithItsOutcome() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await running.daemon.stopDeviceLeases()
        await running.daemon.startDeviceLeases(
            in: RefusingLeaseStore(), journal: try await running.daemon.requireStore().persistence
        )
        let window = RequestContext(callerIdentity: Self.window.identity)
        let box = try await Self.box(running)
        let unsaved = JSONValue.bool(false)

        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertEqual(taken.payload["saved"], unsaved)
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("10m")]), context: Self.callerB)
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        XCTAssertEqual(queued.payload["saved"], unsaved)
        let dropped = try await running.daemon.handle(.dropDevice(device: nil), context: Self.callerA)
        XCTAssertEqual(dropped.payload["result"], .string("dropped"))
        XCTAssertEqual(dropped.payload["device"], .string(Self.phone))
        XCTAssertEqual(dropped.payload["saved"], unsaved)

        // B's claim now, from the queue: the owner takes the phone, and B
        // is told, in the box and through the panel.
        let seized = try await running.daemon.handle(.seizeDeviceLease(device: Self.phone), context: window)
        XCTAssertEqual(seized.payload["saved"], unsaved)
        guard case let .string(notice) = seized.payload["notice"] else { return XCTFail("no notice") }
        XCTAssertEqual(seized.payload["notice_session_id"], .string(Self.sessionB))
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), notice)
        let grants = try await Self.grantBox(running)
        XCTAssertNil(
            grants.read(vendor: .codex, sessionID: Self.sessionB),
            "that the phone is its is not said after it was taken away (task 468)")
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        let leases = await desk.snapshot().leases
        XCTAssertEqual(leases.map(\.holder), [.owner], "the decision stands")
        await running.runtime.shutdown()
    }

    /// A decision that was written carries no `saved`.
    func testASavedDecisionCarriesNoMark() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertNil(taken.payload["saved"])
        await running.runtime.shutdown()
    }

    /// The owner's drop names the phone only when a lease was dropped: the
    /// panel reads a `device` as a lease ended.
    func testTheOwnersDropNamesThePhoneOnlyWhenALeaseWasDropped() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)

        let none = try await running.daemon.handle(.dropDeviceLease(device: Self.phone), context: window)
        XCTAssertEqual(none.type, "device_lease_dropped")
        XCTAssertEqual(none.payload, ["result": .string("dropped")])

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let one = try await running.daemon.handle(.dropDeviceLease(device: Self.address), context: window)
        XCTAssertEqual(one.payload, ["result": .string("dropped"), "device": .string(Self.phone)])
        await running.runtime.shutdown()
    }

    /// A session waits for the phone: its holder can add an hour in all, the
    /// answer says how far, and past it is answered `kept` with the queue
    /// (task 601).
    func testAHolderWithASessionWaitingAddsAnHour() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let mine = try Self.take(["device": .string(Self.phone)])
        for _ in 1...2 {
            let alone = try await running.daemon.handle(mine, context: Self.callerA)
            XCTAssertNil(alone.payload["extend_until"], "nobody waits")
        }
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerB)
        XCTAssertNil(queued.payload["extend_until"], "the holder's, not the waiter's")

        let end = Self.now.addingTimeInterval(DeviceLeaseBook.defaultTerm)
        let limit = end.addingTimeInterval(DeviceLeaseBook.queuedExtension)
        let look = try await running.daemon.handle(mine, context: Self.callerA)
        XCTAssertEqual(look.payload["result"], .string("kept"))
        XCTAssertEqual(look.payload["until"], .string(LiveHelperDaemon.leaseMoment(end)))
        XCTAssertEqual(look.payload["extend_until"], .string(LiveHelperDaemon.leaseMoment(limit)))
        XCTAssertEqual(look.payload["extend_until_local"], .string(LiveHelperDaemon.leaseClock(limit)))

        let more = try Self.take(["device": .string(Self.phone), "for": .string("8h")])
        let longer = try await running.daemon.handle(more, context: Self.callerA)
        XCTAssertEqual(longer.payload["result"], .string("extended"))
        XCTAssertEqual(longer.payload["until"], .string(LiveHelperDaemon.leaseMoment(limit)))
        XCTAssertEqual(longer.payload["extend_until"], longer.payload["until"])

        let again = try await running.daemon.handle(more, context: Self.callerA)
        XCTAssertEqual(again.payload["result"], .string("kept"))
        XCTAssertEqual(again.payload["until"], .string(LiveHelperDaemon.leaseMoment(limit)))
        XCTAssertNil(again.payload["holder"], "the caller holds it")
        guard case let .array(waiting)? = again.payload["waiting"] else {
            return XCTFail("no queue in the answer: \(again.payload)")
        }
        XCTAssertEqual(waiting.count, 1)

        _ = try await running.daemon.handle(
            .handOverDeviceLease(device: Self.address, to: .queue),
            context: RequestContext(callerIdentity: Self.window.identity))
        let asked = try await running.daemon.handle(more, context: Self.callerA)
        XCTAssertNotNil(asked.payload["handover"])
        XCTAssertNil(asked.payload["extend_until"], "the owner asked for it back")
        await running.runtime.shutdown()
    }

    // MARK: - Taking a phone back

    /// «Забрать»: the phone is the owner's now, past the queue, and the
    /// session that held it is told on its next tool call.
    func testTheOwnerSeizesAPhoneASessionHolds() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerB)
        XCTAssertEqual(queued.payload["result"], .string("queued"))

        let held = await running.daemon.deviceLeaseDesk?.snapshot().leases.first?.process
        XCTAssertNotNil(held, "a session's call names its process")
        let seized = try await running.daemon.handle(.seizeDeviceLease(device: Self.address), context: window)

        XCTAssertEqual(seized.type, "device_lease_seized")
        XCTAssertEqual(seized.payload["result"], .string("taken"))
        XCTAssertEqual(seized.payload["device"], .string(Self.phone))
        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .owner)
        XCTAssertEqual(lease?.until, Self.now.addingTimeInterval(DeviceLeaseBook.defaultTerm))
        let box = try await Self.box(running)
        let notice = try XCTUnwrap(box.take(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertTrue(notice.contains(Self.phone), notice)
        XCTAssertTrue(notice.contains("the owner took"), notice)
        XCTAssertEqual(seized.payload["notice"], .string(notice), "the panel types it into the session")
        XCTAssertNil(box.take(vendor: .codex, sessionID: Self.sessionB), "the queue is told nothing")
        XCTAssertEqual(
            seized.payload["notice_process"], held.map(LiveHelperDaemon.processObject),
            "the process the note was left for (task 179)")

        // The owner's own lease seized again tells nobody.
        let again = try await running.daemon.handle(.seizeDeviceLease(device: Self.phone), context: window)
        XCTAssertNil(again.payload["notice"])
        await running.runtime.shutdown()
    }

    /// «Забрать после»: the holder's lease is cut to the grace and it is
    /// asked to finish; when it gives the phone back the owner holds it.
    func testTheOwnerAsksForAPhoneBackAfterAGrace() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        let end = Self.now.addingTimeInterval(DeviceLeaseBook.handoverGrace)

        let answer = try await running.daemon.handle(
            .handOverDeviceLease(device: Self.phone, to: .owner), context: window)

        XCTAssertEqual(answer.type, "device_lease_handover")
        XCTAssertEqual(answer.payload["result"], .string("handing_over"))
        XCTAssertEqual(answer.payload["device"], .string(Self.phone))
        let handover = try XCTUnwrap(answer.payload["handover"])
        XCTAssertEqual(handover, .object([
            "to": .string("owner"),
            "until": .string(LiveHelperDaemon.leaseMoment(end)),
            "until_local": .string(LiveHelperDaemon.leaseClock(end)),
        ]))
        let cut = await running.daemon.deviceLeaseDesk?.snapshot().leases.first?.until
        XCTAssertEqual(cut, end)

        let box = try await Self.box(running)
        let notice = try XCTUnwrap(box.take(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertTrue(notice.contains(Self.phone), notice)
        XCTAssertTrue(notice.contains("drop_device"), notice)
        XCTAssertTrue(notice.contains(LiveHelperDaemon.leaseClock(end)), notice)
        XCTAssertTrue(notice.contains("the owner needs the phone"), notice)
        XCTAssertTrue(notice.hasSuffix("then it passes to the owner by itself."), notice)
        XCTAssertEqual(answer.payload["notice"], .string(notice), "the panel types it into the session")

        // The holder sees it in its own answers too.
        let described = try await running.daemon.handle(.describeDevices, context: Self.callerA)
        guard case let .array(devices)? = described.payload["devices"] else {
            return XCTFail("no devices described: \(described.payload)")
        }
        let mine = devices.compactMap { value -> [String: JSONValue]? in
            if case let .object(entry) = value, entry["device"] == .string(Self.phone) { return entry }
            return nil
        }.first
        guard case let .object(lease)? = mine?["lease"] else {
            return XCTFail("no lease described: \(described.payload)")
        }
        XCTAssertEqual(lease["handover"], handover)
        let extended = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        XCTAssertEqual(extended.payload["result"], .string("extended"))
        XCTAssertEqual(extended.payload["handover"], handover)
        XCTAssertEqual(extended.payload["until"], .string(LiveHelperDaemon.leaseMoment(end)))

        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeases.first?.handover
                == LeaseHandoverEntry(to: .owner, until: end)
        }
        XCTAssertTrue(shown, "the snapshot never showed the hand-over")

        _ = try await running.daemon.handle(.dropDevice(device: Self.phone), context: Self.callerA)
        let after = await running.daemon.deviceLeaseDesk?.snapshot()
        XCTAssertEqual(after?.leases.first?.holder, .owner)
        XCTAssertEqual(after?.handovers, [:])
        await running.runtime.shutdown()
    }

    /// «Отпустить»: after the grace the phone goes to the next in line, who
    /// is told it may claim it.
    func testTheOwnerHandsAPhoneToTheQueueAfterAGrace() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerB)

        let answer = try await running.daemon.handle(
            .handOverDeviceLease(device: Self.phone, to: .queue), context: window)
        XCTAssertEqual(answer.payload["result"], .string("handing_over"))
        let box = try await Self.box(running)
        let notice = try XCTUnwrap(box.take(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertTrue(notice.contains("next in line"), notice)
        // The owner wants nothing back: the phone goes on to the queue. Live
        // 2026-11-06 17:08 the notice said he needed it, and ended in «or is
        // free if nobody waits by itself».
        XCTAssertFalse(notice.contains("needs the phone"), notice)
        XCTAssertTrue(notice.contains("the owner asks you to let the phone"), notice)
        XCTAssertTrue(
            notice.hasSuffix("then it passes by itself to the next in line, or is free if nobody waits."),
            notice)

        _ = try await running.daemon.handle(.dropDevice(device: Self.phone), context: Self.callerA)
        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: Self.sessionB))
        XCTAssertNil(box.take(vendor: .codex, sessionID: Self.sessionB))
        let grants = try await Self.grantBox(running)
        let granted = try XCTUnwrap(grants.take(vendor: .codex, sessionID: Self.sessionB))
        XCTAssertTrue(granted.contains(Self.phone), granted)
        XCTAssertTrue(granted.contains("take_device"), granted)
        await running.runtime.shutdown()
    }

    /// The window types the grant into a session at rest (tasks 45 and 468):
    /// the note is lent to it, and only its word that it was typed lets it go
    /// for good; given back, it waits as it was. Only the claim's own session
    /// has it, and only the window asks.
    func testTheWindowBorrowsTheNoteOfAGrant() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        let box = try await Self.grantBox(running)
        let waiter = LeaseHolder.session(vendor: .codex, sessionID: Self.sessionB)
        let left = try XCTUnwrap(box.read(vendor: .codex, sessionID: Self.sessionB))

        for request: HelperRouteRequest in [
            .grantNoticeTake(device: Self.phone, holder: waiter), .grantNoticeDone(id: "x"),
            .grantNoticeReturn(id: "x"),
        ] {
            let refused = await Self.failureCode {
                try await running.daemon.handle(request, context: Self.callerA)
            }
            XCTAssertNotNil(refused, "a session may not ask for another's note")
        }
        let other = try await Self.borrowGrant(
            running, holder: .session(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertNil(other.note, "not the claim's session")
        XCTAssertFalse(other.lent)

        let first = try await Self.borrowGrant(running)
        let note = try XCTUnwrap(first.note)
        XCTAssertEqual(note.text, left)
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.sessionB), "no command takes a note lent")
        let again = try await Self.borrowGrant(running)
        XCTAssertNil(again.note)
        XCTAssertTrue(again.lent, "asked again before the window's word")

        _ = try await running.daemon.handle(.grantNoticeReturn(id: note.id), context: window)
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), left)
        let second = try await Self.borrowGrant(running)
        XCTAssertEqual(second.note?.text, left)
        _ = try await running.daemon.handle(.grantNoticeDone(id: note.id), context: window)
        await running.daemon.runSamplingCycle()
        let gone = try await Self.borrowGrant(running)
        XCTAssertNil(gone.note, "typed, gone for good")
        XCTAssertFalse(gone.lent)
        await running.runtime.shutdown()
    }

    /// The panel's request for its notes does not hand out a grant's.
    func testTheNoteOfAGrantIsNoneOfThePanels() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)

        let answer = try await running.daemon.handle(
            .takeLeaseNotice(
                device: Self.phone, holder: .session(vendor: .codex, sessionID: Self.sessionB), back: nil),
            context: RequestContext(callerIdentity: Self.window.identity))

        XCTAssertNil(answer.payload["notice"])
        let borrowed = try await Self.borrowGrant(running)
        XCTAssertNotNil(borrowed.note)
        await running.runtime.shutdown()
    }

    /// The window that borrowed the note quit, or its word was lost: past the
    /// loan the note is in the box again; and at once when a helper before
    /// this one lent it.
    func testANoteOfAGrantLentAndForgottenGoesBackByItself() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)
        let box = try await Self.grantBox(running)
        let left = try XCTUnwrap(box.read(vendor: .codex, sessionID: Self.sessionB))
        _ = try await Self.borrowGrant(running)

        await running.daemon.runSamplingCycle()
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.sessionB), "lent a moment ago")
        fixture.clock.advance(by: LiveHelperDaemon.trackerNoteLoan + 1)
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), left)

        XCTAssertNotNil(box.lendNewest(
            vendor: .codex, sessionID: Self.sessionB,
            at: LiveHelperDaemon.nanoseconds(fixture.clock.now()), by: "another") { _ in true })
        await running.daemon.runSamplingCycle()
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), left)
        await running.runtime.shutdown()
    }

    /// The note is found by its phone: left in the other language, with
    /// another end, and an older one about the same phone goes with it.
    func testTheNoteOfAGrantIsFoundByItsPhone() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)
        let box = try await Self.grantBox(running)
        let russian = AgentNotices.grant(device: Self.phone, until: "12:27", in: .ru)
        let elsewhere = AgentNotices.grant(device: "another", until: "12:28", in: .en)
        try box.post(russian, vendor: .codex, sessionID: Self.sessionB)
        try box.post(elsewhere, vendor: .codex, sessionID: Self.sessionB)

        let borrowed = try await Self.borrowGrant(running)

        XCTAssertEqual(borrowed.note?.text, russian, "the newest of the phone")
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), elsewhere)
        await running.runtime.shutdown()
    }

    /// The window names the session's process by its row, whose start it
    /// keeps to the millisecond: the note of that process comes out, and
    /// another process under the same id has none (task 179).
    func testTheWindowBorrowsTheNoteOfAGrantByTheRowsProcess() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)
        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases
        let process = try XCTUnwrap(leases?.first?.process)
        let row = ProcessIdentity(pid: process.pid, startTime: process.startTime + 400, uid: process.uid)
        let other = ProcessIdentity(pid: process.pid + 1000, startTime: process.startTime, uid: process.uid)

        let none = try await Self.borrowGrant(running, process: other)
        let taken = try await Self.borrowGrant(running, process: row)

        XCTAssertNil(none.note, "another process's")
        XCTAssertNotNil(taken.note)
        await running.runtime.shutdown()
    }

    /// The snapshot says a phone was given from the queue till the session
    /// takes it, and the session that took it is not told of it after: the
    /// note goes, waiting or lent, and another phone's stays (task 468).
    func testTakingThePhoneEndsTheClaimAndItsNote() async throws {
        for lent in [false, true] {
            let fixture = try Self.fixture()
            defer { fixture.remove() }
            let running = try await Self.granted(fixture)
            let box = try await Self.grantBox(running)
            let elsewhere = AgentNotices.grant(device: "another", until: "12:28", in: .en)
            try box.post(elsewhere, vendor: .codex, sessionID: Self.sessionB)
            await running.daemon.runSamplingCycle()
            var claim = await running.daemon.shared.snapshot()?.deviceLeases.first?.claim
            XCTAssertEqual(claim, true)
            if lent { _ = try await Self.borrowGrant(running) }

            _ = try await running.daemon.handle(
                try Self.take(["device": .string(Self.phone)]), context: Self.callerB)
            await running.daemon.runSamplingCycle()

            claim = await running.daemon.shared.snapshot()?.deviceLeases.first?.claim
            XCTAssertNil(claim)
            XCTAssertEqual(box.lent(), [])
            XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), elsewhere)
            await running.runtime.shutdown()
        }
    }

    /// A claim that ran out leaves its note: it tells the session the queue
    /// went past it.
    func testAClaimThatRanOutLeavesItsNote() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)
        let box = try await Self.grantBox(running)

        fixture.clock.advance(by: DeviceLeaseBook.claim + 1)
        await running.daemon.runSamplingCycle()

        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(leases, [])
        XCTAssertNotNil(box.read(vendor: .codex, sessionID: Self.sessionB))
        let borrowed = try await Self.borrowGrant(running)
        XCTAssertNil(borrowed.note, "the phone is its no more")
        await running.runtime.shutdown()
    }

    /// Nor is the note lent once the phone is the next one's in the line.
    func testTheNoteOfAGrantIsLentToTheClaimsOwnSessionOnly() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.granted(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerC)
        fixture.clock.advance(by: DeviceLeaseBook.claim + 1)
        await running.daemon.runSamplingCycle()
        let next = LeaseHolder.session(vendor: .claude, sessionID: Self.sessionC)
        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, next)
        XCTAssertEqual(lease?.claim, true)

        let late = try await Self.borrowGrant(running)
        XCTAssertNil(late.note)
        XCTAssertFalse(late.lent)
        let theirs = try await Self.borrowGrant(running, holder: next)
        XCTAssertNotNil(theirs.note)
        await running.runtime.shutdown()
    }

    /// Two sessions go on under new ids in one cycle. Renaming the first
    /// settles the book, and a phone whose lease is over goes to the second
    /// under its former id: the note comes to the new one (task 468).
    func testAGrantMadeWhileTheIdsAreRenamedLeavesItsNoteToTheNewId() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "for": .string("10m")]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerB)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone2)]), context: Self.callerC)
        fixture.clock.advance(by: 601)
        let fresh = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"

        await running.daemon.handTheLeasesToTheirNewSessions(
            [.init(from: Self.sessionC, to: "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d", process: Self.agentC.identity)],
            threadMoves: [.init(from: Self.sessionB, to: fresh, process: Self.agentB.identity)],
            sessions: [], processes: [])

        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases
        let lease = leases?.first { $0.device == Self.phone }
        XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: fresh))
        XCTAssertEqual(lease?.claim, true)
        let box = try await Self.grantBox(running)
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.sessionB))
        XCTAssertNotNil(box.read(vendor: .codex, sessionID: fresh))
        await running.runtime.shutdown()
    }

    /// The owner takes back, or asks for, a phone the session has not read
    /// is its: the owner's word stands alone.
    func testTheOwnersWishTakesTheUnreadGrantAway() async throws {
        for wish: HelperRouteRequest in [
            .handOverDeviceLease(device: Self.phone, to: .owner), .seizeDeviceLease(device: Self.phone),
        ] {
            let fixture = try Self.fixture()
            defer { fixture.remove() }
            let running = try await Self.granted(fixture)

            _ = try await running.daemon.handle(wish, context: RequestContext(callerIdentity: Self.window.identity))

            let grants = try await Self.grantBox(running)
            XCTAssertNil(grants.read(vendor: .codex, sessionID: Self.sessionB))
            let box = try await Self.box(running)
            XCTAssertNotNil(box.read(vendor: .codex, sessionID: Self.sessionB))
            await running.runtime.shutdown()
        }
    }

    /// «Забрать сразу» and «Попросить отдать» (task 48): the panel types the
    /// holder's note, and the same note comes out of the box first.
    func testTheWindowTakesTheHandoverNotesOutOfTheBox() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        let box = try await Self.box(running)
        let holder = LeaseHolder.session(vendor: .codex, sessionID: Self.sessionA)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)

        let asked = try await running.daemon.handle(
            .handOverDeviceLease(device: Self.phone, to: .owner), context: window)
        guard case let .string(handover) = asked.payload["notice"] else { return XCTFail("no notice") }
        XCTAssertEqual(asked.payload["notice_vendor"], .string("codex"))
        XCTAssertEqual(asked.payload["notice_session_id"], .string(Self.sessionA))
        let takenHandover = try await running.daemon.handle(
            .takeLeaseNotice(device: Self.phone, holder: holder, back: nil), context: window)
        XCTAssertEqual(takenHandover.payload["notice"], .string(handover))
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.sessionA))
        _ = try await running.daemon.handle(
            .takeLeaseNotice(device: Self.phone, holder: holder, back: handover), context: window)
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionA), handover)

        let seized = try await running.daemon.handle(.seizeDeviceLease(device: Self.phone), context: window)
        guard case let .string(seize) = seized.payload["notice"] else { return XCTFail("no notice") }
        XCTAssertEqual(seized.payload["notice_vendor"], .string("codex"))
        XCTAssertEqual(seized.payload["notice_session_id"], .string(Self.sessionA))
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionA), handover + "\n\n" + seize)
        let takenSeize = try await running.daemon.handle(
            .takeLeaseNotice(device: Self.phone, holder: holder, back: nil), context: window)
        XCTAssertEqual(takenSeize.payload["notice"], .string(seize))
        // The hand-over the seize ended is no note of the phone now: it stays
        // for the session's next call.
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionA), handover)
        _ = try await running.daemon.handle(
            .takeLeaseNotice(device: Self.phone, holder: holder, back: seize), context: window)
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionA), handover + "\n\n" + seize)
        await running.runtime.shutdown()
    }

    /// The box of the notes of a grant, beside the lease's.
    private static func grantBox(_ running: RunningDaemon) async throws -> LeaseNoticeBox {
        LeaseNoticeBox(
            socketURL: try await running.daemon.requireFoundation().paths.socketURL,
            folder: LeaseNoticeBox.grantFolder)
    }

    /// The phone given from the queue to session B, which has not taken it.
    private static func granted(_ fixture: DaemonFixture) async throws -> RunningDaemon {
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerB)
        _ = try await running.daemon.handle(.dropDevice(device: Self.phone), context: Self.callerA)
        return running
    }

    /// The note of the grant the window borrows for session B, nil for none.
    private static func borrowGrant(
        _ running: RunningDaemon, holder: LeaseHolder = .session(vendor: .codex, sessionID: sessionB),
        process: ProcessIdentity? = nil
    ) async throws -> (note: (id: String, text: String)?, lent: Bool) {
        let answer = try await running.daemon.handle(
            .grantNoticeTake(device: Self.phone, holder: holder, process: process),
            context: RequestContext(callerIdentity: Self.window.identity))
        let lent = answer.payload["lent"] == .bool(true)
        guard case let .object(note)? = answer.payload["notice"], case let .string(id)? = note["id"],
              case let .string(text)? = note["text"]
        else { return (nil, lent) }
        return ((id, text), lent)
    }

    /// The box the guard reads, beside the helper's socket.
    private static func box(_ running: RunningDaemon) async throws -> LeaseNoticeBox {
        LeaseNoticeBox(socketURL: try await running.daemon.requireFoundation().paths.socketURL)
    }

    func testDroppingAPhoneOneWaitsForLeavesTheQueue() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("10m")]),
            context: Self.callerB
        )
        XCTAssertEqual(queued.payload["result"], .string("queued"))

        let left = try await running.daemon.handle(
            .dropDevice(device: Self.phone), context: Self.callerB
        )
        XCTAssertEqual(left.type, "device_drop")
        XCTAssertEqual(left.payload, [
            "result": .string("unqueued"), "device": .string(Self.phone),
        ])
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        let snapshot = await desk.snapshot()
        XCTAssertEqual(snapshot.leases.first?.holder, .session(vendor: .codex, sessionID: Self.sessionA))
        XCTAssertNil(snapshot.queues[Self.phone])

        // Asked again, it waits for nothing and holds nothing: the lease is A's.
        let again = try await running.daemon.handle(
            .dropDevice(device: Self.phone), context: Self.callerB
        )
        XCTAssertEqual(again.payload["result"], .string("held"))
        await running.runtime.shutdown()
    }

    /// Any wait queues alike, a long one too (the owner's word of 2026-12-01,
    /// «бери вариант 3»): the place lasts while the lease ahead of it does and
    /// the claim after it, however long the caller said it would wait.
    func testAnyWaitQueuesAndThePlaceOutlastsTheLease() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "for": .string("24h")]), context: Self.callerA
        )
        for (wait, caller) in [("10s", Self.callerB), ("30h", Self.callerC)] {
            let queued = try await running.daemon.handle(
                try Self.take(["device": .string(Self.phone), "wait": .string(wait)]), context: caller
            )
            XCTAssertEqual(queued.payload["result"], .string("queued"), wait)
        }
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        let snapshot = await desk.snapshot()
        let lease = try XCTUnwrap(snapshot.leases.first)
        let places = try XCTUnwrap(snapshot.queues[Self.phone])
        XCTAssertEqual(places.count, 2)
        for place in places {
            XCTAssertEqual(place.until, lease.until.addingTimeInterval(DeviceLeaseBook.claim))
        }
        await running.runtime.shutdown()
    }

    func testADropNamingNoPhoneKeepsThePlace() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("10m")]),
            context: Self.callerB
        )

        // Left out, the device is a phone B holds, and B holds none: its
        // place in the queue stays.
        let none = try await running.daemon.handle(.dropDevice(device: nil), context: Self.callerB)
        XCTAssertEqual(none.payload, ["result": .string("dropped")])
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        let waiting = await desk.snapshot().queues[Self.phone]
        XCTAssertEqual(waiting?.count, 1)
        await running.runtime.shutdown()
    }

    func testAnotherSessionIsHeldAndMayQueue() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "apps": .array([.string("com.a")])]),
            context: Self.callerA
        )
        let drawn = await running.daemon.shared.snapshot()?.agents.first { $0.pid == Self.agentA.identity.pid }
        let rowA = try XCTUnwrap(drawn)

        let held = try await running.daemon.handle(
            try Self.take(["device": .string(Self.address)]), context: Self.callerB
        )
        XCTAssertEqual(held.payload["result"], .string("held"))
        XCTAssertEqual(held.payload["apps"], .array([.string("com.a")]))
        guard case let .object(holder)? = held.payload["holder"] else {
            return XCTFail("held names no holder: \(held.payload)")
        }
        XCTAssertEqual(holder["kind"], .string("session"))
        XCTAssertEqual(holder["row_id"], .string(rowA.id))
        XCTAssertEqual(holder["name"], .string("lease-a"))
        XCTAssertEqual(holder["live"], .bool(true))

        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("10m")]),
            context: Self.callerB
        )
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        XCTAssertEqual(queued.payload["place"], .number(1))
        guard case let .array(waiting)? = queued.payload["waiting"], waiting.count == 1 else {
            return XCTFail("the queue is not in the answer: \(queued.payload)")
        }

        let described = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        XCTAssertEqual(described.type, "devices")
        guard case let .array(devices)? = described.payload["devices"],
              case let .object(device)? = devices.first(where: {
                  if case let .object(entry) = $0 { return entry["device"] == .string(Self.phone) }
                  return false
              }),
              case let .object(lease)? = device["lease"] else {
            return XCTFail("describe_devices shows no lease: \(described.payload)")
        }
        XCTAssertEqual(device["device"], .string(Self.phone))
        XCTAssertEqual(device["connected"], .bool(false))
        XCTAssertEqual(device["place"], .number(1))
        XCTAssertEqual(lease["yours"], .bool(false))

        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeases.first?.waiting.count == 1
        }
        XCTAssertTrue(shown, "the snapshot never showed the queue")
        await running.runtime.shutdown()
    }

    func testDropWithoutADeviceDropsTheOnlyLease() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        let nothing = try await running.daemon.handle(.dropDevice(device: nil), context: Self.callerA)
        XCTAssertEqual(nothing.type, "device_drop")
        XCTAssertEqual(nothing.payload["result"], .string("dropped"))
        XCTAssertNil(nothing.payload["device"])

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let dropped = try await running.daemon.handle(.dropDevice(device: nil), context: Self.callerA)
        XCTAssertEqual(dropped.payload["result"], .string("dropped"))
        XCTAssertEqual(dropped.payload["device"], .string(Self.phone))
        let left = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(left, [])
        await running.runtime.shutdown()
    }

    func testABadDurationIsRefused() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        for payload: [String: JSONValue] in [
            ["for": .string("0h")], ["for": .string("25h")], ["for": .string("3d")],
            ["for": .string("1.5h")], ["for": .string("h")], ["for": .string("-1h")],
            ["wait": .string("0m")], ["wait": .string("30")], ["for": .string("1441m")],
        ] {
            var named = payload
            named["device"] = .string(Self.phone)
            let code = await Self.failureCode {
                try await running.daemon.handle(try Self.take(named), context: Self.callerA)
            }
            XCTAssertEqual(code, "bad_duration", "\(payload)")
        }
        let longest = try await running.daemon.handle(try Self.take([
            "device": .string(Self.phone), "for": .string("24h"),
        ]), context: Self.callerA)
        XCTAssertEqual(longest.payload["result"], .string("taken"))
        await running.runtime.shutdown()
    }

    /// No phone is connected — the one the helper knows is remembered — so an
    /// unnamed take is a question, and an unknown name is not a phone.
    func testAPhoneMustBeOneTheHelperKnows() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        let unnamed = await Self.failureCode {
            try await running.daemon.handle(try Self.take([:]), context: Self.callerA)
        }
        XCTAssertEqual(unnamed, "which_device")
        let unknown = await Self.failureCode {
            try await running.daemon.handle(
                try Self.take(["device": .string("emulator-5554")]), context: Self.callerA
            )
        }
        XCTAssertEqual(unknown, "no_such_device")
        await running.runtime.shutdown()
    }

    // MARK: - The guard

    func testGuardAllowsHolderDeniesOther() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let shell = Self.touch("adb shell", device: Self.address)

        let mine = try await Self.check(running.daemon, session: Self.sessionA, [shell])
        XCTAssertEqual(mine.type, "device_command_verdict")
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        // A command that names no phone, from a session that holds one, goes.
        let unnamed = try await Self.check(running.daemon, session: Self.sessionA, [Self.touch("flutter run")])
        XCTAssertEqual(unnamed.payload, ["verdict": .string("allow")])

        let other = try await Self.check(running.daemon, session: Self.sessionB, [shell])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.contains(Self.phone), reason)
        XCTAssertTrue(reason.contains("lease-a"), reason)
        XCTAssertTrue(reason.contains("take_device"), reason)
        XCTAssertFalse(reason.contains("lease.py"), reason)
        // Any check, however it is asked, is answered from the routes'
        // context: the guard's caller is the bridge, which is in no session.
        await running.runtime.shutdown()
    }

    /// A conversation `/resume`d in another process goes by the holder's
    /// id: while the holder's process runs, the phone is not the other's,
    /// and its commands to it are refused (task 179, the fourth review).
    func testTheGuardRefusesAnotherProcessUnderTheHoldersId() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let held = await running.daemon.deviceLeaseDesk?.snapshot().leases.first?.process
        let process = try XCTUnwrap(held)
        let resumed = ProcessIdentity(pid: process.pid + 1000, startTime: process.startTime + 1, uid: process.uid)
        let shell = Self.touch("adb shell", device: Self.address)
        func check(_ process: ProcessIdentity) async throws -> HelperRouteResponse {
            try await running.daemon.handle(
                .checkDeviceCommand(
                    DeviceCommandCheck(vendor: .codex, sessionID: Self.sessionA, process: process, touches: [shell])),
                context: RequestContext(callerIdentity: Self.stranger.identity))
        }

        let mine = try await check(process)
        let theirs = try await check(resumed)

        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        XCTAssertEqual(theirs.payload["verdict"], .string("deny"))
        await running.runtime.shutdown()
    }

    /// The bridge names its session's process in the question, and the
    /// helper reads it (task 179).
    func testTheGuardsQuestionCarriesTheSessionsProcess() throws {
        let process = ProcessIdentity(pid: 77, startTime: 5, uid: getuid())
        let request = DeviceGuard.request(
            vendor: .claude, sessionID: Self.sessionA, process: process, touches: [Self.touch("adb shell")])
        let read = try HelperRouteRequest.decode(kind: .checkDeviceCommand, payload: request)
        guard case let .checkDeviceCommand(check) = read else { return XCTFail("\(read)") }
        XCTAssertEqual(check.process, process)
    }

    func testGuardPackageOnlyUnderDeclaredApps() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "apps": .array([.string("com.a")])]),
            context: Self.callerA
        )

        for device in [Self.address, nil] {
            let other = try await Self.check(running.daemon, session: Self.sessionB, [
                Self.touch("adb install", device: device, packageOnly: true, app: "com.b"),
            ])
            XCTAssertEqual(other.payload, ["verdict": .string("allow")], "\(device ?? "unnamed")")

            let same = try await Self.check(running.daemon, session: Self.sessionB, [
                Self.touch("adb install", device: device, packageOnly: true, app: "com.a"),
            ])
            XCTAssertEqual(same.payload["verdict"], .string("deny"))
            XCTAssertTrue(try XCTUnwrap(Self.reason(same)).contains("com.a"))

            let unread = try await Self.check(running.daemon, session: Self.sessionB, [
                Self.touch("adb install", device: device, packageOnly: true, app: nil),
            ])
            XCTAssertEqual(unread.payload["verdict"], .string("deny"))
        }
        await running.runtime.shutdown()
    }

    func testGuardDeniesAPackageWhenTheHolderDeclaredNoApps() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        let install = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: Self.phone, packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(install.payload["verdict"], .string("deny"))
        XCTAssertTrue(try XCTUnwrap(Self.reason(install)).contains("apps"))
        await running.runtime.shutdown()
    }

    func testGuardWithoutLeaseTellsToTake() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        // The phones listed and one connected, so a command naming none goes
        // to it, and the take the denial asks for can be made.
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)

        let shell = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("adb shell")])
        XCTAssertEqual(shell.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(shell))
        XCTAssertTrue(reason.contains("take_device"), reason)
        XCTAssertTrue(reason.contains("adb shell"), reason)
        // Installing onto a phone nobody holds goes: it disturbs no one.
        let install = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: Self.phone, packageOnly: true, app: nil),
        ])
        XCTAssertEqual(install.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// A lease on one phone is no pass to another: the caller holds the
    /// first, and a command naming the second is denied whether someone
    /// else holds it or nobody does. A package touch on the second still
    /// goes under its own holder's declared apps.
    func testGuardWithTwoPhonesJudgesThePhoneNamed() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        let free = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb shell", device: Self.address2),
        ])
        XCTAssertEqual(free.payload["verdict"], .string("deny"))
        let freeReason = try XCTUnwrap(Self.reason(free))
        XCTAssertTrue(freeReason.contains(Self.phone2), freeReason)
        XCTAssertTrue(freeReason.contains("take_device"), freeReason)

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2), "apps": .array([.string("com.b")])]),
            context: Self.callerB
        )
        let held = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb shell", device: Self.phone2),
        ])
        XCTAssertEqual(held.payload["verdict"], .string("deny"))
        let heldReason = try XCTUnwrap(Self.reason(held))
        XCTAssertTrue(heldReason.contains(Self.phone2), heldReason)
        XCTAssertTrue(heldReason.contains("lease-b"), heldReason)

        let otherApp = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb install", device: Self.address2, packageOnly: true, app: "com.a"),
        ])
        XCTAssertEqual(otherApp.payload, ["verdict": .string("allow")])
        let sameApp = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb install", device: Self.address2, packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(sameApp.payload["verdict"], .string("deny"))
        // And A's own phone still goes, in the same command.
        let both = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb shell", device: Self.address),
            Self.touch("adb install", device: Self.phone2, packageOnly: true, app: "com.a"),
        ])
        XCTAssertEqual(both.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// A Claude Code session holds a phone as itself, and the guard knows it
    /// from the vendor the hook names.
    func testGuardKnowsAClaudeHolder() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerC
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .claude, sessionID: Self.sessionC))

        let mine = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        // The same id under another vendor is another session.
        let codex = try await Self.check(running.daemon, vendor: .codex, session: Self.sessionC, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(codex.payload["verdict"], .string("deny"))
        let other = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.contains("lease-c"), reason)
        await running.runtime.shutdown()
    }

    /// `/clear` and `/resume` give the same Claude Code process another
    /// session: the lease and the guard follow it to the new id.
    func testAClaudeLeaseFollowsItsProcessToANewSession() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerC
        )
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()

        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .claude, sessionID: cleared))
        let mine = try await Self.check(running.daemon, vendor: .claude, session: cleared, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        let stored = try await running.daemon.requireStore().persistence.deviceLeaseRecords().compactMap(\.lease)
        XCTAssertEqual(stored.map(\.holder), [.session(vendor: .claude, sessionID: cleared)])
        await running.runtime.shutdown()
    }

    /// The owner asks for the phone back and the holder is told; before its
    /// next call `/clear` gives it another id. The cycle that hands the lease
    /// on hands the note on too: the session's calls name only the new id.
    /// The window, which knew the old one from the answer, takes the note
    /// under the new id all the same, and what the console did not take goes
    /// back there (tool/event_model, world clear).
    func testALeaseNoteFollowsItsHolderToANewSession() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerC
        )
        let asked = try await running.daemon.handle(
            .handOverDeviceLease(device: Self.phone, to: .owner), context: window)
        guard case let .string(notice) = asked.payload["notice"] else { return XCTFail("no notice") }
        let old = LeaseHolder.session(vendor: .claude, sessionID: Self.sessionC)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()

        let box = try await Self.box(running)
        XCTAssertNil(box.take(vendor: .claude, sessionID: Self.sessionC))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: cleared), notice)

        try box.post(notice, vendor: .claude, sessionID: cleared)
        let typed = try await running.daemon.handle(
            .takeLeaseNotice(device: Self.phone, holder: old, back: nil), context: window)
        XCTAssertEqual(typed.payload["notice"], .string(notice))
        XCTAssertNil(box.take(vendor: .claude, sessionID: cleared), "the window took it")
        _ = try await running.daemon.handle(
            .takeLeaseNotice(device: Self.phone, holder: old, back: notice), context: window)
        XCTAssertNil(box.take(vendor: .claude, sessionID: Self.sessionC))
        XCTAssertEqual(box.take(vendor: .claude, sessionID: cleared), notice, "back under the new id")
        await running.runtime.shutdown()
    }

    /// A note of a grant lent to the window while its session `/clear`s goes
    /// along: given back, it waits under the new id, and the window that
    /// still names the old one borrows it there (task 468).
    func testALentNoteOfAGrantFollowsItsSessionToItsNewId() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerC)
        _ = try await running.daemon.handle(.dropDevice(device: Self.phone), context: Self.callerA)
        let old = LeaseHolder.session(vendor: .claude, sessionID: Self.sessionC)
        let borrowed = try await Self.borrowGrant(running, holder: old)
        let note = try XCTUnwrap(borrowed.note)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()

        let still = try await Self.borrowGrant(running, holder: old)
        XCTAssertTrue(still.lent)
        _ = try await running.daemon.handle(.grantNoticeReturn(id: note.id), context: window)
        let box = try await Self.grantBox(running)
        XCTAssertNil(box.read(vendor: .claude, sessionID: Self.sessionC))
        XCTAssertEqual(box.read(vendor: .claude, sessionID: cleared), note.text)
        let again = try await Self.borrowGrant(running, holder: old)
        XCTAssertEqual(again.note?.text, note.text)
        await running.runtime.shutdown()
    }

    /// `/new` and `/resume` give a Codex window another thread: the lease
    /// and the guard follow the window to it (backlog «Аренда теряет
    /// держателя после `/new` в Codex»). Window A is onto Codex's shared
    /// server, as Codex runs since 0.157.1. Until Codex writes the new thread
    /// down the window shows none, and the lease stays where it was; the
    /// first cycle that places the window on it hands the lease over.
    func testACodexLeaseFollowsItsWindowToANewThread() async throws {
        let fixture = try Self.fixture(sharedServer: true)
        defer { fixture.remove() }
        let started = Self.now.addingTimeInterval(-3_000)
        let first = LoadedAgentThread(id: Self.sessionA, cwd: "/private/project", loadedAt: started, name: nil)
        fixture.sessionMetadataNow.set(loaded: [first])
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let taken = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(taken?.holder, .session(vendor: .codex, sessionID: Self.sessionA))

        let fresh = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
        let loadedAt = Self.now.addingTimeInterval(-30)
        fixture.sessionMetadataNow.set(loaded: [
            first, LoadedAgentThread(id: fresh, cwd: nil, loadedAt: loadedAt, name: nil),
        ])
        await running.daemon.runSamplingCycle()
        let unwritten = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(unwritten?.holder, .session(vendor: .codex, sessionID: Self.sessionA),
                       "the window shows no thread yet")

        fixture.sessionMetadataNow.set(loaded: [
            first, LoadedAgentThread(id: fresh, cwd: "/private/project", loadedAt: loadedAt, name: nil),
        ])
        await running.daemon.runSamplingCycle()
        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: fresh))
        let mine = try await Self.check(running.daemon, session: fresh, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        let stored = try await running.daemon.requireStore().persistence.deviceLeaseRecords().compactMap(\.lease)
        XCTAssertEqual(stored.map(\.holder), [.session(vendor: .codex, sessionID: fresh)])
        await running.runtime.shutdown()
    }

    /// A thread the window left while its turn ran keeps its phone: the
    /// window's new thread is refused it, before it is written down and
    /// after, and the old one lets go of it itself (task 450).
    func testACodexLeaseStaysWithAThreadLeftMidTurn() async throws {
        let fixture = try Self.fixture(sharedServer: true)
        defer { fixture.remove() }
        let started = Self.now.addingTimeInterval(-3_000)
        let first = LoadedAgentThread(id: Self.sessionA, cwd: "/private/project", loadedAt: started, name: nil)
        fixture.sessionMetadataNow.set(loaded: [first])
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "UserPromptSubmit", sessionID: Self.sessionA, cwdBasename: "project",
            timestamp: Self.now.addingTimeInterval(-60)
        )), context: .unknown)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        let fresh = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
        let loadedAt = Self.now.addingTimeInterval(-30)
        for cwd in [nil, "/private/project"] {
            fixture.sessionMetadataNow.set(loaded: [
                first, LoadedAgentThread(id: fresh, cwd: cwd, loadedAt: loadedAt, name: nil),
            ])
            await running.daemon.runSamplingCycle()
            await running.daemon.runSamplingCycle()
            let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
            XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: Self.sessionA))
            let theirs = try await Self.check(running.daemon, session: fresh, [
                Self.touch("adb shell", device: Self.phone),
            ])
            XCTAssertEqual(theirs.payload["verdict"], .string("deny"))
            let mine = try await Self.check(running.daemon, session: Self.sessionA, [
                Self.touch("adb shell", device: Self.phone),
            ])
            XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        }
        // The window's own thread now is the new one, and its call is not
        // the holder's, though both threads were the window's.
        let asked = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA.naming(thread: fresh))
        XCTAssertEqual(asked.payload["result"], .string("held"))
        await running.runtime.shutdown()
    }

    /// The helper restarted after Codex wrote the window's new thread down
    /// and before a cycle saw it there: the thread the window last showed
    /// alone is on disk, so the first cycle of the new helper hands the
    /// lease on (world codex_restart of the tracker model, 2026-12-02). The
    /// server still holds the old thread loaded, and the new helper, which
    /// never saw the window on it, gives it a row of its own: the row does
    /// not keep the lease.
    func testACodexLeaseFollowsItsWindowToANewThreadAcrossARestartOfTheHelper() async throws {
        let fixture = try Self.fixture(sharedServer: true)
        defer { fixture.remove() }
        let started = Self.now.addingTimeInterval(-3_000)
        let first = LoadedAgentThread(id: Self.sessionA, cwd: "/private/project", loadedAt: started, name: nil)
        fixture.sessionMetadataNow.set(loaded: [first])
        let before = try await Self.start(fixture)
        _ = try await before.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        // The drain the cycle scheduled, so the window's thread is on disk.
        await before.daemon.drainPersistence()
        await before.runtime.shutdown()

        let fresh = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
        fixture.sessionMetadataNow.set(loaded: [
            first,
            LoadedAgentThread(
                id: fresh, cwd: "/private/project", loadedAt: Self.now.addingTimeInterval(-30), name: nil),
        ])
        let after = try await Self.start(fixture)

        let shape = await after.daemon.sessionRegistry.sessionsAndShape().shape
        XCTAssertNotNil(shape.rowByThread[Self.sessionA], "the old thread is a row of its own")
        let lease = await after.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: fresh))
        let stored = try await after.daemon.requireStore().persistence.deviceLeaseRecords().compactMap(\.lease)
        XCTAssertEqual(stored.map(\.holder), [.session(vendor: .codex, sessionID: fresh)])
        await after.runtime.shutdown()
    }

    /// The helper restarted between `/clear` and the cycle that would have
    /// handed the lease on: the conversation the row last carried is on disk,
    /// so the first cycle of the new helper hands it on (trace `stranded.out`
    /// of the lease model, 2026-11-27).
    func testAClaudeLeaseFollowsItsProcessToANewSessionAcrossARestartOfTheHelper() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let first = try await Self.start(fixture)
        _ = try await first.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerC
        )
        // The drain the cycle scheduled, so the row's conversation is on disk.
        await first.daemon.drainPersistence()
        await first.runtime.shutdown()

        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        let second = try await Self.start(fixture)

        let lease = await second.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .claude, sessionID: cleared))
        let stored = try await second.daemon.requireStore().persistence.deviceLeaseRecords().compactMap(\.lease)
        XCTAssertEqual(stored.map(\.holder), [.session(vendor: .claude, sessionID: cleared)])
        await second.runtime.shutdown()
    }

    /// The queue over a restart of the whole helper (task 467): the waiter
    /// stands where it stood, under the id its `/clear` gave it meanwhile,
    /// asking again takes no second place, and the phone let go is its.
    func testAWaiterKeepsItsPlaceAcrossARestartOfTheHelper() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let first = try await Self.start(fixture)
        _ = try await first.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let wait = try Self.take(["device": .string(Self.phone), "wait": .string("30m")])
        _ = try await first.daemon.handle(wait, context: Self.callerC)
        // The drain the cycle scheduled, so the row's conversation is on disk.
        await first.daemon.drainPersistence()
        await first.runtime.shutdown()

        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        let second = try await Self.start(fixture)
        let waiter = LeaseHolder.session(vendor: .claude, sessionID: cleared)
        let kept = await second.daemon.deviceLeaseDesk?.snapshot().queues[Self.phone]
        XCTAssertEqual(kept?.map(\.holder), [waiter])

        let again = try await second.daemon.handle(wait, context: Self.callerC)
        XCTAssertEqual(again.payload["result"], .string("queued"))
        XCTAssertEqual(again.payload["place"], .number(1))
        let still = await second.daemon.deviceLeaseDesk?.snapshot().queues[Self.phone]
        XCTAssertEqual(still?.map(\.holder), [waiter])

        _ = try await second.daemon.deviceLeaseDesk?.drop(device: Self.phone, by: nil)
        let given = await second.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(given?.holder, waiter)
        await second.runtime.shutdown()
    }

    /// A waiter's `/clear`: a call to the desk inside the cycle, after the
    /// sessions name the new id and before the place follows it, does not
    /// throw the waiter out as gone (trace `place.out` of the lease model,
    /// 2026-11-27).
    func testAClaudeWaiterKeepsItsPlaceThroughTheCycleThatRenamesIt() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerC
        )
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)

        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async {
                gate.entered.wait()
                listing.resume()
            }
        }
        let named = { registry.sessionsAndShape().sessions.contains { $0.agentSessionID == cleared } }
        for _ in 0..<400 where !named() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(named())
        let found = await running.daemon.deviceLeaseDesk
        let desk = try XCTUnwrap(found)
        // Nothing to drop: the call only settles the book, as any call does.
        _ = try await desk.drop(device: Self.phone2, by: nil)
        gate.open.signal()
        await cycle.value

        let queue = await desk.snapshot().queues[Self.phone]
        XCTAssertEqual(queue?.map(\.holder), [.session(vendor: .claude, sessionID: cleared)])
        // Handed on, the old id is gone like any other.
        XCTAssertFalse(LiveHelperDaemon.isLive(.session(vendor: .claude, sessionID: Self.sessionC), in: registry))
        XCTAssertTrue(LiveHelperDaemon.isLive(.session(vendor: .claude, sessionID: cleared), in: registry))
        await running.runtime.shutdown()
    }

    /// The desk remembers that C's old id went on to its new one, so a call
    /// named by the old id still on its way lands under the new. Once
    /// another process `/resume`s the old conversation, the old id is a
    /// session of its own again and holds for itself.
    func testAnIdHandedOnAndResumedElsewhereHoldsForItself() async throws {
        let fixture = try Self.fixture(secondClaude: true)
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()
        let found = await running.daemon.deviceLeaseDesk
        let desk = try XCTUnwrap(found)
        let handedOn = await desk.current(
            .session(vendor: .claude, sessionID: Self.sessionC), process: Self.agentC.identity)
        XCTAssertEqual(handedOn, .session(vendor: .claude, sessionID: cleared))
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-d", reportedState: nil, sessionID: Self.sessionC),
            pid: Self.agentD.identity.pid)
        await running.daemon.runSamplingCycle()

        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerD
        )

        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertNil(taken.payload["holder"])
        let lease = await desk.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .claude, sessionID: Self.sessionC))
        await running.runtime.shutdown()
    }

    /// A cycle in which the process names no session between the two does
    /// not lose the session it held under.
    func testAClaudeLeaseFollowsItsProcessAcrossACycleWithoutASession() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerC
        )
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: nil),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()
        let resumed = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: resumed),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()

        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .claude, sessionID: resumed))
        await running.runtime.shutdown()
    }

    /// The phone is given to a waiter that `/clear`ed, under its former id,
    /// inside the cycle that renames it: the note comes to the new id all the
    /// same (task 468).
    func testAGrantToAFormerIdInsideTheCycleLeavesItsNoteToTheNewOne() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerC)
        let cleared = "9d1c0e2b-7a6f-4b3e-8d2c-1f0e9a8b7c6d"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: cleared),
            pid: Self.agentC.identity.pid)
        let registry = await running.daemon.sessionRegistry
        let gate = fixture.claudeJobs.holdNextListing()
        let cycle = Task { await running.daemon.runSamplingCycle() }
        await withCheckedContinuation { listing in
            DispatchQueue.global().async {
                gate.entered.wait()
                listing.resume()
            }
        }
        let named = { registry.sessionsAndShape().sessions.contains { $0.agentSessionID == cleared } }
        for _ in 0..<400 where !named() { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(named())
        let found = await running.daemon.deviceLeaseDesk
        let desk = try XCTUnwrap(found)
        let owner = await desk.snapshot().leases.first?.holder
        _ = try await desk.drop(device: Self.phone, by: owner)
        gate.open.signal()
        await cycle.value

        let lease = await desk.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .claude, sessionID: cleared))
        XCTAssertEqual(lease?.claim, true)
        let box = try await Self.grantBox(running)
        XCTAssertNil(box.read(vendor: .claude, sessionID: Self.sessionC))
        XCTAssertNotNil(box.read(vendor: .claude, sessionID: cleared))
        await running.runtime.shutdown()
    }

    /// Two `/clear` before a cycle has seen the first: the process's calls in
    /// between are under the id the last cycle saw, so the id between the two
    /// never holds or waits for anything, and the cycle that sees the last id
    /// hands everything from the first straight to it.
    func testTwoClearsBeforeACycleHandTheLeaseAndThePlaceToTheLastId() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2)]), context: Self.callerC
        )
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerC
        )
        XCTAssertEqual(queued.payload["result"], .string("queued"))

        let between = "3c4d5e6f-7a8b-4c9d-8e0f-1a2b3c4d5e6f"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: between),
            pid: Self.agentC.identity.pid)
        let extended = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2)]), context: Self.callerC
        )
        XCTAssertEqual(extended.payload["result"], .string("extended"))
        let waiting = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "wait": .string("30m")]), context: Self.callerC
        )
        XCTAssertEqual(waiting.payload["result"], .string("queued"))
        let last = "4d5e6f7a-8b9c-4d0e-9f1a-2b3c4d5e6f7a"
        fixture.sessionMetadataNow.set(
            AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: last),
            pid: Self.agentC.identity.pid)
        await running.daemon.runSamplingCycle()

        let found = await running.daemon.deviceLeaseDesk?.snapshot()
        let snapshot = try XCTUnwrap(found)
        let lastID = LeaseHolder.session(vendor: .claude, sessionID: last)
        XCTAssertEqual(snapshot.leases.first { $0.device == Self.phone2 }?.holder, lastID)
        XCTAssertEqual(snapshot.queues[Self.phone]?.map(\.holder), [lastID])
        let named = snapshot.leases.map(\.holder) + snapshot.queues.values.flatMap { $0.map(\.holder) }
        XCTAssertFalse(named.contains(.session(vendor: .claude, sessionID: between)))
        XCTAssertFalse(named.contains(.session(vendor: .claude, sessionID: Self.sessionC)))
        await running.runtime.shutdown()
    }

    /// A Claude Code session that runs no `saqlume-mcp` has no take_device to
    /// call: a phone nobody holds is its to use without a lease, and the
    /// same session with the tools is told to take it.
    func testAClaudeSessionWithoutTheLeaseToolsGoesOnAFreePhone() async throws {
        for tools in [false, true] {
            let fixture = try Self.fixture(claudeTools: tools)
            defer { fixture.remove() }
            let running = try await Self.start(fixture)
            _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
            await Self.listingSettled(running)
            Self.connect(running, Self.phone)

            let named = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [
                Self.touch("adb shell", device: Self.phone),
            ])
            let unnamed = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [
                Self.touch("flutter run"),
            ])
            if tools {
                XCTAssertEqual(named.payload["verdict"], .string("deny"))
                XCTAssertTrue(Self.reason(named)?.contains("take_device") == true, "\(named.payload)")
                XCTAssertEqual(unnamed.payload["verdict"], .string("deny"))
            } else {
                XCTAssertEqual(named.payload, ["verdict": .string("allow")])
                XCTAssertEqual(unnamed.payload, ["verdict": .string("allow")])
            }
            await running.runtime.shutdown()
        }
    }

    /// A phone someone else holds stays closed to it, and the denial asks it
    /// for nothing it cannot do: no take_device, no queue, no describe_devices.
    func testAClaudeSessionWithoutTheLeaseToolsIsSentToTheOwner() async throws {
        let fixture = try Self.fixture(claudeTools: false)
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        await Self.listingSettled(running)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)

        let touches = [
            Self.touch("adb shell", device: Self.phone),
            Self.touch("adb install", device: Self.phone, packageOnly: true, app: nil),
            Self.touch("adb shell"),
            Self.touch("adb shell", device: DeviceCommandParser.unreadablePhone),
            Self.touch("adb install", device: "r5cx", packageOnly: true, app: nil),
        ]
        for touch in touches {
            let answer = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [touch])
            XCTAssertEqual(answer.payload["verdict"], .string("deny"), "\(touch)")
            let reason = try XCTUnwrap(Self.reason(answer))
            XCTAssertFalse(reason.contains("take_device"), reason)
            XCTAssertFalse(reason.contains("describe_devices"), reason)
            XCTAssertFalse(reason.contains("queue"), reason)
        }
        let heldAnswer = try await Self.check(
            running.daemon, vendor: .claude, session: Self.sessionC,
            [Self.touch("adb shell", device: Self.phone)]
        )
        let held = try XCTUnwrap(Self.reason(heldAnswer))
        XCTAssertTrue(held.contains("lease-a"), held)
        XCTAssertTrue(held.contains("tell the owner"), held)
        await running.runtime.shutdown()
    }

    /// Codex starts the servers its configuration lists for every
    /// conversation: with no `saqlume` server of ours there, a Codex session
    /// has no take_device, and the guard answers it as a Claude session
    /// without the tools — a free phone is its to use, a held one sends it to
    /// the owner. Back in the configuration, the server gives the tools back.
    func testACodexSessionWithoutTheServerInItsConfigurationIsSentToTheOwner() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        fixture.hookEditor.seed(codexServer: .missing)
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        await Self.listingSettled(running)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerC
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        Self.connect(running, Self.phone2)

        let held = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(held.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(held))
        XCTAssertFalse(reason.contains("take_device"), reason)
        XCTAssertTrue(reason.contains("lease-c"), reason)
        XCTAssertTrue(reason.contains("tell the owner"), reason)
        let free = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: Self.phone2),
        ])
        XCTAssertEqual(free.payload, ["verdict": .string("allow")])

        for state in [MCPServerState.conflict, .installed] {
            fixture.hookEditor.seed(codexServer: state)
            await running.daemon.runSamplingCycle()
            let again = try await Self.check(running.daemon, session: Self.sessionB, [
                Self.touch("adb shell", device: Self.phone2),
            ])
            if state == .installed {
                XCTAssertEqual(again.payload["verdict"], .string("deny"))
                XCTAssertTrue(Self.reason(again)?.contains("take_device") == true, "\(again.payload)")
            } else {
                XCTAssertEqual(again.payload, ["verdict": .string("allow")], "\(state)")
            }
        }
        await running.runtime.shutdown()
    }

    /// Codex run with a folder of settings of its own reads its servers from
    /// there (task 590): the usual list says nothing of what that session can
    /// call, either way.
    func testACodexSessionIsJudgedByTheServersOfItsOwnFolder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("codex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        fixture.argumentReader = FolderArguments(folders: [Self.agentB.identity.pid: folder.path])
        let running = try await Self.start(fixture)
        await running.daemon.runSamplingCycle()
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        func verdict() async throws -> JSONValue? {
            try await Self.check(running.daemon, session: Self.sessionB, [
                Self.touch("adb shell", device: Self.phone),
            ]).payload["verdict"]
        }

        let without = try await verdict()
        XCTAssertEqual(without, .string("allow"), "its folder lists no server, whatever the usual one does")

        fixture.hookEditor.seed(codexServer: .missing)
        let loaded = await running.daemon.foundation?.hookManager.mcpURL
        try HookConfigurationEditor(folder: folder, of: .codex)
            .installServer(vendor: .codex, serverURL: try XCTUnwrap(loaded))
        await running.daemon.runSamplingCycle()
        let with = try await verdict()
        XCTAssertEqual(with, .string("deny"), "its folder lists the server, though the usual one does not")
        await running.runtime.shutdown()
    }

    /// The bridge waits a second; a sampling cycle can take three. The guard
    /// answers while a cycle's process scan is held open. The scan used to
    /// hold the daemon's actor; since it runs off the actor (`232d3647`) the
    /// case keeps the time the guard answers in, not the actor's state.
    func testGuardAnswersWhileACycleIsUnderWay() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let gate = fixture.processProvider.holdNextScan()
        let daemon = running.daemon
        let cycle = Task { await daemon.runSamplingCycle() }
        await withCheckedContinuation { scanning in
            DispatchQueue.global().async {
                gate.entered.wait()
                scanning.resume()
            }
        }
        // A guard that waits for the actor is let through late rather than
        // left hanging, so that it fails on the time below.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { gate.open.signal() }

        let asked = ContinuousClock.now
        let mine = try await Self.check(daemon, session: Self.sessionA, [
            Self.touch("adb shell", device: Self.address),
        ])
        let other = try await Self.check(daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: Self.address),
        ])
        let waited = ContinuousClock.now - asked
        gate.open.signal()
        await cycle.value

        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        XCTAssertLessThan(waited, .milliseconds(300))
        await running.runtime.shutdown()
    }

    /// An iPhone's lease is kept by its UDID, and an agent may copy the
    /// CoreDevice identifier `devicectl` prints instead: the guard knows both,
    /// from the devices block's own question to Xcode.
    func testGuardFindsAnIphoneByItsCoreDeviceIdentifier() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        running.daemon.deviceLeaseState.noteCoreDeviceIdentifiers([Self.udid: Self.coreDeviceIdentifier])
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.udid)]), context: Self.callerA
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertEqual(taken.payload["device"], .string(Self.udid))

        let install = Self.touch("devicectl device install app", device: Self.coreDeviceIdentifier)
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [install])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        let other = try await Self.check(running.daemon, session: Self.sessionB, [install])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.contains(Self.udid), reason)

        // A take by the identifier means the same phone.
        let again = try await running.daemon.handle(
            try Self.take(["device": .string(Self.coreDeviceIdentifier)]), context: Self.callerA
        )
        XCTAssertEqual(again.payload["result"], .string("extended"))
        XCTAssertEqual(again.payload["device"], .string(Self.udid))
        await running.runtime.shutdown()
    }

    /// The guard's denial is said in the window's language, as the notices
    /// to sessions are: the backlog's «Отказы сторожа телефонов агентам —
    /// по-английски», after the owner's word of 2026-11-20. The command and
    /// the phone are quoted as they are.
    func testTheGuardRefusesInTheWindowsLanguage() async throws {
        let fixture = try Self.fixture(language: .ru)
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))

        let other = try await Self.check(
            running.daemon, session: Self.sessionB, [Self.touch("adb shell", device: Self.phone)]
        )
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.hasPrefix("`adb shell`: телефон \(Self.phone) до "), reason)
        XCTAssertTrue(reason.contains("держит сессия \"lease-a\""), reason)
        XCTAssertEqual(WritingScript.dominant(in: reason), "Cyrillic", reason)
        await running.runtime.shutdown()
    }

    /// An agent says `flutter run -d "Ivan's iPhone"` of the iPhone its lease
    /// was taken by UDID: the guard finds the phone by its own name, lets
    /// the holder through and stops everyone else.
    func testGuardFindsAnIphoneByItsOwnName() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.udid)]), context: Self.callerA
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertEqual(taken.payload["device"], .string(Self.udid))

        let run = Self.touch("flutter run", device: Self.iPhoneName)
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [run])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        let other = try await Self.check(running.daemon, session: Self.sessionB, [run])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.contains(Self.udid), reason)
        XCTAssertTrue(reason.contains("is held by"), reason)

        // A take by the name means the same phone.
        let again = try await running.daemon.handle(
            try Self.take(["device": .string(Self.iPhoneName)]), context: Self.callerA
        )
        XCTAssertEqual(again.payload["result"], .string("extended"))
        XCTAssertEqual(again.payload["device"], .string(Self.udid))
        await running.runtime.shutdown()
    }

    /// Two iPhones called the same are both left unnamed by it: one name
    /// that could mean either must not be judged against one phone's lease.
    func testAnIphoneNameTwoPhonesShareNamesNeither() {
        let phones = LiveHelperDaemon.namedByTitle([
            LeasablePhone(key: "A", platform: .ios, names: ["A"], title: "iPhone", connected: true),
            LeasablePhone(key: "B", platform: .ios, names: ["B"], title: "iPhone", connected: true),
            LeasablePhone(key: "C", platform: .ios, names: ["C"], title: Self.iPhoneName, connected: true),
            LeasablePhone(key: "D", platform: .ios, names: ["D"], title: "a  b", connected: true),
            LeasablePhone(key: "E", platform: .ios, names: ["E"], title: nil, connected: true),
        ])
        XCTAssertEqual(phones.map(\.names), [["A"], ["B"], ["C", Self.iPhoneName], ["D"], ["E"]])
    }

    /// The re-review's case: an iPhone its owner called `unreadable-phone`
    /// would make the bridge's placeholder a real phone, and a holder of it
    /// would pass every command whose phone could not be read, the overflow
    /// of a long line among them. The placeholder names no phone.
    func testThePlaceholderPhoneIsNoPhone() async throws {
        let placeholder = DeviceCommandParser.unreadablePhone
        XCTAssertEqual(
            LiveHelperDaemon.namedByTitle([
                LeasablePhone(key: "A", platform: .ios, names: ["A"], title: placeholder, connected: true),
            ]).map(\.names),
            [["A"]]
        )

        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let other = "00008110-001A2B3C4D5E6F71"
        try await running.daemon.requireStore().persistence.rememberIosDevice(RememberedIosDevice(
            udid: other,
            details: IosDeviceDetails(name: placeholder, model: "iPhone 15", systemVersion: "26.1"),
            rememberedAt: Self.now
        ))
        let taken = try await running.daemon.handle(try Self.take(["device": .string(other)]), context: Self.callerA)
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertEqual(taken.payload["device"], .string(other))

        for touch in [
            Self.touch("adb shell", device: placeholder),
            Self.touch(DeviceCommandParser.overflowPhrase, device: placeholder),
        ] {
            let answer = try await Self.check(running.daemon, session: Self.sessionA, [touch])
            XCTAssertEqual(answer.payload["verdict"], .string("deny"), touch.what)
            XCTAssertEqual(Self.reason(answer), Self.unreadableReason(touch.what))
        }
        // The phone itself, by its UDID, is still its holder's.
        let byUDID = try await Self.check(
            running.daemon, session: Self.sessionA, [Self.touch("flutter run", device: other)]
        )
        XCTAssertEqual(byUDID.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// The re-review's fail-open: `adb -s "$S" install x.apk` reached the
    /// helper on the placeholder and was checked against no lease, so it went
    /// even onto a held phone with the holder's own app. Now it is checked
    /// against every lease someone else holds, as a touch naming no phone is.
    func testAnInstallOnThePlaceholderIsCheckedAgainstEveryLease() async throws {
        let placeholder = DeviceCommandParser.unreadablePhone
        func install(_ app: String?) -> DeviceCommandTouch {
            Self.touch("adb install", device: placeholder, packageOnly: true, app: app)
        }
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        // No lease stands: an install disturbs no one, whatever its app.
        for app in ["com.a", "com.b", nil] {
            let free = try await Self.check(running.daemon, session: Self.sessionB, [install(app)])
            XCTAssertEqual(free.payload, ["verdict": .string("allow")], app ?? "no app")
        }
        // Anything else on the placeholder needs a phone named, as before,
        // lease or no lease.
        let shell = try await Self.check(
            running.daemon, session: Self.sessionB, [Self.touch("adb shell", device: placeholder)]
        )
        XCTAssertEqual(shell.payload["verdict"], .string("deny"))

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "apps": .array([.string("com.a")])]),
            context: Self.callerA
        )
        let same = try await Self.check(running.daemon, session: Self.sessionB, [install("com.a")])
        XCTAssertEqual(same.payload["verdict"], .string("deny"))
        XCTAssertEqual(Self.reason(same), Self.unreadableReason("adb install"))
        let unrelated = try await Self.check(running.daemon, session: Self.sessionB, [install("com.b")])
        XCTAssertEqual(unrelated.payload, ["verdict": .string("allow")])
        let unread = try await Self.check(running.daemon, session: Self.sessionB, [install(nil)])
        XCTAssertEqual(unread.payload["verdict"], .string("deny"))
        XCTAssertEqual(Self.reason(unread), Self.unreadableReason("adb install"))
        // The holder's own lease does not stand in its own way.
        let holder = try await Self.check(running.daemon, session: Self.sessionA, [install("com.a")])
        XCTAssertEqual(holder.payload, ["verdict": .string("allow")])

        // A holder who declared no apps blocks every install, the holder of
        // the other phone's included.
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2)]), context: Self.callerB
        )
        let undeclared = try await Self.check(running.daemon, session: Self.sessionA, [install("com.a")])
        XCTAssertEqual(undeclared.payload["verdict"], .string("deny"))
        await running.runtime.shutdown()
    }

    /// A denial on the placeholder asks for the phone by name: it never
    /// tells the agent to take a phone called `unreadable-phone`.
    func testAPlaceholderDenialAsksForThePhoneByName() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        let answer = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: DeviceCommandParser.unreadablePhone),
        ])
        XCTAssertEqual(answer.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(answer))
        XCTAssertEqual(
            reason,
            "`adb shell`: the command names its phone in a way Saqlume cannot read (a variable, a path, "
                + "adb's `-t`, `-d` or `-e`, or too many phone commands in one line); "
                + "name the phone by its serial or UDID, take it with take_device, and run the command again."
        )
        XCTAssertFalse(reason.contains(DeviceCommandParser.unreadablePhone), reason)
        await running.runtime.shutdown()
    }

    /// The re-review's fail-open: a name the helper cannot resolve was keyed
    /// as written, no lease was under it, and an install went onto a held
    /// phone named another way — flutter's case-blind prefix, an adb
    /// `usb:` path, a devicectl ECID. Now an install or uninstall on such a
    /// name is checked against every lease someone else holds.
    func testAnInstallOnAnUnknownNameIsCheckedAgainstEveryLease() async throws {
        let names = ["r5cx", "usb:1-1", "0x1A2B3C4D5E6F70"]
        func install(_ name: String, _ app: String?) -> DeviceCommandTouch {
            Self.touch("adb install", device: name, packageOnly: true, app: app)
        }
        func unknownReason(_ name: String) -> String {
            "`adb install`: Saqlume does not know phone \"\(name)\"; name it by its serial or UDID as "
                + "describe_devices lists it, take it with take_device, and run the command again."
        }
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        // No lease stands: an install disturbs no one, whatever its app.
        for name in names {
            for app in ["com.a", nil] {
                let free = try await Self.check(running.daemon, session: Self.sessionA, [install(name, app)])
                XCTAssertEqual(free.payload, ["verdict": .string("allow")], "\(name) \(app ?? "no app")")
            }
        }

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "apps": .array([.string("com.a")])]),
            context: Self.callerB
        )
        for name in names {
            let same = try await Self.check(running.daemon, session: Self.sessionA, [install(name, "com.a")])
            XCTAssertEqual(same.payload["verdict"], .string("deny"), name)
            XCTAssertEqual(Self.reason(same), unknownReason(name))
            let unrelated = try await Self.check(running.daemon, session: Self.sessionA, [install(name, "com.b")])
            XCTAssertEqual(unrelated.payload, ["verdict": .string("allow")], name)
            let unread = try await Self.check(running.daemon, session: Self.sessionA, [install(name, nil)])
            XCTAssertEqual(unread.payload["verdict"], .string("deny"), name)
            XCTAssertEqual(Self.reason(unread), unknownReason(name))
            // The holder's own lease does not stand in its own way.
            let holder = try await Self.check(running.daemon, session: Self.sessionB, [install(name, "com.a")])
            XCTAssertEqual(holder.payload, ["verdict": .string("allow")], name)
        }
        // Anything else on a name no phone fits as adb reads it goes:
        // take_device could not lease a phone by that name, so the guard
        // cannot demand the lease. The cost: a held phone in a spelling the
        // helper has not listed passes — the `usb:` path of a phone it last
        // saw on the network.
        for name in names {
            let shell = try await Self.check(
                running.daemon, session: Self.sessionA, [Self.touch("adb shell", device: name)]
            )
            XCTAssertEqual(shell.payload, ["verdict": .string("allow")], name)
        }
        // A lease of the caller's own on another phone covers no unknown name.
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2)]), context: Self.callerA
        )
        let leased = try await Self.check(running.daemon, session: Self.sessionA, [install("r5cx", "com.a")])
        XCTAssertEqual(leased.payload["verdict"], .string("deny"))
        XCTAssertEqual(Self.reason(leased), unknownReason("r5cx"))
        await running.runtime.shutdown()
    }

    /// The backlog's hole: a command that installs nothing went onto a held
    /// phone named in a spelling the helper did not match — flutter's
    /// case-blind prefix, adb's address without its port, an iPhone's own
    /// name in another case. The guard reads the name as the tool in the
    /// command reads it.
    func testAHeldPhoneIsFoundInTheSpellingTheToolTakes() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        for device in [Self.phone, Self.udid] {
            let taken = try await running.daemon.handle(
                try Self.take(["device": .string(device)]), context: Self.callerA
            )
            XCTAssertEqual(taken.payload["result"], .string("taken"), device)
        }
        let touches: [(DeviceCommandTouch, String)] = [
            (Self.touch("flutter run", device: "r5cx61hds1"), Self.phone),
            (Self.touch("flutter run", device: "sm a556e"), Self.phone),
            (Self.touch("flutter run", device: "r5cx61hds1h"), Self.phone),
            (Self.touch("adb shell", device: "tcp:192.168.1.5:5555"), Self.phone),
            (Self.touch("adb shell", device: "tcp:192.168.1.5"), Self.phone),
            (Self.touch("adb shell", device: "192.168.1.5"), Self.phone),
            (Self.touch("adb shell", device: "model:SM_A556E"), Self.phone),
            (Self.touch("flutter run", device: "ivan's"), Self.udid),
            (Self.touch("devicectl device process launch", device: "ivan's iphone"), Self.udid),
            (Self.touch("xcodebuild -destination name=…", device: "IVAN'S IPHONE"), Self.udid),
        ]
        for (touch, key) in touches {
            let said = "\(touch.what) \(touch.device ?? "")"
            let mine = try await Self.check(running.daemon, session: Self.sessionA, [touch])
            XCTAssertEqual(mine.payload, ["verdict": .string("allow")], said)
            let other = try await Self.check(running.daemon, session: Self.sessionB, [touch])
            XCTAssertEqual(other.payload["verdict"], .string("deny"), said)
            let reason = Self.reason(other) ?? ""
            XCTAssertTrue(reason.contains("phone \(key) is held by"), "\(said): \(reason)")
        }
        // Nothing by its start for adb, which takes none.
        let start = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: "r5cx61hds1"),
        ])
        XCTAssertEqual(start.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// The spellings only a phone on the list has: adb's path on the bus,
    /// product and device, and what Xcode says of an iPhone — its ECID,
    /// serial number and DNS names.
    func testAHeldPhoneIsFoundByWhatItsListSays() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        running.daemon.deviceLeaseState.noteCoreDeviceSpellings([
            Self.udid: ["7365887390543728", "F2LXK0ABCDEF", "Ivans-iPhone.coredevice.local", "Ivans-iPhone"],
        ])
        let cable = AdbDeviceFact(AdbDevice(
            serial: Self.phone, state: .device, link: .usb, model: "SM_A556E", address: nil,
            devpath: "usb:1-1", product: "a55xnsxx", codename: "a55x"
        ))
        let android = LiveHelperDaemon.androidPhones(Self.facts([cable]))
        let ios = (running.daemon.deviceLeaseState.phones ?? []).filter { $0.platform == .ios }
        running.daemon.deviceLeaseState.set(phones: android + ios, at: Self.now)
        for device in [Self.phone, Self.udid] {
            let taken = try await running.daemon.handle(
                try Self.take(["device": .string(device)]), context: Self.callerA
            )
            XCTAssertEqual(taken.payload["result"], .string("taken"), device)
        }
        running.daemon.deviceLeaseState.set(phones: android + ios, at: Self.now)
        let touches: [(DeviceCommandTouch, String)] = [
            (Self.touch("adb shell", device: "usb:1-1"), Self.phone),
            (Self.touch("adb shell", device: "product:a55xnsxx"), Self.phone),
            (Self.touch("adb shell", device: "device:a55x"), Self.phone),
            (Self.touch("devicectl device process launch", device: "7365887390543728"), Self.udid),
            (Self.touch("devicectl device process launch", device: "f2lxk0abcdef"), Self.udid),
            (Self.touch("devicectl device process launch", device: "Ivans-iPhone.coredevice.local"), Self.udid),
            (Self.touch("devicectl device process launch", device: "ivans-iphone"), Self.udid),
        ]
        for (touch, key) in touches {
            let said = "\(touch.what) \(touch.device ?? "")"
            let other = try await Self.check(running.daemon, session: Self.sessionB, [touch])
            XCTAssertEqual(other.payload["verdict"], .string("deny"), said)
            let reason = Self.reason(other) ?? ""
            XCTAssertTrue(reason.contains("phone \(key) is held by"), "\(said): \(reason)")
        }
        await running.runtime.shutdown()
    }

    /// What Xcode says of an iPhone lived only as long as the panel's block
    /// asked it: right after a restart a held iPhone went by its UDID alone,
    /// and a command naming it by its CoreDevice identifier or ECID passed.
    /// The cycle asks Xcode itself while a held iPhone lacks its
    /// identifier, at most once a minute, and before it lists the phones.
    func testTheCycleAsksXcodeOfAHeldIphoneItCannotNameYet() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        var phone = CoreDeviceActionsTests.device(
            Self.udid, mode: "enabled", tunnel: "disconnected", transport: "wired"
        )
        phone["identifier"] = Self.coreDeviceIdentifier
        phone["hardwareProperties"] = ["udid": Self.udid, "ecid": 0x001A_2B3C_4D5E_6F70]
        let runs = RunLog(writing: try CoreDeviceActionsTests.listing([phone]))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        func asked() -> Int { runs.calls.filter { $0.arguments.starts(with: ["list", "devices"]) }.count }

        let first = try await Self.start(fixture)
        await Self.listingSettled(first)
        XCTAssertEqual(asked(), 0, "no iPhone is held")
        _ = try await first.daemon.handle(try Self.take(["device": .string(Self.udid)]), context: Self.callerA)
        await first.daemon.drainPersistence()
        await first.runtime.shutdown()
        // A helper on its way out asks nothing. The last pass of its shutdown
        // started a listing while the iPhone was held, and that listing asked
        // Xcode after the shutdown returned: under load its question landed
        // in the second helper's count. The shutdown now waits for a listing
        // under way, so nothing is left to come.
        XCTAssertFalse(first.daemon.deviceLeaseState.isListing)
        XCTAssertEqual(asked(), 0, "the first helper asked Xcode on its way out")

        let second = try await fixture.start()
        await second.daemon.runSamplingCycle()
        await Self.listingSettled(second)
        XCTAssertEqual(asked(), 1)
        for name in [Self.coreDeviceIdentifier, "7365887390543728", "0x001A2B3C4D5E6F70"] {
            let other = try await Self.check(second.daemon, session: Self.sessionB, [
                Self.touch("devicectl device process launch", device: name),
            ])
            XCTAssertTrue(Self.reason(other)?.contains("phone \(Self.udid) is held by") == true, name)
        }
        // Xcode said it: no more questions, however many cycles run.
        fixture.clock.advance(by: LiveHelperDaemon.idlePhoneRelisting + 1)
        await second.daemon.runSamplingCycle()
        await Self.listingSettled(second)
        XCTAssertEqual(asked(), 1)
        await second.runtime.shutdown()
    }

    /// The devices block's own question to Xcode names an iPhone for the
    /// guard as well: once the block has asked, the identifier and ECID
    /// `devicectl` prints are known, and the cycle has nothing left to ask
    /// when the iPhone is taken.
    func testTheBlocksQuestionToXcodeNamesAnIphoneForTheGuard() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        var phone = CoreDeviceActionsTests.device(
            Self.udid, mode: "enabled", tunnel: "disconnected", transport: "wired"
        )
        phone["identifier"] = Self.coreDeviceIdentifier
        phone["hardwareProperties"] = ["udid": Self.udid, "ecid": 0x001A_2B3C_4D5E_6F70]
        let runs = RunLog(writing: try CoreDeviceActionsTests.listing([phone]))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        func asked() -> Int { runs.calls.filter { $0.arguments.starts(with: ["list", "devices"]) }.count }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        XCTAssertEqual(asked(), 0, "no iPhone is held, and the block has not asked")

        _ = try await running.daemon.handle(.describeIos)
        XCTAssertEqual(asked(), 1)
        XCTAssertEqual(
            running.daemon.deviceLeaseState.coreDeviceIdentifiers[Self.udid], Self.coreDeviceIdentifier
        )

        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.udid)]), context: Self.callerA)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        XCTAssertEqual(asked(), 1, "the cycle had the identifier already")
        for name in [Self.coreDeviceIdentifier, "7365887390543728", "0x001A2B3C4D5E6F70"] {
            let other = try await Self.check(running.daemon, session: Self.sessionB, [
                Self.touch("devicectl device process launch", device: name),
            ])
            XCTAssertTrue(Self.reason(other)?.contains("phone \(Self.udid) is held by") == true, name)
        }
        await running.runtime.shutdown()
    }

    /// A held iPhone Xcode does not list is asked of once a minute, not on
    /// every cycle: `devicectl` is a process, and the cycle runs every few
    /// seconds while a lease stands.
    func testXcodeIsAskedOfAnIphoneItDoesNotKnowOnceAMinute() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let runs = RunLog(writing: try CoreDeviceActionsTests.listing([]))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: runs)
        func asked() -> Int { runs.calls.filter { $0.arguments.starts(with: ["list", "devices"]) }.count }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.udid)]), context: Self.callerA)

        for _ in 0..<3 {
            await Self.listingSettled(running)
            await running.daemon.runSamplingCycle()
        }
        await Self.listingSettled(running)
        let within = asked()
        XCTAssertEqual(within, 1)
        fixture.clock.advance(by: LiveHelperDaemon.idlePhoneRelisting + 1)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        XCTAssertEqual(asked(), within + 1)
        await running.runtime.shutdown()
    }

    /// A name that fits several phones is denied while someone else holds
    /// one of them: which one the tool goes to is the tool's to decide, or
    /// to ask. While nobody else holds any, it goes as an unknown name does.
    func testANameThatFitsSeveralPhonesIsDeniedWhileOneIsHeld() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let run = Self.touch("flutter run", device: "r5cx")

        let free = try await Self.check(running.daemon, session: Self.sessionB, [run])
        XCTAssertEqual(free.payload, ["verdict": .string("allow")])

        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        let other = try await Self.check(running.daemon, session: Self.sessionB, [run])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.hasPrefix(
            "`flutter run`: \"r5cx\" fits several phones (\(Self.phone), \(Self.phone2)), and \(Self.phone) is held by "
        ), reason)
        XCTAssertTrue(reason.hasSuffix(
            "Do not touch it: name the phone you mean by its serial or UDID and run the command again."
        ), reason)
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [run])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// A name that fits one free phone is that phone: its lease is asked
    /// for as it is for the phone's own serial.
    func testANameThatFitsOneFreePhoneAsksForItsLease() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        // The start's cycle lists the phones beside it: a name is placed
        // only once they are listed.
        await Self.listingSettled(running)
        let answer = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("flutter run", device: "r5cx61hds2"),
        ])
        XCTAssertEqual(answer.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(answer))
        XCTAssertTrue(reason.contains("this session holds no lease on \(Self.phone2)"), reason)
        await running.runtime.shutdown()
    }

    /// Right after a restart the helper has listed no phone yet, and a name
    /// it cannot place may be a held phone in another spelling: while
    /// someone else holds a lease, a command on such a name waits for the
    /// listing. A name the lease is kept under is placed all the same.
    func testAnUnknownNameWaitsForTheFirstListingWhileALeaseStands() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let first = try await Self.start(fixture)
        _ = try await first.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        await first.daemon.drainPersistence()
        await first.runtime.shutdown()

        // The second helper's first listing is under way from its start and
        // has not ended: the loop's first turn would otherwise list the
        // phones before the case asks, now that `start()` waits for it.
        let second = try await fixture.start { _ = $0.deviceLeaseState.beginListing() }
        XCTAssertNil(second.daemon.deviceLeaseState.phones)
        let spelled = Self.touch("adb shell", device: "tcp:192.168.1.5")
        let waiting = try await Self.check(second.daemon, session: Self.sessionB, [spelled])
        XCTAssertEqual(waiting.payload["verdict"], .string("deny"))
        XCTAssertEqual(
            Self.reason(waiting),
            "`adb shell`: Saqlume has not listed the phones since it started, and \"tcp:192.168.1.5\" may be "
                + "one someone else holds; run the command again in a few seconds."
        )
        let byKey = try await Self.check(second.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertTrue(Self.reason(byKey)?.contains("phone \(Self.phone) is held by") == true)
        let holder = try await Self.check(second.daemon, session: Self.sessionA, [spelled])
        XCTAssertEqual(holder.payload, ["verdict": .string("allow")])

        second.daemon.deviceLeaseState.endListing()
        await second.daemon.runSamplingCycle()
        await Self.listingSettled(second)
        XCTAssertNotNil(second.daemon.deviceLeaseState.phones)
        let listed = try await Self.check(second.daemon, session: Self.sessionB, [spelled])
        XCTAssertTrue(Self.reason(listed)?.contains("phone \(Self.phone) is held by") == true)
        let stranger = try await Self.check(second.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: "emulator-5560"),
        ])
        XCTAssertEqual(stranger.payload, ["verdict": .string("allow")])
        await second.runtime.shutdown()
    }

    /// Right after a restart a command naming no phone cannot be placed
    /// either: the helper knows no phone its tool reaches. While someone
    /// else holds a lease it waits for the listing; with no lease standing
    /// it goes, nobody's phone being at stake.
    func testACommandNamingNoPhoneWaitsForTheFirstListingWhileALeaseStands() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let quiet = try await fixture.start()
        XCTAssertNil(quiet.daemon.deviceLeaseState.phones)
        let unnamed = Self.touch("adb shell")
        let free = try await Self.check(quiet.daemon, session: Self.sessionB, [unnamed])
        XCTAssertEqual(free.payload, ["verdict": .string("allow")])
        await quiet.runtime.shutdown()
        let first = try await Self.start(fixture)
        _ = try await first.daemon.handle(try Self.take(["device": .string(Self.phone)]), context: Self.callerA)
        await first.daemon.drainPersistence()
        await first.runtime.shutdown()

        // The second helper's first listing is under way from its start and
        // has not ended: the loop's first turn would otherwise list the
        // phones before the case asks, now that `start()` waits for it.
        let second = try await fixture.start { _ = $0.deviceLeaseState.beginListing() }
        XCTAssertNil(second.daemon.deviceLeaseState.phones)
        let waiting = try await Self.check(second.daemon, session: Self.sessionB, [unnamed])
        XCTAssertEqual(waiting.payload["verdict"], .string("deny"))
        XCTAssertEqual(
            Self.reason(waiting),
            "`adb shell`: Saqlume has not listed the phones since it started, and a command naming no "
                + "phone may go to one someone else holds; run the command again in a few seconds."
        )
        let holder = try await Self.check(second.daemon, session: Self.sessionA, [unnamed])
        XCTAssertEqual(holder.payload, ["verdict": .string("allow")])

        // Listed, the held phone is only remembered, not connected: the
        // command can reach no phone, and goes.
        second.daemon.deviceLeaseState.endListing()
        await second.daemon.runSamplingCycle()
        await Self.listingSettled(second)
        XCTAssertEqual(second.daemon.deviceLeaseState.phones?.contains { $0.connected }, false)
        let listed = try await Self.check(second.daemon, session: Self.sessionB, [unnamed])
        XCTAssertEqual(listed.payload, ["verdict": .string("allow")])
        await second.runtime.shutdown()
    }

    /// The final review's dead end: a simulator, or any name the helper
    /// cannot lease, was denied with "first call take_device", and
    /// take_device answered `no_such_device`. A target no lease can cover is
    /// not one the guard demands a lease for, whoever holds a real phone.
    func testANameNoLeaseCanCoverGoes() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let simulator = "8A1F2B3C-4D5E-6F70-8192-A3B4C5D6E7F8"
        for touch in [
            Self.touch("flutter run", device: simulator),
            Self.touch("flutter run", device: "iPhone 16 Pro"),
            Self.touch("devicectl device process launch", device: simulator),
        ] {
            let answer = try await Self.check(running.daemon, session: Self.sessionB, [touch])
            XCTAssertEqual(answer.payload, ["verdict": .string("allow")], "\(touch.what) \(touch.device ?? "")")
        }
        // The take the old denial asked for cannot be made.
        let take = await Self.failureCode {
            try await running.daemon.handle(try Self.take(["device": .string(simulator)]), context: Self.callerB)
        }
        XCTAssertEqual(take, "no_such_device")
        // The held phone itself is still its holder's.
        let held = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(held.payload["verdict"], .string("deny"))
        await running.runtime.shutdown()
    }

    /// A command that names no phone, from a session that holds none, goes
    /// while the helper lists no connected phone: a phone only remembered
    /// cannot receive it, and take_device would only answer `which_device`
    /// with nothing to pick. With a phone connected the denial stands, and the
    /// take it asks for can be made.
    func testAnUnnamedRunGoesWhileNoPhoneIsListed() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let bare = try await fixture.start()
        await bare.daemon.runSamplingCycle()
        await Self.listingSettled(bare)
        XCTAssertEqual(bare.daemon.deviceLeaseState.phones?.map(\.key) ?? [], [])
        let nothing = try await Self.check(bare.daemon, session: Self.sessionB, [Self.touch("flutter run")])
        XCTAssertEqual(nothing.payload, ["verdict": .string("allow")], "no phone known")
        await bare.runtime.shutdown()
    }

    /// The case fix round 1 made common: the helper lists the phones it
    /// remembers at its first cycle, none of them connected, and a command
    /// naming no phone still goes. Once one is connected it needs the lease.
    func testAnUnnamedRunNeedsALeaseOnlyWithAPhoneConnected() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        await Self.listingSettled(running)
        let listed = running.daemon.deviceLeaseState.phones ?? []
        XCTAssertTrue(listed.contains { $0.key == Self.phone }, "\(listed.map(\.key))")
        XCTAssertFalse(listed.contains(where: \.connected))

        let remembered = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("flutter run")])
        XCTAssertEqual(remembered.payload, ["verdict": .string("allow")], "phones remembered, none connected")

        Self.connect(running, Self.phone)
        let connected = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("flutter run")])
        XCTAssertEqual(connected.payload["verdict"], .string("deny"))
        XCTAssertTrue(try XCTUnwrap(Self.reason(connected)).contains("take_device"))
        await running.runtime.shutdown()
    }

    /// A session's lease covers a command naming no phone only when the
    /// phone it goes to is the session's: one held by someone else stays
    /// closed, and one nobody holds needs the lease, as it would for a
    /// session holding none.
    func testAnUnnamedCommandIsCoveredOnlyByALeaseOnThePhoneItGoesTo() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2)]), context: Self.callerB
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        let connected = (running.daemon.deviceLeaseState.phones ?? []).filter(\.connected).map(\.key)
        XCTAssertEqual(connected, [Self.phone])

        let free = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("adb shell")])
        XCTAssertEqual(free.payload["verdict"], .string("deny"), "a free phone beside a lease on another")
        let freeReason = try XCTUnwrap(Self.reason(free))
        XCTAssertTrue(freeReason.contains("take_device with device \"\(Self.phone)\""), freeReason)

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        for touch in [
            Self.touch("adb shell"),
            Self.touch("flutter run"),
            Self.touch("adb install", packageOnly: true, app: "com.b"),
        ] {
            let answer = try await Self.check(running.daemon, session: Self.sessionB, [touch])
            XCTAssertEqual(answer.payload["verdict"], .string("deny"), touch.what)
            let reason = try XCTUnwrap(Self.reason(answer))
            XCTAssertTrue(reason.contains("phone \(Self.phone) is held by"), reason)
            XCTAssertTrue(reason.contains("lease-a"), reason)
        }
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [Self.touch("adb shell")])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")], "the holder's own phone")
        await running.runtime.shutdown()
    }

    /// A command naming no phone goes to a phone its tool reaches: adb an
    /// Android one, flutter any. A lease on an iPhone does not stand in the
    /// way of `adb shell`, nor cover it; `flutter run` beside it, with an
    /// Android phone the caller holds also connected, is asked to name its
    /// phone.
    func testAnUnnamedCommandIsJudgedOnThePhonesItsToolReaches() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.udid)]), context: Self.callerA
        )
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerB
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        Self.connect(running, Self.udid)
        let connected = Set((running.daemon.deviceLeaseState.phones ?? []).filter(\.connected).map(\.key))
        XCTAssertEqual(connected, [Self.phone, Self.udid])

        let adb = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("adb shell")])
        XCTAssertEqual(adb.payload, ["verdict": .string("allow")], "adb reaches only the caller's phone")
        let install = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(install.payload, ["verdict": .string("allow")], "the iPhone's lease is no Android one")

        let flutter = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("flutter run")])
        XCTAssertEqual(flutter.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(flutter))
        XCTAssertTrue(reason.contains("several phones are connected"), reason)
        XCTAssertTrue(reason.contains(Self.udid), reason)

        // A session holding none, with only the iPhone free beside nothing
        // adb reaches, has no phone for `adb shell` to go to.
        _ = try await running.daemon.handle(.dropDevice(device: Self.phone), context: Self.callerB)
        _ = try await running.daemon.handle(.dropDevice(device: Self.udid), context: Self.callerA)
        running.daemon.deviceLeaseState.set(phones: (running.daemon.deviceLeaseState.phones ?? []).map {
            LeasablePhone(
                key: $0.key, platform: $0.platform, names: $0.names, title: $0.title,
                connected: $0.key == Self.udid
            )
        }, at: Self.now)
        let none = try await Self.check(running.daemon, session: Self.sessionB, [Self.touch("adb shell")])
        XCTAssertEqual(none.payload, ["verdict": .string("allow")], "no Android phone connected")
        await running.runtime.shutdown()
    }

    /// A session without the lease tools, a command naming no phone, a held
    /// iPhone and a free Android phone connected: adb goes to the free one.
    func testAToollessSessionsUnnamedAdbIsJudgedOnTheAndroidPhones() async throws {
        let fixture = try Self.fixture(claudeTools: false)
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.udid)]), context: Self.callerA
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        Self.connect(running, Self.udid)

        let adb = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [
            Self.touch("adb shell"),
        ])
        XCTAssertEqual(adb.payload, ["verdict": .string("allow")])
        let flutter = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [
            Self.touch("flutter run"),
        ])
        XCTAssertEqual(flutter.payload["verdict"], .string("deny"))
        XCTAssertTrue(Self.reason(flutter)?.contains("several phones are connected") == true, "\(flutter.payload)")
        await running.runtime.shutdown()
    }

    /// With monitoring off no lease can be taken, so none is demanded:
    /// every command goes, onto a phone a lease from before still holds.
    func testTheGuardLetsEverythingGoWithMonitoringOff() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        await running.daemon.shared.set(settings: Settings(sleepMode: .off, monitoringEnabled: false))

        for touch in [
            Self.touch("adb shell", device: Self.phone),
            Self.touch("adb install", device: Self.phone, packageOnly: true, app: nil),
            Self.touch("flutter run"),
            Self.touch("adb shell", device: DeviceCommandParser.unreadablePhone),
        ] {
            let answer = try await Self.check(running.daemon, session: Self.sessionB, [touch])
            XCTAssertEqual(answer.payload, ["verdict": .string("allow")], "\(touch.what) \(touch.device ?? "")")
        }
        await running.runtime.shutdown()
    }

    // MARK: - The journal

    /// An install the guard lets through onto a phone another session holds,
    /// having declared other apps, is journaled as the caller's, and the
    /// snapshot shows it, the session named as a holder is.
    func testAnInstallWithoutALeaseOnAHeldPhoneIsJournaled() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "apps": .array([.string("com.a")])]),
            context: Self.callerA
        )

        let install = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: Self.address, packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(install.payload, ["verdict": .string("allow")])

        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeaseJournal.count == 1
        }
        XCTAssertTrue(shown, "the snapshot never showed the record")
        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        let rowB = try XCTUnwrap(snapshot.agents.first { $0.pid == Self.agentB.identity.pid })
        XCTAssertEqual(snapshot.deviceLeaseJournal, [DeviceLeaseJournalEntry(
            device: Self.phone, platform: .android, at: Self.now, what: "adb install", app: "com.b",
            holder: LeaseHolderView(
                kind: "session", vendor: .codex, name: "lease-b", cwd: "/private/project",
                rowId: rowB.id, live: true
            )
        )])
        // And on the wire, by the names the panel reads.
        let wire = try ProtocolCodec.encodeDomain(snapshot)
        guard case let .array(journal)? = wire["device_lease_journal"],
              case let .object(first)? = journal.first,
              case let .object(holder)? = first["holder"] else {
            return XCTFail("no device_lease_journal on the wire: \(wire.keys.sorted())")
        }
        XCTAssertEqual(first["device"], .string(Self.phone))
        XCTAssertEqual(first["platform"], .string("android"))
        XCTAssertEqual(first["what"], .string("adb install"))
        XCTAssertEqual(first["app"], .string("com.b"))
        guard case let .string(at)? = first["at"] else { return XCTFail("no moment: \(first)") }
        XCTAssertEqual(ProtocolCodec.moment(from: at), Self.now)
        XCTAssertEqual(holder["kind"], .string("session"))
        XCTAssertEqual(holder["vendor"], .string("codex"))
        XCTAssertEqual(holder["name"], .string("lease-b"))
        XCTAssertEqual(holder["row_id"], .string(rowB.id))
        XCTAssertEqual(holder["live"], .bool(true))
        await running.runtime.shutdown()
    }

    /// A free phone is journaled too, an install whose app the bridge did not
    /// read included: the app travels as null. The phone must be one the
    /// guard knows, so the phones are listed first, as an agent's look does.
    func testAnInstallOnAFreePhoneIsJournaled() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)

        let answer = try await Self.check(running.daemon, vendor: .claude, session: Self.sessionC, [
            Self.touch("adb install", device: Self.phone2, packageOnly: true, app: nil),
        ])
        XCTAssertEqual(answer.payload, ["verdict": .string("allow")])

        let records = await Self.journal(running)
        XCTAssertEqual(records.map(\.device), [Self.phone2])
        XCTAssertEqual(records.first?.holder, .session(vendor: .claude, sessionID: Self.sessionC))
        XCTAssertNil(records.first?.app)
        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeaseJournal.count == 1
        }
        XCTAssertTrue(shown)
        let published = await running.daemon.shared.snapshot()
        let snapshot = try XCTUnwrap(published)
        let wire = try ProtocolCodec.encodeDomain(snapshot)
        guard case let .array(journal)? = wire["device_lease_journal"],
              case let .object(first)? = journal.first else {
            return XCTFail("no device_lease_journal on the wire: \(wire.keys.sorted())")
        }
        XCTAssertEqual(first["app"], .null)
        XCTAssertEqual(snapshot.deviceLeaseJournal.first?.holder.name, "lease-c")
        await running.runtime.shutdown()
    }

    /// The reported case: right after a restart, with no lease standing and
    /// nobody having taken or described a phone, an install onto a free phone
    /// named by its serial is journaled. The cycle has listed the phones
    /// beside it, as it does once a minute while no lease stands.
    func testAnInstallAfterARestartWithNothingAskedIsJournaled() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        // Whatever the cycles of the start listed, the minute has passed.
        fixture.clock.advance(by: LiveHelperDaemon.idlePhoneRelisting + 1)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        let listed = running.daemon.deviceLeaseState.phones?.map(\.key) ?? []
        XCTAssertTrue(listed.contains(Self.phone2), "the cycle listed no phones: \(listed)")

        let answer = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: Self.phone2, packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(answer.payload, ["verdict": .string("allow")])

        let records = await Self.journal(running)
        XCTAssertEqual(records, [DeviceLeaseJournalRecord(
            device: Self.phone2, platform: .android,
            at: Self.now.addingTimeInterval(LiveHelperDaemon.idlePhoneRelisting + 1),
            what: "adb install", app: "com.b", vendor: .codex, sessionID: Self.sessionB
        )])
        await running.runtime.shutdown()
    }

    /// The cycle lists the phones beside it while no lease stands only once
    /// the last listing is a minute old; while one stands, every cycle.
    func testTheCycleRelistsAnIdleHelperOnceAMinute() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        // The listing of the start is as old as its beginning.
        await Self.listingSettled(running)
        fixture.clock.advance(by: LiveHelperDaemon.idlePhoneRelisting + 1)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        let first = try XCTUnwrap(running.daemon.deviceLeaseState.listedAt)

        fixture.clock.advance(by: LiveHelperDaemon.idlePhoneRelisting - 1)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        XCTAssertEqual(running.daemon.deviceLeaseState.listedAt, first, "listed again within the minute")

        fixture.clock.advance(by: 2)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        XCTAssertEqual(
            running.daemon.deviceLeaseState.listedAt, first.addingTimeInterval(LiveHelperDaemon.idlePhoneRelisting + 1)
        )

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let taken = try XCTUnwrap(running.daemon.deviceLeaseState.listedAt)
        fixture.clock.advance(by: 1)
        await running.daemon.runSamplingCycle()
        await Self.listingSettled(running)
        XCTAssertEqual(running.daemon.deviceLeaseState.listedAt, taken.addingTimeInterval(1))
        await running.runtime.shutdown()
    }

    /// The holder's own install is its business: nothing is journaled.
    func testTheHoldersOwnInstallIsNotJournaled() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        let own = try await Self.check(running.daemon, session: Self.sessionA, [
            Self.touch("adb install", device: Self.address, packageOnly: true, app: "com.a"),
            Self.touch("adb uninstall", device: Self.phone, packageOnly: true, app: "com.a"),
        ])
        XCTAssertEqual(own.payload, ["verdict": .string("allow")])

        let records = await Self.journal(running)
        XCTAssertEqual(records, [])
        await running.runtime.shutdown()
    }

    /// A command one touch of which is denied goes nowhere, and neither does
    /// its install onto the free phone beside it.
    func testADeniedCommandJournalsNothing() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone), "apps": .array([.string("com.a")])]),
            context: Self.callerA
        )

        let denied = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: Self.phone2, packageOnly: true, app: "com.b"),
            Self.touch("adb install", device: Self.phone, packageOnly: true, app: "com.a"),
        ])
        XCTAssertEqual(denied.payload["verdict"], .string("deny"))

        let records = await Self.journal(running)
        XCTAssertEqual(records, [])
        await running.runtime.shutdown()
    }

    /// An install the guard lets through onto a name it does not know, or
    /// onto the bridge's placeholder, names no phone to journal it on. One
    /// phone is connected, which a command naming none would be journaled
    /// on, and one is listed under the placeholder's very name: neither may
    /// stand in for the phone the bridge could not read.
    func testAnUnknownNameJournalsNothing() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        let placeholder = DeviceCommandParser.unreadablePhone
        running.daemon.deviceLeaseState.set(phones: [
            LeasablePhone(key: Self.phone, platform: .android, names: [Self.phone], title: nil, connected: true),
            LeasablePhone(key: placeholder, platform: .android, names: [placeholder], title: nil, connected: false),
        ], at: Self.now)

        let unknown = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: "r5cx", packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(unknown.payload, ["verdict": .string("allow")])
        let afterUnknown = await Self.journal(running)
        XCTAssertEqual(afterUnknown, [], "an unknown name")

        let unread = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", device: placeholder, packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(unread.payload, ["verdict": .string("allow")])
        let afterPlaceholder = await Self.journal(running)
        XCTAssertEqual(afterPlaceholder, [], "the placeholder")
        await running.runtime.shutdown()
    }

    /// A command naming no phone, with no phone connected, goes to none the
    /// guard could name, and nothing is journaled.
    func testAnUnnamedInstallWithNoPhoneConnectedJournalsNothing() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        await Self.listingSettled(running)
        let listed = running.daemon.deviceLeaseState.phones ?? []
        XCTAssertFalse(listed.isEmpty)
        XCTAssertFalse(listed.contains(where: \.connected))

        let answer = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(answer.payload, ["verdict": .string("allow")])

        let records = await Self.journal(running)
        XCTAssertEqual(records, [])
        await running.runtime.shutdown()
    }

    /// A session's lease on one phone does not cover another: its install
    /// naming no phone, with only a free phone connected, is journaled on
    /// that phone.
    func testAnUnnamedInstallBesideALeaseOnAnotherPhoneIsJournaled() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone2)]), context: Self.callerB
        )
        await Self.listingSettled(running)
        Self.connect(running, Self.phone)
        let connected = (running.daemon.deviceLeaseState.phones ?? []).filter(\.connected).map(\.key)
        XCTAssertEqual(connected, [Self.phone])

        let answer = try await Self.check(running.daemon, session: Self.sessionB, [
            Self.touch("adb install", packageOnly: true, app: "com.b"),
        ])
        XCTAssertEqual(answer.payload, ["verdict": .string("allow")])

        let records = await Self.journal(running)
        XCTAssertEqual(records.map(\.device), [Self.phone])
        XCTAssertEqual(records.map(\.sessionID), [Self.sessionB])
        await running.runtime.shutdown()
    }

    /// A snapshot that reads the desk and the journal holds the turn until it
    /// has published, and a lease watch's republish waits for it. The stale
    /// interleaving itself, one publisher suspended between its two reads
    /// while another publishes, has no seam to be held at; this pins the turn
    /// that rules it out.
    func testARepublishWaitsForTheLeaseTurn() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        _ = await running.daemon.takeLeaseTurn()

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        // The start's own republishes may wait beside the take's: whichever
        // waits, it reads the book only once the turn is its own.
        let waiting = await DaemonFixture.poll {
            await !running.daemon.leaseTurnWaiters.isEmpty
        }
        XCTAssertTrue(waiting, "no republish waited for the turn")
        let held = await running.daemon.shared.snapshot()?.deviceLeases ?? []
        XCTAssertEqual(held, [], "published while the turn was held")

        await running.daemon.releaseLeaseTurn()
        let shown = await DaemonFixture.poll {
            await running.daemon.shared.snapshot()?.deviceLeases.map(\.device) == [Self.phone]
        }
        XCTAssertTrue(shown, "the lease never reached the snapshot")
        let free = await DaemonFixture.poll { await !running.daemon.leaseTurnTaken }
        XCTAssertTrue(free, "the turn was never given back")
        await running.runtime.shutdown()
    }

    /// A publish that copies the leases from the last snapshot (a pin, the
    /// owner's hand on a row, a new incident) hands its snapshot to the router
    /// in a hop of its own, and a lease watch's republish may overtake it
    /// there. The router keeps whichever the helper published last, so the
    /// window is not left with the lease before the take.
    func testALateHopOfAnOlderSnapshotLeavesTheLeaseShown() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let live = await running.daemon.socket?.router
        let router = try XCTUnwrap(live)
        func published() async -> [String]? {
            guard let request = try? RequestEnvelope(requestID: "snapshot-1", type: "get_snapshot", payload: [:]),
                  let payload = await router.handle(request).payload,
                  let snapshot = try? Snapshot(payload: payload)
            else { return nil }
            return snapshot.deviceLeases.map(\.device)
        }
        let numbered = await running.daemon.shared.numberedSnapshot()
        let before = try XCTUnwrap(numbered)
        XCTAssertEqual(before.snapshot.deviceLeases, [])

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let shown = await DaemonFixture.poll { await published() == [Self.phone] }
        XCTAssertTrue(shown, "the lease never reached the router")
        await router.updateSnapshot(before.snapshot, generation: before.generation)

        let after = await published()
        XCTAssertEqual(after, [Self.phone])
        await running.runtime.shutdown()
    }

    /// A command naming no phone goes to the one connected phone, and is
    /// journaled on it; with two connected the guard cannot tell which, and
    /// journals nothing.
    func testAnUnnamedInstallIsJournaledOnlyOnTheOneConnectedPhone() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let unnamed = Self.touch("adb install", packageOnly: true, app: "com.b")
        // A listing the start's cycle began must not land over the one set here.
        await Self.listingSettled(running)
        func listed(connected: Set<String>) {
            running.daemon.deviceLeaseState.set(phones: [Self.phone, Self.phone2].map {
                LeasablePhone(
                    key: $0, platform: .android, names: [$0], title: nil,
                    connected: connected.contains($0)
                )
            }, at: Self.now)
        }

        listed(connected: [Self.phone])
        let one = try await Self.check(running.daemon, session: Self.sessionB, [unnamed])
        XCTAssertEqual(one.payload, ["verdict": .string("allow")])
        let first = await Self.journal(running)
        XCTAssertEqual(first.map(\.device), [Self.phone])
        XCTAssertEqual(first.map(\.sessionID), [Self.sessionB])

        listed(connected: [Self.phone, Self.phone2])
        let two = try await Self.check(running.daemon, session: Self.sessionB, [unnamed])
        XCTAssertEqual(two.payload, ["verdict": .string("allow")])

        let records = await Self.journal(running)
        XCTAssertEqual(records, first)
        await running.runtime.shutdown()
    }

    /// The journal's records once every record the guard handed over so far
    /// is in it.
    private static func journal(_ running: RunningDaemon) async -> [DeviceLeaseJournalRecord] {
        await running.daemon.settleDeviceLeaseJournal()
        return await running.daemon.deviceLeaseJournal?.snapshot() ?? []
    }

    /// The phones last listed, with `key` among them connected, as a cable
    /// plugged in would show at the next listing. No adb server answers in
    /// these cases, so the listing itself never says connected.
    private static func connect(_ running: RunningDaemon, _ key: String) {
        let phones = running.daemon.deviceLeaseState.phones ?? []
        running.daemon.deviceLeaseState.set(phones: phones.map {
            LeasablePhone(
                key: $0.key, platform: $0.platform, names: $0.names, title: $0.title,
                connected: $0.connected || $0.key == key
            )
        }, at: running.daemon.deviceLeaseState.listedAt ?? now)
    }

    /// Returns once no listing beside the cycle is under way.
    private static func listingSettled(_ running: RunningDaemon) async {
        // A minute, and said: under load five seconds ran out silently.
        if !(await DaemonFixture.poll(timeout: 60) { !running.daemon.deviceLeaseState.isListing }) {
            XCTFail("the listing beside the cycle never ended")
        }
    }

    // MARK: - Who takes

    /// With monitoring off Saqlume sees no sessions, and says why rather than
    /// calling the caller nobody.
    func testMonitoringOffRefusesTheAgentsRoutes() async throws {
        let fixture = try Self.fixture(monitoring: false)
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        for request in [try Self.take(["device": .string(Self.phone)]), .dropDevice(device: nil), .describeDevices] {
            do {
                _ = try await running.daemon.handle(request, context: Self.callerA)
                XCTFail("\(request.kind) went through with monitoring off")
            } catch let failure as any HelperRouteFailure {
                XCTAssertEqual(failure.routeFailureCode, "monitoring_off", "\(request.kind)")
                XCTAssertEqual(
                    failure.routeFailureMessage, "Saqlume's monitoring is off; the owner can turn it on"
                )
            }
        }
        await running.runtime.shutdown()
    }

    /// A Codex caller that names its thread holds as that thread, which is
    /// the id its hook names later, not as the session's own id.
    func testACodexCallerNamingItsThreadHoldsAsTheThread() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a99"

        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA.naming(thread: thread)
        )

        let lease = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(lease?.holder, .session(vendor: .codex, sessionID: thread))
        await running.runtime.shutdown()
    }

    /// The Codex guard asks as its hook names the session — vendor `codex`
    /// and the thread — and a Codex caller that took the phone naming that
    /// thread is let through to its own phone. The same id under another
    /// vendor is someone else.
    func testTheCodexGuardKnowsAPhoneTakenUnderTheThread() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let thread = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a99"
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA.naming(thread: thread)
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        let shell = Self.touch("adb shell", device: Self.phone)

        let mine = try await Self.check(running.daemon, vendor: .codex, session: thread, [shell])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        let claude = try await Self.check(running.daemon, vendor: .claude, session: thread, [shell])
        XCTAssertEqual(claude.payload["verdict"], .string("deny"))
        await running.runtime.shutdown()
    }

    // MARK: - Turning a device off (task 606)

    private static let avd = "Pixel_9"
    private static let qemu = ProcessSnapshot(
        identity: ProcessIdentity(pid: 7_700, startTime: 1_000_000, uid: getuid()), parentPID: 1,
        resolvedExecutablePath: "/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", cwd: nil,
        cpuPercent: MachineCPUShare(percent: 0), residentBytes: 0, basename: "qemu-system-aarch64")

    /// What the shutter was asked, and its answer held back until the case
    /// lets it go.
    private final class HeldShutter: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [DeviceShutTarget] = []
        private let gate = DispatchSemaphore(value: 0)
        let failure: DeviceShutter.Failure?

        init(failure: DeviceShutter.Failure? = nil) { self.failure = failure }

        var targets: [DeviceShutTarget] { lock.withLock { asked } }
        func letGo() { gate.signal() }
        var shutter: DeviceShutter {
            DeviceShutter { [self] target in
                lock.withLock { asked.append(target) }
                gate.wait()
                if let failure { throw failure }
            }
        }
    }

    private static func take(_ running: RunningDaemon, by session: String, _ agent: ProcessIdentity) async throws {
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        _ = try await desk.take(
            LeasablePhone(key: avd, platform: .android, names: [avd], title: avd, connected: true),
            by: .session(vendor: .codex, sessionID: session), process: agent, for: nil, apps: nil, queue: false)
    }

    private static func settled(_ daemon: LiveHelperDaemon, _ wanted: [DeviceShutdown]?) async throws {
        for _ in 0..<200 {
            if await daemon.deviceShutdowns.shown == wanted { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        let shown = await daemon.deviceShutdowns.shown
        XCTAssertEqual(shown, wanted)
    }

    /// The device is the owner's while it goes down, so the queue does not
    /// get it; the session is told in its box and by the answer; the owner's
    /// lease ends with the device, and the note is still found after that.
    func testTheOwnerTurnsOffADeviceASessionHolds() async throws {
        let fixture = try Self.fixture(emulator: true)
        defer { fixture.remove() }
        let held = HeldShutter()
        fixture.deviceShutter = held.shutter
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        try await Self.take(running, by: Self.sessionB, Self.agentB.identity)
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        let taken = await desk.snapshot().leases.first?.takenAt

        let answer = try await running.daemon.handle(.shutDownDevice(device: Self.avd, lease: taken), context: window)

        XCTAssertEqual(answer.type, "device_shutting_down")
        guard case let .string(notice) = answer.payload["notice"] else { return XCTFail("no notice") }
        XCTAssertTrue(notice.contains(Self.avd))
        XCTAssertEqual(answer.payload["notice_session_id"], .string(Self.sessionB))
        let box = try await Self.box(running)
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.sessionB), notice)
        let going = await running.daemon.shared.snapshot()?.deviceShutdowns
        XCTAssertEqual(going, [DeviceShutdown(device: Self.avd)])
        let holders = await desk.snapshot().leases.map(\.holder)
        XCTAssertEqual(holders, [.owner])

        held.letGo()
        try await Self.settled(running.daemon, nil)
        for _ in 0..<200 where await !desk.snapshot().leases.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let left = await desk.snapshot().leases
        XCTAssertEqual(left, [])
        XCTAssertEqual(held.targets, [.emulator(ports: [], processes: [Self.qemu.identity])])
        let found = try await running.daemon.handle(
            .takeLeaseNotice(
                device: Self.avd, holder: .session(vendor: .codex, sessionID: Self.sessionB),
                process: Self.agentB.identity, back: nil), context: window)
        XCTAssertEqual(found.payload["notice"], .string(notice))
        await running.runtime.shutdown()
    }

    /// The owner's lease on a device going down is not theirs to let go of in
    /// another block: the next session in the line would get it, and lose it.
    func testALeaseOnADeviceGoingDownStaysTillItIsOff() async throws {
        let fixture = try Self.fixture(emulator: true)
        defer { fixture.remove() }
        let held = HeldShutter()
        fixture.deviceShutter = held.shutter
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        _ = try await running.daemon.handle(.shutDownDevice(device: Self.avd, lease: nil), context: window)
        let before = await desk.snapshot().leases

        for press in [
            .dropDeviceLease(device: Self.avd), .handOverDeviceLease(device: Self.avd, to: .queue),
            .handOverDeviceLease(device: Self.avd, to: .owner),
        ] as [HelperRouteRequest] {
            let code = await Self.failureCode { try await running.daemon.handle(press, context: window) }
            XCTAssertEqual(code, "device_shutting_down")
        }
        let after = await desk.snapshot().leases
        XCTAssertEqual(before.map(\.holder), [.owner])
        XCTAssertEqual(after, before)

        held.letGo()
        try await Self.settled(running.daemon, nil)
        for _ in 0..<200 where await !desk.snapshot().leases.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let left = await desk.snapshot().leases
        XCTAssertEqual(left, [])
        await running.runtime.shutdown()
    }

    /// The holder changed while the owner read the question, and nothing is
    /// touched: the window asks anew with the new name.
    func testAnotherLeaseThanTheOneAskedAboutRefusesTheShutdown() async throws {
        let fixture = try Self.fixture(emulator: true)
        defer { fixture.remove() }
        let held = HeldShutter()
        fixture.deviceShutter = held.shutter
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        try await Self.take(running, by: Self.sessionB, Self.agentB.identity)

        for lease in [nil, Self.now.addingTimeInterval(-900)] as [Date?] {
            let code = await Self.failureCode {
                try await running.daemon.handle(.shutDownDevice(device: Self.avd, lease: lease), context: window)
            }
            XCTAssertEqual(code, "lease_changed")
        }

        XCTAssertEqual(held.targets, [])
        let holders = await running.daemon.deviceLeaseDesk?.snapshot().leases.map(\.holder)
        XCTAssertEqual(holders, [.session(vendor: .codex, sessionID: Self.sessionB)])
        await running.runtime.shutdown()
    }

    /// A device that does not go says so in the snapshot, and is nobody's
    /// again all the same.
    func testADeviceThatDoesNotGoIsNobodysAndSaysSo() async throws {
        let fixture = try Self.fixture(emulator: true)
        defer { fixture.remove() }
        let held = HeldShutter(failure: .stillRunning)
        fixture.deviceShutter = held.shutter
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)

        let answer = try await running.daemon.handle(.shutDownDevice(device: Self.avd, lease: nil), context: window)
        XCTAssertNil(answer.payload["notice"], "nobody held it")
        held.letGo()

        try await Self.settled(running.daemon, [DeviceShutdown(device: Self.avd, failed: true)])
        for _ in 0..<200 where await running.daemon.deviceLeaseDesk?.snapshot().leases.isEmpty == false {
            try await Task.sleep(for: .milliseconds(10))
        }
        let left = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(left, [])
        await running.runtime.shutdown()
    }

    /// A phone and a device that does not run are not turned off, and an
    /// agent turns off nothing.
    func testOnlyTheOwnerTurnsOffAndOnlyAVirtualDevice() async throws {
        let fixture = try Self.fixture(emulator: true)
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let window = RequestContext(callerIdentity: Self.window.identity)
        func code(_ device: String, _ context: RequestContext) async -> String? {
            await Self.failureCode {
                try await running.daemon.handle(.shutDownDevice(device: device, lease: nil), context: context)
            }
        }
        let phone = await code(Self.phone, window)
        let agent = await code(Self.avd, Self.callerA)
        let routine = await Self.failureCode {
            try await running.daemon.handle(.stopRoutineRun(project: "/p", run: "r"), context: Self.callerA)
        }
        let unknown = await Self.failureCode {
            try await running.daemon.handle(.stopRoutineRun(project: "/p", run: "r"), context: window)
        }
        XCTAssertEqual(phone, "no_such_device")
        XCTAssertEqual(agent, "owner_only")
        XCTAssertEqual(routine, "owner_only")
        XCTAssertEqual(unknown, "unknown_load_run")
        await running.runtime.shutdown()
    }

    // MARK: - The snapshot field

    func testASnapshotWithoutLeasesReadsAsNone() throws {
        let snapshot = Snapshot(
            capturedAt: Self.now,
            host: try HostSample(
                capturedAt: Self.now, cpuPercent: MachineCPUShare(percent: 0),
                memoryUsedBytes: 1, memoryTotalBytes: 2
            ),
            agents: [], incidents: [], settings: Settings(sleepMode: .off),
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
        var wire = try ProtocolCodec.encodeDomain(snapshot)
        wire["device_leases"] = nil
        wire["device_lease_journal"] = nil
        XCTAssertEqual(try Snapshot(payload: wire).deviceLeases, [])
        XCTAssertEqual(try Snapshot(payload: wire).deviceLeaseJournal, [])

        let journaled = Snapshot(
            capturedAt: Self.now, host: snapshot.host, agents: [], incidents: [],
            settings: Settings(sleepMode: .off),
            deviceLeaseJournal: [DeviceLeaseJournalEntry(
                device: Self.udid, platform: .ios, at: Self.now, what: "flutter install", app: nil,
                holder: LeaseHolderView(
                    kind: "session", vendor: .codex, name: nil, cwd: nil, rowId: nil, live: false
                )
            )],
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
        XCTAssertEqual(try Snapshot(payload: ProtocolCodec.encodeDomain(journaled)), journaled)

        let leased = Snapshot(
            capturedAt: Self.now, host: snapshot.host, agents: [], incidents: [],
            settings: Settings(sleepMode: .off),
            deviceLeases: [DeviceLeaseEntry(
                device: Self.phone, platform: .android, holder: .owner,
                until: Self.now, apps: [],
                waiting: [LeaseWaiterEntry(
                    holder: LeaseHolderView(
                        kind: "session", vendor: .claude, name: nil, cwd: nil, rowId: nil, live: false
                    ),
                    until: Self.now
                )]
            )],
            trackerWorkflowMark: 0, trackerDirectoryMark: 0
        )
        XCTAssertEqual(try Snapshot(payload: ProtocolCodec.encodeDomain(leased)), leased)
    }

    // MARK: - The world

    private static let callerA = RequestContext(callerIdentity: scriptA.identity)
    private static let callerB = RequestContext(callerIdentity: scriptB.identity)
    private static let callerC = RequestContext(callerIdentity: scriptC.identity)
    private static let callerD = RequestContext(callerIdentity: scriptD.identity)

    // MARK: - Emulators

    /// An emulator as the helper lists it: `emulator-<port>` reached on its
    /// own, with the AVD it said, or none.
    private static func emulator(
        _ serial: String = "emulator-5554", avd: String?, transport: String = "1"
    ) -> AdbDeviceFact {
        AdbDeviceFact(
            AdbDevice(
                serial: serial, state: .device, link: .other, model: "sdk_gphone64_arm64",
                address: nil, transportID: transport
            ),
            said: AdbPhoneSays(name: "sdk_gphone64_arm64", avdName: avd)
        )
    }

    private static func facts(_ devices: [AdbDeviceFact]) -> AdbFacts {
        AdbFacts(server: AdbServerState(live: true, version: 41), devices: devices, remembered: [])
    }

    func testAnEmulatorIsLeasedUnderItsAvd() {
        let phones = LiveHelperDaemon.androidPhones(Self.facts([Self.emulator(avd: "Pixel_4")]))

        XCTAssertEqual(phones, [LeasablePhone(
            key: "Pixel_4", platform: .android, names: ["emulator-5554", "Pixel_4"],
            title: "Pixel_4", connected: true,
            spellings: ["sdk_gphone64_arm64", "sdk gphone64 arm64", "model:sdk_gphone64_arm64"]
        )])
    }

    func testAnEmulatorThatNamedNoAvdIsNoPhone() {
        let phones = LiveHelperDaemon.androidPhones(Self.facts([Self.emulator(avd: nil)]))

        XCTAssertEqual(phones, [])
    }

    func testOneAvdRunTwiceIsOnePhone() {
        let phones = LiveHelperDaemon.androidPhones(Self.facts([
            Self.emulator("emulator-5554", avd: "Pixel_4", transport: "1"),
            Self.emulator("emulator-5556", avd: "Pixel_4", transport: "2"),
        ]))

        XCTAssertEqual(phones.map(\.key), ["Pixel_4"])
        XCTAssertEqual(phones.first?.names, ["emulator-5554", "emulator-5556", "Pixel_4"])
    }

    func testThePortAndTheAvdNameTheSameEmulator() async throws {
        let desk = DeviceLeaseDesk(store: RefusingLeaseStore(), clock: { Self.now }, isLive: { _ in true })
        let phones = LiveHelperDaemon.androidPhones(Self.facts([
            Self.emulator(avd: "Pixel_4"),
            Self.emulator("emulator-5556", avd: "Medium_Phone_API_36.1", transport: "2"),
        ]))

        let byPort = try await desk.resolve("emulator-5554", among: phones, holder: nil)
        let byAvd = try await desk.resolve("Pixel_4", among: phones, holder: nil)

        XCTAssertEqual(byPort?.key, "Pixel_4")
        XCTAssertEqual(byAvd?.key, "Pixel_4")
    }

    func testTheGuardJudgesAnEmulatorByItsPortAgainstTheAvdsLease() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        let phones = LiveHelperDaemon.androidPhones(Self.facts([Self.emulator(avd: "Pixel_4")]))
        running.daemon.deviceLeaseState.set(phones: phones, at: Self.now)
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        _ = try await desk.take(
            phones[0], by: .session(vendor: .codex, sessionID: Self.sessionA), for: nil, apps: nil, queue: false
        )
        let shell = Self.touch("adb shell", device: "emulator-5554")

        let other = try await Self.check(running.daemon, session: Self.sessionB, [shell])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [shell])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    func testALeaseKeptUnderAnEmulatorsPortIsDroppedAtStart() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let holder = LeaseHolder.session(vendor: .codex, sessionID: Self.sessionA)
        let until = Self.now.addingTimeInterval(3_600)
        let store = SeededLeaseStore([
            DeviceLease(device: "emulator-5554", platform: .android, holder: holder, until: until, apps: [], takenAt: Self.now),
            DeviceLease(device: Self.phone, platform: .android, holder: holder, until: until, apps: [], takenAt: Self.now),
        ])
        await running.daemon.stopDeviceLeases()

        await running.daemon.startDeviceLeases(
            in: store, journal: try await running.daemon.requireStore().persistence
        )

        let left = await running.daemon.deviceLeaseDesk?.snapshot().leases.map(\.device)
        XCTAssertEqual(left, [Self.phone])
        let stored = try await store.all().map(\.device)
        XCTAssertEqual(stored, [Self.phone])
        await running.runtime.shutdown()
    }

    /// A start that could not read the store reads it on the sampling
    /// cycle until it can: the leases the last run left come back, and one
    /// kept under an emulator's port is dropped as at start (the lease store
    /// model's load_fails.cfg).
    func testAStartThatCouldNotReadTheStoreReadsItOnTheCycle() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        let holder = LeaseHolder.session(vendor: .codex, sessionID: Self.sessionA)
        let until = Self.now.addingTimeInterval(3_600)
        let store = SeededLeaseStore([
            DeviceLease(device: "emulator-5554", platform: .android, holder: holder, until: until, apps: [], takenAt: Self.now),
            DeviceLease(device: Self.phone, platform: .android, holder: holder, until: until, apps: [], takenAt: Self.now),
        ])
        await store.failReads(true)
        await running.daemon.stopDeviceLeases()

        await running.daemon.startDeviceLeases(
            in: store, journal: try await running.daemon.requireStore().persistence
        )
        let none = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(none, [])
        await running.daemon.settleTheDeviceLeases()
        let still = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(still, [])

        await store.failReads(false)
        await running.daemon.settleTheDeviceLeases()
        let left = await running.daemon.deviceLeaseDesk?.snapshot().leases.map(\.device)
        XCTAssertEqual(left, [Self.phone])
        let stored = try await store.all().map(\.device)
        XCTAssertEqual(stored, [Self.phone])
        await running.runtime.shutdown()
    }

    // MARK: - Simulators

    private static let bench = IosSimulatorFact(
        udid: "FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA", name: "HisBible bench", systemVersion: "26.5", booted: true
    )

    /// A booted simulator is a phone under its UDID, named by its own name;
    /// a stopped one is only while it is leased, and is then out of reach.
    func testABootedSimulatorIsLeasedUnderItsUdid() {
        let phones = LiveHelperDaemon.simulatorPhones([
            Self.bench,
            IosSimulatorFact(udid: "SEVENTEEN", name: "iPhone 17", systemVersion: "26.5", booted: false),
            IosSimulatorFact(udid: "AIR", name: "iPhone Air", systemVersion: "26.5", booted: false),
        ], leased: ["AIR"])

        XCTAssertEqual(phones, [
            LeasablePhone(
                key: "AIR", platform: .ios, names: ["AIR"], title: "iPhone Air", connected: false, simulator: true
            ),
            LeasablePhone(
                key: Self.bench.udid, platform: .ios, names: [Self.bench.udid], title: "HisBible bench",
                connected: true, simulator: true
            ),
        ])
    }

    /// The owner's choice of 2026-11-05: the UDID is the key, the name a
    /// synonym. A take by the name, the list saying it is a simulator, and the
    /// guard judging a `flutter run -d` by the name against the lease.
    func testASimulatorIsTakenByItsNameAndGuarded() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(), listing: ListingLog(answer: Self.benchListing), simctl: true
        )
        let running = try await Self.start(fixture)

        let taken = try await running.daemon.handle(
            try Self.take(["device": .string("HisBible bench")]), context: Self.callerA
        )
        XCTAssertEqual(taken.payload["result"], .string("taken"))
        XCTAssertEqual(taken.payload["device"], .string(Self.bench.udid))

        let described = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        guard case let .array(devices)? = described.payload["devices"],
              case let .object(device)? = devices.first(where: {
                  if case let .object(entry) = $0 { return entry["device"] == .string(Self.bench.udid) }
                  return false
              }) else {
            return XCTFail("describe_devices shows no simulator: \(described.payload)")
        }
        XCTAssertEqual(device["kind"], .string("simulator"))
        XCTAssertEqual(device["title"], .string("HisBible bench"))
        XCTAssertEqual(device["platform"], .string("ios"))
        XCTAssertEqual(device["connected"], .bool(true))

        let run = Self.touch("flutter run", device: "HisBible bench")
        let other = try await Self.check(running.daemon, session: Self.sessionB, [run])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [run])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// A phone is no simulator, and says nothing of it.
    func testAPhoneIsNotCalledASimulator() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)

        let described = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        guard case let .array(devices)? = described.payload["devices"], !devices.isEmpty else {
            return XCTFail("describe_devices lists nothing: \(described.payload)")
        }
        for case let .object(device) in devices {
            XCTAssertNil(device["kind"], "\(device)")
        }
        await running.runtime.shutdown()
    }

    /// `simctl … booted` with one simulator booted is that simulator.
    func testBootedIsTheOneBootedSimulator() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        let phones = LiveHelperDaemon.simulatorPhones([Self.bench], leased: [])
        running.daemon.deviceLeaseState.set(phones: phones, at: Self.now)
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        _ = try await desk.take(
            phones[0], by: .session(vendor: .codex, sessionID: Self.sessionA), for: nil, apps: nil, queue: false
        )
        let launch = Self.touch("simctl launch", device: "booted")
        let install = Self.touch("simctl install", device: "booted", packageOnly: true)

        let other = try await Self.check(running.daemon, session: Self.sessionB, [launch])
        XCTAssertEqual(other.payload["verdict"], .string("deny"))
        let reason = try XCTUnwrap(Self.reason(other))
        XCTAssertTrue(reason.contains(Self.bench.udid), reason)
        let otherInstall = try await Self.check(running.daemon, session: Self.sessionB, [install])
        XCTAssertEqual(otherInstall.payload["verdict"], .string("deny"))
        let mine = try await Self.check(running.daemon, session: Self.sessionA, [launch, install])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// With two booted `simctl` picks either: the agent is asked to name one,
    /// and an install no lease stands in the way of goes.
    func testBootedAmongTwoIsNoneInParticular() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)
        running.daemon.deviceLeaseState.set(phones: LiveHelperDaemon.simulatorPhones([
            Self.bench,
            IosSimulatorFact(udid: "SEVENTEEN", name: "iPhone 17", systemVersion: "26.5", booted: true),
        ], leased: []), at: Self.now)

        let launch = try await Self.check(
            running.daemon, session: Self.sessionB, [Self.touch("simctl launch", device: "booted")]
        )
        XCTAssertEqual(launch.payload["verdict"], .string("deny"))
        XCTAssertEqual(Self.reason(launch), Self.unreadableReason("simctl launch"))
        let install = try await Self.check(
            running.daemon, session: Self.sessionB,
            [Self.touch("simctl install", device: "booted", packageOnly: true)]
        )
        XCTAssertEqual(install.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    /// With none booted, `booted` names nothing the lease guards: `simctl`
    /// refuses the command itself.
    func testBootedWithNoneBootedGoes() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.start(fixture)
        await Self.listingSettled(running)

        let launch = try await Self.check(
            running.daemon, session: Self.sessionB, [Self.touch("simctl launch", device: "booted")]
        )
        XCTAssertEqual(launch.payload, ["verdict": .string("allow")])
        await running.runtime.shutdown()
    }

    // MARK: - What a take says beside its outcome (task 472)

    private static let second = "B3712645-07E7-41D3-A5BD-5695618B793E"

    /// Two booted simulators, and shut down ones: one of a name of its own,
    /// two of one name, and one that shares its name with a booted one.
    private static let threeSimulators = Data("""
    {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
      {"udid": "FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA", "name": "HisBible bench",
       "state": "Booted", "isAvailable": true},
      {"udid": "B3712645-07E7-41D3-A5BD-5695618B793E", "name": "HisBible 62",
       "state": "Booted", "isAvailable": true},
      {"udid": "SEVENTEEN", "name": "iPhone 17", "state": "Shutdown", "isAvailable": true},
      {"udid": "AIR-1", "name": "iPhone Air", "state": "Shutdown", "isAvailable": true},
      {"udid": "AIR-2", "name": "iPhone Air", "state": "Shutdown", "isAvailable": true}
    ]}}
    """.utf8)

    private static func startWithSimulators(_ fixture: DaemonFixture) async throws -> RunningDaemon {
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(), listing: ListingLog(answer: threeSimulators), simctl: true
        )
        return try await start(fixture)
    }

    private static func objects(_ value: JSONValue?) -> [[String: JSONValue]]? {
        guard case let .array(items)? = value else { return nil }
        return items.compactMap { if case let .object(entry) = $0 { entry } else { nil } }
    }

    /// A session that found its simulator held, or queued for it, is told of
    /// the other one, and of neither the iPhone nor the shut down ones.
    func testAHeldSimulatorsAnswerNamesTheOtherRunningOnes() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        let taken = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        XCTAssertNil(taken.payload["others"], "the phone is the caller's: it needs no other")

        let held = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerB)
        XCTAssertEqual(held.payload["result"], .string("held"))
        XCTAssertNil(held.payload["connected"], "the simulator runs")
        XCTAssertEqual(Self.objects(held.payload["others"]), [[
            "device": .string(Self.second), "title": .string("HisBible 62"),
            "free": .bool(true), "waiting_count": .number(0),
        ]])

        // Held in its turn, with one waiting, and then the caller's own.
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second)]), context: Self.callerC)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second), "wait": .string("30m")]), context: Self.callerA)
        let queued = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid), "wait": .string("30m")]), context: Self.callerB)
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        let other = try XCTUnwrap(Self.objects(queued.payload["others"])?.first)
        XCTAssertNil(other["free"])
        XCTAssertNil(other["yours"])
        XCTAssertEqual(other["waiting_count"], .number(1))
        XCTAssertNotNil(other["until_local"])
        guard case let .object(holder)? = other["holder"] else { return XCTFail("no holder: \(other)") }
        XCTAssertEqual(holder["name"], .string("lease-c"))

        let own = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerC)
        let mine = try XCTUnwrap(Self.objects(own.payload["others"])?.first)
        XCTAssertEqual(mine["yours"], .bool(true))
        XCTAssertNil(mine["holder"])
        await running.runtime.shutdown()
    }

    /// An iPhone's answer names no simulator, and with nothing to add an
    /// answer carries no field for it.
    func testAPhonesAnswerNamesNoSimulator() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        _ = try await running.daemon.handle(try Self.take(["device": .string(Self.udid)]), context: Self.callerA)

        let held = try await running.daemon.handle(
            try Self.take(["device": .string(Self.udid)]), context: Self.callerB)
        XCTAssertEqual(held.payload["result"], .string("held"))
        XCTAssertNil(held.payload["others"])
        XCTAssertNil(held.payload["you_hold"])
        XCTAssertNil(held.payload["note"])
        XCTAssertEqual(held.payload["connected"], .bool(false), "the iPhone is not within reach")
        await running.runtime.shutdown()
    }

    /// A leased simulator deleted since is known by its lease alone, which
    /// does not say what it was: the answer offers no iPhone in its place,
    /// though one is connected and free (review of task 472).
    func testADeletedSimulatorsAnswerOffersNoIphone() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let wired = CoreDeviceActionsTests.device(
            Self.udid, mode: "enabled", tunnel: "disconnected", transport: "wired")
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(writing: try CoreDeviceActionsTests.listing([wired])),
            listing: ListingLog(answer: Self.threeSimulators), simctl: true
        )
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(.describeIos)
        let phones = try await running.daemon.leasablePhones()
        XCTAssertEqual(phones.first { $0.key == Self.udid }?.connected, true, "the iPhone is within reach")
        let desk = try XCTUnwrap(running.daemon.deviceLeaseDesk)
        _ = try await desk.take(
            LeasablePhone(key: "DELETED", platform: .ios, names: ["DELETED"], title: nil, connected: false),
            by: .session(vendor: .codex, sessionID: Self.sessionA), for: nil, apps: nil, queue: false)

        let held = try await running.daemon.handle(
            try Self.take(["device": .string("DELETED")]), context: Self.callerB)
        XCTAssertEqual(held.payload["result"], .string("held"))
        XCTAssertNil(held.payload["others"])
        await running.runtime.shutdown()
    }

    /// The four kinds, told apart though the platforms are two; an emulator
    /// that does not run is known by its AVD.
    func testAListingTellsTheKindsApart() {
        func phone(_ key: String, _ platform: DevicePlatform) -> LeasablePhone {
            LeasablePhone(key: key, platform: platform, names: [key], title: nil, connected: false)
        }
        let phones = LiveHelperDaemon.androidPhones(Self.facts([Self.emulator(avd: "Pixel_4")]))
            + LiveHelperDaemon.simulatorPhones([Self.bench], leased: [])
            + [phone(Self.phone, .android), phone(Self.udid, .ios)]
        let listing = LeaseListing(phones: phones, avds: ["Medium", "Pixel_4"], idleSimulators: [])

        XCTAssertEqual(phones.map(listing.kind(of:)), [.emulator, .simulator, .androidPhone, .iPhone])
        XCTAssertEqual(listing.kind(of: phone("Medium", .android)), .emulator)
        // Known by a lease alone: a deleted simulator reads as an iPhone does.
        XCTAssertNil(listing.kind(of: phone("DELETED", .ios)))
        XCTAssertNil(listing.kind(of: phone("Deleted_AVD", .android)))
        // An emulator whose AVD folder is elsewhere still goes by its port.
        XCTAssertEqual(
            LeaseListing(phones: [], avds: [], idleSimulators: []).kind(of: phones[0]), .emulator)
    }

    /// A shut down simulator or emulator is known, and the answer says what
    /// to do first; the code stays the one the window reads.
    func testADeviceThatDoesNotRunIsToBeStartedFirst() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        fixture.virtualDevices = VirtualDevices(avdNames: { ["Pixel_4"] }, avdWindows: { [:] })
        let running = try await Self.startWithSimulators(fixture)
        func refusal(_ device: String) async -> DeviceLeaseRefusal? {
            do {
                _ = try await running.daemon.handle(
                    try Self.take(["device": .string(device)]), context: Self.callerA)
                return nil
            } catch { return error as? DeviceLeaseRefusal }
        }

        let byName = await refusal("iPhone 17")
        XCTAssertEqual(byName, .notRunning(.simulators(["SEVENTEEN"])))
        XCTAssertEqual(byName?.routeFailureCode, "no_such_device")
        XCTAssertEqual(
            byName?.routeFailureMessage,
            "The simulator SEVENTEEN is shut down. Boot it first, then call take_device again.")
        let byUdid = await refusal("AIR-2")
        XCTAssertEqual(byUdid, .notRunning(.simulators(["AIR-2"])))
        let shared = await refusal("iPhone Air")
        XCTAssertEqual(shared, .notRunning(.simulators(["AIR-1", "AIR-2"])))
        XCTAssertEqual(shared?.routeFailureMessage.contains("AIR-1, AIR-2"), true)
        let emulator = await refusal("Pixel_4")
        XCTAssertEqual(emulator, .notRunning(.emulator("Pixel_4")))
        XCTAssertEqual(emulator?.routeFailureMessage.contains("The emulator Pixel_4 is not running"), true)
        let unknown = await refusal("Pixel_9")
        XCTAssertEqual(unknown, .noSuchDevice)
        await running.runtime.shutdown()
    }

    /// Two booted simulators of one name leave the name to neither, and a
    /// third, shut down, is not the one to boot.
    func testANameTwoRunningDevicesShareNamesNoIdleOne() {
        let phones = LiveHelperDaemon.simulatorPhones([
            Self.bench,
            IosSimulatorFact(udid: "TWIN", name: Self.bench.name, systemVersion: "18.0", booted: true),
        ], leased: [])
        let listing = LeaseListing(phones: phones, avds: [], idleSimulators: [
            IosSimulatorFact(udid: "THIRD", name: Self.bench.name, systemVersion: "17.0", booted: false),
        ])

        XCTAssertNil(listing.idle(named: Self.bench.name))
        XCTAssertEqual(listing.idle(named: "THIRD"), .simulators(["THIRD"]))
    }

    /// A session given a second device is told of the first and of how many
    /// wait for it, whichever way the device is its own.
    func testASecondDeviceRemindsOfTheFirst() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        let first = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        XCTAssertNil(first.payload["you_hold"])
        XCTAssertNil(first.payload["note"])
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid), "wait": .string("30m")]), context: Self.callerB)
        let hold: [[String: JSONValue]] = [[
            "device": .string(Self.bench.udid), "title": .string("HisBible bench"), "waiting_count": .number(1),
        ]]

        for result in ["taken", "extended"] {
            let answer = try await running.daemon.handle(
                try Self.take(["device": .string(Self.second)]), context: Self.callerA)
            XCTAssertEqual(answer.payload["result"], .string(result))
            XCTAssertEqual(Self.objects(answer.payload["you_hold"]), hold, result)
            XCTAssertEqual(answer.payload["note"], .string(LiveHelperDaemon.holdsMoreNote), result)
        }
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second), "wait": .string("30m")]), context: Self.callerC)
        let kept = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second)]), context: Self.callerA)
        XCTAssertEqual(kept.payload["result"], .string("kept"))
        XCTAssertEqual(Self.objects(kept.payload["you_hold"]), hold)

        // Another session's lease is not the caller's to give back.
        let held = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second)]), context: Self.callerC)
        XCTAssertNil(held.payload["you_hold"])
        await running.runtime.shutdown()
    }

    private static let benchListing = Data("""
    {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-26-5": [
      {"udid": "FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA", "name": "HisBible bench",
       "state": "Booted", "isAvailable": true},
      {"udid": "SEVENTEEN", "name": "iPhone 17", "state": "Shutdown", "isAvailable": true}
    ]}}
    """.utf8)

    /// `claudeTools` false: Claude Code runs without `saqlume-mcp`, as with
    /// `--strict-mcp-config` or the server taken out of its configuration.
    /// With `sharedServer`, window A is onto Codex's shared server: it holds
    /// no thread of its own, and the server's threads are the case's to load
    /// (`FixtureSessionFiles.set(loaded:)`).
    private static func fixture(
        monitoring: Bool = true, claudeTools: Bool = true, language: AppLanguage = .system,
        sharedServer: Bool = false, secondClaude: Bool = false, emulator: Bool = false
    ) throws -> DaemonFixture {
        let fixture = try DaemonFixture(
            settings: Settings(sleepMode: .off, monitoringEnabled: monitoring, language: language),
            processes: [[agentA, scriptA, agentB, scriptB, agentC, scriptC, stranger, window]
                + (claudeTools ? [mcpC] : []) + (sharedServer ? [codexServer] : [])
                + (secondClaude ? [agentD, scriptD] : []) + (emulator ? [qemu] : [])]
        )
        if emulator { fixture.commandLines[qemu.identity.pid] = ["qemu-system-aarch64", "-avd", avd] }
        fixture.sessionMetadataByPID = [
            agentA.identity.pid: AgentSessionMetadata(name: "lease-a", reportedState: nil, sessionID: sessionA),
            agentB.identity.pid: AgentSessionMetadata(name: "lease-b", reportedState: nil, sessionID: sessionB),
            agentC.identity.pid: AgentSessionMetadata(name: "lease-c", reportedState: nil, sessionID: sessionC),
        ]
        if secondClaude {
            fixture.sessionMetadataByPID[agentD.identity.pid] =
                AgentSessionMetadata(name: "lease-d", reportedState: nil, sessionID: nil)
        }
        if sharedServer {
            fixture.argumentClassifier = SharedServerAt(pid: codexServer.identity.pid)
            fixture.sessionMetadataNow.set(
                AgentSessionMetadata(name: nil, reportedState: nil, sessionIDs: [], sessionsKeptElsewhere: true),
                pid: agentA.identity.pid)
        }
        return fixture
    }

    /// Started, with both phones and the iPhone remembered and one cycle run,
    /// so that every session is known.
    private static func start(_ fixture: DaemonFixture) async throws -> RunningDaemon {
        let running = try await fixture.start()
        let persistence = try await running.daemon.requireStore().persistence
        try await persistence.rememberAdbAddress(RememberedAdbAddress(
            serial: phone, model: "SM_A556E", address: address, rememberedAt: now
        ))
        try await persistence.rememberAdbAddress(RememberedAdbAddress(
            serial: phone2, model: "SM_A356E", address: address2, rememberedAt: now
        ))
        try await persistence.rememberIosDevice(RememberedIosDevice(
            udid: udid,
            details: IosDeviceDetails(name: iPhoneName, model: "iPhone 13 mini", systemVersion: "26.1"),
            rememberedAt: now
        ))
        await running.daemon.runSamplingCycle()
        return running
    }

    private static func take(_ payload: [String: JSONValue]) throws -> HelperRouteRequest {
        try HelperRouteRequest.decode(kind: .takeDevice, payload: payload)
    }

    private static func touch(
        _ what: String, device: String? = nil, packageOnly: Bool = false, app: String? = nil
    ) -> DeviceCommandTouch {
        DeviceCommandTouch(what: what, device: device, packageOnly: packageOnly, app: app)
    }

    /// Asked as the bridge asks: from no session at all, naming the hook's.
    private static func check(
        _ daemon: LiveHelperDaemon, vendor: AgentVendor = .codex, session: String,
        _ touches: [DeviceCommandTouch]
    ) async throws -> HelperRouteResponse {
        try await daemon.handle(
            .checkDeviceCommand(DeviceCommandCheck(vendor: vendor, sessionID: session, touches: touches)),
            context: RequestContext(callerIdentity: stranger.identity)
        )
    }

    /// The guard's one reason for a touch on the bridge's placeholder.
    private static func unreadableReason(_ what: String) -> String {
        "`\(what)`: the command names its phone in a way Saqlume cannot read (a variable, a path, "
            + "adb's `-t`, `-d` or `-e`, or too many phone commands in one line); "
            + "name the phone by its serial or UDID, take it with take_device, and run the command again."
    }

    private static func reason(_ answer: HelperRouteResponse) -> String? {
        if case let .string(reason)? = answer.payload["reason"] { return reason }
        return nil
    }

    private static let agentA = process(
        pid: 4_242, parentPID: 1, startedAgo: 3_600,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex"
    )
    private static let scriptA = process(
        pid: 5_151, parentPID: 4_242, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )
    private static let agentB = process(
        pid: 4_343, parentPID: 1, startedAgo: 3_500,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex"
    )
    private static let scriptB = process(
        pid: 5_252, parentPID: 4_343, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )
    /// Claude Code, by where it lives: see `FixtureSignatureProvider`.
    private static let agentC = process(
        pid: 4_444, parentPID: 1, startedAgo: 3_400,
        path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
    )
    private static let scriptC = process(
        pid: 5_353, parentPID: 4_444, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )
    /// The lease tools of Claude Code's session, a child of the session as
    /// every MCP server of Claude Code is.
    private static let mcpC = process(
        pid: 5_454, parentPID: 4_444, startedAgo: 3_390,
        path: "/private/home/Library/Application Support/Saqlume/bin/saqlume-mcp",
        basename: "saqlume-mcp"
    )
    /// A second Claude Code, for the cases where it resumes C's conversation.
    private static let agentD = process(
        pid: 4_545, parentPID: 1, startedAgo: 3_300,
        path: "/private/home/.local/share/claude/versions/2.1.300", basename: "claude"
    )
    private static let scriptD = process(
        pid: 5_555, parentPID: 4_545, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )
    private static let stranger = process(
        pid: 6_161, parentPID: 1, startedAgo: 60, path: "/usr/bin/python3", basename: "python3"
    )
    private static let window = process(
        pid: 7_171, parentPID: 1, startedAgo: 600, path: DaemonFixture.windowPath, basename: "saqlume"
    )
    /// Codex's shared server, for the cases where window A is onto it.
    private static let codexServer = process(
        pid: 4_646, parentPID: 1, startedAgo: 3_400,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex"
    )

    private static func process(
        pid: Int32, parentPID: Int32, startedAgo: TimeInterval, path: String, basename: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid,
                startTime: UInt64(now.addingTimeInterval(-startedAgo).timeIntervalSince1970 * 1_000_000),
                uid: getuid()
            ),
            parentPID: parentPID,
            resolvedExecutablePath: path,
            cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0),
            residentBytes: 1_024,
            basename: basename
        )
    }

    private static func failureCode(
        _ body: () async throws -> HelperRouteResponse
    ) async -> String? {
        do {
            _ = try await body()
            return nil
        } catch {
            return (error as? any HelperRouteFailure)?.routeFailureCode ?? "\(error)"
        }
    }
}

/// A store that reads as empty and refuses every write, so a take is made
/// and not saved.
private struct RefusingLeaseStore: DeviceLeaseStore {
    struct Refused: Error {}

    func records() async throws -> [DeviceLeaseRecord] { [] }
    func write(_ record: DeviceLeaseRecord) async throws { throw Refused() }
}

/// A store that starts with the leases a test gives it and keeps what the
/// desk writes, so a test sees what a start left behind. Its reads fail
/// while `unreadable`.
private actor SeededLeaseStore: DeviceLeaseStore {
    struct Unreadable: Error {}

    private var rows: [String: DeviceLeaseRecord] = [:]
    private var unreadable = false

    init(_ leases: [DeviceLease]) {
        for lease in leases { rows[lease.device] = DeviceLeaseRecord(device: lease.device, lease: lease) }
    }

    func failReads(_ on: Bool) { unreadable = on }

    func records() async throws -> [DeviceLeaseRecord] {
        if unreadable { throw Unreadable() }
        return rows.values.sorted { $0.device < $1.device }
    }
    func write(_ record: DeviceLeaseRecord) async throws {
        rows[record.device] = record.isEmpty ? nil : record
    }
}

/// The process started as Codex's shared server, and every other one a
/// session, as `codex app-server` and the rest read.
private struct SharedServerAt: EphemeralArgumentClassifying {
    let pid: Int32

    func classify(identity: ProcessIdentity, resolvedExecutablePath: String) throws -> EphemeralArgumentVerdict? {
        EphemeralArgumentVerdict(vendor: nil, invocation: identity.pid == pid ? .sharedServer : .session)
    }
}

// MARK: - A Codex window on two threads after `/new`

extension DeviceLeaseRouteTests {
    /// Right after `/new` the cycle may see a Codex window on its old thread
    /// beside the new one (here: no cycle saw the new thread unwritten), and
    /// the window does not move yet. Its phone, still leased under the old
    /// thread, is its own to the new one: taking it again extends it, as
    /// any session's own lease, with no `held` and no holder named, the
    /// guard lets its commands through, and the next cycle, seeing the
    /// window on the new thread alone, hands the lease to it.
    func testACodexWindowOnBothThreadsAfterNewKeepsItsPhone() async throws {
        let fixture = try Self.fixture(sharedServer: true)
        defer { fixture.remove() }
        let started = Self.now.addingTimeInterval(-3_000)
        let first = LoadedAgentThread(id: Self.sessionA, cwd: "/private/project", loadedAt: started, name: nil)
        fixture.sessionMetadataNow.set(loaded: [first])
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )

        let fresh = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
        let written = LoadedAgentThread(
            id: fresh, cwd: "/private/project", loadedAt: Self.now.addingTimeInterval(-30), name: nil)
        fixture.sessionMetadataNow.set(loaded: [first, written])
        await running.daemon.runSamplingCycle()
        let (_, shape) = await running.daemon.sessionRegistry.sessionsAndShape()
        XCTAssertNotNil(shape.rootByThread[Self.sessionA.lowercased()], "the window is on the old thread")
        XCTAssertEqual(shape.rootByThread[fresh], shape.rootByThread[Self.sessionA.lowercased()],
                       "and on the new one")
        let unmoved = await running.daemon.deviceLeaseDesk?.snapshot().leases.first
        XCTAssertEqual(unmoved?.holder, .session(vendor: .codex, sessionID: Self.sessionA))

        let again = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA.naming(thread: fresh)
        )
        XCTAssertEqual(again.payload["result"], .string("extended"))
        XCTAssertNil(again.payload["holder"], "the phone is the caller's own")
        let described = try await running.daemon.handle(
            .describeDevices, context: Self.callerA.naming(thread: fresh))
        guard case let .array(devices)? = described.payload["devices"],
              case let .object(device)? = devices.first(where: {
                  if case let .object(entry) = $0 { return entry["device"] == .string(Self.phone) }
                  return false
              }),
              case let .object(lease)? = device["lease"] else {
            return XCTFail("describe_devices shows no lease: \(described.payload)")
        }
        XCTAssertEqual(lease["yours"], .bool(true))
        let mine = try await Self.check(running.daemon, session: fresh, [
            Self.touch("adb shell", device: Self.phone),
        ])
        XCTAssertEqual(mine.payload, ["verdict": .string("allow")])
        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases ?? []
        XCTAssertEqual(leases.count, 1)

        fixture.sessionMetadataNow.set(loaded: [written])
        await running.daemon.runSamplingCycle()
        let moved = await running.daemon.deviceLeaseDesk?.snapshot()
        XCTAssertEqual(moved?.leases.map(\.holder), [.session(vendor: .codex, sessionID: fresh)])
        XCTAssertEqual(moved?.queues.flatMap(\.value).count ?? 0, 0, "nobody queues behind the window")
        await running.runtime.shutdown()
    }

    /// The window drops its phone under the new thread while the cycle still
    /// sees it on both: the lease of its old thread goes, and no one else's
    /// would.
    func testACodexWindowOnBothThreadsAfterNewDropsItsPhone() async throws {
        let fixture = try Self.fixture(sharedServer: true)
        defer { fixture.remove() }
        let started = Self.now.addingTimeInterval(-3_000)
        let first = LoadedAgentThread(id: Self.sessionA, cwd: "/private/project", loadedAt: started, name: nil)
        fixture.sessionMetadataNow.set(loaded: [first])
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.phone)]), context: Self.callerA
        )
        let fresh = "019a1b2c-3d4e-7f60-8a9b-0c1d2e3f4a77"
        fixture.sessionMetadataNow.set(loaded: [
            first,
            LoadedAgentThread(
                id: fresh, cwd: "/private/project", loadedAt: Self.now.addingTimeInterval(-30), name: nil),
        ])
        await running.daemon.runSamplingCycle()

        let dropped = try await running.daemon.handle(
            .dropDevice(device: Self.phone), context: Self.callerA.naming(thread: fresh)
        )

        XCTAssertEqual(dropped.payload["result"], .string("dropped"))
        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases ?? []
        XCTAssertEqual(leases, [])
        await running.runtime.shutdown()
    }
}

// MARK: - Any of several devices (task 549)

extension DeviceLeaseRouteTests {
    private static let bothNames = JSONValue.array([.string("HisBible bench"), .string("HisBible 62")])
    private static let benchAndOff = JSONValue.array([.string("HisBible bench"), .string("iPhone 17")])

    /// The simulators of `threeSimulators`, with iPhone 17 booted or not.
    private static func simulators(seventeen booted: Bool) -> Data {
        guard booted else { return threeSimulators }
        let text = String(decoding: threeSimulators, as: UTF8.self)
        return Data(text.replacingOccurrences(
            of: "\"iPhone 17\", \"state\": \"Shutdown\"", with: "\"iPhone 17\", \"state\": \"Booted\"").utf8)
    }

    private static func cycle(_ running: RunningDaemon, times: Int = 2) async {
        for _ in 0..<times {
            await running.daemon.runSamplingCycle()
            await listingSettled(running)
        }
    }

    private static func queues(_ running: RunningDaemon) async -> [String: [LeaseHolder]] {
        await running.daemon.deviceLeaseDesk?.snapshot().queues.mapValues { $0.map(\.holder) } ?? [:]
    }

    func testSeveralDevicesAreOneToSixteenNamesAndNeverBesideDevice() throws {
        let names = (1...16).map { JSONValue.string("P\($0)") }
        guard case let .takeDevice(take) = try Self.take(["devices": .array(names)]) else { return XCTFail() }
        XCTAssertNil(take.device)
        XCTAssertEqual(take.devices, (1...16).map { "P\($0)" })
        XCTAssertEqual(
            try HelperRouteRequest.decode(kind: .dropDevice, payload: ["devices": .array([.string("P1")])]),
            .dropDevice(device: nil, devices: ["P1"]))
        let wrong: [[String: JSONValue]] = [
            ["devices": .array([])], ["devices": .array(names + [.string("P17")])], ["devices": .string("P1")],
            ["devices": .array([.number(1)])], ["devices": .array([.string("a  b")])],
            ["device": .string("P1"), "devices": .array([.string("P2")])],
        ]
        for payload in wrong {
            for kind in [HelperRouteKind.takeDevice, .dropDevice] {
                XCTAssertThrowsError(try HelperRouteRequest.decode(kind: kind, payload: payload), "\(payload)")
            }
        }
    }

    /// The whole way: it stands in both queues, gets the first that comes
    /// free, is told of it once, and leaves the other once it begins.
    func testASessionWaitsForEitherOfTwo() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second)]), context: Self.callerC)

        let queued = try await running.daemon.handle(
            try Self.take(["devices": Self.bothNames, "wait": .string("30m")]), context: Self.callerB)
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        XCTAssertNil(queued.payload["others"])
        let each = try XCTUnwrap(Self.objects(queued.payload["any_of"]))
        XCTAssertEqual(each.map { $0["device"] }, [.string(Self.bench.udid), .string(Self.second)])
        XCTAssertEqual(each.map { $0["title"] }, [.string("HisBible bench"), .string("HisBible 62")])
        for entry in each {
            XCTAssertEqual(entry["place"], .number(1))
            XCTAssertEqual(entry["waiting_count"], .number(1))
            XCTAssertNotNil(entry["holder"])
            XCTAssertNotNil(entry["until_local"])
            XCTAssertNil(entry["connected"])
        }
        await running.daemon.republishDeviceLeases()
        let shown = await running.daemon.shared.snapshot()?.deviceLeases ?? []
        XCTAssertEqual(shown.map { $0.waiting.map(\.among) }, [
            [["HisBible bench", "HisBible 62"]], [["HisBible bench", "HisBible 62"]],
        ])
        let described = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        let bench = Self.objects(described.payload["devices"])?.first { $0["device"] == .string(Self.bench.udid) }
        XCTAssertEqual(
            Self.objects(bench?["waiting"])?.first?["any_of"], .array([.string(Self.bench.udid), .string(Self.second)]))

        _ = try await running.daemon.handle(.dropDevice(device: nil), context: Self.callerC)
        let box = try await Self.grantBox(running)
        let note = try XCTUnwrap(box.read(vendor: .codex, sessionID: Self.sessionB))
        XCTAssertTrue(AgentNotices.isGrant(note, of: Self.second), note)
        XCTAssertTrue(note.contains("you wait for the others no more"), note)
        await running.daemon.republishDeviceLeases()
        let after = await running.daemon.shared.snapshot()?.deviceLeases ?? []
        XCTAssertEqual(after.first { $0.device == Self.bench.udid }?.waiting, [], "it is not shown to wait there")

        let begun = try await running.daemon.handle(try Self.take(["devices": Self.bothNames]), context: Self.callerB)
        XCTAssertEqual(begun.payload["result"], .string("extended"))
        XCTAssertEqual(begun.payload["device"], .string(Self.second))
        let left = await Self.queues(running)
        XCTAssertEqual(left, [:])
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.sessionB))
        await running.runtime.shutdown()
    }

    func testAGrantOfTheOnlyDeviceNamedSaysNothingOfOthers() {
        for language in AppLanguage.Resolved.allCases {
            let one = AgentNotices.grant(device: "P1", until: "12:28", in: language)
            let several = AgentNotices.grant(device: "P1", until: "12:28", ofSeveral: true, in: language)
            XCTAssertNotEqual(one, several)
            XCTAssertTrue(AgentNotices.isGrant(several, of: "P1"))
        }
    }

    /// Without `wait` nothing is queued; the answer names each, what else
    /// runs, and a call for one device tells how to wait for any.
    func testHeldSeveralAreAnsweredEachAndNothingIsQueued() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        let held = try await running.daemon.handle(
            try Self.take(["devices": Self.benchAndOff]), context: Self.callerB)
        XCTAssertEqual(held.payload["result"], .string("held"))
        let each = try XCTUnwrap(Self.objects(held.payload["any_of"]))
        XCTAssertEqual(each.map { $0["connected"] }, [nil, .bool(false)])
        XCTAssertEqual(each.map { $0["place"] }, [nil, nil])
        XCTAssertEqual(Self.objects(held.payload["others"])?.map { $0["device"] }, [.string(Self.second)])
        let queues = await Self.queues(running)
        XCTAssertEqual(queues, [:])

        let one = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerB)
        XCTAssertEqual(one.payload["hint"], .string(LiveHelperDaemon.anyOfHint))
        await running.runtime.shutdown()
    }

    /// A simulator shut down is waited for with the rest: the window has its
    /// queue though nobody holds it, and it is given once it is booted.
    func testASimulatorShutDownIsWaitedForAndGivenOnceItRuns() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let simctl = ListingLog(answer: Self.simulators(seventeen: false))
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: RunLog(), listing: simctl, simctl: true)
        let running = try await Self.start(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        let queued = try await running.daemon.handle(
            try Self.take(["devices": Self.benchAndOff, "wait": .string("30m")]), context: Self.callerB)
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        await Self.cycle(running)

        let snapshot = await running.daemon.shared.snapshot()
        let away = try XCTUnwrap(snapshot?.deviceQueues.first)
        XCTAssertEqual(snapshot?.deviceQueues.count, 1)
        XCTAssertEqual(away.device, "SEVENTEEN")
        XCTAssertEqual(away.title, "iPhone 17")
        XCTAssertEqual(away.platform, .ios)
        XCTAssertTrue(away.off)
        XCTAssertEqual(away.waiting.map(\.holder.name), ["lease-b"])
        XCTAssertEqual(away.waiting.first?.among, ["HisBible bench", "iPhone 17"])
        let described = try await running.daemon.handle(.describeDevices, context: Self.callerB)
        let off = Self.objects(described.payload["devices"])?.first { $0["device"] == .string("SEVENTEEN") }
        XCTAssertEqual(off?["state"], .string("out_of_reach"))
        XCTAssertEqual(off?["connected"], .bool(false))
        XCTAssertEqual(off?["kind"], .string("simulator"))
        XCTAssertEqual(off?["place"], .number(1))

        simctl.say(answer: Self.simulators(seventeen: true))
        await Self.cycle(running, times: 3)
        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases ?? []
        XCTAssertEqual(leases.first { $0.device == "SEVENTEEN" }?.claim, true)
        let after = await running.daemon.shared.snapshot()?.deviceQueues
        XCTAssertEqual(after, [])
        await running.runtime.shutdown()
    }

    /// One that waits for a single simulator is refused one shut down, as
    /// before, though others wait for it.
    func testOneDeviceShutDownIsStillRefusedThoughOthersWaitForIt() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["devices": Self.benchAndOff, "wait": .string("30m")]), context: Self.callerB)
        let refused = await Self.failureCode {
            try await running.daemon.handle(try Self.take(["device": .string("SEVENTEEN")]), context: Self.callerC)
        }
        XCTAssertEqual(refused, "no_such_device")
        await running.runtime.shutdown()
    }

    func testNothingIsQueuedForDevicesNoneOfWhichIsThere() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        func refusal(_ names: [String]) async -> DeviceLeaseRefusal? {
            do {
                _ = try await running.daemon.handle(
                    try Self.take(["devices": .array(names.map(JSONValue.string)), "wait": .string("30m")]),
                    context: Self.callerB)
                return nil
            } catch { return error as? DeviceLeaseRefusal }
        }
        let away = await refusal(["iPhone 17", "AIR-2"])
        XCTAssertEqual(away, .outOfReach(["SEVENTEEN", "AIR-2"]))
        XCTAssertEqual(away?.routeFailureCode, "devices_out_of_reach")
        let unknown = await refusal(["HisBible bench", "Pixel_9"])
        XCTAssertEqual(unknown, .noSuchDevices(["Pixel_9"]))
        XCTAssertEqual(unknown?.routeFailureCode, "no_such_device")
        XCTAssertEqual(unknown?.routeFailureMessage.contains("Pixel_9"), true)
        let queues = await Self.queues(running)
        XCTAssertEqual(queues, [:])
        let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases
        XCTAssertEqual(leases, [])
        await running.runtime.shutdown()
    }

    /// Two names of one device are one, and one device is a plain call.
    func testTwoNamesOfOneDeviceAreOne() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        let queued = try await running.daemon.handle(
            try Self.take([
                "devices": .array([.string("HisBible bench"), .string(Self.bench.udid)]), "wait": .string("30m"),
            ]), context: Self.callerB)
        XCTAssertEqual(queued.payload["result"], .string("queued"))
        XCTAssertEqual(queued.payload["place"], .number(1), "answered as a call for one device")
        XCTAssertNil(queued.payload["any_of"])
        await running.runtime.shutdown()
    }

    /// Giving up one leaves the rest and says so; one shut down goes by its
    /// name though no list has it; several go at once.
    func testGivingUpOneOfThemAndThenAll() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let running = try await Self.startWithSimulators(fixture)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
        _ = try await running.daemon.handle(
            try Self.take(["device": .string(Self.second)]), context: Self.callerC)
        let all = JSONValue.array([.string("HisBible bench"), .string("HisBible 62"), .string("iPhone 17")])
        _ = try await running.daemon.handle(
            try Self.take(["devices": all, "wait": .string("30m")]), context: Self.callerB)

        let one = try await running.daemon.handle(.dropDevice(device: "iPhone 17"), context: Self.callerB)
        XCTAssertEqual(one.payload, [
            "result": .string("unqueued"), "device": .string("SEVENTEEN"),
            "still_waiting_for": .array([.string(Self.second), .string(Self.bench.udid)].sorted {
                if case let .string(a) = $0, case let .string(b) = $1 { a < b } else { false }
            }),
        ])
        let unknown = await Self.failureCode {
            try await running.daemon.handle(
                .dropDevice(device: nil, devices: ["HisBible 62", "Pixel_9"]), context: Self.callerB)
        }
        XCTAssertEqual(unknown, "no_such_device")
        let kept = await Self.queues(running)
        XCTAssertEqual(kept.count, 2, "nothing is let go of when a name is unknown")

        let rest = try await running.daemon.handle(
            .dropDevice(device: nil, devices: ["HisBible bench", "HisBible 62"]), context: Self.callerB)
        XCTAssertEqual(
            Self.objects(rest.payload["devices"])?.map { $0["result"] }, [.string("unqueued"), .string("unqueued")])
        let left = await Self.queues(running)
        XCTAssertEqual(left, [:])
        await running.runtime.shutdown()
    }

    /// An iPhone on no cable is reached by Xcode's word alone, with the
    /// devices block shut: asked for before the call is refused, and once a
    /// minute while it is waited for.
    func testAnIphoneOnlyXcodeReachesIsTakenAndGiven() async throws {
        for waited in [false, true] {
            let fixture = try Self.fixture()
            defer { fixture.remove() }
            var phone = CoreDeviceActionsTests.device(
                Self.udid, mode: "enabled", tunnel: "disconnected", transport: "localNetwork")
            phone["identifier"] = Self.coreDeviceIdentifier
            let runs = RunLog(writing: try CoreDeviceActionsTests.listing([phone]))
            fixture.coreDevice = try stagedCoreDevice(
                in: fixture.root, runs: runs, listing: ListingLog(answer: Self.threeSimulators), simctl: true)
            let running = try await Self.start(fixture)
            func asked() -> Int { runs.calls.filter { $0.arguments.starts(with: ["list", "devices"]) }.count }
            XCTAssertEqual(asked(), 0)
            if waited {
                _ = try await running.daemon.handle(
                    try Self.take(["device": .string(Self.bench.udid)]), context: Self.callerA)
                let queued = try await running.daemon.handle(
                    try Self.take([
                        "devices": .array([.string(Self.bench.udid), .string(Self.udid)]), "wait": .string("30m"),
                    ]), context: Self.callerB)
                XCTAssertEqual(queued.payload["result"], .string("queued"))
                await Self.cycle(running, times: 3)
                let leases = await running.daemon.deviceLeaseDesk?.snapshot().leases ?? []
                XCTAssertEqual(leases.first { $0.device == Self.udid }?.claim, true)
            } else {
                let taken = try await running.daemon.handle(
                    try Self.take(["devices": .array([.string("iPhone 17"), .string(Self.udid)])]),
                    context: Self.callerB)
                XCTAssertEqual(taken.payload["result"], .string("taken"))
                XCTAssertEqual(taken.payload["device"], .string(Self.udid))
            }
            XCTAssertEqual(asked(), 1)
            await running.runtime.shutdown()
        }
    }

    /// Xcode reached the iPhone while the devices block was open; the block is
    /// shut and the phone unplugged since. The word is old, so Xcode is asked
    /// again before the phone is chosen, and a fresh one is gone by.
    func testAnIphoneXcodeReachedBeforeIsAskedOfAgain() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        func listing(_ transport: String?) throws -> Data {
            var phone = CoreDeviceActionsTests.device(
                Self.udid, mode: "enabled", tunnel: transport == nil ? "unavailable" : "disconnected",
                transport: transport)
            phone["identifier"] = Self.coreDeviceIdentifier
            return try CoreDeviceActionsTests.listing([phone])
        }
        let runs = RunLog(writing: try listing("wired"))
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: runs, listing: ListingLog(answer: Self.threeSimulators), simctl: true)
        let running = try await Self.start(fixture)
        func asked() -> Int { runs.calls.filter { $0.arguments.starts(with: ["list", "devices"]) }.count }
        let set = JSONValue.array([.string(Self.udid), .string(Self.bench.udid)])
        _ = try await running.daemon.handle(.describeIos, context: Self.callerC)
        XCTAssertEqual(asked(), 1)
        let first = try await running.daemon.handle(try Self.take(["devices": set]), context: Self.callerB)
        XCTAssertEqual(first.payload["device"], .string(Self.udid))
        XCTAssertEqual(asked(), 1, "said a moment ago")
        _ = try await running.daemon.handle(.dropDevice(device: Self.udid), context: Self.callerB)

        runs.say(try listing(nil))
        fixture.clock.advance(by: 3600)
        let later = try await running.daemon.handle(try Self.take(["devices": set]), context: Self.callerB)
        XCTAssertEqual(later.payload["result"], .string("taken"))
        XCTAssertEqual(later.payload["device"], .string(Self.bench.udid))
        XCTAssertEqual(asked(), 2)
        await running.runtime.shutdown()
    }

    /// The Mac slept while the devices were being listed: what adb said
    /// before the sleep is as old as the sleep.
    func testAListingIsAsOldAsItsBeginning() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let simctl = ListingLog(answer: Self.threeSimulators)
        fixture.coreDevice = try stagedCoreDevice(in: fixture.root, runs: RunLog(), listing: simctl, simctl: true)
        let running = try await Self.start(fixture)
        let (clock, state) = (fixture.clock, running.daemon.deviceLeaseState)
        // The start lists beside its cycle, and that listing would sleep too.
        await Self.listingSettled(running)
        let began = clock.now()
        simctl.during { clock.advance(by: 3600) }
        _ = try await running.daemon.leasablePhones()
        XCTAssertEqual(clock.now(), began.addingTimeInterval(3600))
        XCTAssertEqual(state.listedAt, began)
        XCTAssertNil(state.reaches(Self.phone, at: clock.now()))
        await running.runtime.shutdown()
    }

    /// Two simulators of one name are told apart in the set a session waits
    /// for, as the rows of their queues are.
    func testDevicesOfOneNameAreToldApartInTheSetWaitedFor() async throws {
        let fixture = try Self.fixture()
        defer { fixture.remove() }
        let text = String(decoding: Self.threeSimulators, as: UTF8.self)
        fixture.coreDevice = try stagedCoreDevice(
            in: fixture.root, runs: RunLog(),
            listing: ListingLog(answer: Data(text.replacingOccurrences(
                of: "\"HisBible 62\"", with: "\"HisBible bench\"").utf8)),
            simctl: true)
        let running = try await Self.start(fixture)
        for (name, caller) in [(Self.bench.udid, Self.callerA), (Self.second, Self.callerC)] {
            _ = try await running.daemon.handle(try Self.take(["device": .string(name)]), context: caller)
        }
        _ = try await running.daemon.handle(
            try Self.take([
                "devices": .array([.string(Self.bench.udid), .string(Self.second), .string("iPhone 17")]),
                "wait": .string("30m"),
            ]), context: Self.callerB)
        await Self.cycle(running)
        let leases = await running.daemon.shared.snapshot()?.deviceLeases ?? []
        XCTAssertEqual(leases.count, 2)
        for lease in leases {
            XCTAssertEqual(lease.title, "HisBible bench")
            XCTAssertEqual(lease.waiting.first?.among, [
                "HisBible bench · \(Self.bench.udid)", "HisBible bench · \(Self.second)", "iPhone 17",
            ])
        }
        await running.runtime.shutdown()
    }

    /// What the queue goes by while the list of the devices is old: nothing
    /// is said for a minute, and then the old list, or none, is.
    func testAnOldListingSaysNothingForAMinute() {
        let state = DeviceLeaseState()
        func at(_ seconds: TimeInterval) -> Date { Self.now.addingTimeInterval(seconds) }
        XCTAssertNil(state.reaches("P1", at: at(0)), "the helper has just started")
        XCTAssertNil(state.reaches("P1", at: at(59)))
        XCTAssertEqual(state.reaches("P1", at: at(60)), true, "no list at all: as for a request of one device")

        let here = LeasablePhone(key: "P1", platform: .android, names: ["P1"], title: nil, connected: true)
        state.set(phones: [here], at: at(100))
        XCTAssertEqual(state.reaches("P1", at: at(130)), true)
        XCTAssertEqual(state.reaches("P2", at: at(130)), false)
        XCTAssertNil(state.reaches("P2", at: at(131)), "the Mac slept, or adb hangs")
        XCTAssertNil(state.reaches("P2", at: at(190)))
        XCTAssertEqual(state.reaches("P2", at: at(191)), false)
        XCTAssertEqual(state.reaches("P1", at: at(191)), true)

        state.set(phones: [here], at: at(200))
        state.set(pace: WatchPace(every: 40))
        XCTAssertEqual(state.reaches("P1", at: at(280)), true, "two cycles of a slow pace")
        XCTAssertNil(state.reaches("P1", at: at(281)))
    }

    /// Each listing takes longer than one is fresh for: the queues wait a
    /// minute and then go by them, rather than wait for good.
    func testListingsSlowEachTimeDoNotHoldTheQueues() {
        let state = DeviceLeaseState()
        func at(_ seconds: TimeInterval) -> Date { Self.now.addingTimeInterval(seconds) }
        let here = LeasablePhone(key: "P1", platform: .android, names: ["P1"], title: nil, connected: true)
        XCTAssertNil(state.reaches("P1", at: at(0)))
        state.set(phones: [here], at: at(0), till: at(40), listing: state.beginPhoneListing())
        XCTAssertNil(state.reaches("P1", at: at(40)))
        state.set(phones: [here], at: at(41), till: at(81), listing: state.beginPhoneListing())
        XCTAssertEqual(state.reaches("P1", at: at(81)), true)
    }
}
