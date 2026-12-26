import Cocoa
import XCTest

@testable import saqlume

/// The consent plaque in a corner of the screen while the window is hidden:
/// `docs/records/2026-10-19-agent-capabilities-design.md`, «Плашка
/// запроса». It never takes the keyboard or the app forward, and the owner's
/// first click on it counts.
final class ConsentPanelTests: XCTestCase {
  private let plaque = ConsentPlaqueText(
    sessionId: "session-1",
    title: "Session «bench17» (~/development/tez/app) asks to run a command as Saqlume:",
    command: "sh /Users/owner/bench17/run.sh",
    reason: "«A series of measurements on the phone over Wi-Fi»",
    alsoAsked: nil,
    waiting: nil,
    remember: "Remember the answer for all sessions",
    deny: "Deny",
    allow: "Allow",
    tooltip: "Open session",
    tooLong: "The command is too long to show here. Open the window to read it whole and answer.")

  private func other(_ sessionId: String) -> ConsentPlaqueText {
    ConsentPlaqueText(
      sessionId: sessionId, title: "Session «\(sessionId)» asks to run a command as Saqlume:",
      command: "flutter test", reason: "«Tests»", alsoAsked: nil, waiting: nil,
      remember: plaque.remember, deny: plaque.deny, allow: plaque.allow, tooltip: plaque.tooltip,
      tooLong: plaque.tooLong)
  }

  /// A picture a session asks for, in [language]'s words: the only plaque
  /// with «Allow this session».
  private func picture(russian: Bool = false) -> ConsentPlaqueText {
    russian
      ? ConsentPlaqueText(
        sessionId: "capture:session:session-1",
        title: "Сессия «bench17» (~/development/tez/app) просит снимок экрана:",
        command: "Весь экран", reason: "«Посмотреть, что видно на экране»", alsoAsked: nil,
        waiting: nil, remember: "Запомнить ответ для всех сессий", deny: "Отказать",
        allow: "Разрешить", tooltip: "Открыть сессию",
        tooLong: "Команда слишком длинная, чтобы показать её здесь.",
        allowSession: "Разрешить этой сессии")
      : ConsentPlaqueText(
        sessionId: "capture:session:session-1",
        title: "Session «bench17» (~/development/tez/app) asks for a picture of the screen:",
        command: "The whole screen", reason: "«To see what is on the screen»", alsoAsked: nil,
        waiting: nil, remember: plaque.remember, deny: plaque.deny, allow: plaque.allow,
        tooltip: plaque.tooltip, tooLong: plaque.tooLong, allowSession: "Allow this session")
  }

  private func commanding(_ command: String) -> ConsentPlaqueText {
    ConsentPlaqueText(
      sessionId: plaque.sessionId, title: plaque.title, command: command, reason: plaque.reason,
      alsoAsked: nil, waiting: nil, remember: plaque.remember, deny: plaque.deny,
      allow: plaque.allow, tooltip: plaque.tooltip, tooLong: plaque.tooLong)
  }

  /// Armed at once unless a case asks otherwise: the cases that are not
  /// about the arming press as soon as the panel is up. Silent: an early
  /// press must not sound in the owner's ears while `scripts/check.sh` runs.
  private func panel(
    armDelay: TimeInterval = 0, clock: @escaping () -> TimeInterval = { 0 },
    beep: @escaping () -> Void = {}
  ) -> ConsentPanel {
    let panel = ConsentPanel(armDelay: armDelay, clock: clock, beep: beep)
    addTeardownBlock { panel.hide() }
    return panel
  }

  /// A press in the middle of [view], handed to the panel as the window
  /// server hands one: the panel finds who takes it. A control that takes it
  /// tracks its
  /// press to the release, which it reads off the queue; the rest are handed
  /// the release too. Not posted for them: AppKit gives a posted event the
  /// pointer's real place, which is nowhere near the panel.
  private func click(_ view: NSView, of panel: ConsentPanel) throws {
    let window = try XCTUnwrap(view.window)
    let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    func event(_ type: NSEvent.EventType) throws -> NSEvent {
      try XCTUnwrap(
        NSEvent.mouseEvent(
          with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
    }
    if window.contentView?.superview?.hitTest(point) is NSControl {
      NSApp.postEvent(try event(.leftMouseUp), atStart: true)
      window.sendEvent(try event(.leftMouseDown))
    } else {
      window.sendEvent(try event(.leftMouseDown))
      window.sendEvent(try event(.leftMouseUp))
    }
  }

  /// The run loop's turns until [condition] holds, twenty seconds at most.
  /// It returns as soon as the condition holds, so the limit costs a passing
  /// case nothing. A loaded machine answers late: with `xcodebuild` running
  /// cases in several processes at once, the window server's word on a
  /// window's sight took longer than the two seconds this limit once was,
  /// and a case that takes 0.38 s on its own failed (task 294).
  private func waitUntil(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(20)
    while !condition(), Date() < deadline {
      RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
  }

  func testThePanelSaysTheLinesItIsHanded() {
    let panel = panel()

    panel.show(plaque)

    XCTAssertEqual(panel.titleLine.stringValue, plaque.title)
    XCTAssertEqual(panel.commandLine.stringValue, plaque.command)
    XCTAssertEqual(panel.reasonLine.stringValue, plaque.reason)
    XCTAssertTrue(panel.alsoAskedLine.isHidden)
    XCTAssertTrue(panel.waitingLine.isHidden)
    XCTAssertEqual(panel.rememberBox.title, plaque.remember)
    XCTAssertEqual(panel.denyButton.title, "Deny")
    XCTAssertEqual(panel.allowButton.title, "Allow")

    panel.show(
      ConsentPlaqueText(
        sessionId: "session-1", title: plaque.title, command: plaque.command,
        reason: plaque.reason, alsoAsked: "The answer also covers one more command of this session.",
        waiting: "1 more", remember: plaque.remember, deny: plaque.deny, allow: plaque.allow,
        tooltip: plaque.tooltip, tooLong: plaque.tooLong))

    XCTAssertFalse(panel.alsoAskedLine.isHidden)
    XCTAssertEqual(
      panel.alsoAskedLine.stringValue, "The answer also covers one more command of this session.")
    XCTAssertFalse(panel.waitingLine.isHidden)
    XCTAssertEqual(panel.waitingLine.stringValue, "1 more")
  }

  /// A plaque of its own for every session: the tick the owner left on the
  /// last one is not carried over, as on the window's plaque.
  func testTheTickStaysWithItsSession() {
    let panel = panel()
    panel.show(plaque)
    panel.rememberBox.state = .on

    panel.show(plaque)
    XCTAssertEqual(panel.rememberBox.state, .on, "the same request, told again")

    panel.show(other("session-2"))
    XCTAssertEqual(panel.rememberBox.state, .off)
  }

  /// Never key, never main, never the app forward: the owner is typing
  /// somewhere else, and no key of his may land here.
  func testThePanelNeverTakesTheKeyboardOrTheApp() {
    let panel = panel()
    let wasActive = NSApp.isActive
    let key = NSApp.keyWindow

    panel.show(plaque)

    XCTAssertTrue(panel.window.isVisible)
    XCTAssertFalse(panel.window.canBecomeKey)
    XCTAssertFalse(panel.window.canBecomeMain)
    XCTAssertEqual(NSApp.isActive, wasActive)
    XCTAssertTrue(NSApp.keyWindow === key)
    XCTAssertFalse(panel.window.isKeyWindow)
    XCTAssertTrue(panel.window.styleMask.contains(.nonactivatingPanel))
    XCTAssertEqual(panel.window.level, .floating)
    XCTAssertFalse(panel.window.hidesOnDeactivate)
    // ⌘H hides the app, and the window with it: that is when the panel is
    // needed most.
    XCTAssertFalse(panel.window.canHide)
    XCTAssertTrue(panel.window.collectionBehavior.contains(.canJoinAllSpaces))
  }

  /// No default button: Return and Space press nothing.
  func testNoKeyPressesAButton() {
    let panel = panel()
    panel.show(plaque)

    for button in [panel.allowButton, panel.denyButton, panel.rememberBox] {
      XCTAssertEqual(button.keyEquivalent, "", button.title)
    }
    XCTAssertNil(panel.window.defaultButtonCell)
  }

  func testThePanelStandsInTheTopRightCornerUnderTheMenuBar() throws {
    let panel = panel()
    let screen = try XCTUnwrap(NSScreen.screens.first)

    panel.show(plaque)

    let frame = panel.window.frame
    let visible = screen.visibleFrame
    XCTAssertTrue(visible.contains(frame), "\(frame) in \(visible)")
    XCTAssertEqual(frame.maxX, visible.maxX - ConsentPanel.margin, accuracy: 1)
    XCTAssertEqual(frame.maxY, visible.maxY - ConsentPanel.margin, accuracy: 1)
    XCTAssertGreaterThan(frame.height, 60)
  }

  /// A display that comes or goes while the panel is up moves the corner,
  /// and the panel follows it; a panel that is down stays down.
  func testThePanelFollowsTheCornerWhenTheDisplaysChange() throws {
    let panel = panel()
    let screen = try XCTUnwrap(NSScreen.screens.first)
    panel.show(plaque)
    let corner = panel.window.frame
    panel.window.setFrameOrigin(NSPoint(x: screen.frame.minX, y: screen.frame.minY))

    NotificationCenter.default.post(
      name: NSApplication.didChangeScreenParametersNotification, object: NSApp)

    XCTAssertEqual(panel.window.frame, corner)
    panel.hide()
    NotificationCenter.default.post(
      name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    XCTAssertFalse(panel.window.isVisible)
  }

  /// The host of these cases shows the owner nothing in his corner while
  /// `scripts/check.sh` runs; the owner's app shows the panel whole.
  func testTheTestHostsPanelIsClearAndTheOwnersIsNot() {
    let host = panel()
    host.show(plaque)
    XCTAssertTrue(host.window.isVisible)
    XCTAssertEqual(host.window.alphaValue, 0)

    let owners = ConsentPanel(environment: [:])
    XCTAssertEqual(owners.window.alphaValue, 1)
  }

  /// The owner's first click is the one that counts: the app is not active,
  /// and the panel is never key.
  func testTheButtonsAndTheTickTakeTheFirstClick() throws {
    let panel = panel()
    var answers: [[Bool]] = []
    var opened = 0
    panel.onAnswer = { _, allow, remember, _ in answers.append([allow, remember]) }
    panel.onOpen = { opened += 1 }
    panel.show(plaque)

    for view in [panel.allowButton, panel.denyButton, panel.rememberBox, panel.body] as [NSView] {
      XCTAssertTrue(view.acceptsFirstMouse(for: nil), "\(type(of: view))")
    }

    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, [[true, false]])

    panel.show(plaque)
    try click(panel.rememberBox, of: panel)
    XCTAssertEqual(panel.rememberBox.state, .on)
    XCTAssertEqual(answers, [[true, false]], "the tick answers nothing")
    try click(panel.denyButton, of: panel)
    XCTAssertEqual(answers, [[true, false], [false, true]])
    XCTAssertEqual(opened, 0, "a button does not open the session")
  }

  func testAPressOnTheWordsOpensTheSession() throws {
    let panel = panel()
    var opened = 0
    var answers = 0
    panel.onOpen = { opened += 1 }
    panel.onAnswer = { _, _, _, _ in answers += 1 }
    panel.show(plaque)

    try click(panel.reasonLine, of: panel)
    try click(panel.titleLine, of: panel)

    XCTAssertEqual(opened, 2)
    XCTAssertEqual(answers, 0)
    XCTAssertEqual(panel.rememberBox.state, .off)
    XCTAssertEqual(panel.words.toolTip, "Open session")
  }

  /// Up only while there is a plaque and the window is out of sight: hidden,
  /// closed, or in the Dock.
  func testTheCornerShowsThePanelOnlyWhileTheWindowIsOutOfSight() {
    let panel = panel()
    var windowShown = true
    let corner = ConsentCorner(
      panel: panel, windowShown: { windowShown }, showWindow: {}, answer: { _, _, _, _ in },
      open: { _ in })

    corner.take(plaque)
    XCTAssertFalse(panel.window.isVisible, "the window's own plaque is in sight")

    windowShown = false
    corner.windowChanged()
    XCTAssertTrue(panel.window.isVisible)

    windowShown = true
    corner.windowChanged()
    XCTAssertFalse(panel.window.isVisible)

    windowShown = false
    corner.windowChanged()
    XCTAssertTrue(panel.window.isVisible, "the window hid again with the plaque still up")

    corner.take(nil)
    XCTAssertFalse(panel.window.isVisible)
    corner.windowChanged()
    XCTAssertFalse(panel.window.isVisible)
  }

  /// On the screen the owner looks at only: a window "visible" on another
  /// desktop, behind an app in full screen or under other windows shows him
  /// no plaque, and the panel must.
  func testTheWindowIsInSightOnlyWhileSomeOfItIsOnTheScreen() {
    XCTAssertTrue(ConsentCorner.isShown(occlusion: .visible, miniaturized: false, appHidden: false))
    XCTAssertFalse(
      ConsentCorner.isShown(occlusion: [], miniaturized: false, appHidden: false),
      "on another desktop, under full screen or covered")
    XCTAssertFalse(
      ConsentCorner.isShown(occlusion: .visible, miniaturized: true, appHidden: false),
      "in the Dock")
    XCTAssertFalse(
      ConsentCorner.isShown(occlusion: .visible, miniaturized: false, appHidden: true),
      "the app hidden with ⌘H")
    XCTAssertFalse(ConsentCorner.isShown(nil))
  }

  /// The window still ordered in but out of the owner's sight: the panel
  /// comes up, and goes once some of the window is back on the screen.
  func testTheCornerShowsThePanelWhileTheWindowIsCovered() {
    let panel = panel()
    var occlusion: NSWindow.OcclusionState = .visible
    let corner = ConsentCorner(
      panel: panel,
      windowShown: {
        ConsentCorner.isShown(occlusion: occlusion, miniaturized: false, appHidden: false)
      },
      showWindow: {}, answer: { _, _, _, _ in }, open: { _ in })

    corner.take(plaque)
    XCTAssertFalse(panel.window.isVisible)

    occlusion = []
    corner.windowChanged()
    XCTAssertTrue(panel.window.isVisible, "on screen but occluded")

    occlusion = .visible
    corner.windowChanged()
    XCTAssertFalse(panel.window.isVisible)
  }

  /// The window closed: the corner hears of it by itself.
  /// Shown again, it is told, as `showWindow` tells it. The window's ordering
  /// stands in for its occlusion here: on a locked screen no window is in
  /// sight, and nothing a window does there is told as an occlusion change.
  /// A switch of desktops is looked at as the one change the corner's panel
  /// exists for, occlusion or no occlusion with it, and a turn later: no
  /// real panel, no desktop really switched.
  func testADesktopSwitchHasTheWindowLookedAtAgain() {
    let window = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
      styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    var looks = 0
    let sight = WindowSight()
    sight.watch(window) { looks += 1 }

    NSWorkspace.shared.notificationCenter.post(
      name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
    XCTAssertEqual(looks, 0, "told a turn later")
    waitUntil { looks > 0 }
    XCTAssertEqual(looks, 1)

    // Another window's notifications are not this one's.
    let other = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
      styleMask: [.titled], backing: .buffered, defer: true)
    other.isReleasedWhenClosed = false
    NotificationCenter.default.post(
      name: NSWindow.didMiniaturizeNotification, object: other)
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    XCTAssertEqual(looks, 1)
  }

  /// The words are those `WindowChange` takes in `lib/window/host_words.dart`.
  func testWhatTheOwnerDoesToTheWindowIsToldOnce() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
      styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    var told: [String] = []
    let states = WindowStates()
    states.watch(window) { told.append($0) }

    for name in [
      NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification, NSWindow.didEnterFullScreenNotification,
      NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
    ] {
      NotificationCenter.default.post(name: name, object: window)
    }
    // Another window's are not this one's.
    NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: NSObject())
    XCTAssertEqual(told, ["closed", "minimized", "restored", "fullScreen", "fullScreenLeft"])
  }

  func testTheCornerFollowsTheWindow() {
    let window = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    addTeardownBlock { window.orderOut(nil) }
    let panel = panel()
    let corner = ConsentCorner(
      panel: panel,
      windowShown: {
        ConsentCorner.isShown(
          occlusion: window.isVisible ? .visible : [], miniaturized: window.isMiniaturized,
          appHidden: NSApp.isHidden)
      },
      showWindow: {}, answer: { _, _, _, _ in }, open: { _ in })
    corner.watch(window)
    window.orderFrontRegardless()

    corner.take(plaque)
    XCTAssertFalse(panel.window.isVisible)

    window.close()
    waitUntil { panel.window.isVisible }
    XCTAssertTrue(panel.window.isVisible, "closed")

    window.orderFrontRegardless()
    corner.windowChanged()
    XCTAssertFalse(panel.window.isVisible, "shown again")

    window.close()
    waitUntil { panel.window.isVisible }
    XCTAssertTrue(panel.window.isVisible, "closed again with the plaque still up")
  }

  /// The real window's word for it, where the window server will show one:
  /// in sight once ordered front, out of it once ordered out. The skip asks
  /// the session, not the window: a window that never comes into sight on
  /// an open screen is the failure this case is for.
  func testAnOrderedOutWindowIsOutOfSight() throws {
    try XCTSkipUnless(
      Self.screenShowsWindows,
      "no window is in sight: the screen is locked, asleep or away from the console")
    let window = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    addTeardownBlock { window.orderOut(nil) }
    window.orderFrontRegardless()
    waitUntil { ConsentCorner.isShown(window) }
    XCTAssertTrue(ConsentCorner.isShown(window), "ordered front")

    window.orderOut(nil)
    waitUntil { !ConsentCorner.isShown(window) }
    XCTAssertFalse(ConsentCorner.isShown(window))
  }

  /// The window coming back is heard by the corner itself, through the
  /// window server's occlusion, with nobody calling `windowChanged`: the
  /// case above it stands the window's ordering in for its occlusion and
  /// tells the corner by hand. Skips as the case before it.
  func testTheCornerHearsTheWindowComeBackByItself() throws {
    try XCTSkipUnless(
      Self.screenShowsWindows,
      "no window is in sight: the screen is locked, asleep or away from the console")
    let window = NSWindow(
      contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    addTeardownBlock { window.orderOut(nil) }
    let panel = panel()
    let corner = ConsentCorner(
      panel: panel, windowShown: { ConsentCorner.isShown(window) },
      showWindow: {}, answer: { _, _, _, _ in }, open: { _ in })
    corner.watch(window)
    window.orderFrontRegardless()
    waitUntil { ConsentCorner.isShown(window) }

    corner.take(plaque)
    XCTAssertFalse(panel.window.isVisible, "the window is in sight")

    window.orderOut(nil)
    waitUntil { panel.window.isVisible }
    XCTAssertTrue(panel.window.isVisible, "ordered out")

    window.orderFrontRegardless()
    waitUntil { !panel.window.isVisible }
    XCTAssertFalse(panel.window.isVisible, "ordered front again")
  }

  /// Whether the window server shows windows at all: not on a locked screen,
  /// an asleep display, a running screen saver or a session that is not on
  /// the console. The lock is a key of the session only while it holds.
  private static var screenShowsWindows: Bool {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
    let onConsole = session[kCGSessionOnConsoleKey as String] as? Bool ?? false
    let saver = NSWorkspace.shared.runningApplications.contains {
      $0.bundleIdentifier == "com.apple.ScreenSaver.Engine"
    }
    return onConsole && !locked && CGDisplayIsAsleep(CGMainDisplayID()) == 0 && !saver
  }

  /// A press on the words is the owner asking for the window: it comes
  /// forward, the session opens in it, and the panel goes as the window's
  /// own plaque comes into sight.
  func testAPressOnTheWordsShowsTheWindowAtTheSession() throws {
    let panel = panel()
    var windowShown = false
    var steps: [String] = []
    let corner = ConsentCorner(
      panel: panel, windowShown: { windowShown },
      showWindow: {
        steps.append("show")
        windowShown = true
      },
      answer: { _, _, _, _ in steps.append("answer") },
      open: { session in steps.append("open \(session)") })

    corner.take(plaque)
    XCTAssertTrue(panel.window.isVisible)
    try click(panel.words, of: panel)

    XCTAssertEqual(steps, ["show", "open session-1"])
    XCTAssertFalse(panel.window.isVisible, "the window's own plaque is in sight")

    windowShown = false
    corner.windowChanged()
    XCTAssertTrue(panel.window.isVisible, "the request is still unanswered")
  }

  /// The answer goes back with the session it was asked of, and the panel
  /// goes at once: a second press must not answer the next request with the
  /// tick of this one.
  func testTheCornerAnswersForTheSessionItShows() throws {
    let panel = panel()
    var answers: [String] = []
    var opened: [String] = []
    let corner = ConsentCorner(
      panel: panel, windowShown: { false }, showWindow: {},
      answer: { session, allow, remember, forSession in
        answers.append("\(session) \(allow) \(remember)" + (forSession ? " session" : ""))
      },
      open: { session in opened.append(session) })

    corner.take(plaque)
    try click(panel.words, of: panel)
    XCTAssertEqual(opened, ["session-1"])

    try click(panel.rememberBox, of: panel)
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, ["session-1 true true"])
    XCTAssertFalse(panel.window.isVisible)

    corner.take(other("session-2"))
    XCTAssertTrue(panel.window.isVisible)
    try click(panel.denyButton, of: panel)
    XCTAssertEqual(answers, ["session-1 true true", "session-2 false false"])

    corner.take(picture())
    try click(panel.allowSessionButton, of: panel)
    XCTAssertEqual(answers.last, "capture:session:session-1 true false session")
  }

  /// Final review M4: the panel comes up unasked where other apps keep
  /// their buttons. A press in its first moments was aimed at something
  /// else, and answers nothing.
  func testAPressJustAfterThePanelAppearsAnswersNothing() throws {
    var now: TimeInterval = 100
    var beeps = 0
    let panel = panel(armDelay: ConsentPanel.armDelay, clock: { now }, beep: { beeps += 1 })
    var answers: [String] = []
    panel.onAnswer = { session, allow, _, _ in answers.append("\(session) \(allow)") }

    panel.show(plaque)
    now += 0.1
    try click(panel.allowButton, of: panel)
    try click(panel.denyButton, of: panel)
    XCTAssertEqual(answers, [])
    // The owner's choice of 2026-11-03: a press too early says so by the
    // error sound, once for each.
    XCTAssertEqual(beeps, 2)
    try click(panel.rememberBox, of: panel)
    XCTAssertEqual(beeps, 2, "the tick is no answer, and early or not it ticks")

    now += 0.7
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, ["session-1 true"])
    XCTAssertEqual(beeps, 2, "a press that answers is silent")

    // The same request told again keeps its arming; down and up again, it
    // waits once more.
    panel.show(plaque)
    try click(panel.denyButton, of: panel)
    XCTAssertEqual(answers, ["session-1 true", "session-1 false"])
    panel.hide()
    panel.show(plaque)
    try click(panel.denyButton, of: panel)
    XCTAssertEqual(answers.count, 2)
  }

  /// The owner's own delay, in place of the panel's. A change of it leaves a
  /// request already up as it was: the next one waits by it.
  func testTheButtonsWaitAsLongAsTheOwnerSet() throws {
    var now: TimeInterval = 100
    let panel = panel(armDelay: ConsentPanel.armDelay, clock: { now })
    var answers: [String] = []
    panel.onAnswer = { session, _, _, _ in answers.append(session) }
    func waiting(_ delay: TimeInterval, _ command: String) -> ConsentPlaqueText {
      ConsentPlaqueText(
        sessionId: "session-1", title: plaque.title, command: command, reason: plaque.reason,
        alsoAsked: nil, waiting: nil, remember: plaque.remember, deny: plaque.deny,
        allow: plaque.allow, tooltip: plaque.tooltip, tooLong: plaque.tooLong, armDelay: delay)
    }

    panel.show(waiting(2, "sh run.sh"))
    now += 1.9
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, [])
    panel.show(waiting(5, "sh run.sh"))
    now += 0.2
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, ["session-1"])

    panel.show(waiting(0.3, "sh next.sh"))
    now += 0.2
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers.count, 1)
    now += 0.2
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers.count, 2)
  }

  /// Another session's request in place of the last is a panel that just
  /// appeared: a press aimed at the old one does not answer the new one.
  func testAPressJustAfterTheSessionChangesAnswersNothing() throws {
    var now: TimeInterval = 100
    let panel = panel(armDelay: ConsentPanel.armDelay, clock: { now })
    var answers: [String] = []
    let corner = ConsentCorner(
      panel: panel, windowShown: { false }, showWindow: {},
      answer: { session, allow, _, _ in answers.append("\(session) \(allow)") },
      open: { _ in })

    corner.take(plaque)
    now += 5
    corner.take(other("session-2"))
    now += 0.1
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, [], "a press meant for session-1")

    now += 0.7
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, ["session-2 true"])
  }

  /// Final review N7: the same session's next command in place of the last
  /// is a request just shown, and a press aimed at the old one does not
  /// answer it. Another session coming to wait asks nothing new of this
  /// plaque, and keeps its arming.
  func testAPressJustAfterTheCommandChangesAnswersNothing() throws {
    var now: TimeInterval = 100
    let panel = panel(armDelay: ConsentPanel.armDelay, clock: { now })
    var answers: [String] = []
    panel.onAnswer = { session, allow, _, _ in answers.append("\(session) \(allow)") }

    panel.show(plaque)
    now += 5
    panel.show(commanding("rm -rf build"))
    now += 0.1
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, [], "a press meant for run.sh")

    now += 0.7
    let waiting = ConsentPlaqueText(
      sessionId: plaque.sessionId, title: plaque.title, command: "rm -rf build",
      reason: plaque.reason, alsoAsked: nil, waiting: "1 more", remember: plaque.remember,
      deny: plaque.deny, allow: plaque.allow, tooltip: plaque.tooltip, tooLong: plaque.tooLong)
    panel.show(waiting)
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, ["session-1 true"])
  }

  /// The press carries the session the panel showed: if Dart's plaque is
  /// another by then, the press answers nothing.
  func testTheCornerDropsAPressForASessionItNoLongerHolds() {
    let panel = panel()
    var answers: [String] = []
    let corner = ConsentCorner(
      panel: panel, windowShown: { false }, showWindow: {},
      answer: { session, _, _, _ in answers.append(session) }, open: { _ in })

    corner.take(plaque)
    panel.onAnswer("session-2", true, false, false)
    XCTAssertEqual(answers, [])
    panel.onAnswer("session-1", true, false, false)
    XCTAssertEqual(answers, ["session-1"])
  }

  func testThePlaqueIsReadOffTheWireWholeOrNotAtAll() {
    var wire: [String: Any] = [
      "sessionId": "session-1", "title": plaque.title, "command": plaque.command,
      "reason": plaque.reason, "remember": plaque.remember, "deny": "Deny", "allow": "Allow",
      "tooltip": "Open session", "tooLong": plaque.tooLong,
    ]
    XCTAssertEqual(ConsentPlaqueText(wire: wire), plaque)

    wire["waiting"] = "2 more"
    wire["alsoAsked"] = "And one more."
    XCTAssertEqual(ConsentPlaqueText(wire: wire)?.waiting, "2 more")
    XCTAssertEqual(ConsentPlaqueText(wire: wire)?.alsoAsked, "And one more.")

    XCTAssertNil(ConsentPlaqueText(wire: wire)?.allowSession)
    wire["allowSession"] = "Allow this session"
    XCTAssertEqual(ConsentPlaqueText(wire: wire)?.allowSession, "Allow this session")

    XCTAssertNil(ConsentPlaqueText(wire: wire)?.armDelay)
    wire["armDelayMs"] = 1200
    XCTAssertEqual(ConsentPlaqueText(wire: wire)?.armDelay, 1.2)

    // A plaque with nothing to allow has no tick.
    wire["remember"] = nil
    XCTAssertNil(ConsentPlaqueText(wire: wire)?.remember)
    XCTAssertNotNil(ConsentPlaqueText(wire: wire))
    wire["remember"] = plaque.remember

    // Nor «Allow» on a plaque that asks nothing: a prompt macOS shows.
    wire["allow"] = nil
    XCTAssertNil(ConsentPlaqueText(wire: wire)?.allow)
    XCTAssertNotNil(ConsentPlaqueText(wire: wire))
    wire["allow"] = "Allow"

    wire["deny"] = nil
    XCTAssertNil(ConsentPlaqueText(wire: wire))
    wire["deny"] = "Deny"
    wire["tooLong"] = nil
    XCTAssertNil(ConsentPlaqueText(wire: wire))
  }

  /// A prompt macOS shows in the app's name: the panel says which command
  /// made it ask and asks nothing — its one button puts it away, and a
  /// command longer than its lines is told whole in the tooltip, with no
  /// word about opening the window to answer.
  func testAPlaqueThatAsksNothingHasItsOneButtonAndNoAllow() throws {
    let panel = panel()
    var answers: [String] = []
    panel.onAnswer = { session, allow, remember, _ in
      answers.append("\(session) \(allow) \(remember)")
    }
    let long = "rm -rf " + String(repeating: "~/Library/Containers/x ", count: 20)
    let told = ConsentPlaqueText(
      sessionId: "privacy:1.1", title: "macOS asks for access to the data of other apps:",
      command: long, reason: "A command of the session «tidy»", alsoAsked: nil, waiting: nil,
      remember: nil, deny: "Got it", allow: nil, tooltip: "Open session",
      tooLong: plaque.tooLong)

    panel.show(told)
    XCTAssertTrue(panel.allowButton.isHidden)
    XCTAssertTrue(panel.allowSessionButton.isHidden)
    XCTAssertTrue(panel.rememberBox.isHidden)
    XCTAssertTrue(panel.tooLongLine.isHidden)
    XCTAssertFalse(panel.denyButton.isHidden)
    XCTAssertEqual(panel.denyButton.title, "Got it")
    XCTAssertEqual(panel.commandLine.toolTip, long)

    try click(panel.denyButton, of: panel)
    XCTAssertEqual(answers, ["privacy:1.1 false false"])

    // A request after it is asked as ever, and its command has no tooltip.
    panel.show(plaque)
    XCTAssertFalse(panel.allowButton.isHidden)
    XCTAssertNil(panel.commandLine.toolTip)
  }

  /// Final review I2: three lines cut a long command short, and the part
  /// cut off can be the part that matters. Such a command is not offered to
  /// be allowed here: the panel says to open the window, where it is whole.
  func testACommandTooLongForThePanelIsNotOfferedToBeAllowed() throws {
    let panel = panel()
    var opened = 0
    panel.onOpen = { opened += 1 }

    panel.show(plaque)
    XCTAssertFalse(panel.allowButton.isHidden)
    XCTAssertTrue(panel.tooLongLine.isHidden)

    let script = String(repeating: "echo harmless; ", count: 40) + "rm -rf ~/the-part-that-matters"
    let longWord = "sh /Users/owner/" + String(repeating: "x", count: 400) + "/run.sh"
    for command in ["/bin/sh -c '\(script)'", longWord] {
      panel.show(commanding(command))
      XCTAssertTrue(panel.allowButton.isHidden, command)
      XCTAssertFalse(panel.denyButton.isHidden, command)
      XCTAssertFalse(panel.tooLongLine.isHidden, command)
      XCTAssertEqual(panel.tooLongLine.stringValue, plaque.tooLong)
    }

    try click(panel.tooLongLine, of: panel)
    XCTAssertEqual(opened, 1, "a press on the words still brings the window")

    panel.show(commanding("flutter test"))
    XCTAssertFalse(panel.allowButton.isHidden)
    XCTAssertTrue(panel.tooLongLine.isHidden)
  }

  /// Three lines that fill the panel are still whole: the rule is the
  /// lines, not a count of characters.
  /// By the owner's word of 2026-11-01: the reason keeps its three lines,
  /// and one longer is told whole under the pointer.
  func testAReasonTooLongForItsLinesIsToldWholeInItsTooltip() {
    let panel = panel()
    panel.show(plaque)
    XCTAssertTrue(panel.reasonFits(plaque.reason))
    XCTAssertNil(panel.reasonLine.toolTip, "a reason seen whole needs none")

    let long = (1...80).map { "word\($0)" }.joined(separator: " ")
    XCTAssertFalse(panel.reasonFits(long))
    panel.show(
      ConsentPlaqueText(
        sessionId: "session-1", title: plaque.title, command: plaque.command,
        reason: long, alsoAsked: nil, waiting: nil, remember: plaque.remember,
        deny: plaque.deny, allow: plaque.allow, tooltip: plaque.tooltip,
        tooLong: plaque.tooLong))
    XCTAssertEqual(panel.reasonLine.stringValue, long)
    XCTAssertEqual(panel.reasonLine.toolTip, long)

    panel.show(plaque)
    XCTAssertNil(panel.reasonLine.toolTip, "the next plaque's is its own")
  }

  func testACommandThatFillsItsLinesIsStillOffered() {
    let panel = panel()
    let words = (1...60).map { "w\($0)" }
    var fitting = ""
    for word in words {
      let longer = fitting.isEmpty ? word : fitting + " " + word
      if !panel.commandFits(longer) { break }
      fitting = longer
    }
    XCTAssertGreaterThan(fitting.count, 60, "three lines hold more than one")

    panel.show(commanding(fitting))
    XCTAssertFalse(panel.allowButton.isHidden)
    panel.show(commanding(fitting + " w99 w100 w101 w102 w103 w104 w105"))
    XCTAssertTrue(panel.allowButton.isHidden)
  }

  /// By the owner's word of 2026-10-20: a session that takes many pictures
  /// is allowed them once. Only a session's picture offers it; a run's
  /// answer covers its session already.
  func testASessionsPictureOffersToAllowTheSession() throws {
    let panel = panel()
    var answers: [[Bool]] = []
    panel.onAnswer = { _, allow, remember, forSession in
      answers.append([allow, remember, forSession])
    }

    panel.show(plaque)
    XCTAssertTrue(panel.allowSessionButton.isHidden)

    panel.show(picture())
    XCTAssertFalse(panel.allowSessionButton.isHidden)
    XCTAssertEqual(panel.allowSessionButton.title, "Allow this session")
    XCTAssertTrue(panel.allowSessionButton.acceptsFirstMouse(for: nil))
    try click(panel.allowSessionButton, of: panel)
    try click(panel.allowButton, of: panel)
    XCTAssertEqual(answers, [[true, false, true], [true, false, false]])
  }

  /// The Russian words are the longer ones: every button whole, inside the
  /// panel, none over another.
  /// Saqlume may not record the screen: nothing to allow, so no tick, and
  /// the buttons are «Close» and «Open Settings», which fit in either
  /// language.
  func testAPlaqueWithNothingToAllowHasNoTick() throws {
    for russian in [false, true] {
      let panel = panel()
      let said = picture(russian: russian)
      panel.show(
        ConsentPlaqueText(
          sessionId: said.sessionId, title: said.title, command: said.command,
          reason: russian
            ? "Saqlume не может снимать экран: включите право в Системных настройках и перезапустите Saqlume."
            : "Saqlume may not record the screen: turn it on in System Settings and start Saqlume again.",
          alsoAsked: nil, waiting: nil, remember: nil,
          deny: russian ? "Закрыть" : "Close",
          allow: russian ? "Открыть Настройки" : "Open Settings",
          tooltip: said.tooltip, tooLong: said.tooLong))
      panel.body.layoutSubtreeIfNeeded()

      XCTAssertTrue(panel.rememberBox.isHidden)
      XCTAssertTrue(panel.allowSessionButton.isHidden)
      let buttons = [panel.denyButton, panel.allowButton]
      for button in buttons {
        let frame = button.convert(button.bounds, to: panel.body)
        XCTAssertFalse(button.isHidden, button.title)
        XCTAssertTrue(
          panel.body.bounds.insetBy(dx: 1, dy: 1).contains(frame), "\(button.title) \(frame)")
        XCTAssertGreaterThanOrEqual(
          frame.width, button.intrinsicContentSize.width - 0.5, "\(button.title) is cut")
      }

      // Back to a plaque with a tick, the tick is back.
      panel.show(said)
      XCTAssertFalse(panel.rememberBox.isHidden)
    }
  }

  func testThreeButtonsFitThePanelInEitherLanguage() throws {
    for russian in [false, true] {
      let panel = panel()
      panel.show(picture(russian: russian))
      panel.body.layoutSubtreeIfNeeded()
      let buttons = [panel.denyButton, panel.allowButton, panel.allowSessionButton]
      let frames = buttons.map { $0.convert($0.bounds, to: panel.body) }
      for (button, frame) in zip(buttons, frames) {
        XCTAssertTrue(
          panel.body.bounds.insetBy(dx: 1, dy: 1).contains(frame), "\(button.title) \(frame)")
        XCTAssertGreaterThanOrEqual(
          frame.width, button.intrinsicContentSize.width - 0.5, "\(button.title) is cut")
      }
      // The bezels and not the frames: a push button's frame reaches past its
      // bezel, the stack spaces the bezels, and on macOS 15 the frames of two
      // neighbours overlap while the buttons stand apart.
      let bezels = zip(buttons, frames).map { $0.alignmentRect(forFrame: $1) }
      for i in bezels.indices {
        for j in bezels.indices where j > i {
          XCTAssertFalse(
            bezels[i].intersects(bezels[j]),
            "\(buttons[i].title) \(bezels[i]) \(buttons[j].title) \(bezels[j])")
        }
      }
    }
  }
}
