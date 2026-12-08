import Foundation
import XCTest
@testable import SaqlumeCore

final class ApplicationPathsTests: XCTestCase {
    func testCreatesPrivateRuntimeDirectoriesAndStablePaths() throws {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        try FileManager.default.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o777]
        )

        let paths = try ApplicationPaths(baseDirectory: temporaryRoot)

        XCTAssertEqual(paths.databaseURL, temporaryRoot.appendingPathComponent("saqlume.sqlite3"))
        XCTAssertEqual(paths.runURL, temporaryRoot.appendingPathComponent("run", isDirectory: true))
        XCTAssertEqual(paths.socketURL, paths.runURL.appendingPathComponent("helper.sock"))
        XCTAssertEqual(paths.logsURL, temporaryRoot.appendingPathComponent("logs", isDirectory: true))
        XCTAssertEqual(paths.binURL, temporaryRoot.appendingPathComponent("bin", isDirectory: true))

        for directory in [temporaryRoot, paths.runURL, paths.logsURL, paths.binURL] {
            XCTAssertEqual(try permissions(of: directory), 0o700, "Unexpected mode for \(directory.path)")
        }
    }

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue & 0o777
    }
}
