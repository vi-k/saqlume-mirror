import Cocoa
import FlutterMacOS
import ServiceManagement
import os

@main
class AppDelegate: FlutterAppDelegate {
  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "native_control")

  private(set) var nativeControl: NativeControlChannel?
  /// The consoles in the window's centre, as Dart says they are. First among
  /// the terminals, because only it knows its own: a row or a banner whose
  /// tty is a console's brings that console forward like a tab.
  let consoles: ConsoleTerminal

  /// What the app writes down between launches. One instance: the channel
  /// and the window read the same theme. The test host keeps no layout; see
  /// `AppWindow.keepsLayout`.
  private let memory = AppMemory(
    keepsLayout: AppWindow.keepsLayout(environment: ProcessInfo.processInfo.environment))
  /// The «View» menu, built once the nib's menu exists.
  private var viewMenu: ViewMenu?
  private lazy var editMenu = EditMenu { [weak self] action in
    self?.toWindow("edit", ["action": action])
  }
  /// The app menu's About panel, with a debug build's moments under the
  /// version. See `AboutPanel`.
  private lazy var about = AboutPanel(
    present: { [weak self] options in
      self?.tellMenuPress("about")
      NSApp.orderFrontStandardAboutPanel(options: options)
    })
  /// Read by the native cases, which check the nib against it.
  let menuBarWords = MenuBarWords()
  /// The folder panel of the new session picker and of the launch settings.
  /// See `FolderChooser`.
  private let folders = FolderChooser()
  /// Writes down full screen and where the window's presses land. See
  /// `WindowWitness`.
  private let windowWitness = WindowWitness()
  /// The terminals, asked to bring a session forward: the consoles first,
  /// then every other application. One instance for the channel, the banners
  /// and the watcher: all three end up here.
  private let terminals: Terminals
  /// Whether `applicationWillFinishLaunching` has dressed the window and built
  /// the menus: the channel is not served before, see
  /// `serveNativeControlIfNeeded`.
  private var launchPrepared = false
  /// Built once and kept: the centre's delegate is held weakly by the system,
  /// and a banner clicked after the object went away would open nothing.
  private lazy var notifications = OwnerNotificationCenter(
    onOpen: { [weak self] destination in
      self?.openFromBanner(destination)
    },
    onButton: { [weak self] banner, button in
      // The window stays where it is: the owner answered from other work.
      Self.log.notice("banner button: \(button, privacy: .public)")
      self?.toWindow("pressBannerButton", ["id": banner, "button": button])
    })
  /// The last banner press, for an activation that outruns its handover.
  private var bannerHandover = BannerHandover()
  /// The lock that keeps a second copy from starting beside this one. `nil`
  /// in the test host, which never asks for it, and once the quit has begun.
  /// See `SingleInstance`.
  private var instance: SingleInstance?
  /// Cmd-Q asks Dart what the bottom terminals run, the owner when something
  /// does, and waits while Dart writes the drafts and lets the consoles'
  /// viewers go. See `ConsoleQuit`.
  /// Cmd-Q comes to the quit from inside the key's own handling. See
  /// `QuitOffTheKey`.
  private var quitOffTheKey = QuitOffTheKey()
  private lazy var quit = ConsoleQuit(
    hasConsoles: { [consoles] in consoles.hasConsoles },
    question: { [weak self] answer in
      guard let channel = self?.windowChannel(for: "quitQuestion") else { return answer(nil) }
      // An error, or a window that has no such question, asks nothing.
      channel.invokeMethod("quitQuestion", arguments: nil) { result in
        answer(result as? [String: String])
      }
    },
    // The window's own plaque, the window brought forward to show it: the
    // window stays the owner's while it waits. A window that cannot show it
    // — no engine, or a build that knows no such question — asks by the
    // alert.
    confirm: { [weak self] question, answer in
      guard let self, let channel = self.windowChannel(for: "quitAsk") else {
        return answer(ConsoleQuit.alert(question))
      }
      self.showWindow()
      channel.invokeMethod("quitAsk", arguments: nil) { result in
        if let quit = result as? Bool { return answer(quit) }
        HostErrors.shared.record(
          .nativeControl, "No plaque in the window to ask of quitting; asked by the alert.")
        answer(ConsoleQuit.alert(question))
      }
    },
    ask: { [weak self] done in
      guard let self else { return done() }
      self.beforeQuit(then: done)
    },
    // What the app does at its end is done here, before AppKit hears the
    // yes: the teardown after it may hold the main thread until the deadline
    // ends the process, before `willTerminate` reaches the watcher.
    approved: { [weak self] in
      self?.focusWatcher.stop()
      self?.teardownDeadline.arm()
    })
  /// See `TeardownDeadline`.
  private let teardownDeadline = TeardownDeadline()
  /// The consent plaque in a corner of the screen while the window is out of
  /// sight. Its answers go back to the window as the plaque's own do; a press
  /// on the rest of it shows the window, by the owner's own click, and opens
  /// the session there. See `ConsentCorner`.
  private lazy var consentCorner = ConsentCorner(
    windowShown: { [weak self] in ConsentCorner.isShown(self?.mainFlutterWindow) },
    showWindow: { [weak self] in self?.showWindow() },
    answer: { [weak self] session, allow, remember, forSession in
      self?.toWindow(
        "answerConsent",
        ["sessionId": session, "allow": allow, "remember": remember, "forSession": forSession])
    },
    open: { [weak self] session in
      self?.toWindow("openConsentSession", ["sessionId": session])
    })
  /// The window in and out of the owner's sight, told to Dart as it
  /// changes: what costs work is done only while the owner can see it, and
  /// the app's own lifecycle says nothing of one window covered by
  /// another app while the panel is still in sight.
  private let windowSight = WindowSight()
  /// What the owner does to the window itself, for the journal of their
  /// actions.
  private let windowStates = WindowStates()
  /// What Dart was last told of it; nil before the first word.
  private var toldWindowInSight: Bool?

  /// Which terminal the owner is looking at, passed to the dashboard's engine
  /// as it changes; the engine tells the helper, which knows the sessions.
  private lazy var focusWatcher = OwnerTerminalWatcher(
    terminals: terminals,
    onChange: { [weak self] tty in
      DispatchQueue.main.async { self?.ownerTerminalChanged(tty) }
    })

  /// Built with the delegate rather than on first use: the dashboard's channel
  /// asks the terminals from a background queue, and a lazy property built
  /// there and on the main thread at once is built twice.
  override init() {
    // First of all: AppKit reads the tooltip delay once, when it builds its
    // tooltip manager. See `ToolTips.registerDelay`.
    ToolTips.registerDelay()
    let consoles = ConsoleTerminal()
    self.consoles = consoles
    terminals = Terminals(adapters: [consoles] + Terminals.otherApplications())
    super.init()
    // Only now: bringing a console forward is the window's, and the window is
    // this object's.
    consoles.bringForward = { [weak self] tty in self?.showConsole(tty) }
  }

  /// The channel, and the menus whose words it carries, before the launch is
  /// over.
  ///
  /// Both used to be built one notification later, and one call was already too
  /// late by then. The nib starts the dashboard's engine before either
  /// notification, and that engine asks the host for the registration state as
  /// its first act. Measured: when the run loop turns between the two launch
  /// notifications — which is what a cold first launch on someone else's Mac
  /// does — the question is delivered to a channel nobody is on yet, and the
  /// answer is `MissingPluginException` for that one call. Nothing appeared in
  /// the log, because this is not the path that fails to serve; it is the path
  /// that serves too late, and it was silent.
  ///
  /// Measured from the other side as well: a run loop turning for twelve
  /// seconds during the nib phase delivers nothing at all, so this notification
  /// is early enough.
  ///
  /// The window is dressed and the «View» menu built before the channel is
  /// served, for the same reason: once it is served the engine can speak, and
  /// what it says — the page's title, how narrow the window may be, the
  /// menu's words — used to be undone a notification later by the dressing
  /// and lost on a menu that did not exist yet.
  override func applicationWillFinishLaunching(_ notification: Notification) {
    // Before anything is built: a copy that gives way leaves no window and no
    // channel behind.
    claimTheOnlyCopy()
    // The test host writes nothing into the owner's journal.
    if !AppWindow.runsUnderTests(ProcessInfo.processInfo.environment) {
      HostErrors.shared.send = HostErrors.overChannel { [weak self] in
        (self?.mainFlutterWindow?.contentViewController as? FlutterViewController)?
          .engine.binaryMessenger
      }
    }
    // An ordinary app for the owner, an accessory one for the test host. See
    // `AppWindow.activationPolicy`.
    NSApp.setActivationPolicy(
      AppWindow.activationPolicy(environment: ProcessInfo.processInfo.environment))
    // Before any menu is shown: an ordinary app is given AppKit's tab items,
    // and the one window has no tabs. See `AppWindow.dress`.
    NSWindow.allowsAutomaticWindowTabbing = false
    if let window = mainFlutterWindow {
      // The test host shares the owner's defaults: it must not write a frame there.
      let environment = ProcessInfo.processInfo.environment
      AppWindow.dress(
        window, theme: memory.rememberedTheme,
        frameName: AppWindow.runsUnderTests(environment) ? nil : AppMemory.frameName)
      if let content = window.contentViewController as? FlutterViewController {
        AppWindow.trackPointerWhereverTheOwnerIsWorking(content)
        windowWitness.watch(window, flutter: content.view)
      }
      // The owner sits in the centre's console only while this window is key.
      consoles.followKey(of: window)
      // The corner's panel stands in for the plaque while the window is away.
      consentCorner.watch(window)
      windowSight.watch(window) { [weak self] in self?.tellWindowSight() }
      windowStates.watch(window) { [weak self] in self?.toWindow("windowState", ["state": $0]) }
    }
    let viewMenu = ViewMenu(
      // The window tells the menu's pages from a banner's: ⌘1 and ⌘2 over
      // their own page go back to the session they left.
      onOpenSection: { [weak self] section in
        self?.openSection(asked: ["section": section, "by": "viewMenu"])
      },
      // ⌃⌘H, ⌃⌘G and ⌃⌘T: the tab by name; what it opens or folds is the
      // window's.
      onToggleTab: { [weak self] tab in self?.toWindow("toggleTab", ["tab": tab]) },
      onToggleTerminal: { [weak self] in self?.toWindow("toggleBottomTerminal", [:]) },
      onToggleHistory: { [weak self] in self?.toWindow("toggleHistory", [:]) },
      onNewSession: { [weak self] folder in self?.newSession(in: folder) },
      onNewTerminal: { [weak self] in self?.newTerminal() },
      onToggleAnimation: { [weak self] in self?.toWindow("toggleSignMotion", [:]) },
      onChooseSigns: { [weak self] style in
        self?.toWindow("setSignStyle", ["style": style.rawValue])
      },
      onOpenInEditor: { [weak self] in self?.toWindow("openInEditor", [:]) },
      onRevealFolder: { [weak self] in self?.toWindow("revealFolder", [:]) },
      // «Tools → Claude and Codex Versions…»: the window runs the bundle's
      // script in a new terminal.
      onAgentVersions: { [weak self] script in
        self?.showWindow()
        self?.toWindow("agentVersions", ["script": script])
      },
      // «Help → Save Log…» and «Help → Show Log in Finder»: the journal Dart
      // keeps of what went wrong, for a user to send with an issue.
      // «Tools → Delete Tracker of …»: the window asks and deletes.
      onRemoveTracker: { [weak self] in
        self?.showWindow()
        self?.toWindow("removeTracker", [:])
      },
      onSaveLog: { [weak self] in
        self?.tellMenuPress("saveLog")
        self?.saveLog()
      },
      onRevealLog: { [weak self] in
        self?.tellMenuPress("revealLog")
        Self.revealLog()
      })
    // Before the Edit menu and the About panel give the nib's items actions
    // of their own: it finds them by the nib's.
    menuBarWords.install(in: NSApp.mainMenu)
    viewMenu.install(in: NSApp.mainMenu)
    self.viewMenu = viewMenu
    // Its words from now on; the menu itself is taken over once the launch is
    // done, see `applicationDidFinishLaunching`.
    menuBarWords.install(find: editMenu)
    about.install(in: NSApp.mainMenu)
    launchPrepared = true
    serveNativeControlIfNeeded()
    super.applicationWillFinishLaunching(notification)
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    // Only now: between the two notifications AppKit adds Emoji & Symbols,
    // Dictation and AutoFill to the menu it knows for «Edit», by its title in
    // the system's language or by an item with AppKit's own action. The nib's
    // title is English, so on a Mac in another language with the actions
    // already ours it knew none and added nothing (task 523).
    editMenu.install(in: NSApp.mainMenu)
    wearRememberedTheme()
    // Ordinarily a no-op by now: the channel was served a notification ago. It
    // stays because it costs nothing and covers the window not being up yet.
    serveNativeControlIfNeeded()
    // The window comes up at every launch, and a launch by hand takes the
    // front with it: a login item that pulled the focus out of whatever the
    // owner was typing in would be the first thing they turned off. The test
    // host keeps it away. The launch event is the one being handled now.
    let environment = ProcessInfo.processInfo.environment
    if AppWindow.showsAtLaunch(environment: environment) {
      if AppWindow.takesTheFrontAtLaunch(
        environment: environment,
        launchEvent: NSAppleEventManager.shared().currentAppleEvent)
      {
        NSApp.activate(ignoringOtherApps: true)
      }
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
    } else {
      mainFlutterWindow?.orderOut(nil)
    }
    // Not in the test host: it ends without a quit, and the `cmux events` it
    // started outlived it, one more on every run of `scripts/check.sh`.
    if !AppWindow.runsUnderTests(environment) {
      focusWatcher.start()
      // A notification rather than `applicationWillTerminate`: whether
      // `FlutterAppDelegate` answers that one is its own business.
      NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.focusWatcher.stop() }
      // Another screen, or this one of another size, has other room for the
      // least size of the window.
      for (name, object) in [
        (NSWindow.didChangeScreenNotification, mainFlutterWindow as Any?),
        (NSApplication.didChangeScreenParametersNotification, nil),
      ] {
        NotificationCenter.default.addObserver(
          self, selector: #selector(windowRoomChanged), name: name, object: object)
      }
    }
    // No call to `super`, for the reason `applicationDidBecomeActive` gives:
    // `FlutterAppDelegate` does not implement this method either, and the call
    // raised «unrecognized selector» at the end of every launch.
  }

  /// The least size of the window as Dart last said it, before the screen
  /// limits it.
  private var leastWindowSize: NSSize?

  @objc private func windowRoomChanged() {
    guard let size = leastWindowSize, let window = mainFlutterWindow,
      let area = window.screen?.visibleFrame
    else { return }
    AppWindow.limitMinimumSize(size, of: window, in: area)
  }

  override func applicationDidBecomeActive(_ notification: Notification) {
    // Which window came forward with the app: with the console's own lines,
    // which Dart writes through `consoleNote`, the journal then says what the
    // owner came back to.
    Self.log.notice(
      "became active, key \(NSApp.keyWindow.map { String(describing: type(of: $0)) } ?? "none", privacy: .public)"
    )
    // A second chance that costs nothing when the first one worked. See
    // `serveNativeControlIfNeeded`.
    serveNativeControlIfNeeded()
    // A banner press that lost its terminal to this very activation.
    if let tty = bannerHandover.becameActive(at: Date()) {
      Self.log.notice("banner press outrun by activation; asking for \(tty, privacy: .public) again")
      _ = activateTerminal(tty)
    }
    // No call to `super`: `FlutterAppDelegate` does not implement this method,
    // and the call raised «unrecognized selector» on every activation.
  }

  override func applicationDidResignActive(_ notification: Notification) {
    Self.log.notice("resigned active")
  }

  /// Cmd-Q and a logout alike. AppKit waits, three
  /// seconds at most, while Dart writes the drafts and lets the consoles'
  /// viewers go, so every conversation carries on in the background. See
  /// `ConsoleQuit`.
  ///
  /// No call to `super`. `FlutterAppDelegate` would hand the question to
  /// Dart's `didRequestAppExit`, which this app does not answer, and its
  /// default answer quits.
  ///
  /// No case asks this of the test host: the window is always asked now, and
  /// its answer would end the suite. `ConsoleQuit`'s cases stand for it.
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // Cmd-Q in the window: asked again once Flutter is done with the key,
    // or the keys stay queued behind it for as long as the quit waits.
    if quitOffTheKey.postpones(
      keyDown: NSApp.currentEvent?.type == .keyDown,
      appleEvent: NSAppleEventManager.shared().currentAppleEvent != nil)
    {
      DispatchQueue.main.async { NSApp.terminate(nil) }
      return .terminateCancel
    }
    // As the quit begins: a launch during the wait for the consoles is the
    // next copy, not a second one. A logout that another application then
    // cancels leaves this copy running without the lock until it quits.
    instance?.release()
    instance = nil
    return quit.shouldTerminate()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Closing a window is not quitting: the Dock icon brings it back, and the
    // helper keeps running either way.
    return false
  }

  /// A click on the Dock icon with the window closed brings it back.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if Self.reopenShows(mainFlutterWindow) {
      toWindow("windowState", ["state": "shown"])
      showWindow()
    }
    return true
  }

  /// Whether a reopen — a click on the Dock icon, or a second copy handing
  /// over — brings [window] back: whenever it is not on screen itself.
  ///
  /// Not AppKit's `hasVisibleWindows`: the consent plaque stands in a corner
  /// of the screen while the window is hidden, it is a window too, and the
  /// Dock — the one way back since the menu bar item went — would then do
  /// nothing at the moment an agent waits for the owner.
  static func reopenShows(_ window: NSWindow?) -> Bool {
    window?.isVisible != true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Brings the window forward on the section asked for: by the «View» menu,
  /// a banner — everything that is not a press inside it.
  private func openSection(asked: [String: String]) {
    showWindow()
    toWindow("openSection", asked)
  }

  /// «File»: ⌘N with no folder, and an item of the recent folders with its
  /// own. The window leads the rest, the folder panel included.
  private func newSession(in folder: String?) {
    showWindow()
    toWindow("newSession", folder.map { ["folder": $0] } ?? [:])
  }

  /// «File → New Terminal», ⌘T: the window opens it in the folder its
  /// centre shows.
  private func newTerminal() {
    showWindow()
    toWindow("newTerminal", [:])
  }

  /// A click on a banner: where a click on its row goes. See
  /// `BannerDestination`.
  private func openFromBanner(_ destination: BannerDestination) {
    Self.log.notice(
      "banner press: tty \(destination.tty ?? "none", privacy: .public), job \(destination.job ?? "none", privacy: .public), session \(destination.session ?? "none", privacy: .public), section \(destination.section ?? "none", privacy: .public), anchor \(destination.anchor ?? "none", privacy: .public), item \(destination.item == nil ? "none" : "some", privacy: .public)"
    )
    destination.open(
      activate: { [self] tty in
        guard activateTerminal(tty) == .activated else { return false }
        bannerHandover.pressed(tty: tty, at: Date())
        return true
      },
      openConsole: { [self] job in openConsole(job) },
      openSession: { [self] session in
        showWindow()
        toWindow("openSession", ["session": session])
      },
      openItem: { [self] item in
        showWindow()
        toWindow("openItem", ["item": item])
      },
      openSection: { [self] section, anchor in
        var asked = ["section": section]
        asked["anchor"] = anchor
        openSection(asked: asked)
      },
      overview: { [weak self] in self?.openSection(asked: ["section": "overview"]) })
  }

  /// A banner of a background job: the window comes forward, and Dart opens
  /// the job in a console in the centre, as a press on its row does.
  private func openConsole(_ job: String) {
    showWindow()
    toWindow("openConsole", ["job": job])
  }

  /// A press that reached one of the consoles by its tty: the window comes
  /// forward with that console in the centre.
  private func showConsole(_ tty: String) {
    showWindow()
    toWindow("showConsole", ["tty": tty])
  }

  /// Asks Dart to write the drafts and let every console's viewer go, and
  /// calls [done] once it has answered — at once when there is no engine to
  /// ask.
  private func beforeQuit(then done: @escaping () -> Void) {
    guard let channel = windowChannel(for: "beforeQuit") else { return done() }
    channel.invokeMethod("beforeQuit", arguments: nil) { _ in done() }
  }

  /// Tells Dart whether the window is in the owner's sight, when that is
  /// not what it was last told. Dart asks for it once as it starts
  /// (`windowInSight` on the native channel): a word sent before it
  /// listens is lost.
  private func tellWindowSight() {
    let shown = ConsentCorner.isShown(mainFlutterWindow)
    guard shown != toldWindowInSight else { return }
    toldWindowInSight = shown
    toWindow("windowInSight", ["shown": shown])
  }

  /// An item of the menu bar the host answers by itself, for the journal of
  /// the owner's actions: `HostMenuItem` in `lib/window/host_words.dart`.
  private func tellMenuPress(_ item: String) {
    toWindow("menuPress", ["item": item])
  }

  private func ownerTerminalChanged(_ tty: String?) {
    toWindow("ownerTerminalChanged", ["tty": tty.map { $0 as Any } ?? NSNull()])
  }

  /// What the host tells the window: its engine is the only one now.
  /// Where Dart keeps the journal of what went wrong: `errorLogPath` in
  /// `lib/app/error_log.dart`, under the same home Dart reads.
  static func errorLogFolder(
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    let home = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
      ?? FileManager.default.homeDirectoryForCurrentUser
    return home.appendingPathComponent("Library/Logs/Saqlume", isDirectory: true)
  }

  /// What saqlume keeps to be quicker, and a removal takes with the data: the
  /// helper's cache, as `LiveHelperDaemon.trackerSnapshotCache` names it, and
  /// the window's own, which WebKit fills. The account's own, whatever home
  /// the environment names.
  static func cacheFolders(
    bundle: String = Bundle.main.bundleIdentifier ?? "com.saqlume.Saqlume"
  ) -> [URL] {
    guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else { return [] }
    return ["com.saqlume.Saqlume.helper", bundle].map {
      caches.appendingPathComponent($0, isDirectory: true)
    }
  }

  /// The name the save panel offers: the app, the word and the moment, so
  /// two saved on one day stand apart.
  static func errorLogName(at moment: Date = Date()) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd-HHmm"
    return "saqlume-log-\(format.string(from: moment)).jsonl.gz"
  }

  /// «Help → Show Log in Finder»: the folder, made if Dart has not yet.
  private static func revealLog() {
    let folder = errorLogFolder()
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSWorkspace.shared.open(folder)
  }

  /// «Help → Save Log…»: the user chooses where, Dart writes the journal
  /// there, and the Finder shows the file, ready to drag into an issue.
  private func saveLog() {
    showWindow()
    let panel = NSSavePanel()
    panel.nameFieldStringValue = Self.errorLogName()
    panel.canCreateDirectories = true
    let answered: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard response == .OK, let target = panel.url else { return }
      self?.writeLog(to: target)
    }
    if let window = mainFlutterWindow {
      panel.beginSheetModal(for: window, completionHandler: answered)
    } else {
      panel.begin(completionHandler: answered)
    }
  }

  private func writeLog(to target: URL) {
    guard
      let messenger = (mainFlutterWindow?.contentViewController as? FlutterViewController)?
        .engine.binaryMessenger
    else {
      HostErrors.shared.record(.nativeControl, "No window engine to save the log.")
      return
    }
    // What the window has not written yet goes before the word to save.
    HostErrors.shared.deliver()
    FlutterMethodChannel(name: HostErrors.channel, binaryMessenger: messenger)
      .invokeMethod("saveLog", arguments: ["path": target.path]) { [weak self] result in
        let failure: String? =
          if let error = result as? FlutterError {
            error.message ?? error.code
          } else if (result as AnyObject) === FlutterMethodNotImplemented {
            "The window keeps no log."
          } else {
            nil
          }
        guard let failure else {
          NSWorkspace.shared.activateFileViewerSelecting([target])
          return
        }
        HostErrors.shared.record(
          .nativeControl, "The log was not saved.",
          fields: [.code: (result as? FlutterError)?.code ?? "not_implemented"], detail: failure)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = self?.viewMenu?.logNotSaved ?? ViewMenuLabels.english.logNotSaved
        alert.informativeText = failure
        if let window = self?.mainFlutterWindow {
          alert.beginSheetModal(for: window)
        } else {
          alert.runModal()
        }
      }
  }

  private func toWindow(_ method: String, _ arguments: Any?) {
    windowChannel(for: method)?.invokeMethod(method, arguments: arguments)
  }

  /// The window's channel, or nothing — said in the journal — when there is
  /// no engine to tell [method] to.
  private func windowChannel(for method: String) -> FlutterMethodChannel? {
    guard
      let messenger = (mainFlutterWindow?.contentViewController as? FlutterViewController)?
        .engine.binaryMessenger
    else {
      HostErrors.shared.record(
        .nativeControl, "No window engine to tell a method to.", fields: [.method: method])
      return nil
    }
    return FlutterMethodChannel(name: "saqlume/window", binaryMessenger: messenger)
  }

  /// Brings the terminal showing this tty forward, and the terminal application
  /// with it. Both are the terminal adapter's now, in one sequence: bringing
  /// cmux forward puts back the surface it had, so the surface has to be asked
  /// for after that rather than before.
  private func activateTerminal(_ tty: String) -> TerminalActivation {
    let outcome = terminals.activate(tty: tty)
    // Written down whatever came of it: a click that did nothing visible is
    // otherwise indistinguishable from a click that never arrived.
    Self.log.info("activateTerminal \(tty, privacy: .public): \(outcome.rawValue, privacy: .public)")
    // The press says where he went, and says it better than any poll: he asked
    // for this session by name. For a terminal with no adapter it is the only
    // thing that ever says it.
    if outcome.arrived { focusWatcher.arrived(at: tty) }
    return outcome
  }

  /// The window says which theme it settled on: written down for the next
  /// launch and worn by the window now.
  private func rememberTheme(_ theme: String) {
    memory.rememberTheme(theme)
    wearRememberedTheme()
  }

  /// Puts the window in the remembered theme.
  ///
  /// The window's own appearance only. What Flutter paints inside it, the
  /// consoles in the centre included, comes from the same memory by its own
  /// road: the engine asks for it over the native control channel before its
  /// first frame.
  private func wearRememberedTheme() {
    let appearance = AppMemory.appearance(for: memory.rememberedTheme)
    mainFlutterWindow?.appearance = appearance
    // The corner's panel too: the plaque in the window's theme.
    consentCorner.panel.appearance = appearance
  }

  /// Takes the lock, or shows the copy that holds it and leaves. The test host
  /// runs beside the owner's app and is never one of the two.
  private func claimTheOnlyCopy() {
    guard !AppWindow.runsUnderTests(ProcessInfo.processInfo.environment) else { return }
    switch SingleInstance.claim() {
    case let .taken(lock):
      instance = lock
    case let .heldBy(holder):
      Self.log.notice(
        "another copy is running, pid \(holder.map(String.init) ?? "unknown", privacy: .public); showing it and leaving"
      )
      if let holder { Self.show(anotherCopy: holder) }
      exit(0)
    case .unavailable:
      HostErrors.shared.record(
        .nativeControl, "No single-instance lock; this copy runs without it.")
    }
  }

  /// Opens the other copy's own bundle, which for a running application is a
  /// reopen: its window comes back even when it was closed, through
  /// `applicationShouldHandleReopen`. Waited for, three seconds at most,
  /// because this copy exits right after.
  private static func show(anotherCopy pid: pid_t) {
    guard let application = NSRunningApplication(processIdentifier: pid),
      let bundle = application.bundleURL
    else { return }
    let opened = DispatchSemaphore(value: 0)
    NSWorkspace.shared.openApplication(at: bundle, configuration: NSWorkspace.OpenConfiguration()) {
      _, error in
      if let error {
        // The system's journal alone: this copy exits right after, and has
        // no window to write its own.
        log.error("showing the other copy failed: \(error.localizedDescription, privacy: .public)")
      }
      opened.signal()
    }
    _ = opened.wait(timeout: .now() + 3)
  }

  private func showWindow() {
    // Before the window is shown rather than after: if launch lost the race,
    // this is the moment the owner is about to need the channel.
    serveNativeControlIfNeeded()
    NSApp.activate(ignoringOtherApps: true)
    mainFlutterWindow?.makeKeyAndOrderFront(nil)
    // At once rather than when the window says so: the plaque is in the
    // window now.
    consentCorner.windowChanged()
  }

  /// Serves the channel if it is not already served, and says so when it cannot.
  ///
  /// This used to be one attempt at launch behind a silent `return`. When the
  /// view controller was not resolvable at that moment the app went on running
  /// and looking ordinary while every native call answered
  /// `MissingPluginException` for the life of the process: the menus kept
  /// their English, the registration buttons did nothing, and the dashboard
  /// showed a helper state it had no way to read. Nothing was logged.
  ///
  /// So: idempotent, tried again at the two moments the window is certainly up,
  /// and loud when it fails. Idempotence is what makes the retries safe —
  /// `setMethodCallHandler` replaces the handler, so rebuilding would drop the
  /// one already serving.
  func serveNativeControlIfNeeded() {
    guard nativeControl == nil else { return }
    guard launchPrepared else {
      HostErrors.shared.record(
        .nativeControl, "The launch has not prepared the window yet; the native channel is not served.")
      return
    }
    guard
      let flutterViewController = mainFlutterWindow?.contentViewController
        as? FlutterViewController
    else {
      HostErrors.shared.record(
        .nativeControl,
        "No Flutter view controller yet; the native channel is not served. It is tried again when the dashboard is shown."
      )
      return
    }

    // Resolved without creating anything: the helper owns this directory, and
    // this side only reads its path and moves the whole of it to the Trash.
    let dataDirectory = FileManager.default
      .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Saqlume", isDirectory: true)
    let socketURL = dataDirectory
      .appendingPathComponent("run", isDirectory: true)
      .appendingPathComponent("helper.sock")

    let accountsOwn = HelperInstallation.isTheAccountsOwn(baseDirectory: dataDirectory)

    let channel = NativeControlChannel(
      helperService: SystemLoginService(
        service: SMAppService.agent(plistName: NativeControlChannel.helperPlistName)),
      mainAppService: SystemLoginService(service: SMAppService.mainApp),
      dataDirectory: dataDirectory,
      logDirectory: Self.errorLogFolder(),
      cacheDirectories: accountsOwn ? Self.cacheFolders() : [],
      runsFromReadOnlyVolume: {
        let volume = try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return volume?.volumeIsReadOnly ?? false
      },
      // The same question the helper asks about its own copies, asked here for
      // the same reason: an application pointed at another home is not the one
      // this account installed, and it must not change what starts at login.
      // `dataDirectory` above follows the environment; `SMAppService` follows
      // nothing, so only this answer covers it.
      servesTheAccountsOwnInstallation: accountsOwn,
      helperSocketExists: { HelperSocket.isAnswering(at: socketURL) },
      moveToTrash: { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
      },
      showLoginItemsSettings: { SMAppService.openSystemSettingsLoginItems() },
      postNotification: { [weak self] notification in self?.notifications.post(notification) },
      withdrawNotification: { [weak self] id in self?.notifications.withdraw(id: id) },
      deliveredNotifications: { [weak self] answer in
        guard let self else { return answer([]) }
        notifications.delivered(answer)
      },
      activateTerminal: { [weak self] tty in self?.activateTerminal(tty) ?? .noTerminal },
      ownerTerminal: { [weak self] in self?.focusWatcher.ownerTerminal },
      madeUpCharts: { [weak self] in self?.memory.showsMadeUpCharts ?? false },
      rememberedTheme: { [weak self] in
        // The window's first question, asked once its journal is open: what
        // went wrong before it listened is told now.
        HostErrors.shared.deliver()
        return self?.memory.rememberedTheme
      },
      rememberTheme: { [weak self] theme in self?.rememberTheme(theme) },
      windowLayout: { [weak self] in self?.memory.windowLayout },
      rememberWindowLayout: { [weak self] layout in self?.memory.rememberWindowLayout(layout) },
      forgetWindow: { [weak self] in self?.memory.forgetWindow() },
      helperWithdrawn: { [memory] in memory.helperWithdrawn },
      markHelperWithdrawn: { [memory] withdrawn in memory.markHelperWithdrawn(withdrawn) },
      terminalOf: { pid in TerminalOwner.controllingTerminal(of: pid) },
      shellChildren: { pid in ShellChildren.names(of: pid) },
      shellFolder: { pid in ShellFolder.path(of: pid) },
      viewerWord: { pid in ViewerCommand.word(of: pid) },
      consoleTerminals: { [consoles] ttys, shown, windowTerminals, windowTtys in
        consoles.remember(
          ttys: ttys, shown: shown, windowTerminals: windowTerminals, windowTtys: windowTtys)
      },
      consoleNote: { line in ConsoleJournal.note(line) },
      setWindowTitle: { [weak self] title in self?.mainFlutterWindow?.title = title },
      setMinimumWindowSize: { [weak self] size in
        guard let self, let window = mainFlutterWindow else { return }
        leastWindowSize = size
        AppWindow.setMinimumSize(size, of: window)
      },
      applyViewMenuLabels: { [weak self] labels in self?.viewMenu?.apply(labels) },
      setAboutLines: { [weak self] lines in self?.about.take(lines) },
      launchMemory: { [weak self] in self?.memory.launchMemory() },
      rememberLaunchMemory: { [weak self] text in self?.memory.rememberLaunchMemory(text) },
      bottomTerminals: { [weak self] in self?.memory.bottomTerminals() },
      rememberBottomTerminals: { [weak self] text in self?.memory.rememberBottomTerminals(text) },
      chooseFolder: { [weak self] hidden, startingAt, done in
        guard let self else { return done(nil) }
        self.folders.choose(hidden: hidden, startingAt: startingAt, done)
      },
      chooseCommandFile: { [weak self] startingAt, done in
        guard let self else { return done(nil) }
        self.folders.chooseAnyFile(startingAt: startingAt, done)
      },
      setRecentFolders: { [weak self] folders in self?.viewMenu?.setRecentFolders(folders) },
      findWindow: { app, title, done in ScreenCapture.findWindow(app: app, title: title, done: done) },
      capturePng: { [weak self] window, scale, done in
        // The plaque in the corner of the screen is Saqlume's own window, and
        // a picture of the screen must not show it.
        let plaque = self?.consentCorner.panel.window.windowNumber
        ScreenCapture.png(
          window: window, scale: scale, excluded: plaque.map { [$0] } ?? [], done: done)
      },
      mayRecordScreen: { CGPreflightScreenCaptureAccess() },
      askForScreenRecording: { ScreenCapture.askForRecording() },
      setConsentPlaque: { [weak self] plaque in self?.consentCorner.take(plaque) },
      setTerminalMenuAvailable: { [weak self] available in
        self?.viewMenu?.setTerminalAvailable(available)
      },
      setMenuKeys: { [weak self] keys in self?.viewMenu?.setKeys(keys) },
      setSignMotionMenu: { [weak self] on in self?.viewMenu?.setSignsMove(on) },
      // The menu's tick and the Dock icon follow the one word.
      setSignStyleMenu: { [weak self] style in
        self?.viewMenu?.setSignStyle(style)
        DockIcon.apply(style)
      },
      setFolderMenu: { [weak self] editor, finder in
        self?.viewMenu?.setFolderItems(editor: editor, finder: finder)
      },
      setChangesMenu: { [weak self] available in
        self?.viewMenu?.setChanges(available: available)
      },
      setMenuPanels: { [weak self] panels in self?.viewMenu?.setPanels(panels) },
      setTrackerMenu: { [weak self] title in self?.viewMenu?.setTracker(title: title) },
      applyMenuBarWords: { [weak self] words in self?.menuBarWords.apply(words) },
      windowInSight: { [weak self] in ConsentCorner.isShown(self?.mainFlutterWindow) },
      quit: { [weak self] asked in
        if asked { self?.quit.askNothing() }
        NSApp.terminate(nil)
      })
    nativeControl = channel

    FlutterMethodChannel(
      name: NativeControlChannel.name,
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { call, result in
      channel.handle(call, result: result)
    }
  }
}
