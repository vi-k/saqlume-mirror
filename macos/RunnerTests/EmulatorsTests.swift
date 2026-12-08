import XCTest

@testable import saqlume

final class EmulatorsTests: XCTestCase {
  func testTheEmulatorOfTheAvdIsFoundByItsArguments() {
    let lines: [(pid: pid_t, line: [String])] = [
      (10, ["/sdk/emulator/emulator", "-avd", "Pixel_4"]),
      (11, ["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", "-avd", "Medium_Phone_API_36.1"]),
      (12, ["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", "-avd", "Pixel_4"]),
    ]

    let found = Emulators.emulator(of: "Pixel_4", among: lines)

    XCTAssertEqual(found?.pid, 12)
    XCTAssertEqual(found?.windowed, true)
  }

  func testAnEmulatorStartedWithoutAWindowHasNone() {
    let lines: [(pid: pid_t, line: [String])] = [
      (20, ["/sdk/qemu-system-aarch64-headless", "-avd", "Pixel_4", "-no-window"]),
      (21, ["/sdk/qemu-system-aarch64", "-no-window", "-avd", "Medium_Phone_API_36.1"]),
    ]

    XCTAssertEqual(Emulators.emulator(of: "Pixel_4", among: lines)?.windowed, false)
    XCTAssertEqual(Emulators.emulator(of: "Medium_Phone_API_36.1", among: lines)?.windowed, false)
  }

  /// The launcher outlives nothing it could show: an AVD with only its
  /// launcher left is not running.
  func testTheLauncherAloneIsNoEmulator() {
    let lines: [(pid: pid_t, line: [String])] = [
      (30, ["/sdk/emulator/emulator", "-avd", "Pixel_4"]),
      (31, ["/sdk/qemu-system-aarch64", "-avd"]),
    ]

    XCTAssertNil(Emulators.emulator(of: "Pixel_4", among: lines))
  }

  func testTheEmulatorIsTakenFromTheSdkTheEnvironmentNames() {
    let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
    let everywhere: (URL) -> Bool = { _ in true }

    XCTAssertEqual(
      Emulators.emulatorBinary(
        environment: ["ANDROID_SDK_ROOT": "/root-sdk", "ANDROID_HOME": "/home-sdk"],
        home: home, isExecutable: everywhere)?.path,
      "/home-sdk/emulator/emulator")
    XCTAssertEqual(
      Emulators.emulatorBinary(
        environment: ["ANDROID_HOME": "/nowhere"], home: home,
        isExecutable: { $0.path.hasPrefix("/Users") })?.path,
      "/Users/someone/Library/Android/sdk/emulator/emulator")
    XCTAssertNil(
      Emulators.emulatorBinary(environment: [:], home: home, isExecutable: { _ in false }))
  }

  func testTheArgumentsAreReadInFull() {
    var buffer = withUnsafeBytes(of: Int32(3)) { Array($0) }
    buffer += Array("/sdk/qemu-system-aarch64".utf8) + [0, 0, 0]
    buffer += Array("qemu-system-aarch64".utf8) + [0]
    buffer += Array("-avd".utf8) + [0]
    buffer += Array("Pixel_4".utf8) + [0]
    buffer += Array("HOME=/Users/someone".utf8) + [0]

    XCTAssertEqual(Emulators.commandLine(in: buffer), ["qemu-system-aarch64", "-avd", "Pixel_4"])
  }
}

final class AvdNameTests: XCTestCase {
  func testAnAvdNameIsLettersDigitsDotsUnderscoresAndDashes() {
    XCTAssertTrue(NativeControlChannel.isAvdName("Medium_Phone_API_36.1"))
    XCTAssertTrue(NativeControlChannel.isAvdName("Pixel-4"))
    XCTAssertFalse(NativeControlChannel.isAvdName(""))
    XCTAssertFalse(NativeControlChannel.isAvdName("-wipe-data"))
    XCTAssertFalse(NativeControlChannel.isAvdName("Pixel 4"))
    XCTAssertFalse(NativeControlChannel.isAvdName("../x"))
  }
}

/// The press on an iOS simulator's row or card: `simctl boot`, then Simulator.
/// `simctl` answers a simulator already booted with 149 and «current state:
/// Booted» — measured on Xcode 26.5, 2026-11-06.
final class SimulatorsTests: XCTestCase {
  func testABootThatWentThroughStartedIt() {
    XCTAssertEqual(Simulators.outcome(ofBoot: 0, standardError: ""), .started)
  }

  func testABootedSimulatorIsShown() {
    let said = """
      An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=405):
      Unable to boot device in current state: Booted

      """
    XCTAssertEqual(Simulators.outcome(ofBoot: 149, standardError: said), .shown)
  }

  func testAnyOtherRefusalIsAFailure() {
    XCTAssertNil(
      Simulators.outcome(ofBoot: 148, standardError: "Invalid device or device pair: X\n"))
  }

  func testAUdidIsHexDigitsAndDashes() {
    XCTAssertTrue(NativeControlChannel.isSimulatorUdid("A644D0B1-4FB0-4D9B-A814-9B74031276B8"))
    XCTAssertFalse(NativeControlChannel.isSimulatorUdid(""))
    XCTAssertFalse(NativeControlChannel.isSimulatorUdid("-A644D0B1"))
    XCTAssertFalse(NativeControlChannel.isSimulatorUdid("booted"))
    XCTAssertFalse(NativeControlChannel.isSimulatorUdid("iPhone 17"))
  }
}
