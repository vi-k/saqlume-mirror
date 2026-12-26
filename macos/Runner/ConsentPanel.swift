import Cocoa

/// The consent plaque's lines as Dart says them, already in the owner's
/// language: this side holds no copy of its own, for the reason the status
/// item's words travel with it. `sessionId` is whose request it is, so the
/// answer goes back to that session and no other.
struct ConsentPlaqueText: Equatable {
  let sessionId: String
  /// Who asks, and from which folder.
  let title: String
  let command: String
  /// The agent's reason, in quotes.
  let reason: String
  /// The small line under the reason: that the answer covers more commands
  /// of this session, or what a setting asked for leads to; none when there
  /// is nothing to add.
  let alsoAsked: String?
  /// «2 more»: the other sessions waiting; none when nobody else waits.
  let waiting: String?
  /// The tick's words; none on a plaque with nothing to allow, which has no
  /// tick.
  let remember: String?
  let deny: String
  /// None on a plaque that asks nothing — a prompt macOS shows in the app's
  /// name — whose one button, «Got it», stands where «Deny» does.
  let allow: String?
  /// What a press on the rest of the panel does: «Open session»; empty when
  /// there is no session to open.
  let tooltip: String
  /// Said in place of «Allow» when the command is longer than the panel's
  /// lines: open the window to read it whole.
  let tooLong: String
  /// The third button, «Allow this session», on a picture a session asks
  /// for; none on a run and for a program outside every session.
  let allowSession: String?
  /// How long the buttons wait, by the owner's setting; the panel's own when
  /// the window says none.
  let armDelay: TimeInterval?

  init(
    sessionId: String, title: String, command: String, reason: String, alsoAsked: String?,
    waiting: String?, remember: String?, deny: String, allow: String?, tooltip: String,
    tooLong: String, allowSession: String? = nil, armDelay: TimeInterval? = nil
  ) {
    self.sessionId = sessionId
    self.title = title
    self.command = command
    self.reason = reason
    self.alsoAsked = alsoAsked
    self.waiting = waiting
    self.remember = remember
    self.deny = deny
    self.allow = allow
    self.tooltip = tooltip
    self.tooLong = tooLong
    self.allowSession = allowSession
    self.armDelay = armDelay
  }

  /// What a press answers: whose request, the command and its reason, what
  /// else the answer covers, and whether the session may be allowed whole.
  /// Not the others waiting, nor the words around them.
  var ask: [String?] { [sessionId, command, reason, alsoAsked, allowSession] }

  /// Every line the plaque always has, or nothing: a panel with a button
  /// missing its word is a caller with a bug, not a request to show. «Allow»
  /// is one a plaque that asks nothing lacks.
  init?(wire: [String: Any]) {
    guard let sessionId = wire["sessionId"] as? String,
      let title = wire["title"] as? String,
      let command = wire["command"] as? String,
      let reason = wire["reason"] as? String,
      let deny = wire["deny"] as? String,
      let tooltip = wire["tooltip"] as? String,
      let tooLong = wire["tooLong"] as? String
    else { return nil }
    self.init(
      sessionId: sessionId, title: title, command: command, reason: reason,
      alsoAsked: wire["alsoAsked"] as? String, waiting: wire["waiting"] as? String,
      remember: wire["remember"] as? String, deny: deny, allow: wire["allow"] as? String,
      tooltip: tooltip,
      tooLong: tooLong, allowSession: wire["allowSession"] as? String,
      armDelay: (wire["armDelayMs"] as? Int).map { TimeInterval($0) / 1000 })
  }
}

/// The consent plaque in the top right corner of the screen with the menu
/// bar, for while the window is out of sight: hidden, closed, or in the
/// Dock. `docs/records/2026-10-19-agent-capabilities-design.md`,
/// «Плашка запроса».
///
/// A non-activating panel that is never key: the owner is typing in another
/// application when an agent asks, and neither his keys nor his focus may
/// land here. So there is no default button — Return and Space press
/// nothing — and every control takes the first click, which with the app in
/// the background is the only click there is. The buttons answer only
/// [armDelay] after the panel appears or what it asks changes. A press
/// anywhere but the tick and the buttons opens the session, as on the
/// window's plaque.
final class ConsentPanel {
  /// From the edges of the visible frame: under the menu bar, off the right
  /// edge.
  static let margin: CGFloat = 12
  static let width: CGFloat = 380
  private static let inset: CGFloat = 14
  /// What the lines may take of the width.
  private static let textWidth = width - 2 * inset
  /// The lines the command may take. A command longer than that is not
  /// offered to be allowed here: the part cut off could be the part that
  /// matters. Final review I2.
  static let commandLines = 3
  static let reasonLines = 3

  let window: NSPanel = ConsentPanelWindow(
    contentRect: NSRect(x: 0, y: 0, width: ConsentPanel.width, height: 120),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
  /// The material the panel is made of, light or dark with the system: what
  /// a press outside the controls lands on.
  let body = ConsentPanelBody(frame: NSRect(x: 0, y: 0, width: ConsentPanel.width, height: 120))
  /// The lines above the controls, which carry the tooltip.
  let words = NSStackView()
  let titleLine = ConsentPanel.label(lines: 2)
  let waitingLine = ConsentPanel.label(lines: 1)
  let commandLine = ConsentPanel.label(lines: ConsentPanel.commandLines)
  /// Under a command too long for its lines, in place of «Allow»: the
  /// window shows it whole. A press on it is a press on the words, and
  /// brings the window.
  let tooLongLine = ConsentPanel.label(lines: 3)
  /// The agent's reason in as many lines as the panel gives it; one longer
  /// is told whole in its tooltip, by the owner's word of 2026-11-01.
  let reasonLine = ConsentPanel.label(lines: ConsentPanel.reasonLines)
  let alsoAskedLine = ConsentPanel.label(lines: 3)
  let rememberBox: NSButton = FirstClickButton(checkboxWithTitle: "", target: nil, action: nil)
  let denyButton: NSButton = FirstClickButton(title: "", target: nil, action: nil)
  let allowButton: NSButton = FirstClickButton(title: "", target: nil, action: nil)
  /// «Allow this session», on a session's picture only.
  let allowSessionButton: NSButton = FirstClickButton(title: "", target: nil, action: nil)
  private let sessionRow = NSStackView()

  /// The owner's answer: the session the panel showed when he pressed,
  /// allow or deny, whether for every session, and whether for the rest of
  /// this one.
  var onAnswer: (String, Bool, Bool, Bool) -> Void = { _, _, _, _ in }
  var onOpen: () -> Void = {}

  /// The session whose plaque is up, so a new one starts with the tick off
  /// and the same one told again keeps it.
  private var shownSession: String?
  /// What a press on the plaque that is up answers ([ConsentPlaqueText.ask]).
  private var shownAsk: [String?]?
  private let target = Target()

  /// How long the buttons wait before a press answers, after the panel
  /// appears and after what it asks changes. The panel comes up unasked in a
  /// corner where other apps keep their buttons, and a click aimed at one of
  /// those must not land on «Allow», nor a click aimed at one request answer
  /// the next one's: another session's (final review M4) or the same
  /// session's next command (final review N7).
  static let armDelay: TimeInterval = 0.7
  private let armDelay: TimeInterval
  private let clock: () -> TimeInterval
  /// The sound of a press that came before [armDelay] was out: it answers
  /// nothing, and the owner hears that it did not. The owner's choice of
  /// 2026-11-03, the error sound the To Do rows already make.
  private let beep: () -> Void
  /// When a press starts to count; never while the panel is down.
  private var armedAt = TimeInterval.infinity
  /// The word that the displays changed: a panel that is up goes back to
  /// its corner of the screen with the menu bar, wherever that is now.
  private var screens: NSObjectProtocol?

  /// [armDelay], [clock] and [beep] are the cases' to choose; the clock
  /// counts seconds and need not start anywhere in particular.
  ///
  /// In the host of the native cases the panel is up as for the owner but
  /// clear: the cases press it by hand, and the owner, working while
  /// `scripts/check.sh` runs, saw it flash in his corner.
  init(
    armDelay: TimeInterval = ConsentPanel.armDelay,
    clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    beep: @escaping () -> Void = { NSSound.beep() },
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) {
    self.armDelay = armDelay
    self.clock = clock
    self.beep = beep
    if AppWindow.runsUnderTests(environment) { window.alphaValue = 0 }
    window.level = .floating
    window.isFloatingPanel = true
    window.hidesOnDeactivate = false
    // ⌘H hides the app, the window with it: that is when the panel is needed.
    window.canHide = false
    window.isReleasedWhenClosed = false
    window.isMovable = false
    // On every desktop: the owner may be on any of them when an agent asks.
    // Nothing else of this host floats, so there is no convention of its own
    // to follow.
    window.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = true

    screens = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.screensChanged() }

    for button in [rememberBox, denyButton, allowButton, allowSessionButton] {
      button.target = target
      button.action = #selector(Target.press(_:))
    }
    rememberBox.lineBreakMode = .byTruncatingTail
    rememberBox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    commandLine.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
    reasonLine.font = NSFontManager.shared.convert(
      .systemFont(ofSize: NSFont.systemFontSize), toHaveTrait: .italicFontMask)
    waitingLine.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    waitingLine.textColor = .secondaryLabelColor
    waitingLine.setContentCompressionResistancePriority(.required, for: .horizontal)
    waitingLine.setContentHuggingPriority(.required, for: .horizontal)
    alsoAskedLine.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    alsoAskedLine.textColor = .secondaryLabelColor
    tooLongLine.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    tooLongLine.textColor = .secondaryLabelColor

    let heading = NSStackView(views: [titleLine, waitingLine])
    heading.orientation = .horizontal
    heading.alignment = .top
    heading.spacing = 12
    for line in [heading, commandLine, tooLongLine, reasonLine, alsoAskedLine] {
      words.addArrangedSubview(line)
    }
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 4
    words.setCustomSpacing(6, after: commandLine)
    words.setCustomSpacing(6, after: tooLongLine)
    // The tick on a line of its own, the buttons under it at the right: the
    // design's plaque, and room for the longer Russian words.
    let gap = NSView()
    gap.setContentHuggingPriority(.init(1), for: .horizontal)
    let buttons = NSStackView(views: [gap, denyButton, allowButton])
    buttons.orientation = .horizontal
    buttons.spacing = 8
    // «Allow this session» under «Allow»: in Russian the three do not fit one
    // line of the panel whole.
    let sessionGap = NSView()
    sessionGap.setContentHuggingPriority(.init(1), for: .horizontal)
    sessionRow.setViews([sessionGap, allowSessionButton], in: .leading)
    sessionRow.orientation = .horizontal
    let column = NSStackView(views: [words, rememberBox, buttons, sessionRow])
    column.orientation = .vertical
    column.alignment = .leading
    column.spacing = 8
    column.setCustomSpacing(10, after: words)
    column.translatesAutoresizingMaskIntoConstraints = false
    for view in [heading, words, buttons, sessionRow] {
      view.translatesAutoresizingMaskIntoConstraints = false
    }

    body.material = .popover
    body.blendingMode = .behindWindow
    // Active although the app is not: an inactive material is the grey of a
    // window nobody looks at.
    body.state = .active
    body.maskImage = Self.roundedMask(radius: 12)
    body.addSubview(column)
    NSLayoutConstraint.activate([
      body.widthAnchor.constraint(equalToConstant: Self.width),
      column.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: Self.inset),
      column.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -Self.inset),
      column.topAnchor.constraint(equalTo: body.topAnchor, constant: 12),
      column.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -12),
      heading.widthAnchor.constraint(equalTo: column.widthAnchor),
      words.widthAnchor.constraint(equalTo: column.widthAnchor),
      buttons.widthAnchor.constraint(equalTo: column.widthAnchor),
      sessionRow.widthAnchor.constraint(equalTo: column.widthAnchor),
      rememberBox.widthAnchor.constraint(lessThanOrEqualTo: column.widthAnchor),
    ])
    for line in [titleLine, commandLine, tooLongLine, reasonLine, alsoAskedLine] {
      line.preferredMaxLayoutWidth = Self.textWidth
    }
    window.contentView = body

    target.pressed = { [weak self] button in self?.pressed(button) }
    body.onPress = { [weak self] in self?.onOpen() }
  }

  /// Puts [plaque] in the corner, in front of whatever the owner is doing,
  /// without taking the app forward or the keyboard.
  func show(_ plaque: ConsentPlaqueText) {
    if plaque.sessionId != shownSession { rememberBox.state = .off }
    if plaque.ask != shownAsk {
      // Coming up, another session's request in place of the last, or
      // another command of the same one: the same request told again
      // (another session waiting, say) keeps its arming.
      armedAt = clock() + (plaque.armDelay ?? armDelay)
    }
    shownSession = plaque.sessionId
    shownAsk = plaque.ask
    titleLine.stringValue = plaque.title
    commandLine.stringValue = plaque.command
    let fits = commandFits(plaque.command)
    // A plaque that asks nothing has nothing to allow, nor to be read whole
    // before an answer: a command longer than its lines is told whole in the
    // tooltip, as a long reason is.
    let asks = plaque.allow != nil
    tooLongLine.stringValue = plaque.tooLong
    tooLongLine.isHidden = fits || !asks
    commandLine.toolTip = fits || asks ? nil : plaque.command
    allowButton.isHidden = !fits || !asks
    allowSessionButton.isHidden = allowButton.isHidden || plaque.allowSession == nil
    sessionRow.isHidden = allowSessionButton.isHidden
    reasonLine.stringValue = plaque.reason
    reasonLine.toolTip = reasonFits(plaque.reason) ? nil : plaque.reason
    alsoAskedLine.stringValue = plaque.alsoAsked ?? ""
    alsoAskedLine.isHidden = plaque.alsoAsked == nil
    waitingLine.stringValue = plaque.waiting ?? ""
    waitingLine.isHidden = plaque.waiting == nil
    titleLine.preferredMaxLayoutWidth =
      plaque.waiting == nil
      ? Self.textWidth : Self.textWidth - 12 - waitingLine.intrinsicContentSize.width
    rememberBox.title = plaque.remember ?? ""
    rememberBox.isHidden = plaque.remember == nil
    denyButton.title = plaque.deny
    allowButton.title = plaque.allow ?? ""
    allowSessionButton.title = plaque.allowSession ?? ""
    words.toolTip = plaque.tooltip.isEmpty ? nil : plaque.tooltip
    place()
    window.orderFrontRegardless()
    window.invalidateShadow()
  }

  deinit {
    if let screens { NotificationCenter.default.removeObserver(screens) }
  }

  /// A display came, went or changed size: the panel, if up, takes its
  /// corner again. Down, it is placed when it next comes up.
  func screensChanged() {
    if window.isVisible { place() }
  }

  func hide() {
    window.orderOut(nil)
    shownSession = nil
    shownAsk = nil
    armedAt = .infinity
  }

  /// What the panel wears: the window's theme, so the two never disagree.
  var appearance: NSAppearance? {
    get { window.appearance }
    set { window.appearance = newValue }
  }

  /// The height the lines need, at the top right of the screen with the menu
  /// bar, inside the part of it no menu bar or Dock covers.
  private func place() {
    body.layoutSubtreeIfNeeded()
    let size = NSSize(width: Self.width, height: body.fittingSize.height)
    let visible = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? .zero
    let origin = NSPoint(
      x: visible.maxX - Self.margin - size.width, y: visible.maxY - Self.margin - size.height)
    window.setFrame(NSRect(origin: origin, size: size), display: true)
  }

  /// Whether [command] fits the command's lines whole, measured as AppKit
  /// lays it out: its height against that of as many lines as the panel
  /// gives it, in the same font and width.
  func commandFits(_ command: String) -> Bool {
    Self.fits(command, lines: Self.commandLines, font: commandLine.font)
  }

  /// Whether [reason] fits the reason's lines whole, measured as
  /// [commandFits] measures the command.
  func reasonFits(_ reason: String) -> Bool {
    Self.fits(reason, lines: Self.reasonLines, font: reasonLine.font)
  }

  private static func fits(_ text: String, lines count: Int, font: NSFont?) -> Bool {
    let lines = Array(repeating: "X", count: count).joined(separator: "\n")
    return height(of: text, font: font) <= height(of: lines, font: font)
  }

  private static func height(of text: String, font: NSFont?) -> CGFloat {
    let measure = NSTextField(wrappingLabelWithString: text)
    measure.font = font
    measure.maximumNumberOfLines = 0
    let bounds = NSRect(x: 0, y: 0, width: textWidth, height: .greatestFiniteMagnitude)
    return measure.cell?.cellSize(forBounds: bounds).height ?? .greatestFiniteMagnitude
  }

  private func pressed(_ button: NSButton) {
    guard button !== rememberBox, let session = shownSession else { return }
    guard clock() >= armedAt else { return beep() }
    let remember = !rememberBox.isHidden && rememberBox.state == .on
    if button === allowButton, !allowButton.isHidden {
      onAnswer(session, true, remember, false)
    } else if button === allowSessionButton, !allowSessionButton.isHidden {
      onAnswer(session, true, remember, true)
    } else if button === denyButton {
      onAnswer(session, false, remember, false)
    }
  }

  private static func label(lines: Int) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: "")
    label.maximumNumberOfLines = lines
    label.lineBreakMode = .byTruncatingTail
    label.cell?.truncatesLastVisibleLine = true
    label.isSelectable = false
    label.textColor = .labelColor
    label.translatesAutoresizingMaskIntoConstraints = false
    return label
  }

  /// The panel's rounded edge: a borderless window has no corners of its
  /// own.
  private static func roundedMask(radius: CGFloat) -> NSImage {
    let edge = radius * 2 + 1
    let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
  }

  /// The buttons' target: `NSButton` holds it weakly, and the panel is not
  /// an `NSObject`.
  private final class Target: NSObject {
    var pressed: (NSButton) -> Void = { _ in }
    @objc func press(_ sender: NSButton) { pressed(sender) }
  }
}

/// Never key and never main, whatever AppKit would make of a click: the
/// keyboard stays where the owner left it.
private final class ConsentPanelWindow: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// A button that takes the click that reaches it while the app is in the
/// background. Without it AppKit spends the first click on bringing the
/// window forward, and this window never comes forward.
final class FirstClickButton: NSButton {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The panel's ground. A press on it, or on a line of text, opens the
/// session; the controls take their own. Lit under the pointer, as the
/// window's plaque is.
final class ConsentPanelBody: NSVisualEffectView {
  var onPress: () -> Void = {}
  private var pressed = false
  private var hovered = false {
    didSet { if hovered != oldValue { updateLight() } }
  }
  /// Under everything else, clear until the pointer comes.
  private let light = NSView()

  override init(frame: NSRect) {
    super.init(frame: frame)
    translatesAutoresizingMaskIntoConstraints = false
    light.wantsLayer = true
    light.frame = bounds
    light.autoresizingMask = [.width, .height]
    addSubview(light)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("ConsentPanelBody is built in code") }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  /// The controls answer for themselves; everything else — the lines, the
  /// gaps between them — is the ground's.
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let hit = super.hitTest(point) else { return nil }
    var view: NSView? = hit
    while let current = view, current !== self {
      if current is NSButton { return current }
      view = current.superview
    }
    return self
  }

  override func mouseDown(with event: NSEvent) { pressed = true }

  /// A press let go outside the panel opens nothing.
  override func mouseUp(with event: NSEvent) {
    defer { pressed = false }
    guard pressed, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    onPress()
  }

  override func mouseEntered(with event: NSEvent) { hovered = true }
  override func mouseExited(with event: NSEvent) { hovered = false }

  private func updateLight() {
    var colour = CGColor.clear
    if hovered {
      effectiveAppearance.performAsCurrentDrawingAppearance {
        colour = NSColor.labelColor.withAlphaComponent(0.06).cgColor
      }
    }
    light.layer?.backgroundColor = colour
  }
}

/// When the panel is up: a plaque, and the window out of sight. Shown the
/// window, the panel goes — the window's own plaque is in front of the
/// owner; hidden again with the plaque still up, it comes back.
final class ConsentCorner {
  let panel: ConsentPanel
  private let windowShown: () -> Bool
  private var plaque: ConsentPlaqueText?
  private let sight = WindowSight()

  /// [answer] and [open] are told whose request the panel showed. A press
  /// on the words is the owner's own click: [showWindow] brings the window
  /// forward first, where [open] then opens the session, and the panel goes
  /// as the window's plaque comes into sight.
  init(
    panel: ConsentPanel = ConsentPanel(), windowShown: @escaping () -> Bool,
    showWindow: @escaping () -> Void,
    answer: @escaping (String, Bool, Bool, Bool) -> Void, open: @escaping (String) -> Void
  ) {
    self.panel = panel
    self.windowShown = windowShown
    panel.onAnswer = { [weak self] session, allow, remember, forSession in
      // The session the panel showed, which is Dart's latest unless it
      // changed under the press; then the press answers nothing.
      guard let self, self.plaque?.sessionId == session else { return }
      // Down at once: the window's next plaque, or none, comes back from
      // Dart, and a second press meanwhile must not answer it.
      self.plaque = nil
      self.panel.hide()
      answer(session, allow, remember, forSession)
    }
    panel.onOpen = { [weak self] in
      guard let session = self?.plaque?.sessionId else { return }
      showWindow()
      open(session)
      self?.windowChanged()
    }
  }

  /// The plaque as Dart has it now; nil when no request waits.
  func take(_ plaque: ConsentPlaqueText?) {
    self.plaque = plaque
    windowChanged()
  }

  func windowChanged() {
    if let plaque, !windowShown() {
      panel.show(plaque)
    } else {
      panel.hide()
    }
  }

  /// Whether [window], and the plaque in it, is in front of the owner.
  static func isShown(_ window: NSWindow?) -> Bool {
    guard let window else { return false }
    return isShown(
      occlusion: window.occlusionState, miniaturized: window.isMiniaturized,
      appHidden: NSApp.isHidden)
  }

  /// Some of the window is on the screen the owner is looking at, it is not
  /// in the Dock, and its app is not hidden. `isVisible` would not do: it
  /// stays true for a window on another desktop, behind an app in full
  /// screen or under other windows, where the owner sees no plaque and the
  /// agent's run would wait for him unseen. A window covered on the same
  /// desktop counts as out of sight for the same reason.
  static func isShown(
    occlusion: NSWindow.OcclusionState, miniaturized: Bool, appHidden: Bool
  ) -> Bool {
    occlusion.contains(.visible) && !miniaturized && !appHidden
  }

  /// Follows [window] in and out of sight. See `WindowSight`.
  func watch(_ window: NSWindow) {
    sight.watch(window) { [weak self] in self?.windowChanged() }
  }
}

/// Follows a window in and out of the owner's sight (`ConsentCorner.isShown`):
/// [changed] is told after anything that can take it there or back, and asks
/// for itself where the window is now. Told a turn later: a window about to
/// close is still on screen when it says so.
///
/// The desktop switch too, besides the occlusion that ought to come with it:
/// the corner's panel must not miss the one change it exists for, and one
/// more look costs nothing.
final class WindowSight {
  private var watching: [(NotificationCenter, NSObjectProtocol)] = []

  deinit {
    for (center, token) in watching { center.removeObserver(token) }
  }

  func watch(_ window: NSWindow, _ changed: @escaping () -> Void) {
    let app = NotificationCenter.default
    let changes: [(NotificationCenter, NSNotification.Name, Any?)] = [
      (app, NSWindow.didChangeOcclusionStateNotification, window),
      (app, NSWindow.didMiniaturizeNotification, window),
      (app, NSWindow.didDeminiaturizeNotification, window),
      (app, NSWindow.willCloseNotification, window),
      (app, NSWindow.didBecomeKeyNotification, window),
      (app, NSApplication.didHideNotification, NSApp),
      (app, NSApplication.didUnhideNotification, NSApp),
      (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification, nil),
    ]
    for (center, name, object) in changes {
      let token = center.addObserver(forName: name, object: object, queue: .main) { _ in
        DispatchQueue.main.async { changed() }
      }
      watching.append((center, token))
    }
  }
}

/// What the owner does to the window with AppKit's own buttons, keys and
/// menus, told to Dart under `windowState` for the journal of their actions
/// (task 356): the words are `WindowChange`'s in `lib/window/host_words.dart`.
/// Only what the window went through, so a cover of another app's window or
/// a switch of desktops is none of it: `WindowSight` follows those.
final class WindowStates {
  private var watching: [NSObjectProtocol] = []

  deinit {
    for token in watching { NotificationCenter.default.removeObserver(token) }
  }

  func watch(_ window: NSWindow, _ changed: @escaping (_ state: String) -> Void) {
    let changes: [(NSNotification.Name, Any?, String)] = [
      (NSWindow.willCloseNotification, window, "closed"),
      (NSWindow.didMiniaturizeNotification, window, "minimized"),
      (NSWindow.didDeminiaturizeNotification, window, "restored"),
      (NSWindow.didEnterFullScreenNotification, window, "fullScreen"),
      (NSWindow.didExitFullScreenNotification, window, "fullScreenLeft"),
      (NSApplication.didHideNotification, NSApp, "hidden"),
      (NSApplication.didUnhideNotification, NSApp, "unhidden"),
    ]
    for (name, object, state) in changes {
      watching.append(
        NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { _ in
          changed(state)
        })
    }
  }
}
