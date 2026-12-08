import XCTest
@testable import SaqlumeCore

final class SaqlumeCoreTests: XCTestCase {
    func testLibraryVersionStartsAtOne() {
        XCTAssertEqual(SaqlumeCore.protocolVersion, 1)
    }
}
