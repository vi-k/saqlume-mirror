import AppKit
import FlutterMacOS
import WebKit

/// An html file shown in a tab of the window, as Safari shows it: its styles,
/// its scripts, the files beside it and what it loads from the internet. The
/// owner's word of 2026-12-16, task 394: «можем мы сделать просмотр html
/// файлов внутри saqlume?», then «html во вкладке через WKWebView, сначала
/// проба». See the task's `design.md`.
///
/// Dart shows it as a platform view, `AppKitView` with the view type
/// [HtmlPageFactory.viewType]; this side makes the view and loads the file.
enum HtmlPage {
  /// The pages of the window's open html tabs.
  static let pages = HtmlPages()

  /// The channel Dart names the open html tabs on ([HtmlPages.keep]).
  static let channelName = "saqlume/html-pages"
  private static var channel: FlutterMethodChannel?

  /// Registers the factory with the window's engine, under
  /// [HtmlPageFactory.viewType], and hears which tabs stay open.
  static func register(with registry: FlutterPluginRegistry) {
    let registrar = registry.registrar(forPlugin: "SaqlumeHtmlPage")
    registrar.register(HtmlPageFactory(pages: pages), withId: HtmlPageFactory.viewType)
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "shoot" {
        guard let key = (call.arguments as? [String: Any])?["key"] as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        pages.shoot(key) { result($0) }
        return
      }
      result(answer(call, pages: pages))
    }
    pages.leave = { [weak channel] url in
      channel?.invokeMethod("open", arguments: url.absoluteString)
    }
    pages.pressed = { [weak channel] point in
      channel?.invokeMethod("press", arguments: ["x": point.x, "y": point.y])
    }
    pages.hearPresses()
    pages.placed = { [weak channel] key, place, anchor in
      var arguments: [String: Any] = ["key": key, "place": place]
      arguments["anchor"] = anchor
      channel?.invokeMethod("place", arguments: arguments)
    }
    pages.marked = { [weak channel] key, line in
      channel?.invokeMethod("marks", arguments: ["key": key, "said": line])
    }
    self.channel = channel
  }

  /// What the channel answers [call]: `keep` with the keys of the open html
  /// tabs lets the other pages go; `reload` with the keys of some loads
  /// their pages anew, their files written; `go` with a tab's key and a
  /// place in its file, `?…#…`, sends its page there (task 406); `run` with
  /// a tab's key and a script runs it in the world of the remarks, and
  /// `takeKeys` with a key gives its page the keys (task 647). `shoot`
  /// answers later, and is not here ([HtmlPages.shoot]).
  static func answer(_ call: FlutterMethodCall, pages: HtmlPages) -> Any? {
    if call.method == "go" {
      guard
        let map = call.arguments as? [String: Any],
        let key = map["key"] as? String, let at = map["at"] as? String
      else { return FlutterMethodNotImplemented }
      pages.go(key, to: at)
      return nil
    }
    if call.method == "run" {
      guard
        let map = call.arguments as? [String: Any],
        let key = map["key"] as? String, let script = map["script"] as? String
      else { return FlutterMethodNotImplemented }
      pages.run(script, in: key)
      return nil
    }
    if call.method == "takeKeys" {
      guard let key = call.arguments as? String else { return FlutterMethodNotImplemented }
      pages.takeKeys(key)
      return nil
    }
    guard let keys = call.arguments as? [String] else { return FlutterMethodNotImplemented }
    switch call.method {
    case "keep": pages.keep(Set(keys))
    case "reload": pages.reload(keys)
    default: return FlutterMethodNotImplemented
    }
    return nil
  }

  /// Whether [responder] is a page or a view inside one: the focus a menu
  /// item of «Edit» goes to on the page's side (`EditMenu`).
  static func holdsFocus(_ responder: NSResponder?) -> Bool {
    var view = responder as? NSView
    while let next = view {
      if next is WKWebView { return true }
      view = next.superview
    }
    return false
  }

  /// Whether [event] is a key of the window's own that a page must not keep:
  /// Control-Tab and Control-Shift-Tab, which turn the centre, and Command
  /// with the quote, which turns the remarks on the page (task 647). A field
  /// of the page takes them as an edit, and Flutter, which turns the centre,
  /// would never hear them: the owner on 2026-12-16, «когда курсор в поле,
  /// Ctrl-Tab не работает».
  static func isWindowKey(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if flags.contains(.command), flags.isDisjoint(with: [.control, .option, .shift]) {
      // By what it types, and by its place where that is no Latin letter
      // (`isQuoteKey` in platform_keys.dart).
      let typed = event.type == .flagsChanged ? nil : event.charactersIgnoringModifiers
      if typed == "'" { return true }
      return event.keyCode == quoteKeyCode
        && (typed?.unicodeScalars.first?.value ?? 0) > 0x7F
    }
    return event.keyCode == tabKeyCode && flags.contains(.control)
      && flags.isDisjoint(with: [.command, .option])
  }

  /// Whether the page goes to [url] itself rather than give it away: the
  /// owner's words of 2026-12-16 in the task's requirements, a link out of
  /// the page opens as a Cmd-click in a console does, a site in the
  /// browser. A frame inside the page loads what it loads; the page's own
  /// window goes only within its [file] — an anchor, its own load, a reload —
  /// and to the blank and inline addresses a script makes. Into a new
  /// window ([inMainFrame] nil) nothing goes.
  static func stays(_ url: URL?, inMainFrame: Bool?, file: URL?) -> Bool {
    guard let inMainFrame else { return false }
    if !inMainFrame { return true }
    guard let url else { return true }
    if isBlank(url) { return true }
    guard let file, url.isFileURL else { return false }
    return url.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path
  }

  /// An address that is no place of its own: `about:`, `data:`, `blob:`,
  /// `javascript:`.
  static func isBlank(_ url: URL) -> Bool {
    ["about", "data", "blob", "javascript"].contains(url.scheme?.lowercased() ?? "")
  }

  /// Tab's key code, the same on every layout.
  static let tabKeyCode: UInt16 = 48

  /// The key code of the quote of a Latin layout.
  static let quoteKeyCode: UInt16 = 39

  /// The address of [file] at [anchor], a place in it: its parameters and
  /// its section, `?…#…`, either alone, as the page's `location.search` and
  /// `location.hash` gave them, or a link named them (task 406); the file's
  /// own when there is none, or it makes no address.
  static func address(of file: URL, at anchor: String?) -> URL {
    guard let anchor, anchor.count > 1, anchor.hasPrefix("#") || anchor.hasPrefix("?"),
      let url = URL(string: file.absoluteString + anchor)
    else { return file }
    return url
  }

  /// The script that sends a page to [address] as a link inside it would:
  /// a section of the address it is at without a load, the same section
  /// again to it again, other parameters with a load.
  static func goScript(to address: URL) -> String? {
    guard
      let data = try? JSONEncoder().encode(address.absoluteString),
      let quoted = String(data: data, encoding: .utf8)
    else { return nil }
    return "location.assign(\(quoted))"
  }
}

/// Hears a page's script tell its place ([PageWebView.placeScript]) and its
/// links to other files ([PageWebView.linkScript]). The
/// page's content controller holds it, and it holds the page weakly: the page
/// holds its controller.
private final class PlaceHandler: NSObject, WKScriptMessageHandler {
  weak var page: PageWebView?

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    page?.told(message.body)
  }
}

/// Hears the script of the remarks on a page (task 647), from its own world:
/// the page's scripts neither see it nor have this handler. Weak, as
/// [PlaceHandler].
private final class MarksHandler: NSObject, WKScriptMessageHandler {
  weak var page: PageWebView?

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard message.frameInfo.isMainFrame, let line = message.body as? String else { return }
    page?.marked?(line)
  }
}

/// The page's `WKWebView`: the window's own keys ([HtmlPage.isWindowKey]) go
/// past the page, up the responder chain to Flutter, as a press the page did
/// not take does.
///
/// A press with Control comes to the window's key equivalents first, and
/// `WKWebView` takes it there for the page while it is the first responder:
/// it never comes down to `keyDown`. So the press goes up from here; its
/// release, which no key equivalent sees, from `keyUp`.
class PageWebView: WKWebView {
  /// What the page was asked to load, for the cases: a `WKWebView` without a
  /// window says nothing of a load until it has run.
  let page: HtmlPageArguments?

  /// Where the page was read last, its scroll in points and its anchor, as
  /// its script tells ([placeScript]): kept by Dart through a restart, and
  /// by the page through a load after its process ended.
  private(set) var place: (place: Int, anchor: String?)?

  /// Told each time the page tells its place.
  var placed: ((Int, String?) -> Void)?

  /// The place to scroll to once the page has loaded: the one it was read at
  /// before a restart, or before its process ended. A load of the page's own,
  /// a reload, keeps its scroll by itself.
  private var due: Int?

  /// The script of a go that came while the page loaded, for its end.
  private var goDue: String?

  /// The script the page tells its place by, at most every 300 ms while it
  /// scrolls, and when its anchor changes.
  static let placeScript = """
    (() => {
      let due = null;
      const tell = () => {
        due = null;
        window.webkit.messageHandlers.\(placeHandler).postMessage(
          {place: Math.round(window.scrollY),
           anchor: location.search + location.hash});
      };
      const soon = () => { if (due === null) due = setTimeout(tell, 300); };
      addEventListener('scroll', soon, {passive: true});
      addEventListener('hashchange', soon);
    })();
    """

  /// The name the page's script tells its place under.
  static let placeHandler = "saqlumePlace"

  /// The script that tells of a press on a link to another file, once the
  /// press has gone through the page, for [told] to send to Dart a link
  /// WebKit did not go to: WebKit goes to no file that is not on the disk,
  /// `notes.md:40` among them («Not allowed to load local resource»), and
  /// the press went nowhere — the owner on 2026-12-22, «./notes.md:40
  /// не открылась» (task 406). The script takes nothing from WebKit: a link
  /// a script of the page took itself, by a handler anywhere, is not told
  /// (the owner on 2026-12-22, task 406, question 13: «Дефект, мелкий»), nor
  /// one within the page's own file, one into a frame of the page, by its
  /// `target` or the page's `<base target>`, a press of another button.
  static let linkScript = """
    addEventListener('click', (event) => {
      if (event.button !== 0) return;
      const link = event.target instanceof Element
        ? event.target.closest('a[href], area[href]') : null;
      if (!(link instanceof HTMLAnchorElement || link instanceof HTMLAreaElement)) return;
      const target = link.target || document.querySelector('base[target]')?.target || '';
      if ([...document.querySelectorAll('iframe, frame')].some((f) => f.name && f.name === target)) return;
      const to = new URL(link.href);
      if (to.protocol !== 'file:' || to.pathname === location.pathname) return;
      setTimeout(() => {
        if (event.defaultPrevented) return;
        window.webkit.messageHandlers.\(placeHandler).postMessage({link: to.href});
      });
    });
    """

  /// The world the script of the remarks runs in, apart from the page's own
  /// scripts (`lib/window/page_marks_script.dart`, task 647), and the name it
  /// tells under.
  static let marksWorld = WKContentWorld.world(name: "saqlume-marks")
  static let marksHandler = "saqlumeMarks"

  /// Says that the page has its elements: the window puts its remarks on it,
  /// loaded for the first time or anew.
  static let marksReadyScript = """
    window.webkit.messageHandlers.\(marksHandler).postMessage('{"kind":"ready"}');
    """

  /// Told of each line that script says.
  var marked: ((String) -> Void)?

  /// Told of a link to a file not on the disk the page's script sent
  /// ([linkScript]).
  var linked: ((URL) -> Void)?

  init(_ page: HtmlPageArguments?) {
    self.page = page
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    let places = PlaceHandler()
    configuration.userContentController.add(places, name: Self.placeHandler)
    configuration.userContentController.addUserScript(
      WKUserScript(
        source: Self.placeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    configuration.userContentController.addUserScript(
      WKUserScript(
        source: Self.linkScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let marks = MarksHandler()
    configuration.userContentController.add(
      marks, contentWorld: Self.marksWorld, name: Self.marksHandler)
    configuration.userContentController.addUserScript(
      WKUserScript(
        source: Self.marksReadyScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
        in: Self.marksWorld))
    if let start = page?.place { place = (start, page?.anchor) }
    super.init(frame: .zero, configuration: configuration)
    places.page = self
    marks.page = self
    autoresizingMask = [.width, .height]
    // The tab's ground under the page while it loads: no white flash on the
    // dark theme. Once its content has come, the browser's canvas
    // ([committed]).
    setValue(false, forKey: "drawsBackground")
    underPageBackgroundColor = .clear
    load()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Loads the file anew, reading its root, at the place it was read last:
  /// its anchor, then its scroll once it has loaded ([loaded]).
  func load() {
    guard let page else { return }
    due = place.flatMap { $0.place > 0 ? $0.place : nil }
    goDue = nil
    loadFileURL(
      HtmlPage.address(of: page.file, at: place?.anchor), allowingReadAccessTo: page.root)
  }

  /// The page's content has come: the page draws its canvas under it, as a
  /// browser does, white unless the page's `color-scheme` says otherwise. A
  /// page that sets its letters' colour and not its ground stood on the
  /// tab's dark ground, its dark letters unread: the owner on 2026-12-18,
  /// «цвет букв и фона сливается… в браузере нормально».
  func committed() {
    setValue(true, forKey: "drawsBackground")
  }

  /// A link elsewhere named [at], a place in the page's file (task 406):
  /// the page goes there by its own way, and a load after its process ended
  /// loads it there, at its top, before its script tells the place anew. A
  /// page still loading goes there once it has loaded: on Linux a go then,
  /// by script or by a load anew, went nowhere, the first load winning (seen
  /// on the stand, 2026-12-21), and the Mac waits the same rather than lean
  /// on WebKit.
  func go(to at: String) {
    guard let page else { return }
    let address = HtmlPage.address(of: page.file, at: at)
    guard address != page.file, let script = HtmlPage.goScript(to: address) else { return }
    place = (0, at)
    due = nil
    if isLoading {
      goDue = script
      return
    }
    evaluateJavaScript(script)
  }

  /// Runs [script] in the world of the remarks.
  func runMarks(_ script: String) {
    evaluateJavaScript(script, in: nil, in: Self.marksWorld)
  }

  /// What the page shows now, as pixels of four bytes, red, green, blue and
  /// alpha, in sRGB: the screen's own colours would come out others in a
  /// picture. Nil where no picture of it came out.
  func shoot(_ done: @escaping ([String: Any]?) -> Void) {
    guard window != nil, bounds.width >= 1, bounds.height >= 1 else {
      done(nil)
      return
    }
    takeSnapshot(with: WKSnapshotConfiguration()) { image, _ in
      done(image.flatMap(Self.pixels))
    }
  }

  static func pixels(of image: NSImage) -> [String: Any]? {
    guard
      let shot = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    let (width, height) = (shot.width, shot.height)
    var pixels = Data(count: width * height * 4)
    let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: space,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(shot, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    return [
      "width": width, "height": height, "pixels": FlutterStandardTypedData(bytes: pixels),
    ]
  }

  /// The page takes the keys, back from a field of Flutter's over it.
  func takeKeys() {
    window?.makeFirstResponder(self)
  }

  /// The page has loaded: it scrolls to the place it was at, once.
  func loaded() {
    if let goDue {
      self.goDue = nil
      evaluateJavaScript(goDue)
    }
    guard let due else { return }
    self.due = nil
    evaluateJavaScript("window.scrollTo(0, \(due))")
  }

  /// The page's script told its place, or a link to another file
  /// ([linkScript]): [body] as it sends it.
  func told(_ body: Any) {
    guard let map = body as? [String: Any] else { return }
    if let link = map["link"] as? String {
      // A file on the disk WebKit went to itself, and Dart has it already.
      if let url = URL(string: link), url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
        linked?(url)
      }
      return
    }
    guard let number = map["place"] as? NSNumber else { return }
    let anchor = (map["anchor"] as? String).flatMap { $0.count > 1 ? $0 : nil }
    let told = (place: max(0, number.intValue), anchor: anchor)
    if let place, place == told { return }
    place = told
    placed?(told.place, told.anchor)
  }

  /// The page takes the keys when its tab comes to the front, and gives them
  /// back to Flutter when it goes: the owner on 2026-12-17, «при переходе
  /// с вкладки на вкладку пропадает фокус». A view that held them leaves
  /// them to the window alone, which Flutter never hears from; and a page
  /// shown again stood without them, its field as it was but deaf.
  ///
  /// A Markdown file's tab takes the keys when shown, too: its autofocus.
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil, let window, holdsKeys(window.firstResponder) {
      window.makeFirstResponder(keysHome)
    }
    super.viewWillMove(toWindow: newWindow)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // Not from a field of Flutter's, nor from anything else that has them:
    // only from the window and from Flutter's own view, which holds them
    // while no one else does.
    keysHome = keysAbove ?? keysHome
    guard let window else { return }
    let keys = window.firstResponder
    if keys == nil || keys === window || keys === keysHome {
      window.makeFirstResponder(self)
    }
  }

  override func becomeFirstResponder() -> Bool {
    // Flutter's view takes no keys while a field of Flutter's has them: it
    // is found again here, where they come to the page.
    keysHome = keysAbove ?? keysHome
    return super.becomeFirstResponder()
  }

  /// Whether [responder] is the page or a view inside it.
  private func holdsKeys(_ responder: NSResponder?) -> Bool {
    (responder as? NSView)?.isDescendant(of: self) ?? false
  }

  /// Flutter's view, where the keys go back. A view going away is cut from
  /// the views above it before it hears of it, so the page looks for it
  /// while it is shown and when it takes the keys.
  private weak var keysHome: NSView?

  /// The nearest view above the page that takes the keys: Flutter's view,
  /// which the window's platform views are inside.
  private var keysAbove: NSView? {
    var view = superview
    while let next = view {
      if next.acceptsFirstResponder { return next }
      view = next.superview
    }
    return nil
  }

  /// The moment of the key the page was given last, and of the last one it
  /// gave back: WebKit sends a key the page did not take to [keyDown] a
  /// second time, for the responders above.
  private var given: TimeInterval?
  private var givenBack: TimeInterval?

  /// A key the page gave back goes up to Flutter, which, not taking it
  /// either, hands it to the window, and the window asks its views for a key
  /// equivalent: `WKWebView` took the same key for the page again, ten
  /// thousand times a second, till the focus left it (seen on a probe,
  /// 2027-01-02, task 647). So the page takes no key it gave back.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if givenBack == event.timestamp { return false }
    guard HtmlPage.isWindowKey(event), window?.firstResponder === self else {
      return super.performKeyEquivalent(with: event)
    }
    nextResponder?.keyDown(with: event)
    return true
  }

  override func keyDown(with event: NSEvent) {
    if HtmlPage.isWindowKey(event) {
      nextResponder?.keyDown(with: event)
    } else {
      if given == event.timestamp { givenBack = event.timestamp }
      given = event.timestamp
      super.keyDown(with: event)
    }
  }

  /// Control, Shift, Command and Option go to the page and to Flutter both:
  /// `WKWebView` keeps them, and Flutter, not hearing Control let go, held
  /// Control-Tab's round open, its list up — the owner on 2026-12-17,
  /// «при возврате на вкладку почти всегда показывается и висит окно стека
  /// Ctrl-Tab»: the page takes the keys with its tab while Control is still
  /// down.
  override func flagsChanged(with event: NSEvent) {
    super.flagsChanged(with: event)
    nextResponder?.flagsChanged(with: event)
  }

  override func keyUp(with event: NSEvent) {
    if HtmlPage.isWindowKey(event) {
      nextResponder?.keyUp(with: event)
    } else {
      super.keyUp(with: event)
    }
  }
}

/// What Dart gives a page when it makes one: the file and the folder the
/// page may read, both absolute, and the key of its tab.
struct HtmlPageArguments: Equatable {
  let file: URL
  /// The root of the file's git checkout, or the file's own folder outside
  /// one: a page in `deck/local/` reads `../assets/…`, not the whole disk.
  let root: URL
  /// The tab's key, its row's and its file's: the page lives while a tab of
  /// this key is open ([HtmlPages]). None, and the page lives as its view.
  let key: String?
  /// Where the page was read before the window last closed: its scroll in
  /// points and its anchor, `#…`. Not part of the page's sameness: a tab
  /// shown again keeps its page wherever Dart last heard it was.
  let place: Int?
  let anchor: String?

  static func == (one: Self, other: Self) -> Bool {
    one.file == other.file && one.root == other.root && one.key == other.key
  }

  /// From the map Dart sends, `{path, root, key, place, anchor}`; nil for
  /// anything else, which makes an empty view rather than a page of some
  /// other file.
  init?(_ arguments: Any?) {
    guard
      let map = arguments as? [String: Any],
      let path = map["path"] as? String, path.hasPrefix("/"),
      let root = map["root"] as? String, root.hasPrefix("/")
    else { return nil }
    file = URL(fileURLWithPath: path)
    self.root = URL(fileURLWithPath: root, isDirectory: true)
    key = map["key"] as? String
    place = (map["place"] as? NSNumber)?.intValue
    anchor = map["anchor"] as? String
  }
}

/// The pages of the open html tabs, by their tab's key: the owner's answer of
/// 2026-12-17 to «Как html-вкладке хранить своё состояние, когда уходишь
/// с неё на другую вкладку?», «А: страница живёт, пока вкладка открыта».
/// A tab left and shown again gets its own page back, scrolled, on its slide,
/// its scripts where they were; a tab closed lets it go.
final class HtmlPages: NSObject, WKNavigationDelegate, WKUIDelegate {
  private(set) var pages: [String: PageWebView] = [:]

  /// Makes a page; a case's counts what is asked of it.
  private let make: (HtmlPageArguments?) -> PageWebView

  init(make: @escaping (HtmlPageArguments?) -> PageWebView = { PageWebView($0) }) {
    self.make = make
  }

  /// Where an address the page goes to away from itself is sent: Dart, which
  /// opens it as a Cmd-click would ([HtmlPage.register]).
  var leave: ((URL) -> Void)?

  /// Where a page's place goes, with its tab's key: Dart, which keeps it in
  /// the window's layout through a restart ([HtmlPage.register]).
  var placed: ((String, Int, String?) -> Void)?

  /// Where a line of the script of the remarks goes, with its tab's key:
  /// Dart ([PageWebView.marked]).
  var marked: ((String, String) -> Void)?

  /// Where a press of a mouse button in a page goes, at its point in
  /// Flutter's view, from its top left: Dart, which tells Flutter of it as a
  /// press there. Flutter never hears a press that lands in a page, and its
  /// menus stayed open over it: the owner on 2026-12-17, «меню (правая
  /// кнопка мыши) не уходит при нажатии в поле страницы».
  var pressed: ((CGPoint) -> Void)?

  private var presses: Any?

  /// Hears every press of a mouse button in the app's windows, for
  /// [pressed]; the press itself goes on where it went.
  func hearPresses() {
    guard presses == nil else { return }
    presses = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] event in
      self?.heard(event)
      return event
    }
  }

  /// Tells [pressed] of [event] when it lands in a page: the view under it is
  /// a page or inside one, not Flutter's drawing over a page, a menu.
  func heard(_ event: NSEvent) {
    guard
      let pressed, let window = event.window, let flutter = window.contentView,
      let under = flutter.hitTest(
        flutter.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
      pages.values.contains(where: { under.isDescendant(of: $0) })
    else { return }
    var point = flutter.convert(event.locationInWindow, from: nil)
    if !flutter.isFlipped { point.y = flutter.bounds.height - point.y }
    pressed(point)
  }

  /// The page for [page]: the one its tab had, taken out of the view it was
  /// in, while it shows the same file; a new one, loading it, else.
  func page(for page: HtmlPageArguments?) -> PageWebView {
    if let key = page?.key, let kept = pages[key], kept.page == page {
      kept.removeFromSuperview()
      return kept
    }
    let made = make(page)
    made.navigationDelegate = self
    made.uiDelegate = self
    made.linked = { [weak self] url in self?.leave?(url) }
    if let key = page?.key {
      pages[key] = made
      made.placed = { [weak self] place, anchor in self?.placed?(key, place, anchor) }
      made.marked = { [weak self] line in self?.marked?(key, line) }
    }
    return made
  }

  /// Lets go of the pages of tabs no longer open: [keys] are the keys of
  /// those that are. A page on the screen stays in its view until the view
  /// goes.
  func keep(_ keys: Set<String>) {
    pages = pages.filter { keys.contains($0.key) }
  }

  /// The page of [key], when it lives, goes to [at], a place in its file
  /// (`PageWebView.go`); a page not made yet is made there by Dart.
  func go(_ key: String, to at: String) {
    pages[key]?.go(to: at)
  }

  /// The page of [key], when it lives: a script of the remarks run in it, a
  /// picture of it, the keys given to it (task 647).
  func run(_ script: String, in key: String) {
    pages[key]?.runMarks(script)
  }

  func shoot(_ key: String, _ done: @escaping ([String: Any]?) -> Void) {
    guard let page = pages[key] else {
      done(nil)
      return
    }
    page.shoot(done)
  }

  func takeKeys(_ key: String) {
    pages[key]?.takeKeys()
  }

  /// Loads the pages of [keys] anew, the file and what it reads from the
  /// disk, not from the cache: the page or a file beside it was written.
  func reload(_ keys: [String]) {
    for key in keys { pages[key]?.reloadFromOrigin() }
  }

  /// A link followed, a form sent, a script's `location`: the page goes
  /// within its own file ([HtmlPage.stays]); anywhere else, and into a new
  /// window, the address goes to Dart and the page stays as it is.
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let file = (webView as? PageWebView)?.page?.file
    let url = navigationAction.request.url
    if HtmlPage.stays(
      url, inMainFrame: navigationAction.targetFrame?.isMainFrame, file: file)
    {
      decisionHandler(.allow)
      return
    }
    decisionHandler(.cancel)
    if let url { leave?(url) }
  }

  /// `window.open` of a script: no window of the page's own, the address
  /// goes to Dart.
  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if let url = navigationAction.request.url, !HtmlPage.isBlank(url) { leave?(url) }
    return nil
  }

  /// The page's content has come: it draws its canvas.
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    (webView as? PageWebView)?.committed()
  }

  /// The page has loaded: it scrolls to where it was read.
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    (webView as? PageWebView)?.loaded()
  }

  /// A page whose process ended — a crash, or the system took its memory —
  /// is blank: it loads again, as leaving the tab no longer does.
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    (webView as? PageWebView)?.load()
  }
}

/// Makes a page for each `AppKitView` of [viewType].
final class HtmlPageFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "saqlume/html-page"
  private let pages: HtmlPages

  init(pages: HtmlPages) {
    self.pages = pages
  }

  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    HtmlPageView(HtmlPageArguments(args), pages: pages)
  }

  func createArgsCodec() -> (NSObjectProtocol & FlutterMessageCodec)? {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

/// The page: a `WKWebView` over the whole of the view.
///
/// A press the page does not take goes up the responder chain to Flutter,
/// whose focus stands on the page's own node and takes only Esc; the console
/// under the tab has no focus, as `IndexedStack` keeps it out of it. The
/// window's own keys go there before the page sees them ([PageWebView]).
final class HtmlPageView: NSView {
  let web: PageWebView
  /// What the view shows.
  var loaded: HtmlPageArguments? { web.page }

  init(_ page: HtmlPageArguments?, pages: HtmlPages) {
    web = pages.page(for: page)
    super.init(frame: .zero)
    web.frame = bounds
    addSubview(web)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func layout() {
    super.layout()
    web.frame = bounds
  }
}
