import Cocoa
import FlutterMacOS
import ImageIO
import ServiceManagement
import UserNotifications
import os

/// A registerable `launchd` job: the helper LaunchAgent, or the app's own login
/// item. It is a seam, so the channel can be exercised without asking macOS to
/// register anything.
protocol LoginService {
  var registrationStatus: SMAppService.Status { get }
  func register() throws
  func unregister() throws
}

struct SystemLoginService: LoginService {
  let service: SMAppService

  var registrationStatus: SMAppService.Status { service.status }

  func register() throws { try service.register() }

  func unregister() throws { try service.unregister() }
}

/// A banner for the owner: an agent stopped and is waiting for him.
///
/// The words come from the panel, which knows his language. The identifier names
/// the episode of waiting, so a banner asked for twice replaces itself rather than
/// stacking.
struct OwnerNotification: Equatable {
  /// A button of a banner: the word Dart hears it pressed by, and what it
  /// says in the owner's language.
  struct Button: Equatable {
    let id: String
    let title: String

    /// The buttons of a call, those of another shape left out: a banner says
    /// what it has to without them.
    static func read(_ value: [Any]?) -> [Button] {
      (value ?? []).compactMap { item in
        guard let item = item as? [String: Any], let id = item["id"] as? String,
          let title = item["title"] as? String, BannerDestination.isPlaceName(id), !title.isEmpty
        else { return nil }
        return Button(id: id, title: title)
      }
    }
  }

  let id: String
  let title: String
  let body: String
  /// The terminal the session is shown in, when the panel knows it: a click on
  /// the banner goes there, and to the dashboard only when it cannot.
  var tty: String? = nil
  /// The background job, when no terminal shows the session: a click opens it
  /// in a console in the window's centre, as a press on its row does.
  var job: String? = nil
  /// The row, when it has neither: a codex thread no window shows. A click
  /// does what a press on the row does.
  var session: String? = nil
  /// The place in the window, when the banner is about no session: the page
  /// and the card on it a press on its row opens.
  var section: String? = nil
  var anchor: String? = nil
  /// The tab of a tracker's task the banner is about (task 72), as Dart
  /// names it: `tracker:<project>#<N>`.
  var item: String? = nil
  /// No sound: the banner says better what one already shown said.
  var quiet = false
  /// What the owner can answer right on the banner (task 152). A press on
  /// one answers and leaves the window where it is.
  var buttons: [Button] = []

  var destination: BannerDestination {
    BannerDestination(
      tty: tty, job: job, session: session, section: section, anchor: anchor, item: item)
  }
}

/// Where a press on a banner goes: the places a press on its row goes, in the
/// same order. The session's terminal when the banner names one and it comes
/// forward; the job in a console in the window's centre when no terminal shows
/// it; the overview when neither can be had. The job came on 2026-10-16, when
/// a press on the banner of a background job opened the dashboard and the
/// owner said «нажатие уведомления открыло окно, а не консоль».
///
/// A banner about no session — the hooks — names a place in the window
/// instead: the page and the card on it its row's press opens. It came on
/// 2026-11-13, when the banner about repairing the hooks «не открыло
/// настройки с хуками».
///
/// A job of the right shape always ends in its console now. Whether its viewer
/// starts is for the centre to show — the reason and a way to try again — and
/// the overview in its place would hide why.
struct BannerDestination: Equatable {
  var tty: String? = nil
  var job: String? = nil
  /// The row of a codex thread no window shows: the window does what a press
  /// on it does, `codex resume` in a terminal of its own.
  var session: String? = nil
  /// The page of the window, as Dart names it (`settings`), and the card on
  /// it (`hooks`). Dart reads both again and passes over a name it lacks.
  var section: String? = nil
  var anchor: String? = nil
  /// The tab of a tracker's task, `tracker:<project>#<N>` (task 72): the
  /// window opens it as a press on its row does.
  var item: String? = nil

  /// Goes there. [activate] answers whether the terminal came forward;
  /// [openConsole] hands the job to the window, [openSession] the row,
  /// [openItem] the task, and [openSection] the place.
  /// Names of the wrong shape are passed over here as well as in the channel:
  /// they come back out of the notification centre, which keeps what it was
  /// given across launches.
  func open(
    activate: (String) -> Bool,
    openConsole: (String) -> Void,
    openSession: (String) -> Void = { _ in },
    openItem: (String) -> Void = { _ in },
    openSection: (String, String?) -> Void = { _, _ in },
    overview: () -> Void
  ) {
    if let tty, NativeControlChannel.isTerminalName(tty), activate(tty) { return }
    if let job, ConsoleJob.isJobName(job) { return openConsole(job) }
    if let session, Self.isRowName(session) { return openSession(session) }
    if let item, Self.isItemName(item) { return openItem(item) }
    guard let section, Self.isPlaceName(section) else { return overview() }
    // A card of the wrong shape costs the scroll to it, not the page.
    openSection(section, anchor.flatMap { Self.isPlaceName($0) ? $0 : nil })
  }

  /// A page or a card as Dart names them, `settings` or `agentSections`:
  /// ASCII letters, at most 64 of them.
  static func isPlaceName(_ value: String) -> Bool {
    (1...64).contains(value.count)
      && value.unicodeScalars.allSatisfy {
        $0.isASCII && CharacterSet.letters.contains($0)
      }
  }

  /// The tab of a tracker's task as Dart names it, `tracker:<project>#<N>`:
  /// a project of at most about a thousand characters and a number.
  static func isItemName(_ value: String) -> Bool {
    guard value.hasPrefix("tracker:"), value.count <= 1100,
      let hash = value.lastIndex(of: "#")
    else { return false }
    let project = value[value.index(value.startIndex, offsetBy: 8)..<hash]
    let number = value[value.index(after: hash)...]
    return !project.isEmpty && (1...9).contains(number.count)
      && number.allSatisfy { $0.isASCII && $0.isNumber }
  }

  /// The id of a row as the helper writes it, `process-codex-502-0-…`: ASCII
  /// letters, digits and `-_.:@`, at most 128 of them.
  static func isRowName(_ value: String) -> Bool {
    (1...128).contains(value.count)
      && value.unicodeScalars.allSatisfy {
        $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.:@".unicodeScalars.contains($0))
      }
  }
}

/// The system's notification centre, asked for permission the first time it is
/// needed and never before: an owner who has not yet had an agent wait for him
/// has no reason to be asked anything.
///
/// A click on a banner goes where its [BannerDestination] says. It went to the
/// agents page until the panel took that page's place.
final class OwnerNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
  private let center = UNUserNotificationCenter.current()
  private let onOpen: (BannerDestination) -> Void
  /// A button pressed: the banner's id and the button's.
  private let onButton: (String, String) -> Void
  /// The sets of buttons of the banners posted, by their names: the centre
  /// keeps one list of them for the app, and takes it whole.
  private var categories: [String: UNNotificationCategory] = [:]

  /// Where the terminal and the job ride inside the notification, so the click
  /// finds them.
  static let terminalKey = "tty"
  static let jobKey = "job"
  static let sessionKey = "session"
  static let sectionKey = "section"
  static let anchorKey = "anchor"
  static let itemKey = "item"

  init(
    onOpen: @escaping (BannerDestination) -> Void,
    onButton: @escaping (String, String) -> Void = { _, _ in }
  ) {
    self.onOpen = onOpen
    self.onButton = onButton
    super.init()
    center.delegate = self
  }

  func post(_ notification: OwnerNotification) {
    let category = Self.category(of: notification.buttons)
    if let category {
      categories[category.identifier] = category
      center.setNotificationCategories(Set(categories.values))
    }
    center.requestAuthorization(options: [.alert, .sound]) { [center] granted, _ in
      // Refused is the owner's answer, and the panel marks the row either way.
      guard granted else { return }
      let content = UNMutableNotificationContent()
      content.title = notification.title
      content.body = notification.body
      content.sound = notification.quiet ? nil : .default
      content.userInfo = Self.userInfo(for: notification.destination)
      if let category { content.categoryIdentifier = category.identifier }
      center.add(
        UNNotificationRequest(identifier: notification.id, content: content, trigger: nil))
    }
  }

  /// The buttons as the centre takes them, none for a banner without any.
  /// None of them brings the app forward: the owner is at other work.
  static func category(of buttons: [OwnerNotification.Button]) -> UNNotificationCategory? {
    guard !buttons.isEmpty else { return nil }
    return UNNotificationCategory(
      identifier: buttons.map(\.id).joined(separator: "."),
      actions: buttons.map { UNNotificationAction(identifier: $0.id, title: $0.title, options: []) },
      intentIdentifiers: [], options: [])
  }

  /// The button [action] of a response names; none for a press on the banner
  /// itself.
  static func button(of action: String) -> String? {
    BannerDestination.isPlaceName(action) ? action : nil
  }

  static func userInfo(for destination: BannerDestination) -> [AnyHashable: Any] {
    var info: [AnyHashable: Any] = [:]
    info[terminalKey] = destination.tty
    info[jobKey] = destination.job
    info[sessionKey] = destination.session
    info[sectionKey] = destination.section
    info[anchorKey] = destination.anchor
    info[itemKey] = destination.item
    return info
  }

  static func destination(in userInfo: [AnyHashable: Any]) -> BannerDestination {
    BannerDestination(
      tty: userInfo[terminalKey] as? String, job: userInfo[jobKey] as? String,
      session: userInfo[sessionKey] as? String, section: userInfo[sectionKey] as? String,
      anchor: userInfo[anchorKey] as? String, item: userInfo[itemKey] as? String)
  }

  /// The ids of the banners the centre still shows, those an earlier launch
  /// posted among them: the centre keeps them, and the window that said them
  /// is gone. The window takes them as its own, and takes back what is over.
  func delivered(_ answer: @escaping ([String]) -> Void) {
    center.getDeliveredNotifications { notifications in
      answer(notifications.map(\.request.identifier))
    }
  }

  /// Taken back: the episode it announced is over, or was seen another way. A
  /// banner left in the centre after that would be the one trace of a wait that
  /// no longer exists.
  func withdraw(id: String) {
    center.removeDeliveredNotifications(withIdentifiers: [id])
    center.removePendingNotificationRequests(withIdentifiers: [id])
  }

  /// Shown even while Saqlume is the frontmost app: the owner reads the compact
  /// panel over other work, and «frontmost» says nothing about where he looks.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .sound]
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    let request = response.notification.request
    if let button = Self.button(of: response.actionIdentifier) {
      await MainActor.run { onButton(request.identifier, button) }
      return
    }
    // Put away without a press: nothing to open.
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
    let destination = Self.destination(in: request.content.userInfo)
    await MainActor.run { onOpen(destination) }
  }
}

/// Serves `com.saqlume/native_control`: the menu bar, the login item, service
/// registration, and moving the data folder to the Trash.
///
/// Everything here is something the helper cannot do for itself. The channel
/// creates, changes and deletes nothing inside Application Support — publishing
/// the hook bridge stays with the helper, which is the single writer its atomic
/// publish protocol assumes. There is no method for it here, and that is the
/// rule rather than an omission.
///
/// Registration is not liveness. These answers say whether `launchd` knows about
/// the job, never whether the helper is answering; the socket is the only source
/// of truth for that.
final class NativeControlChannel {
  static let name = "com.saqlume/native_control"
  static let helperPlistName = "com.saqlume.Saqlume.helper.plist"

  init(
    helperService: LoginService,
    mainAppService: LoginService,
    dataDirectory: URL,
    logDirectory: URL? = nil,
    cacheDirectories: [URL] = [],
    appBundle: URL = Bundle.main.bundleURL,
    runsFromReadOnlyVolume: @escaping () -> Bool = { false },
    servesTheAccountsOwnInstallation: Bool,
    helperSocketExists: @escaping () -> Bool,
    moveToTrash: @escaping (URL) throws -> Void,
    showLoginItemsSettings: @escaping () -> Void,
    postNotification: @escaping (OwnerNotification) -> Void,
    withdrawNotification: @escaping (String) -> Void,
    deliveredNotifications: @escaping (@escaping ([String]) -> Void) -> Void = { $0([]) },
    activateTerminal: @escaping (String) -> TerminalActivation,
    ownerTerminal: @escaping () -> String?,
    madeUpCharts: @escaping () -> Bool = { false },
    rememberedTheme: @escaping () -> String? = { nil },
    rememberTheme: @escaping (String) -> Void = { _ in },
    windowLayout: @escaping () -> String? = { nil },
    rememberWindowLayout: @escaping (String) -> Void = { _ in },
    forgetWindow: @escaping () -> Void = {},
    helperWithdrawn: @escaping () -> Bool = { false },
    markHelperWithdrawn: @escaping (Bool) -> Void = { _ in },
    terminalOf: @escaping (pid_t) -> String? = { _ in nil },
    shellChildren: @escaping (pid_t) -> [String]? = { _ in nil },
    shellFolder: @escaping (pid_t) -> String? = { _ in nil },
    viewerWord: @escaping (pid_t) -> String? = { _ in nil },
    consoleTerminals: @escaping ([String], String?, Int, [String]) -> Void = { _, _, _, _ in },
    consoleNote: @escaping (String) -> Void = { _ in },
    setWindowTitle: @escaping (String) -> Void = { _ in },
    setMinimumWindowSize: @escaping (NSSize) -> Void = { _ in },
    applyViewMenuLabels: @escaping (ViewMenuLabels) -> Void = { _ in },
    setAboutLines: @escaping ([String]) -> Void = { _ in },
    launchMemory: @escaping () -> String? = { nil },
    rememberLaunchMemory: @escaping (String) -> Void = { _ in },
    bottomTerminals: @escaping () -> String? = { nil },
    rememberBottomTerminals: @escaping (String) -> Void = { _ in },
    chooseFolder: @escaping (Bool, String?, @escaping (String?) -> Void) -> Void = {
      _, _, done in done(nil)
    },
    chooseCommandFile: @escaping (String, @escaping (String?) -> Void) -> Void = { _, done in
      done(nil)
    },
    setRecentFolders: @escaping ([(path: String, title: String)]) -> Void = { _ in },
    findWindow: @escaping (
      String, String?, @escaping (Result<ScreenCaptureWindow?, ScreenCaptureFailure>) -> Void
    ) -> Void = { _, _, done in done(.success(nil)) },
    capturePng: @escaping (
      UInt32?, Int, @escaping (Result<Data, ScreenCaptureFailure>) -> Void
    ) -> Void = { _, _, done in done(.failure(.failed("no screen in this build"))) },
    mayRecordScreen: @escaping () -> Bool = { false },
    askForScreenRecording: @escaping () -> Void = {},
    setConsentPlaque: @escaping (ConsentPlaqueText?) -> Void = { _ in },
    setTerminalMenuAvailable: @escaping (Bool) -> Void = { _ in },
    setMenuKeys: @escaping ([String: MenuKeys?]) -> Void = { _ in },
    setSignMotionMenu: @escaping (Bool) -> Void = { _ in },
    setSignStyleMenu: @escaping (SignStyle) -> Void = { _ in },
    setFolderMenu: @escaping (_ editor: Bool, _ finder: Bool) -> Void = { _, _ in },
    setChangesMenu: @escaping (_ available: Bool) -> Void = { _ in },
    setMenuPanels: @escaping ([MenuPanel]) -> Void = { _ in },
    setTrackerMenu: @escaping (_ title: String?) -> Void = { _ in },
    applyMenuBarWords: @escaping ([String: String]) -> Void = { _ in },
    windowInSight: @escaping () -> Bool = { true },
    selectInFinder: @escaping (URL) -> Void = NativeControlChannel.selectInFinder,
    quit: @escaping (_ asked: Bool) -> Void = { _ in NSApp.terminate(nil) }
  ) {
    self.helperService = helperService
    self.mainAppService = mainAppService
    self.dataDirectory = dataDirectory
    self.logDirectory = logDirectory
    self.cacheDirectories = cacheDirectories
    self.appBundle = appBundle
    self.runsFromReadOnlyVolume = runsFromReadOnlyVolume
    self.helperSocketExists = helperSocketExists
    self.moveToTrash = moveToTrash
    self.showLoginItemsSettings = showLoginItemsSettings
    self.postNotification = postNotification
    self.withdrawNotification = withdrawNotification
    self.deliveredNotifications = deliveredNotifications
    self.activateTerminal = activateTerminal
    self.ownerTerminal = ownerTerminal
    self.madeUpCharts = madeUpCharts
    self.rememberedTheme = rememberedTheme
    self.rememberTheme = rememberTheme
    self.windowLayout = windowLayout
    self.rememberWindowLayout = rememberWindowLayout
    self.forgetWindow = forgetWindow
    self.helperWithdrawn = helperWithdrawn
    self.markHelperWithdrawn = markHelperWithdrawn
    self.terminalOf = terminalOf
    self.shellChildren = shellChildren
    self.shellFolder = shellFolder
    self.viewerWord = viewerWord
    self.consoleTerminals = consoleTerminals
    self.consoleNote = consoleNote
    self.setWindowTitle = setWindowTitle
    self.setMinimumWindowSize = setMinimumWindowSize
    self.applyViewMenuLabels = applyViewMenuLabels
    self.setAboutLines = setAboutLines
    self.launchMemory = launchMemory
    self.rememberLaunchMemory = rememberLaunchMemory
    self.bottomTerminals = bottomTerminals
    self.rememberBottomTerminals = rememberBottomTerminals
    self.chooseFolder = chooseFolder
    self.chooseCommandFile = chooseCommandFile
    self.setRecentFolders = setRecentFolders
    self.findWindow = findWindow
    self.capturePng = capturePng
    self.mayRecordScreen = mayRecordScreen
    self.askForScreenRecording = askForScreenRecording
    self.setConsentPlaque = setConsentPlaque
    self.setTerminalMenuAvailable = setTerminalMenuAvailable
    self.setMenuKeys = setMenuKeys
    self.setSignMotionMenu = setSignMotionMenu
    self.setSignStyleMenu = setSignStyleMenu
    self.setFolderMenu = setFolderMenu
    self.setChangesMenu = setChangesMenu
    self.setMenuPanels = setMenuPanels
    self.setTrackerMenu = setTrackerMenu
    self.applyMenuBarWords = applyMenuBarWords
    self.windowInSight = windowInSight
    self.selectInFinder = selectInFinder
    self.quit = quit
    self.servesTheAccountsOwnInstallation = servesTheAccountsOwnInstallation
  }

  private let helperService: LoginService

  /// What an agent may name an app or a title by: 1 to 200 characters, none
  /// of them a control character.
  private static func isCaptureName(_ text: String) -> Bool {
    !text.isEmpty && text.count <= 200
      && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
  }

  /// The kinds of picture a comment of the tracker takes, by the name of a
  /// file; a TIFF is made a PNG.
  private static let pictureExtensions: Set<String> = [
    "png", "jpg", "jpeg", "gif", "heic", "tiff", "tif",
  ]

  /// The picture data a pasteboard may hold, in the order it is looked for,
  /// with the extension its file gets. TIFF last: AppKit puts one beside
  /// most pictures as their common form, and the picture's own is better.
  private static let pictureTypes: [(NSPasteboard.PasteboardType, String)] = [
    (.png, "png"),
    (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
    (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
    (NSPasteboard.PasteboardType("public.heic"), "heic"),
    (.tiff, "tiff"),
  ]

  /// The largest picture a comment of the tracker takes, as the helper
  /// counts it (`TrackerDesk.largestImage`).
  static let largestPicture = 20 * 1024 * 1024

  /// A picture larger than `largestPicture`: it is not written.
  struct PictureTooLarge: Error {}

  private struct NotAPicture: Error {}

  /// A picture found on the pasteboard, not written yet: a file of its own,
  /// or the data the pasteboard holds, with its extension.
  enum ClipboardPicture {
    case file(URL, ext: String)
    case data(Data, ext: String)
  }

  /// The picture `pasteboard` holds, or nil when it holds none.
  ///
  /// Files come first: the Finder puts a copied file's icon beside it as a
  /// TIFF, which is not the picture. A file of another kind is no picture,
  /// and the window pastes its path.
  static func clipboardPicture(of pasteboard: NSPasteboard) -> ClipboardPicture? {
    let urls =
      pasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
      ) as? [URL] ?? []
    if !urls.isEmpty {
      guard
        let url = urls.first(where: { pictureExtensions.contains($0.pathExtension.lowercased()) })
      else { return nil }
      return .file(url, ext: url.pathExtension.lowercased())
    }
    for (type, ext) in pictureTypes {
      if let data = pasteboard.data(forType: type) { return .data(data, ext: ext) }
    }
    return nil
  }

  /// `picture` written to a file of its own in `folder`, made if missing,
  /// and its path. A picture file is copied, never moved; a TIFF is written
  /// as PNG. One larger than `largestPicture` throws `PictureTooLarge`: a
  /// file or data by its own size before anything is read or written, a
  /// TIFF by its PNG, which is what goes, and is often many times smaller.
  static func write(_ picture: ClipboardPicture, into folder: String) throws -> String {
    let manager = FileManager.default
    func target(_ ext: String) throws -> URL {
      try manager.createDirectory(atPath: folder, withIntermediateDirectories: true)
      return URL(fileURLWithPath: folder)
        .appendingPathComponent("paste-\(UUID().uuidString.lowercased()).\(ext)")
    }
    func written(_ data: Data, _ ext: String) throws -> String {
      guard data.count <= largestPicture else { throw PictureTooLarge() }
      let file = try target(ext)
      try data.write(to: file, options: .atomic)
      return file.path
    }
    switch picture {
    case let .file(url, ext) where ext == "tiff" || ext == "tif":
      return try written(try pngOf(tiff: Data(contentsOf: url)), "png")
    case let .file(url, ext):
      let size = try manager.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
      guard size <= largestPicture else { throw PictureTooLarge() }
      let file = try target(ext)
      try manager.copyItem(at: url, to: file)
      return file.path
    case let .data(data, ext) where ext == "tiff":
      return try written(try pngOf(tiff: data), "png")
    case let .data(data, ext):
      return try written(data, ext)
    }
  }

  /// The clipboard's picture `folder` refused as too large, kept for «Make
  /// smaller», and its path: the data written whole to a file of its own
  /// there, a picture file the Finder copied left where it is. The refusal
  /// carries it to the window, which names it back as the source of «Make
  /// smaller», each field its own: so that one is made smaller, not
  /// whatever the clipboard holds by then (task 416) nor the picture
  /// another comment refused since (review of task 416). Nil when it could
  /// not be written: the refusal is then one of a picture not written, and
  /// no «Make smaller» reads the clipboard changed since (review of task
  /// 416, round 2). The field lets it go once the offer goes
  /// (`letGoRefusals` in `picture_intake.dart`); one left, as the window
  /// quits, the folder's sweep takes, as a picture no draft names.
  static func keep(refused picture: ClipboardPicture, in folder: String) -> String? {
    switch picture {
    case let .file(url, _):
      return url.path
    case let .data(data, ext):
      do {
        try FileManager.default.createDirectory(
          atPath: folder, withIntermediateDirectories: true)
        let file = URL(fileURLWithPath: folder)
          .appendingPathComponent("\(refusedPrefix)\(UUID().uuidString.lowercased()).\(ext)")
        try data.write(to: file, options: .atomic)
        return file.path
      } catch {
        HostErrors.shared.record(
          .nativeControl, "A refused picture could not be kept.", error: error)
        return nil
      }
    }
  }

  /// How a picture `keep(refused:in:)` wrote is named.
  static let refusedPrefix = "refused-"

  /// Whether `path` is a picture `keep(refused:in:)` wrote into `folder`:
  /// made smaller, it goes. A file of the owner's never is one.
  static func isKeptRefusal(_ path: String, in folder: String) -> Bool {
    let file = URL(fileURLWithPath: path).standardizedFileURL
    return file.deletingLastPathComponent().path
      == URL(fileURLWithPath: folder).standardizedFileURL.path
      && file.lastPathComponent.hasPrefix(refusedPrefix)
  }

  /// `clipboardImageToFile`: the picture `pasteboard` holds written into
  /// `folder`; one too large kept for «Make smaller» when `keepRefused`, as
  /// the window asks where it offers it. Nil for none.
  static func pasteClipboardPicture(
    from pasteboard: NSPasteboard, into folder: String, keepRefused: Bool,
    _ result: @escaping FlutterResult
  ) {
    guard let picture = clipboardPicture(of: pasteboard) else { return result(nil) }
    answer(writing: picture, into: folder, keepRefused: keepRefused, result)
  }

  /// What «Make smaller» makes smaller: the file at `source`, a refusal kept
  /// or the owner's own, else the picture `pasteboard` holds now.
  static func pictureToShrink(source: String?, pasteboard: NSPasteboard) -> ClipboardPicture? {
    if let source { return .file(URL(fileURLWithPath: source), ext: "") }
    return clipboardPicture(of: pasteboard)
  }

  /// `picture` made smaller into `folder` (`shrink`), and its path; nil when
  /// it could not be. A refusal kept there goes once it is made smaller.
  static func shrunk(_ picture: ClipboardPicture, source: String?, into folder: String) -> String? {
    do {
      let path = try shrink(picture, into: folder)
      if let source, isKeptRefusal(source, in: folder) {
        try? FileManager.default.removeItem(atPath: source)
      }
      return path
    } catch {
      HostErrors.shared.record(
        .nativeControl, "A picture could not be made smaller.", error: error)
      return nil
    }
  }

  /// Answers `result` with the path `picture` is written to in `folder`, or
  /// with the refusal of one too large or not written; written on a queue
  /// of its own, answered on the main thread. One too large is kept when
  /// `keepRefused`, its path the refusal's details (`keep(refused:in:)`).
  static func answer(
    writing picture: ClipboardPicture, into folder: String, keepRefused: Bool = false,
    _ result: @escaping FlutterResult
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      let answer: Any?
      do {
        answer = try write(picture, into: folder)
      } catch is PictureTooLarge {
        let kept = keepRefused ? keep(refused: picture, in: folder) : nil
        answer =
          keepRefused && kept == nil
          ? FlutterError(
            code: "paste_failed",
            message: "The picture refused could not be kept in \(folder).", details: nil)
          : FlutterError(
            code: "image_too_large",
            message: "The picture is larger than the tracker takes.", details: kept)
      } catch {
        HostErrors.shared.record(
          .nativeControl, "A pasted picture could not be written.", error: error)
        answer = FlutterError(
          code: "paste_failed", message: "The picture could not be written to \(folder).",
          details: nil)
      }
      DispatchQueue.main.async { result(answer) }
    }
  }

  /// `picture` made small enough for a comment and written to a file of its
  /// own in `folder`, made if missing, and its path: a JPEG, its long side
  /// no longer than its own and than `shrunkSide`, smaller by a quarter
  /// until it is no larger than `largestPicture` (the owner's word of
  /// 2026-11-20 on a picture refused: «можем предлагать уменьшить
  /// картинку?»). Throws `PictureTooLarge` when even a small one is not,
  /// and `NotAPicture` for one ImageIO does not read.
  static func shrink(_ picture: ClipboardPicture, into folder: String) throws -> String {
    let source: CGImageSource? =
      switch picture {
      case let .file(url, _): CGImageSourceCreateWithURL(url as CFURL, nil)
      case let .data(data, _): CGImageSourceCreateWithData(data as CFData, nil)
      }
    guard
      let source,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { throw NotAPicture() }
    var side = min(max(width, height), shrunkSide)
    while side >= 256 {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: side,
      ]
      let data = NSMutableData()
      guard
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
        let destination = CGImageDestinationCreateWithData(
          data, "public.jpeg" as CFString, 1, nil)
      else { throw NotAPicture() }
      CGImageDestinationAddImage(
        destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
      guard CGImageDestinationFinalize(destination) else { throw NotAPicture() }
      if data.length <= largestPicture {
        try FileManager.default.createDirectory(
          atPath: folder, withIntermediateDirectories: true)
        let file = URL(fileURLWithPath: folder)
          .appendingPathComponent("shrunk-\(UUID().uuidString.lowercased()).jpg")
        try (data as Data).write(to: file, options: .atomic)
        return file.path
      }
      side = side * 3 / 4
    }
    throw PictureTooLarge()
  }

  /// The longest side a picture made smaller keeps at most, in pixels: a 4K
  /// screen's width.
  static let shrunkSide = 3840

  private static func pngOf(tiff data: Data) throws -> Data {
    guard
      let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    else { throw NotAPicture() }
    return png
  }

  private static func captureError(_ failure: ScreenCaptureFailure) -> FlutterError {
    switch failure {
    case .recordingNeeded:
      FlutterError(
        code: "screen_recording_needed", message: "saqlume may not record the screen.",
        details: nil)
    case let .failed(reason):
      FlutterError(code: "capture_failed", message: reason, details: nil)
    }
  }
  private let mainAppService: LoginService
  /// Fixed when the channel is built. No caller names a path, so no caller can
  /// point the Trash at one.
  private let dataDirectory: URL
  /// The journal of what went wrong, beside the data in the user's logs
  /// folder: it goes to the Trash with them, fixed the same way.
  private let logDirectory: URL?
  /// The caches, the helper's and the window's, fixed the same way: they go
  /// with the data. None in a copy working out of another home, which would
  /// take the account's own (task 640).
  private let cacheDirectories: [URL]
  /// The app this process runs from: it goes to the Trash last.
  private let appBundle: URL
  /// Whether the app stands where nothing can be moved from: a disk image,
  /// or the copy macOS makes of a quarantined app to run it.
  private let runsFromReadOnlyVolume: () -> Bool
  private let quit: (Bool) -> Void
  private let helperSocketExists: () -> Bool
  private let moveToTrash: (URL) throws -> Void
  private let showLoginItemsSettings: () -> Void
  private let postNotification: (OwnerNotification) -> Void
  private let withdrawNotification: (String) -> Void
  private let deliveredNotifications: (@escaping ([String]) -> Void) -> Void
  private let activateTerminal: (String) -> TerminalActivation
  private let ownerTerminal: () -> String?

  /// Whether the owner has ticked «Made-up charts». Asked rather than pushed at
  /// launch: the tick outlives the launch, and a window that assumed it was off
  /// would come up disagreeing with the panel beside it.
  private let madeUpCharts: () -> Bool

  /// The theme the owner was last in, for the same reason the panel asks for it:
  /// which theme to be in is the helper's to say, it can only say it once a
  /// connection exists, and there are frames before that. The two windows read
  /// the one memory, so they cannot come up disagreeing.
  private let rememberedTheme: () -> String?

  /// What the one window asks of the host, now that it is the only engine:
  /// its memory, what its consoles are, and what only AppKit can change —
  /// the title and the narrowest the window may be.
  private let rememberTheme: (String) -> Void
  private let windowLayout: () -> String?
  private let rememberWindowLayout: (String) -> Void
  private let forgetWindow: () -> Void
  /// The owner's «Unregister helper», remembered over the window's starts
  /// (task 430): `SMAppService` answers «not registered» alike for a helper
  /// never installed and one taken off, and the window registers the first
  /// on its own and must leave the second off.
  private let helperWithdrawn: () -> Bool
  private let markHelperWithdrawn: (Bool) -> Void
  private let terminalOf: (pid_t) -> String?
  private let shellChildren: (pid_t) -> [String]?
  private let shellFolder: (pid_t) -> String?
  private let viewerWord: (pid_t) -> String?
  private let consoleTerminals: ([String], String?, Int, [String]) -> Void
  private let consoleNote: (String) -> Void
  private let setWindowTitle: (String) -> Void
  private let setMinimumWindowSize: (NSSize) -> Void
  private let applyViewMenuLabels: (ViewMenuLabels) -> Void
  /// «View → Terminal», available while the centre shows a console with a
  /// job.
  private let setTerminalMenuAvailable: (Bool) -> Void
  private let setMenuKeys: ([String: MenuKeys?]) -> Void
  private let setSignMotionMenu: (Bool) -> Void
  private let setSignStyleMenu: (SignStyle) -> Void
  /// «File → Open in Code Editor» and «Show in Finder», available while the
  /// conversation in the console has a folder (and, for the first, the Mac
  /// an editor).
  private let setFolderMenu: (_ editor: Bool, _ finder: Bool) -> Void
  /// «View → Panels → Changes», available while the centre shows changes.
  private let setChangesMenu: (_ available: Bool) -> Void
  /// The items of «View → Panels», in the order of the window's column.
  private let setMenuPanels: ([MenuPanel]) -> Void
  /// «Tools → Delete Tracker…» under a title naming the project the window
  /// shows, unavailable with none.
  private let setTrackerMenu: (_ title: String?) -> Void
  private let applyMenuBarWords: ([String: String]) -> Void

  /// Whether the window is in the owner's sight (`ConsentCorner.isShown`).
  /// Asked once by the window as it starts; every change after that the
  /// host tells it, as `windowInSight` on the window's channel.
  private let windowInSight: () -> Bool

  /// Selects a file in a window of the Finder and brings the Finder to the
  /// front.
  private let selectInFinder: (URL) -> Void

  private let setAboutLines: ([String]) -> Void

  /// What the window remembers of its launches, kept like its layout, and
  /// the folder panel, which answers when the owner closes it.
  private let launchMemory: () -> String?
  private let rememberLaunchMemory: (String) -> Void
  private let bottomTerminals: () -> String?
  private let rememberBottomTerminals: (String) -> Void
  private let chooseFolder: (Bool, String?, @escaping (String?) -> Void) -> Void
  /// The panel of a periodic task's command: any one file (task 84).
  private let chooseCommandFile: (String, @escaping (String?) -> Void) -> Void
  /// The folders «File → New Session in Folder» offers, as the window lists
  /// them.
  private let setRecentFolders: ([(path: String, title: String)]) -> Void
  /// The window an agent's `app` and `title` name, found before the owner is
  /// asked so that the plaque can name it. See `ScreenCapture`.
  private let findWindow:
    (String, String?, @escaping (Result<ScreenCaptureWindow?, ScreenCaptureFailure>) -> Void) ->
      Void
  /// A picture of the main display, or of the window numbered so, as PNG
  /// bytes. They go back to Dart, which writes the file: this channel writes
  /// nothing into Application Support.
  private let capturePng:
    (UInt32?, Int, @escaping (Result<Data, ScreenCaptureFailure>) -> Void) -> Void
  /// Whether macOS lets Saqlume record the screen, asking nothing: what the
  /// capture card says, and what decides a plaque before an agent's picture.
  private let mayRecordScreen: () -> Bool
  /// Puts Saqlume in the list of apps that may record the screen and opens
  /// that pane of System Settings. See `ScreenCapture.askForRecording`.
  private let askForScreenRecording: () -> Void
  /// The consent plaque, for the panel in a corner of the screen while the
  /// window is hidden; nil takes it down. See `ConsentCorner`.
  private let setConsentPlaque: (ConsentPlaqueText?) -> Void

  /// Whether this application is the one the owner installed, working out of his
  /// own home — the only one allowed to change what `launchd` holds for this
  /// account.
  ///
  /// Handed in rather than worked out here, because the one place that knows how
  /// this application resolved its directories is the one that resolved them.
  /// No default: the compiler asks every caller, the way it does for the sleep
  /// controller on the helper's side, and a caller who is never asked is the one
  /// who reproduces the bug.
  private let servesTheAccountsOwnInstallation: Bool

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "helperStatus":
      let service = helperService
      let withdrawn = helperWithdrawn
      let mark = markHelperWithdrawn
      askTheSystem(result) {
        let status = service.registrationStatus
        // Enabled is the owner's too — Login Items — and ends the mark.
        if status == .enabled { mark(false) }
        // Not found as well: a build without the helper over one taken off
        // would otherwise start the cycle on its own, whose first step takes
        // the mark away (review of the design of task 430, finding 4).
        if (status == .notRegistered || status == .notFound) && withdrawn() {
          return Self.withdrawnName
        }
        return Self.wireName(status)
      }
    case "registerHelper":
      guard allowedToInstall(result) else { return }
      let service = helperService
      let mark = markHelperWithdrawn
      askTheSystem(result) {
        let answer = Self.register(service)
        if !(answer is FlutterError) { mark(false) }
        return answer
      }
    case "unregisterHelper":
      // The registration cycle's first step and the removal's: neither
      // keeps the helper off, and the mark goes with them.
      guard allowedToInstall(result) else { return }
      let service = helperService
      let mark = markHelperWithdrawn
      askTheSystem(result) {
        let answer = Self.unregister(service)
        if !(answer is FlutterError) { mark(false) }
        return answer
      }
    case "withdrawHelper":
      // «Unregister helper»: taken off, and kept off (task 430).
      guard allowedToInstall(result) else { return }
      let service = helperService
      let mark = markHelperWithdrawn
      askTheSystem(result) {
        let answer = Self.unregister(service)
        guard !(answer is FlutterError) else { return answer }
        mark(true)
        return Self.withdrawnName
      }
    case "mainAppLoginStatus":
      let service = mainAppService
      askTheSystem(result) { Self.wireName(service.registrationStatus) }
    case "setMainAppLoginEnabled":
      guard let enabled = call.arguments(named: "enabled") as Bool? else {
        return result(Self.badArguments)
      }
      guard allowedToInstall(result) else { return }
      let service = mainAppService
      askTheSystem(result) { 
        enabled
          ? Self.register(service, refused: "The app could not be set to open at login.")
          : Self.unregister(service, refused: "The app could not be set not to open at login.")
      }
    case "showLoginItemsSettings":
      showLoginItemsSettings()
      result(nil)
    case "madeUpCharts":
      result(madeUpCharts())
    case "runsUnderTests":
      // The test host is this same app on the owner's machine: the window asks
      // before it starts any program of his. See `AppWindow.keepsLayout`.
      result(AppWindow.runsUnderTests(ProcessInfo.processInfo.environment))
    case "doubleClickInterval":
      // As this Mac's owner set it in System Settings, for every user alike:
      // the console hears a double click by it.
      result(NSEvent.doubleClickInterval)
    case "clipboardFiles":
      // The files the clipboard holds, as Finder and Telegram put them
      // there: no text, a file URL each. The console pastes their paths, as
      // Terminal does.
      let urls =
        NSPasteboard.general.readObjects(
          forClasses: [NSURL.self],
          options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
      result(urls.map(\.path))
    case "trashTracker":
      // A tracker made by mistake, deleted by the owner: its folder in
      // `.saqlume` goes to the Trash, from where it can be put back (the owner's
      // word of 2026-11-20: «надо добавить возможность удалить трекер, если
      // он ошибочно создан»). Nothing but a folder of that name
      // there is moved.
      guard let folder = call.arguments(named: "folder") as String? else {
        return result(Self.badArguments)
      }
      let url = URL(fileURLWithPath: folder)
      var isDirectory: ObjCBool = false
      guard
        url.lastPathComponent == "tracker",
        url.deletingLastPathComponent().lastPathComponent == ".saqlume",
        FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        return result(
          FlutterError(code: "not_a_tracker", message: "No tracker folder at \(folder).", details: nil))
      }
      do {
        try moveToTrash(url)
        result(nil)
      } catch {
        result(
          FlutterError(code: "trash_failed", message: error.localizedDescription, details: nil))
      }
    case "trashFile":
      // A file or folder of the Explorer's tree, deleted from its menu: it
      // goes to the Trash at once, from where it can be put back, as VS
      // Code's Delete does (the owner's word of 2026-11-30, «да, всё по
      // рекомендации»). Only a whole path of something there, and never
      // the root or the home folder.
      guard let path = call.arguments(named: "path") as String? else {
        return result(Self.badArguments)
      }
      let url = URL(fileURLWithPath: path).standardizedFileURL
      let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
      guard
        path.hasPrefix("/"), url.path != "/", url.path != home,
        FileManager.default.fileExists(atPath: url.path)
      else {
        return result(
          FlutterError(code: "not_a_file", message: "Nothing to delete at \(path).", details: nil))
      }
      do {
        try moveToTrash(url)
        result(nil)
      } catch {
        result(
          FlutterError(code: "trash_failed", message: error.localizedDescription, details: nil))
      }
    case "clipboardImageToFile":
      // A picture for a comment of the tracker, written where the window
      // says; the window hands its path to the helper and deletes it after.
      // The pasteboard is read here, on the main thread; the copy and the
      // TIFF's encoding go to a queue of their own, and the answer back here.
      guard let folder = call.arguments(named: "folder") as String? else {
        return result(Self.badArguments)
      }
      Self.pasteClipboardPicture(
        from: NSPasteboard.general, into: folder,
        keepRefused: call.arguments(named: "keep") as String? == "true", result)
    case "pictureFileToFile":
      // A picture file dropped or copied in the Finder, written where the
      // window says as a picture pasted is: a TIFF as PNG, another copied.
      // Nil for a file of another kind (task 282).
      guard let folder = call.arguments(named: "folder") as String?,
        let source = call.arguments(named: "source") as String?
      else { return result(Self.badArguments) }
      let url = URL(fileURLWithPath: source)
      let ext = url.pathExtension.lowercased()
      guard Self.pictureExtensions.contains(ext) else { return result(nil) }
      Self.answer(writing: .file(url, ext: ext), into: folder, result)
    case "shrinkPictureToFile":
      // A picture the tracker refused as too large, made smaller: the file
      // the window names — the refusal kept, or the owner's own — or the
      // one the clipboard holds.
      guard let folder = call.arguments(named: "folder") as String? else {
        return result(Self.badArguments)
      }
      let source = call.arguments(named: "source") as String?
      guard let picture = Self.pictureToShrink(source: source, pasteboard: NSPasteboard.general)
      else { return result(nil) }
      DispatchQueue.global(qos: .userInitiated).async {
        let answer = Self.shrunk(picture, source: source, into: folder)
        DispatchQueue.main.async { result(answer) }
      }
    case "rememberedTheme":
      result(rememberedTheme())
    case "rememberTheme":
      guard let theme = call.arguments(named: "theme") as String?,
        ["system", "light", "dark"].contains(theme)
      else { return result(Self.badArguments) }
      rememberTheme(theme)
      result(nil)
    case "windowLayout":
      result(windowLayout())
    case "rememberWindowLayout":
      guard let layout = call.arguments(named: "layout") as String? else {
        return result(Self.badArguments)
      }
      rememberWindowLayout(layout)
      result(nil)
    case "launchMemory":
      result(launchMemory())
    case "rememberLaunchMemory":
      guard let memory = call.arguments(named: "memory") as String? else {
        return result(Self.badArguments)
      }
      rememberLaunchMemory(memory)
      result(nil)
    case "bottomTerminals":
      result(bottomTerminals())
    case "rememberBottomTerminals":
      guard let memory = call.arguments(named: "memory") as String? else {
        return result(Self.badArguments)
      }
      rememberBottomTerminals(memory)
      result(nil)
    case "chooseFolder":
      // Answered when the panel closes, however long the owner keeps it
      // open; the window goes on meanwhile.
      guard let hidden = call.arguments(named: "hidden") as Bool? else {
        return result(Self.badArguments)
      }
      // Where the panel opens is a convenience: a folder of another shape is
      // dropped rather than refused, and the panel opens where it would.
      chooseFolder(hidden, call.arguments(named: "startingAt") as String?) { folder in
        result(folder)
      }
    case "chooseCommandFile":
      guard let startingAt = call.arguments(named: "startingAt") as String? else {
        return result(Self.badArguments)
      }
      chooseCommandFile(startingAt) { file in result(file) }
    case "terminalOf":
      // The tty of a console's viewer, by the pid Dart started it under: the
      // kernel's answer, and only in the shape every other route here takes.
      guard let pid = call.arguments(named: "pid") as Int?, pid > 0, pid <= Int(Int32.max)
      else { return result(Self.badArguments) }
      result(terminalOf(pid_t(pid)).flatMap { Self.isTerminalName($0) ? $0 : nil })
    case "shellChildren":
      // What a bottom terminal's shell is running, by the pid Dart started it
      // under: names for the question before a quit, nothing for a pid that
      // is not the app's own child.
      guard let pid = call.arguments(named: "pid") as Int?, pid > 0, pid <= Int(Int32.max)
      else { return result(Self.badArguments) }
      result(shellChildren(pid_t(pid)))
    case "shellFolder":
      // The folder a terminal's shell stands in, by the pid Dart started it
      // under: what the terminal is named by. Nothing for a pid that is not
      // the app's own child.
      guard let pid = call.arguments(named: "pid") as Int?, pid > 0, pid <= Int(Int32.max)
      else { return result(Self.badArguments) }
      result(shellFolder(pid_t(pid)))
    case "viewerWord":
      // The first argument of a console's viewer, by the pid Dart started it
      // under: `agents` once `←` has made it Claude Code's list. Nothing for
      // a pid that is not the app's own child.
      guard let pid = call.arguments(named: "pid") as Int?, pid > 0, pid <= Int(Int32.max)
      else { return result(Self.badArguments) }
      result(viewerWord(pid_t(pid)))
    case "consoleTerminals":
      // Dart's consoles as they are after every change: what a banner, a press
      // by tty and the owner's terminal are answered from. A name of another
      // shape is no console of this window, and none it could be asked for.
      guard let ttys = call.arguments(named: "ttys") as [String]? else {
        return result(Self.badArguments)
      }
      let kept = ttys.filter(Self.isTerminalName)
      // The window's terminals with no agent, said only when there are any:
      // with them a quit asks the window as with consoles.
      let windowTerminals = max(0, call.arguments(named: "terminals") as Int? ?? 0)
      // Their ttys, those that have one yet: a banner of a codex in one of
      // them brings that terminal forward.
      let windowTtys = (call.arguments(named: "terminal_ttys") as [String]? ?? [])
        .filter(Self.isTerminalName)
      // The centre shows a console or one of those terminals: the owner is in
      // either, and a codex waiting in a terminal has been seen.
      let shown = (call.arguments(named: "shown") as String?).flatMap {
        kept.contains($0) || windowTtys.contains($0) ? $0 : nil
      }
      consoleTerminals(kept, shown, windowTerminals, windowTtys)
      result(nil)
    case "consoleNote":
      // The console's journal lines, written by Dart and kept where they were
      // kept when the console was the host's. See `ConsoleJournal`.
      guard let line = call.arguments(named: "line") as String? else {
        return result(Self.badArguments)
      }
      consoleNote(line)
      result(nil)
    case "setWindowTitle":
      guard let title = call.arguments(named: "title") as String? else {
        return result(Self.badArguments)
      }
      setWindowTitle(title)
      result(nil)
    case "setMinimumWindowSize":
      guard let width = call.arguments(named: "width") as Double?, width.isFinite, width > 0,
        let height = call.arguments(named: "height") as Double?, height.isFinite, height > 0
      else { return result(Self.badArguments) }
      setMinimumWindowSize(NSSize(width: width, height: height))
      result(nil)
    case "setAboutLines":
      // A debug build's moments, in the owner's words; a release sends none.
      guard let lines = call.arguments(named: "lines") as [String]? else {
        return result(Self.badArguments)
      }
      setAboutLines(lines)
      result(nil)
    case "setTerminalMenuAvailable":
      guard let available = call.arguments(named: "available") as Bool? else {
        return result(Self.badArguments)
      }
      setTerminalMenuAvailable(available)
      result(nil)
    case "setMenuKeys":
      // All or none: a shortcut this build does not know leaves the menu as
      // it was, and the window says them again on the next change.
      guard let said = call.arguments as? [String: Any] else { return result(Self.badArguments) }
      var keys: [String: MenuKeys?] = [:]
      for (name, value) in said {
        if value is NSNull {
          keys.updateValue(nil, forKey: name)
        } else if let known = (value as? [String: Any]).flatMap(MenuKeys.init) {
          keys[name] = known
        } else {
          return result(Self.badArguments)
        }
      }
      setMenuKeys(keys)
      result(nil)
    case "setSignMotionMenu":
      guard let on = call.arguments(named: "on") as Bool? else {
        return result(Self.badArguments)
      }
      setSignMotionMenu(on)
      result(nil)
    case "setSignStyleMenu":
      guard let raw = call.arguments(named: "style") as String?,
        let style = SignStyle(rawValue: raw)
      else {
        return result(Self.badArguments)
      }
      setSignStyleMenu(style)
      result(nil)
    case "setChangesMenu":
      guard let available = call.arguments(named: "available") as Bool? else {
        return result(Self.badArguments)
      }
      setChangesMenu(available)
      result(nil)
    case "setMenuPanels":
      guard let panels = call.arguments(named: "panels") as [[String: Any]]? else {
        return result(Self.badArguments)
      }
      setMenuPanels(
        panels.compactMap { panel in
          (panel["id"] as? String).map {
            MenuPanel(
              id: $0, title: panel["title"] as? String, symbol: panel["symbol"] as? String)
          }
        })
      result(nil)
    case "setTrackerMenu":
      // A title names the project; none, or none readable, leaves the item
      // unavailable.
      setTrackerMenu(call.arguments(named: "title") as String?)
      result(nil)
    case "setFolderMenu":
      guard let editor = call.arguments(named: "editor") as Bool?,
        let finder = call.arguments(named: "finder") as Bool?
      else {
        return result(Self.badArguments)
      }
      setFolderMenu(editor, finder)
      result(nil)
    case "setRecentFolders":
      // The window's list after every change, newest first. All of it or
      // none: a list the menu cannot read whole leaves the one it has.
      guard let entries = call.arguments(named: "folders") as [Any]? else {
        return result(Self.badArguments)
      }
      var folders: [(path: String, title: String)] = []
      for entry in entries {
        guard let entry = entry as? [String: Any], let path = entry["path"] as? String,
          let title = entry["title"] as? String
        else { return result(Self.badArguments) }
        folders.append((path: path, title: title))
      }
      setRecentFolders(folders)
      result(nil)
    case "setMenuWords":
      // The menus' words in the language the window speaks. A set that is
      // not whole leaves the menus in the English they were built in.
      if let view = Self.viewLabels(from: call) { applyViewMenuLabels(view) }
      // The rest of the bar, word by word: see `MenuBarWords`.
      if let bar = call.arguments(named: "menuBar") as [String: Any]? {
        applyMenuBarWords(bar.compactMapValues { $0 as? String })
      }
      result(nil)
    case "findWindow":
      // The helper checked these already; a window that sends others is a
      // caller with a bug, not a window to look for.
      guard let app = call.arguments(named: "app") as String?, Self.isCaptureName(app) else {
        return result(Self.badArguments)
      }
      let title: String?
      switch (call.arguments as? [String: Any])?["title"] {
      case nil, is NSNull: title = nil
      case let named as String where Self.isCaptureName(named): title = named
      default: return result(Self.badArguments)
      }
      findWindow(app, title) { found in
        switch found {
        case let .success(window?):
          result(["id": Int(window.id), "app": window.app, "title": window.title as Any])
        case .success(nil): result(nil)
        case let .failure(failure): result(Self.captureError(failure))
        }
      }
    case "capturePng":
      // 1 or 2, as the agent routes offer: anything else is a caller with a
      // bug, not a size to draw.
      guard let scale = call.arguments(named: "scale") as Int?, scale == 1 || scale == 2 else {
        return result(Self.badArguments)
      }
      let window: UInt32?
      switch (call.arguments as? [String: Any])?["window_id"] {
      case nil, is NSNull: window = nil
      case let number as Int where number >= 0 && number <= Int(UInt32.max): window = UInt32(number)
      default: return result(Self.badArguments)
      }
      capturePng(window, scale) { picture in
        switch picture {
        case let .success(png): result(FlutterStandardTypedData(bytes: png))
        case let .failure(failure): result(Self.captureError(failure))
        }
      }
    case "windowInSight":
      result(windowInSight())
    case "screenRecordingAllowed":
      result(mayRecordScreen())
    case "askForScreenRecording":
      askForScreenRecording()
      result(nil)
    case "setConsentPlaque":
      // The plaque the window shows, for its panel in a corner of the screen
      // while the window is hidden: all its lines, or nothing to take it
      // down. A plaque missing a line leaves the panel as it was.
      if call.arguments == nil || call.arguments is NSNull {
        setConsentPlaque(nil)
        return result(nil)
      }
      guard let wire = call.arguments as? [String: Any],
        let plaque = ConsentPlaqueText(wire: wire)
      else { return result(Self.badArguments) }
      setConsentPlaque(plaque)
      result(nil)
    case "trashLocalData":
      result(trashLocalData())
    case "describeRemoval":
      result(describeRemoval())
    case "trashApp":
      guard allowedToInstall(result) else { return }
      result(trashApp())
    case "quit":
      let asked = call.arguments(named: "asked") as Bool? ?? false
      // Answered first: the quit asks Dart before the app goes.
      result(nil)
      DispatchQueue.main.async { [quit] in quit(asked) }
    case "postNotification":
      // All three or none: a banner with a title and no words, or words and no
      // episode to replace, is a caller with a bug rather than a banner to show.
      guard let id = call.arguments(named: "id") as String?,
        let title = call.arguments(named: "title") as String?,
        let body = call.arguments(named: "body") as String?
      else {
        return result(Self.badArguments)
      }
      // The terminal is optional, and a name this build cannot use costs the
      // click-through rather than the banner: the owner still has to hear that
      // his agent is waiting, and that is the whole point of the thing. The
      // helper hands the name over as the device reports it — `console`, an old
      // `ttyp3`, a fourth digit — so refusing the call outright meant one
      // unexpected name and he was never told at all. Dropped here, it cannot
      // reach the command line `activateTerminal` builds either.
      let tty = (call.arguments(named: "tty") as String?).flatMap {
        Self.isTerminalName($0) ? $0 : nil
      }
      // The job the same way: a name the console would not take costs the
      // click into it and nothing else.
      let job = (call.arguments(named: "job") as String?).flatMap {
        ConsoleJob.isJobName($0) ? $0 : nil
      }
      // The row, when neither can be had: a codex thread no window shows.
      let session = (call.arguments(named: "session") as String?).flatMap {
        BannerDestination.isRowName($0) ? $0 : nil
      }
      // The place, when the banner is about no session: the hooks.
      let section = (call.arguments(named: "section") as String?).flatMap {
        BannerDestination.isPlaceName($0) ? $0 : nil
      }
      let anchor = (call.arguments(named: "anchor") as String?).flatMap {
        BannerDestination.isPlaceName($0) ? $0 : nil
      }
      // A tracker's task (task 72).
      let item = (call.arguments(named: "item") as String?).flatMap {
        BannerDestination.isItemName($0) ? $0 : nil
      }
      postNotification(
        OwnerNotification(
          id: id, title: title, body: body, tty: tty, job: job, session: session,
          section: section, anchor: anchor, item: item,
          quiet: (call.arguments(named: "quiet") as Bool?) ?? false,
          buttons: OwnerNotification.Button.read(call.arguments(named: "buttons"))))
      result(nil)
    case "deliveredNotifications":
      // The centre answers on a queue of its own; Flutter takes answers on
      // the main thread.
      deliveredNotifications { ids in DispatchQueue.main.async { result(ids) } }
    case "withdrawNotification":
      guard let id = call.arguments(named: "id") as String? else {
        return result(Self.badArguments)
      }
      withdrawNotification(id)
      result(nil)
    case "codeEditors":
      result(CodeEditors.installed())
    case "monospaceFonts":
      result(MonospaceFonts.installed())
    case "isTextFile":
      // A Cmd-click on a file in the console: text goes to the editor.
      guard let path = call.arguments(named: "path") as String? else {
        return result(Self.badArguments)
      }
      result(CodeEditors.isText(atPath: path))
    case "selectInFinder":
      // «Show in Finder» of a file's menu. `open -R`, run by the window,
      // answered 0 and left the Finder behind it (the owner, 2026-12-13:
      // «меню есть, жму «Показать в Finder» — ничего»); [selectInFinder]
      // hands the Finder the front. Only a whole path of something there.
      guard let path = call.arguments(named: "path") as String?, path.hasPrefix("/") else {
        return result(Self.badArguments)
      }
      guard FileManager.default.fileExists(atPath: path) else { return result(false) }
      selectInFinder(URL(fileURLWithPath: path))
      result(true)
    case "openInBrowser":
      // A Cmd-click on a page in the console: the browser, by name.
      guard let path = call.arguments(named: "path") as String?, path.hasPrefix("/") else {
        return result(Self.badArguments)
      }
      guard let browser = CodeEditors.browser() else { return result(false) }
      CodeEditors.open(URL(fileURLWithPath: path), with: browser) { result($0) }
    case "openInCodeEditor":
      // The application is looked up again by the scheme rather than taken
      // from Dart: what is opened is always what answers the address.
      guard let scheme = call.arguments(named: "id") as String?,
        let path = call.arguments(named: "path") as String?,
        let address = CodeEditors.address(
          scheme: scheme, path: path,
          line: call.arguments(named: "line") as Int?,
          column: call.arguments(named: "column") as Int?)
      else { return result(Self.badArguments) }
      guard let app = CodeEditors.installed().first(where: { $0["id"] == scheme })?["app"]
      else { return result(false) }
      CodeEditors.open(address, with: URL(fileURLWithPath: app)) { result($0) }
    case "ownerTerminal":
      // Asked once when the dashboard comes up: the watcher may have spoken
      // before anyone was listening.
      result(ownerTerminal())
    case "activateTerminal":
      // The one thing here that reaches another program's command line, so its
      // shape is checked here, before anything runs: `ttys` and three digits,
      // the way the kernel names a pseudo-terminal, and nothing else.
      guard let tty = call.arguments(named: "tty") as String?, Self.isTerminalName(tty) else {
        return result(Self.badArguments)
      }
      // Four runs of another program, each waiting on a child process to end,
      // and this handler is the main thread — the one both engines draw on. One
      // click on a row stopped the panel and the dashboard together for as long
      // as cmux took to answer, which on a tree of a dozen windows is long
      // enough to see.
      //
      // The lookup of where cmux is installed goes to the background with the
      // rest of it. It is a Launch Services query rather than anything on
      // screen, and a freeze that happens every time weighs more than the
      // undocumented risk of asking for it off the main thread.
      let activate = activateTerminal
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = activate(tty)
        DispatchQueue.main.async { result(outcome.rawValue) }
      }
    case "showEmulator":
      // Starts a program by a name the panel sends, so the name is checked
      // first: an AVD's name is letters, digits, dots, underscores and dashes,
      // and one that begins with a dash would read as the emulator's option.
      guard let avd = call.arguments(named: "avd") as String?, Self.isAvdName(avd) else {
        return result(Self.badArguments)
      }
      result(Emulators.show(avd: avd).rawValue)
    case "showSimulator":
      // The UDID goes to `simctl` and `open`, so it is checked first, as the
      // AVD's name is: a UUID's hex digits and dashes, which no option of
      // either begins with.
      guard let udid = call.arguments(named: "udid") as String?, Self.isSimulatorUdid(udid)
      else {
        return result(Self.badArguments)
      }
      // `simctl boot` and `open` wait on CoreSimulator and Launch Services.
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = Simulators.show(udid: udid)
        DispatchQueue.main.async { result(outcome.rawValue) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The shape of an AVD's name, as the SDK makes them: not starting with a
  /// dash, then letters, digits, dots, underscores and dashes.
  static func isAvdName(_ name: String) -> Bool {
    guard let first = name.unicodeScalars.first, first != "-", name.count <= 200 else {
      return false
    }
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
    return name.unicodeScalars.allSatisfy(allowed.contains)
  }

  /// The shape of a simulator's UDID: hex digits and dashes, not starting
  /// with a dash.
  static func isSimulatorUdid(_ udid: String) -> Bool {
    guard let first = udid.unicodeScalars.first, first != "-", udid.count <= 64 else {
      return false
    }
    let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
    return udid.unicodeScalars.allSatisfy(allowed.contains)
  }

  /// The «View» menu's words, all of them or none: a build of Dart that
  /// predates them leaves the menu in the English it shipped with.
  private static func viewLabels(from call: FlutterMethodCall) -> ViewMenuLabels? {
    guard let overview = call.arguments(named: "viewOverview") as String?,
      let alerts = call.arguments(named: "viewAlerts") as String?,
      let health = call.arguments(named: "viewHealth") as String?,
      let preferences = call.arguments(named: "viewPreferences") as String?,
      let quit = call.arguments(named: "quit") as String?,
      let file = call.arguments(named: "viewFile") as String?,
      let newSession = call.arguments(named: "viewNewSession") as String?,
      let inFolder = call.arguments(named: "viewNewSessionInFolder") as String?,
      let terminal = call.arguments(named: "viewTerminal") as String?
    else { return nil }
    return ViewMenuLabels(
      overview: overview, alerts: alerts,
      health: health, preferences: preferences, quit: quit,
      file: file, newSession: newSession, newSessionInFolder: inFolder, terminal: terminal,
      history: call.arguments(named: "viewHistory") as String?
        ?? ViewMenuLabels.english.history,
      newTerminal: call.arguments(named: "viewNewTerminal") as String?
        ?? ViewMenuLabels.english.newTerminal,
      animation: call.arguments(named: "viewAnimation") as String?
        ?? ViewMenuLabels.english.animation,
      signs: call.arguments(named: "viewSigns") as String?
        ?? ViewMenuLabels.english.signs,
      robots: call.arguments(named: "viewRobots") as String?
        ?? ViewMenuLabels.english.robots,
      cups: call.arguments(named: "viewCups") as String?
        ?? ViewMenuLabels.english.cups,
      openInEditor: call.arguments(named: "viewOpenInEditor") as String?
        ?? ViewMenuLabels.english.openInEditor,
      revealInFinder: call.arguments(named: "viewRevealInFinder") as String?
        ?? ViewMenuLabels.english.revealInFinder,
      explorer: call.arguments(named: "viewExplorer") as String?
        ?? ViewMenuLabels.english.explorer,
      source: call.arguments(named: "viewSource") as String?
        ?? ViewMenuLabels.english.source,
      tracker: call.arguments(named: "viewTracker") as String?
        ?? ViewMenuLabels.english.tracker,
      routines: call.arguments(named: "viewRoutines") as String?
        ?? ViewMenuLabels.english.routines,
      queues: call.arguments(named: "viewQueues") as String?
        ?? ViewMenuLabels.english.queues,
      changesTab: call.arguments(named: "viewChangesTab") as String?
        ?? ViewMenuLabels.english.changesTab,
      panels: call.arguments(named: "viewPanels") as String?
        ?? ViewMenuLabels.english.panels,
      tools: call.arguments(named: "viewTools") as String?
        ?? ViewMenuLabels.english.tools,
      agentVersions: call.arguments(named: "viewAgentVersions") as String?
        ?? ViewMenuLabels.english.agentVersions,
      removeTracker: call.arguments(named: "viewRemoveTracker") as String?
        ?? ViewMenuLabels.english.removeTracker,
      saveLog: call.arguments(named: "viewSaveLog") as String?
        ?? ViewMenuLabels.english.saveLog,
      revealLog: call.arguments(named: "viewRevealLog") as String?
        ?? ViewMenuLabels.english.revealLog,
      logNotSaved: call.arguments(named: "viewLogNotSaved") as String?
        ?? ViewMenuLabels.english.logNotSaved)
  }

  /// The three routes above are the ones that change what `launchd` holds for
  /// this account, and they are the ones an application that is not the owner's
  /// installation must not reach.
  ///
  /// A test host is the case this exists for. It is the real application with
  /// the real environment, and everything it reads can be moved by pointing it
  /// at another home — but `SMAppService` is bound to the user session and
  /// follows no path, so nothing about where this copy lives would stop it from
  /// unregistering the owner's helper and putting its own in its place.
  private func allowedToInstall(_ result: FlutterResult) -> Bool {
    guard !servesTheAccountsOwnInstallation else { return true }
    HostErrors.shared.record(
      .nativeControl, "Refused to change login items: this application is not the account's own installation.")
    result(
      FlutterError(
        code: "not_this_installation",
        message: "This copy of saqlume is not the one installed for this account, "
          + "so it will not change what starts at login.",
        details: nil))
    return false
  }

  /// Where every question to `SMAppService` is asked: off the main thread,
  /// one at a time, in the order the window asked them.
  ///
  /// Each of them, the status as much as a registration, is a synchronous
  /// request to the system's background-task service, and that service can
  /// take seconds to answer. On 2026-12-11 the window stood for ten of them
  /// right after it lost the helper and asked what was registered (task 263).
  /// One serial queue rather than the global ones keeps the order: a status
  /// asked after a registration is the status after it. The answer goes back
  /// on the main thread, where the engine takes it.
  private let registrationQueue = DispatchQueue(
    label: "com.saqlume.Saqlume.registration", qos: .userInitiated)

  private func askTheSystem(_ result: @escaping FlutterResult, _ question: @escaping () -> Any?) {
    registrationQueue.async {
      let answer = question()
      DispatchQueue.main.async { result(answer) }
    }
  }

  /// [refused] names the service in the journal: the app itself goes through
  /// here too, for «Open at login».
  private static func register(
    _ service: LoginService, refused: StaticString = "The helper could not be registered."
  ) -> Any? {
    do {
      try service.register()
      return Self.wireName(service.registrationStatus)
    } catch {
      // The system error names paths and identifiers that belong to no dialog.
      // What the owner can act on is the same in every case: approve it. It
      // still belongs in the log: a refusal nobody can read is a refusal nobody
      // can act on from another machine.
      HostErrors.shared.record(
        .nativeControl, refused, error: error)
      return FlutterError(
        code: "registration_failed",
        message: "saqlume could not register its background helper. "
          + "Open Login Items in System Settings, allow saqlume, and try again.",
        details: nil)
    }
  }

  private static func unregister(
    _ service: LoginService, refused: StaticString = "The helper could not be unregistered."
  ) -> Any? {
    do {
      try service.unregister()
      return Self.wireName(service.registrationStatus)
    } catch {
      // «Could not unregister» means it is still registered. `SMAppService`
      // throws when there is nothing to remove — measured on macOS 26 as
      // `SMAppServiceErrorDomain` code 1, «Operation not permitted» — and that
      // is a first install, where the registration cycle unregisters before it
      // registers. Reported as a failure, it ended the cycle on its first step:
      // the person who had just opened saqlume was told that a helper he had
      // never had could not be unregistered, and no helper was installed.
      //
      // So the status decides, not the throw. Nothing registered is the outcome
      // the caller asked for, whatever the system thought of being asked.
      // Only the two states that plainly mean «nothing is registered» count as
      // the outcome; a state this build has never met is not something to call
      // a success on the system's behalf.
      let status = service.registrationStatus
      if status == .notRegistered || status == .notFound {
        return Self.wireName(status)
      }
      // The system's own words, which the owner's sentence cannot carry: paths
      // and identifiers that belong in a log rather than in a dialog. Without
      // this line the one fact that tells these two cases apart was thrown away.
      HostErrors.shared.record(
        .nativeControl, refused, error: error)
      return FlutterError(
        code: "unregistration_failed",
        message: "saqlume could not unregister its background helper. "
          + "Open Login Items in System Settings and try again.",
        details: nil)
    }
  }

  /// What a removal would take, changing nothing: the app, unless it stands
  /// where it cannot be moved from, and the folders that go with the data,
  /// those there are.
  private func describeRemoval() -> [String: Any] {
    var said: [String: Any] = [
      "folders": ([dataDirectory] + besideTheData).map(\.path)
    ]
    if appCanGo { said["app"] = appBundle.path }
    return said
  }

  /// The folders that go after the data and stop nothing when they stay: the
  /// journal of what went wrong, then the caches.
  private var besideTheData: [URL] {
    ([logDirectory].compactMap { $0 } + cacheDirectories)
      .filter { FileManager.default.fileExists(atPath: $0.path) }
  }

  private var appCanGo: Bool { appBundle.pathExtension == "app" && !runsFromReadOnlyVolume() }

  /// The app itself to the Trash, the last of a removal: the process goes on
  /// from there till its quit. A helper still running would be left without
  /// the bundle it is part of.
  private func trashApp() -> Any? {
    guard !helperSocketExists() else {
      return FlutterError(
        code: "helper_still_running",
        message: "Stop the saqlume helper before removing saqlume.",
        details: nil)
    }
    guard appCanGo else {
      return FlutterError(
        code: "app_cannot_move",
        message: "saqlume runs from where it cannot be moved to the Trash.",
        details: nil)
    }
    do {
      try moveToTrash(appBundle)
      return nil
    } catch {
      HostErrors.shared.record(.nativeControl, "The app did not go to the Trash.", error: error)
      return FlutterError(
        code: "trash_failed",
        message: "saqlume could not move itself to the Trash.",
        details: nil)
    }
  }

  /// Nothing when all of it went; `stayed`, the paths, when the journal or a
  /// cache did not.
  private func trashLocalData() -> Any? {
    // The socket is the only source of truth for whether the helper is running.
    // Taking the folder out from under a live helper would lose whatever it has
    // not yet written.
    guard !helperSocketExists() else {
      return FlutterError(
        code: "helper_still_running",
        message: "Stop the saqlume helper before removing its data.",
        details: nil)
    }
    do {
      try moveToTrash(dataDirectory)
      // The journal and the caches after the data, and not as a condition of
      // them: one that would not go leaves a removal that did, said here and
      // to the window. One never written has nothing to move.
      var stayed: [String] = []
      for folder in besideTheData {
        do {
          try moveToTrash(folder)
        } catch {
          stayed.append(folder.path)
          HostErrors.shared.record(
            .nativeControl, "A folder beside the data stayed.", error: error)
        }
      }
      // The window's memory of its shape and its launches goes with the
      // data, and only once the data is gone: a refusal leaves the owner the
      // window they had.
      forgetWindow()
      markHelperWithdrawn(false)
      return stayed.isEmpty ? nil : ["stayed": stayed]
    } catch {
      return FlutterError(
        code: "trash_failed",
        message: "saqlume could not move its data folder to the Trash.",
        details: nil)
    }
  }

  static func isTerminalName(_ value: String) -> Bool {
    value.count == 7 && value.hasPrefix("ttys") && value.dropFirst(4).allSatisfy(\.isNumber)
  }

  /// The file at [url] selected in a window of the Finder, and the Finder
  /// brought to the front. The workspace's call selects it, in a new tab of
  /// the Finder's window, and leaves the Finder behind the window, as
  /// `open -R` did: since macOS 14 an application comes forward only when
  /// the active one hands it over (the owner, 2026-12-13, after the show:
  /// «всё ещё ничего не происходит», and the Finder's front window held the
  /// file selected). So the Finder is brought forward as a terminal is.
  static func selectInFinder(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
    guard
      let finder = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.finder"
      ).first
    else { return }
    Terminals.bringForward(finder)
  }

  private static let badArguments = FlutterError(
    code: "bad_arguments",
    message: "saqlume received a native control call it could not read.",
    details: nil)

  /// The owner took the helper off: not a state of `SMAppService`, but the
  /// window's own memory over it (task 430).
  static let withdrawnName = "withdrawn"

  private static func wireName(_ status: SMAppService.Status) -> String {
    switch status {
    case .notRegistered: return "not_registered"
    case .enabled: return "enabled"
    case .requiresApproval: return "requires_approval"
    case .notFound: return "not_found"
    @unknown default: return "unknown"
    }
  }
}

extension FlutterMethodCall {
  /// Reads one argument out of the map the Dart side sends, or nothing when the
  /// call does not carry it in the shape this build expects.
  fileprivate func arguments<Value>(named name: String) -> Value? {
    (arguments as? [String: Any])?[name] as? Value
  }
}

/// The font families Settings offers the console: those whose faces are all
/// of one width, as a terminal grid needs, each once and in order of name,
/// with its upright faces — `weight`, 100 to 900, and the face's `name` —
/// one per weight, lightest first.
enum MonospaceFonts {
  static func installed(manager: NSFontManager = .shared) -> [[String: Any]] {
    let names = manager.availableFontNames(with: .fixedPitchFontMask) ?? []
    let families = Set(names.compactMap { NSFont(name: $0, size: 13)?.familyName })
    return families.sorted().map { family in
      ["family": family, "faces": faces(of: family, manager: manager)]
    }
  }

  static func faces(of family: String, manager: NSFontManager) -> [[String: Any]] {
    var byWeight: [Int: String] = [:]
    for member in manager.availableMembers(ofFontFamily: family) ?? [] {
      guard member.count >= 4,
        let name = member[0] as? String,
        let style = member[1] as? String,
        let traits = (member[3] as? NSNumber)?.uintValue,
        traits & NSFontTraitMask.italicFontMask.rawValue == 0,
        let font = NSFont(name: name, size: 13)
      else { continue }
      let described =
        font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
      let trait = (described?[.weight] as? NSNumber)?.doubleValue ?? 0
      let weight = weight(style: style, trait: trait)
      if byWeight[weight] == nil { byWeight[weight] = style }
    }
    return byWeight.keys.sorted().map { ["weight": $0, "name": byWeight[$0]!] }
  }

  /// A face's weight as CSS names it: by its style name, which is what a
  /// variable font's named faces differ by — JetBrains Mono's say 400 in their
  /// OS/2 table, Thin as much as Bold — and by Apple's weight trait, mapped as
  /// Skia maps it, for a name outside the CSS ones.
  static func weight(style: String, trait: Double) -> Int {
    let key = style.lowercased().filter { $0.isLetter }
    switch key {
    case "thin", "hairline": return 100
    case "extralight", "ultralight": return 200
    case "light": return 300
    case "regular", "normal", "book", "roman", "plain": return 400
    case "medium": return 500
    case "semibold", "demibold": return 600
    case "bold": return 700
    case "extrabold", "ultrabold", "heavy": return 800
    case "black": return 900
    default: break
    }
    let points: [(Double, Double)] = [
      (-1, 0), (-0.7, 100), (-0.5, 200), (-0.23, 300), (0, 400), (0.2, 500),
      (0.3, 600), (0.4, 700), (0.6, 800), (0.8, 900), (1, 1000),
    ]
    var css = 400.0
    for (low, high) in zip(points, points.dropFirst()) where trait >= low.0 && trait <= high.0 {
      css = low.1 + (trait - low.0) / (high.0 - low.0) * (high.1 - low.1)
      break
    }
    return min(900, max(100, Int((css / 100).rounded()) * 100))
  }
}
