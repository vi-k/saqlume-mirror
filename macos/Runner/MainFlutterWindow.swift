import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    // An html file in a tab of the centre (task 394): `AppKitView` of
    // `saqlume/html-page`.
    HtmlPage.register(with: flutterViewController)

    // Files dragged from the Finder: the Flutter view takes no drags of its
    // own, so the window does, and says them to the window's Dart side.
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
  }

  /// The files a drag carries, by their paths; none for a drag of anything
  /// else.
  private func files(of drag: NSDraggingInfo) -> [String] {
    let urls =
      drag.draggingPasteboard.readObjects(
        forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    return urls.map(\.path)
  }

  @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    files(of: sender).isEmpty ? [] : .copy
  }

  @objc func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    files(of: sender).isEmpty ? [] : .copy
  }

  /// Says the files and where they were let go, in the Flutter view's
  /// points from its top left, to the window's channel as `dropFiles`; a
  /// part of the window that takes no files lets them be.
  @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let paths = files(of: sender)
    guard
      !paths.isEmpty,
      let controller = contentViewController as? FlutterViewController
    else { return false }
    let view = controller.view
    let at = view.convert(sender.draggingLocation, from: nil)
    let y = view.isFlipped ? at.y : view.bounds.height - at.y
    FlutterMethodChannel(name: "saqlume/window", binaryMessenger: controller.engine.binaryMessenger)
      .invokeMethod("dropFiles", arguments: ["paths": paths, "x": at.x, "y": y])
    return true
  }
}
