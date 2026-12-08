import Darwin
import XCTest

@testable import saqlume

/// A second copy of the app gives way to the first, and only to a first that
/// is still holding on. A lock is per open file, so one process stands in for
/// two copies here.
final class SingleInstanceTests: XCTestCase {
  func testTheFirstCopyTakesTheLockAndWritesItsPID() throws {
    let url = temporaryLock()

    guard case let .taken(lock) = SingleInstance.claim(at: url, attempts: 1, pid: 4242) else {
      return XCTFail("the first claim should take the lock")
    }
    defer { lock.release() }

    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "4242\n")
  }

  func testASecondCopyIsToldWhoHoldsTheLock() {
    let url = temporaryLock()
    guard case let .taken(first) = SingleInstance.claim(at: url, attempts: 1, pid: 4242) else {
      return XCTFail("the first claim should take the lock")
    }
    defer { first.release() }

    guard case let .heldBy(holder) = SingleInstance.claim(at: url, attempts: 2, pause: 1_000, pid: 5353) else {
      return XCTFail("the second claim should give way")
    }
    XCTAssertEqual(holder, 4242)
  }

  func testACopyStartsOnceTheFirstHasLetGo() {
    let url = temporaryLock()
    guard case let .taken(first) = SingleInstance.claim(at: url, attempts: 1, pid: 4242) else {
      return XCTFail("the first claim should take the lock")
    }
    first.release()

    guard case let .taken(second) = SingleInstance.claim(at: url, attempts: 1, pid: 5353) else {
      return XCTFail("a released lock should be taken again")
    }
    second.release()
  }

  /// A killed copy leaves its PID in the file, and the file is not the lock.
  func testTheFileOfACopyThatDiedDoesNotHoldAnyoneBack() throws {
    let url = temporaryLock()
    try "4242\n".write(to: url, atomically: true, encoding: .utf8)

    guard case let .taken(lock) = SingleInstance.claim(at: url, attempts: 1, pid: 5353) else {
      return XCTFail("a file nobody holds should not stop the launch")
    }
    defer { lock.release() }
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "5353\n")
  }

  private func temporaryLock() -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("SingleInstanceTests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory.appendingPathComponent("app.lock")
  }
}
