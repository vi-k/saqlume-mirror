#if os(Linux)
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest
@testable import SaqlumeCore

/// The machine's counters, battery and heat from `/proc` and `/sys`, on a
/// root of files a case writes (task 109).
final class LinuxHostMetricsTests: XCTestCase {
    private func root() throws -> URL {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("sys-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
        return made
    }

    private func write(_ files: [String: String], under root: URL) throws {
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (text + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - /proc

    func testTheProcessorIsUserNiceSystemAndIdle() {
        let stat = "cpu  100 5 30 800 20 3 2 1 7 0\ncpu0 50 2 15 400 10 1 1 0 3 0\nintr 1 2\n"
        XCTAssertEqual(
            LinuxHostCounters.cpu(stat),
            LinuxHostCounters.CPU(user: 100, nice: 5, system: 36, idle: 820))
        XCTAssertNil(LinuxHostCounters.cpu("intr 1\n"))
    }

    func testMemoryIsTotalAndAvailable() {
        let meminfo = "MemTotal:       16000000 kB\nMemFree:  1000 kB\nMemAvailable:    6000000 kB\n"
        XCTAssertEqual(
            LinuxHostCounters.memory(meminfo),
            LinuxHostCounters.Memory(totalKiB: 16_000_000, availableKiB: 6_000_000))
        XCTAssertNil(LinuxHostCounters.memory("MemTotal: 100 kB\n"), "a kernel before 3.14 says no estimate")
    }

    func testPressureIsSomeAndFullOverTenSeconds() {
        func psi(_ some: Double, _ full: Double) -> String {
            "some avg10=\(some) avg60=0.00 avg300=0.00 total=1\nfull avg10=\(full) avg60=0.00 avg300=0.00 total=1"
        }
        XCTAssertEqual(LinuxHostCounters.pressure(psi(0.5, 0)), .normal)
        XCTAssertEqual(LinuxHostCounters.pressure(psi(10, 2)), .warning)
        XCTAssertEqual(LinuxHostCounters.pressure(psi(40, 10)), .critical)
        XCTAssertEqual(LinuxHostCounters.pressure(nil), .unknown, "no PSI in this kernel")
    }

    /// The sample as the helper takes it, used memory being what the
    /// kernel cannot give back without swapping.
    func testASampleIsMadeFromAFakeMachine() throws {
        let made = try root()
        try write([
            "proc/stat": "cpu  100 0 100 800 0 0 0 0 0 0",
            "proc/meminfo": "MemTotal: 1000 kB\nMemAvailable: 250 kB",
            "proc/vmstat": "pswpin 3\npswpout 2",
            "proc/pressure/memory": "some avg10=12.00 avg60=0 avg300=0 total=9\nfull avg10=0.00 avg60=0 avg300=0 total=0",
        ], under: made)
        let counters = LinuxHostCounters(
            proc: ProcFileSystem(root: made.appendingPathComponent("proc").path),
            system: made.appendingPathComponent("sys").path,
            disk: DiskMonitor(readCapacity: { DiskCapacity(freeBytes: 50, totalBytes: 200) }))
        let provider = LinuxHostMetricsProvider(counters: counters)
        _ = try provider.sample()
        try write(["proc/stat": "cpu  250 0 150 900 0 0 0 0 0 0"], under: made)

        let sample = try provider.sample()

        XCTAssertEqual(sample.memoryTotalBytes, 1_024_000)
        XCTAssertEqual(sample.memoryUsedBytes, 768_000)
        XCTAssertEqual(sample.memoryAvailableBytes, 256_000)
        XCTAssertEqual(sample.memoryCompressedBytes, 0)
        XCTAssertEqual(sample.memoryPressure, .warning)
        XCTAssertEqual(sample.thermalState, .unknown)
        XCTAssertEqual(sample.cpuPercent.percent, 200.0 / 300.0 * 100, accuracy: 0.001)
        XCTAssertEqual(sample.diskFreePercent, 25)
    }

    func testTheRealMachineGivesASample() throws {
        let provider = LinuxHostMetricsProvider()
        _ = try provider.sample()
        let sample = try provider.sample()
        XCTAssertGreaterThan(sample.memoryTotalBytes, 0)
        XCTAssertLessThanOrEqual(sample.memoryUsedBytes, sample.memoryTotalBytes)
        XCTAssertGreaterThan(sample.userProcessCount, 0)
        XCTAssertNotEqual(sample.memoryPressure, .unknown, "Fedora's kernel has PSI")
    }

    // MARK: - Heat

    private func zone(_ index: Int, temp: Int, trips: [(String, Int)]) -> [String: String] {
        var files = ["thermal_zone\(index)/temp": "\(temp)", "thermal_zone\(index)/type": "acpitz"]
        for (number, trip) in trips.enumerated() {
            files["thermal_zone\(index)/trip_point_\(number)_type"] = trip.0
            files["thermal_zone\(index)/trip_point_\(number)_temp"] = "\(trip.1)"
        }
        return files
    }

    func testTheHottestZoneAgainstItsTripsIsTheLevel() throws {
        let made = try root()
        try write(zone(0, temp: 50000, trips: [("passive", 80000), ("critical", 105000)]), under: made)
        let zones = LinuxThermalZones(root: made.path)
        XCTAssertEqual(zones.level(), .nominal)

        try write(zone(1, temp: 91000, trips: [("active", 60000), ("passive", 90000), ("hot", 95000)]), under: made)
        XCTAssertEqual(zones.level(), .fair)

        try write(zone(2, temp: 99000, trips: [("hot", 95000), ("critical", 110000)]), under: made)
        XCTAssertEqual(zones.level(), .serious)

        try write(zone(0, temp: 106000, trips: [("passive", 80000), ("critical", 105000)]), under: made)
        XCTAssertEqual(zones.level(), .critical)
    }

    func testZonesWithoutStrainTripsAreNoReading() throws {
        let made = try root()
        try write(zone(0, temp: 70000, trips: [("active", 60000)]), under: made)
        try write(zone(1, temp: 70000, trips: [("critical", 0)]), under: made)
        try write(["cooling_device0/type": "Processor"], under: made)
        XCTAssertEqual(LinuxThermalZones(root: made.path).level(), .unknown)
        XCTAssertEqual(LinuxThermalZones(root: made.path + "/none").level(), .unknown)
    }

    // MARK: - Battery

    func testABatteryAndTheMains() throws {
        let made = try root()
        try write([
            "BAT0/type": "Battery", "BAT0/capacity": "40", "BAT0/status": "Discharging",
            "AC/type": "Mains", "AC/online": "0",
            "hidpp_battery_0/type": "Battery", "hidpp_battery_0/scope": "Device", "hidpp_battery_0/capacity": "5",
        ], under: made)
        let supplies = LinuxPowerSupplies(root: made.path)
        XCTAssertEqual(supplies.battery(), BatteryReading(percent: 40, isCharging: false, isOnWallPower: false))

        try write(["AC/online": "1", "BAT0/status": "Not charging"], under: made)
        XCTAssertEqual(supplies.battery(), BatteryReading(percent: 40, isCharging: false, isOnWallPower: true))

        try write(["BAT0/status": "Charging", "AC/online": "0"], under: made)
        XCTAssertEqual(supplies.battery(), BatteryReading(percent: 40, isCharging: true, isOnWallPower: true))
    }

    func testTwoBatteriesAreOneByEnergy() throws {
        let made = try root()
        try write([
            "BAT0/type": "Battery", "BAT0/capacity": "100", "BAT0/energy_full": "30000000",
            "BAT1/type": "Battery", "BAT1/capacity": "0", "BAT1/energy_full": "10000000",
        ], under: made)
        XCTAssertEqual(LinuxPowerSupplies(root: made.path).battery()?.percent, 75)
    }

    func testNoBatteryIsNoReading() throws {
        let made = try root()
        try write(["AC/type": "Mains", "AC/online": "1"], under: made)
        XCTAssertNil(LinuxPowerSupplies(root: made.path).battery())
        XCTAssertNil(LinuxPowerSupplies(root: made.path + "/none").battery())
        XCTAssertFalse(LinuxPowerSupplies(root: made.path).batteryUnreadable(), "no battery is no unknown charge")
        XCTAssertFalse(LinuxPowerSupplies(root: made.path + "/none").batteryUnreadable())
    }

    /// Task 113: the machine's battery is listed and its charge will not
    /// open. A mouse's battery that will not is nobody's business.
    func testABatteryWhoseChargeWillNotOpenIsUnreadable() throws {
        let made = try root()
        try write([
            "BAT0/type": "Battery", "BAT0/status": "Discharging",
            "hidpp_battery_0/type": "Battery", "hidpp_battery_0/scope": "Device",
        ], under: made)
        XCTAssertNil(LinuxPowerSupplies(root: made.path).battery())
        XCTAssertTrue(LinuxPowerSupplies(root: made.path).batteryUnreadable())

        try write(["BAT0/present": "0"], under: made)
        XCTAssertFalse(LinuxPowerSupplies(root: made.path).batteryUnreadable(), "a bay with no battery in it")

        try write(["BAT0/present": "1", "BAT0/capacity": "50"], under: made)
        XCTAssertFalse(LinuxPowerSupplies(root: made.path).batteryUnreadable())
    }
}
#endif
