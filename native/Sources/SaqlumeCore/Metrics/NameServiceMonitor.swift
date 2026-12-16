import Foundation
#if canImport(SystemConfiguration)
import SystemConfiguration
#endif

/// Whether the machine can turn a name into an address.
///
/// Its own seam for the same reason `ClamshellStateReading` has one: the live
/// reading talks to `SCDynamicStore`, and no case may depend on what the machine
/// running the tests happens to have plugged in.
protocol NameServiceReading: Sendable {
    /// `nil` only when the store could not be reached at all — a reading that
    /// failed, which is a different thing from a machine that cannot resolve
    /// names. Rules read the two differently: the first is nothing to say, the
    /// second is the news.
    func hasNameService() -> Bool?
}

#if os(macOS)
/// What the system configuration database says about name resolution.
///
/// `State:/Network/Global/DNS` and not a route, an interface or a reachability
/// flag. On 2026-09-07 the Mac kept its path the whole time — interface up,
/// address assigned, gateway known — and every agent still died within seconds,
/// because `mDNSResponder` had begun answering `no DNS service` and every name
/// got an instant negative. `NWPathMonitor` would have said the path was
/// satisfied, and it would have been right and useless.
///
/// Nothing is sent to measure this: the key either has resolvers behind it or it
/// does not, which is equally honest over Wi-Fi and over a cable.
struct SCDynamicStoreNameService: NameServiceReading, Sendable {
    func hasNameService() -> Bool? {
        guard let store = SCDynamicStoreCreate(
            nil,
            "com.saqlume.name-service" as CFString,
            nil,
            nil
        ) else { return nil }
        // An absent key is the very state this exists to catch, so it answers
        // `false` rather than `nil`: the machine was asked and it has no
        // resolvers, which is a measurement and not a failure to measure.
        let key = "State:/Network/Global/DNS" as CFString
        guard let entry = SCDynamicStoreCopyValue(store, key) as? [String: Any] else {
            return false
        }
        let servers = entry[kSCPropNetDNSServerAddresses as String] as? [Any]
        return servers?.isEmpty == false
    }
}
#endif
