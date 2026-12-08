import AppKit
import Darwin

/// What a press of «Show» or «Start» on an emulator's card came to.
enum EmulatorWindowOutcome: String {
  /// Its window was asked forward.
  case shown
  /// It was not running, and was started with a window.
  case started
  /// It runs without a window (`-no-window`): there is nothing to show.
  case noWindow = "no_window"
  /// It was not running, and there is no `emulator` in the Android SDK to
  /// start it with.
  case noEmulator = "no_emulator"
  /// It was not running, and starting it failed.
  case failed
}

/// The card's button on an Android emulator: bring its window forward, or
/// start it when it is not running — by the owner's word of 2026-11-05, «нужна
/// кнопка, чтобы показать окно эмулятора». See
/// `docs/records/2026-11-05-emulator-window-design.md`.
///
/// The window does this rather than the helper. Only the application that was
/// pressed can hand activation to another, and an emulator the helper started
/// would call `adb` as it boots and raise a server where macOS keeps it off
/// the local network.
enum Emulators {
  /// Brings the emulator of [avd] forward, or starts it.
  static func show(avd: String) -> EmulatorWindowOutcome {
    if let running = emulator(of: avd, among: commandLines()) {
      guard running.windowed else { return .noWindow }
      // A window macOS does not know as an application's cannot be brought
      // forward by anybody.
      guard let application = NSRunningApplication(processIdentifier: running.pid) else {
        return .noWindow
      }
      Terminals.bringForward(application)
      return .shown
    }
    guard
      let binary = emulatorBinary(
        environment: ProcessInfo.processInfo.environment,
        home: FileManager.default.homeDirectoryForCurrentUser,
        isExecutable: { FileManager.default.isExecutableFile(atPath: $0.path) })
    else { return .noEmulator }
    return start(binary, avd: avd) ? .started : .failed
  }

  /// The emulator proper among the command lines: `qemu-system-<arch>` with
  /// `-avd` and the name, `-headless` or with `-no-window` when it has no
  /// window. The `emulator` launcher stays alive with the same arguments and
  /// has no window of its own, so it is never the answer.
  static func emulator(
    of avd: String, among lines: [(pid: pid_t, line: [String])]
  ) -> (pid: pid_t, windowed: Bool)? {
    for (pid, line) in lines {
      guard let program = line.first.map({ ($0 as NSString).lastPathComponent }),
        program.hasPrefix("qemu-system-"),
        let flag = line.firstIndex(of: "-avd"), flag + 1 < line.count,
        line[flag + 1] == avd
      else { continue }
      let headless = program.hasSuffix("-headless") || line.contains("-no-window")
      return (pid, !headless)
    }
    return nil
  }

  /// `emulator/emulator` under `ANDROID_HOME`, then `ANDROID_SDK_ROOT`, then
  /// the SDK's own place in the home folder.
  static func emulatorBinary(
    environment: [String: String], home: URL, isExecutable: (URL) -> Bool
  ) -> URL? {
    let roots =
      ["ANDROID_HOME", "ANDROID_SDK_ROOT"].compactMap { environment[$0] }.filter { !$0.isEmpty }
      .map { URL(fileURLWithPath: $0, isDirectory: true) }
      + [home.appendingPathComponent("Library/Android/sdk", isDirectory: true)]
    return roots.map { $0.appendingPathComponent("emulator/emulator") }.first(where: isExecutable)
  }

  /// The command line `KERN_PROCARGS2` holds: `argc`, the executable path and
  /// its padding, then `argc` arguments, each ended by a zero byte.
  static func commandLine(in buffer: [UInt8]) -> [String] {
    guard buffer.count > MemoryLayout<Int32>.size else { return [] }
    let count = buffer.prefix(MemoryLayout<Int32>.size)
      .withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
    var offset = MemoryLayout<Int32>.size
    while offset < buffer.count, buffer[offset] != 0 { offset += 1 }
    while offset < buffer.count, buffer[offset] == 0 { offset += 1 }
    var line: [String] = []
    while line.count < Int(count), offset < buffer.count {
      let start = offset
      while offset < buffer.count, buffer[offset] != 0 { offset += 1 }
      line.append(String(decoding: buffer[start..<offset], as: UTF8.self))
      offset += 1
    }
    return line
  }

  /// Started on its own, its output nowhere: it must outlive the window, which
  /// a new build restarts, and nobody reads what it prints.
  private static func start(_ binary: URL, avd: String) -> Bool {
    let process = Process()
    process.executableURL = binary
    process.arguments = ["-avd", avd]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
      return true
    } catch {
      return false
    }
  }

  /// The command lines of the processes named like an emulator. Only those
  /// are read in full: the name costs one call, the arguments a second.
  private static func commandLines() -> [(pid: pid_t, line: [String])] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 64)
    let filled = pids.withUnsafeMutableBytes {
      proc_listallpids($0.baseAddress, Int32($0.count))
    }
    guard filled > 0 else { return [] }
    var lines: [(pid: pid_t, line: [String])] = []
    for pid in pids.prefix(Int(filled)) where pid > 0 {
      var name = [CChar](repeating: 0, count: 64)
      guard proc_name(pid, &name, UInt32(name.count)) > 0,
        String(cString: name).hasPrefix("qemu-system"),
        let buffer = arguments(of: pid)
      else { continue }
      lines.append((pid, commandLine(in: buffer)))
    }
    return lines
  }

  private static func arguments(of pid: pid_t) -> [UInt8]? {
    var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
      return nil
    }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
    return Array(buffer.prefix(size))
  }
}

/// What a press on an iOS simulator's row or card came to.
enum SimulatorWindowOutcome: String {
  /// It was booted already, and Simulator was brought forward.
  case shown
  /// It was booted, and opened in Simulator.
  case started
  /// This Mac has no CoreSimulator `simctl` or no Simulator app.
  case noSimulator = "no_simulator"
  /// Booting it or opening Simulator failed.
  case failed
}

/// The press on an iOS simulator, leased like a phone since 2026-11-06: boot
/// it when it is not running, then open Simulator on it — what Xcode does
/// before a run. See `docs/records/2026-11-06-simulator-lease-design.md`.
///
/// The window does this rather than the helper, for the reason it shows an
/// emulator: only the application pressed can hand another one the front.
/// CoreSimulator's own `simctl`, never `xcrun`: the Xcode wrapper can run
/// `xcodebuild -runFirstLaunch` on a fresh Xcode.
enum Simulators {
  static let simctl = URL(
    fileURLWithPath:
      "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl")
  static let simulatorApp = "com.apple.iphonesimulator"

  /// Boots the simulator [udid] if it is not running, and opens Simulator on
  /// it. Blocks for as long as `simctl` and `open` take: call it off the main
  /// thread.
  static func show(udid: String) -> SimulatorWindowOutcome {
    guard FileManager.default.isExecutableFile(atPath: simctl.path),
      let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: simulatorApp)
    else { return .noSimulator }
    guard let boot = run(simctl, ["boot", udid]),
      let outcome = outcome(ofBoot: boot.status, standardError: boot.standardError)
    else { return .failed }
    // `-CurrentDeviceUDID` is read by a Simulator that starts; one already
    // running is brought forward, with the window of every booted simulator.
    let open = run(
      URL(fileURLWithPath: "/usr/bin/open"),
      ["-a", app.path, "--args", "-CurrentDeviceUDID", udid])
    return open?.status == 0 ? outcome : .failed
  }

  /// What `simctl boot` said: started, booted already — `simctl` refuses one
  /// «in current state: Booted», or «Booting» when somebody else is at it —
  /// or nothing for any other refusal.
  static func outcome(ofBoot status: Int32, standardError: String) -> SimulatorWindowOutcome? {
    if status == 0 { return .started }
    if standardError.contains("current state: Boot") { return .shown }
    return nil
  }

  /// The longest `simctl boot` or `open` is waited for: a boot returns once
  /// the simulator is booting, 0.38 s on 2026-11-06, and a CoreSimulator that
  /// hangs must not leave the press under way for good.
  static let limit: TimeInterval = 60

  /// Runs [binary] and waits for it, at most [limit]; nil when it could not
  /// be run or did not end in time.
  private static func run(_ binary: URL, _ arguments: [String]) -> (
    status: Int32, standardError: String
  )? {
    let process = Process()
    process.executableURL = binary
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    let errors = Pipe()
    process.standardError = errors
    let ended = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in ended.signal() }
    do {
      try process.run()
    } catch {
      return nil
    }
    guard ended.wait(timeout: .now() + limit) == .success else {
      process.terminate()
      return nil
    }
    let said = errors.fileHandleForReading.readDataToEndOfFile()
    return (process.terminationStatus, String(decoding: said, as: UTF8.self))
  }
}
