import XCTest

@testable import saqlume

/// The messages told to the window's journal while [body] runs.
func toldToTheWindow(_ body: () -> Void) -> [String] {
  let errors = HostErrors.shared
  var said: [String] = []
  errors.send = { line, written in
    said.append(line["message"] ?? "")
    written(true)
  }
  defer { errors.send = nil }
  errors.deliver()
  said = []
  body()
  return said
}

/// The Mac's errors on their way to the journal the owner sends (task 511).
final class HostErrorsTests: XCTestCase {
  private let moment = Date(timeIntervalSince1970: 1_798_000_000)

  func testALineCarriesNoWordsOfTheSystemsError() throws {
    let errors = HostErrors(now: { self.moment })
    var lines: [[String: String]] = []
    errors.send = { line, written in
      lines.append(line)
      written(true)
    }
    let refused = NSError(
      domain: NSCocoaErrorDomain, code: 513,
      userInfo: [
        NSLocalizedDescriptionKey: "You don’t have permission to save “Secret plan”.",
        NSFilePathErrorKey: "/Users/ann/Secret plan",
        NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: 13),
      ])

    errors.record(
      .nativeControl, "A picture could not be written.", error: refused, fields: [.code: "x"],
      detail: "/Users/ann/Secret plan")

    XCTAssertEqual(
      lines,
      [
        [
          "at": "2026-12-23T04:26:40Z", "category": "native_control",
          "message": "A picture could not be written.",
          "error": "NSCocoaErrorDomain 513 < NSPOSIXErrorDomain 13", "code": "x",
        ]
      ])
  }

  func testAnErrorWaitsUntilTheWindowHasWrittenIt() {
    let errors = HostErrors()
    errors.record(.terminal, "First.")
    var told: [String] = []
    var listens = false
    errors.send = { line, written in
      told.append(line["message"] ?? "")
      written(listens)
    }

    errors.record(.terminal, "Second.")
    XCTAssertEqual(told, ["First.", "Second."])

    listens = true
    errors.deliver()
    XCTAssertEqual(told, ["First.", "Second.", "First.", "Second."], "not written, told again")
    errors.deliver()
    XCTAssertEqual(told.count, 4, "written once and told no more")
  }

  func testAnErrorOnItsWayIsNotToldTwice() {
    let errors = HostErrors()
    var told = 0
    var answer: ((Bool) -> Void)?
    errors.send = { _, written in
      told += 1
      answer = written
    }
    errors.record(.terminal, "One.")
    errors.deliver()
    XCTAssertEqual(told, 1)
    answer?(true)
    errors.deliver()
    XCTAssertEqual(told, 1)
  }

  func testAnErrorOfAnotherQueueIsToldOnTheMainOne() {
    let errors = HostErrors()
    let told = expectation(description: "told")
    errors.send = { _, written in
      XCTAssertTrue(Thread.isMainThread)
      written(true)
      told.fulfill()
    }
    DispatchQueue.global().async { errors.record(.nativeControl, "Elsewhere.") }
    wait(for: [told], timeout: 5)
  }

  func testNoMoreThanTheMostWait() {
    let errors = HostErrors()
    for _ in 0..<(HostErrors.mostWaiting + 5) { errors.record(.terminal, "Again.") }
    var told = 0
    errors.send = { _, written in
      told += 1
      written(true)
    }
    errors.deliver()
    XCTAssertEqual(told, HostErrors.mostWaiting)
  }
}
