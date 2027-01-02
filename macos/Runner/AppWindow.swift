import Cocoa
import FlutterMacOS
import os

/// What the app writes down between launches for its window: the theme it
/// was last in, the made-up day, how the owner laid it out, and what they
/// launched from it.
///
/// One place for the four, because «Remove local data» has to know which of
/// them it takes. The keys of the theme and of the made-up day are the
/// panel's, and stay so: renamed, the first launch of the one-window build
/// would open in the machine's theme rather than the owner's.
final class AppMemory {
  static let themeKey = "compactPanelTheme"
  static let madeUpChartsKey = "compactMadeUpCharts"
  static let windowLayoutKey = "windowLayout"
  static let launchMemoryKey = "launchMemory"
  static let bottomTerminalsKey = "bottomTerminals"
  static let helperWithdrawnKey = "helperWithdrawn"

  /// Where AppKit writes the window's frame down, under
  /// `NSWindow Frame <name>` in the same defaults.
  static let frameName = "SaqlumeWindow"

  private let defaults: UserDefaults
  private let keepsLayout: Bool

  /// [keepsLayout] false reads no layout and writes or removes none, the
  /// frame included. See `AppWindow.keepsLayout`.
  init(defaults: UserDefaults = .standard, keepsLayout: Bool = true) {
    self.defaults = defaults
    self.keepsLayout = keepsLayout
  }

  /// What the window was in when it last said, spelled as Dart spells it
  /// (`system`, `light`, `dark`), and nothing before it has ever said.
  var rememberedTheme: String? { defaults.string(forKey: Self.themeKey) }

  func rememberTheme(_ theme: String) {
    defaults.set(theme, forKey: Self.themeKey)
  }

  /// The made-up day, read at launch. Nothing in the app writes it: whoever
  /// wants it says so with
  /// `defaults write com.saqlume.Saqlume compactMadeUpCharts -bool true`.
  var showsMadeUpCharts: Bool { defaults.bool(forKey: Self.madeUpChartsKey) }

  /// The layout as the window wrote it: its own text, which this side keeps
  /// and never reads. See `lib/window/window_layout.dart`.
  var windowLayout: String? {
    keepsLayout ? defaults.string(forKey: Self.windowLayoutKey) : nil
  }

  func rememberWindowLayout(_ layout: String) {
    guard keepsLayout else { return }
    defaults.set(layout, forKey: Self.windowLayoutKey)
  }

  /// The logins and the launches as the window wrote them, kept like the
  /// layout and under the same rule: the test host reads and writes none.
  /// See `lib/launch/launch_memory.dart`.
  func launchMemory() -> String? {
    keepsLayout ? defaults.string(forKey: Self.launchMemoryKey) : nil
  }

  func rememberLaunchMemory(_ memory: String) {
    guard keepsLayout else { return }
    defaults.set(memory, forKey: Self.launchMemoryKey)
  }

  /// How each agent's bottom terminal was left, as the window wrote it, under
  /// the same rule. See `lib/console/bottom_memory.dart`.
  func bottomTerminals() -> String? {
    keepsLayout ? defaults.string(forKey: Self.bottomTerminalsKey) : nil
  }

  func rememberBottomTerminals(_ memory: String) {
    guard keepsLayout else { return }
    defaults.set(memory, forKey: Self.bottomTerminalsKey)
  }

  /// The window's own memory — its layout, its frame, its launches and its
  /// bottom terminals — for «Remove local data». The theme and the made-up
  /// day are not the window's and stay, as they did before there was a
  /// window to forget.
  func forgetWindow() {
    guard keepsLayout else { return }
    defaults.removeObject(forKey: Self.windowLayoutKey)
    defaults.removeObject(forKey: "NSWindow Frame \(Self.frameName)")
    defaults.removeObject(forKey: Self.launchMemoryKey)
    defaults.removeObject(forKey: Self.bottomTerminalsKey)
  }

  /// Whether the owner took the helper off with «Unregister helper» and has
  /// not registered it since (task 430). Not the window's shape: it is kept
  /// whatever [keepsLayout] says, and goes with every registration, with
  /// the removal and with the data.
  var helperWithdrawn: Bool { defaults.bool(forKey: Self.helperWithdrawnKey) }

  func markHelperWithdrawn(_ withdrawn: Bool) {
    if withdrawn {
      defaults.set(true, forKey: Self.helperWithdrawnKey)
    } else {
      defaults.removeObject(forKey: Self.helperWithdrawnKey)
    }
  }

  /// The system appearance a theme asks for, and nothing for the theme that
  /// means «whatever the machine is in».
  static func appearance(for theme: String?) -> NSAppearance? {
    switch theme {
    case "dark": NSAppearance(named: .darkAqua)
    case "light": NSAppearance(named: .aqua)
    default: nil
    }
  }
}

/// An item of «View → Panels»: a tab of the app by its name alone, or a panel
/// the owner made, with its title and the name of its SF Symbol (task 663).
struct MenuPanel: Equatable {
  var id: String
  var title: String?
  var symbol: String?
}

/// The words of the «View» menu, from Dart: the side that knows the owner's
/// language says them, and says them again when it changes. All or none:
/// translated words beside an English one read as a bug.
struct ViewMenuLabels: Equatable {
  let overview: String
  let alerts: String
  /// The right panel's first tab, on ⌃⌘H, in the word of its button.
  var health: String
  /// The app menu's «Settings…», the item ⌘, stands on.
  let preferences: String
  /// The app menu's ⌘Q.
  let quit: String
  /// The «File» menu, which the nib does not have, and its two items: ⌘N,
  /// and the one the recent folders stand under.
  let file: String
  let newSession: String
  let newSessionInFolder: String
  /// The bottom terminal of the console in the centre, on ⌘J.
  let terminal: String
  /// «View»'s item on ⌘Y that shows History's tab over the console in the
  /// centre, and the console's from it: English when a Dart of before it
  /// says the rest.
  var history = "Conversation"
  /// «File»'s item on ⌘T, a terminal with no agent: English when a Dart of
  /// before it says the rest.
  var newTerminal = "New Terminal"
  /// «View»'s item that stills and starts the signs, the same way.
  var animation = "Animation"
  /// «View»'s item whose submenu chooses the signs' drawings, and its two
  /// items, the same way.
  var signs = "Signs"
  var robots = "Robots"
  var cups = "Cups"
  /// «File»'s items on ⌘O and ⌥⌘R for the session or the project in the
  /// centre: its folder in a code editor and in the Finder.
  var openInEditor = "Open in Code Editor"
  var revealInFinder = "Show in Finder"
  /// The right panel's other tabs, on ⌃⌘E, ⌃⌘G and ⌃⌘T, in the words of
  /// their buttons, the same way. The Explorer's stands first, as its button
  /// does.
  var explorer = "Explorer"
  var source = "Source Control"
  var tracker = "Tracker"
  /// The tab of the project's routines, on ⌃⌘S (task 522).
  var routines = "Routines"
  /// The tab of the project's queues, on ⌃⌘U (task 544).
  var queues = "Queues"
  /// The tab of the changes the centre shows, on ⌃⌘C: its item stays, and is
  /// unavailable while the centre shows none.
  var changesTab = "Changes"
  /// «View»'s item whose submenu holds the right panel's tabs, the owner's
  /// word of 2026-11-02, the same way.
  var panels = "Panels"
  /// The «Tools» menu after «View», the owner's word of 2026-11-09
  /// «отдельное меню "Инструменты"», and its item that runs the bundle's
  /// script of the versions of Claude Code and Codex, the same way.
  var tools = "Tools"
  var agentVersions = "Claude and Codex Versions…"
  /// «Tools»'s item that deletes the tracker of the project the window
  /// shows, as it reads while no project with a tracker is shown; the
  /// window names the project in it otherwise ([ViewMenu.setTracker]). Out
  /// of the backlog's ⋯ by the owner's word of task 125, «"Удалить трекер",
  /// кажется, надо куда-то убрать в другое место».
  var removeTracker = "Delete Tracker…"
  /// «Help»'s items for the journal of what went wrong, the same way: one
  /// saves it where the user chooses, to send with an issue, the other shows
  /// its folder in the Finder.
  var saveLog = "Save Log…"
  var revealLog = "Show Log in Finder"
  /// The alert's words when the journal could not be written where chosen.
  var logNotSaved = "The log was not saved"

  /// What the menu says before Dart has said anything.
  static let english = ViewMenuLabels(
    overview: "Overview", alerts: "Alerts",
    health: "Health", preferences: "Settings…",
    quit: "Quit saqlume", file: "File", newSession: "New Session…",
    newSessionInFolder: "New Session in Folder", terminal: "Terminal")
}

/// What the signs of the sessions are drawn as. The raw values are the words
/// the window and the host say to each other.
enum SignStyle: String {
  case robots, cups
}

/// The app's one window: the nib's, dressed here.
///
/// Until 2026-10 there were two — a floating panel on an engine of its own
/// and the dashboard — because macOS gave one engine one view. One window of
/// three areas needs one engine, so the panel's window, its level, its edge
/// buttons and its second engine are gone, and this is what is left of them:
/// how the nib's window is dressed and how wide it must stay. See
/// `docs/records/2026-10-16-saqlume-becomes-one-window-design.md`.
enum AppWindow {
  /// What the window opens at when nothing is written down: room for the
  /// three areas at their own widths, on a laptop's screen.
  static let firstSize = NSSize(width: 1200, height: 760)

  /// Every area at its minimum — 220, 480 and 260, with two dividers of four
  /// — until Dart says what is folded. See `WindowLayout.minimumWindowWidth`.
  static let defaultMinimumWidth: CGFloat = 968
  static let minimumHeight: CGFloat = 480

  static func runsUnderTests(_ environment: [String: String]) -> Bool {
    environment["XCTestConfigurationFilePath"] != nil
  }

  /// The owner's app is an ordinary one: in the Dock and in Cmd-Tab. Said at
  /// launch rather than by taking `LSUIElement` out of the bundle, because the
  /// host of the native cases is this same bundle: as an ordinary app it took
  /// the Dock and put a window over the owner's work on every run of
  /// `scripts/check.sh`.
  static func activationPolicy(environment: [String: String]) -> NSApplication.ActivationPolicy {
    runsUnderTests(environment) ? .accessory : .regular
  }

  static func showsAtLaunch(environment: [String: String]) -> Bool {
    !runsUnderTests(environment)
  }

  /// The variable an agent sets to relaunch the window without taking the
  /// owner's focus: `open -g` does not reach the app, whose launch event is
  /// the same either way.
  static let quietLaunchVariable = "SAQLUME_QUIET_LAUNCH"

  /// Whether the launch takes the front. A launch by hand does, as any app's
  /// launch from the Dock or the Finder does: `LSUIElement`, kept for the test
  /// host, stops Launch Services from doing it. A login item does not: it
  /// would pull the focus out of whatever the owner was typing in. Neither
  /// does an agent's relaunch that says so, nor the test host.
  static func takesTheFrontAtLaunch(
    environment: [String: String], launchEvent: NSAppleEventDescriptor?
  ) -> Bool {
    guard showsAtLaunch(environment: environment),
      environment[quietLaunchVariable] == nil
    else { return false }
    let launchedAtLogin =
      launchEvent?.eventID == AEEventID(kAEOpenApplication)
      && launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        == OSType(keyAELaunchedAsLogInItem)
    return !launchedAtLogin
  }

  /// Whether the window's layout is read and written. Not in the test host:
  /// it is this same app, in the owner's defaults, and the layout names the
  /// console in the centre — read there, it would start a viewer of the
  /// owner's conversation in a process the suite then ends; written there, it
  /// would be what the owner's next launch opens on.
  static func keepsLayout(environment: [String: String]) -> Bool {
    !runsUnderTests(environment)
  }

  /// Dresses the window before it is first shown.
  ///
  /// The title bar is the standard one, and the content starts below it: it is
  /// what the window is dragged by, and its title names what the centre shows.
  /// Nothing of the app's own stands in it: the right panel's tabs are the
  /// column of buttons at the window's edge.
  static func dress(
    _ window: NSWindow, theme: String?, frameName: String? = AppMemory.frameName
  ) {
    window.titleVisibility = .visible
    // The name alone until the window first says what the centre shows.
    window.title = AboutPanel.name
    // In the owner's theme from the first frame: until the first snapshot
    // the content paints from the same memory, on its side.
    window.appearance = AppMemory.appearance(for: theme)
    // Closing is hiding: the Dock brings it back, and
    // rebuilding the engine behind it for that would be waste.
    window.isReleasedWhenClosed = false
    // One window, and no tabs: there is no second window for a tab to hold.
    window.tabbingMode = .disallowed
    // Without a name nothing is restored or written down: the test host shares
    // the owner's defaults, and a frame it planted there would be theirs.
    var remembered = false
    if let frameName {
      window.setFrameAutosaveName(frameName)
      // Whether there was anything to restore, asked of the part that restores
      // it: a defaults key read by name came back empty on a launch that
      // followed a kill by two seconds, and the panel jumped to its corner.
      remembered = window.setFrameUsingName(frameName)
    }
    if let area = (window.screen ?? NSScreen.main)?.visibleFrame,
      let opening = openingFrame(hasRememberedFrame: remembered, in: area)
    {
      window.setFrame(opening, display: false)
    }
    // After the restore: a minimum set before it would widen the frame
    // AppKit hands back.
    window.contentMinSize = NSSize(width: defaultMinimumWidth, height: minimumHeight)
    // No widening here: a frame narrower than the widest minimum is the
    // owner's when a side is folded, and Dart says the real minimum through
    // `setMinimumSize`.
  }

  /// Where the window opens the first time: the middle of the screen, at
  /// [firstSize] or the screen, whichever is smaller. Nothing once a frame has
  /// been written down — the owner's own arrangement outlives every launch.
  /// The corner lands on a whole point, as AppKit puts it anyway: a screen of
  /// an odd width, the built-in one at its default scale, would otherwise
  /// centre it on a half.
  static func openingFrame(hasRememberedFrame: Bool, in area: NSRect) -> NSRect? {
    guard !hasRememberedFrame else { return nil }
    let width = min(firstSize.width, area.width)
    let height = min(firstSize.height, area.height)
    return NSRect(
      x: (area.midX - width / 2).rounded(.down), y: (area.midY - height / 2).rounded(.down),
      width: width, height: height)
  }

  /// The frame a window needs to be at least [width] wide in [area]: grown
  /// to the right, moved left when that leaves the screen, never wider than
  /// the screen. Nothing when it is wide enough.
  static func widened(_ frame: NSRect, toAtLeast width: CGFloat, in area: NSRect) -> NSRect? {
    guard frame.width < width else { return nil }
    var next = frame
    next.size.width = min(width, area.width)
    if next.maxX > area.maxX { next.origin.x = max(area.minX, area.maxX - next.width) }
    return next
  }

  /// [widened] for the height: grown downwards, the title bar where it is,
  /// moved up when that leaves the screen, never taller than the screen.
  static func heightened(_ frame: NSRect, toAtLeast height: CGFloat, in area: NSRect) -> NSRect? {
    guard frame.height < height else { return nil }
    var next = frame
    next.size.height = min(height, area.height)
    next.origin.y = max(area.minY, frame.maxY - next.height)
    return next
  }

  /// Dart says how small the window may be whenever a side folds or unfolds
  /// and when the owner's least sizes change. A window already smaller grows
  /// at once, or the centre would draw under its minimum until the owner
  /// touched the edge.
  static func setMinimumSize(_ size: NSSize, of window: NSWindow) {
    guard let area = (window.screen ?? NSScreen.main)?.visibleFrame else {
      window.contentMinSize = size
      return
    }
    limitMinimumSize(size, of: window, in: area)
    let height = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).height
    var next = window.frame
    if let wider = widened(next, toAtLeast: size.width, in: area) { next = wider }
    if let taller = heightened(next, toAtLeast: height, in: area) { next = taller }
    if next != window.frame { window.setFrame(next, display: true) }
  }

  /// The least content of [window] is [size], but no more than fits [area]:
  /// the owner's least widths together may be wider than the screen, and the
  /// window could not be made to fit it then. Asked again when the window
  /// comes to another screen; the frame is left alone, the owner may be
  /// dragging it.
  static func limitMinimumSize(_ size: NSSize, of window: NSWindow, in area: NSRect) {
    let room = window.contentRect(forFrameRect: area).size
    window.contentMinSize = NSSize(
      width: min(size.width, room.width), height: min(size.height, room.height))
  }

  /// Tells the window where the pointer is even while the owner works in
  /// another app. A Flutter view reports hovering only inside the key window
  /// by default, and the window is read beside the terminal the owner is
  /// typing in: the held row order and the cards worked only after a click.
  static func trackPointerWhereverTheOwnerIsWorking(_ view: any MouseTrackingView) {
    view.mouseTrackingMode = .always
  }
}

/// A shortcut of the menu bar as the window says it: ⌘ with a letter, a digit
/// or «f1» to «f12», and what else is held.
struct MenuKeys: Equatable {
  let equivalent: String
  let mask: NSEvent.ModifierFlags

  /// Nil for words this build does not know.
  init?(_ said: [String: Any]) {
    guard let key = said["key"] as? String, let control = said["control"] as? Bool,
      let option = said["option"] as? Bool, let shift = said["shift"] as? Bool
    else { return nil }
    if key.count == 1, let one = key.unicodeScalars.first, one.isASCII,
      CharacterSet.lowercaseLetters.union(.decimalDigits).contains(one)
    {
      equivalent = key
    } else if key.hasPrefix("f"), let number = Int(key.dropFirst()), (1...12).contains(number),
      let function = Unicode.Scalar(NSF1FunctionKey + number - 1)
    {
      equivalent = String(function)
    } else {
      return nil
    }
    var mask: NSEvent.ModifierFlags = .command
    if control { mask.insert(.control) }
    if option { mask.insert(.option) }
    if shift { mask.insert(.shift) }
    self.mask = mask
  }

  /// What [item] is on; nil for none.
  init?(of item: NSMenuItem) {
    guard !item.keyEquivalent.isEmpty else { return nil }
    equivalent = item.keyEquivalent
    mask = item.keyEquivalentModifierMask
  }
}

/// The «View» menu of the app's menu bar: the three pages of the centre, the
/// right panel's tabs and the bottom terminal, at the top of the menu the nib
/// already has, and ⌘, in the
/// app menu, which the nib draws and nothing answers. And «File» after the
/// app menu, with ⌘N for a new session, ⌘T for a terminal with no agent and
/// the folders the recent sessions started in: the nib has no «File» at all.
///
/// The keys are here rather than in Flutter: a menu item's key equivalent
/// reaches the app whatever has the focus inside the window, and the menu
/// shows the owner which keys there are.
final class ViewMenu: NSObject, NSMenuItemValidation {
  private let onOpenSection: (String) -> Void
  private let onToggleTab: (String) -> Void
  private let onToggleTerminal: () -> Void
  private let onToggleHistory: () -> Void
  private let onNewSession: (String?) -> Void
  private let onNewTerminal: () -> Void
  private let onToggleAnimation: () -> Void
  private let onChooseSigns: (SignStyle) -> Void
  private let onOpenInEditor: () -> Void
  private let onRevealFolder: () -> Void
  private let onAgentVersions: (String) -> Void
  private let onRemoveTracker: () -> Void
  /// The title the window last gave «Delete Tracker…», naming its project:
  /// none while it shows no project with a tracker.
  private var trackerTitle: String?
  private let onSaveLog: () -> Void
  private let onRevealLog: () -> Void
  /// The alert's words when the journal could not be saved, as Dart last
  /// said them.
  private(set) var logNotSaved = ViewMenuLabels.english.logNotSaved
  /// The bundle's script of the versions of Claude Code and Codex: without
  /// it «Tools»'s item is unavailable.
  private let agentVersionsScript: String?
  /// Whether the centre shows a console with a job, as the window last said:
  /// over a page or a launch ⌘J has nothing to open.
  private var terminalAvailable = false
  /// Whether the centre shows the changes of a task or a session, as the
  /// window last said: their tab is there only then.
  private var changesAvailable = false
  private(set) var items: [NSMenuItem] = []
  /// The submenu of «Panels» (the owner's word of 2026-11-02, «давай выделим
  /// отдельный раздел Панели», a submenu by his pick) and its items: the
  /// right panel's tabs in the order of their buttons, [tabs].
  private let panelsMenu = NSMenu(title: ViewMenuLabels.english.panels)
  private(set) var panelItems: [NSMenuItem] = []
  /// The items of the panels the owner made (task 663), by their ids.
  private var ownPanelItems: [String: NSMenuItem] = [:]
  /// The submenu of «Signs»: the tick moves when the window says which it
  /// draws, robots until then.
  private let signsMenu = NSMenu(title: ViewMenuLabels.english.signs)
  private weak var preferences: NSMenuItem?
  private weak var quit: NSMenuItem?
  /// «File» in the menu bar: «New Session…» on ⌘N, «New Session in Folder»
  /// with the recent folders under it, then «New Terminal» on ⌘T.
  let file = NSMenuItem(title: ViewMenuLabels.english.file, action: nil, keyEquivalent: "")
  private let newSession = NSMenuItem(
    title: ViewMenuLabels.english.newSession, action: nil, keyEquivalent: "n")
  private let newTerminal = NSMenuItem(
    title: ViewMenuLabels.english.newTerminal, action: nil, keyEquivalent: "t")
  private let inFolder = NSMenuItem(
    title: ViewMenuLabels.english.newSessionInFolder, action: nil, keyEquivalent: "")
  /// The folder of what the centre shows, on ⌘O in a code editor
  /// and on ⌥⌘R in the Finder: available as the window says. A console
  /// with the keys reveals its folder itself; ⌥⌘R reaches this item from
  /// anywhere else in the window.
  private let openInEditor = NSMenuItem(
    title: ViewMenuLabels.english.openInEditor, action: nil, keyEquivalent: "o")
  private let revealInFinder = NSMenuItem(
    title: ViewMenuLabels.english.revealInFinder, action: nil, keyEquivalent: "r")
  /// «Tools» in the menu bar, after «View»: what runs in a terminal of the
  /// window. Its one item so far opens a terminal at home with the bundle's
  /// script of the versions of Claude Code and Codex, which asks its own
  /// questions there (the owner's word of 2026-11-09).
  let tools = NSMenuItem(title: ViewMenuLabels.english.tools, action: nil, keyEquivalent: "")
  let agentVersions = NSMenuItem(
    title: ViewMenuLabels.english.agentVersions, action: nil, keyEquivalent: "")
  let removeTracker = NSMenuItem(
    title: ViewMenuLabels.english.removeTracker, action: nil, keyEquivalent: "")
  private var removeTrackerLabel = ViewMenuLabels.english.removeTracker
  /// «Help»'s items for the journal of what went wrong, under the system's
  /// search: the journal a user sends with an issue (the owner's word of
  /// 2026-11-14 «я хочу, чтобы при ошибке они могли прислать журнал
  /// логирования»).
  let saveLog = NSMenuItem(
    title: ViewMenuLabels.english.saveLog, action: nil, keyEquivalent: "")
  let revealLog = NSMenuItem(
    title: ViewMenuLabels.english.revealLog, action: nil, keyEquivalent: "")

  /// [onNewSession] is given nothing for ⌘N and the folder of an item of the
  /// submenu: what follows is the window's.
  init(
    onOpenSection: @escaping (String) -> Void, onToggleTab: @escaping (String) -> Void,
    onToggleTerminal: @escaping () -> Void = {},
    onToggleHistory: @escaping () -> Void = {},
    onNewSession: @escaping (String?) -> Void = { _ in },
    onNewTerminal: @escaping () -> Void = {},
    onToggleAnimation: @escaping () -> Void = {},
    onChooseSigns: @escaping (SignStyle) -> Void = { _ in },
    onOpenInEditor: @escaping () -> Void = {},
    onRevealFolder: @escaping () -> Void = {},
    onAgentVersions: @escaping (String) -> Void = { _ in },
    onRemoveTracker: @escaping () -> Void = {},
    onSaveLog: @escaping () -> Void = {},
    onRevealLog: @escaping () -> Void = {},
    agentVersionsScript: String? = Bundle.main.path(
      forResource: "agent-versions", ofType: "sh")
  ) {
    self.onOpenSection = onOpenSection
    self.onToggleTab = onToggleTab
    self.onToggleTerminal = onToggleTerminal
    self.onToggleHistory = onToggleHistory
    self.onNewSession = onNewSession
    self.onNewTerminal = onNewTerminal
    self.onToggleAnimation = onToggleAnimation
    self.onChooseSigns = onChooseSigns
    self.onOpenInEditor = onOpenInEditor
    self.onRevealFolder = onRevealFolder
    self.onAgentVersions = onAgentVersions
    self.onRemoveTracker = onRemoveTracker
    self.onSaveLog = onSaveLog
    self.onRevealLog = onRevealLog
    self.agentVersionsScript = agentVersionsScript
    super.init()
    items = [
      // The centre's pages on ⌘1 and ⌘2 in the menu's order, as Finder and
      // Xcode number their views (the owner's word of 2026-10-28).
      item(ViewMenuLabels.english.overview, #selector(openOverview), key: "1"),
      item(ViewMenuLabels.english.alerts, #selector(openAlerts), key: "2"),
      NSMenuItem(title: ViewMenuLabels.english.panels, action: nil, keyEquivalent: ""),
      item(ViewMenuLabels.english.terminal, #selector(toggleTerminal), key: "j"),
      // History's tab and back: «беседу сделать отдельной вкладкой наравне
      // с Консолью» (the owner's task 74, 2026-12-03). ⌥⌘Y showed and put
      // away its drawer under the console beside it, and ⌘Y turned that
      // between there and over the whole console, till «убери Беседу
      // из Консоли» (the owner, 2026-12-04).
      item(ViewMenuLabels.english.history, #selector(toggleHistory), key: "y"),
      item(ViewMenuLabels.english.animation, #selector(toggleAnimation)),
      NSMenuItem(title: ViewMenuLabels.english.signs, action: nil, keyEquivalent: ""),
    ]
    panelItems = zip(Self.tabs, Self.tabWords(.english)).map { tab, title in
      let made = item(title, #selector(toggleTab(_:)), key: tab.key, mask: Self.tabMask)
      made.representedObject = tab.name
      made.image = Self.symbol(tab.sign)
      panelsMenu.addItem(made)
      return made
    }
    items[Self.panelsIndex].submenu = panelsMenu
    signsMenu.autoenablesItems = false
    for (style, title) in [
      (SignStyle.robots, ViewMenuLabels.english.robots), (.cups, ViewMenuLabels.english.cups),
    ] {
      let choice = item(title, #selector(chooseSigns(_:)))
      choice.representedObject = style.rawValue
      signsMenu.addItem(choice)
    }
    signsMenu.items[0].state = .on
    signsMenu.items[0].image = Self.sign(.robot)
    signsMenu.items[1].image = Self.sign(.cup)
    items[Self.signsIndex].submenu = signsMenu
    // A sign beside the words of every item of ours, as macOS 26 gives the
    // nib's own: the owner's «добавь значки в системное меню к надписям» of
    // 2026-10-29. «Signs» wears the one chosen.
    for (item, image) in zip(
      items.prefix(Self.signsIndex),
      [
        Self.symbol("square.grid.2x2"), Self.symbol("exclamationmark.triangle"),
        Self.symbol("rectangle.split.3x1"),
        Self.symbol("rectangle.bottomthird.inset.filled"),
        Self.symbol("clock.arrow.circlepath"), Self.symbol("sparkles"),
      ])
    {
      item.image = image
    }
    items[Self.signsIndex].image = Self.sign(.robot)
    for (item, name) in [
      (newSession, "plus.bubble"), (inFolder, "folder.badge.plus"),
      (newTerminal, "apple.terminal"), (openInEditor, "chevron.left.forwardslash.chevron.right"),
      (revealInFinder, "folder"), (agentVersions, "shippingbox"), (removeTracker, "trash"),
      (saveLog, "square.and.arrow.down"), (revealLog, "doc.text.magnifyingglass"),
    ] {
      item.image = Self.symbol(name)
    }
    // The signs move until the window says they stand still.
    animation.state = .on
    // Hidden, not taken out: the window keeps its signs still, since a step of
    // one redraws the whole window on macOS, and the item comes back the day
    // Flutter repaints a part there. The owner's word of 2026-11-21: «просто
    // отключи анимацию и убери из меню. код на будущее оставь».
    animation.isHidden = true
    newSession.action = #selector(openNewSession)
    newSession.keyEquivalentModifierMask = .command
    newSession.target = self
    newTerminal.action = #selector(openNewTerminal)
    newTerminal.keyEquivalentModifierMask = .command
    newTerminal.target = self
    openInEditor.action = #selector(openFolderInEditor)
    openInEditor.keyEquivalentModifierMask = .command
    openInEditor.target = self
    openInEditor.isEnabled = false
    revealInFinder.action = #selector(revealFolder)
    revealInFinder.keyEquivalentModifierMask = [.option, .command]
    revealInFinder.target = self
    revealInFinder.isEnabled = false
    inFolder.submenu = NSMenu(title: ViewMenuLabels.english.newSessionInFolder)
    inFolder.isEnabled = false
    file.submenu = NSMenu(title: ViewMenuLabels.english.file)
    // AppKit would enable an item with a submenu whatever the submenu holds:
    // the item is unavailable while the window has named no folder.
    file.submenu?.autoenablesItems = false
    // The two ways to a session together, the terminal after them: between
    // them it split the pair (the owner's word of 2026-10-22).
    file.submenu?.addItem(newSession)
    file.submenu?.addItem(inFolder)
    file.submenu?.addItem(newTerminal)
    file.submenu?.addItem(.separator())
    file.submenu?.addItem(openInEditor)
    file.submenu?.addItem(revealInFinder)
    agentVersions.action = #selector(openAgentVersions)
    agentVersions.target = self
    tools.submenu = NSMenu(title: ViewMenuLabels.english.tools)
    tools.submenu?.autoenablesItems = false
    tools.submenu?.addItem(agentVersions)
    agentVersions.isEnabled = agentVersionsScript != nil
    removeTracker.action = #selector(removeTheTracker)
    removeTracker.target = self
    removeTracker.isEnabled = false
    tools.submenu?.addItem(.separator())
    tools.submenu?.addItem(removeTracker)
    saveLog.action = #selector(saveTheLog)
    saveLog.target = self
    revealLog.action = #selector(revealTheLog)
    revealLog.target = self
  }

  /// «Delete Tracker…» under [title], which names the project the window
  /// shows, or unavailable under its plain words when [title] is none: said
  /// by the window on a change.
  func setTracker(title: String?) {
    trackerTitle = title
    removeTracker.title = title ?? removeTrackerLabel
    removeTracker.isEnabled = title != nil
  }

  /// Whether the conversation in the console has a folder to open in a code
  /// editor, and one to show in the Finder: said by the window on a change.
  func setFolderItems(editor: Bool, finder: Bool) {
    openInEditor.isEnabled = editor
    revealInFinder.isEnabled = finder
  }

  /// The folders the window's recent launches started in, newest first, each
  /// under the title the window gives it: its name, or its path from `~`
  /// where two share a name. An empty list leaves the item in its place and
  /// unavailable.
  func setRecentFolders(_ folders: [(path: String, title: String)]) {
    let menu = inFolder.submenu ?? NSMenu(title: inFolder.title)
    menu.removeAllItems()
    for folder in folders {
      let item = NSMenuItem(
        title: folder.title, action: #selector(openRecent(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = folder.path
      menu.addItem(item)
    }
    inFolder.submenu = menu
    inFolder.isEnabled = !folders.isEmpty
  }

  /// The items under shortcuts the owner may change, by the names of their
  /// settings (task 564). The keys they are made with are the defaults, till
  /// the window says what is in force.
  private var keyed: [(name: String, item: NSMenuItem)] {
    [
      ("new_session", newSession), ("new_terminal", newTerminal),
      ("open_in_editor", openInEditor), ("reveal_folder", revealInFinder),
      ("overview", items[0]), ("alerts", items[1]),
      ("terminal", items[Self.panelsIndex + 1]), ("history", items[Self.panelsIndex + 2]),
    ] + zip(Self.tabs, panelItems).map { ("tab_\($0.name)", $1) }
  }

  /// The shortcuts in force, nil for an item without one. The ones that
  /// change are all taken off first: two items that swap theirs would hold
  /// one shortcut between them for a moment, and AppKit drops the second's.
  func setKeys(_ keys: [String: MenuKeys?]) {
    let changed = keyed.compactMap { name, item -> (NSMenuItem, MenuKeys?)? in
      guard let asked = keys["keys.\(name)"], asked != MenuKeys(of: item) else { return nil }
      return (item, asked)
    }
    for (item, _) in changed { item.keyEquivalent = "" }
    for case let (item, asked?) in changed {
      item.keyEquivalent = asked.equivalent
      item.keyEquivalentModifierMask = asked.mask
    }
  }

  /// The right panel's tabs, in the order of their buttons: the name the
  /// window knows each by, its letter under [tabMask] and its sign. A
  /// letter to remember each by — H for Health, E for Explorer, G for git,
  /// T for the Tracker, S for the routines, «сценарии» (task 522), U for the
  /// queues (task 544), ⌃⌘Q being the lock of the screen — the owner's word
  /// of 2026-11-06 «клавиши надо поменять. думаю, сделать буквенные, чтобы
  /// было легко запомнить», and of
  /// 2026-11-07 «ставь клавиши как рекомендуешь»; C for the changes the
  /// centre shows (task 483). The signs are those of the buttons, as near as
  /// SF Symbols come. Health stands first, the owner's task 29 of 2026-11-30.
  static let tabs: [(name: String, key: String, sign: String)] = [
    ("health", "h", "waveform.path.ecg.rectangle"),
    ("explorer", "e", "folder"),
    ("source", "g", "arrow.triangle.branch"),
    ("tracker", "t", "checklist"),
    ("routines", "s", "play.circle"),
    ("queues", "u", "list.number"),
    ("changes", "c", "plus.forwardslash.minus"),
  ]

  /// What the tabs' letters are under: ⌃⌘, not ⌘ alone, «опасно делать
  /// с одним Cmd, можно случайно нажать Cmd-Q, Cmd-W» (the owner,
  /// 2026-11-06). No other item of the bar holds these.
  static let tabMask: NSEvent.ModifierFlags = [.control, .command]

  /// The words of [tabs], in their order.
  private static func tabWords(_ labels: ViewMenuLabels) -> [String] {
    [
      labels.health, labels.explorer, labels.source, labels.tracker, labels.routines,
      labels.queues, labels.changesTab,
    ]
  }

  /// A key of the menu is under ⌘ alone unless said otherwise: ⌥⌘R, and
  /// the tabs' letters under [tabMask]. ⌘J is VS Code's key for its panel.
  private func item(
    _ title: String, _ action: Selector, key: String = "",
    mask: NSEvent.ModifierFlags = .command
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    if !key.isEmpty { item.keyEquivalentModifierMask = mask }
    item.target = self
    return item
  }

  /// Found by what it holds rather than by its title: the full-screen item is
  /// the nib's in every language, the title «View» is not.
  ///
  /// [help] is the bar's «Help», AppKit's by default: only while it is a menu
  /// of [mainMenu], so a bar made by a test leaves the app's own alone.
  func install(in mainMenu: NSMenu?, help: NSMenu? = nil) {
    guard let mainMenu else { return }
    let help =
      help
      ?? NSApp.helpMenu.flatMap { help in
        mainMenu.items.contains { $0.submenu === help } ? help : nil
      }
    // An item of the bar on one of our keys gives it up: the nib's Edit →
    // Find had «Jump to Selection» on ⌘J until it went on 2026-10-24. Before
    // ours go in: AppKit drops the key of an item inserted with one the bar
    // has.
    let keyed = self.keyed.map(\.item).filter { !$0.keyEquivalent.isEmpty }
    Self.forEachItem(of: mainMenu) { other in
      guard !keyed.contains(where: { $0 === other }) else { return }
      if keyed.contains(where: {
        $0.keyEquivalent == other.keyEquivalent
          && $0.keyEquivalentModifierMask == other.keyEquivalentModifierMask
      }) {
        other.keyEquivalent = ""
      }
    }
    // Where macOS keeps it: right after the app menu.
    if file.menu == nil {
      mainMenu.insertItem(file, at: min(1, mainMenu.items.count))
    }
    let view = mainMenu.items.lazy.compactMap(\.submenu).first { menu in
      menu.items.contains { $0.action == #selector(NSWindow.toggleFullScreen(_:)) }
    }
    if let view, items.first?.menu == nil {
      for (index, item) in items.enumerated() { view.insertItem(item, at: index) }
      view.insertItem(.separator(), at: items.count)
    }
    // Right after «View», before «Window»; at the end of the bar if the nib
    // had no «View».
    if tools.menu == nil {
      let after = mainMenu.items.firstIndex { $0.submenu != nil && $0.submenu === view }
      mainMenu.insertItem(tools, at: after.map { $0 + 1 } ?? mainMenu.items.count)
    }
    // The nib's «Help» holds nothing of its own: AppKit puts its search
    // field over these.
    if let help, saveLog.menu == nil {
      help.addItem(saveLog)
      help.addItem(revealLog)
    }
    if let preferences = mainMenu.items.first?.submenu?.items.first(where: {
      $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command
    }) {
      preferences.target = self
      preferences.action = #selector(openSettings)
      // Its action ours, macOS no longer knows it for the settings and gives
      // it no gear of its own.
      preferences.image = Self.symbol("gearshape")
      self.preferences = preferences
    }
    // Only its words: what it does stays AppKit's.
    quit = mainMenu.items.first?.submenu?.items.first {
      $0.action == #selector(NSApplication.terminate(_:))
    }
  }

  private static func forEachItem(of menu: NSMenu, _ body: (NSMenuItem) -> Void) {
    for item in menu.items {
      body(item)
      if let submenu = item.submenu { forEachItem(of: submenu, body) }
    }
  }

  func apply(_ labels: ViewMenuLabels) {
    for (item, title) in zip(
      items,
      [
        labels.overview, labels.alerts, labels.panels, labels.terminal,
        labels.history,
        labels.animation, labels.signs,
      ])
    {
      item.title = title
    }
    panelsMenu.title = labels.panels
    for (item, title) in zip(panelItems, Self.tabWords(labels)) {
      item.title = title
    }
    signsMenu.title = labels.signs
    for (choice, title) in zip(signsMenu.items, [labels.robots, labels.cups]) {
      choice.title = title
    }
    preferences?.title = labels.preferences
    quit?.title = labels.quit
    file.title = labels.file
    file.submenu?.title = labels.file
    newSession.title = labels.newSession
    newTerminal.title = labels.newTerminal
    inFolder.title = labels.newSessionInFolder
    inFolder.submenu?.title = labels.newSessionInFolder
    openInEditor.title = labels.openInEditor
    revealInFinder.title = labels.revealInFinder
    tools.title = labels.tools
    tools.submenu?.title = labels.tools
    agentVersions.title = labels.agentVersions
    removeTrackerLabel = labels.removeTracker
    removeTracker.title = trackerTitle ?? labels.removeTracker
    saveLog.title = labels.saveLog
    revealLog.title = labels.revealLog
    logNotSaved = labels.logNotSaved
  }

  @objc private func openOverview() { onOpenSection("overview") }
  @objc private func openAlerts() { onOpenSection("alerts") }
  /// The app menu's «Settings…» on ⌘,: the one way to the settings from
  /// the menu bar, since the owner saw them in «View» as well, 2026-10-24.
  @objc private func openSettings() { onOpenSection("settings") }
  /// A tab's item asks the window to toggle that tab: what it opens or
  /// folds is the window's, as for the tab's button.
  @objc private func toggleTab(_ sender: NSMenuItem) {
    guard let name = sender.representedObject as? String else { return }
    onToggleTab(name)
  }
  @objc private func toggleTerminal() { onToggleTerminal() }
  @objc private func toggleHistory() { onToggleHistory() }
  @objc private func saveTheLog() { onSaveLog() }
  @objc private func revealTheLog() { onRevealLog() }
  @objc private func removeTheTracker() { onRemoveTracker() }
  @objc private func openAgentVersions() {
    guard let script = agentVersionsScript else { return }
    onAgentVersions(script)
  }
  /// The tick is not turned here: the window says what it did, and a window
  /// that did nothing leaves it as it was.
  @objc private func toggleAnimation() { onToggleAnimation() }

  /// The press asks the window; the tick stays until the window answers.
  @objc private func chooseSigns(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let style = SignStyle(rawValue: raw)
    else { return }
    onChooseSigns(style)
  }

  /// Where «Panels», «Animation» and «Signs» stand in [items].
  static let panelsIndex = 2
  private static let animationIndex = 5
  static let signsIndex = 6
  private var animation: NSMenuItem { items[Self.animationIndex] }

  /// Whether the centre shows changes to list: the item is grey without them,
  /// as «Terminal» is without a console.
  func setChanges(available: Bool) { changesAvailable = available }

  /// «Panels» as the window lists it, in the order of its column (task 663): a
  /// tab of the app by its name, its item and key as they are, and a panel the
  /// owner made with a title and a symbol, which has no key. A tab the window
  /// does not name stays, after the others.
  func setPanels(_ panels: [MenuPanel]) {
    var tabs = Dictionary(uniqueKeysWithValues: zip(Self.tabs.map(\.name), panelItems))
    var own: [String: NSMenuItem] = [:]
    var order: [NSMenuItem] = []
    for panel in panels {
      if let tab = tabs.removeValue(forKey: panel.id) {
        order.append(tab)
      } else if let title = panel.title, own[panel.id] == nil {
        let made = ownPanelItems[panel.id] ?? item(title, #selector(toggleTab(_:)))
        made.representedObject = panel.id
        made.title = title
        made.image = panel.symbol.flatMap(Self.symbol)
        own[panel.id] = made
        order.append(made)
      }
    }
    order += panelItems.filter { left in tabs.values.contains { $0 === left } }
    ownPanelItems = own
    guard order != panelsMenu.items else { return }
    panelsMenu.removeAllItems()
    order.forEach(panelsMenu.addItem)
  }

  /// What the window draws the signs as, as it says on a start and a change.
  func setSignStyle(_ style: SignStyle) {
    for choice in signsMenu.items {
      choice.state = (choice.representedObject as? String) == style.rawValue ? .on : .off
    }
    items[Self.signsIndex].image = Self.sign(style == .cups ? .cup : .robot)
  }

  /// A system symbol, as macOS 26 draws beside the nib's own items, brought
  /// to the size of the others.
  private static func symbol(_ name: String) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil).map {
      MenuImage.evened($0, centringInk: true)
    }
  }

  /// One of ours, set on the middle of its square already.
  private static func sign(_ sign: MenuSign) -> NSImage {
    MenuImage.evened(sign.image, centringInk: false)
  }

  /// Whether the window's signs move, as the window says on a change.
  func setSignsMove(_ on: Bool) { animation.state = on ? .on : .off }

  /// Said by the window on a change only.
  func setTerminalAvailable(_ available: Bool) { terminalAvailable = available }

  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    switch menuItem.action {
    // History's tab stands over the same consoles as the terminal.
    case #selector(toggleTerminal), #selector(toggleHistory):
      terminalAvailable
    // Every tab of blocks at every place, as its button.
    case #selector(toggleTab(_:)):
      switch menuItem.representedObject as? String {
      case "changes": changesAvailable
      default: true
      }
    default: true
    }
  }
  @objc private func openNewSession() { onNewSession(nil) }
  @objc private func openNewTerminal() { onNewTerminal() }
  @objc private func openFolderInEditor() { onOpenInEditor() }
  @objc private func revealFolder() { onRevealFolder() }
  @objc private func openRecent(_ item: NSMenuItem) {
    guard let folder = item.representedObject as? String else { return }
    onNewSession(folder)
  }
}

/// The wait before AppKit's tooltips of the app, the consent plaque's among
/// them: the 600 ms of the window's own, where AppKit waits
/// 1.5 s. The owner's word of 2026-11-02, «подсказки вкладок долго ждать»,
/// said of the title bar's tabs, which are gone.
enum ToolTips {
  /// In milliseconds.
  static let delay = 600

  /// Into the app's registration domain, so a delay the user set for every
  /// app still wins. Measured: AppKit reads `NSInitialToolTipDelay` once,
  /// when it builds its tooltip manager, and a value registered after that
  /// changes nothing; so this goes before anything of the app is built.
  static func registerDelay(in defaults: UserDefaults = .standard) {
    defaults.register(defaults: ["NSInitialToolTipDelay": delay])
  }
}

/// «Edit» of the menu bar: Undo, Redo, Cut, Copy, Paste and Select All, each
/// sent to the window by name. AppKit sends an item with no target down the
/// responder chain, and the chain in a Flutter window ends in an NSTextView
/// that knows nothing of Flutter's text fields or of a console: in a console
/// the items did nothing, and the owner asked for them there. The window does
/// what the item's key does wherever the focus is.
///
/// Find, Spelling and Grammar, Substitutions, Transformations, Speech, Paste
/// and Match Style and Delete are gone from the nib: nothing answered them.
/// The menu stays, as macOS adds AutoFill, Dictation and Emoji & Symbols to
/// it, if it is taken over after that: AppKit knows the menu by the actions
/// this one replaces.
///
/// An html page in a tab (task 394) is a `WKWebView`, not Flutter: while the
/// focus is in one, an item of the nib goes to the page with its own action,
/// down the responder chain, and ⌘C copies what is selected on the page.
/// Sent to Flutter, it would reach a focus that has nothing to copy.
final class EditMenu: NSObject, NSMenuItemValidation {
  /// Each item's action in the nib and the name the window knows it by.
  static let names: [Selector: String] = [
    Selector(("undo:")): "undo",
    Selector(("redo:")): "redo",
    #selector(NSText.cut(_:)): "cut",
    #selector(NSText.copy(_:)): "copy",
    #selector(NSText.paste(_:)): "paste",
    #selector(NSText.selectAll(_:)): "selectAll",
  ]

  private let onEdit: (String) -> Void
  /// Whether the focus of the key window is in a page ([HtmlPage.holdsFocus]).
  private let focusInPage: () -> Bool
  private var named: [ObjectIdentifier: String] = [:]
  /// The nib's action of each of its items, for a page.
  private var own: [ObjectIdentifier: Selector] = [:]

  /// «Find» and its items, the template's gone from the nib since nothing
  /// answered them: the page with the keys finds as its ⌘F, ⌘G and ⇧⌘G do.
  /// «пункт "Найти" с ⌘F и ⌘G в меню "Правка"» (the owner, 2026-11-22).
  let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
  private(set) lazy var findItems: [(name: String, item: NSMenuItem)] = [
    ("find", item("Find…", "f")),
    ("findNext", item("Find Next", "g")),
    ("findPrevious", item("Find Previous", "g", mask: [.command, .shift])),
  ]

  private func item(
    _ title: String, _ key: String, mask: NSEvent.ModifierFlags = .command
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(edit(_:)), keyEquivalent: key)
    item.keyEquivalentModifierMask = mask
    item.target = self
    return item
  }

  init(
    focusInPage: @escaping () -> Bool = { HtmlPage.holdsFocus(NSApp.keyWindow?.firstResponder) },
    onEdit: @escaping (String) -> Void
  ) {
    self.focusInPage = focusInPage
    self.onEdit = onEdit
    super.init()
  }

  /// Found by what it holds rather than by its title, as «View» is: the
  /// menu with Copy in it.
  func install(in mainMenu: NSMenu?) {
    guard
      let edit = mainMenu?.items.lazy.compactMap(\.submenu).first(where: { menu in
        menu.items.contains { $0.action == #selector(NSText.copy(_:)) }
      })
    else { return }
    for item in edit.items {
      guard let action = item.action, let name = Self.names[action] else { continue }
      named[ObjectIdentifier(item)] = name
      own[ObjectIdentifier(item)] = action
      item.target = self
      item.action = #selector(edit(_:))
    }
    // Right after Select All, as in every Mac app, and not at the end: what
    // macOS has added to the menu, Dictation and Emoji & Symbols, goes under
    // it.
    // «После "Выбрать всё"» (the owner, 2026-11-26).
    guard find.menu == nil else { return }
    let submenu = NSMenu(title: find.title)
    for (name, item) in findItems {
      named[ObjectIdentifier(item)] = name
      submenu.addItem(item)
    }
    find.submenu = submenu
    let selectAll = edit.items.lastIndex { named[ObjectIdentifier($0)] == "selectAll" }
    let at = selectAll.map { $0 + 1 } ?? edit.numberOfItems
    edit.insertItem(.separator(), at: at)
    edit.insertItem(find, at: at + 1)
  }

  @objc private func edit(_ item: NSMenuItem) {
    guard let name = named[ObjectIdentifier(item)] else { return }
    if let action = own[ObjectIdentifier(item)], focusInPage() {
      NSApp.sendAction(action, to: nil, from: item)
      return
    }
    onEdit(name)
  }

  /// Always: whether the focus has anything to copy is the window's to know,
  /// and an item that does nothing costs less than one that is grey while it
  /// would work.
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { true }
}

/// The nib's items in the app's language, by the owner's word of 2026-10-23:
/// «сделай перевод меню приложения». Dart says each word under the name of
/// its item, with the «View» menu's; `ViewMenu` says its own and «File»'s.
///
/// The items are found once, by what they do, before `EditMenu` and
/// `AboutPanel` give them actions of their own. What AppKit adds to the bar
/// itself — «Enter Full Screen», Dictation, the windows' list, Help's search
/// — follows the bundle's localization, which is the system's language and
/// not the app's.
final class MenuBarWords {
  private var places: [String: (String) -> Void] = [:]

  /// The names this bar has an item for.
  var found: Set<String> { Set(places.keys) }

  func install(in mainMenu: NSMenu?, help: NSMenu? = NSApp.helpMenu) {
    guard let mainMenu else { return }
    func put(_ name: String, _ item: NSMenuItem?) {
      guard let item else { return }
      places[name] = { item.title = $0 }
    }
    /// A menu of the bar, its item and itself named alike.
    func title(_ name: String, _ menu: NSMenu?) {
      guard let menu, let item = mainMenu.items.first(where: { $0.submenu === menu })
      else { return }
      places[name] = { word in
        item.title = word
        menu.title = word
      }
    }
    func menu(holding action: Selector) -> NSMenu? {
      mainMenu.items.lazy.compactMap(\.submenu).first { menu in
        menu.items.contains { $0.action == action }
      }
    }
    func item(_ action: Selector, in menu: NSMenu?) -> NSMenuItem? {
      menu?.items.first { $0.action == action }
    }

    let app = mainMenu.items.first?.submenu
    put("about", item(#selector(NSApplication.orderFrontStandardAboutPanel(_:)), in: app))
    put("services", app?.items.first { $0.submenu != nil })
    put("hide", item(#selector(NSApplication.hide(_:)), in: app))
    put("hideOthers", item(#selector(NSApplication.hideOtherApplications(_:)), in: app))
    put("showAll", item(#selector(NSApplication.unhideAllApplications(_:)), in: app))

    let edit = menu(holding: #selector(NSText.copy(_:)))
    title("edit", edit)
    for (action, name) in EditMenu.names { put(name, item(action, in: edit)) }

    title("view", menu(holding: #selector(NSWindow.toggleFullScreen(_:))))

    let window = menu(holding: #selector(NSWindow.performMiniaturize(_:)))
    title("window", window)
    put("close", item(#selector(NSWindow.performClose(_:)), in: window))
    put("minimize", item(#selector(NSWindow.performMiniaturize(_:)), in: window))
    put("zoom", item(#selector(NSWindow.performZoom(_:)), in: window))
    put("bringAllToFront", item(#selector(NSApplication.arrangeInFront(_:)), in: window))

    title("help", help)
  }

  /// The items `EditMenu` adds, «Find» and its own: its submenu under
  /// "findMenu", its items under the names it sends.
  func install(find edit: EditMenu) {
    places["findMenu"] = { word in
      edit.find.title = word
      edit.find.submenu?.title = word
    }
    for (name, item) in edit.findItems { places[name] = { item.title = $0 } }
  }

  /// A word with no item is nothing, and an item with no word keeps its own.
  func apply(_ words: [String: String]) {
    for (name, word) in words { places[name]?(word) }
  }
}

/// The About panel of the app menu's first item: AppKit's own, with the name
/// and its tagline on one line, AppKit's version line under it, and the lines
/// the window hands it under that. A debug build hands it when it and the
/// helper on the other end were made; a release hands nothing, and the panel
/// has no credits.
///
/// The lines come from Dart rather than from here: the helper's moment
/// arrives in the handshake on Dart's socket, and the words are in the
/// owner's language. The tagline is part of the name and stays in English,
/// lowercase like the name, joined to it by a middle dot (the owner's word of
/// 2026-10-28).
final class AboutPanel: NSObject {
  static let tagline = "coding agent console"
  static let name = "saqlume · \(tagline)"

  private let present: ([NSApplication.AboutPanelOptionKey: Any]) -> Void
  private(set) var lines: [String] = []

  init(
    present: @escaping ([NSApplication.AboutPanelOptionKey: Any]) -> Void = {
      NSApp.orderFrontStandardAboutPanel(options: $0)
    }
  ) {
    self.present = present
    super.init()
  }

  /// Found by what it does, as `ViewMenu` finds its items: the title is
  /// «About saqlume» in English only.
  func install(in mainMenu: NSMenu?) {
    guard
      let about = mainMenu?.items.first?.submenu?.items.first(where: {
        $0.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:))
      })
    else { return }
    about.target = self
    about.action = #selector(showAbout)
  }

  func take(_ lines: [String]) { self.lines = lines }

  /// The lines go where AppKit puts the credits: under the version, centred,
  /// in small quiet type.
  var options: [NSApplication.AboutPanelOptionKey: Any] {
    var options: [NSApplication.AboutPanelOptionKey: Any] = [.applicationName: Self.name]
    guard !lines.isEmpty else { return options }
    let centred = NSMutableParagraphStyle()
    centred.alignment = .center
    options[.credits] = NSAttributedString(
      string: lines.joined(separator: "\n"),
      attributes: [
        .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
        .foregroundColor: NSColor.secondaryLabelColor,
        .paragraphStyle: centred,
      ])
    return options
  }

  @objc private func showAbout() { present(options) }
}

/// AppKit's folder panel, for a new session and the launch settings: one
/// folder, no file.
///
/// Over the window as a sheet when there is a window, on its own otherwise.
/// The answer comes when the panel closes, as `URL.path` spells it, without
/// a slash at the end: Claude Code finds a login's Keychain entry by that
/// very text.
final class FolderChooser {
  private let present: (NSOpenPanel, @escaping (URL?) -> Void) -> Void

  init(
    present: @escaping (NSOpenPanel, @escaping (URL?) -> Void) -> Void =
      FolderChooser.presentOverTheWindow
  ) {
    self.present = present
  }

  /// Directories only, one, hidden files when [hidden]; `url.path` or nil.
  /// It opens in [startingAt] when that is an absolute path, and where AppKit
  /// last left it otherwise.
  func choose(
    hidden: Bool, startingAt: String? = nil, _ done: @escaping (String?) -> Void
  ) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.showsHiddenFiles = hidden
    if let startingAt, startingAt.hasPrefix("/") {
      panel.directoryURL = URL(fileURLWithPath: startingAt, isDirectory: true)
    }
    present(panel) { url in done(url?.path) }
  }

  /// A periodic task's command (task 84): any one file, the panel open on
  /// [startingAt].
  func chooseAnyFile(startingAt: String, _ done: @escaping (String?) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if startingAt.hasPrefix("/") {
      panel.directoryURL = URL(fileURLWithPath: startingAt, isDirectory: true)
    }
    present(panel) { url in done(url?.path) }
  }

  /// The folder the owner chose, or nothing when they cancelled.
  static func presentOverTheWindow(
    _ panel: NSOpenPanel, _ done: @escaping (URL?) -> Void
  ) {
    let answer = { (response: NSApplication.ModalResponse) in
      done(response == .OK ? panel.url : nil)
    }
    if let window = NSApp.mainWindow {
      panel.beginSheetModal(for: window, completionHandler: answer)
    } else {
      panel.begin(completionHandler: answer)
    }
  }
}

/// What a view must offer for the window to be told where the pointer is.
///
/// `FlutterViewController` already offers it; the protocol is here so the rule
/// above can be checked without starting a Flutter engine for the case.
protocol MouseTrackingView: AnyObject {
  var mouseTrackingMode: FlutterMouseTrackingMode { get set }
}

extension FlutterViewController: MouseTrackingView {}

/// Writes down what the window goes through and where its presses land.
///
/// On 2026-10-16 the window took no presses after leaving full screen, with
/// the app awake — Dart answered a quit in three milliseconds — and nothing
/// in the journal said whether the presses reached the window, or which view
/// took them. Every press in the window is written with the class of the view
/// AppKit hands it to, and every way into full screen and out of it with the
/// sizes of the window and of Flutter's view. Class names and sizes only:
/// nothing of what the window shows.
final class WindowWitness {
  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "window")

  private let write: (String) -> Void
  private weak var window: NSWindow?
  private weak var flutter: NSView?
  private var observers: [NSObjectProtocol] = []
  private var monitor: Any?

  init(write: @escaping (String) -> Void = { WindowWitness.log.notice("\($0, privacy: .public)") }) {
    self.write = write
  }

  deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
    if let monitor { NSEvent.removeMonitor(monitor) }
  }

  /// One press, as the journal has it: the view that took it, whether that is
  /// Flutter's, full screen when the window is in it, and Command when it was
  /// held: what the console's `cmd-click` lines are read against.
  static func pressLine(
    taker: NSView?, flutter: NSView?, fullScreen: Bool, command: Bool = false
  ) -> String {
    let name = taker.map { String(describing: type(of: $0)) } ?? "nothing"
    let flutters = taker.flatMap { taker in flutter.map { taker.isDescendant(of: $0) } } ?? false
    return "press: \(name), \(flutters ? "Flutter's" : "not Flutter's")"
      + (fullScreen ? ", full screen" : "") + (command ? ", Command" : "")
  }

  static func fullScreenLine(_ step: String, window: NSWindow, flutter: NSView?) -> String {
    func size(_ size: NSSize?) -> String {
      size.map { "\(Int($0.width.rounded()))×\(Int($0.height.rounded()))" } ?? "none"
    }
    return "full screen: \(step), window \(size(window.frame.size)), flutter \(size(flutter?.frame.size))"
  }

  func watch(_ window: NSWindow, flutter: NSView) {
    self.window = window
    self.flutter = flutter
    let steps: [(NSNotification.Name, String)] = [
      (NSWindow.willEnterFullScreenNotification, "will enter"),
      (NSWindow.didEnterFullScreenNotification, "did enter"),
      (NSWindow.willExitFullScreenNotification, "will exit"),
      (NSWindow.didExitFullScreenNotification, "did exit"),
    ]
    observers = steps.map { name, step in
      NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) {
        [weak self] _ in
        guard let self, let window = self.window else { return }
        self.write(Self.fullScreenLine(step, window: window, flutter: self.flutter))
      }
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
      self?.pressed(event)
      return event
    }
  }

  /// Asked of the window's frame view, as AppKit asks it before it delivers
  /// the press. A press in another window is not this one's.
  func pressed(_ event: NSEvent) {
    guard let window, event.window === window || event.windowNumber == window.windowNumber
    else { return }
    let taker = window.contentView?.superview?.hitTest(event.locationInWindow)
    write(
      Self.pressLine(
        taker: taker, flutter: flutter, fullScreen: window.styleMask.contains(.fullScreen),
        command: event.modifierFlags.contains(.command)))
  }
}

/// The menus' signs brought to one size for the eye: the owner's «посмотри
/// размеры значков в меню, сейчас они все выглядят разного размера:
/// Терминал, Панели, Значки больше, чем Происшествия, Мир, Машина» of
/// 2026-11-02. The symbols come each at its own: a rectangle fills its box
/// and looks larger than a globe of the same width, a triangle smaller. Every
/// sign is drawn scaled until its [weight] is [target], into one canvas, its
/// ink on the middle.
enum MenuImage {
  /// What every sign weighs, in square points: the middle of what the View
  /// menu's signs came with, from the sparkles' 130 to the rectangles' 177,
  /// the globe's.
  static let target: CGFloat = 150

  /// How large a sign looks: between the area of the outline around its ink
  /// and that of the box around it. By the outline alone the triangle's
  /// empty corners counted for nothing, and grown to the others it stood the
  /// largest of all, the owner's «Происшествия визуально стали больше всех»;
  /// the fourth of the sheet that followed is this.
  static func weight(_ ink: (outline: CGFloat, box: CGRect)) -> CGFloat {
    (ink.outline * ink.box.width * ink.box.height).squareRoot()
  }

  /// Every sign's canvas: the widest and the tallest the symbols came in, a
  /// point to spare, half of it on each side.
  static let canvas = NSSize(width: 19, height: 18)

  /// How far a sign may grow or shrink: a sign of thin rays weighs little and
  /// would otherwise outgrow the canvas.
  static let scales: ClosedRange<CGFloat> = 0.85...1.15

  /// [image] scaled to [target] in [canvas]. [centringInk] sets its ink's
  /// middle on the canvas's; ours, set already, keep their square's middle.
  static func evened(_ image: NSImage, centringInk: Bool) -> NSImage {
    let ink = measure(image)
    let scale = min(
      scales.upperBound, max(scales.lowerBound, (target / weight(ink)).squareRoot()),
      (canvas.width - 1) / ink.box.width, (canvas.height - 1) / ink.box.height)
    let middle =
      centringInk
      ? CGPoint(x: ink.box.midX, y: ink.box.midY)
      : CGPoint(x: image.size.width / 2, y: image.size.height / 2)
    let evened = NSImage(size: canvas, flipped: false) { rect in
      image.draw(
        in: NSRect(
          x: rect.midX - middle.x * scale, y: rect.midY - middle.y * scale,
          width: image.size.width * scale, height: image.size.height * scale))
      return true
    }
    evened.isTemplate = true
    return evened
  }

  /// The area of the outline drawn tight around [image]'s ink, in square
  /// points, and the box around it, from the bottom left.
  static func measure(_ image: NSImage) -> (outline: CGFloat, box: CGRect) {
    let fine: CGFloat = 8
    let whole = CGRect(origin: .zero, size: image.size)
    let width = Int(image.size.width * fine), height = Int(image.size.height * fine)
    guard
      width > 0, height > 0,
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0),
      let data = bitmap.bitmapData
    else { return (target, whole) }
    bitmap.size = image.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    image.draw(in: whole)
    NSGraphicsContext.restoreGraphicsState()
    // Each row's first and last inked pixel, corners and all: the outline
    // around them is the outline around the ink.
    var points: [CGPoint] = []
    for row in 0..<height {
      let pixels = (0..<width).filter { data[row * bitmap.bytesPerRow + $0 * 4 + 3] > 127 }
      guard let first = pixels.first, let last = pixels.last else { continue }
      // Rows run top down; the box is measured from the bottom up.
      let top = CGFloat(height - row)
      for x in [CGFloat(first), CGFloat(last + 1)] {
        points.append(CGPoint(x: x, y: top))
        points.append(CGPoint(x: x, y: top - 1))
      }
    }
    let xs = points.map(\.x), ys = points.map(\.y)
    guard let left = xs.min(), let right = xs.max(), let bottom = ys.min(), let top = ys.max()
    else { return (target, whole) }
    let box = CGRect(
      x: left / fine, y: bottom / fine, width: (right - left) / fine, height: (top - bottom) / fine)
    return (hullArea(points) / (fine * fine), box)
  }

  /// The area of the smallest convex outline around [points]: Andrew's
  /// monotone chain, then the shoelace.
  private static func hullArea(_ points: [CGPoint]) -> CGFloat {
    let sorted = points.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
    func turn(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
    }
    func chain(_ points: [CGPoint]) -> [CGPoint] {
      var chain: [CGPoint] = []
      for point in points {
        while chain.count >= 2, turn(chain[chain.count - 2], chain[chain.count - 1], point) <= 0 {
          chain.removeLast()
        }
        chain.append(point)
      }
      return Array(chain.dropLast())
    }
    let hull = chain(sorted) + chain(sorted.reversed())
    var twice: CGFloat = 0
    for (index, point) in hull.enumerated() {
      let next = hull[(index + 1) % hull.count]
      twice += point.x * next.y - next.x * point.y
    }
    return abs(twice) / 2
  }
}
