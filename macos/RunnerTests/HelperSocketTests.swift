import Darwin
import XCTest

@testable import saqlume

/// The data folder is removed only when the helper has stopped, and the socket
/// is what says so. A file that outlives its listener is not a corner case: the
/// first field run left one behind, and taking the file for a running helper
/// would refuse the removal for good.
final class HelperSocketTests: XCTestCase {
  func testNothingIsAnsweringWhenThereIsNoSocketAtAll() {
    let missing = temporaryDirectory().appendingPathComponent("s.sock")

    XCTAssertFalse(HelperSocket.isAnswering(at: missing))
  }

  func testNothingIsAnsweringWhenAPlainFileSitsAtThePath() throws {
    let path = temporaryDirectory().appendingPathComponent("s.sock")
    try Data().write(to: path)

    XCTAssertFalse(HelperSocket.isAnswering(at: path))
  }

  func testNothingIsAnsweringWhenTheSocketOutlivedItsListener() throws {
    let path = temporaryDirectory().appendingPathComponent("s.sock")
    let listener = try bindListener(at: path)
    close(listener)

    XCTAssertTrue(
      FileManager.default.fileExists(atPath: path.path),
      "the case only means anything while the file is still there")
    XCTAssertFalse(HelperSocket.isAnswering(at: path))
  }

  func testSomethingIsAnsweringWhileTheListenerIsUp() throws {
    let path = temporaryDirectory().appendingPathComponent("s.sock")
    let listener = try bindListener(at: path)
    defer { close(listener) }

    XCTAssertTrue(HelperSocket.isAnswering(at: path))
  }

  /// Kept short on purpose: `sun_path` holds 104 bytes, and a temporary
  /// directory named after a whole UUID does not leave room for the socket.
  private func temporaryDirectory() -> URL {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("sq-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory
  }

  private func bindListener(at url: URL) throws -> Int32 {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    try XCTSkipIf(descriptor < 0, "the machine refused a Unix socket")
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let path = url.path
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    try XCTSkipIf(path.utf8.count >= capacity, "no room for a socket path here")
    withUnsafeMutablePointer(to: &address.sun_path) { field in
      field.withMemoryRebound(to: CChar.self, capacity: capacity) {
        _ = strlcpy($0, path, capacity)
      }
    }
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(descriptor, $0, length)
      }
    }
    XCTAssertEqual(bound, 0, "bind failed with errno \(errno)")
    XCTAssertEqual(listen(descriptor, 1), 0)
    return descriptor
  }
}
