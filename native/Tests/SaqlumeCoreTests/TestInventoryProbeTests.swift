import Foundation
import Testing
import XCTest

/// The seam `scripts/swift_test_shards.sh` checks itself by (task 108):
/// asked to, this case skips, and the run's inventory must fail naming it
/// and no other. Otherwise it passes like any case.
final class TestInventoryProbeTests: XCTestCase {
    func testSkipsWhenTheRunAsksItTo() throws {
        if ProcessInfo.processInfo.environment["SAQLUME_TEST_INVENTORY_PROBE"] != nil {
            throw XCTSkip("asked to by scripts/swift_test_shards.sh")
        }
    }
}

/// The same seam for Swift Testing, whose skips and log the inventory reads
/// apart from XCTest's.
@Suite("Test inventory probe")
struct TestInventorySwiftProbe {
    @Test(
        "Skips when the run asks it to",
        .enabled(if: ProcessInfo.processInfo.environment["SAQLUME_TEST_INVENTORY_PROBE"] == nil))
    func skipsWhenTheRunAsksItTo() {}
}
