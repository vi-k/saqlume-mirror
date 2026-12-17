#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// One IPv4 network the Mac stands on: an address of its own and the mask of
/// that interface.
///
/// Asked only after a phone has not answered, to tell a phone that left from a
/// phone the Mac cannot reach from where it is. The owner met the second on
/// 2026-10-19: the Mac on an iPhone's hotspot, `172.20.10.13/28`, the phone on
/// the office Wi-Fi, and the panel sending him to the cable he was holding.
struct IPv4Network: Equatable, Sendable {
    let address: UInt32
    let mask: UInt32

    init(address: UInt32, mask: UInt32) {
        self.address = address
        self.mask = mask
    }

    /// From the dotted form and a prefix length, `172.20.10.13` and `28`.
    init?(address: String, prefix: Int) {
        guard (0...32).contains(prefix),
              let value = Self.value(of: address) else { return nil }
        self.init(
            address: value,
            mask: prefix == 0 ? 0 : UInt32.max << UInt32(32 - prefix)
        )
    }

    /// Whether an address in dotted form, with or without `:port`, is on this
    /// network. Nothing that is not an IPv4 address is.
    func contains(_ address: String) -> Bool {
        let host = address.split(separator: ":", maxSplits: 1).first.map(String.init) ?? address
        guard let value = Self.value(of: host) else { return false }
        return value & mask == self.address & mask
    }

    static func value(of dotted: String) -> UInt32? {
        var parsed = in_addr()
        guard inet_pton(AF_INET, dotted, &parsed) == 1 else { return nil }
        return UInt32(bigEndian: parsed.s_addr)
    }

    /// The networks of the Mac's interfaces that are up, the loopback left out:
    /// a phone is never on that one.
    static func local() -> [IPv4Network] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var networks: [IPv4Network] = []
        var current = first
        while let entry = current?.pointee {
            defer { current = entry.ifa_next }
            let flags = Int32(entry.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  let mask = entry.ifa_netmask else { continue }
            let value = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            let bits = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            networks.append(IPv4Network(address: value, mask: bits))
        }
        return networks
    }
}
