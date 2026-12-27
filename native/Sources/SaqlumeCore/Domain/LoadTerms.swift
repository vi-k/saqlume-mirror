import Foundation

/// What the desk of runs lives by and the owner may set (task 562).
struct LoadTerms: Equatable, Sendable {
    var grace = LoadBook.grace
    var yieldPatience = LoadBook.yieldPatience
    /// How long a run may hold a place and still be light.
    var lightLimit = LoadRunWatch.noticeWindow
    var memoryPercent = LoadShare.memoryPercent
    var room = MachineRoom.Limits()

    init() {}

    init(_ values: SettingValues) {
        grace = values.seconds(.restartGrace, per: 1)
        yieldPatience = values.seconds(.yieldPatience, per: 1)
        lightLimit = values.seconds(.heavyAfter)
        memoryPercent = values[.memoryShare]
        room = MachineRoom.Limits(values)
    }

    static let settings: [Setting<Int>] = [
        .restartGrace, .yieldPatience, .heavyAfter, .memoryShare, .busyShare, .freeShare, .watchEvery,
    ]
}
