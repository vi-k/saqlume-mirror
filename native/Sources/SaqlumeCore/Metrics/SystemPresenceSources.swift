#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
#if canImport(IOKit)
import IOKit
#endif

#if os(macOS)
/// The live calls behind `MacPresenceFacts`. Nothing here decides anything:
/// each call answers one fact or `nil`, and the reading of the answers is
/// tested in `PresenceFactsTests`. None of them asks for a permission — idle
/// time is not «Input Monitoring».
enum SystemPresenceSources {
    static func reader(clamshell: any ClamshellStateReading) -> MacPresenceFacts {
        MacPresenceFacts(
            pmset: pmsetSettings,
            screenSaverIdle: screenSaverIdle,
            session: sessionDictionary,
            hidIdle: hidIdleSeconds,
            lidClosed: { clamshell.isClosed() },
            externalDisplay: externalDisplayOnline
        )
    }

    /// `pmset -g`: the settings of the profile in use.
    @Sendable static func pmsetSettings() -> String? {
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("saqlume-pmset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        guard
            let outcome = try? BoundedCommand(executable: URL(fileURLWithPath: "/usr/bin/pmset"))
                .run(["-g"], standardOutput: output),
            outcome.exitStatus == 0
        else { return nil }
        return try? String(contentsOf: output, encoding: .utf8)
    }

    /// The screen saver's start in seconds, for this user on this host.
    @Sendable static func screenSaverIdle() -> Double? {
        let value = CFPreferencesCopyValue(
            "idleTime" as CFString, "com.apple.screensaver" as CFString,
            kCFPreferencesCurrentUser, kCFPreferencesCurrentHost
        )
        return (value as? NSNumber)?.doubleValue
    }

    @Sendable static func sessionDictionary() -> [String: Any]? {
        CGSessionCopyCurrentDictionary() as? [String: Any]
    }

    /// Seconds since the last input from a keyboard, mouse or trackpad.
    @Sendable static func hidIdleSeconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard
            let value = IORegistryEntryCreateCFProperty(
                service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? NSNumber
        else { return nil }
        return Double(value.uint64Value) / 1_000_000_000
    }

    @Sendable static func externalDisplayOnline() -> Bool? {
        guard let online = try? MacDisplaySleepManager().onlineDisplays() else { return nil }
        return online.contains { !$0.isBuiltIn }
    }
}
#endif
