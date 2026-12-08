import XCTest

@testable import saqlume

/// Which window an agent's `app` and `title` name: the topmost of the
/// ordinary windows on the screen that answer to both.
final class ScreenCaptureTests: XCTestCase {
  private static func window(
    _ id: UInt32, owner: String, bundleID: String? = nil, title: String? = nil,
    layer: Int = 0, onScreen: Bool = true
  ) -> ScreenWindow {
    ScreenWindow(
      id: id, layer: layer, owner: owner, bundleID: bundleID, title: title, onScreen: onScreen)
  }

  func testTheAppIsMatchedByNameOrBundleWithoutCase() {
    let windows = [
      Self.window(1, owner: "Finder", bundleID: "com.apple.finder"),
      Self.window(2, owner: "Simulator", bundleID: "com.apple.iphonesimulator", title: "iPhone 16"),
    ]

    XCTAssertEqual(ScreenCapture.choose(windows, app: "simulator", title: nil)?.id, 2)
    XCTAssertEqual(ScreenCapture.choose(windows, app: "COM.APPLE.FINDER", title: nil)?.id, 1)
    XCTAssertNil(ScreenCapture.choose(windows, app: "Simul", title: nil), "a name, not a part of one")
  }

  func testTheTitleIsAPartOfTheWindowsTitleWithoutCase() {
    let windows = [
      Self.window(1, owner: "Google Chrome", title: "Inbox — Mail"),
      Self.window(2, owner: "Google Chrome", title: "localhost:8080 — Saqlume docs"),
      Self.window(3, owner: "Google Chrome"),
    ]

    XCTAssertEqual(ScreenCapture.choose(windows, app: "Google Chrome", title: "LOCALHOST")?.id, 2)
    XCTAssertNil(ScreenCapture.choose(windows, app: "Google Chrome", title: "Slack"))
  }

  /// The list comes front to back, so the first that answers is the one on
  /// top. A menu, a panel above the windows, or a window off the screen is
  /// not what an agent means by a window of the app.
  func testTheTopmostOrdinaryWindowOnTheScreenIsChosen() {
    let windows = [
      Self.window(1, owner: "Simulator", title: "Menu", layer: 25),
      Self.window(2, owner: "Simulator", title: "Hidden", onScreen: false),
      Self.window(3, owner: "Simulator", title: "iPhone 16"),
      Self.window(4, owner: "Simulator", title: "iPad"),
    ]

    XCTAssertEqual(ScreenCapture.choose(windows, app: "Simulator", title: nil)?.id, 3)
  }
}
