import Foundation
import XCTest
@testable import SaqlumeCore

/// Lines split the same on both systems: a "\r" stays with its line, as
/// NSString on macOS leaves it.
final class ScalarComponentsTests: XCTestCase {
    private func scalars(_ pieces: [String]) -> [[UInt32]] {
        pieces.map { $0.unicodeScalars.map(\.value) }
    }

    func testALineFeedAfterACarriageReturnIsStillALineEnd() {
        XCTAssertEqual(
            scalars("a\r\nb\nc".scalarComponents(separatedBy: "\n")),
            [[97, 13], [98], [99]])
    }

    func testTheEdgesAndAnEmptyTextGiveEmptyPieces() {
        XCTAssertEqual("".scalarComponents(separatedBy: "\n"), [""])
        XCTAssertEqual("\n".scalarComponents(separatedBy: "\n"), ["", ""])
        XCTAssertEqual("a\n\nb".scalarComponents(separatedBy: "\n"), ["a", "", "b"])
    }

    func testAParagraphSeparatorIsMatchedWhole() {
        XCTAssertEqual("a\n\nb\n\n\nc".scalarComponents(separatedBy: "\n\n"), ["a", "b", "\nc"])
        XCTAssertEqual("a\r\n\r\nb".scalarComponents(separatedBy: "\n\n"), ["a\r\n\r\nb"])
    }

    func testTextBeyondASCIIIsKeptWhole() {
        XCTAssertEqual("Запрос.\né\u{301}\n".scalarComponents(separatedBy: "\n"), ["Запрос.", "é\u{301}", ""])
    }

    #if os(macOS)
    /// On macOS the answer is NSString's own.
    func testItAgreesWithFoundationOnMacOS() {
        for text in ["a\r\nb\nc", "", "\n", "a\n\nb\n\n\nc", "x\r\n\r\ny\r", "Запрос.\r\nБ\n"] {
            for separator in ["\n", "\n\n"] {
                XCTAssertEqual(
                    scalars(text.scalarComponents(separatedBy: separator)),
                    scalars(text.components(separatedBy: separator)), "\(text.debugDescription) by \(separator.debugDescription)")
            }
        }
    }
    #endif
}
