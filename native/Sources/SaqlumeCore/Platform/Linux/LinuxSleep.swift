#if os(Linux)
/// Sleep is not held on Linux yet: task 109 (systemd-logind inhibitors) and
/// task 113 (the lid). Every intent answers that nothing is held, and why.
struct LinuxSleepController: SleepControlling {
    func apply(intent: SleepIntent) throws -> SleepState {
        SleepState(
            isPreventingSystemSleep: false,
            isHoldingLid: false,
            lidRefusal: .unsupported,
            releasePending: false,
            lastError: nil
        )
    }
}

/// No lid is read yet (task 113): «unknown».
struct LinuxClamshellState: ClamshellStateReading {
    func isClosed() -> Bool? { nil }
}

struct LinuxClamshellFacts: ClamshellFactsReading {
    func lastSleepWasClamshell() -> Bool? { nil }
    func clamshellWouldSleep() -> Bool? { nil }
}

/// No displays are read or put to sleep yet (task 113).
struct LinuxDisplaySleep: DisplaySleepManaging {
    func onlineDisplays() throws -> [DisplaySleepState] { throw SystemServiceUnavailable(service: "display sleep") }
    func sleepDisplays() throws { throw SystemServiceUnavailable(service: "display sleep") }
}
#endif
