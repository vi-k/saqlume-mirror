import Foundation
import XCTest
@testable import SaqlumeCore

/// The copies the helper keeps of the pictures sent with the owner's words
/// (tasks 401 and 405): one picture, one name; a kind by its bytes.
final class PictureFileTests: XCTestCase {
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

    private func folder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("pictures-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testTheKindIsReadFromTheBytesNotTheName() {
        XCTAssertEqual(PictureFile.kind(of: Self.png), "png")
        XCTAssertEqual(PictureFile.kind(of: Data([0xFF, 0xD8, 0xFF, 0xE0])), "jpg")
        XCTAssertEqual(PictureFile.kind(of: Data("GIF89a…".utf8)), "gif")
        XCTAssertEqual(PictureFile.kind(of: Data("RIFF\u{0}\u{0}\u{0}\u{0}WEBPVP8 ".utf8)), "webp")
        XCTAssertNil(PictureFile.kind(of: Data("<svg>".utf8)))
        XCTAssertNil(PictureFile.kind(of: Data("RIFF\u{0}\u{0}\u{0}\u{0}WAVE".utf8)))
    }

    func testOnePictureIsKeptUnderOneName() throws {
        let folder = folder()
        let first = try PictureFile.keep(Self.png, ext: "png", in: folder)
        let again = try PictureFile.keep(Self.png, ext: "png", in: folder)
        let other = try PictureFile.keep(Self.png + Data([5]), ext: "png", in: folder)

        XCTAssertTrue(first.made)
        XCTAssertFalse(again.made)
        XCTAssertEqual(first.name, again.name)
        XCTAssertNotEqual(first.name, other.name)
        XCTAssertTrue(first.name.hasSuffix(".png"))
        XCTAssertEqual(first.name.count, 16 + 4)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, [first.name, other.name].sorted())
    }

    func testACopyOfAFileIsNamedByWhatItHolds() throws {
        let source = folder()
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let path = source.appendingPathComponent("Снимок.PNG").path
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Self.png))
        let target = folder()

        let copied = try PictureFile.keep(copyOf: path, in: target)

        XCTAssertEqual(copied.name, PictureFile.name(of: Self.png, ext: "png"))
        XCTAssertEqual(FileManager.default.contents(atPath: target.appendingPathComponent(copied.name).path), Self.png)
    }

    func testAPictureTooLargeOrOfAnotherKindIsRefused() throws {
        let source = folder()
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let large = source.appendingPathComponent("large.png").path
        XCTAssertTrue(FileManager.default.createFile(atPath: large, contents: nil))
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: large))
        try handle.truncate(atOffset: UInt64(PictureFile.largest + 1))
        try handle.close()
        let text = source.appendingPathComponent("notes.txt").path
        XCTAssertTrue(FileManager.default.createFile(atPath: text, contents: Data("x".utf8)))
        let tiff = source.appendingPathComponent("scan.tiff").path
        XCTAssertTrue(FileManager.default.createFile(atPath: tiff, contents: Data([0x49, 0x49, 0x2A, 0])))
        let target = folder()

        XCTAssertThrowsError(try PictureFile.keep(copyOf: large, in: target)) {
            XCTAssertEqual($0 as? PictureFile.Refusal, .tooLarge)
        }
        XCTAssertThrowsError(try PictureFile.keep(copyOf: text, in: target)) {
            XCTAssertEqual($0 as? PictureFile.Refusal, .notAPicture)
        }
        // The tracker takes a tiff; the Conversation keeps only what the
        // window draws.
        XCTAssertNoThrow(try PictureFile.check(tiff))
        XCTAssertThrowsError(try PictureFile.keep(copyOf: tiff, in: target))
        XCTAssertThrowsError(try PictureFile.keep(copyOf: source.appendingPathComponent("gone.png").path, in: target))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }
}
