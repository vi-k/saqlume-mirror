import Foundation

/// The times a phone's lease goes by, as the owner has them (task 562). A
/// moment already set, of a lease, a claim or a request to hand over, stands
/// as it was set.
struct DeviceLeaseTerms: Equatable, Sendable {
    var term = DeviceLeaseBook.defaultTerm
    var longest = DeviceLeaseBook.longestTerm
    var claim = DeviceLeaseBook.claim
    var handover = DeviceLeaseBook.handoverGrace
    var gone = DeviceLeaseBook.goneGrace

    static let standard = DeviceLeaseTerms()

    init() {}

    init(_ values: SettingValues) {
        term = values.seconds(.leaseTerm)
        longest = values.seconds(.leaseLongest)
        claim = values.seconds(.leaseClaim)
        handover = values.seconds(.leaseHandover)
        gone = values.seconds(.leaseGone)
    }

    static let settings: [Setting<Int>] = [.leaseTerm, .leaseLongest, .leaseClaim, .leaseHandover, .leaseGone]
}
