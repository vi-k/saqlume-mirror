import Cocoa
import XCTest

@testable import saqlume

/// The cmux half, with the CLI replaced by something the test can watch: what is
/// asked of it, in what order, with which identifiers.
final class CmuxTerminalTests: XCTestCase {
  private let tree = """
  {"windows":[{"id":"W-1","workspaces":[{"id":"S-1","panes":[{"id":"P-1","surfaces":[
    {"id":"F-1","tty":"ttys006","title":"one"},
    {"id":"F-2","tty":"ttys041","title":"two"}]}]}]}]}
  """

  /// The surface is asked for twice, with cmux brought forward in between.
  ///
  /// Measured on the owner's machine: he pressed the row for one session and
  /// landed in another. The panel asked for the right terminal — the log shows
  /// the tty of the row he pressed — and cmux answered that it had focused it;
  /// a moment later the tab in front was the one that had been there before.
  /// Bringing the application forward restores the surface its workspace
  /// remembers, over the one just asked for, so the asking has to come after.
  func testTheSurfaceIsAskedForAgainAfterCmuxIsBroughtForward() throws {
    let cli = FakeCmuxCLI(treeJSON: tree)
    var order: [String] = []
    let terminal = CmuxTerminal(
      locate: { URL(fileURLWithPath: "/Applications/cmux.app") },
      run: { executable, arguments in
        order.append(arguments[0])
        return try cli.run(executable, arguments)
      },
      bringForward: { order.append("bring-forward") })

    XCTAssertEqual(terminal.activate(tty: "ttys041"), .activated)

    let focusSurface = ["focus-panel", "--panel", "F-2", "--workspace", "S-1", "--window", "W-1"]
    XCTAssertEqual(cli.invocations, [
      ["tree", "--all", "--json", "--id-format", "uuids"],
      ["focus-window", "--window", "W-1"],
      focusSurface,
      focusSurface,
    ])
    XCTAssertEqual(
      order, ["tree", "focus-window", "focus-panel", "bring-forward", "focus-panel"],
      "the surface must be the last thing asked for, or what puts cmux in front undoes it")
    XCTAssertEqual(cli.executable?.path, "/Applications/cmux.app/Contents/Resources/bin/cmux")
  }

  /// Nothing is brought forward for a tty no surface shows: there is nothing to
  /// come forward to, and the owner keeps the window he is in.
  func testNothingIsBroughtForwardWhenNoSurfaceShowsTheTty() {
    let cli = FakeCmuxCLI(treeJSON: tree)
    var broughtForward = 0
    let terminal = CmuxTerminal(
      locate: { URL(fileURLWithPath: "/Applications/cmux.app") },
      run: cli.run,
      bringForward: { broughtForward += 1 })

    XCTAssertEqual(terminal.activate(tty: "ttys999"), .noSurface)

    XCTAssertEqual(broughtForward, 0)
  }

  func testATtyNoSurfaceShowsAsksNothingAfterTheTree() {
    let cli = FakeCmuxCLI(treeJSON: tree)
    let terminal = CmuxTerminal(locate: { URL(fileURLWithPath: "/Applications/cmux.app") }, run: cli.run)

    XCTAssertEqual(terminal.activate(tty: "ttys999"), .noSurface)
    XCTAssertEqual(cli.invocations.count, 1)
  }

  func testNoCmuxMeansNoTerminalAndNothingRuns() {
    let cli = FakeCmuxCLI(treeJSON: tree)
    let terminal = CmuxTerminal(locate: { nil }, run: cli.run)

    XCTAssertEqual(terminal.activate(tty: "ttys041"), .noTerminal)
    XCTAssertEqual(cli.invocations, [])
  }

  func testACliThatFailsIsReportedAsRefusing() {
    let cli = FakeCmuxCLI(treeJSON: tree, failure: NSError(domain: "test", code: 1))
    let terminal = CmuxTerminal(locate: { URL(fileURLWithPath: "/Applications/cmux.app") }, run: cli.run)

    XCTAssertEqual(terminal.activate(tty: "ttys041"), .terminalRefused)
  }

  /// The tree names the surface in front at its root, and the surface carries
  /// its tty. A page in front — markdown, a browser — has none, and neither does
  /// a tree with nothing in front.
  func testTheTtyOfTheSurfaceInFrontIsReadFromTheTree() {
    XCTAssertEqual(CmuxTerminal.activeTTY(in: Data(Self.terminalInFront.utf8)), "ttys041")
    XCTAssertNil(CmuxTerminal.activeTTY(in: Data(Self.pageInFront.utf8)))
    XCTAssertNil(CmuxTerminal.activeTTY(in: Data(tree.utf8)), "no `active` at the root")
    XCTAssertNil(CmuxTerminal.activeTTY(in: Data("not json".utf8)))
  }

  func testTheOwnersTerminalIsAskedOfTheTreeAndNothingElse() {
    let cli = FakeCmuxCLI(treeJSON: Self.terminalInFront)
    let terminal = CmuxTerminal(locate: { URL(fileURLWithPath: "/Applications/cmux.app") }, run: cli.run)

    XCTAssertEqual(terminal.ownerTerminal(), "ttys041")
    XCTAssertEqual(cli.invocations, [["tree", "--all", "--json", "--id-format", "uuids"]])
    XCTAssertNil(CmuxTerminal(locate: { nil }, run: cli.run).ownerTerminal())
  }

  static let terminalInFront = """
  {"active":{"surface_id":"F-2","surface_type":"terminal"},"windows":[{"id":"W-1","key":true,"workspaces":[{"id":"S-1","panes":[{"id":"P-1","surfaces":[
    {"id":"F-1","tty":"ttys006","title":"one","type":"terminal"},
    {"id":"F-2","tty":"ttys041","title":"two","type":"terminal"},
    {"id":"F-3","tty":null,"title":"notes.md","type":"markdown"}]}]}]}]}
  """

  static let pageInFront = """
  {"active":{"surface_id":"F-3","surface_type":"markdown"},"windows":[{"id":"W-1","key":true,"workspaces":[{"id":"S-1","panes":[{"id":"P-1","surfaces":[
    {"id":"F-1","tty":"ttys006","title":"one","type":"terminal"},
    {"id":"F-3","tty":null,"title":"notes.md","type":"markdown"}]}]}]}]}
  """

  static let otherTerminalInFront = """
  {"active":{"surface_id":"F-1","surface_type":"terminal"},"windows":[{"id":"W-1","key":true,"workspaces":[{"id":"S-1","panes":[{"id":"P-1","surfaces":[
    {"id":"F-1","tty":"ttys006","title":"one","type":"terminal"},
    {"id":"F-2","tty":"ttys041","title":"two","type":"terminal"}]}]}]}]}
  """
}

/// The watcher with cmux, macOS and the clock replaced by things the test can
/// move by hand: lines arrive when the test says, looks happen when it runs
/// what was scheduled, and what was passed on is written down.
final class OwnerTerminalWatcherTests: XCTestCase {
  func testPollingKeepsTheActiveTmuxPaneInsteadOfTheOuterTerminal() {
    let watch = ScriptWatch()
    var pane = "/dev/ttys046"
    watch.panes = TmuxPanes(
      locate: { URL(fileURLWithPath: "/opt/homebrew/bin/tmux") },
      run: { _, arguments in
        XCTAssertEqual(arguments.first, "list-clients", "focus lookup must be read-only")
        return Data((pane + "\n").utf8)
      })
    watch.watcher.start()
    watch.runScheduled()
    watch.watcher.arrived(at: "ttys046")

    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.watcher.ownerTerminal, "ttys046")

    pane = "/dev/ttys047"
    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.watcher.ownerTerminal, "ttys047")
  }

  func testTabsAreFollowedWithoutApplicationActivationEvents() {
    let watch = ScriptWatch()
    watch.watcher.start()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041"])

    watch.tty = "/dev/ttys006"
    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", "ttys006"])

    watch.tty = "/dev/ttys077"
    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", "ttys006", "ttys077"])

    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.reported.count, 3, "unchanged focus is not reported again")
  }

  func testPollingStopsAskingATerminalOnceAnotherApplicationIsInFront() {
    let watch = ScriptWatch()
    watch.watcher.start()
    watch.runScheduled()
    XCTAssertEqual(watch.reads, 1)

    watch.inFront = false
    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", nil])
    XCTAssertEqual(watch.reads, 1, "the terminal behind the browser is not queried")
    XCTAssertTrue(watch.scheduled.isEmpty, "polling sleeps until an application event")

    watch.inFront = true
    watch.tty = "/dev/ttys006"
    watch.watcher.applicationActivated()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", nil, "ttys006"])
    watch.tty = "/dev/ttys077"
    watch.runScheduled()
    watch.runScheduled()
    XCTAssertEqual(watch.reported.last!, "ttys077", "polling resumes on return")
  }

  private final class ScriptWatch {
    var panes: TmuxPanes?
    var tty = "/dev/ttys041"
    var inFront = true
    var reads = 0
    var scheduled: [() -> Void] = []
    var reported: [String?] = []

    lazy var watcher = OwnerTerminalWatcher(
      terminals: Terminals(
        adapters: [AppleScriptTerminal(
          dialect: .iTerm2,
          run: { [unowned self] _ in reads += 1; return tty },
          isRunning: { _ in true })],
        tmux: panes,
        frontmost: { [unowned self] in inFront ? "com.googlecode.iterm2" : "com.apple.Safari" },
        owner: { _ in nil }),
      locate: { nil },
      isRunning: { false },
      schedule: { [unowned self] _, block in scheduled.append(block) },
      workspace: NotificationCenter(),
      onChange: { [unowned self] in reported.append($0) })

    func runScheduled() {
      let due = scheduled
      scheduled = []
      due.forEach { $0() }
    }
  }

  func testStartingSubscribesAndLooksOnce() {
    let watch = Watch()

    watch.watcher.start()

    XCTAssertEqual(watch.subscriptions, 1)
    XCTAssertEqual(watch.scheduled.count, 1)
    XCTAssertEqual(watch.trees, 0, "not before the flurry has settled")
    watch.runScheduled()
    XCTAssertEqual(watch.trees, 1)
    XCTAssertEqual(watch.reported, ["ttys041"])
  }

  func testTheSubscriptionAsksForFocusEventsOnlyAndReconnectsByItself() {
    let watch = Watch()

    watch.watcher.start()

    XCTAssertEqual(watch.executable?.path, "/Applications/cmux.app/Contents/Resources/bin/cmux")
    XCTAssertEqual(
      watch.arguments,
      [
        "events", "--name", "window.keyed", "--name", "window.unkeyed", "--name",
        "workspace.selected", "--name", "pane.focused", "--name", "surface.focused",
        "--no-ack", "--no-heartbeat", "--reconnect",
      ])
  }

  func testAFlurryOfEventsIsOneLookAndOnlyAChangeIsPassedOn() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()

    watch.lines?()
    watch.lines?()
    watch.lines?()
    XCTAssertEqual(watch.scheduled.count, 1, "three events, one look")
    watch.runScheduled()
    XCTAssertEqual(watch.trees, 2)
    XCTAssertEqual(watch.reported, ["ttys041"], "the same terminal again is not news")

    watch.treeJSON = CmuxTerminalTests.otherTerminalInFront
    watch.lines?()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", "ttys006"])
  }

  func testCmuxBehindOtherApplicationsIsNoTerminalWithoutAskingTheTree() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()

    watch.inFront = false
    watch.watcher.applicationDeactivated()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", nil])
    XCTAssertEqual(watch.trees, 1, "what is not in front is not looked at")

    watch.inFront = true
    watch.watcher.applicationActivated()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", nil, "ttys041"])
  }

  /// The press is the strongest word there is about where the owner went, and
  /// for a terminal with no adapter it is the only one: nobody there can be
  /// asked which tab is in front, so the row went on calling for him after he
  /// had answered it.
  func testAPressSaysWhereTheOwnerWentAndIsNotErasedWhileHeIsThere() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041"])

    // Something with no adapter comes forward — Ghostty, Warp, kitty — and the
    // press names the session he asked for.
    watch.inFront = false
    watch.owns = true
    watch.watcher.arrived(at: "ttys077")
    XCTAssertEqual(watch.reported, ["ttys041", "ttys077"])

    watch.watcher.applicationActivated()
    watch.runScheduled()
    XCTAssertEqual(
      watch.reported, ["ttys041", "ttys077"],
      "he is still in the application he was sent to")

    // And he leaves it.
    watch.owns = false
    watch.watcher.applicationDeactivated()
    watch.runScheduled()
    XCTAssertEqual(watch.reported, ["ttys041", "ttys077", nil])
  }

  func testAPageInFrontIsNoTerminal() {
    let watch = Watch()
    watch.treeJSON = CmuxTerminalTests.pageInFront

    watch.watcher.start()
    watch.runScheduled()

    XCTAssertEqual(watch.reported, [], "nothing to nothing is not a change")
    XCTAssertNil(watch.watcher.ownerTerminal)
  }

  func testASubscriptionThatCannotStartLeavesTheRestWorking() {
    let watch = Watch()
    watch.startFails = true

    watch.watcher.start()
    watch.runScheduled()

    XCTAssertEqual(watch.subscriptions, 1)
    XCTAssertEqual(watch.reported, ["ttys041"], "activation still asks the tree")
  }

  /// Another terminal launched beside a cmux that is followed is no failure,
  /// and the journal the owner sends does not say it is (the review of task
  /// 511); one that cannot be followed is said.
  func testOnlyASubscriptionThatFailedIsAnError() {
    let watch = Watch()
    let said = toldToTheWindow {
      watch.watcher.start()
      watch.watcher.applicationLaunched()
    }
    XCTAssertEqual(watch.subscriptions, 1)
    XCTAssertEqual(said, [])

    let refused = Watch()
    refused.startFails = true
    XCTAssertEqual(
      toldToTheWindow { refused.watcher.start() },
      ["cmux events could not be started; focus inside cmux is not followed."])
  }

  func testCmuxQuittingIsNoTerminalAndItsReturnIsWatchedAgain() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()

    watch.running = false
    watch.watcher.applicationTerminated()
    XCTAssertEqual(watch.cancelled, 1)
    XCTAssertEqual(watch.reported, ["ttys041", nil], "said at once, with no tree to ask")

    watch.running = true
    watch.watcher.applicationLaunched()
    watch.runScheduled()
    XCTAssertEqual(watch.subscriptions, 2)
    XCTAssertEqual(watch.reported, ["ttys041", nil, "ttys041"])
  }

  func testADeadSubscriptionIsStartedAgainWhileCmuxRuns() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()

    watch.ended?()
    XCTAssertEqual(watch.scheduled.map(\.0), [OwnerTerminalWatcher.resubscribeDelay])
    watch.runScheduled()
    XCTAssertEqual(watch.subscriptions, 2)

    watch.running = false
    watch.ended?()
    XCTAssertEqual(watch.scheduled.count, 0, "cmux is gone; its launch will start one")
  }

  /// The exit callback is built before the subscription it belongs to exists,
  /// so it cannot hold a reference to it and used to clear the field whatever
  /// was in it. A process that ended long after the watcher had opened a newer
  /// one threw that newer one away, and two seconds later a third joined it.
  func testAnOldSubscriptionEndingDoesNotThrowAwayTheOneRunningNow() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()
    let first = watch.ended

    watch.running = false
    watch.watcher.applicationTerminated()
    watch.running = true
    watch.watcher.applicationLaunched()
    watch.runScheduled()
    XCTAssertEqual(watch.subscriptions, 2)

    first?()

    XCTAssertEqual(
      watch.scheduled.count, 0, "the one running now is not the one that ended")
    watch.runScheduled()
    XCTAssertEqual(watch.subscriptions, 2, "and no third was opened")
  }

  /// The window quitting ends its `cmux events`, and nothing opens another:
  /// with `--reconnect` the process outlived every window and every test host
  /// that started it, 617 of them by 2026-11-03, and the terminals they held
  /// on their input left none for a new console.
  func testStoppingEndsTheSubscriptionAndNothingOpensAnother() {
    let watch = Watch()
    watch.watcher.start()
    watch.runScheduled()
    let ended = watch.ended

    watch.watcher.stop()
    XCTAssertEqual(watch.cancelled, 1)

    ended?()
    XCTAssertEqual(watch.scheduled.count, 0, "its end asks for no new one")
    watch.watcher.applicationLaunched()
    watch.runScheduled()
    XCTAssertEqual(watch.subscriptions, 1, "nor does cmux coming back")
  }

  /// `cmux events` reads nothing, and an input inherited from the window held
  /// the terminal the window was started from for as long as the process
  /// lived. Its input is `/dev/null`, whatever the parent's is.
  func testTheSubscriptionReadsFromNullAndNotFromTheWindowsInput() throws {
    let saved = dup(0)
    let pipe = Pipe()
    dup2(pipe.fileHandleForReading.fileDescriptor, 0)
    defer {
      dup2(saved, 0)
      close(saved)
    }
    let said = expectation(description: "the shell says what its input is")
    let ended = expectation(description: "the shell ends")
    var lines = 0
    let subscription = OwnerTerminalWatcher.stream(
      URL(fileURLWithPath: "/bin/sh"),
      ["-c", #"[ "$(stat -L -f '%d %i' /dev/fd/0)" = "$(stat -L -f '%d %i' /dev/null)" ] && echo null"#],
      onLine: {
        lines += 1
        said.fulfill()
      },
      onExit: { ended.fulfill() })
    XCTAssertNotNil(subscription)
    wait(for: [said, ended], timeout: 10)
    XCTAssertEqual(lines, 1)
  }

  /// The helper tells an orphaned subscription from anything else by this
  /// marker, so the child has to carry it, with the window's own pid.
  func testTheSubscriptionCarriesTheWindowsPidInItsEnvironment() throws {
    let window = ProcessInfo.processInfo.processIdentifier
    let said = expectation(description: "the shell says it is marked")
    let ended = expectation(description: "the shell ends")
    var lines = 0
    let subscription = OwnerTerminalWatcher.stream(
      URL(fileURLWithPath: "/bin/sh"),
      [
        "-c",
        #"[ "$SAQLUME_WINDOW_PID" = "$1" ] && [ "$CMUX_QUIET" = 1 ] && echo marked"#,
        "sh", String(window),
      ],
      onLine: {
        lines += 1
        said.fulfill()
      },
      onExit: { ended.fulfill() })
    XCTAssertNotNil(subscription)
    wait(for: [said, ended], timeout: 10)
    XCTAssertEqual(lines, 1)
    XCTAssertEqual(OwnerTerminalWatcher.windowMarker, "SAQLUME_WINDOW_PID")
  }

  private final class Watch {
    var treeJSON = CmuxTerminalTests.terminalInFront
    var running = true
    var inFront = true
    /// Whether whatever is in front owns the tty last reported — what a
    /// terminal with no adapter can still answer for.
    var owns = false
    var startFails = false
    var subscriptions = 0
    var cancelled = 0
    var trees = 0
    var executable: URL?
    var arguments: [String]?
    var lines: (() -> Void)?
    var ended: (() -> Void)?
    var scheduled: [(TimeInterval, () -> Void)] = []
    var reported: [String?] = []

    private let cmux = URL(fileURLWithPath: "/Applications/cmux.app")

    lazy var watcher = OwnerTerminalWatcher(
      terminals: Terminals(
        adapters: [
          CmuxTerminal(
            locate: { [unowned self] in cmux },
            run: { [unowned self] _, _ in
              trees += 1
              return Data(treeJSON.utf8)
            })
        ],
        tmux: nil,
        // What the front application is, as macOS would say it: cmux itself, or
        // something that is not a terminal at all.
        frontmost: { [unowned self] in
          if inFront { return CmuxTerminal.bundleIdentifier }
          // Something with no adapter: the application the press sent him to,
          // or a browser that owns nothing of his.
          return owns ? NSRunningApplication.current.bundleIdentifier : "com.apple.Safari"
        },
        owner: { [unowned self] _ in owns ? NSRunningApplication.current : nil }),
      locate: { [unowned self] in cmux },
      subscribe: { [unowned self] executable, arguments, onLine, onExit in
        subscriptions += 1
        self.executable = executable
        self.arguments = arguments
        if startFails { return nil }
        lines = onLine
        ended = onExit
        return CmuxEventSubscription(cancel: { [unowned self] in cancelled += 1 })
      },
      isRunning: { [unowned self] in running },
      schedule: { [unowned self] delay, block in scheduled.append((delay, block)) },
      workspace: NotificationCenter(),
      onChange: { [unowned self] tty in reported.append(tty) })

    func runScheduled() {
      let due = scheduled
      scheduled = []
      due.forEach { $0.1() }
    }
  }
}

private final class FakeCmuxCLI {
  private let treeJSON: String
  private let failure: Error?
  private(set) var invocations: [[String]] = []
  private(set) var executable: URL?

  init(treeJSON: String, failure: Error? = nil) {
    self.treeJSON = treeJSON
    self.failure = failure
  }

  func run(_ executable: URL, _ arguments: [String]) throws -> Data {
    if let failure { throw failure }
    self.executable = executable
    invocations.append(arguments)
    return arguments.first == "tree" ? Data(treeJSON.utf8) : Data("OK".utf8)
  }
}

/// The scripts, read rather than run. Nothing here sends an Apple Event: what
/// is checked is that each dialect addresses its own application by identifier
/// and carries the tty it was asked about.
final class AppleScriptTerminalDialectTests: XCTestCase {
  func testEachDialectAddressesItsOwnApplicationByIdentifier() {
    let terminal = AppleScriptTerminalDialect.terminal
    let iTerm = AppleScriptTerminalDialect.iTerm2

    // By identifier and never by name: iTerm2's bundle is `iTerm.app`, and a
    // script that says «iTerm2» is asking macOS to guess.
    for script in [terminal.focus("/dev/ttys002"), terminal.owner] {  // device paths
      XCTAssertTrue(script.contains("application id \"com.apple.Terminal\""), script)
    }
    for script in [iTerm.focus("/dev/ttys002"), iTerm.owner] {
      XCTAssertTrue(script.contains("application id \"com.googlecode.iterm2\""), script)
    }
  }

  /// «None» has two meanings and they are different defects: a terminal that
  /// walked its sessions and matched none, and a terminal with nothing to walk.
  func testTheFocusScriptCountsWhatItWalked() {
    for script in [
      AppleScriptTerminalDialect.terminal.focus("/dev/ttys041"),
      AppleScriptTerminalDialect.iTerm2.focus("/dev/ttys041"),
    ] {
      XCTAssertTrue(script.contains("set seen to 0"), script)
      XCTAssertTrue(script.contains("return \"none:\" & seen"), script)
    }
  }

  func testTheFocusScriptLooksForTheDeviceItWasGiven() {
    XCTAssertTrue(
      AppleScriptTerminalDialect.terminal.focus("/dev/ttys041")
        .contains("tty of t is \"/dev/ttys041\""))
    XCTAssertTrue(
      AppleScriptTerminalDialect.iTerm2.focus("/dev/ttys041")
        .contains("tty of s is \"/dev/ttys041\""))
  }

  /// The two vocabularies. Saqlume says `ttys041` everywhere — cmux's tree, the
  /// wire, the channel's guard — and AppleScript says `/dev/ttys041`. Compared
  /// without converting, the script matches nothing and the terminal answers
  /// «no such tab» for a tab that is right there.
  func testTheTtySaqlumeSpeaksBecomesTheDeviceAppleScriptSpeaks() {
    XCTAssertEqual(TerminalDevice.path(of: "ttys041"), "/dev/ttys041")
    XCTAssertEqual(TerminalDevice.name(ofPath: "/dev/ttys041"), "ttys041")
    XCTAssertEqual(TerminalDevice.name(ofPath: "missing value"), "missing value")
  }
}

/// The AppleScript half, with `osascript` replaced by something the test can
/// watch.
final class AppleScriptTerminalTests: XCTestCase {
  func testATerminalThatIsNotRunningIsNotSpokenTo() {
    var scripts: [String] = []
    let terminal = AppleScriptTerminal(
      dialect: .terminal,
      run: { script in
        scripts.append(script)
        return "ok"
      },
      isRunning: { _ in false })

    XCTAssertEqual(terminal.activate(tty: "ttys002"), .noTerminal)
    XCTAssertNil(terminal.ownerTerminal())
    // Not an optimisation: the first Apple Event to an application raises the
    // system's permission dialog, and a terminal the owner never opened is a
    // question he has no reason to answer.
    XCTAssertEqual(scripts, [], "nothing was said to it")
  }

  func testTheAnswerOfTheScriptBecomesTheOutcome() {
    func outcome(_ answer: @escaping @autoclosure () throws -> String) -> TerminalActivation {
      AppleScriptTerminal(
        dialect: .terminal, run: { _ in try answer() }, isRunning: { _ in true }
      ).activate(tty: "ttys002")
    }

    XCTAssertEqual(outcome("ok"), .activated)
    XCTAssertEqual(outcome("none:0"), .noSurface, "nothing to walk")
    XCTAssertEqual(outcome("none:41"), .noSurface, "forty-one sessions, none of them this one")
    XCTAssertEqual(
      outcome(try { throw NSError(domain: "osascript", code: -1743) }()),
      .terminalRefused,
      "a refusal of permission arrives as an error like any other")
  }

  func testTheOwnersTerminalIsTakenOnlyWhenItLooksLikeATty() {
    func owner(_ answer: String) -> String? {
      AppleScriptTerminal(
        dialect: .terminal, run: { _ in answer }, isRunning: { _ in true }
      ).ownerTerminal()
    }

    XCTAssertEqual(owner("/dev/ttys002"), "ttys002", "the device path comes back as a name")
    XCTAssertNil(owner(""), "no window open")
    XCTAssertNil(owner("missing value"), "what AppleScript says when it has nothing")
  }
}

/// Choosing between terminals, which is two rules and no setting.
final class TerminalsTests: XCTestCase {
  func testTheFirstTerminalThatBringsTheSessionForwardWins() {
    let refuses = FakeTerminal(identifier: "one", outcome: .noSurface)
    let brings = FakeTerminal(identifier: "two", outcome: .activated)
    let never = FakeTerminal(identifier: "three", outcome: .activated)

    let outcome = Terminals(
      adapters: [refuses, brings, never], tmux: nil, frontmost: { nil }, owner: { _ in nil }
    ).activate(tty: "ttys002")

    XCTAssertEqual(outcome, .activated)
    XCTAssertEqual(never.asked, 0, "nobody is asked after the session is in front")
  }

  func testWhenNoneBringsItForwardTheAnswerIsTheOneThatSaidTheMost() {
    func answer(_ outcomes: [TerminalActivation]) -> TerminalActivation {
      Terminals(
        adapters: outcomes.enumerated().map {
          FakeTerminal(identifier: "\($0.offset)", outcome: $0.element)
        },
        tmux: nil,
        frontmost: { nil },
        owner: { _ in nil }
      ).activate(tty: "ttys002")
    }

    XCTAssertEqual(answer([.noTerminal, .noTerminal]), .noTerminal)
    XCTAssertEqual(answer([.noTerminal, .noSurface]), .noSurface)
    XCTAssertEqual(
      answer([.noSurface, .terminalRefused, .noTerminal]),
      .terminalRefused,
      "an error is a lead; «no such tab» is only a fact about that terminal")
  }

  func testTheTerminalTheOwnerIsLookingAtIsTheOneInFront() {
    let cmux = FakeTerminal(identifier: "com.cmuxterm.app", outcome: .noSurface)
    let terminal = FakeTerminal(identifier: "com.apple.Terminal", outcome: .noSurface)
    var front: String? = "com.apple.Terminal"
    let terminals = Terminals(adapters: [cmux, terminal], tmux: nil, frontmost: { front })

    XCTAssertIdentical(terminals.frontTerminal() as? FakeTerminal, terminal)

    front = "com.cmuxterm.app"
    XCTAssertIdentical(terminals.frontTerminal() as? FakeTerminal, cmux)

    // With two terminals open the one behind would say which tab it shows just
    // as readily, and it would be the wrong tab.
    front = "com.google.Chrome"
    XCTAssertNil(terminals.frontTerminal())
  }

  /// The last resort, and it must not fire when the press already worked.
  func testWhenNothingCanAddressTheTabTheApplicationComesForward() {
    var forwarded: [String] = []
    let application = NSRunningApplication.current

    let outcome = Terminals(
      adapters: [FakeTerminal(identifier: "one", outcome: .noSurface)],
      tmux: nil,
      frontmost: { nil },
      owner: { _ in application },
      bringForward: { forwarded.append($0.bundleIdentifier ?? "unnamed") }
    ).activate(tty: "ttys002")

    XCTAssertEqual(outcome, .applicationOnly)
    XCTAssertEqual(forwarded.count, 1)
    XCTAssertTrue(outcome.arrived, "landing in the right application is landing")
  }

  func testATabThatWasFoundIsNotFollowedByTheLastResort() {
    let outcome = Terminals(
      adapters: [FakeTerminal(identifier: "one", outcome: .activated)],
      tmux: nil,
      frontmost: { nil },
      owner: { _ in XCTFail("asked after the press worked"); return nil },
      bringForward: { _ in XCTFail("brought forward after the press worked") }
    ).activate(tty: "ttys002")

    XCTAssertEqual(outcome, .activated)
  }

  func testTheTerminalsAreNamedSoTheirComingAndGoingCanBeWatched() {
    let terminals = Terminals(
      adapters: [
        FakeTerminal(identifier: "one", outcome: .noSurface),
        FakeTerminal(identifier: "two", outcome: .noSurface),
      ], tmux: nil, frontmost: { nil })

    XCTAssertEqual(terminals.bundleIdentifiers, ["one", "two"])
  }

  /// An application with a bundle is opened by LaunchServices, which brings
  /// the running one forward.
  func testABundledApplicationIsAlsoAskedOfLaunchServices() {
    let bundle = URL(fileURLWithPath: "/Applications/Ghostty.app", isDirectory: true)

    XCTAssertEqual(
      Terminals.launchServicesURL(bundleIdentifier: "com.mitchellh.ghostty", bundleURL: bundle),
      bundle)
  }

  /// The emulator's `qemu-system-aarch64` has no bundle and its URL is the
  /// executable itself: LaunchServices opened that in a terminal, a second
  /// emulator that died on dyld, and the terminal took the front away from the
  /// emulator just brought there — the owner's press of 2026-11-05.
  func testAnApplicationWithoutABundleIsNotOpenedAgain() {
    let executable = URL(
      fileURLWithPath: "/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64")

    XCTAssertNil(Terminals.launchServicesURL(bundleIdentifier: nil, bundleURL: executable))
  }
}

/// Whether an application is running, which had to stop being asked of
/// LaunchServices.
final class RunningApplicationTests: XCTestCase {
  /// Measured on the owner's machine: at one press
  /// `runningApplications(withBundleIdentifier:)` answered that iTerm2 was not
  /// running while, in the same process and the same instant, AppKit's own list
  /// carried `com.googlecode.iterm2`. Whatever this build asks, it must agree
  /// with that list.
  func testRunningIsWhatAppKitsOwnListSays() {
    let byList = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
    for identifier in Set(byList).prefix(8) {
      XCTAssertTrue(isApplicationRunning(identifier), identifier)
    }
    XCTAssertFalse(isApplicationRunning("com.saqlume.NothingIsCalledThis"))
  }
}

private final class FakeTerminal: TerminalAdapter {
  let bundleIdentifier: String
  private let outcome: TerminalActivation
  private(set) var asked = 0

  init(identifier: String, outcome: TerminalActivation) {
    self.bundleIdentifier = identifier
    self.outcome = outcome
  }

  func activate(tty: String) -> TerminalActivation {
    asked += 1
    return outcome
  }

  func ownerTerminal() -> String? { nil }
}

/// WezTerm, with its command line replaced by the answers it actually gave on
/// the owner's machine.
final class WezTermTerminalTests: XCTestCase {
  /// Trimmed from a real `wezterm cli list --format json`.
  private let panes = """
    [{"window_id":0,"tab_id":0,"pane_id":0,"workspace":"default",
      "title":"t-wizterm","is_active":true,"tty_name":"/dev/ttys040"},
     {"window_id":0,"tab_id":1,"pane_id":3,"workspace":"default",
      "title":"other","is_active":false,"tty_name":"/dev/ttys055"}]
    """
  /// And from a real `wezterm cli list-clients --format json`.
  private let clients = """
    [{"username":"user","pid":17228,"workspace":"default","focused_pane_id":3}]
    """

  func testThePaneIsFoundByTheDeviceTheTtyNames() {
    XCTAssertEqual(WezTermTerminal.pane(showing: "ttys040", in: Data(panes.utf8)), 0)
    XCTAssertEqual(WezTermTerminal.pane(showing: "ttys055", in: Data(panes.utf8)), 3)
    XCTAssertNil(WezTermTerminal.pane(showing: "ttys999", in: Data(panes.utf8)))
  }

  func testTheOwnersPaneIsTheFocusedOneAndComesBackAsAName() {
    let focused = WezTermTerminal.focusedPane(in: Data(clients.utf8))
    XCTAssertEqual(focused, 3)
    XCTAssertEqual(
      WezTermTerminal.tty(ofPane: 3, in: Data(panes.utf8)), "ttys055",
      "the device path comes back as the name Saqlume speaks")
  }

  func testThePaneIsShownAgainAfterTheApplicationComesForward() throws {
    var calls: [[String]] = []
    var forwarded = 0
    let terminal = WezTermTerminal(
      locate: { URL(fileURLWithPath: "/Applications/WezTerm.app") },
      run: { [panes] _, arguments in
        calls.append(arguments)
        return arguments.contains("list") ? Data(panes.utf8) : Data()
      },
      isRunning: { _ in true },
      bringForward: { forwarded += 1 })

    XCTAssertEqual(terminal.activate(tty: "ttys040"), .activated)

    // The lesson cmux taught: bringing an application forward puts back what it
    // was showing, so the pane is asked for on both sides of that.
    XCTAssertEqual(
      calls.map { $0.joined(separator: " ") },
      [
        "cli list --format json",
        "cli activate-pane --pane-id 0",
        "cli activate-pane --pane-id 0",
      ])
    XCTAssertEqual(forwarded, 1)
  }

  func testATtyNoPaneShowsIsNoSurfaceAndNothingIsActivated() {
    var calls: [[String]] = []
    let terminal = WezTermTerminal(
      locate: { URL(fileURLWithPath: "/Applications/WezTerm.app") },
      run: { [panes] _, arguments in
        calls.append(arguments)
        return Data(panes.utf8)
      },
      isRunning: { _ in true },
      bringForward: { XCTFail("nothing to come forward for") })

    XCTAssertEqual(terminal.activate(tty: "ttys999"), .noSurface)
    XCTAssertEqual(calls.count, 1, "asked once and stopped")
  }
}

/// kitty, with its socket answers replaced by what it actually printed on the
/// owner's machine — trimmed of the two hundred lines of layout that say
/// nothing about which window holds which session.
final class KittyTerminalTests: XCTestCase {
  private let list = """
    [{"id":1,"is_focused":true,"tabs":[{"id":1,"windows":[
      {"id":1,"pid":86563,"is_focused":true,"cwd":"/Users/user",
       "foreground_processes":[{"pid":86811,"cwd":"/Users/user","cmdline":["node"]}]},
      {"id":4,"pid":90001,"is_focused":false,"cwd":"/Users/user",
       "foreground_processes":[]}
    ]}]}]
    """

  /// kitty listens only where it was told and appends its own process to the
  /// path: the path as written in the file connects to nothing.
  func testTheSocketIsWhatTheConfigurationSaysWithKittysProcessAfterIt() {
    XCTAssertEqual(
      KittyTerminal.listenOn(in: "allow_remote_control socket-only\nlisten_on unix:/tmp/mykitty\n"),
      "/tmp/mykitty")
    XCTAssertNil(
      KittyTerminal.listenOn(in: "allow_remote_control yes\n"),
      "remote control on is not the same as listening")
    XCTAssertNil(
      KittyTerminal.listenOn(in: "listen_on tcp:localhost:4321\n"),
      "only a socket on this machine")
  }

  /// The one terminal addressed by process rather than by tty, because its
  /// windows publish no tty at all.
  func testTheWindowIsTheOneRunningAProcessOfThatTerminal() {
    XCTAssertEqual(KittyTerminal.window(running: [86563], in: Data(list.utf8)), 1)
    XCTAssertEqual(
      KittyTerminal.window(running: [86811], in: Data(list.utf8)), 1,
      "what runs in front of the shell counts too")
    XCTAssertEqual(KittyTerminal.window(running: [90001], in: Data(list.utf8)), 4)
    XCTAssertNil(KittyTerminal.window(running: [4242], in: Data(list.utf8)))
  }

  func testTheOwnersWindowIsTheFocusedOne() {
    XCTAssertEqual(KittyTerminal.focusedWindowProcess(in: Data(list.utf8)), 86563)
  }

  /// Two sessions in one kitty window, one tab each — the shape on the owner's
  /// machine, measured 2026-09-08. kitty marks the active window of **every**
  /// tab as focused, not only the tab it is showing, so «the first focused
  /// window» is the first tab whatever is in front.
  ///
  /// What that cost: pressing the second session's row sent the owner to its
  /// tab, and the watcher then reported the first tab's tty a sixth of a second
  /// later. Two devices, two sessions marked seen, and the row he had not
  /// answered stopped asking. Caught in his own log:
  ///
  /// ```text
  /// 08:45:15.260  owner terminal ttys052   ← the press
  /// 08:45:15.420  owner terminal ttys042   ← the watcher, 160 ms later
  /// ```
  private let twoTabs = """
    [{"id":1,"is_focused":true,"is_active":true,"tabs":[
      {"id":1,"is_active":false,"is_focused":false,"windows":[
        {"id":1,"pid":86563,"is_focused":true,"is_active":true,
         "foreground_processes":[{"pid":86619,"cmdline":["claude"]}]}
      ]},
      {"id":2,"is_active":true,"is_focused":true,"windows":[
        {"id":2,"pid":87389,"is_focused":true,"is_active":true,
         "foreground_processes":[{"pid":87478,"cmdline":["claude"]}]}
      ]}
    ]}]
    """

  func testTheOwnersWindowIsInTheTabKittyIsShowing() {
    XCTAssertEqual(
      KittyTerminal.focusedWindowProcess(in: Data(twoTabs.utf8)), 87389,
      "the tab in front holds the session he is looking at")
  }

  /// The press itself still finds either tab: what is matched there is the
  /// process, and a window nobody is looking at is exactly what has to be
  /// brought forward.
  func testEitherTabIsStillFoundByWhatRunsInIt() {
    XCTAssertEqual(KittyTerminal.window(running: [86619], in: Data(twoTabs.utf8)), 1)
    XCTAssertEqual(KittyTerminal.window(running: [87478], in: Data(twoTabs.utf8)), 2)
  }

  func testWithoutASocketNothingIsSaidToKitty() {
    let kitty = KittyTerminal(
      locate: { URL(fileURLWithPath: "/Applications/kitty.app") },
      run: { _, _ in XCTFail("asked"); return Data() },
      isRunning: { _ in true },
      socket: { nil },
      processes: { _ in [86563] },
      bringForward: {})

    XCTAssertEqual(kitty.activate(tty: "ttys042"), .noTerminal)
    XCTAssertNil(kitty.ownerTerminal())
  }

  func testTheWindowIsShownAgainAfterTheApplicationComesForward() {
    var calls: [[String]] = []
    var forwarded = 0
    let kitty = KittyTerminal(
      locate: { URL(fileURLWithPath: "/Applications/kitty.app") },
      run: { [list] _, arguments in
        calls.append(arguments)
        return arguments.last == "ls" ? Data(list.utf8) : Data()
      },
      isRunning: { _ in true },
      socket: { "/tmp/mykitty-86550" },
      processes: { _ in [86563] },
      bringForward: { forwarded += 1 })

    XCTAssertEqual(kitty.activate(tty: "ttys042"), .activated)
    XCTAssertEqual(
      calls.map { $0.joined(separator: " ") },
      [
        "@ --to unix:/tmp/mykitty-86550 ls",
        "@ --to unix:/tmp/mykitty-86550 focus-window --match id:1",
        "@ --to unix:/tmp/mykitty-86550 focus-window --match id:1",
      ])
    XCTAssertEqual(forwarded, 1)
  }

  func testATerminalWithNoProcessesOnItIsNoSurface() {
    let kitty = KittyTerminal(
      locate: { URL(fileURLWithPath: "/Applications/kitty.app") },
      run: { _, _ in XCTFail("asked about a terminal with nothing on it"); return Data() },
      isRunning: { _ in true },
      socket: { "/tmp/mykitty-86550" },
      processes: { _ in [] },
      bringForward: {})

    XCTAssertEqual(kitty.activate(tty: "ttys042"), .noSurface)
  }
}

/// tmux, with its output replaced by what it actually printed on the owner's
/// machine.
final class TmuxPanesTests: XCTestCase {
  private func tmux(
    answers: @escaping ([String]) -> String,
    calls: @escaping ([String]) -> Void = { _ in }
  ) -> TmuxPanes {
    TmuxPanes(
      locate: { URL(fileURLWithPath: "/opt/homebrew/bin/tmux") },
      run: { _, arguments in
        calls(arguments)
        return Data(answers(arguments).utf8)
      })
  }

  /// tmux does the matching, because the separator does not survive its own
  /// output: a tab in the format comes back as an underscore. The first version
  /// asked for four tab-separated fields and so matched nothing, ever.
  func testTmuxIsAskedToMatchTheDeviceItself() {
    XCTAssertEqual(TmuxPanes.filter(tty: "ttys046"), "#{==:#{pane_tty},/dev/ttys046}")
  }

  func testAPaneIsSelectedAndTheClientsTtyComesBack() {
    var calls: [[String]] = []
    let panes = tmux(
      answers: { arguments in
        switch arguments.first {
        case "list-panes": "%3\n"
        case "display-message": "3\n"
        case "list-clients": "/dev/ttys045\n"
        default: ""
        }
      }, calls: { calls.append($0) })

    XCTAssertEqual(panes.resolve(tty: "ttys046"), "ttys045")
    XCTAssertEqual(
      calls.map { $0[0] },
      ["list-panes", "display-message", "select-window", "select-pane", "list-clients"])
    // Every command takes the pane's own identifier, so nothing has to be
    // parsed back out of a session, a window and an index.
    XCTAssertEqual(calls[2], ["select-window", "-t", "%3"])
    XCTAssertEqual(calls[3], ["select-pane", "-t", "%3"])
    XCTAssertEqual(calls[4], ["list-clients", "-F", "#{client_tty}", "-t", "3"])
  }

  func testActivePaneLookupMatchesOnlyTheVisibleClientWithoutChangingFocus() {
    var calls: [[String]] = []
    let panes = tmux(
      answers: { _ in "\n/dev/ttys046\n\n" },
      calls: { calls.append($0) })

    XCTAssertEqual(panes.activePane(clientTTY: "ttys041"), "ttys046")
    XCTAssertEqual(calls, [[
      "list-clients", "-F", "#{?#{==:#{client_tty},/dev/ttys041},#{pane_tty},}",
    ]])
  }

  func testAnAbsentOrInvalidActivePaneDoesNotReplaceTheTerminalTty() {
    for answer in ["", "\n\n", "not-a-terminal"] {
      let terminals = Terminals(
        adapters: [], tmux: tmux(answers: { _ in answer }))
      XCTAssertEqual(terminals.sessionTerminal(for: "ttys041"), "ttys041")
    }
    let unavailable = TmuxPanes(
      locate: { nil }, run: { _, _ in XCTFail("tmux is absent"); return Data() })
    XCTAssertNil(unavailable.activePane(clientTTY: "ttys041"))
  }

  /// A tty tmux does not hold answers with nothing at all rather than an error.
  func testATtyTmuxDoesNotHoldResolvesToNothing() {
    var calls: [[String]] = []
    let panes = tmux(answers: { _ in "" }, calls: { calls.append($0) })

    XCTAssertNil(panes.resolve(tty: "ttys046"))
    XCTAssertEqual(calls.map { $0[0] }, ["list-panes"], "asked once and stopped")
  }

  /// A session nobody is attached to is in no window, so there is nothing to
  /// bring forward and the pane selection alone would be a press that did
  /// nothing visible.
  func testADetachedSessionResolvesToNothing() {
    let panes = tmux(answers: { arguments in
      switch arguments.first {
      case "list-panes": "%3\n"
      case "display-message": "3\n"
      default: ""
      }
    })

    XCTAssertNil(panes.resolve(tty: "ttys046"))
  }

  func testWithoutTmuxNothingIsAsked() {
    XCTAssertNil(
      TmuxPanes(locate: { nil }, run: { _, _ in XCTFail("asked"); return Data() })
        .resolve(tty: "ttys048"))
  }
}

/// A banner press whose handover lost to Saqlume's own activation.
final class BannerHandoverTests: XCTestCase {
  private let pressed = Date(timeIntervalSince1970: 1_000)

  /// Measured on the owner's machine 2026-10-14 at 17:13:52: the banner press
  /// asked cmux forward at .953, Saqlume became active at .109 of the next
  /// second, and the terminal stayed behind it — his word was «после нажатия
  /// на уведомление терминал открылся, но сессия в панели не выделилась».
  func testActivationSoonAfterThePressAsksForTheTerminalAgain() {
    var handover = BannerHandover()
    handover.pressed(tty: "ttys000", at: pressed)
    XCTAssertEqual(handover.becameActive(at: pressed.addingTimeInterval(0.16)), "ttys000")
  }

  /// Once: the second activation is the owner coming to Saqlume himself.
  func testThePressIsAnsweredOnce() {
    var handover = BannerHandover()
    handover.pressed(tty: "ttys000", at: pressed)
    _ = handover.becameActive(at: pressed.addingTimeInterval(0.2))
    XCTAssertNil(handover.becameActive(at: pressed.addingTimeInterval(0.4)))
  }

  /// Opening the dashboard later is his own errand, not the banner's.
  func testALateActivationIsTheOwnersOwn() {
    var handover = BannerHandover()
    handover.pressed(tty: "ttys000", at: pressed)
    XCTAssertNil(
      handover.becameActive(at: pressed.addingTimeInterval(BannerHandover.window + 0.1)))
    XCTAssertNil(handover.becameActive(at: pressed.addingTimeInterval(0.2)))
  }

  func testWithoutAPressThereIsNothingToAskFor() {
    var handover = BannerHandover()
    XCTAssertNil(handover.becameActive(at: pressed))
  }
}
