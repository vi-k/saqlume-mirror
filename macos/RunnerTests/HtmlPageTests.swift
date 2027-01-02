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
  private func arguments(
    _ path: String, key: String?, place: Int? = nil, anchor: String? = nil
  ) throws -> HtmlPageArguments {
    var map: [String: Any] = ["path": path, "root": "/work"]
    map["key"] = key
    map["place"] = place
    map["anchor"] = anchor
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
        with: type, location: .zero, modifierFlags: flags,
        timestamp: ProcessInfo.processInfo.systemUptime,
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
  /// A key the page gave back, WebKit sending it to [keyDown] a second time,
  /// is not taken for the page again when the window, which Flutter hands it
  /// to, asks for a key equivalent: it went round ten thousand times a second
  /// (seen on a probe, 2027-01-02, task 647). The next key is the page's.
  func testAKeyThePageGaveBackIsNotTakenAgain() throws {
    let (window, _) = flutterWindow()
    let view = HtmlPageView(nil, pages: HtmlPages())
    view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
    window.contentView?.addSubview(view)
    XCTAssertTrue(window.makeFirstResponder(view.web))

    for (flags, keyCode, characters): (NSEvent.ModifierFlags, UInt16, String) in [
      ([], 6, "z"), ([], 36, "\r"), ([.control], 38, "j"),
    ] {
      let what = characters.debugDescription
      let down = try key(.keyDown, flags, keyCode: keyCode, characters: characters, in: window)
      view.web.keyDown(with: down)
      XCTAssertTrue(view.web.performKeyEquivalent(with: down), "\(what), the page has it")
      view.web.keyDown(with: down)
      XCTAssertFalse(view.web.performKeyEquivalent(with: down), "\(what), given back")
    }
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

/// A link out of the page: the owner's requirements of 2026-12-16, a site
/// goes to the browser, another file as a Cmd-click does.
extension HtmlPageTests {
  func testThePageStaysWithinItsOwnFile() throws {
    let file = URL(fileURLWithPath: "/p/deck.html")
    let anchor = try XCTUnwrap(URL(string: "file:///p/deck.html#end"))
    XCTAssertTrue(HtmlPage.stays(file, inMainFrame: true, file: file), "its own load")
    XCTAssertTrue(HtmlPage.stays(anchor, inMainFrame: true, file: file), "an anchor")
    XCTAssertTrue(
      HtmlPage.stays(try XCTUnwrap(URL(string: "about:blank")), inMainFrame: true, file: file))
    XCTAssertTrue(
      HtmlPage.stays(try XCTUnwrap(URL(string: "https://example.com")), inMainFrame: false, file: file),
      "a frame inside the page loads what it loads")

    XCTAssertFalse(
      HtmlPage.stays(try XCTUnwrap(URL(string: "https://example.com")), inMainFrame: true, file: file))
    XCTAssertFalse(
      HtmlPage.stays(URL(fileURLWithPath: "/p/other.html"), inMainFrame: true, file: file))
    XCTAssertFalse(
      HtmlPage.stays(try XCTUnwrap(URL(string: "mailto:a@b.c")), inMainFrame: true, file: file))
    XCTAssertFalse(HtmlPage.stays(anchor, inMainFrame: nil, file: file), "a new window")
    XCTAssertFalse(HtmlPage.stays(file, inMainFrame: true, file: nil))
  }

  /// `target=_blank`, and a script's `window.open`: the address goes to
  /// Dart, and no window is made.
  func testANewWindowGoesToTheWindow() throws {
    let pages = HtmlPages()
    var left: [String] = []
    pages.leave = { left.append($0.absoluteString) }
    let web = pages.page(for: try arguments("/p/deck.html", key: "row\n/p/deck.html"))

    var decided: WKNavigationActionPolicy?
    pages.webView(web, decidePolicyFor: GoingTo("https://example.com/a")) { decided = $0 }
    XCTAssertEqual(decided, .cancel)
    let made = pages.webView(
      web, createWebViewWith: WKWebViewConfiguration(), for: GoingTo("https://example.com/b"),
      windowFeatures: WKWindowFeatures())
    XCTAssertNil(made)
    _ = pages.webView(
      web, createWebViewWith: WKWebViewConfiguration(), for: GoingTo("about:blank"),
      windowFeatures: WKWindowFeatures())
    XCTAssertEqual(left, ["https://example.com/a", "https://example.com/b"])
  }
}

/// A step of a page to [address], in no frame: into a new window.
private final class GoingTo: WKNavigationAction {
  private let address: String
  init(_ address: String) { self.address = address }
  override var request: URLRequest { URLRequest(url: URL(string: address)!) }
}

/// A page loads anew when its file is written: the owner's answer of
/// 2026-12-16, «Б: html и ресурсы в его папке».
extension HtmlPageTests {
  func testReloadReadsTheNamedPagesAgainFromTheDisk() throws {
    let pages = HtmlPages(make: { ReloadCounter($0) })
    let a = try XCTUnwrap(pages.page(for: try arguments("/work/a.html", key: "a")) as? ReloadCounter)
    let b = try XCTUnwrap(pages.page(for: try arguments("/work/b.html", key: "b")) as? ReloadCounter)

    XCTAssertNil(
      HtmlPage.answer(FlutterMethodCall(methodName: "reload", arguments: ["a", "gone"]), pages: pages))
    XCTAssertEqual(a.reloads, 1)
    XCTAssertEqual(b.reloads, 0)
  }
}

/// The place a page was read at, through a restart: task 394, «вкладка
/// переживает рестарт, как вкладка md».
extension HtmlPageTests {
  /// A tab shown again keeps its page wherever the layout last said it was.
  func testThePlaceGivenIsNoPartOfThePagesSameness() throws {
    let pages = HtmlPages(make: { LoadRecorder($0) })
    let first = pages.page(for: try arguments("/work/a.html", key: "a", place: 40, anchor: "#one"))
    let again = pages.page(for: try arguments("/work/a.html", key: "a", place: 900))
    XCTAssertTrue(first === again)
  }

  /// A page made with a place opens at its anchor and scrolls to its place
  /// once it has loaded, once; a reload of its own keeps its scroll itself.
  /// After its process ended it loads at the place it told last.
  func testAPageOpensWhereItWasRead() throws {
    let page = try XCTUnwrap(
      HtmlPages(make: { LoadRecorder($0) })
        .page(for: try arguments("/work/a.html", key: "a", place: 340, anchor: "#two"))
        as? LoadRecorder)
    XCTAssertEqual(page.loads.map(\.absoluteString), ["file:///work/a.html#two"])
    page.loaded()
    page.loaded()
    XCTAssertEqual(page.scripts, ["window.scrollTo(0, 340)"])

    page.told(["place": 512, "anchor": ""])
    page.load()
    page.loaded()
    XCTAssertEqual(page.loads.last?.absoluteString, "file:///work/a.html")
    XCTAssertEqual(page.scripts.last, "window.scrollTo(0, 512)")
  }

  /// A page shows the tab's ground through it while it loads, and once its
  /// content has come, the browser's canvas under it: a page that sets only
  /// its letters' colour, dark, read as dark on the dark tab — the owner on
  /// 2026-12-18, «цвет букв и фона сливается… в браузере нормально».
  func testThePageDrawsTheBrowsersCanvasOnceItsContentCame() throws {
    let pages = HtmlPages(make: { LoadRecorder($0) })
    let page = pages.page(for: try arguments("/work/a.html", key: "a"))
    XCTAssertEqual(page.value(forKey: "drawsBackground") as? Bool, false)

    pages.webView(page, didCommit: nil)
    XCTAssertEqual(page.value(forKey: "drawsBackground") as? Bool, true)
  }

  /// A page at the top, with no place, scrolls nowhere.
  func testAPageWithNoPlaceScrollsNowhere() throws {
    let page = try XCTUnwrap(
      HtmlPages(make: { LoadRecorder($0) }).page(for: try arguments("/work/a.html", key: "a"))
        as? LoadRecorder)
    page.loaded()
    XCTAssertEqual(page.loads.map(\.absoluteString), ["file:///work/a.html"])
    XCTAssertEqual(page.scripts, [])
  }

  /// The place a page tells goes on with its tab's key, each change once; an
  /// empty anchor is none.
  func testThePlaceToldGoesOnWithTheTabsKey() throws {
    let pages = HtmlPages(make: { LoadRecorder($0) })
    var told: [String] = []
    pages.placed = { key, place, anchor in told.append("\(key) \(place) \(anchor ?? "-")") }
    let page = pages.page(for: try arguments("/work/a.html", key: "row\n/work/a.html"))

    page.told(["place": 120, "anchor": "#two"])
    page.told(["place": 120, "anchor": "#two"])
    page.told(["place": 0, "anchor": ""])
    page.told(["anchor": "#no-place"])
    XCTAssertEqual(told, ["row\n/work/a.html 120 #two", "row\n/work/a.html 0 -"])
  }

  /// The address of a file at its anchor, as `location.hash` gives it.
  func testTheAddressOfAFileAtItsAnchor() {
    let file = URL(fileURLWithPath: "/work/deck one.html")
    XCTAssertEqual(
      HtmlPage.address(of: file, at: "#/3").absoluteString, "file:///work/deck%20one.html#/3")
    XCTAssertEqual(
      HtmlPage.address(of: file, at: "#%D0%B0").absoluteString,
      "file:///work/deck%20one.html#%D0%B0")
    XCTAssertEqual(HtmlPage.address(of: file, at: "#"), file)
    XCTAssertEqual(HtmlPage.address(of: file, at: nil), file)
    XCTAssertEqual(HtmlPage.address(of: file, at: "two"), file)
  }

  /// Task 406: a place is the page's parameters too, alone or before its
  /// section, as `location.search + location.hash` gives them.
  func testTheAddressOfAFileAtItsParameters() {
    let file = URL(fileURLWithPath: "/work/deck.html")
    XCTAssertEqual(
      HtmlPage.address(of: file, at: "?lang=ru").absoluteString, "file:///work/deck.html?lang=ru")
    XCTAssertEqual(
      HtmlPage.address(of: file, at: "?lang=ru#/3").absoluteString,
      "file:///work/deck.html?lang=ru#/3")
    XCTAssertEqual(HtmlPage.address(of: file, at: "?"), file)
  }
}

/// A link elsewhere to a place in a page's file: task 406.
extension HtmlPageTests {
  /// The page of the key goes there by a script, as a link inside it would,
  /// and a load after its process ended loads it there, at its top; other
  /// pages, and a place that is none, are left as they are.
  func testGoSendsThePageOfTheKeyToThePlace() throws {
    let pages = HtmlPages(make: { LoadRecorder($0) })
    let a = try XCTUnwrap(
      pages.page(for: try arguments("/work/a.html", key: "a", place: 340, anchor: "#two"))
        as? LoadRecorder)
    let b = try XCTUnwrap(pages.page(for: try arguments("/work/b.html", key: "b")) as? LoadRecorder)

    XCTAssertNil(
      HtmlPage.answer(
        FlutterMethodCall(methodName: "go", arguments: ["key": "a", "at": "?lang=ru#x"]),
        pages: pages))
    _ = HtmlPage.answer(
      FlutterMethodCall(methodName: "go", arguments: ["key": "b", "at": "nothing"]), pages: pages)
    _ = HtmlPage.answer(
      FlutterMethodCall(methodName: "go", arguments: ["key": "gone", "at": "#x"]), pages: pages)

    XCTAssertEqual(a.scripts, [#"location.assign("file:\/\/\/work\/a.html?lang=ru#x")"#])
    XCTAssertEqual(b.scripts, [])
    XCTAssertEqual(a.place?.place, 0)
    XCTAssertEqual(a.place?.anchor, "?lang=ru#x")
    a.load()
    a.loaded()
    XCTAssertEqual(a.loads.last?.absoluteString, "file:///work/a.html?lang=ru#x")
    XCTAssertEqual(a.scripts.count, 1, "no scroll to the place before")
  }

  /// A page still loading goes to the place once it has loaded, the last
  /// place named, and not to the place it was read at.
  func testGoWaitsForAPageStillLoading() throws {
    let pages = HtmlPages(make: { LoadRecorder($0) })
    let a = try XCTUnwrap(
      pages.page(for: try arguments("/work/a.html", key: "a", place: 340)) as? LoadRecorder)
    a.stillLoading = true
    pages.go("a", to: "#x")
    pages.go("a", to: "#y")
    XCTAssertEqual(a.scripts, [])
    a.stillLoading = false
    a.loaded()
    a.loaded()
    XCTAssertEqual(a.scripts, [#"location.assign("file:\/\/\/work\/a.html#y")"#])
    XCTAssertEqual(a.loads.count, 1)
  }

  /// The place the page's script tells carries its parameters.
  func testThePlaceScriptTellsTheParametersWithTheSection() {
    XCTAssertTrue(PageWebView.placeScript.contains("location.search + location.hash"))
  }

  /// A link to another file the page's script sends goes to Dart, as one
  /// WebKit was to go to: WebKit goes to no file that is not on the disk,
  /// `notes.md:40` among them — the owner on 2026-12-22, «./notes.md:40 не
  /// открылась». A file on the disk WebKit goes to itself, and Dart has it
  /// so; any other address told so goes nowhere, and the page's place stays
  /// as it was.
  func testALinkToAFileNotOnTheDiskThePageSendsGoesToDart() throws {
    let room = FileManager.default.temporaryDirectory.appendingPathComponent(
      "saqlume-page-links-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: room) }
    let there = room.appendingPathComponent("notes.md")
    try "x\n".write(to: there, atomically: true, encoding: .utf8)
    let pages = HtmlPages(make: { LoadRecorder($0) })
    var left: [URL] = []
    pages.leave = { left.append($0) }
    var placed = 0
    pages.placed = { _, _, _ in placed += 1 }
    let page = pages.page(for: try arguments("/work/a.html", key: "a"))
    let keyless = pages.page(for: try arguments("/work/b.html", key: nil))

    page.told(["link": "file:///work/notes.md:40"])
    keyless.told(["link": "file:///work/gone.md"])
    page.told(["link": "https://example.com/"])
    page.told(["link": 7])
    page.told(["link": there.absoluteString])

    XCTAssertEqual(
      left.map(\.absoluteString), ["file:///work/notes.md:40", "file:///work/gone.md"])
    XCTAssertEqual(placed, 0)
    XCTAssertNil(page.place)
    let sources = page.configuration.userContentController.userScripts.map(\.source)
    XCTAssertTrue(sources.contains(PageWebView.linkScript))
  }

  /// The script tells only of a press of the main button on a link to
  /// another file once no script of the page took it, wherever its handler
  /// stands (the owner on 2026-12-22, task 406, question 13), and takes
  /// nothing from WebKit: one within the page's own file goes there by
  /// WebKit, as a site does, and one into a frame of the page loads in the
  /// frame (the review of task 406, round 3, finding 1).
  func testTheLinkScriptSendsOnlyALinkToAnotherFile() {
    let script = PageWebView.linkScript
    for part in [
      "setTimeout(() => {", "if (event.defaultPrevented) return;", "event.button !== 0",
      "to.protocol !== 'file:'", "to.pathname === location.pathname",
      "link.target || document.querySelector('base[target]')?.target",
      "f.name && f.name === target",
      "messageHandlers.\(PageWebView.placeHandler).postMessage({link: to.href})",
    ] {
      XCTAssertTrue(script.contains(part), part)
    }
    XCTAssertFalse(script.contains("preventDefault"), "the press is the page's and WebKit's")
  }
}

/// A press in a page reaches Flutter: the owner on 2026-12-17, «меню
/// (правая кнопка мыши) не уходит при нажатии в поле страницы».
extension HtmlPageTests {
  /// A press of any button in a page goes to Dart at its point in Flutter's
  /// view, from the top left; one beside the page, or on Flutter's drawing
  /// over it, does not: Flutter hears it itself.
  func testAPressInAPageGoesToFlutterAtItsPoint() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
      backing: .buffered, defer: false)
    let flutter = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
    window.contentView = flutter
    let pages = HtmlPages(make: { LoadRecorder($0) })
    let page = pages.page(for: try arguments("/work/a.html", key: "a"))
    page.frame = NSRect(x: 100, y: 50, width: 150, height: 100)
    flutter.addSubview(page)
    let menu = NSView(frame: NSRect(x: 200, y: 120, width: 60, height: 40))
    flutter.addSubview(menu)
    var pressed: [CGPoint] = []
    pages.pressed = { pressed.append($0) }

    func press(_ type: NSEvent.EventType, at point: NSPoint) throws {
      pages.heard(
        try XCTUnwrap(
          NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: 1)))
    }
    try press(.leftMouseDown, at: NSPoint(x: 120, y: 60))
    try press(.rightMouseDown, at: NSPoint(x: 150, y: 100))
    try press(.otherMouseDown, at: NSPoint(x: 110, y: 140))
    try press(.leftMouseDown, at: NSPoint(x: 20, y: 20))
    try press(.leftMouseDown, at: NSPoint(x: 220, y: 130))

    XCTAssertEqual(
      pressed, [CGPoint(x: 120, y: 140), CGPoint(x: 150, y: 100), CGPoint(x: 110, y: 60)])
  }
}

/// The remarks on a page (task 647). What their script does with a page is
/// checked from Dart (`test/window/page_marks_script_test.dart`): no page
/// draws here, as WebKit's drawing process hangs under XCTest.
extension HtmlPageTests {
  /// The script runs in a world of its own, out of reach of the page's, and
  /// what it says comes out with the key of its tab.
  func testTheRemarksScriptSpeaksFromItsOwnWorld() throws {
    let pages = HtmlPages()
    let page = pages.page(for: try arguments("/work/a.html", key: "a"))
    var said: [[String]] = []
    pages.marked = { said.append([$0, $1]) }
    let ready = page.configuration.userContentController.userScripts.last
    XCTAssertEqual(ready?.source, PageWebView.marksReadyScript)
    XCTAssertEqual(ready?.injectionTime, .atDocumentEnd)
    XCTAssertEqual(ready?.isForMainFrameOnly, true)

    let handler = "window.webkit.messageHandlers.\(PageWebView.marksHandler)"
    pages.run("globalThis.mine = 1; \(handler).postMessage('a line');", in: "a")
    pages.run("\(handler).postMessage({not: 'a line'});", in: "a")
    pages.run("\(handler).postMessage('of no page');", in: "b")
    let answered = expectation(description: "the page's world answers")
    var seen: Any?
    page.evaluateJavaScript("[typeof mine, typeof \(handler)].join()") { answer, _ in
      seen = answer
      answered.fulfill()
    }
    wait(for: [answered], timeout: 30)
    XCTAssertEqual(seen as? String, "undefined,undefined")
    XCTAssertEqual(said, [["a", "a line"]])
  }

  /// A picture of a page is told from its upper left corner, row by row, in
  /// sRGB, whatever the colours of the screen.
  func testThePixelsOfAShot() throws {
    let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
    let context = try XCTUnwrap(
      CGContext(
        data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    // Named for its type: an older compiler reads the fractions as whole numbers.
    let parts: [CGFloat] = [229.0 / 255, 72.0 / 255, 77.0 / 255, 1]
    let red = try XCTUnwrap(
      CGColor(
        colorSpace: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), components: parts))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
    context.setFillColor(red)
    context.fill(CGRect(x: 0, y: 1, width: 1, height: 1))
    let image = NSImage(
      cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 1.5, height: 1))

    let shot = try XCTUnwrap(PageWebView.pixels(of: image))
    XCTAssertEqual(shot["width"] as? Int, 3)
    XCTAssertEqual(shot["height"] as? Int, 2)
    let pixels = [UInt8](try XCTUnwrap(shot["pixels"] as? FlutterStandardTypedData).data)
    XCTAssertEqual(pixels.count, 24)
    for (told, drawn) in zip(pixels[0..<4], [229, 72, 77, 255] as [UInt8]) {
      XCTAssertLessThanOrEqual(abs(Int(told) - Int(drawn)), 2)
    }
    XCTAssertEqual(pixels[4...], [UInt8](repeating: 255, count: 20)[...])
  }

  /// The channel runs a script by the tab's key and gives its page the keys;
  /// without the key neither.
  func testTheChannelOfTheRemarks() throws {
    let (window, flutter) = flutterWindow()
    let pages = HtmlPages()
    let view = HtmlPageView(try arguments("/work/a.html", key: "a"), pages: pages)
    flutter.addSubview(view)
    window.makeFirstResponder(flutter)
    XCTAssertNil(
      HtmlPage.answer(FlutterMethodCall(methodName: "takeKeys", arguments: "a"), pages: pages))
    XCTAssertTrue(window.firstResponder === view.web)
    for call in ["run", "takeKeys"] {
      XCTAssertTrue(
        HtmlPage.answer(FlutterMethodCall(methodName: call, arguments: nil), pages: pages)
          as AnyObject === FlutterMethodNotImplemented as AnyObject, call)
    }
    var answered = false
    pages.shoot("gone") {
      XCTAssertNil($0)
      answered = true
    }
    XCTAssertTrue(answered)
  }

  /// Command with the quote turns the remarks: the window's, whatever letter
  /// the layout has in its place; with Shift, and the quote alone, the page's.
  func testCommandQuoteIsTheWindowsKey() throws {
    func isWindows(_ flags: NSEvent.ModifierFlags, _ code: UInt16, _ typed: String) throws -> Bool {
      HtmlPage.isWindowKey(try key(.keyDown, flags, keyCode: code, characters: typed))
    }
    XCTAssertTrue(try isWindows([.command], 39, "'"))
    XCTAssertTrue(try isWindows([.command], 39, "э"))
    XCTAssertTrue(try isWindows([.command], 12, "'"), "Dvorak")
    XCTAssertFalse(try isWindows([.command], 39, "-"), "Dvorak")
    XCTAssertFalse(try isWindows([.command, .shift], 39, "'"))
    XCTAssertFalse(try isWindows([], 39, "'"))
    XCTAssertFalse(try isWindows([.command], 8, "с"))
  }
}

/// A page that records what it loads and what it runs, and loads nothing.
private final class LoadRecorder: PageWebView {
  var loads: [URL] = []
  var scripts: [String] = []
  var stillLoading = false
  override var isLoading: Bool { stillLoading }
  override func loadFileURL(_ url: URL, allowingReadAccessTo readAccessURL: URL) -> WKNavigation? {
    loads.append(url)
    return nil
  }
  override func evaluateJavaScript(
    _ javaScriptString: String, completionHandler: (@MainActor (Any?, (any Error)?) -> Void)? = nil
  ) {
    scripts.append(javaScriptString)
  }
}

/// A page that counts its loads anew from the disk.
private final class ReloadCounter: PageWebView {
  var reloads = 0
  override func reloadFromOrigin() -> WKNavigation? {
    reloads += 1
    return nil
  }
}
