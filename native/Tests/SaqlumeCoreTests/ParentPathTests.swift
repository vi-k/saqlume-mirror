import Foundation
import XCTest
@testable import SaqlumeCore

/// A path's parent is the same on both systems, and the edges that stop
/// Linux's Foundation have one.
final class ParentPathTests: XCTestCase {
    private let cases: [(String, String)] = [
        ("", ""), ("/", "/"), ("a", ""), ("a/", ""), ("a///", ""), ("~", ""), ("..", ""), ("../", ""),
        ("/a", "/"), ("/a/", "/"), ("//", "/"), ("///a", "/"), ("/..", "/"),
        ("a/b", "a"), ("a/b/", "a"), ("a/b//", "a"), ("a//b", "a"), ("a//b//c", "a/b"), ("/a//b", "/a"),
        ("./a", "."), ("a/./b", "a/."), ("a/../b", "a/.."), ("~/a", "~"),
        ("1-zadacha/plan.md", "1-zadacha"), ("é/ж/", "é"),
    ]

    func testEveryEdgeHasTheParentMacOSGives() {
        for (path, parent) in cases {
            XCTAssertEqual(path.parentPath, parent, path.debugDescription)
        }
    }

    #if os(macOS)
    /// The table above is macOS's own answer.
    func testTheTableIsWhatNSStringAnswers() {
        for (path, parent) in cases {
            XCTAssertEqual((path as NSString).deletingLastPathComponent, parent, path.debugDescription)
        }
    }
    #endif
}
