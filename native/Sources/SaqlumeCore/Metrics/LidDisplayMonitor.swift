/// Reads the built-in screen together with the lid, independently of sleep holds.
struct LidDisplayMonitor: Sendable {
    let lid: any ClamshellStateReading
    let displays: any DisplaySleepManaging

    init(lid: any ClamshellStateReading = SystemServices.clamshellState(),
         displays: any DisplaySleepManaging = SystemServices.displaySleep()) {
        self.lid = lid
        self.displays = displays
    }

    func read() -> LidDisplayState? {
        guard let closed = lid.isClosed(),
              let online = try? displays.onlineDisplays() else { return nil }
        let builtIn = online.filter(\.isBuiltIn)
        guard builtIn.count == 1, lid.isClosed() == closed else { return nil }
        return LidDisplayState(lidClosed: closed, screenOn: !builtIn[0].isAsleep)
    }
}
