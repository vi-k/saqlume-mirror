import XCTest

@testable import SaqlumeCore

/// How the guard finds a phone by a name no phone goes by exactly: the way
/// the tool in the command reads it (2026-11-27).
final class PhoneSpellingTests: XCTestCase {
    private static let phone = LeasablePhone(
        key: "R5CX61HDS1H", platform: .android, names: ["R5CX61HDS1H", "192.168.1.5:5555"],
        title: "Galaxy A55 5G", connected: true,
        spellings: [
            "SM_A556E", "SM A556E", "model:SM_A556E", "product:a55xnsxx", "device:a55x", "usb:1-1",
        ]
    )
    private static let phone2 = LeasablePhone(
        key: "R5CX61HDS2J", platform: .android, names: ["R5CX61HDS2J", "192.168.1.6:5555"],
        title: "SM_A356E", connected: true, spellings: ["SM_A356E", "SM A356E", "model:SM_A356E"]
    )
    private static let iPhone = LeasablePhone(
        key: "00008110-001A2B3C4D5E6F70", platform: .ios,
        names: ["00008110-001A2B3C4D5E6F70", "5D3C8F0A-1B2C-4D5E-8F90-A1B2C3D4E5F6"],
        title: "Ivan's iPhone", connected: true,
        spellings: [
            "7365887390543728", "F2LXK0ABCDEF", "ivans-iphone.coredevice.local", "ivans-iphone",
        ]
    )
    private static let phones = [phone, phone2, iPhone]

    private func keys(_ name: String, _ reader: PhoneSpelling.Reader) -> [String] {
        PhoneSpelling.phones(named: name, by: reader, among: Self.phones).map(\.key)
    }

    func testTheToolIsReadFromWhatTheBridgeSays() {
        XCTAssertEqual(PhoneSpelling.reader(of: "flutter run"), .flutter)
        XCTAssertEqual(PhoneSpelling.reader(of: "flutter install"), .flutter)
        XCTAssertEqual(PhoneSpelling.reader(of: "adb shell"), .adb)
        XCTAssertEqual(PhoneSpelling.reader(of: "gradlew connected"), .adb)
        XCTAssertEqual(PhoneSpelling.reader(of: "devicectl device process launch"), .exact)
        XCTAssertEqual(PhoneSpelling.reader(of: "xcodebuild -destination name=…"), .exact)
        XCTAssertEqual(PhoneSpelling.reader(of: "simctl install"), .exact)
    }

    /// flutter's `-d`: case-blind, exactly first, then by the start of an id
    /// or a name — every phone that starts so.
    func testFlutterReadsCaseBlindExactlyThenByPrefix() {
        XCTAssertEqual(keys("r5cx61hds1h", .flutter), [Self.phone.key])
        XCTAssertEqual(keys("r5cx61hds2", .flutter), [Self.phone2.key])
        XCTAssertEqual(keys("r5cx", .flutter), [Self.phone.key, Self.phone2.key])
        XCTAssertEqual(keys("sm a556e", .flutter), [Self.phone.key])
        XCTAssertEqual(keys("ivan's", .flutter), [Self.iPhone.key])
        XCTAssertEqual(keys("00008110", .flutter), [Self.iPhone.key])
        XCTAssertEqual(keys("sm a", .flutter), [Self.phone.key, Self.phone2.key])
        XCTAssertEqual(keys("macos", .flutter), [])
        XCTAssertEqual(keys("chrome", .flutter), [])
    }

    /// A name one phone has exactly is that phone, though it starts another's.
    func testFlutterTakesTheExactNameBeforeAnyPrefix() {
        let short = LeasablePhone(
            key: "ABC", platform: .android, names: ["ABC"], title: nil, connected: true)
        let long = LeasablePhone(
            key: "ABCD", platform: .android, names: ["ABCD"], title: nil, connected: true)
        let found = PhoneSpelling.phones(named: "abc", by: .flutter, among: [long, short])
        XCTAssertEqual(found.map(\.key), ["ABC"])
    }

    /// adb's `-s`: nothing by its start; a network phone by
    /// `[tcp:|udp:]host[:port]`, the port left out meaning its own; the
    /// `usb:`, `product:`, `model:` and `device:` the server lists. Case is
    /// let go of here too, as everywhere in the guard: a name the tool would
    /// not take costs a denial, a name it would take and the guard missed
    /// costs a held phone.
    func testAdbReadsItsOwnTargets() {
        XCTAssertEqual(keys("r5cx", .adb), [])
        XCTAssertEqual(keys("r5cx61hds1h", .adb), [Self.phone.key])
        XCTAssertEqual(keys("tcp:192.168.1.5:5555", .adb), [Self.phone.key])
        XCTAssertEqual(keys("udp:192.168.1.5:5555", .adb), [Self.phone.key])
        XCTAssertEqual(keys("tcp:192.168.1.5", .adb), [Self.phone.key])
        XCTAssertEqual(keys("192.168.1.5", .adb), [Self.phone.key])
        XCTAssertEqual(keys("192.168.1.5:5556", .adb), [])
        XCTAssertEqual(keys("192.168.1", .adb), [])
        XCTAssertEqual(keys("usb:1-1", .adb), [Self.phone.key])
        XCTAssertEqual(keys("model:SM_A556E", .adb), [Self.phone.key])
        XCTAssertEqual(keys("product:a55xnsxx", .adb), [Self.phone.key])
        XCTAssertEqual(keys("device:a55x", .adb), [Self.phone.key])
    }

    /// devicectl, xcodebuild, simctl: every spelling, case-blind, and
    /// nothing by its start.
    func testOtherToolsReadEverySpellingCaseBlind() {
        XCTAssertEqual(keys("ivan's iphone", .exact), [Self.iPhone.key])
        XCTAssertEqual(keys("7365887390543728", .exact), [Self.iPhone.key])
        XCTAssertEqual(keys("f2lxk0abcdef", .exact), [Self.iPhone.key])
        XCTAssertEqual(keys("Ivans-iPhone.coredevice.local", .exact), [Self.iPhone.key])
        XCTAssertEqual(keys("5d3c8f0a-1b2c-4d5e-8f90-a1b2c3d4e5f6", .exact), [Self.iPhone.key])
        XCTAssertEqual(keys("ivan", .exact), [])
        XCTAssertEqual(keys("192.168.1.5", .exact), [])
    }

    /// `cleanAdbDeviceName` of flutter 3.50: what `flutter devices` calls an
    /// Android phone, from the model adb lists.
    func testFlutterNamesAnAndroidPhoneByItsModel() {
        XCTAssertEqual(PhoneSpelling.flutterName(ofModel: "SM_A556E"), "SM A556E")
        XCTAssertEqual(PhoneSpelling.flutterName(ofModel: "sdk_gphone64_arm64"), "sdk gphone64 arm64")
        XCTAssertEqual(PhoneSpelling.flutterName(ofModel: "Android_SDK___x86"), "Android SDK, x86")
        XCTAssertEqual(PhoneSpelling.flutterName(ofModel: "_Pixel__7_"), "Pixel 7")
    }

    /// An ECID as devicectl may be handed it: in decimal, or in hex with and
    /// without `0x` and the zeros a UDID pads it with.
    func testAnEcidIsSpelledEveryWayItIsWritten() {
        XCTAssertEqual(
            PhoneSpelling.ecid(0x001A_2B3C_4D5E_6F70),
            [
                "7365887390543728",
                "1a2b3c4d5e6f70", "0x1a2b3c4d5e6f70",
                "001a2b3c4d5e6f70", "0x001a2b3c4d5e6f70",
            ])
    }

    /// An apostrophe is one whichever is typed: the iPhone calls itself with
    /// U+2019, the agent may type the ASCII one, and the other way round.
    func testAnApostropheIsOneWhicheverIsTyped() {
        let curly = LeasablePhone(
            key: "00008110-000A1B2C3D4E5F60", platform: .ios, names: ["00008110-000A1B2C3D4E5F60"],
            title: "Ivan\u{2019}s iPhone", connected: true
        )
        let phones = [Self.phone, curly, Self.iPhone]
        func keys(_ name: String, _ reader: PhoneSpelling.Reader) -> [String] {
            PhoneSpelling.phones(named: name, by: reader, among: phones).map(\.key)
        }
        XCTAssertEqual(keys("Ivan's iPhone", .exact), [curly.key, Self.iPhone.key])
        XCTAssertEqual(keys("ivan\u{2018}s iphone", .flutter), [curly.key, Self.iPhone.key])
        XCTAssertEqual(keys("Ivan\u{02BC}s", .flutter), [curly.key, Self.iPhone.key])
        XCTAssertEqual(keys("Ivans iPhone", .exact), [])
    }

    /// A DNS name CoreDevice lists, whole and by its first label.
    func testAHostnameIsSpelledWholeAndByItsFirstLabel() {
        XCTAssertEqual(
            PhoneSpelling.hostnames(["Ivans-iPhone.coredevice.local", "", "."]),
            ["Ivans-iPhone.coredevice.local", "Ivans-iPhone"]
        )
    }
}
