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
    XCTAssertNil(page.key)
    XCTAssertEqual(
      HtmlPageArguments(["path": "/work/a.html", "root": "/work", "key": "job:1\n/work/a.html"])?
        .key, "job:1\n/work/a.html")
  }

  /// A page made again for its tab, the owner's answer of 2026-12-17: «А:
  /// страница живёт, пока вкладка открыта».
  private func arguments(_ path: String, key: String?) throws -> HtmlPageArguments {
    var map: [String: Any] = ["path": path, "root": "/work"]
    map["key"] = key
    return try XCTUnwrap(HtmlPageArguments(map))
  }

  /// A tab shown again gets its own page back, out of the view it was in;
  /// another tab, another file or a page with no key gets a page of its own.
  func testATabShownAgainGetsItsPageBack() throws {
    let pages = HtmlPages()
    let first = HtmlPageView(try arguments("/work/a.html", key: "job:1\n/work/a.html"), pages: pages)
    let again = HtmlPageView(try arguments("/work/a.html", key: "job:1\n/work/a.html"), pages: pages)

    XCTAssertTrue(again.web === first.web)
    XCTAssertTrue(again.web.superview === again)
    XCTAssertTrue(first.subviews.isEmpty)
    XCTAssertTrue(again.web.navigationDelegate === pages)

    let otherRow = HtmlPageView(try arguments("/work/a.html", key: "job:2\n/work/a.html"), pages: pages)
    let unkeyed = HtmlPageView(try arguments("/work/a.html", key: nil), pages: pages)
    XCTAssertFalse(otherRow.web === again.web)
    XCTAssertFalse(unkeyed.web === again.web)
    XCTAssertEqual(Set(pages.pages.keys), ["job:1\n/work/a.html", "job:2\n/work/a.html"])
  }

  /// A key that comes back with another file — a renamed tab — loads that.
  func testAnotherFileUnderTheKeyIsANewPage() throws {
    let pages = HtmlPages()
    let first = HtmlPageView(try arguments("/work/a.html", key: "k"), pages: pages)
    let next = HtmlPageView(try arguments("/work/b.html", key: "k"), pages: pages)

    XCTAssertFalse(next.web === first.web)
    XCTAssertEqual(next.loaded?.file.path, "/work/b.html")
    XCTAssertTrue(pages.pages["k"] === next.web)
  }

  /// The tabs open are kept; a page whose tab closed goes, and its tab, open
  /// again, loads anew.
  func testATabClosedLetsItsPageGo() throws {
    let pages = HtmlPages()
    let a = HtmlPageView(try arguments("/work/a.html", key: "a"), pages: pages)
    _ = HtmlPageView(try arguments("/work/b.html", key: "b"), pages: pages)

    pages.keep(["a", "c"])
    XCTAssertEqual(Set(pages.pages.keys), ["a"])
    XCTAssertTrue(HtmlPageView(try arguments("/work/a.html", key: "a"), pages: pages).web === a.web)

    pages.keep([])
    XCTAssertTrue(pages.pages.isEmpty)
    XCTAssertFalse(HtmlPageView(try arguments("/work/a.html", key: "a"), pages: pages).web === a.web)
  }

  /// Dart names the open tabs with `keep`; anything else is not this
  /// channel's.
  func testTheChannelKeepsTheTabsItNames() throws {
    let pages = HtmlPages()
    _ = HtmlPageView(try arguments("/work/a.html", key: "a"), pages: pages)
    _ = HtmlPageView(try arguments("/work/b.html", key: "b"), pages: pages)

    XCTAssertNil(HtmlPage.answer(FlutterMethodCall(methodName: "keep", arguments: ["b"]), pages: pages))
    XCTAssertEqual(Set(pages.pages.keys), ["b"])
    XCTAssertTrue(
      HtmlPage.answer(FlutterMethodCall(methodName: "keep", arguments: "b"), pages: pages)
        as AnyObject === FlutterMethodNotImplemented as AnyObject)
    XCTAssertTrue(
      HtmlPage.answer(FlutterMethodCall(methodName: "reload", arguments: nil), pages: pages)
        as AnyObject === FlutterMethodNotImplemented as AnyObject)
    XCTAssertEqual(Set(pages.pages.keys), ["b"])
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
      HtmlPageFactory(pages: HtmlPages()).create(
        withViewIdentifier: 7, arguments: ["path": "/work/a.html", "root": "/work"])
        as? HtmlPageView)

    XCTAssertEqual(view.loaded?.file.path, "/work/a.html")
    XCTAssertEqual(view.loaded?.root.path, "/work")
    XCTAssertTrue(view.web.superview === view)
    XCTAssertTrue(view.web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
    XCTAssertTrue(HtmlPageFactory(pages: HtmlPages()).createArgsCodec() is FlutterStandardMessageCodec)
  }

  func testWrongArgumentsMakeAnEmptyView() throws {
    let view = try XCTUnwrap(
      HtmlPageFactory(pages: HtmlPages()).create(withViewIdentifier: 7, arguments: nil) as? HtmlPageView)

    XCTAssertNil(view.loaded)
    XCTAssertNil(view.web.url)
  }

  /// The page fills its view as the view changes size.
  func testThePageFillsItsView() {
    let view = HtmlPageView(nil, pages: HtmlPages())
    view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    view.layout()

    XCTAssertEqual(view.web.frame, view.bounds)
  }

  func testTheFocusIsInAPageOnItOrInside() {
    let view = HtmlPageView(nil, pages: HtmlPages())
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
    keyCode: UInt16 = HtmlPage.tabKeyCode, characters: String = "\t",
    in window: NSWindow? = nil
  ) throws -> NSEvent {
    try XCTUnwrap(
      NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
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
    let view = HtmlPageView(nil, pages: HtmlPages())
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

extension HtmlPageTests {
  /// The press as AppKit delivers it, the owner's word of 2026-12-16 after
  /// the first fix, «ничего не изменилось»: a key with Control goes to the
  /// window's key equivalents first, where `WKWebView` takes it for the
  /// page, and only a key no one took comes down to the first responder.
  func testControlTabGoesPastThePageAsTheWindowSendsIt() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
      backing: .buffered, defer: false)
    let above = KeyRecorder(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    window.contentView = above
    let view = HtmlPageView(nil, pages: HtmlPages())
    view.frame = above.bounds
    above.addSubview(view)
    view.layout()
    XCTAssertTrue(window.makeFirstResponder(view.web))

    for flags: NSEvent.ModifierFlags in [[.control], [.control, .shift]] {
      let down = try key(.keyDown, flags, in: window)
      if !window.performKeyEquivalent(with: down) { window.sendEvent(down) }
      window.sendEvent(try key(.keyUp, flags, in: window))
    }
    XCTAssertEqual(above.keys, ["down", "up", "down", "up"])
  }
}

extension HtmlPageTests {
  /// A window with Flutter's view, which takes the keys, as its content.
  private func flutterWindow() -> (NSWindow, KeyRecorder) {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
      backing: .buffered, defer: false)
    let flutter = KeyRecorder(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    flutter.takesKeys = true
    window.contentView = flutter
    return (window, flutter)
  }

  /// The owner on 2026-12-17: «при переходе с вкладки на вкладку пропадает
  /// фокус». A page that held the keys gives them back to Flutter when its
  /// tab goes, and takes them again when it comes back.
  func testThePageTakesTheKeysWithItsTabAndGivesThemBack() throws {
    let (window, flutter) = flutterWindow()
    let pages = HtmlPages()
    let page = try arguments("/p/deck.html", key: "row\n/p/deck.html")
    var view = HtmlPageView(page, pages: pages)
    // The engine puts a platform view into a container of its own.
    var container = NSView()
    container.addSubview(view)
    XCTAssertTrue(window.makeFirstResponder(flutter))
    flutter.addSubview(container)
    XCTAssertTrue(window.firstResponder === view.web, "shown, the page takes the keys")

    container.removeFromSuperview()
    XCTAssertTrue(window.firstResponder === flutter, "gone, it gives them to Flutter")

    view = HtmlPageView(page, pages: pages)
    container = NSView()
    container.addSubview(view)
    flutter.addSubview(container)
    XCTAssertTrue(window.firstResponder === view.web, "shown again, it takes them again")
  }

  /// The owner on 2026-12-17: «при возврате на вкладку почти всегда
  /// показывается и висит окно стека Ctrl-Tab». The page takes the keys
  /// while Control is down; Control let go must reach Flutter, which ends
  /// the round on it.
  func testControlLetGoReachesFlutterPastThePage() throws {
    let (window, flutter) = flutterWindow()
    let view = HtmlPageView(nil, pages: HtmlPages())
    view.frame = flutter.bounds
    flutter.addSubview(view)
    XCTAssertTrue(window.firstResponder === view.web)

    for flags: NSEvent.ModifierFlags in [[.control], []] {
      window.sendEvent(
        try key(.flagsChanged, flags, keyCode: 59, characters: "", in: window))
    }
    XCTAssertEqual(flutter.keys, ["flags", "flags"])
  }

  /// A page shown while a field of Flutter's, or anything else, has the keys
  /// leaves them there.
  func testThePageLeavesTheKeysToWhoeverElseHasThem() {
    let (window, flutter) = flutterWindow()
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    flutter.addSubview(field)
    XCTAssertTrue(window.makeFirstResponder(field))
    let keys = window.firstResponder

    flutter.addSubview(HtmlPageView(nil, pages: HtmlPages()))
    XCTAssertTrue(window.firstResponder === keys)
  }

  /// A page that did not hold the keys leaves them where they are when it
  /// goes.
  func testAPageWithoutTheKeysLeavesThemWhenItGoes() {
    let (window, flutter) = flutterWindow()
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
    let view = HtmlPageView(nil, pages: HtmlPages())
    flutter.addSubview(view)
    flutter.addSubview(field)
    XCTAssertTrue(window.makeFirstResponder(field))
    let keys = window.firstResponder

    view.removeFromSuperview()
    XCTAssertTrue(window.firstResponder === keys)
  }
}

/// A view that writes down the keys that reach it.
private final class KeyRecorder: NSView {
  var keys: [String] = []
  /// Whether it takes the keys, as Flutter's view does.
  var takesKeys = false
  override var acceptsFirstResponder: Bool { takesKeys }
  override func keyDown(with event: NSEvent) { keys.append("down") }
  override func keyUp(with event: NSEvent) { keys.append("up") }
  override func flagsChanged(with event: NSEvent) { keys.append("flags") }
}
