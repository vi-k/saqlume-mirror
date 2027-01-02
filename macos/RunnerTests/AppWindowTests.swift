import Cocoa
import FlutterMacOS
import XCTest

@testable import saqlume

/// The one window, asked about without starting a Flutter engine: what is
/// under test here is how AppKit is told to dress it, not what it draws.
final class AppWindowTests: XCTestCase {
  /// Flutter 3.47 made Impeller the default on macOS, and under it the panel
  /// came apart while the GPU was saturated by another app: text in blue and
  /// purple, a red slab over the agent rows, for as long as the pointer moved
  /// over the panel. Skia draws the same frames clean under the same load.
  func testTheWindowIsDrawnWithoutImpeller() {
    XCTAssertEqual(
      Bundle.main.infoDictionary?["FLTEnableImpeller"] as? Bool, false,
      "Without the key Flutter 3.47 draws with Impeller, which breaks frames under GPU load.")
  }

  /// The owner's app is an ordinary one, in the Dock and in Cmd-Tab. The host
  /// of these cases is the same app, and with a Dock icon every run of
  /// `scripts/check.sh` would put a window in front of the owner's work.
  func testTheOwnersAppGoesInTheDockAndTheTestHostDoesNot() {
    let underTests = ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]

    XCTAssertEqual(AppWindow.activationPolicy(environment: [:]), .regular)
    XCTAssertEqual(AppWindow.activationPolicy(environment: underTests), .accessory)
    XCTAssertTrue(AppWindow.showsAtLaunch(environment: [:]))
    XCTAssertFalse(AppWindow.showsAtLaunch(environment: underTests))
  }

  /// A launch by hand takes the front, as any app opened from the Dock or the
  /// Finder does: `LSUIElement`, kept for the test host, stops Launch Services
  /// from doing it for us. A launch at login, and an agent's quiet relaunch,
  /// leave the owner's focus where it is.
  func testALaunchByHandTakesTheFrontAndALaunchAtLoginDoesNot() {
    let underTests = ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]
    let quiet = ["SAQLUME_QUIET_LAUNCH": "1"]
    func openApplication() -> NSAppleEventDescriptor {
      NSAppleEventDescriptor(
        eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
        targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID))
    }
    let byHand = openApplication()
    let atLogin = openApplication()
    atLogin.setParam(
      NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
      forKeyword: keyAEPropData)

    XCTAssertTrue(AppWindow.takesTheFrontAtLaunch(environment: [:], launchEvent: byHand))
    XCTAssertTrue(AppWindow.takesTheFrontAtLaunch(environment: [:], launchEvent: nil))
    XCTAssertFalse(AppWindow.takesTheFrontAtLaunch(environment: [:], launchEvent: atLogin))
    XCTAssertFalse(AppWindow.takesTheFrontAtLaunch(environment: quiet, launchEvent: byHand))
    XCTAssertFalse(AppWindow.takesTheFrontAtLaunch(environment: underTests, launchEvent: byHand))
  }

  /// The test host is this same app in the owner's defaults, and the layout
  /// names the console in the centre: read there, it would start a viewer of
  /// the owner's conversation.
  func testTheTestHostKeepsNoLayoutOfTheOwners() {
    let underTests = ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]

    XCTAssertTrue(AppWindow.keepsLayout(environment: [:]))
    XCTAssertFalse(AppWindow.keepsLayout(environment: underTests))
  }

  /// A first launch, with nothing written down: the middle of the screen, at a
  /// size a window of three areas fits in, and no larger than the screen.
  func testAFirstLaunchOpensInTheMiddleAtASizeThatFits() throws {
    let wide = NSRect(x: 0, y: 25, width: 1920, height: 1055)
    let opening = try XCTUnwrap(AppWindow.openingFrame(hasRememberedFrame: false, in: wide))
    XCTAssertEqual(opening.size, NSSize(width: 1200, height: 760))
    XCTAssertEqual(opening.midX, wide.midX, accuracy: 0.5)
    XCTAssertEqual(opening.midY, wide.midY, accuracy: 0.5)
    XCTAssertEqual(opening.origin, NSPoint(x: 360, y: 172))

    let small = NSRect(x: 0, y: 0, width: 1024, height: 700)
    let fitted = try XCTUnwrap(AppWindow.openingFrame(hasRememberedFrame: false, in: small))
    XCTAssertEqual(fitted.size, NSSize(width: 1024, height: 700))

    XCTAssertNil(AppWindow.openingFrame(hasRememberedFrame: true, in: wide))
  }

  /// Review focus 2: unfolding a side, or a frame restored from a wider
  /// screen, can leave the window narrower than its areas need. It grows to
  /// the right, then moves left to stay on the screen, and is never wider
  /// than the screen.
  func testAWiderMinimumGrowsTheWindowWithinTheScreen() throws {
    let area = NSRect(x: 0, y: 0, width: 1920, height: 1080)

    let grown = try XCTUnwrap(
      AppWindow.widened(NSRect(x: 100, y: 0, width: 800, height: 700), toAtLeast: 970, in: area))
    XCTAssertEqual(grown, NSRect(x: 100, y: 0, width: 970, height: 700))

    let moved = try XCTUnwrap(
      AppWindow.widened(NSRect(x: 1400, y: 0, width: 800, height: 700), toAtLeast: 970, in: area))
    XCTAssertEqual(moved, NSRect(x: 950, y: 0, width: 970, height: 700))

    let narrow = NSRect(x: 0, y: 0, width: 900, height: 700)
    let capped = try XCTUnwrap(
      AppWindow.widened(NSRect(x: 0, y: 0, width: 800, height: 700), toAtLeast: 970, in: narrow))
    XCTAssertEqual(capped.width, 900)

    XCTAssertNil(
      AppWindow.widened(NSRect(x: 0, y: 0, width: 1200, height: 700), toAtLeast: 970, in: area))
  }

  /// Task 564: the least height is a setting. The window grows downwards, the
  /// title bar where it was, then moves up to stay on the screen.
  func testATallerMinimumGrowsTheWindowWithinTheScreen() throws {
    let area = NSRect(x: 0, y: 50, width: 1920, height: 1000)
    XCTAssertEqual(
      AppWindow.heightened(NSRect(x: 0, y: 500, width: 900, height: 400), toAtLeast: 700, in: area),
      NSRect(x: 0, y: 200, width: 900, height: 700))
    XCTAssertEqual(
      AppWindow.heightened(NSRect(x: 0, y: 100, width: 900, height: 400), toAtLeast: 700, in: area),
      NSRect(x: 0, y: 50, width: 900, height: 700))
    XCTAssertEqual(
      AppWindow.heightened(NSRect(x: 0, y: 100, width: 900, height: 400), toAtLeast: 1200, in: area)?.height,
      1000)
    XCTAssertNil(
      AppWindow.heightened(NSRect(x: 0, y: 0, width: 900, height: 800), toAtLeast: 700, in: area))
  }

  /// Least widths of all three areas may be wider than a laptop together.
  func testTheLeastSizeIsNoLargerThanTheScreen() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    let area = NSRect(x: 0, y: 0, width: 1440, height: 800)

    AppWindow.limitMinimumSize(NSSize(width: 2800, height: 900), of: window, in: area)
    XCTAssertEqual(window.contentMinSize.width, 1440)
    XCTAssertEqual(window.contentMinSize.height, window.contentRect(forFrameRect: area).height)

    AppWindow.limitMinimumSize(NSSize(width: 968, height: 480), of: window, in: area)
    XCTAssertEqual(window.contentMinSize, NSSize(width: 968, height: 480))
  }

  /// The nib's window, dressed as the one window: the standard title bar with
  /// the content below it, the narrowest width of three areas, the owner's
  /// theme from the first frame, and kept when closed — the close button hides
  /// it.
  func testTheWindowIsDressedAsTheOneWindow() {
    let frameName = "test-\(#function)"
    UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(frameName)")
    addTeardownBlock { UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(frameName)") }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: true)

    AppWindow.dress(window, theme: "dark", frameName: frameName)

    XCTAssertFalse(window.styleMask.contains(.fullSizeContentView))
    XCTAssertFalse(window.titlebarAppearsTransparent)
    XCTAssertEqual(window.titleVisibility, .visible)
    XCTAssertEqual(window.title, "saqlume · coding agent console")
    XCTAssertEqual(window.contentMinSize.width, 968)
    XCTAssertEqual(window.appearance?.name, .darkAqua)
    XCTAssertFalse(window.isReleasedWhenClosed)
    XCTAssertEqual(window.frameAutosaveName, frameName)
  }

  /// Review fix: a width the owner kept narrower than the widest minimum is
  /// theirs across launches. Dart lowers the minimum when a side is folded,
  /// and `dress` widening the frame at every launch would undo it.
  func testANarrowerFrameTheOwnerKeptSurvivesDress() {
    let frameName = "test-\(#function)"
    UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(frameName)")
    addTeardownBlock { UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(frameName)") }
    let first = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 700, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: true)
    first.setFrame(NSRect(x: 100, y: 100, width: 700, height: 600), display: false)
    first.setFrameAutosaveName(frameName)
    first.saveFrame(usingName: frameName)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: true)

    AppWindow.dress(window, theme: nil, frameName: frameName)

    XCTAssertEqual(window.frame.width, 700)
    XCTAssertEqual(window.contentMinSize.width, 968)
  }

  /// Review fix: the test host shares the owner's defaults, so it dresses the
  /// window with no frame name at all and writes nothing down.
  func testADressWithNoFrameNameRemembersNothing() throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: true)

    AppWindow.dress(window, theme: nil, frameName: nil)

    XCTAssertEqual(window.frameAutosaveName, "")
    let area = try XCTUnwrap((window.screen ?? NSScreen.main)?.visibleFrame)
    let opening = try XCTUnwrap(AppWindow.openingFrame(hasRememberedFrame: false, in: area))
    XCTAssertEqual(window.frame, opening)
  }

  /// The window is looked at while the owner types in a terminal beside it,
  /// and what answers to hovering — the held row order, the cards — has to
  /// hear the pointer there too.
  func testTheWindowHearsThePointerWhileTheOwnerWorksElsewhere() {
    let view = MouseTrackingSpy()

    AppWindow.trackPointerWhereverTheOwnerIsWorking(view)

    XCTAssertEqual(view.mouseTrackingMode, .always)
  }

  /// The cups put the old cup icon in the Dock for the length of the run, and
  /// the robots hand the Dock back to the bundle's own icon.
  func testTheCupsWearTheOldIconInTheDockAndTheRobotsTakeItOff() throws {
    // What is handed to the app is recorded rather than read back: NSApp
    // answers with the bundle's icon, rewrapped, once the override is cleared.
    var handed: [NSImage?] = []

    DockIcon.apply(.cups) { handed.append($0) }
    DockIcon.apply(.robots) { handed.append($0) }

    XCTAssertEqual(handed.count, 2)
    let icon = try XCTUnwrap(try XCTUnwrap(handed.first))
    XCTAssertTrue(
      icon.representations.contains { $0.pixelsWide == 1024 && $0.pixelsHigh == 1024 },
      "\(icon.representations.map(\.pixelsWide))")
    XCTAssertNil(try XCTUnwrap(handed.last), "the robots clear the override")
  }

  /// The way the app really takes the icon: the cup changes what the Dock
  /// shows and the robots put it back as it was, and nothing is left behind.
  ///
  /// It is the test host's own icon that turns over, and no one sees it: the
  /// host keeps out of the Dock and ⌘Tab (`testTheTestHostRunsWithoutADockIcon`).
  /// A host that took the Dock would show the owner a cup there for the
  /// length of the case, so the case then turns nothing over.
  func testTheDockIconComesBackWithTheRobots() {
    guard NSApp.activationPolicy() == .accessory else {
      XCTFail("the test host is in the Dock: \(NSApp.activationPolicy().rawValue)")
      return
    }
    defer { NSApp.applicationIconImage = nil }
    let before = NSApp.applicationIconImage?.tiffRepresentation

    DockIcon.apply(.cups)
    XCTAssertNotEqual(NSApp.applicationIconImage?.tiffRepresentation, before)

    DockIcon.apply(.robots)
    XCTAssertEqual(NSApp.applicationIconImage?.tiffRepresentation, before)
  }
}

/// The «View» menu: the three pages of the centre and the right side, put at
/// the top of the menu the nib already has. The left side stands always, the
/// owner's word of 2026-11-02, and has no item.
final class ViewMenuTests: XCTestCase {
  private func mainMenu() -> NSMenu {
    let main = NSMenu()
    let app = NSMenuItem(title: "saqlume", action: nil, keyEquivalent: "")
    app.submenu = NSMenu(title: "saqlume")
    app.submenu?.addItem(NSMenuItem(title: "Preferences…", action: nil, keyEquivalent: ","))
    app.submenu?.addItem(
      NSMenuItem(
        title: "Quit saqlume", action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"))
    main.addItem(app)
    let view = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
    view.submenu = NSMenu(title: "View")
    view.submenu?.addItem(
      NSMenuItem(
        title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
        keyEquivalent: "f"))
    main.addItem(view)
    return main
  }

  private struct Fixture: Decodable {
    struct System: Decodable {
      let defaults: [String: String]
      let taken: [String]
    }
    let mac: System
  }

  private func fixture() throws -> Fixture.System {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("protocol/fixtures/shortcuts.json")
    return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).mac
  }

  /// [text] of the settings file as Dart says it to the host.
  private func keys(_ text: String) throws -> MenuKeys {
    var parts = text.split(separator: "+").map(String.init)
    let key = try XCTUnwrap(parts.popLast())
    return try XCTUnwrap(
      MenuKeys([
        "key": key, "control": parts.contains("ctrl"), "option": parts.contains("alt"),
        "shift": parts.contains("shift"),
      ]))
  }

  private func leaves(of menu: NSMenu) -> [NSMenuItem] {
    menu.items.flatMap { item in [item] + (item.submenu.map(leaves(of:)) ?? []) }
  }

  /// The menu a build starts with is on the defaults the settings name, all
  /// fifteen of them (task 564).
  func testTheMenuStartsOnTheDefaultsOfTheSettings() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)
    let before = leaves(of: main).map { MenuKeys(of: $0) }

    let defaults = try fixture().defaults.mapValues { Optional(try keys($0)) }
    XCTAssertEqual(defaults.count, 15)
    menu.setKeys(defaults)

    XCTAssertEqual(leaves(of: main).map { MenuKeys(of: $0) }, before)
    XCTAssertEqual(
      Set(defaults.values.compactMap { $0?.equivalent }).subtracting(
        before.compactMap { $0?.equivalent }), [])
  }

  /// Two actions that swap their shortcuts each end on the other's, one is
  /// left with none, and an F key and a digit under ⇧ are taken.
  func testTheShortcutsOfTheSettingsAreTheItems() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)
    let items = menu.file.submenu?.items.filter { !$0.isSeparatorItem } ?? []
    let (session, terminal, editor, finder) = (items[0], items[2], items[3], items[4])

    menu.setKeys([
      "keys.new_session": try keys("cmd+t"), "keys.new_terminal": try keys("cmd+n"),
      "keys.open_in_editor": nil, "keys.reveal_folder": try keys("shift+cmd+f5"),
      "keys.tab_queues": try keys("shift+cmd+1"),
    ])

    XCTAssertEqual(MenuKeys(of: session), try keys("cmd+t"))
    XCTAssertEqual(MenuKeys(of: terminal), try keys("cmd+n"))
    XCTAssertNil(MenuKeys(of: editor))
    XCTAssertEqual(MenuKeys(of: finder), try keys("shift+cmd+f5"))
    XCTAssertEqual(MenuKeys(of: menu.panelItems[5]), try keys("shift+cmd+1"))
    XCTAssertEqual(MenuKeys(of: menu.items[0]), try keys("cmd+1"))

    menu.setKeys(["keys.open_in_editor": try keys("cmd+o")])
    XCTAssertEqual(MenuKeys(of: editor), try keys("cmd+o"))
  }

  /// What the rest of the menu bar is on, the owner cannot give to an action
  /// of the window: every shortcut of the nib a setting could name is on the
  /// list the helper refuses by.
  func testTheSettingsRefuseEveryShortcutOfTheNib() throws {
    let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Runner/Base.lproj/MainMenu.xib")
    let nib = try XMLDocument(contentsOf: source)
    var found = 0
    let taken = try fixture().taken.map(keys)
    for case let item as XMLElement in try nib.nodes(forXPath: "//menuItem[@keyEquivalent]") {
      let mask = item.elements(forName: "modifierMask").first
      let holds = { (name: String) in mask?.attribute(forName: name)?.stringValue == "YES" }
      let written = try XCTUnwrap(item.attribute(forName: "keyEquivalent")?.stringValue)
      guard mask == nil || holds("command"),
        let key = MenuKeys([
          "key": written.lowercased(), "control": holds("control"), "option": holds("option"),
          "shift": holds("shift") || written != written.lowercased(),
        ])
      else { continue }
      found += 1
      XCTAssertTrue(taken.contains(key), "\(written) \(key.mask) is not on the list")
    }
    XCTAssertGreaterThan(found, 10)
  }

  /// The settings are not among the pages: the app menu's «Settings…» on ⌘,
  /// opens them, and the owner saw them twice, 2026-10-24: «настройки в меню
  /// теперь есть в двух местах. кажется из меню Вид их надо убрать».
  func testTheViewMenuOffersThePagesAndTheRightSide() throws {
    let main = mainMenu()
    var opened: [String] = []
    var toggled: [String] = []
    let menu = ViewMenu(onOpenSection: { opened.append($0) }, onToggleTab: { toggled.append($0) })

    menu.install(in: main)

    // «File» stands between the app menu and this one.
    let items = try XCTUnwrap(main.items[2].submenu?.items)
    XCTAssertEqual(
      items.prefix(7).map(\.title),
      [
        "Overview", "Alerts", "Panels", "Terminal", "Conversation", "Animation", "Signs",
      ])
    XCTAssertEqual(items.prefix(3).map(\.keyEquivalent), ["1", "2", ""])
    // The right panel's tabs in a submenu of their own, the owner's word of
    // 2026-11-02 «давай выделим отдельный раздел Панели».
    XCTAssertEqual(items[2].submenu?.items.count, 7)
    XCTAssertTrue(items[7].isSeparatorItem)
    XCTAssertEqual(items[8].title, "Enter Full Screen")
    // Under ⌘ alone, the owner's word of 2026-10-28: the pages on ⌘1 and
    // ⌘2 in the menu's order.
    let pages = [items[0], items[1]]
    XCTAssertTrue(pages.allSatisfy { $0.keyEquivalentModifierMask == .command })
    for item in pages {
      _ = item.target?.perform(item.action, with: item)
    }
    XCTAssertEqual(opened, ["overview", "alerts"])
    XCTAssertEqual(toggled, [])
  }

  /// The right panel's tabs under «Panels», in the order of their buttons,
  /// each on a letter under ⌃⌘: ⌃⌘H Health, first by the owner's task 29,
  /// ⌃⌘E Explorer, ⌃⌘G Source Control, ⌃⌘T Tracker, ⌃⌘S Routines,
  /// ⌃⌘U Queues, ⌃⌘C Changes. Letters to remember them by, under two
  /// modifiers so that a slip of the hand never meets ⌘Q or ⌘W: the owner's word of
  /// 2026-11-06 «клавиши надо поменять. думаю, сделать буквенные […] опасно
  /// делать с одним Cmd», and of 2026-11-07 «ставь клавиши как
  /// рекомендуешь». No other item of the bar holds one of them.
  func testThePanelsMenuHasItsTabsOnControlCommandLetters() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)
    let panels = try XCTUnwrap(main.items[2].submenu?.items[2].submenu?.items)

    XCTAssertEqual(
      panels.map(\.title),
      ["Health", "Explorer", "Source Control", "Tracker", "Routines", "Queues", "Changes"])
    XCTAssertEqual(panels.map(\.keyEquivalent), ["h", "e", "g", "t", "s", "u", "c"])
    XCTAssertTrue(
      panels.allSatisfy { $0.keyEquivalentModifierMask == [.control, .command] })
    for item in panels {
      let holders = ViewMenuTests.allItems(of: main).filter {
        $0.keyEquivalent == item.keyEquivalent
          && $0.keyEquivalentModifierMask == item.keyEquivalentModifierMask
      }
      XCTAssertEqual(holders.count, 1, item.title)
      XCTAssertTrue(holders.first === item, item.title)
    }
  }

  /// A tab's item asks the window to toggle that tab by its name, the one
  /// `toggleTab` carries: open it if it is not, fold the panel if it is.
  /// Every tab of blocks is there at every place, as its button is.
  func testATabsItemSendsToggleTabWithItsName() throws {
    let main = mainMenu()
    var toggled: [String] = []
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { toggled.append($0) })
    menu.install(in: main)
    menu.setChanges(available: true)
    let panels = try XCTUnwrap(main.items[2].submenu?.items[2].submenu?.items)

    for item in panels {
      XCTAssertTrue(menu.validateMenuItem(item), item.title)
      _ = item.target?.perform(item.action, with: item)
    }
    XCTAssertEqual(toggled, ["health", "explorer", "source", "tracker", "routines", "queues", "changes"])
  }

  /// The bottom terminal's item stands after «Panels», on ⌘J as in VS
  /// Code, and asks the window to open or close it.
  func testTheTerminalItemStandsOnCommandJ() throws {
    let main = mainMenu()
    var toggled = 0
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onToggleTerminal: { toggled += 1 })

    menu.install(in: main)

    let items = try XCTUnwrap(main.items[2].submenu?.items)
    XCTAssertEqual(items[3].title, "Terminal")
    XCTAssertEqual(items[3].keyEquivalent, "j")
    XCTAssertEqual(items[3].keyEquivalentModifierMask, .command)
    XCTAssertEqual(items[5].title, "Animation")
    _ = items[3].target?.perform(items[3].action, with: items[3])
    XCTAssertEqual(toggled, 1)
  }

  /// History's item after the terminal's, on ⌘Y as Safari shows its
  /// history: its tab and back. A press asks the window, and it is there
  /// while the terminal's is. ⌥⌘Y showed and put away its drawer under the
  /// console beside it, and ⌘Y laid that over the whole console, till
  /// «убери Беседу из Консоли» (the owner, 2026-12-04).
  func testTheHistoryItemAsksTheWindow() throws {
    let main = mainMenu()
    var toggled = 0
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onToggleHistory: { toggled += 1 })

    menu.install(in: main)

    let item = try XCTUnwrap(main.items[2].submenu?.items[4])
    XCTAssertEqual(item.title, "Conversation")
    XCTAssertEqual(item.keyEquivalent, "y")
    XCTAssertEqual(item.keyEquivalentModifierMask, .command)
    XCTAssertFalse(menu.validateMenuItem(item))
    menu.setTerminalAvailable(true)
    XCTAssertTrue(menu.validateMenuItem(item))
    _ = item.target?.perform(item.action, with: item)
    XCTAssertEqual(toggled, 1)
  }

  /// The nib's Edit → Find has «Jump to Selection» on ⌘J too, and stands
  /// before View: the key is the terminal's.
  func testCommandJOpensTheTerminalOverTheNibsJumpToSelection() throws {
    let main = mainMenu()
    let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
    find.submenu = NSMenu(title: "Find")
    let jump = NSMenuItem(
      title: "Jump to Selection",
      action: #selector(NSTextView.centerSelectionInVisibleArea(_:)), keyEquivalent: "j")
    find.submenu?.addItem(jump)
    let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    edit.submenu = NSMenu(title: "Edit")
    edit.submenu?.addItem(find)
    main.insertItem(edit, at: 1)
    var toggled = 0
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onToggleTerminal: { toggled += 1 })
    menu.install(in: main)
    menu.setTerminalAvailable(true)
    let event = try XCTUnwrap(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: 0, context: nil, characters: "j", charactersIgnoringModifiers: "j",
        isARepeat: false, keyCode: 38))

    XCTAssertTrue(main.performKeyEquivalent(with: event))

    XCTAssertEqual(toggled, 1)
    XCTAssertEqual(jump.keyEquivalent, "")
  }

  /// In the app's own menu bar AppKit drops the key of an item inserted with
  /// one another item already holds: «Jump to Selection» goes first.
  func testCommandJStaysTheTerminalsInTheAppsMenuBar() throws {
    let main = mainMenu()
    let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
    find.submenu = NSMenu(title: "Find")
    let jump = NSMenuItem(
      title: "Jump to Selection",
      action: #selector(NSTextView.centerSelectionInVisibleArea(_:)), keyEquivalent: "j")
    find.submenu?.addItem(jump)
    let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    edit.submenu = NSMenu(title: "Edit")
    edit.submenu?.addItem(find)
    main.insertItem(edit, at: 1)
    let before = NSApp.mainMenu
    NSApp.mainMenu = main
    defer { NSApp.mainMenu = before }
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })

    menu.install(in: NSApp.mainMenu)

    XCTAssertEqual(menu.items[3].keyEquivalent, "j")
    XCTAssertEqual(jump.keyEquivalent, "")
  }

  /// Available only while the window says the centre shows a console with a
  /// job: over a page ⌘J goes nowhere and the menu says so.
  func testTheTerminalItemFollowsTheWindow() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)
    let view = try XCTUnwrap(main.items[2].submenu?.items)
    let item = view[3]
    let others = [view[0], view[1], try XCTUnwrap(view[2].submenu?.items[1])]

    XCTAssertFalse(menu.validateMenuItem(item))
    menu.setTerminalAvailable(true)
    XCTAssertTrue(menu.validateMenuItem(item))
    menu.setTerminalAvailable(false)
    XCTAssertFalse(menu.validateMenuItem(item))
    for other in others { XCTAssertTrue(menu.validateMenuItem(other), other.title) }
  }

  /// «Animation» after the terminal: ticked while the signs move, as they do
  /// until the window says otherwise, and a press asks the window to switch.
  /// Hidden while the window keeps its signs still (the owner's word of
  /// 2026-11-21): a step of a sign redraws the whole window on macOS.
  func testTheAnimationItemIsTickedAsTheWindowSays() throws {
    let main = mainMenu()
    var toggled = 0
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onToggleAnimation: { toggled += 1 })
    menu.install(in: main)
    let item = try XCTUnwrap(main.items[2].submenu?.items[5])

    XCTAssertEqual(item.title, "Animation")
    XCTAssertTrue(item.isHidden, "kept for the day a frame redraws a part")
    XCTAssertEqual(item.state, .on)
    XCTAssertTrue(menu.validateMenuItem(item))
    _ = item.target?.perform(item.action, with: item)
    XCTAssertEqual(toggled, 1)
    XCTAssertEqual(item.state, .on, "the window says, not the press")
    menu.setSignsMove(false)
    XCTAssertEqual(item.state, .off)
    menu.setSignsMove(true)
    XCTAssertEqual(item.state, .on)
  }

  /// «Signs» right after «Animation», with «Robots» and «Cups» under it: the
  /// tick is on robots until the window says otherwise, a press asks the
  /// window and leaves the tick, and the window's word moves it.
  func testTheSignsSubmenuIsTickedAsTheWindowSays() throws {
    let main = mainMenu()
    var chosen: [SignStyle] = []
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onChooseSigns: { chosen.append($0) })
    menu.install(in: main)
    let signs = try XCTUnwrap(main.items[2].submenu?.items[6])
    let sub = try XCTUnwrap(signs.submenu?.items)

    XCTAssertEqual(signs.title, "Signs")
    XCTAssertEqual(sub.map(\.title), ["Robots", "Cups"])
    XCTAssertEqual(sub.map(\.state), [.on, .off])
    _ = sub[1].target?.perform(sub[1].action, with: sub[1])
    XCTAssertEqual(chosen, [.cups])
    XCTAssertEqual(sub.map(\.state), [.on, .off], "the window says, not the press")
    menu.setSignStyle(.cups)
    XCTAssertEqual(sub.map(\.state), [.off, .on])
    menu.setSignStyle(.robots)
    XCTAssertEqual(sub.map(\.state), [.on, .off])
  }

  /// Every item of ours wears a sign beside its words, as macOS 26 gives the
  /// nib's own: the owner's «добавь значки в системное меню к надписям» of
  /// 2026-10-29. The robots and the cups wear their own, drawn as the panel
  /// draws them, templates so they take the item's colour.
  func testEveryItemOfOursWearsASign() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)

    let file = try XCTUnwrap(main.items[1].submenu?.items)
    let view = try XCTUnwrap(main.items[2].submenu?.items)
    let panels = try XCTUnwrap(view[2].submenu?.items)
    let signs = try XCTUnwrap(view[6].submenu?.items)
    for item in file + Array(view.prefix(7)) + panels + signs where !item.isSeparatorItem {
      XCTAssertNotNil(item.image, item.title)
    }
    let preferences = try XCTUnwrap(main.items[0].submenu?.items.first)
    XCTAssertNotNil(preferences.image, preferences.title)
    XCTAssertEqual(signs.map { $0.image?.isTemplate }, [true, true])
    // The tabs wear their signs, and each item after them its own: they are handed out by place, and an item
    // gone gave the next its sign.
    let worn =
      Array(zip(panels, ViewMenu.tabs.map(\.sign))) + [
        (view[3], "rectangle.bottomthird.inset.filled"),
        (view[4], "clock.arrow.circlepath"),
        (view[5], "sparkles"),
      ]
    for (item, sign) in worn {
      let symbol = try XCTUnwrap(NSImage(systemSymbolName: sign, accessibilityDescription: nil))
      XCTAssertEqual(
        item.image?.tiffRepresentation,
        MenuImage.evened(symbol, centringInk: true).tiffRepresentation,
        "\(item.title): \(sign)")
    }
    XCTAssertNotEqual(
      signs[0].image?.tiffRepresentation, signs[1].image?.tiffRepresentation,
      "a robot and a cup")
  }

  /// Every sign of ours in the menus looks one size: it weighs
  /// [MenuImage.target], give a tenth, in one canvas. They came from 129
  /// square points, the cup, to 198, the folder with a plus: the owner's
  /// «посмотри размеры значков в меню, сейчас они все выглядят разного
  /// размера» of 2026-11-02.
  func testEverySignOfOursInTheMenusLooksOneSize() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)

    let file = try XCTUnwrap(main.items[1].submenu?.items)
    let view = try XCTUnwrap(main.items[2].submenu?.items)
    let panels = try XCTUnwrap(view[2].submenu?.items)
    let signs = try XCTUnwrap(view[6].submenu?.items)
    let preferences = try XCTUnwrap(main.items[0].submenu?.items.first)
    let items = (file + Array(view.prefix(7)) + panels + signs + [preferences]).filter {
      !$0.isSeparatorItem
    }
    XCTAssertGreaterThanOrEqual(items.count, 15)
    for item in items {
      let image = try XCTUnwrap(item.image, item.title)
      XCTAssertEqual(image.size, MenuImage.canvas, item.title)
      XCTAssertTrue(image.isTemplate, item.title)
      let ink = MenuImage.measure(image)
      XCTAssertEqual(
        MenuImage.weight(ink), MenuImage.target, accuracy: MenuImage.target / 10, item.title)
      // All of it inside the canvas, none cut off at an edge.
      XCTAssertGreaterThan(ink.box.minX, 0, item.title)
      XCTAssertGreaterThan(ink.box.minY, 0, item.title)
      XCTAssertLessThan(ink.box.maxX, MenuImage.canvas.width, item.title)
      XCTAssertLessThan(ink.box.maxY, MenuImage.canvas.height, item.title)
    }
  }

  private static func allItems(of menu: NSMenu) -> [NSMenuItem] {
    menu.items.flatMap { [$0] + ($0.submenu.map(allItems(of:)) ?? []) }
  }

  /// The list of the changes the centre shows (task 483), the last under
  /// «Panels»: always in the menu, grey until the window says the centre
  /// shows some.
  func testTheChangesItemIsGreyWithoutChanges() throws {
    let main = mainMenu()
    var toggled: [String] = []
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { toggled.append($0) })
    menu.install(in: main)
    let item = try XCTUnwrap(main.items[2].submenu?.items[2].submenu?.items.last)

    XCTAssertEqual(item.title, "Changes")
    XCTAssertEqual(item.keyEquivalent, "c")
    XCTAssertEqual(item.keyEquivalentModifierMask, [.control, .command])
    XCTAssertFalse(item.isHidden)
    XCTAssertFalse(menu.validateMenuItem(item))
    menu.setChanges(available: true)
    XCTAssertTrue(menu.validateMenuItem(item))
    _ = item.target?.perform(item.action, with: item)
    XCTAssertEqual(toggled, ["changes"])
    menu.setChanges(available: false)
    XCTAssertFalse(item.isHidden)
    XCTAssertFalse(menu.validateMenuItem(item))
  }

  /// The tabs' words come from Dart, the words their buttons say.
  func testTheTabsWordsFollowTheLanguage() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)
    var labels = ViewMenuLabels.english
    labels.health = "Здоровье"

    menu.apply(labels)

    let items = try XCTUnwrap(main.items[2].submenu?.items)
    let panels = try XCTUnwrap(items[2].submenu?.items)
    XCTAssertEqual(
      panels.map(\.title),
      ["Здоровье", "Explorer", "Source Control", "Tracker", "Routines", "Queues", "Changes"])
    XCTAssertEqual(items[5].title, "Animation")
    XCTAssertEqual(items[6].title, "Signs")
  }

  /// Task 663: «Panels» is the column's, in its order, with the panels the
  /// owner made; the tabs keep their items, and so their keys and words.
  func testThePanelsFollowTheColumn() throws {
    let main = mainMenu()
    var toggled: [String] = []
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { toggled.append($0) })
    menu.install(in: main)
    let panels = try XCTUnwrap(main.items[2].submenu?.items[2].submenu)
    let own = MenuPanel(id: "own:00000001", title: "Monitoring", symbol: "gauge")
    let tabs = ["tracker", "health", "explorer", "source", "routines", "queues"].map {
      MenuPanel(id: $0, title: nil, symbol: nil)
    }

    menu.setPanels([tabs[0], own] + tabs.dropFirst())

    XCTAssertEqual(
      panels.items.map(\.title),
      [
        "Tracker", "Monitoring", "Health", "Explorer", "Source Control", "Routines", "Queues",
        "Changes",
      ])
    XCTAssertEqual(panels.items.map(\.keyEquivalent), ["t", "", "h", "e", "g", "s", "u", "c"])
    XCTAssertNotNil(panels.items[1].image)
    _ = panels.items[1].target?.perform(panels.items[1].action, with: panels.items[1])
    XCTAssertEqual(toggled, ["own:00000001"])

    var labels = ViewMenuLabels.english
    labels.health = "Здоровье"
    menu.apply(labels)
    menu.setKeys(["keys.tab_tracker": nil])
    menu.setPanels([MenuPanel(id: own.id, title: "Watch", symbol: "star")] + tabs)

    XCTAssertEqual(Array(panels.items.map(\.title).prefix(3)), ["Watch", "Tracker", "Здоровье"])
    XCTAssertEqual(Array(panels.items.map(\.keyEquivalent).prefix(3)), ["", "", "h"])

    menu.setPanels(tabs)

    XCTAssertEqual(panels.items.count, 7)
    XCTAssertFalse(panels.items.contains { $0.title == "Watch" })
  }

  /// ⌘, opens the settings, in the centre. The nib has the item and nothing
  /// behind it.
  func testCommandCommaOpensTheSettings() throws {
    let main = mainMenu()
    var opened: [String] = []
    let menu = ViewMenu(onOpenSection: { opened.append($0) }, onToggleTab: { _ in })

    menu.install(in: main)

    let preferences = try XCTUnwrap(main.items[0].submenu?.items.first)
    _ = preferences.target?.perform(preferences.action, with: preferences)
    XCTAssertEqual(opened, ["settings"])
  }

  /// Section 7 of `2026-10-17-new-session-dialog-design.md`: ⌘N asks the
  /// window for a new session with no folder, from a «File» menu right after
  /// the app menu, where macOS keeps it. The nib has none.
  func testTheFileMenuAsksForANewSessionOnCommandN() throws {
    let main = mainMenu()
    var opened: [String] = []
    var asked: [String?] = []
    let menu = ViewMenu(
      onOpenSection: { opened.append($0) }, onToggleTab: { _ in },
      onNewSession: { asked.append($0) })

    menu.install(in: main)

    XCTAssertEqual(main.items.map(\.title), ["saqlume", "File", "View", "Tools"])
    let items = try XCTUnwrap(main.items[1].submenu?.items)
    XCTAssertEqual(
      items.map(\.title),
      [
        "New Session…", "New Session in Folder", "New Terminal", "", "Open in Code Editor",
        "Show in Finder",
      ])
    XCTAssertEqual(items[0].keyEquivalent, "n")
    XCTAssertEqual(items[0].keyEquivalentModifierMask, .command)
    _ = items[0].target?.perform(items[0].action, with: items[0])
    XCTAssertEqual(asked, [nil])
    XCTAssertEqual(opened, [])
  }

  /// ⌘T asks the window for a terminal with no agent, from «File» after the
  /// two ways to a session. See
  /// `docs/records/2026-10-22-terminals-without-an-agent-design.md`.
  func testTheFileMenuAsksForATerminalOnCommandT() throws {
    let main = mainMenu()
    var asked = 0
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onNewTerminal: { asked += 1 })

    menu.install(in: main)

    let item = try XCTUnwrap(main.items[1].submenu?.items[2])
    XCTAssertEqual(item.title, "New Terminal")
    XCTAssertEqual(item.keyEquivalent, "t")
    XCTAssertEqual(item.keyEquivalentModifierMask, .command)
    _ = item.target?.perform(item.action, with: item)
    XCTAssertEqual(asked, 1)
  }

  /// «Tools» right after «View», the owner's word of 2026-11-09 «отдельное
  /// меню "Инструменты"»: its item hands the window the bundle's script of
  /// the versions of Claude Code and Codex, and says what Dart says.
  func testTheToolsMenuFollowsTheViewMenuAndHandsOverTheScript() throws {
    let main = mainMenu()
    var asked: [String] = []
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in },
      onAgentVersions: { asked.append($0) },
      agentVersionsScript: "/Apps/saqlume.app/Contents/Resources/agent-versions.sh")

    menu.install(in: main)
    menu.install(in: main)

    XCTAssertEqual(main.items.map(\.title), ["saqlume", "File", "View", "Tools"])
    XCTAssertEqual(main.items[3].submenu?.items.count, 3)
    let item = try XCTUnwrap(main.items[3].submenu?.items.first)
    XCTAssertEqual(item.title, "Claude and Codex Versions…")
    XCTAssertTrue(item.isEnabled)
    _ = item.target?.perform(item.action, with: item)
    XCTAssertEqual(asked, ["/Apps/saqlume.app/Contents/Resources/agent-versions.sh"])

    var words = ViewMenuLabels.english
    words.tools = "Инструменты"
    words.agentVersions = "Версии Claude и Codex…"
    menu.apply(words)
    XCTAssertEqual(main.items[3].title, "Инструменты")
    XCTAssertEqual(item.title, "Версии Claude и Codex…")
  }

  /// «Delete Tracker…» stands last in «Tools», out of the backlog's ⋯ by the
  /// owner's word of task 125 «"Удалить трекер" перенеси в Инструменты»:
  /// unavailable until the window names a project with a tracker, and its
  /// press asks the window. The project's name outlives new words.
  func testTheToolsMenuDeletesTheTrackerOfTheProjectTheWindowNames() throws {
    let main = mainMenu()
    var asked = 0
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onRemoveTracker: { asked += 1 })

    menu.install(in: main)

    let item = try XCTUnwrap(main.items[3].submenu?.items.last)
    XCTAssertEqual(item.title, "Delete Tracker…")
    XCTAssertFalse(item.isEnabled)
    menu.setTracker(title: "Delete the Tracker of saqlume…")
    XCTAssertEqual(item.title, "Delete the Tracker of saqlume…")
    XCTAssertTrue(item.isEnabled)
    var words = ViewMenuLabels.english
    words.removeTracker = "Удалить трекер…"
    menu.apply(words)
    XCTAssertEqual(item.title, "Delete the Tracker of saqlume…")
    _ = item.target?.perform(item.action, with: item)
    XCTAssertEqual(asked, 1)

    menu.setTracker(title: nil)
    XCTAssertEqual(item.title, "Удалить трекер…")
    XCTAssertFalse(item.isEnabled)
  }

  /// A bundle without the script has nothing to run: the item stands and is
  /// unavailable.
  func testWithoutTheScriptTheToolsItemIsUnavailable() throws {
    let main = mainMenu()
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, agentVersionsScript: nil)

    menu.install(in: main)

    let item = try XCTUnwrap(main.items[3].submenu?.items.first)
    XCTAssertFalse(item.isEnabled)
  }

  /// «Help» holds the journal's two items, the owner's word of 2026-11-14 «я
  /// хочу, чтобы при ошибке они могли прислать журнал логирования»: each
  /// asks its own, once however often the menu is installed, and says what
  /// Dart says.
  func testTheHelpMenuSavesAndRevealsTheLog() throws {
    let main = mainMenu()
    let helpItem = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
    let help = NSMenu(title: "Help")
    helpItem.submenu = help
    main.addItem(helpItem)
    var asked: [String] = []
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in },
      onSaveLog: { asked.append("save") }, onRevealLog: { asked.append("reveal") })

    menu.install(in: main, help: help)
    menu.install(in: main, help: help)

    XCTAssertEqual(help.items.map(\.title), ["Save Log…", "Show Log in Finder"])
    for item in help.items { _ = item.target?.perform(item.action, with: item) }
    XCTAssertEqual(asked, ["save", "reveal"])

    var words = ViewMenuLabels.english
    words.saveLog = "Сохранить журнал…"
    words.revealLog = "Показать журнал в Finder"
    words.logNotSaved = "Журнал не сохранён"
    menu.apply(words)
    XCTAssertEqual(help.items.map(\.title), ["Сохранить журнал…", "Показать журнал в Finder"])
    XCTAssertEqual(menu.logNotSaved, "Журнал не сохранён")
  }

  /// A bar with no «Help» of AppKit's leaves the app's own «Help» alone.
  func testABarOfItsOwnLeavesTheAppsHelpAlone() {
    let before = NSApp.helpMenu?.items.count
    ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in }).install(in: mainMenu())
    XCTAssertEqual(NSApp.helpMenu?.items.count, before)
  }

  /// The journal's folder is Dart's `errorLogPath`, under the HOME Dart
  /// reads, and the saved file is named by the minute it was saved.
  func testTheLogsPlaceAndName() {
    XCTAssertEqual(
      AppDelegate.errorLogFolder(environment: ["HOME": "/Users/ann"]).path,
      "/Users/ann/Library/Logs/Saqlume")
    var parts = DateComponents()
    (parts.year, parts.month, parts.day, parts.hour, parts.minute) = (2026, 11, 14, 9, 5)
    let moment = Calendar.current.date(from: parts)!
    XCTAssertEqual(AppDelegate.errorLogName(at: moment), "saqlume-log-2026-11-14-0905.jsonl.gz")
  }

  /// ⌘O and ⌥⌘R ask the window for the folder of the conversation in the
  /// console, in a code editor and in the Finder, from «File» after the
  /// terminal: unavailable until the window says there is one. See
  /// `docs/records/2026-10-24-open-in-editor-design.md`.
  func testTheFileMenuOpensTheConsolesFolderOnCommandOAndOptionCommandR() throws {
    let main = mainMenu()
    var asked: [String] = []
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in },
      onOpenInEditor: { asked.append("editor") }, onRevealFolder: { asked.append("finder") })

    menu.install(in: main)

    let items = try XCTUnwrap(main.items[1].submenu?.items)
    let editor = items[4]
    let finder = items[5]
    XCTAssertEqual(editor.keyEquivalent, "o")
    XCTAssertEqual(editor.keyEquivalentModifierMask, .command)
    XCTAssertEqual(finder.keyEquivalent, "r")
    XCTAssertEqual(finder.keyEquivalentModifierMask, [.option, .command])
    XCTAssertFalse(editor.isEnabled)
    XCTAssertFalse(finder.isEnabled)
    menu.setFolderItems(editor: false, finder: true)
    XCTAssertFalse(editor.isEnabled)
    XCTAssertTrue(finder.isEnabled)
    menu.setFolderItems(editor: true, finder: true)
    XCTAssertTrue(editor.isEnabled)
    _ = editor.target?.perform(editor.action, with: editor)
    _ = finder.target?.perform(finder.action, with: finder)
    XCTAssertEqual(asked, ["editor", "finder"])
  }

  /// Section 7 of the design: the recent folders stand under the second item,
  /// each under its title, and an item asks for a new session in its folder.
  /// A new list takes the old one's place.
  func testAnItemOfTheRecentFoldersAsksForASessionThere() throws {
    let main = mainMenu()
    var asked: [String?] = []
    let menu = ViewMenu(
      onOpenSection: { _ in }, onToggleTab: { _ in }, onNewSession: { asked.append($0) })
    menu.install(in: main)

    menu.setRecentFolders([
      (path: "/Users/owner/d/saqlume", title: "saqlume"),
      (path: "/Users/owner/d/kokjai", title: "kokjai"),
    ])

    let inFolder = try XCTUnwrap(main.items[1].submenu?.items[1])
    XCTAssertTrue(inFolder.isEnabled)
    let folders = try XCTUnwrap(inFolder.submenu?.items)
    XCTAssertEqual(folders.map(\.title), ["saqlume", "kokjai"])
    _ = folders[1].target?.perform(folders[1].action, with: folders[1])
    XCTAssertEqual(asked, ["/Users/owner/d/kokjai"])

    menu.setRecentFolders([(path: "/Users/owner/d/tez", title: "tez")])
    XCTAssertEqual(inFolder.submenu?.items.map(\.title), ["tez"])
  }

  /// Section 7 of the design: with no folder to offer, the item stays in its
  /// place and is unavailable — at first, and once the list is empty again.
  func testWithNoRecentFolderTheItemIsUnavailable() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)
    let file = try XCTUnwrap(main.items[1].submenu)
    let inFolder = try XCTUnwrap(file.items[1])

    XCTAssertFalse(file.autoenablesItems)
    XCTAssertFalse(inFolder.isEnabled)
    XCTAssertTrue(file.items[0].isEnabled, "⌘N stands whatever the list is")

    menu.setRecentFolders([(path: "/Users/owner/d/tez", title: "tez")])
    menu.setRecentFolders([])

    XCTAssertFalse(inFolder.isEnabled)
    XCTAssertEqual(inFolder.submenu?.items.count, 0)
  }

  /// Review focus 5: the words come from Dart and change with the language.
  func testTheViewMenuTakesTheWordsItIsHanded() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })
    menu.install(in: main)

    menu.apply(
      ViewMenuLabels(
        overview: "Обзор", alerts: "Происшествия",
        health: "Здоровье", preferences: "Настройки…",
        quit: "Выйти из saqlume", file: "Файл", newSession: "Новая сессия…",
        newSessionInFolder: "Новая сессия в папке", terminal: "Терминал",
        history: "Беседа",
        newTerminal: "Новый терминал",
        animation: "Анимация", signs: "Значки",
        robots: "Роботы", cups: "Чашки",
        openInEditor: "Открыть в редакторе кода", revealInFinder: "Показать в Finder",
        explorer: "Проводник", source: "Source Control", tracker: "Трекер",
        routines: "Сценарии", queues: "Очереди", changesTab: "Изменения", panels: "Панели"))

    let items = try XCTUnwrap(main.items[2].submenu?.items)
    XCTAssertEqual(
      items.prefix(6).map(\.title),
      ["Обзор", "Происшествия", "Панели", "Терминал", "Беседа", "Анимация"])
    XCTAssertEqual(items[2].submenu?.title, "Панели")
    XCTAssertEqual(
      items[2].submenu?.items.map(\.title),
      ["Здоровье", "Проводник", "Source Control", "Трекер", "Сценарии", "Очереди", "Изменения"])
    let signs = try XCTUnwrap(items[6])
    XCTAssertEqual(signs.title, "Значки")
    XCTAssertEqual(signs.submenu?.items.map(\.title), ["Роботы", "Чашки"])
    XCTAssertEqual(main.items[0].submenu?.items.first?.title, "Настройки…")
    // The app menu's ⌘Q in the window's words, as the rest of the menu.
    XCTAssertEqual(main.items[0].submenu?.items.last?.title, "Выйти из saqlume")
    XCTAssertEqual(main.items[1].title, "Файл")
    XCTAssertEqual(main.items[1].submenu?.title, "Файл")
    XCTAssertEqual(
      main.items[1].submenu?.items.map(\.title),
      [
        "Новая сессия…", "Новая сессия в папке", "Новый терминал", "",
        "Открыть в редакторе кода", "Показать в Finder",
      ])
    XCTAssertEqual(main.items[1].submenu?.items[1].submenu?.title, "Новая сессия в папке")
  }

  /// Installed twice — a second launch notification, a retry — is still one
  /// set of items.
  func testInstallingTwiceAddsNothing() throws {
    let main = mainMenu()
    let menu = ViewMenu(onOpenSection: { _ in }, onToggleTab: { _ in })

    menu.install(in: main)
    menu.install(in: main)

    XCTAssertEqual(main.items.count, 4)
    XCTAssertEqual(try XCTUnwrap(main.items[1].submenu?.items).count, 6)
    XCTAssertEqual(try XCTUnwrap(main.items[2].submenu?.items).count, 9)
    XCTAssertEqual(try XCTUnwrap(main.items[3].submenu?.items).count, 3)
  }
}

/// The About panel: AppKit's own, with what the window hands it under the
/// version.
final class AboutPanelTests: XCTestCase {
  private func mainMenu() -> NSMenu {
    let main = NSMenu()
    let app = NSMenuItem(title: "saqlume", action: nil, keyEquivalent: "")
    app.submenu = NSMenu(title: "saqlume")
    app.submenu?.addItem(
      NSMenuItem(
        title: "About saqlume",
        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""))
    main.addItem(app)
    return main
  }

  /// The owner's word of 2026-10-17: when the build and its helper were made
  /// moved here from the foot of the left side.
  func testTheAboutItemShowsTheLinesTheWindowHanded() throws {
    let main = mainMenu()
    var shown: [[NSApplication.AboutPanelOptionKey: Any]] = []
    let panel = AboutPanel(present: { shown.append($0) })

    panel.install(in: main)
    panel.take(["Сборка 17 окт., 12:49", "Helper 17 окт., 12:53"])
    let about = try XCTUnwrap(main.items[0].submenu?.items.first)
    _ = about.target?.perform(about.action, with: about)

    XCTAssertEqual(shown.count, 1)
    let credits = try XCTUnwrap(shown.first?[.credits] as? NSAttributedString)
    XCTAssertEqual(credits.string, "Сборка 17 окт., 12:49\nHelper 17 окт., 12:53")
  }

  /// The owner's word of 2026-10-28: the tagline joins the name on its line,
  /// and the version line stays AppKit's. A release is handed nothing, and
  /// its panel has no credits.
  func testTheNameCarriesTheTaglineAndAReleaseHasNoCredits() throws {
    let main = mainMenu()
    var shown: [[NSApplication.AboutPanelOptionKey: Any]] = []
    let panel = AboutPanel(present: { shown.append($0) })

    panel.install(in: main)
    let about = try XCTUnwrap(main.items[0].submenu?.items.first)
    _ = about.target?.perform(about.action, with: about)

    XCTAssertEqual(shown.count, 1)
    let options = try XCTUnwrap(shown.first)
    XCTAssertEqual(options[.applicationName] as? String, "saqlume · coding agent console")
    XCTAssertNil(options[.credits])
    XCTAssertNil(options[.applicationVersion])
    XCTAssertNil(options[.version])
  }
}

/// The folder panel: what it lets the owner pick, and what it answers.
final class FolderChooserTests: XCTestCase {
  /// The page asks for a folder to start in; the settings ask for a login's
  /// folder, whose name starts with a dot.
  func testThePanelChoosesOneFolderAndNoFile() {
    var panels: [NSOpenPanel] = []
    let chooser = FolderChooser(present: { panel, _ in panels.append(panel) })

    chooser.choose(hidden: false) { _ in }
    chooser.choose(hidden: true) { _ in }

    XCTAssertEqual(panels.count, 2)
    for panel in panels {
      XCTAssertFalse(panel.canChooseFiles)
      XCTAssertTrue(panel.canChooseDirectories)
      XCTAssertFalse(panel.allowsMultipleSelection)
    }
    XCTAssertEqual(panels.map(\.showsHiddenFiles), [false, true])
  }

  /// Rule 8 of `2026-10-17-new-session-dialog-plan.md`: the window says
  /// where the panel opens — a section's folder, the folder the logins share.
  func testThePanelOpensWhereItIsAskedTo() {
    var panels: [NSOpenPanel] = []
    let chooser = FolderChooser(present: { panel, _ in panels.append(panel) })

    chooser.choose(hidden: false, startingAt: "/Applications") { _ in }

    XCTAssertEqual(panels.count, 1)
    XCTAssertEqual(panels.first?.directoryURL?.path, "/Applications")
  }

  /// The path without a slash at the end, as the owner's aliases write it:
  /// Claude Code finds a login's Keychain entry by this very text.
  func testTheChosenFolderIsGivenAsItsPathAndACancelAsNothing() {
    var urls: [URL?] = [
      URL(fileURLWithPath: "/Users/owner/.claude-auth-1", isDirectory: true), nil,
    ]
    var answers: [String?] = []
    let chooser = FolderChooser(present: { _, done in done(urls.removeFirst()) })

    chooser.choose(hidden: true) { answers.append($0) }
    chooser.choose(hidden: false) { answers.append($0) }

    XCTAssertEqual(answers, ["/Users/owner/.claude-auth-1", nil])
  }
}

/// What the app writes down between launches, in a defaults domain of each
/// case's own: the real one has the owner's theme and layout in it.
final class AppMemoryTests: XCTestCase {
  private func memory(
    _ name: String = #function, keepsLayout: Bool = true
  ) -> (AppMemory, UserDefaults) {
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return (AppMemory(defaults: defaults, keepsLayout: keepsLayout), defaults)
  }

  func testTheLayoutIsWhatWasLastWritten() {
    let (memory, _) = memory()
    XCTAssertNil(memory.windowLayout)

    memory.rememberWindowLayout("{\"version\":1}")

    XCTAssertEqual(memory.windowLayout, "{\"version\":1}")
  }

  /// The launches are the window's own text too, under a key of their own.
  func testTheLaunchMemoryIsWhatWasLastWritten() {
    let (memory, defaults) = memory()
    XCTAssertNil(memory.launchMemory())

    memory.rememberLaunchMemory("{\"seeded\":true}")

    XCTAssertEqual(memory.launchMemory(), "{\"seeded\":true}")
    XCTAssertEqual(defaults.string(forKey: "launchMemory"), "{\"seeded\":true}")
  }

  /// The bottom terminals are the window's own text too, under a key of
  /// their own.
  func testTheBottomTerminalsAreWhatWasLastWritten() {
    let (memory, defaults) = memory()
    XCTAssertNil(memory.bottomTerminals())

    memory.rememberBottomTerminals("{\"jobs\":{}}")

    XCTAssertEqual(memory.bottomTerminals(), "{\"jobs\":{}}")
    XCTAssertEqual(defaults.string(forKey: "bottomTerminals"), "{\"jobs\":{}}")
  }

  /// «Remove local data» takes how the bottom terminals were left, with the
  /// rest of the window's memory.
  func testForgettingTheWindowForgetsTheBottomTerminals() {
    let (memory, defaults) = memory()
    memory.rememberBottomTerminals("{\"jobs\":{}}")

    memory.forgetWindow()

    XCTAssertNil(defaults.string(forKey: "bottomTerminals"))
  }

  /// The test host reads, writes and takes away none of the owner's.
  func testAMemoryThatKeepsNoLayoutLeavesTheOwnersBottomTerminalsAlone() {
    let (memory, defaults) = memory(keepsLayout: false)
    defaults.set("{\"jobs\":{}}", forKey: "bottomTerminals")

    XCTAssertNil(memory.bottomTerminals())
    memory.rememberBottomTerminals("{}")
    memory.forgetWindow()

    XCTAssertEqual(defaults.string(forKey: "bottomTerminals"), "{\"jobs\":{}}")
  }

  /// The keys of the panel are kept: renamed, the window would forget the
  /// owner's theme on the first launch of this build.
  func testTheThemeAndTheMadeUpDayKeepThePanelsKeys() {
    let (memory, defaults) = memory()

    memory.rememberTheme("dark")
    defaults.set(true, forKey: "compactMadeUpCharts")

    XCTAssertEqual(defaults.string(forKey: "compactPanelTheme"), "dark")
    XCTAssertEqual(memory.rememberedTheme, "dark")
    XCTAssertTrue(memory.showsMadeUpCharts)
  }

  /// «Remove local data» takes the window's own memory — its layout, its
  /// frame and its launches — and leaves the theme and the made-up day, as it
  /// did before.
  func testForgettingTheWindowLeavesTheThemeAndTheMadeUpDay() {
    let (memory, defaults) = memory()
    memory.rememberTheme("light")
    defaults.set(true, forKey: "compactMadeUpCharts")
    memory.rememberWindowLayout("{}")
    memory.rememberLaunchMemory("{}")
    defaults.set("0 0 1200 760 0 0 1920 1080", forKey: "NSWindow Frame SaqlumeWindow")

    memory.forgetWindow()

    XCTAssertNil(memory.windowLayout)
    XCTAssertNil(defaults.string(forKey: "NSWindow Frame SaqlumeWindow"))
    XCTAssertNil(defaults.string(forKey: "launchMemory"))
    XCTAssertEqual(memory.rememberedTheme, "light")
    XCTAssertTrue(memory.showsMadeUpCharts)
  }

  /// A memory that keeps no layout reads none that is there, writes none and
  /// takes none away: the layout, the frame and the launches stay the
  /// owner's.
  func testAMemoryThatKeepsNoLayoutLeavesTheOwnersAlone() {
    let (memory, defaults) = memory(keepsLayout: false)
    defaults.set("{\"centre_job\":\"19826431\"}", forKey: "windowLayout")
    defaults.set("0 0 1200 760 0 0 1920 1080", forKey: "NSWindow Frame SaqlumeWindow")
    defaults.set("{\"seeded\":true}", forKey: "launchMemory")

    XCTAssertNil(memory.windowLayout)
    XCTAssertNil(memory.launchMemory())
    memory.rememberWindowLayout("{}")
    memory.rememberLaunchMemory("{}")
    memory.forgetWindow()

    XCTAssertEqual(defaults.string(forKey: "windowLayout"), "{\"centre_job\":\"19826431\"}")
    XCTAssertEqual(
      defaults.string(forKey: "NSWindow Frame SaqlumeWindow"), "0 0 1200 760 0 0 1920 1080")
    XCTAssertEqual(defaults.string(forKey: "launchMemory"), "{\"seeded\":true}")
  }

  func testAThemeAsksForTheAppearanceItNames() {
    XCTAssertEqual(AppMemory.appearance(for: "dark")?.name, .darkAqua)
    XCTAssertEqual(AppMemory.appearance(for: "light")?.name, .aqua)
    XCTAssertNil(AppMemory.appearance(for: "system"))
    XCTAssertNil(AppMemory.appearance(for: nil))
  }
}

/// A view that only remembers what it was told about tracking, so the rule can
/// be checked without a Flutter engine.
private final class MouseTrackingSpy: MouseTrackingView {
  var mouseTrackingMode: FlutterMouseTrackingMode = .inKeyWindow
}

/// What the window writes down about full screen and about where its presses
/// land: on 2026-10-16 it took no presses after leaving full screen, and the
/// journal could not say whether they reached it.
final class WindowWitnessTests: XCTestCase {
  private func window() -> (NSWindow, NSView) {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let flutter = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    window.contentView = flutter
    return (window, flutter)
  }

  private func press(at point: NSPoint, in window: NSWindow) throws -> NSEvent {
    try XCTUnwrap(
      NSEvent.mouseEvent(
        with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
        pressure: 1))
  }

  /// The view that took a press is named by its class alone, with whether it
  /// is Flutter's: a press another view takes never reaches the window's rows.
  func testAPressIsNamedByTheViewThatTookIt() {
    let flutter = NSView()
    let inner = PressTaker()
    flutter.addSubview(inner)

    XCTAssertEqual(
      WindowWitness.pressLine(taker: inner, flutter: flutter, fullScreen: false),
      "press: PressTaker, Flutter's")
    XCTAssertEqual(
      WindowWitness.pressLine(taker: PressTaker(), flutter: flutter, fullScreen: true),
      "press: PressTaker, not Flutter's, full screen")
    XCTAssertEqual(
      WindowWitness.pressLine(taker: nil, flutter: flutter, fullScreen: false),
      "press: nothing, not Flutter's")
    // Command held, as AppKit saw it: a Command-click that opened nothing
    // and wrote no `cmd-click` of Flutter's is one Flutter took for a plain
    // click (the owner on 2026-11-30, «добавь запись cmd-клика в журнал
    // окна»).
    XCTAssertEqual(
      WindowWitness.pressLine(
        taker: inner, flutter: flutter, fullScreen: false, command: true),
      "press: PressTaker, Flutter's, Command")
  }

  /// A press in the middle of the window is asked of the window's own frame
  /// view, as AppKit asks it before delivering the press.
  func testAPressInTheWindowIsWrittenDown() throws {
    let (window, flutter) = window()
    var lines: [String] = []
    let witness = WindowWitness(write: { lines.append($0) })
    witness.watch(window, flutter: flutter)

    witness.pressed(try press(at: NSPoint(x: 200, y: 100), in: window))
    witness.pressed(try press(at: NSPoint(x: 200, y: 100), in: self.window().0))

    XCTAssertEqual(lines, ["press: NSView, Flutter's"])
  }

  /// Entering and leaving full screen are written with the window's size and
  /// the size Flutter's view was given, so a view left at the size of the
  /// screen shows.
  func testFullScreenIsWrittenWithTheSizesOnEachSide() {
    let (window, flutter) = window()
    var lines: [String] = []
    let witness = WindowWitness(write: { lines.append($0) })
    witness.watch(window, flutter: flutter)

    NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
    NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
    NotificationCenter.default.post(
      name: NSWindow.didExitFullScreenNotification, object: self.window().0)

    XCTAssertEqual(
      lines,
      [
        "full screen: will enter, window 400×300, flutter 400×300",
        "full screen: did exit, window 400×300, flutter 400×300",
      ])
  }
}

/// A view with a name of its own, to tell it from the frame's in a line.
private final class PressTaker: NSView {}

/// AppKit's tooltips of the app: the consent plaque's.
final class ToolTipsTests: XCTestCase {
  /// The launched app's tooltips wait 600 ms, not AppKit's 1.5 s. Read from
  /// AppKit's own tooltip manager, the one that times them: a default
  /// registered after it was built does not reach it.
  func testTheAppsTooltipsWaitAsLongAsTheDashboards() throws {
    let manager = try XCTUnwrap(NSClassFromString("NSToolTipManager"))
    let shared = try XCTUnwrap(
      (manager as? NSObject.Type)?.perform(NSSelectorFromString("sharedToolTipManager"))?
        .takeUnretainedValue())
    let ivar = try XCTUnwrap(class_getInstanceVariable(manager, "_toolTipDelay"))
    let delay = Unmanaged.passUnretained(shared).toOpaque()
      .advanced(by: ivar_getOffset(ivar)).assumingMemoryBound(to: Double.self).pointee
    XCTAssertEqual(delay, Double(ToolTips.delay) / 1000, accuracy: 0.001)
  }
}

/// «Edit» of the menu bar: each of its six items sent to the window by name,
/// whatever has the focus, and nothing left in it that nothing answers.
final class EditMenuTests: XCTestCase {
  private static let nibItems: [(String, String, String)] = [
    ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
    ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"),
  ]

  func testEachItemIsSentToTheWindowByName() throws {
    let main = NSMenu()
    let edit = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    edit.submenu = NSMenu(title: "Edit")
    for (title, action, key) in Self.nibItems {
      edit.submenu?.addItem(NSMenuItem(title: title, action: Selector(action), keyEquivalent: key))
    }
    // What macOS adds to the menu is left as macOS made it.
    let dictation = NSMenuItem(
      title: "Start Dictation…", action: Selector(("startDictation:")), keyEquivalent: "")
    edit.submenu?.addItem(dictation)
    main.addItem(edit)
    var sent: [String] = []
    let menu = EditMenu { sent.append($0) }

    menu.install(in: main)
    // Installed twice, as a second launch of the delegate would: one «Find».
    menu.install(in: main)

    let items = try XCTUnwrap(edit.submenu?.items)
    let finds = try XCTUnwrap(menu.find.submenu?.items)
    // Right after Select All, above what macOS has added already.
    XCTAssertTrue(items[Self.nibItems.count].isSeparatorItem)
    XCTAssertTrue(items[Self.nibItems.count + 1] === menu.find)
    XCTAssertTrue(items.last === dictation)
    XCTAssertEqual(items.filter { $0 === menu.find }.count, 1)
    for item in Array(items.prefix(Self.nibItems.count)) + finds {
      XCTAssertTrue(item.target === menu, item.title)
      XCTAssertTrue(menu.validateMenuItem(item), item.title)
      _ = item.target?.perform(item.action, with: item)
    }
    XCTAssertEqual(
      sent,
      ["undo", "redo", "cut", "copy", "paste", "selectAll", "find", "findNext", "findPrevious"])
    XCTAssertEqual(finds.map(\.keyEquivalent), ["f", "g", "g"])
    XCTAssertEqual(
      finds.map(\.keyEquivalentModifierMask), [.command, .command, [.command, .shift]])
    XCTAssertNil(dictation.target)
    XCTAssertEqual(dictation.action, Selector(("startDictation:")))
  }

  /// The app's own bar, from the nib: the six items and their keys, sent to
  /// the window, and none of the template's items that nothing answered.
  func testTheAppsEditMenuHoldsOnlyWhatTheWindowAnswers() throws {
    let bar = try XCTUnwrap(NSApp.mainMenu)
    let edit = try XCTUnwrap(
      bar.items.lazy.compactMap(\.submenu).first { menu in
        menu.items.contains { $0.target is EditMenu }
      })
    let ours = edit.items.filter { $0.target is EditMenu }
    XCTAssertEqual(ours.map(\.title), Self.nibItems.map(\.0))
    XCTAssertEqual(ours.map(\.keyEquivalent), Self.nibItems.map(\.2))
    // «Find» is the host's own, right after Select All, whatever macOS adds.
    let selectAll = try XCTUnwrap(edit.items.lastIndex { $0.target is EditMenu })
    XCTAssertTrue(edit.items[selectAll + 1].isSeparatorItem)
    let find = edit.items[selectAll + 2]
    let finds = try XCTUnwrap(find.submenu?.items)
    XCTAssertEqual(finds.map(\.keyEquivalent), ["f", "g", "g"])
    XCTAssertTrue(finds.allSatisfy { $0.target is EditMenu })
    let gone = [
      "Spelling and Grammar", "Substitutions", "Transformations", "Speech",
      "Paste and Match Style", "Delete",
    ]
    for title in gone {
      XCTAssertNil(edit.items.first { $0.title == title }, title)
    }
  }

  /// macOS adds Emoji & Symbols to the menu it knows for «Edit»: by its title
  /// in the system's language, the nib's only in English, or by an item with
  /// AppKit's own action. Taken over before macOS looked, the menu was
  /// neither on a Russian Mac, and the item was gone (task 523). The scheme
  /// runs the host in Russian, or an English machine would never see it.
  func testMacOSAddsEmojiAndSymbolsToTheAppsEditMenu() throws {
    XCTAssertEqual(
      Bundle.main.preferredLocalizations.first, "ru", "the scheme's test language is gone")
    let bar = try XCTUnwrap(NSApp.mainMenu)
    let edit = try XCTUnwrap(
      bar.items.lazy.compactMap(\.submenu).first { menu in
        menu.items.contains { $0.target is EditMenu }
      })
    // One to see: the others AppKit adds hidden, for the item's other keys.
    let shown = edit.items.indices.filter {
      edit.items[$0].action == #selector(NSApplication.orderFrontCharacterPalette(_:))
        && !edit.items[$0].isHidden
    }
    XCTAssertEqual(shown.count, 1)
    let find = try XCTUnwrap(
      edit.items.firstIndex { item in
        item.submenu?.items.contains { $0.target is EditMenu } ?? false
      })
    XCTAssertGreaterThan(try XCTUnwrap(shown.first), find)
  }
}

/// The menu bar in the app's language: the nib's items, found before the
/// Edit menu and the About panel take them over, retitled by what Dart says.
final class MenuBarWordsTests: XCTestCase {
  static let russian: [String: String] = [
    "about": "О программе saqlume", "services": "Службы", "hide": "Скрыть saqlume",
    "hideOthers": "Скрыть остальные", "showAll": "Показать все", "edit": "Правка",
    "undo": "Отменить", "redo": "Повторить", "cut": "Вырезать", "copy": "Скопировать",
    "paste": "Вставить", "selectAll": "Выбрать все", "findMenu": "Найти", "find": "Найти…",
    "findNext": "Найти далее", "findPrevious": "Найти ранее", "view": "Вид", "window": "Окно",
    "close": "Закрыть", "minimize": "Убрать в Dock", "zoom": "Изменить масштаб",
    "bringAllToFront": "Все окна — на передний план", "help": "Справка",
  ]

  /// The nib's bar as `flutter create` left it and 2026-10-24 trimmed it.
  private func nibBar() -> (main: NSMenu, help: NSMenu) {
    let main = NSMenu()
    func menu(_ title: String, _ items: [(String, Selector?)]) -> NSMenu {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.submenu = NSMenu(title: title)
      for (title, action) in items {
        let entry =
          title == "-"
          ? NSMenuItem.separator() : NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.submenu?.addItem(entry)
      }
      main.addItem(item)
      return item.submenu!
    }
    let app = menu(
      "saqlume",
      [
        ("About saqlume", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
        ("Preferences…", nil), ("Services", nil),
        ("Hide saqlume", #selector(NSApplication.hide(_:))),
        ("Hide Others", #selector(NSApplication.hideOtherApplications(_:))),
        ("Show All", #selector(NSApplication.unhideAllApplications(_:))),
        ("Quit saqlume", #selector(NSApplication.terminate(_:))),
      ])
    app.items[2].submenu = NSMenu(title: "Services")
    _ = menu(
      "Edit",
      [
        ("Undo", Selector(("undo:"))), ("Redo", Selector(("redo:"))),
        ("Cut", #selector(NSText.cut(_:))), ("Copy", #selector(NSText.copy(_:))),
        ("Paste", #selector(NSText.paste(_:))), ("Select All", #selector(NSText.selectAll(_:))),
      ])
    _ = menu("View", [("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)))])
    _ = menu(
      "Window",
      [
        ("Close", #selector(NSWindow.performClose(_:))),
        ("Minimize", #selector(NSWindow.performMiniaturize(_:))),
        ("Zoom", #selector(NSWindow.performZoom(_:))), ("-", nil),
        ("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
      ])
    let help = menu("Help", [])
    return (main, help)
  }

  func testEveryItemOfTheNibSpeaksTheWordItIsHanded() throws {
    let (main, help) = nibBar()
    let words = MenuBarWords()
    words.install(in: main, help: help)
    // What takes the items over afterwards changes their actions, not where
    // they are.
    let edit = EditMenu { _ in }
    edit.install(in: main)
    words.install(find: edit)
    AboutPanel().install(in: main)

    words.apply(Self.russian)

    XCTAssertEqual(words.found, Set(Self.russian.keys))
    XCTAssertEqual(main.items.map(\.title), ["saqlume", "Правка", "Вид", "Окно", "Справка"])
    XCTAssertEqual(
      main.items.compactMap(\.submenu?.title), ["saqlume", "Правка", "Вид", "Окно", "Справка"])
    XCTAssertEqual(
      main.items[0].submenu?.items.map(\.title),
      [
        "О программе saqlume", "Preferences…", "Службы", "Скрыть saqlume", "Скрыть остальные",
        "Показать все", "Quit saqlume",
      ])
    XCTAssertEqual(
      main.items[1].submenu?.items.map(\.title),
      ["Отменить", "Повторить", "Вырезать", "Скопировать", "Вставить", "Выбрать все", "", "Найти"])
    XCTAssertEqual(edit.find.submenu?.title, "Найти")
    XCTAssertEqual(
      edit.find.submenu?.items.map(\.title), ["Найти…", "Найти далее", "Найти ранее"])
    // AppKit's own: it says «Exit Full Screen» there itself.
    XCTAssertEqual(main.items[2].submenu?.items.map(\.title), ["Enter Full Screen"])
    XCTAssertEqual(
      main.items[3].submenu?.items.map(\.title),
      ["Закрыть", "Убрать в Dock", "Изменить масштаб", "", "Все окна — на передний план"])
  }

  /// A Dart of before a word leaves that item as it was.
  func testAWordNotHandedLeavesItsItem() {
    let (main, help) = nibBar()
    let words = MenuBarWords()
    words.install(in: main, help: help)

    words.apply(["edit": "Правка", "telescope": "Телескоп"])

    XCTAssertEqual(main.items.map(\.title), ["saqlume", "Правка", "View", "Window", "Help"])
  }

  /// The app's own bar, from the nib: every word has its item there.
  func testTheAppsBarHasAnItemForEveryWord() throws {
    let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
    XCTAssertEqual(delegate.menuBarWords.found, Set(Self.russian.keys))
  }
}
