#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// What this Mac has of Android's virtual devices besides what adb lists: the
/// AVDs it could start, and which running emulator shows a window.
///
/// The devices block keeps a row for a leased AVD that is not running, and
/// offers to show an emulator's window only where there is one — see
/// `docs/records/2026-11-05-emulator-window-design.md`. Both are read off the
/// disk and the process table, never off adb: a stopped emulator is not in
/// adb's list, and adb has no word for a window.
struct VirtualDevices: Sendable {
    /// The AVDs of this Mac, by name, sorted.
    let avdNames: @Sendable () -> [String]

    /// Whether each running emulator, by its AVD, was started with a window.
    let avdWindows: @Sendable () -> [String: Bool]

    init(
        avdNames: @escaping @Sendable () -> [String],
        avdWindows: @escaping @Sendable () -> [String: Bool]
    ) {
        self.avdNames = avdNames
        self.avdWindows = avdWindows
    }

    /// This Mac's own.
    static let live = VirtualDevices(
        avdNames: {
            avdNames(
                in: avdFolder(
                    environment: ProcessInfo.processInfo.environment,
                    home: FileManager.default.homeDirectoryForCurrentUser
                )
            )
        },
        avdWindows: { avdWindows(commandLines: emulatorCommandLines()) }
    )

    /// A Mac without the Android SDK, which is what a case runs on unless it
    /// hands in its own.
    static let none = VirtualDevices(avdNames: { [] }, avdWindows: { [:] })

    /// Where the SDK keeps its AVDs: `ANDROID_AVD_HOME`, else `avd` under
    /// `ANDROID_USER_HOME`, else `~/.android/avd`.
    static func avdFolder(environment: [String: String], home: URL) -> URL {
        if let folder = environment["ANDROID_AVD_HOME"], !folder.isEmpty {
            return URL(fileURLWithPath: folder, isDirectory: true)
        }
        if let user = environment["ANDROID_USER_HOME"], !user.isEmpty {
            return URL(fileURLWithPath: user, isDirectory: true).appendingPathComponent("avd", isDirectory: true)
        }
        return home.appendingPathComponent(".android/avd", isDirectory: true)
    }

    /// One `<name>.ini` per AVD sits beside its `<name>.avd` folder; the
    /// folder alone is not an AVD the emulator would start.
    static func avdNames(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names
            .filter { $0.hasSuffix(".ini") }
            .map { String($0.dropLast(".ini".count)) }
            .filter { !$0.isEmpty }
            .sorted()
    }

    /// What the name of an emulator begins with, and the process every program
    /// of a simulator is under.
    static let emulatorPrefix = "qemu-system-"
    static let simulatorRoot = "launchd_sim"

    /// The AVD an emulator's command line names; nil for another machine
    /// `qemu` runs.
    static func avd(in line: [String]) -> String? {
        guard let flag = line.firstIndex(of: "-avd"), flag + 1 < line.count else { return nil }
        return line[flag + 1]
    }

    /// The UDID in `…/CoreSimulator/Devices/<UDID>/…` of a simulator root's
    /// command line.
    static func simulatorID(in line: [String]) -> String? {
        for word in line {
            guard let folder = word.range(of: "/CoreSimulator/Devices/") else { continue }
            let id = word[folder.upperBound...].prefix { $0 != "/" }
            if UUID(uuidString: String(id)) != nil { return String(id) }
        }
        return nil
    }

    /// The name of a simulator as CoreSimulator keeps it beside its data.
    static func simulatorName(
        _ id: String,
        devices: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/CoreSimulator/Devices")
    ) -> String? {
        guard UUID(uuidString: id) != nil,
              let data = try? Data(contentsOf: devices.appendingPathComponent("\(id)/device.plist")),
              let device = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let name = device["name"] as? String, !name.isEmpty
        else { return nil }
        return name
    }

    /// Whether the words are the command line of an emulator, and not of
    /// another machine `qemu` runs.
    static func isEmulator(_ line: [String]) -> Bool { !avdWindows(commandLines: [line]).isEmpty }

    /// The emulator proper is `qemu-system-<arch>`, and `-headless` when it was
    /// started with `-no-window`. The `emulator` launcher that started it stays
    /// alive with the same arguments and has no window of its own, so it is not
    /// counted.
    static func avdWindows(commandLines: [[String]]) -> [String: Bool] {
        var windows: [String: Bool] = [:]
        for line in commandLines {
            guard let program = line.first.map({ ($0 as NSString).lastPathComponent }),
                  program.hasPrefix(emulatorPrefix),
                  let flag = line.firstIndex(of: "-avd"),
                  flag + 1 < line.count else { continue }
            let headless = program.hasSuffix("-headless") || line.contains("-no-window")
            windows[line[flag + 1]] = !headless
        }
        return windows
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

    /// The command lines of the processes named like an emulator. Only those
    /// are read in full: the name costs one call, the arguments a second.
    private static func emulatorCommandLines() -> [[String]] {
        #if os(macOS)
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBytes {
            proc_listallpids($0.baseAddress, Int32($0.count))
        }
        guard filled > 0 else { return [] }
        var lines: [[String]] = []
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var name = [CChar](repeating: 0, count: 64)
            guard proc_name(pid, &name, UInt32(name.count)) > 0,
                  String(cString: name).hasPrefix("qemu-system"),
                  let buffer = DarwinEphemeralArgumentReader.processArguments(pid: pid) else { continue }
            lines.append(commandLine(in: buffer))
        }
        return lines
        #else
        // Linux lists processes from /proc: task 111.
        return []
        #endif
    }
}
