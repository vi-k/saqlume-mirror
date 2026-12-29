import Foundation
import XCTest

@testable import SaqlumeCore

final class VirtualDevicesTests: XCTestCase {
    func testTheAvdsAreTheIniFilesOfTheFolder() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("avd-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("Pixel_4.avd"), withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["Pixel_4.ini", "Medium_Phone_API_36.1.ini", "notes.txt"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }

        XCTAssertEqual(VirtualDevices.avdNames(in: folder), ["Medium_Phone_API_36.1", "Pixel_4"])
    }

    func testNoFolderIsNoAvd() {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-avd-\(UUID().uuidString)", isDirectory: true)

        XCTAssertEqual(VirtualDevices.avdNames(in: folder), [])
    }

    func testTheAvdFolderIsTheOneTheSdkNames() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

        XCTAssertEqual(
            VirtualDevices.avdFolder(environment: ["ANDROID_AVD_HOME": "/elsewhere/avd"], home: home).path,
            "/elsewhere/avd"
        )
        XCTAssertEqual(
            VirtualDevices.avdFolder(environment: ["ANDROID_USER_HOME": "/u/.android"], home: home).path,
            "/u/.android/avd"
        )
        XCTAssertEqual(
            VirtualDevices.avdFolder(environment: [:], home: home).path,
            "/Users/someone/.android/avd"
        )
    }

    func testAnEmulatorWithAWindowHasOne() {
        let windows = VirtualDevices.avdWindows(commandLines: [
            ["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", "-avd", "Pixel_4"],
        ])

        XCTAssertEqual(windows, ["Pixel_4": true])
    }

    func testAnEmulatorStartedWithoutAWindowHasNone() {
        let windows = VirtualDevices.avdWindows(commandLines: [
            [
                "/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless",
                "-avd", "Medium_Phone_API_36.1", "-no-window", "-no-audio",
            ],
            ["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", "-no-window", "-avd", "Pixel_4"],
        ])

        XCTAssertEqual(windows, ["Medium_Phone_API_36.1": false, "Pixel_4": false])
    }

    /// The launcher stays alive under the emulator with the same arguments,
    /// and it has no window of its own.
    func testTheLauncherIsNotTheEmulator() {
        let windows = VirtualDevices.avdWindows(commandLines: [
            ["/sdk/emulator/emulator", "-avd", "Pixel_4"],
            ["/usr/bin/vim", "-avd", "Pixel_4"],
            ["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", "-avd"],
        ])

        XCTAssertEqual(windows, [:])
    }

    func testTheArgumentsAreReadInFull() {
        var buffer = withUnsafeBytes(of: Int32(3)) { Array($0) }
        buffer += Array("/sdk/qemu-system-aarch64".utf8) + [0, 0, 0]
        buffer += Array("qemu-system-aarch64".utf8) + [0]
        buffer += Array("-avd".utf8) + [0]
        buffer += Array("Pixel_4".utf8) + [0]
        buffer += Array("HOME=/Users/someone".utf8) + [0]

        XCTAssertEqual(
            VirtualDevices.commandLine(in: buffer),
            ["qemu-system-aarch64", "-avd", "Pixel_4"]
        )
    }

    func testASimulatorIsNamedByItsOwnFile() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("devices-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID().uuidString
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent(id), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["name": "iPad Air"], format: .binary, options: 0)
            .write(to: folder.appendingPathComponent("\(id)/device.plist"))

        XCTAssertEqual(VirtualDevices.simulatorName(id, devices: folder), "iPad Air")
        XCTAssertNil(VirtualDevices.simulatorName(UUID().uuidString, devices: folder))
        XCTAssertNil(VirtualDevices.simulatorName("../\(id)", devices: folder))
    }
}
