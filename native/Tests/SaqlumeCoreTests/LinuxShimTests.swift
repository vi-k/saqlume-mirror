import Foundation
import XCTest
@testable import SaqlumeCore

/// The stand-ins for macOS frameworks on Linux keep macOS's behaviour where
/// the helper relies on it.
final class LinuxShimTests: XCTestCase {
    #if os(Linux)
    /// Like `os.Logger`: what is not marked public is hidden, unless it is a
    /// number or a `Bool`.
    func testLoggerPrivacy() {
        let path = "/home/someone/secret"
        let count = 3
        let message: LogMessage = "open \(path) \(count) \(true) \(path, privacy: .public) \(count, privacy: .private)"
        XCTAssertEqual(message.text, "open <private> 3 true /home/someone/secret <private>")
    }

    func testUnfairLockKeepsState() {
        let lock = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: 1000) { _ in lock.withLock { $0 += 1 } }
        XCTAssertEqual(lock.withLock { $0 }, 1000)
    }
    #endif

    func testLibcRoundTrip() throws {
        var ends: [Int32] = [0, 0]
        XCTAssertEqual(Libc.pipe(&ends), 0)
        defer { _ = Libc.close(ends[0]) }
        let bytes: [UInt8] = [1, 2, 3]
        XCTAssertEqual(Libc.write(ends[1], bytes, 3), 3)
        XCTAssertEqual(Libc.close(ends[1]), 0)
        var read = [UInt8](repeating: 0, count: 8)
        XCTAssertEqual(Libc.read(ends[0], &read, 8), 3)
        XCTAssertEqual(Array(read.prefix(3)), bytes)
        XCTAssertEqual(Libc.close(-1), -1)
        XCTAssertEqual(Libc.errno, EBADF)
    }
}
