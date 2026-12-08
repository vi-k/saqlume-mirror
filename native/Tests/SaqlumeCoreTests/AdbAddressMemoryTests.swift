import Foundation
import XCTest
@testable import SaqlumeCore

/// The address a phone answered at, kept because the server does not keep
/// itself: it vanished three times on 2026-09-21, and each time the phone was
/// still listening on 5555 with nothing to tell the panel where.
final class AdbAddressMemoryTests: XCTestCase {
    func testTheLastAddressThatWorkedReplacesThePreviousOne() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let first = RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        )
        let second = RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.15.7:5555",
            rememberedAt: Date(timeIntervalSince1970: 2)
        )

        try await store.rememberAdbAddress(first)
        try await store.rememberAdbAddress(second)

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [second])
    }

    /// Who made the phone stays beside its address, so the card of a phone that
    /// has gone still says it — `015_adb_device_manufacturer.sql`.
    func testTheMakerIsRememberedWithTheAddress() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let xiaomi = RememberedAdbAddress(
            serial: "6xu8r8mzvgvomzhu",
            model: "24117RN76O",
            manufacturer: "Xiaomi",
            address: "192.168.16.248:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        )

        try await store.rememberAdbAddress(xiaomi)

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [xiaomi])
    }

    /// And the name it goes by and its Android, so that the row of a phone that
    /// has gone is not back to `SM_A556E` — the owner's word of 2026-10-14,
    /// «имя показывать и в ряду и в карточке».
    func testTheNameAndTheAndroidAreRememberedWithTheAddress() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let samsung = RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y",
            model: "SM_A556E",
            said: AdbPhoneSays(maker: "samsung", name: "Galaxy A55 5G", release: "16", sdk: 36),
            address: "192.168.15.157:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        )

        try await store.rememberAdbAddress(samsung)

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [samsung])
        XCTAssertEqual(remembered.first?.said.name, "Galaxy A55 5G")
        XCTAssertEqual(remembered.first?.androidSdk, 36)
    }

    func testTwoPhonesKeepARowEach() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }

        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "ONE", model: nil, address: "192.168.14.1:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "TWO", model: "Pixel", address: "192.168.14.2:5555",
            rememberedAt: Date(timeIntervalSince1970: 2)
        ))

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered.map(\.serial), ["TWO", "ONE"])
        XCTAssertEqual(remembered.first?.model, "Pixel")
    }

    /// One phone can arrive here under two names: the serial printed on its
    /// back, which both presses go to the trouble of learning, and the address,
    /// which is all there is for a phone that would not say the first. Both name
    /// one place, and two rows for one place put the same sentence twice in the
    /// panel. Found in the live database on 2026-09-22 with exactly these two
    /// rows in it — and this is also how a row written under an IP before the
    /// reconnect learnt to ask gives way to the phone's own name.
    func testOneAddressKeepsOneRowEvenUnderASecondName() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }

        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "192.168.14.184:5555",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        let byItsCableSerial = RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 2)
        )
        try await store.rememberAdbAddress(byItsCableSerial)

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [byItsCableSerial])
    }

    /// The two rows the live database still held on 2026-09-22, written before
    /// the rule above existed. They are not merely a repeated line: the panel
    /// keys a remembered row by its address, so two of them are siblings under
    /// one key. The read keeps the one that worked last.
    func testTwoOldRowsAtOneAddressReachThePanelAsOne() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let write = """
            INSERT INTO adb_device_addresses (serial, model, address, remembered_at)
            VALUES (?, ?, ?, ?)
            """
        try await store.connection.execute(write, parameters: [
            .text("192.168.14.184:5555"), .text("SM_A556E"),
            .text("192.168.14.184:5555"), .double(1),
        ])
        try await store.connection.execute(write, parameters: [
            .text("RZCX61HDS1H"), .text("SM_A556E"),
            .text("192.168.14.184:5555"), .double(2),
        ])

        let remembered = try await store.rememberedAdbAddresses()

        XCTAssertEqual(remembered.map(\.serial), ["RZCX61HDS1H"])
    }

    /// The same rule where there is no database to keep it — the store the
    /// helper falls back to is keyed by name rather than by place, so without
    /// this a phone that has begun answering with its own serial would leave
    /// the row it had under an IP standing beside the new one.
    func testTheFallbackMemoryAlsoKeepsOneRowPerAddress() async {
        let memory = BoundedMemoryPersistence()
        await memory.rememberAdbAddress(RememberedAdbAddress(
            serial: "192.168.14.184:5555",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        let byItsOwnSerial = RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 2)
        )

        await memory.rememberAdbAddress(byItsOwnSerial)

        let remembered = await memory.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [byItsOwnSerial])
    }

    /// The whole reason this lives in the database rather than in a field of
    /// the running helper.
    func testAnAddressOutlivesTheHelperThatLearntIt() async throws {
        let home = temporaryHome()
        let learnt = RememberedAdbAddress(
            serial: "RZCX61HDS1H",
            model: "SM_A556E",
            address: "192.168.14.184:5555",
            rememberedAt: Date(timeIntervalSince1970: 1)
        )

        let first = try await PersistentPersistence.open(at: home)
        try await first.rememberAdbAddress(learnt)
        close(first)

        let second = try await PersistentPersistence.open(at: home)
        defer { close(second) }
        let remembered = try await second.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [learnt])
    }

    /// The press that takes a phone out of the block, by the owner's word of
    /// 2026-09-23: «если я хочу удалить устаревший телефон, что делать?».
    /// Nothing prunes this table — an address is useful exactly when nothing
    /// else knows it — so the only way out was a row he could not reach.
    ///
    /// By place rather than by name, because the row he presses is a place: the
    /// panel keys it by the address, and the table can hold an older row at the
    /// same address under another name. Forgetting the one he sees and leaving
    /// its shadow behind would put the row back on the next read.
    func testForgettingAnAddressTakesEveryRowStandingAtIt() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let write = """
            INSERT INTO adb_device_addresses (serial, model, address, remembered_at)
            VALUES (?, ?, ?, ?)
            """
        try await store.connection.execute(write, parameters: [
            .text("192.168.14.184:5555"), .text("SM_A556E"),
            .text("192.168.14.184:5555"), .double(1),
        ])
        try await store.connection.execute(write, parameters: [
            .text("RZCX61HDS1H"), .text("SM_A556E"),
            .text("192.168.14.184:5555"), .double(2),
        ])

        try await store.forgetAdbAddress("192.168.14.184:5555")

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [])
    }

    /// And only that one: the other phone is still somewhere, and its address
    /// is the only way back to it.
    func testForgettingOneAddressLeavesTheOtherPhoneAlone() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let kept = RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y", model: "SM_A556E",
            address: "192.168.15.157:5555", rememberedAt: Date(timeIntervalSince1970: 2)
        )
        try await store.rememberAdbAddress(RememberedAdbAddress(
            serial: "RZCX61HDS1H", model: "SM_A556E",
            address: "192.168.14.184:5555", rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        try await store.rememberAdbAddress(kept)

        try await store.forgetAdbAddress("192.168.14.184:5555")

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [kept])
    }

    /// Forgetting an address nobody remembers is not a failure: the row may
    /// have gone between the press and the answer, and a press that changed
    /// nothing has nothing to report.
    func testForgettingAnAddressNobodyRemembersIsQuiet() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }

        try await store.forgetAdbAddress("192.168.14.184:5555")

        let remembered = try await store.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [])
    }

    /// The same press where there is no database to keep it.
    func testTheFallbackMemoryForgetsByPlaceToo() async {
        let memory = BoundedMemoryPersistence()
        let kept = RememberedAdbAddress(
            serial: "RZCXC0LYZ8Y", model: "SM_A556E",
            address: "192.168.15.157:5555", rememberedAt: Date(timeIntervalSince1970: 2)
        )
        await memory.rememberAdbAddress(RememberedAdbAddress(
            serial: "RZCX61HDS1H", model: "SM_A556E",
            address: "192.168.14.184:5555", rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        await memory.rememberAdbAddress(kept)

        await memory.forgetAdbAddress("192.168.14.184:5555")

        let remembered = await memory.rememberedAdbAddresses()
        XCTAssertEqual(remembered, [kept])
    }

    /// The same press on an iPhone: by the UDID, and only that phone. The
    /// table is `ios_device_names`, which lives here beside the addresses
    /// because both are what the devices block keeps of a phone it cannot see.
    func testForgettingAnIphoneTakesOnlyItsRow() async throws {
        let home = temporaryHome()
        let store = try await PersistentPersistence.open(at: home)
        defer { close(store) }
        let kept = RememberedIosDevice(
            udid: "00008030-000A1B2C3D4E5F60",
            details: IosDeviceDetails(name: "iPad", model: nil, systemVersion: nil),
            rememberedAt: Date(timeIntervalSince1970: 2)
        )
        try await store.rememberIosDevice(RememberedIosDevice(
            udid: "00008110-001600DE0E0B801E",
            details: IosDeviceDetails(
                name: "iPhone (nashol)", model: "iPhone 13 mini", systemVersion: "26.6.2"
            ),
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))
        try await store.rememberIosDevice(kept)

        try await store.forgetIosDevice("00008110-001600DE0E0B801E")
        // Twice: the second press finds nothing, and says nothing about it.
        try await store.forgetIosDevice("00008110-001600DE0E0B801E")

        let remembered = try await store.rememberedIosDevices()
        XCTAssertEqual(remembered, [kept])
    }

    func testTheFallbackMemoryForgetsAnIphoneToo() async {
        let memory = BoundedMemoryPersistence()
        await memory.rememberIosDevice(RememberedIosDevice(
            udid: "00008110-001600DE0E0B801E",
            details: IosDeviceDetails(name: "iPhone (nashol)", model: nil, systemVersion: nil),
            rememberedAt: Date(timeIntervalSince1970: 1)
        ))

        await memory.forgetIosDevice("00008110-001600DE0E0B801E")

        let remembered = await memory.rememberedIosDevices()
        XCTAssertEqual(remembered, [])
    }

    private func temporaryHome() -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("adb-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root.appendingPathComponent("saqlume.sqlite3")
    }

    private func close(_ store: PersistentPersistence) {
        let connection = store.connection
        Task { await connection.close() }
    }
}
