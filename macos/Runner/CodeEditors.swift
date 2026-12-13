import AppKit
import UniformTypeIdentifiers

/// The code editors this Mac has — the VS Code family and Zed — and the
/// address that opens a folder or a file in one of them, at a line.
///
/// Found by the scheme of address each one answers rather than by where it is
/// installed or what is in `PATH`: Saqlume runs on a Mac whose editors it does
/// not know, by the owner's word of 2026-10-24, «ориентируемся не на мой
/// компьютер, а на компьютер пользователя». Launch Services knows the
/// application that answers a scheme wherever it lies. Measured on the owner's
/// Mac: Visual Studio Code answers `vscode`, Antigravity IDE `antigravity-ide`;
/// the other schemes are as their editors document them, and one that is
/// wrong only finds nothing.
///
/// `<scheme>://file<path>:<line>:<column>` opens the file at that line in the
/// window whose folder holds it, and a file no open folder holds in the window
/// in front: both measured on VS Code 1.141. The same address of a folder is
/// VS Code's documented way to open one; a folder already open brings its
/// window forward rather than opening another, as measured with `code`.
///
/// A folder's address asks for a new window, `?windowId=_blank`: without it
/// VS Code takes an address for a link and opens a folder that no window has
/// in the window last in front, closing what was there — the owner's word of
/// 2026-11-05, «vscode всегда открывает проект в первом окне, закрывая то,
/// что там было». Read in VS Code 1.141 (`handleProtocolUrl` and `doOpen` of
/// `mainImpl.js`): the parameter forces a new window, and a folder some
/// window already has brings that window forward whatever is asked. A file's
/// address does not ask: it goes to the window whose folder holds it.
///
/// Zed takes the same address of a file at a line, but everything after
/// `zed://file` is its path, a query too (`OpenRequest::parse` of Zed's
/// `open_listener.rs`, task 92): its folder's address asks for nothing, and
/// where the folder goes — a window of its own or beside the projects of the
/// one in front — is Zed's own setting `default_open_behavior`.
enum CodeEditors {
  /// The schemes looked for, in the order the editors are offered.
  static let schemes = [
    "vscode", "vscode-insiders", "vscodium", "cursor", "windsurf", "antigravity-ide", "zed",
  ]

  /// The schemes whose folder's address asks for a window of its own: the
  /// VS Code family.
  static let windowAsked: Set<String> = [
    "vscode", "vscode-insiders", "vscodium", "cursor", "windsurf", "antigravity-ide",
  ]

  /// Each editor found: its scheme as `id`, the name its application goes by
  /// in the Finder as `name`, and where that application is as `app`. One per
  /// scheme, the one Launch Services would open its address with.
  static func installed(
    answering: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
  ) -> [[String: String]] {
    schemes.compactMap { scheme in
      guard let probe = URL(string: "\(scheme)://"), let app = answering(probe) else {
        return nil
      }
      return ["id": scheme, "name": name(of: app), "app": app.path]
    }
  }

  /// The application's file name without `.app`: «Visual Studio Code», where
  /// its bundle calls itself «Code».
  static func name(of app: URL) -> String {
    let file = app.lastPathComponent
    return file.hasSuffix(".app") ? String(file.dropLast(4)) : file
  }

  /// The address that opens [path] in the editor answering [scheme], at
  /// [line] and [column] when given; a folder ([isFolder]) of the VS Code
  /// family in a window of its own, or in the one that has it already. Nil
  /// for a scheme not looked for, a path that is not absolute, or a place
  /// that is not a line.
  static func address(
    scheme: String, path: String, line: Int?, column: Int?,
    isFolder: (String) -> Bool = isFolder(atPath:)
  ) -> URL? {
    guard schemes.contains(scheme), path.hasPrefix("/") else { return nil }
    var place = ""
    if let line {
      guard line > 0 else { return nil }
      place = ":\(line)"
      if let column {
        guard column > 0 else { return nil }
        place += ":\(column)"
      }
    }
    var components = URLComponents()
    components.scheme = scheme
    components.host = "file"
    components.path = path + place
    if line == nil, windowAsked.contains(scheme), isFolder(path) {
      components.queryItems = [URLQueryItem(name: "windowId", value: "_blank")]
    }
    return components.url
  }

  /// Whether there is a folder at [path].
  static func isFolder(atPath path: String) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &folder)
      && folder.boolValue
  }

  /// Whether the file at [path] is text a code editor should open: a
  /// Cmd-click in the console opens it there rather than with the system.
  ///
  /// The type the system gives it says no for what is plainly not text —
  /// a picture, a PDF, sound or film, an archive, a program. Past that the
  /// bytes say: the first 8 KB with no zero byte, read as UTF-8, are text.
  /// The type alone is not enough: measured on the owner's Mac, it knows
  /// nothing of `.dart`, `.arb`, `.lock` or a name with no extension, and
  /// calls `Info.plist` not text. A folder, or a file it cannot read, is
  /// not text.
  static func isText(atPath path: String) -> Bool {
    var folder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &folder),
      !folder.boolValue
    else { return false }
    let url = URL(fileURLWithPath: path)
    if let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
      notText.contains(where: { type.conforms(to: $0) })
    {
      return false
    }
    guard let handle = FileHandle(forReadingAtPath: path) else { return false }
    defer { try? handle.close() }
    let head = (try? handle.read(upToCount: sniffed)) ?? Data()
    if head.contains(0) { return false }
    // Cut at 8 KB, the last letter may be cut too: up to three bytes of it
    // are let go before the rest is read.
    let cuts = head.count == sniffed ? 0...3 : 0...0
    return cuts.contains { cut in String(data: head.dropLast(cut), encoding: .utf8) != nil }
  }

  private static let sniffed = 8192
  private static let notText: [UTType] = [
    .image, .pdf, .audiovisualContent, .archive, .diskImage, .executable, .application,
  ]

  /// The browser: the application Launch Services opens an `https` address
  /// with. Nil when none answers.
  ///
  /// An HTML page a Cmd-click opens goes to it by name, not to the
  /// application its type prefers, which may be a code editor.
  static func browser(
    answering: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
  ) -> URL? {
    URL(string: "https://example.com").flatMap(answering)
  }

  /// Opens [address] with the editor at [app] rather than with whichever
  /// application Launch Services prefers for its scheme, and brings it forward.
  static func open(
    _ address: URL, with app: URL, done: @escaping (Bool) -> Void
  ) {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.open([address], withApplicationAt: app, configuration: configuration) {
      _, error in
      DispatchQueue.main.async { done(error == nil) }
    }
  }
}
