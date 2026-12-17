#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import XCTest

@testable import SaqlumeCore

/// The loopback sockets of a process, read from the kernel (task 338): this
/// process's own pair over 127.0.0.1, ::1 and the IPv4 address Java's IPv6
/// sockets wear.
final class LocalConnectionsTests: XCTestCase {
    private var open: [Int32] = []

    override func tearDown() {
        open.forEach { close($0) }
        open = []
        super.tearDown()
    }

    func testAPairOverIPv4() throws {
        try assertAPair(try pair(AF_INET, mapped: false))
    }

    func testAPairOverIPv6() throws {
        try assertAPair(try pair(AF_INET6, mapped: false))
    }

    /// A dual-stack socket on `::ffff:127.0.0.1`, as a Gradle daemon listens.
    func testAPairOverAMappedAddress() throws {
        try assertAPair(try pair(AF_INET6, mapped: true))
    }

    /// A pid with another start time is another process: nothing of ours.
    func testAnotherProcessUnderThePidHasNone() throws {
        _ = try pair(AF_INET, mapped: false)
        let me = try XCTUnwrap(ProcessIdentity.current(getpid()))
        let other = ProcessIdentity(pid: me.pid, startTime: me.startTime + 1, uid: me.uid)
        XCTAssertEqual(SystemServices.localConnections().connections(of: other), LocalConnections())
    }

    #if os(Linux)
    /// A table longer than a page: Foundation read `/proc/net/tcp` as its
    /// first 4050 bytes, and under the six shards of check-linux the pair
    /// stood past them (task 109, 2026-12-17). A hundred and twenty pairs
    /// before it make the table some fifty kilobytes whatever else runs.
    func testAPairPastTheFirstPageIsFound() throws {
        for _ in 0..<120 { _ = try pair(AF_INET, mapped: false) }
        try assertAPair(try pair(AF_INET, mapped: false))
    }
    #endif

    private func assertAPair(_ ports: (server: UInt16, client: UInt16)) throws {
        let me = try XCTUnwrap(ProcessIdentity.current(getpid()))
        let found = SystemServices.localConnections().connections(of: me)
        let client = LocalConnections.Link(local: ports.client, remote: ports.server)
        XCTAssertTrue(found.listening.contains(ports.server))
        XCTAssertFalse(found.listening.contains(ports.client))
        XCTAssertTrue(found.links.contains(client), "\(found)")
        XCTAssertTrue(found.served.contains(client.mirrored), "\(found)")
        XCTAssertFalse(found.served.contains(client), "the client's end is served by nobody here")
    }

    /// A listener, a client connected to it and the accepted end.
    private func pair(_ family: Int32, mapped: Bool) throws -> (server: UInt16, client: UInt16) {
        let listener = try make(family)
        var address = sockaddr_storage()
        var length = fill(&address, family: family, mapped: mapped)
        XCTAssertEqual(with(&address) { Libc.bind(listener, $0, length) }, 0, String(cString: strerror(errno)))
        XCTAssertEqual(listen(listener, 1), 0)
        XCTAssertEqual(with(&address) { getsockname(listener, $0, &length) }, 0)
        let server = port(address)

        let client = try make(family)
        XCTAssertEqual(with(&address) { Libc.connect(client, $0, length) }, 0, String(cString: strerror(errno)))
        let accepted = accept(listener, nil, nil)
        XCTAssertGreaterThanOrEqual(accepted, 0)
        open.append(accepted)
        XCTAssertEqual(with(&address) { getsockname(client, $0, &length) }, 0)
        return (server, port(address))
    }

    private func make(_ family: Int32) throws -> Int32 {
        let made = socket(family, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(made, 0)
        open.append(made)
        if family == AF_INET6 {
            var off: Int32 = 0
            setsockopt(made, Int32(IPPROTO_IPV6), IPV6_V6ONLY, &off, socklen_t(MemoryLayout<Int32>.size))
        }
        return made
    }

    private func fill(_ storage: inout sockaddr_storage, family: Int32, mapped: Bool) -> socklen_t {
        withUnsafeMutableBytes(of: &storage) { raw in
            if family == AF_INET {
                var address = sockaddr_in()
                #if os(macOS)
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                #endif
                address.sin_family = sa_family_t(AF_INET)
                address.sin_addr.s_addr = inet_addr("127.0.0.1")
                raw.storeBytes(of: address, as: sockaddr_in.self)
                return socklen_t(MemoryLayout<sockaddr_in>.size)
            }
            var address = sockaddr_in6()
            #if os(macOS)
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            #endif
            address.sin6_family = sa_family_t(AF_INET6)
            inet_pton(AF_INET6, mapped ? "::ffff:127.0.0.1" : "::1", &address.sin6_addr)
            raw.storeBytes(of: address, as: sockaddr_in6.self)
            return socklen_t(MemoryLayout<sockaddr_in6>.size)
        }
    }

    private func with<T>(_ storage: inout sockaddr_storage, _ body: (UnsafeMutablePointer<sockaddr>) -> T) -> T {
        withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1, body)
        }
    }

    /// `sin_port` and `sin6_port` lie at the same place.
    private func port(_ storage: sockaddr_storage) -> UInt16 {
        withUnsafeBytes(of: storage) { UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: 2, as: UInt16.self)) }
    }
}
