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
  /// Registers the factory with the window's engine, under
  /// [HtmlPageFactory.viewType].
  static func register(with registry: FlutterPluginRegistry) {
    registry.registrar(forPlugin: "SaqlumeHtmlPage")
      .register(HtmlPageFactory(), withId: HtmlPageFactory.viewType)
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
final class PageWebView: WKWebView {
  override func keyDown(with event: NSEvent) {
    if HtmlPage.isWindowKey(event) {
      nextResponder?.keyDown(with: event)
    } else {
      super.keyDown(with: event)
    }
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
/// page may read, both absolute.
struct HtmlPageArguments: Equatable {
  let file: URL
  /// The root of the file's git checkout, or the file's own folder outside
  /// one: a page in `deck/local/` reads `../assets/…`, not the whole disk.
  let root: URL

  /// From the map Dart sends, `{path, root}`; nil for anything else, which
  /// makes an empty view rather than a page of some other file.
  init?(_ arguments: Any?) {
    guard
      let map = arguments as? [String: Any],
      let path = map["path"] as? String, path.hasPrefix("/"),
      let root = map["root"] as? String, root.hasPrefix("/")
    else { return nil }
    file = URL(fileURLWithPath: path)
    self.root = URL(fileURLWithPath: root, isDirectory: true)
  }
}

/// Makes a page for each `AppKitView` of [viewType].
final class HtmlPageFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "saqlume/html-page"

  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    HtmlPageView(HtmlPageArguments(args))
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
  /// What the view was asked to load, for the cases: a `WKWebView` without a
  /// window says nothing of a load until it has run.
  private(set) var loaded: HtmlPageArguments?

  init(_ page: HtmlPageArguments?) {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = true
    web = PageWebView(frame: .zero, configuration: configuration)
    super.init(frame: .zero)
    web.autoresizingMask = [.width, .height]
    // The tab's ground under the page while it loads: no white flash on the
    // dark theme. The page then draws its own colours.
    web.setValue(false, forKey: "drawsBackground")
    web.underPageBackgroundColor = .clear
    addSubview(web)
    if let page {
      loaded = page
      web.loadFileURL(page.file, allowingReadAccessTo: page.root)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override func layout() {
    super.layout()
    web.frame = bounds
  }
}
