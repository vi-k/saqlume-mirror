import FlutterMacOS
import WebKit
import XCTest

@testable import saqlume

/// An html page in a tab (task 394): what Dart's arguments make, what the
/// page loads, and where «Edit» sends its items while the focus is on it.
final class HtmlPageTests: XCTestCase {
  func testTheArgumentsAreTheFileAndTheFolderItMayRead() throws {
    let page = try XCTUnwrap(
      HtmlPageArguments(["path": "/work/deck/local/deck.html", "root": "/work"]))

    XCTAssertEqual(page.file.path, "/work/deck/local/deck.html")
    XCTAssertEqual(page.root.path, "/work")
    XCTAssertTrue(page.root.hasDirectoryPath)
  }

  /// Anything else makes an empty view rather than a page of another file.
  func testOtherArgumentsMakeNoPage() {
    XCTAssertNil(HtmlPageArguments(nil))
    XCTAssertNil(HtmlPageArguments(["path": "/work/a.html"]))
    XCTAssertNil(HtmlPageArguments(["path": "a.html", "root": "/work"]))
    XCTAssertNil(HtmlPageArguments(["path": "/work/a.html", "root": "work"]))
    XCTAssertNil(HtmlPageArguments(["path": 1, "root": "/work"]))
  }

  func testTheFactoryMakesAPageThatLoadsTheFile() throws {
    let view = try XCTUnwrap(
      HtmlPageFactory().create(
        withViewIdentifier: 7, arguments: ["path": "/work/a.html", "root": "/work"])
        as? HtmlPageView)

    XCTAssertEqual(view.loaded?.file.path, "/work/a.html")
    XCTAssertEqual(view.loaded?.root.path, "/work")
    XCTAssertTrue(view.web.superview === view)
    XCTAssertTrue(view.web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
    XCTAssertTrue(HtmlPageFactory().createArgsCodec() is FlutterStandardMessageCodec)
  }

  func testWrongArgumentsMakeAnEmptyView() throws {
    let view = try XCTUnwrap(
      HtmlPageFactory().create(withViewIdentifier: 7, arguments: nil) as? HtmlPageView)

    XCTAssertNil(view.loaded)
    XCTAssertNil(view.web.url)
  }

  /// The page fills its view as the view changes size.
  func testThePageFillsItsView() {
    let view = HtmlPageView(nil)
    view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    view.layout()

    XCTAssertEqual(view.web.frame, view.bounds)
  }

  func testTheFocusIsInAPageOnItOrInside() {
    let view = HtmlPageView(nil)
    let inside = NSView()
    view.web.addSubview(inside)

    XCTAssertTrue(HtmlPage.holdsFocus(view.web))
    XCTAssertTrue(HtmlPage.holdsFocus(inside))
    XCTAssertFalse(HtmlPage.holdsFocus(view), "the page's frame, not the page")
    XCTAssertFalse(HtmlPage.holdsFocus(NSView()))
    XCTAssertFalse(HtmlPage.holdsFocus(NSWindow()))
    XCTAssertFalse(HtmlPage.holdsFocus(nil))
  }

  /// While the focus is in a page, an item of the nib goes to the page with
  /// its own action and not to Flutter; «Find» stays the window's, as the
  /// page has nothing to answer it with.
  func testEditGoesToThePageWhileTheFocusIsThere() throws {
    let main = NSMenu()
    let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    edit.submenu = NSMenu(title: "Edit")
    let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.submenu?.addItem(copy)
    main.addItem(edit)
    var inPage = true
    var sent: [String] = []
    let menu = EditMenu(focusInPage: { inPage }) { sent.append($0) }
    menu.install(in: main)
    let find = try XCTUnwrap(menu.find.submenu?.items.first)

    _ = copy.target?.perform(copy.action, with: copy)
    _ = find.target?.perform(find.action, with: find)
    XCTAssertEqual(sent, ["find"])

    inPage = false
    _ = copy.target?.perform(copy.action, with: copy)
    XCTAssertEqual(sent, ["find", "copy"])
  }

  /// A key press of Tab, or of [characters] at [keyCode], with [flags].
  private func key(
    _ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags,
    keyCode: UInt16 = HtmlPage.tabKeyCode, characters: String = "\t"
  ) throws -> NSEvent {
    try XCTUnwrap(
      NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: 0, context: nil, characters: characters,
        charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
  }

  /// Control-Tab turns the centre, with Shift too; Tab alone, with Command
  /// or Option, or another key with Control is the page's.
  func testControlTabIsTheWindowsKey() throws {
    XCTAssertTrue(HtmlPage.isWindowKey(try key(.keyDown, [.control])))
    XCTAssertTrue(HtmlPage.isWindowKey(try key(.keyDown, [.control, .shift])))
    XCTAssertTrue(HtmlPage.isWindowKey(try key(.keyDown, [.control, .capsLock])))
    XCTAssertFalse(HtmlPage.isWindowKey(try key(.keyDown, [])))
    XCTAssertFalse(HtmlPage.isWindowKey(try key(.keyDown, [.shift])))
    XCTAssertFalse(HtmlPage.isWindowKey(try key(.keyDown, [.control, .command])))
    XCTAssertFalse(HtmlPage.isWindowKey(try key(.keyDown, [.control, .option])))
    XCTAssertFalse(
      HtmlPage.isWindowKey(try key(.keyDown, [.control], keyCode: 0, characters: "a")))
  }

  /// The owner on 2026-12-16: «когда курсор в поле, Ctrl-Tab не работает».
  /// Control-Tab goes past the page up the responder chain, down and up; a
  /// key of the page's goes to the page.
  func testControlTabGoesPastThePage() throws {
    let above = KeyRecorder()
    let view = HtmlPageView(nil)
    above.addSubview(view)

    view.web.keyDown(with: try key(.keyDown, [.control]))
    view.web.keyUp(with: try key(.keyUp, [.control]))
    view.web.keyDown(with: try key(.keyDown, [.control, .shift]))
    XCTAssertEqual(above.keys, ["down", "up", "down"])

    view.web.keyDown(with: try key(.keyDown, []))
    view.web.keyDown(with: try key(.keyDown, [.control], keyCode: 0, characters: "a"))
    XCTAssertEqual(above.keys, ["down", "up", "down"], "the page's keys stay the page's")
  }
}

/// A view that writes down the keys that reach it.
private final class KeyRecorder: NSView {
  var keys: [String] = []
  override func keyDown(with event: NSEvent) { keys.append("down") }
  override func keyUp(with event: NSEvent) { keys.append("up") }
}
