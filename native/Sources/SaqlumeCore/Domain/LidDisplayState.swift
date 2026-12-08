/// A simultaneous observation of the laptop lid and its built-in display.
/// The rank selects an observed pair for a chart bucket: closed/awake first,
/// then closed/asleep. Independent maxima could invent a false alarm.
enum LidDisplayState: Int, Codable, CaseIterable, Sendable {
    case openScreenOff = 0
    case openScreenOn = 1
    case closedScreenOff = 2
    case closedScreenOn = 3

    init(lidClosed: Bool, screenOn: Bool) {
        self = Self(rawValue: (lidClosed ? 2 : 0) + (screenOn ? 1 : 0))!
    }
}
