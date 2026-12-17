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
      result(answer(call, pages: pages))
    }
    self.channel = channel
  }

  /// What the channel answers [call]: `keep` with the keys of the open html
  /// tabs lets the other pages go.
  static func answer(_ call: FlutterMethodCall, pages: HtmlPages) -> Any? {
    guard call.method == "keep", let keys = call.arguments as? [String] else {
      return FlutterMethodNotImplemented
    }
    pages.keep(Set(keys))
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
  /// Control-Tab and Control-Shift-Tab, which turn the centre. A field of the
  /// page takes them as an edit, and Flutter, which turns the centre, would
  /// never hear them: the owner on 2026-12-16, «когда курсор в поле,
  /// Ctrl-Tab не работает».
  static func isWindowKey(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    return event.keyCode == tabKeyCode && flags.contains(.control)
      && flags.isDisjoint(with: [.command, .option])
  }

  /// Tab's key code, the same on every layout.
  static let tabKeyCode: UInt16 = 48
}

/// The page's `WKWebView`: the window's own keys ([HtmlPage.isWindowKey]) go
/// past the page, up the responder chain to Flutter, as a press the page did
/// not take does.
///
/// A press with Control comes to the window's key equivalents first, and
/// `WKWebView` takes it there for the page while it is the first responder:
/// it never comes down to `keyDown`. So the press goes up from here; its
/// release, which no key equivalent sees, from `keyUp`.
final class PageWebView: WKWebView {
  /// What the page was asked to load, for the cases: a `WKWebView` without a
  /// window says nothing of a load until it has run.
  let page: HtmlPageArguments?

  init(_ page: HtmlPageArguments?) {
    self.page = page
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    super.init(frame: .zero, configuration: configuration)
    autoresizingMask = [.width, .height]
    // The tab's ground under the page while it loads: no white flash on the
    // dark theme. The page then draws its own colours.
    setValue(false, forKey: "drawsBackground")
    underPageBackgroundColor = .clear
    load()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Loads the file anew, reading its root.
  func load() {
    guard let page else { return }
    loadFileURL(page.file, allowingReadAccessTo: page.root)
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

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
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

  /// From the map Dart sends, `{path, root, key}`; nil for anything else, which
  /// makes an empty view rather than a page of some other file.
  init?(_ arguments: Any?) {
    guard
      let map = arguments as? [String: Any],
      let path = map["path"] as? String, path.hasPrefix("/"),
      let root = map["root"] as? String, root.hasPrefix("/")
    else { return nil }
    file = URL(fileURLWithPath: path)
    self.root = URL(fileURLWithPath: root, isDirectory: true)
    key = map["key"] as? String
  }
}

/// The pages of the open html tabs, by their tab's key: the owner's answer of
/// 2026-12-17 to «Как html-вкладке хранить своё состояние, когда уходишь
/// с неё на другую вкладку?», «А: страница живёт, пока вкладка открыта».
/// A tab left and shown again gets its own page back, scrolled, on its slide,
/// its scripts where they were; a tab closed lets it go.
final class HtmlPages: NSObject, WKNavigationDelegate {
  private(set) var pages: [String: PageWebView] = [:]

  /// The page for [page]: the one its tab had, taken out of the view it was
  /// in, while it shows the same file; a new one, loading it, else.
  func page(for page: HtmlPageArguments?) -> PageWebView {
    if let key = page?.key, let kept = pages[key], kept.page == page {
      kept.removeFromSuperview()
      return kept
    }
    let made = PageWebView(page)
    made.navigationDelegate = self
    if let key = page?.key { pages[key] = made }
    return made
  }

  /// Lets go of the pages of tabs no longer open: [keys] are the keys of
  /// those that are. A page on the screen stays in its view until the view
  /// goes.
  func keep(_ keys: Set<String>) {
    pages = pages.filter { keys.contains($0.key) }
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
