import Cocoa
import FlutterMacOS
import XCTest

@testable import saqlume

/// The window comes up for the owner and stays away in the test host, the
/// menus are built before the channel speaks, and a close leaves the app
/// running: the Dock brings the window back, there is no menu bar item.
final class MenuBarLifecycleTests: XCTestCase {
  /// `LSUIElement` stays in the bundle and the owner's app turns itself into
  /// an ordinary one at launch (see `AppWindow.activationPolicy`): the host
  /// of these cases is this same bundle, and it must not take the Dock.
  func testTheTestHostRunsWithoutADockIcon() {
    XCTAssertEqual(Bundle.main.infoDictionary?["LSUIElement"] as? Bool, true)
    XCTAssertEqual(NSApp.activationPolicy(), .accessory)
  }

  func testClosingTheWindowLeavesTheAppRunning() throws {
    let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)

    XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp))
  }

  /// The Dock is the one way back to a closed window, and the consent plaque
  /// in the screen's corner is a visible window of the app while it is
  /// closed: the window's own visibility decides, not AppKit's
  /// `hasVisibleWindows`. Never ordered in, so nothing comes up on screen.
  func testTheDockBringsBackAWindowThatIsNotOnScreen() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
      styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false

    XCTAssertFalse(window.isVisible)
    XCTAssertTrue(AppDelegate.reopenShows(window))
    XCTAssertTrue(AppDelegate.reopenShows(nil))
  }

  func testTheNativeControlChannelIsServedOnceTheEngineExists() throws {
    let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)

    XCTAssertNotNil(
      delegate.nativeControl,
      "Without a Flutter view controller to hang it on, the channel is never served.")
  }

  /// The ordering a colleague's first launch broke, and the reason it was
  /// invisible here.
  ///
  /// The nib starts the dashboard's engine before either launch notification,
  /// and that engine asks the host for the registration state as its first act.
  /// While the channel was served in `applicationDidFinishLaunching` there was a
  /// window in which that question reached nobody: measured by turning the run
  /// loop between the two notifications, which is what a cold first launch on
  /// another Mac does. The one call answered `MissingPluginException`, the
  /// channel was served correctly a moment later, and nothing was logged —
  /// which is exactly what the colleague's log showed: nothing.
  /// The window is borrowed from the running app rather than built here: a
  /// second `FlutterViewController` in this process brings up a second engine,
  /// and that crashes the test host. What is under test is the delegate's
  /// ordering, and one live window serves it.
  func testTheChannelIsServedBeforeTheLaunchIsOver() throws {
    let live = try XCTUnwrap(NSApp.delegate as? AppDelegate)
    let window = try XCTUnwrap(live.mainFlutterWindow)
    let delegate = AppDelegate()
    delegate.mainFlutterWindow = window

    delegate.applicationWillFinishLaunching(
      Notification(name: NSApplication.willFinishLaunchingNotification))

    XCTAssertNotNil(
      delegate.nativeControl,
      "the engine can ask before the launch is over, so the channel has to be there by then")
  }

  /// Serving is attempted more than once on purpose: losing the race at launch
  /// used to leave the app answering `MissingPluginException` for the rest of
  /// its life, with no log line and no second try. What a retry must not do is
  /// build a second channel — `setMethodCallHandler` replaces the handler, so a
  /// rebuild would quietly drop the one already serving.
  func testServingTheChannelAgainKeepsTheOneAlreadyServing() throws {
    let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
    let served = try XCTUnwrap(delegate.nativeControl)

    delegate.serveNativeControlIfNeeded()

    XCTAssertTrue(
      delegate.nativeControl === served,
      "a retry rebuilt the channel and dropped the handler already serving")
  }

  /// What this holds is the menu item, not the closing.
  ///
  /// The panel is never *made* key — it is shown with `orderFront` so that
  /// reading it costs the work beside it no focus — so ⌘W reaches it only after
  /// the owner has clicked in it, which AppKit answers by making a titled window
  /// key. That step is a click in a running app and is not reachable from here;
  /// what is reachable is that the key equivalent exists at all, and it was
  /// missing once.
  func testTheMainMenuCarriesTheKeyboardCloseAWindowNeedsToBeClosable() throws {
    let mainMenu = try XCTUnwrap(NSApp.mainMenu)

    let close = mainMenu.items
      .compactMap(\.submenu)
      .flatMap(\.items)
      .first { $0.action == #selector(NSWindow.performClose(_:)) }

    let item = try XCTUnwrap(close, "no menu item closes the window")
    XCTAssertEqual(item.keyEquivalent, "w")
    XCTAssertEqual(item.keyEquivalentModifierMask, .command)
  }

  /// The menu bar was never shown while the app was a menu-bar one, so the
  /// template's placeholder lived on in it unseen. `FlutterAppDelegate`
  /// writes the app's name over it in the app menu's items at launch, but
  /// not in the item that holds them; the nib says the name itself now.
  func testNoTitleInTheMainMenuIsTheTemplatesPlaceholder() throws {
    let mainMenu = try XCTUnwrap(NSApp.mainMenu)
    func titles(of menu: NSMenu) -> [String] {
      [menu.title] + menu.items.flatMap { [$0.title] + ($0.submenu.map(titles(of:)) ?? []) }
    }

    XCTAssertEqual(titles(of: mainMenu).filter { $0.contains("APP_NAME") }, [])
  }

  /// Review fix: the engine starts in the nib, before either launch
  /// notification, and the run loop can turn between the two. Whatever it
  /// says once the channel is served — the page's title, how narrow the
  /// window may be with a side folded, the «View» menu's words — must not be
  /// undone by the rest of the launch.
  ///
  /// The window is borrowed from the running app, for the reason
  /// `testTheChannelIsServedBeforeTheLaunchIsOver` gives; the menu bar is
  /// one of the case's own, so the second delegate's «View» items do not
  /// land in the running app's.
  func testWhatTheWindowIsToldBeforeTheLaunchIsOverOutlivesIt() throws {
    let live = try XCTUnwrap(NSApp.delegate as? AppDelegate)
    let window = try XCTUnwrap(live.mainFlutterWindow)
    let liveMenu = NSApp.mainMenu
    let (title, minimum, frame) = (window.title, window.contentMinSize, window.frame)
    addTeardownBlock {
      NSApp.mainMenu = liveMenu
      window.title = title
      window.contentMinSize = minimum
      window.setFrame(frame, display: false)
    }
    let menu = NSMenu()
    let view = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
    view.submenu = NSMenu(title: "View")
    view.submenu?.addItem(
      NSMenuItem(
        title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
        keyEquivalent: "f"))
    menu.addItem(view)
    NSApp.mainMenu = menu
    let delegate = AppDelegate()
    delegate.mainFlutterWindow = window

    delegate.applicationWillFinishLaunching(
      Notification(name: NSApplication.willFinishLaunchingNotification))
    let channel = try XCTUnwrap(delegate.nativeControl)
    for (method, arguments) in [
      ("setWindowTitle", ["title": "saqlume — Обзор"] as [String: Any]),
      ("setMinimumWindowWidth", ["width": 745.0]),
      (
        "setMenuWords",
        [
          "quit": "Выйти из saqlume",
          "viewOverview": "Обзор", "viewAlerts": "Происшествия", "viewWorld": "Мир",
          "viewExplorer": "Проводник", "viewHealth": "Здоровье",
          "viewPreferences": "Настройки…", "viewFile": "Файл", "viewNewSession": "Новая сессия…",
          "viewNewSessionInFolder": "Новая сессия в папке", "viewTerminal": "Терминал",
        ]
      ),
    ] {
      channel.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { _ in }
    }
    delegate.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification))

    XCTAssertEqual(window.title, "saqlume — Обзор")
    XCTAssertEqual(window.contentMinSize.width, 745)
    // Health stands first under «Panels», the Explorer next; the other tabs
    // were handed no words here.
    let items = try XCTUnwrap(view.submenu?.items)
    XCTAssertEqual(
      [
        items[0], items[1], items[2], try XCTUnwrap(items[3].submenu?.items[0]),
        try XCTUnwrap(items[3].submenu?.items[1]),
      ].map(\.title),
      ["Обзор", "Происшествия", "Мир", "Здоровье", "Проводник"])
    XCTAssertEqual(NSApp.activationPolicy(), .accessory)
    XCTAssertFalse(window.isVisible)
  }

  /// Review fix: the nib's window is not put on screen by the nib. Only the
  /// launch shows it, once dressed — at the nib's 800×600 it flashed in the
  /// corner first. Read from the nib's source: the compiled nib keeps the
  /// flag in a format nothing here can open, and loading it again would start
  /// a second engine.
  func testTheNibLeavesTheWindowHiddenUntilTheLaunchDressesIt() throws {
    let source = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Runner/Base.lproj/MainMenu.xib")
    let nib = try XMLDocument(contentsOf: source)

    let windows = try nib.nodes(forXPath: "//window[@customClass='MainFlutterWindow']")
    let window = try XCTUnwrap(windows.first as? XMLElement)
    XCTAssertEqual(windows.count, 1)
    XCTAssertEqual(window.attribute(forName: "visibleAtLaunch")?.stringValue, "NO")
  }

  /// Review fix: an ordinary app gets AppKit's own tab items, and they would
  /// promise a second window. The window is one and has no tabs.
  func testTheWindowCannotBeTabbed() throws {
    let live = try XCTUnwrap(NSApp.delegate as? AppDelegate)
    let window = try XCTUnwrap(live.mainFlutterWindow)

    XCTAssertFalse(NSWindow.allowsAutomaticWindowTabbing)
    XCTAssertEqual(window.tabbingMode, .disallowed)
  }

  /// «View → Signs» puts the robot over the cup, and the ink of each weighs
  /// the same about the square's middle, give a pixel, inside the square.
  /// The cup came out of the panel two units out of the square on the left,
  /// the owner's «роботы и чашки в меню сейчас не симметричны» of 2026-11-02;
  /// set by its edges instead, its body still stood left of the robot's head.
  func testTheRobotAndTheCupOfTheSignsMenuStandOnTheMiddle() throws {
    let side = 160
    for sign in [MenuSign.robot, .cup] {
      let bitmap = try XCTUnwrap(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
          samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
          bytesPerRow: 0, bitsPerPixel: 0))
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
      sign.image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
      NSGraphicsContext.restoreGraphicsState()
      var weight = 0.0, moment = 0.0
      var columns: [Int] = []
      for x in 0..<side {
        var column = 0.0
        for y in 0..<side { column += Double(bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) }
        weight += column
        moment += column * (Double(x) + 0.5)
        if column > 0.5 { columns.append(x) }
      }
      XCTAssertEqual(moment / weight, Double(side) / 2, accuracy: 1, "\(sign): the ink's middle")
      // Inside the square the sign is drawn into, a point in from the edge.
      let left = try XCTUnwrap(columns.first), right = side - 1 - (try XCTUnwrap(columns.last))
      XCTAssertGreaterThanOrEqual(left, side / 16, "\(sign)")
      XCTAssertGreaterThanOrEqual(right, side / 16, "\(sign)")
    }
  }
}
