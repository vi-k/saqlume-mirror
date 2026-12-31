import Cocoa
import XCTest

@testable import saqlume

/// The consoles in the centre as one of the terminals: found by any of their
/// ttys, and the owner's only while the window is the key one and the centre
/// shows a console.
final class ConsoleTerminalTests: XCTestCase {
  func testItBringsTheWindowForwardOnAnyOfItsConsolesAndNoOtherTerminal() {
    var broughtForward: [String] = []
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume") {
      broughtForward.append($0)
    }

    XCTAssertEqual(consoles.activate(tty: "ttys012"), .noTerminal, "no console runs yet")
    consoles.remember(ttys: ["ttys012", "ttys013"], shown: "ttys012")
    XCTAssertEqual(consoles.activate(tty: "ttys041"), .noSurface)
    XCTAssertEqual(broughtForward, [])
    XCTAssertEqual(consoles.activate(tty: "ttys013"), .activated, "a hidden console comes too")
    XCTAssertEqual(broughtForward, ["ttys013"])
    XCTAssertTrue(consoles.owns("ttys012"))
    XCTAssertFalse(consoles.owns("ttys041"))
  }

  /// The window is the same application as the rest of saqlume, and the
  /// owner on a page of its centre is in no console.
  func testTheOwnerIsInTheCentresConsoleOnlyWhileTheWindowIsKey() {
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.remember(ttys: ["ttys012", "ttys013"], shown: "ttys012")

    XCTAssertNil(consoles.ownerTerminal())
    consoles.keyed(true)
    XCTAssertEqual(consoles.ownerTerminal(), "ttys012")
    consoles.remember(ttys: ["ttys012", "ttys013"], shown: nil)
    XCTAssertNil(consoles.ownerTerminal(), "a page in the centre is no terminal")
  }

  func testACentreConsoleThatIsNotAmongTheConsolesIsNoTerminal() {
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.keyed(true)

    consoles.remember(ttys: ["ttys012"], shown: "ttys041")

    XCTAssertNil(consoles.ownerTerminal())
  }

  /// What a quit waits for: the consoles Dart said it has, and none once it
  /// said it has none.
  func testItHasConsolesOnlyWhileDartSaysSo() {
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    XCTAssertFalse(consoles.hasConsoles)

    consoles.remember(ttys: ["ttys012"], shown: nil)
    XCTAssertTrue(consoles.hasConsoles)

    consoles.remember(ttys: [], shown: nil)
    XCTAssertFalse(consoles.hasConsoles)
    XCTAssertEqual(consoles.activate(tty: "ttys012"), .noTerminal)
  }

  /// The window's terminals with no agent run shells a quit asks about and
  /// keep screens it lets the window write: with only them, Cmd-Q asks the
  /// window all the same.
  func testTheWindowsTerminalsAloneHaveAQuitAskTheWindow() {
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")

    consoles.remember(ttys: [], shown: nil, windowTerminals: 1)
    XCTAssertTrue(consoles.hasConsoles)
    XCTAssertEqual(consoles.activate(tty: "ttys012"), .noTerminal)

    consoles.remember(ttys: [], shown: nil)
    XCTAssertFalse(consoles.hasConsoles)
  }

  /// A codex started in a terminal of the window runs on its tty: a banner of
  /// it brings that terminal forward, as a console's comes.
  func testATerminalOfTheWindowComesForwardByItsTty() {
    var broughtForward: [String] = []
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume") {
      broughtForward.append($0)
    }

    consoles.remember(ttys: [], shown: nil, windowTerminals: 1, windowTtys: ["ttys020"])
    XCTAssertEqual(consoles.activate(tty: "ttys041"), .noSurface)
    XCTAssertEqual(consoles.activate(tty: "ttys020"), .activated)
    XCTAssertEqual(broughtForward, ["ttys020"])
    XCTAssertFalse(consoles.owns("ttys020"), "the owner in it is in no console")
  }

  /// A codex in a terminal of the window waits for the owner on its tty: in
  /// the centre, that terminal is his, as a console is.
  func testTheOwnerIsInTheCentresTerminalOfTheWindow() {
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.keyed(true)

    consoles.remember(
      ttys: ["ttys012"], shown: "ttys020", windowTerminals: 1, windowTtys: ["ttys020"])

    XCTAssertEqual(consoles.ownerTerminal(), "ttys020")
    XCTAssertFalse(consoles.owns("ttys020"))
  }

  /// The channel asks the terminals from a background queue; the window
  /// comes forward on the main thread all the same.
  func testAConsoleAskedForOffTheMainThreadComesForwardOnIt() {
    let cameForward = expectation(description: "brought forward")
    let answered = expectation(description: "answered")
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume") { tty in
      XCTAssertTrue(Thread.isMainThread)
      XCTAssertEqual(tty, "ttys012")
      cameForward.fulfill()
    }
    consoles.remember(ttys: ["ttys012"], shown: nil)

    DispatchQueue.global().async {
      XCTAssertEqual(consoles.activate(tty: "ttys012"), .activated)
      answered.fulfill()
    }

    wait(for: [answered, cameForward], timeout: 2)
  }

  /// The centre has no window of its own to say it is key: the main window
  /// is asked, and no other window.
  func testTheMainWindowIsAskedWhetherItIsKey() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
      backing: .buffered, defer: true)
    let other = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
      backing: .buffered, defer: true)
    var keyWindow: NSWindow?
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.remember(ttys: ["ttys012"], shown: "ttys012")
    consoles.followKey(of: window) { $0 === keyWindow }

    keyWindow = other
    XCTAssertNil(consoles.ownerTerminal(), "another window is not this one")
    keyWindow = window
    XCTAssertEqual(consoles.ownerTerminal(), "ttys012")
    keyWindow = nil
    XCTAssertNil(consoles.ownerTerminal())
  }

  /// 2026-10-20, 19:18: Control Center took the keyboard and gave it back,
  /// and the notifications left the window «not key» while the owner typed
  /// in its console. The window's word wins over theirs, either way.
  func testTheWindowsWordWinsOverItsNotifications() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
      backing: .buffered, defer: true)
    var isKey = false
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.remember(ttys: ["ttys012"], shown: "ttys012")
    consoles.followKey(of: window) { _ in isKey }

    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    isKey = true
    XCTAssertEqual(consoles.ownerTerminal(), "ttys012", "key again with nobody told")
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    isKey = false
    XCTAssertNil(consoles.ownerTerminal(), "let go with nobody told")
  }

  /// The watcher asks from its own queue; the window is asked on the main
  /// thread all the same.
  func testTheWindowIsAskedOnTheMainThread() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
      backing: .buffered, defer: true)
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume")
    consoles.remember(ttys: ["ttys012"], shown: "ttys012")
    consoles.followKey(of: window) { _ in
      XCTAssertTrue(Thread.isMainThread)
      return true
    }
    let answered = expectation(description: "answered")

    DispatchQueue.global().async {
      XCTAssertEqual(consoles.ownerTerminal(), "ttys012")
      answered.fulfill()
    }

    wait(for: [answered], timeout: 2)
  }

  /// First among the terminals: a console's tty is asked of it before cmux or
  /// anyone else is woken.
  func testTheTerminalsFindTheConsolesBeforeAnyOtherApplication() {
    var broughtForward: [String] = []
    let consoles = ConsoleTerminal(bundleIdentifier: "com.saqlume.Saqlume") {
      broughtForward.append($0)
    }
    consoles.remember(ttys: ["ttys012"], shown: "ttys012")
    let behind = RecordingTerminal()
    let terminals = Terminals(
      adapters: [consoles, behind], tmux: nil, frontmost: { "com.saqlume.Saqlume" },
      owner: { _ in nil }, bringForward: { _ in })

    XCTAssertEqual(terminals.activate(tty: "ttys012"), .activated)
    XCTAssertEqual(broughtForward, ["ttys012"])
    XCTAssertTrue(behind.asked.isEmpty)
    XCTAssertTrue(terminals.frontTerminal() === consoles)
  }

  private final class RecordingTerminal: TerminalAdapter {
    let bundleIdentifier = "com.cmuxterm.app"
    var asked: [String] = []
    func activate(tty: String) -> TerminalActivation {
      asked.append(tty)
      return .noSurface
    }
    func ownerTerminal() -> String? { nil }
  }
}

/// The job's name is the one word from the panel that reaches the window from
/// a banner, and from the window a command line.
final class ConsoleJobTests: XCTestCase {
  func testOnlyEightLowercaseHexadecimalDigitsAreAJob() {
    XCTAssertTrue(ConsoleJob.isJobName("b7a261de"))
    XCTAssertTrue(ConsoleJob.isJobName("00000000"))
    for word in ["", "b7a261d", "b7a261de0", "B7A261DE", "b7a261dg", "--help", "b7a2 1de", "b7a261dé"] {
      XCTAssertFalse(ConsoleJob.isJobName(word), word)
    }
  }
}

/// Cmd-Q with consoles in the window: AppKit is told to wait, and is answered
/// once — when Dart has let the viewers go, or at the deadline.
final class QuitOffTheKeyTests: XCTestCase {
  func testCmdQIsAskedAgainOnceAndThenGoesOn() {
    var off = QuitOffTheKey()
    XCTAssertTrue(off.postpones(keyDown: true, appleEvent: false))
    // AppKit may still call the same key current when it is asked again.
    XCTAssertFalse(off.postpones(keyDown: true, appleEvent: false))
    // And the next Cmd-Q is postponed in its turn.
    XCTAssertTrue(off.postpones(keyDown: true, appleEvent: false))
  }

  func testAQuitThatIsNoKeyGoesOnAtOnce() {
    var off = QuitOffTheKey()
    XCTAssertFalse(off.postpones(keyDown: false, appleEvent: false))
    XCTAssertFalse(off.postpones(keyDown: false, appleEvent: true))
  }

  func testAnAppleEventIsAnsweredWhereItWasAsked() {
    var off = QuitOffTheKey()
    XCTAssertFalse(off.postpones(keyDown: true, appleEvent: true))
    XCTAssertTrue(off.postpones(keyDown: true, appleEvent: false))
  }
}

final class ConsoleQuitTests: XCTestCase {
  private enum Question {
    /// Dart answers at once that nothing runs.
    case nothing
    /// Dart answers at once with this question.
    case asks([String: String])
    /// Dart holds its answer: the case gives it.
    case silent
  }

  private final class World {
    var consoles = true
    var question = Question.nothing
    var questions = 0
    var dartsQuestionAnswer: (([String: String]?) -> Void)?
    /// What the owner presses: «Выйти» when true.
    var owner = true
    /// The owner takes his time: the case answers through [ownersAnswer].
    var ownerWaits = false
    var ownersAnswer: ((Bool) -> Void)?
    var confirms: [[String: String]] = []
    var dartAnswersAtOnce = false
    var asks = 0
    var dartsAnswer: (() -> Void)?
    var deadlines: [TimeInterval] = []
    var deadline: (() -> Void)?
    var replies: [Bool] = []
    var journal: [String] = []
    var approvals = 0
    /// How many approvals came before each reply.
    var approvedByReply: [Int] = []

    lazy var quit = ConsoleQuit(
      hasConsoles: { [unowned self] in consoles },
      question: { [unowned self] answer in
        questions += 1
        switch question {
        case .nothing: answer(nil)
        case .asks(let asked): answer(asked)
        case .silent: dartsQuestionAnswer = answer
        }
      },
      confirm: { [unowned self] asked, answer in
        confirms.append(asked)
        if ownerWaits { ownersAnswer = answer } else { answer(owner) }
      },
      ask: { [unowned self] done in
        asks += 1
        if dartAnswersAtOnce { done() } else { dartsAnswer = done }
      },
      after: { [unowned self] seconds, then in
        deadlines.append(seconds)
        deadline = then
      },
      reply: { [unowned self] terminate in
        replies.append(terminate)
        approvedByReply.append(approvals)
      },
      note: { [unowned self] line in journal.append(line) },
      approved: { [unowned self] in approvals += 1 })
  }

  /// The app's own work ends as AppKit is told to go on, not after: what
  /// AppKit does next may never come back (`TeardownDeadline`).
  func testAQuitIsApprovedBeforeAppKitIsToldToGoOn() {
    let world = World()
    world.consoles = false

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.approvals, 0, "not before Dart is done")
    world.dartsAnswer?()

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.approvedByReply, [1])
    world.deadline?()
    XCTAssertEqual(world.approvals, 1, "approved once")
  }

  func testAQuitAnsweredAtOnceIsApprovedBeforeItReturns() {
    let world = World()
    world.consoles = false
    world.dartAnswersAtOnce = true

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateNow)
    XCTAssertEqual(world.approvals, 1)
  }

  /// The deadlines quit too, and are approved as the answers are.
  func testAQuitPastItsDeadlinesIsApproved() {
    let unasked = World()
    unasked.question = .silent
    XCTAssertEqual(unasked.quit.shouldTerminate(), .terminateLater)
    unasked.deadline?()
    XCTAssertEqual(unasked.replies, [true])
    XCTAssertEqual(unasked.approvedByReply, [1], "the question's deadline")

    let unwritten = World()
    unwritten.consoles = false
    XCTAssertEqual(unwritten.quit.shouldTerminate(), .terminateLater)
    unwritten.deadline?()
    XCTAssertEqual(unwritten.replies, [true])
    XCTAssertEqual(unwritten.approvedByReply, [1], "the letting go's deadline")
  }

  func testACancelledQuitIsNotApproved() {
    let world = World()
    world.question = .silent
    world.owner = false

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.dartsQuestionAnswer?(Self.busy)

    XCTAssertEqual(world.replies, [false])
    XCTAssertEqual(world.approvals, 0)
  }

  /// The removal's window asked already, and the app is in the Trash: Dart
  /// is asked what runs, for only then does it take Codex's drafts, and the
  /// owner is not (task 640).
  func testAQuitAlreadyAnsweredTakesTheDraftsAndAsksTheOwnerNothing() {
    let world = World()
    world.question = .asks(Self.busy)
    world.owner = false
    world.quit.askNothing()

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.questions, 1)
    XCTAssertEqual(world.confirms.count, 0)
    XCTAssertEqual(world.asks, 1)
    world.dartsAnswer?()
    XCTAssertEqual(world.replies, [true])
  }

  /// A Cmd-Q that has not heard Dart yet when the removal quits: the word
  /// holds for it too.
  func testTheWordHoldsForAQuitUnderWay() {
    let world = World()
    world.question = .silent
    world.owner = false
    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.quit.askNothing()
    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)

    world.dartsQuestionAnswer?(Self.busy)
    XCTAssertEqual(world.confirms.count, 0)
    world.dartsAnswer?()
    XCTAssertEqual(world.replies, [true])
  }

  /// What was typed is there with or without consoles, and the last of it is
  /// written only when the window is asked.
  func testNoConsoleAsksNoQuestionAndWaitsForTheDraftsToBeWritten() {
    let world = World()
    world.consoles = false

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.questions, 0)
    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.deadlines, [3])
    XCTAssertEqual(world.replies, [])

    world.dartsAnswer?()

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.journal, ["quit: drafts written"])
  }

  func testNoConsoleIsNotWaitedForPastTheDeadline() {
    let world = World()
    world.consoles = false

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.deadline?()
    world.dartsAnswer?()

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.journal, ["quit: drafts not written in 3 s"])
  }

  func testNoConsoleAndAWindowThatCannotBeAskedQuitAtOnce() {
    let world = World()
    world.consoles = false
    world.dartAnswersAtOnce = true

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateNow)
    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.deadlines, [])
    XCTAssertEqual(world.replies, [])
  }

  func testConsolesMakeAppKitWaitForDartsAnswer() {
    let world = World()

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.deadlines, [3])
    XCTAssertEqual(world.replies, [], "nothing is answered before Dart is")

    world.dartsAnswer?()
    world.deadline?()

    XCTAssertEqual(world.replies, [true], "answered once, and the deadline after it is silent")
    XCTAssertEqual(world.journal, ["quit: consoles let go"])
  }

  func testADartThatNeverAnswersIsNotWaitedForPastTheDeadline() {
    let world = World()

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.deadline?()
    world.dartsAnswer?()

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.journal, ["quit: consoles not let go in 3 s"])
  }

  /// No engine to ask answers at once, before the quit is told to wait:
  /// there is no later to reply to.
  func testAWindowThatCannotBeAskedQuitsAtOnce() {
    let world = World()
    world.dartAnswersAtOnce = true

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateNow)
    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.deadlines, [])
    XCTAssertEqual(world.replies, [])
  }

  func testASecondWayOutWhileWaitingAsksDartNoMore() {
    let world = World()

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.dartsAnswer?()

    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.deadlines, [3])
    XCTAssertEqual(world.replies, [true])
  }

  private static let busy = [
    "title": "Quit Saqlume?",
    "message": "A command is running: docs — npm.",
    "cancel": "Cancel",
    "quit": "Quit",
  ]

  func testAQuitWithNothingRunningAsksNoQuestion() {
    let world = World()
    world.question = .silent

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.questions, 1)
    XCTAssertEqual(world.asks, 0, "nothing is let go before Dart answers")
    world.dartsQuestionAnswer?(nil)
    world.dartsAnswer?()

    XCTAssertEqual(world.confirms, [], "the owner is asked nothing")
    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.replies, [true])
  }

  func testCancellingTheQuestionKeepsTheAppAndItsConsoles() {
    let world = World()
    world.question = .silent
    world.owner = false

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.dartsQuestionAnswer?(Self.busy)

    XCTAssertEqual(world.confirms, [Self.busy])
    XCTAssertEqual(world.replies, [false])
    XCTAssertEqual(world.asks, 0, "Dart was not asked to let go")
    world.deadline?()
    XCTAssertEqual(world.replies, [false], "the question's deadline after it is silent")

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater, "the next Cmd-Q asks again")
    XCTAssertEqual(world.questions, 2)
  }

  func testCancellingAQuestionAnsweredAtOnceCancelsTheQuit() {
    let world = World()
    world.question = .asks(Self.busy)
    world.owner = false

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateCancel)
    XCTAssertEqual(world.replies, [])
    XCTAssertEqual(world.asks, 0)
  }

  func testQuittingAfterTheQuestionLetsTheConsolesGo() {
    let world = World()
    world.question = .silent

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.dartsQuestionAnswer?(Self.busy)

    XCTAssertEqual(world.confirms, [Self.busy])
    XCTAssertEqual(world.asks, 1)
    XCTAssertEqual(world.deadlines, [3, 3], "the letting go has a deadline of its own")
    world.dartsAnswer?()

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.journal, ["quit: consoles let go"])
  }

  /// The question is the window's plaque: the owner goes to end a command
  /// first, and answers when he is back. No deadline hurries him, and his
  /// one answer is heard once.
  func testTheOwnerAnswersTheQuestionWhenHeChooses() {
    let world = World()
    world.question = .silent
    world.ownerWaits = true

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.dartsQuestionAnswer?(Self.busy)
    XCTAssertEqual(world.confirms, [Self.busy])
    world.deadline?()
    XCTAssertEqual(world.replies, [], "the owner's answer has no deadline")
    XCTAssertEqual(world.asks, 0)

    world.ownersAnswer?(true)
    world.ownersAnswer?(false)
    XCTAssertEqual(world.asks, 1)
    world.dartsAnswer?()

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.journal, ["quit: consoles let go"])
  }

  func testTheOwnerCancellingLaterKeepsTheApp() {
    let world = World()
    world.question = .silent
    world.ownerWaits = true

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    world.dartsQuestionAnswer?(Self.busy)
    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater, "a second Cmd-Q waits too")
    XCTAssertEqual(world.questions, 1, "and asks nothing anew")
    world.ownersAnswer?(false)

    XCTAssertEqual(world.replies, [false])
    XCTAssertEqual(world.asks, 0)
    XCTAssertEqual(world.journal, ["quit: cancelled over running commands"])
  }

  func testADartThatNeverAnswersTheQuestionStillQuits() {
    let world = World()
    world.question = .silent

    XCTAssertEqual(world.quit.shouldTerminate(), .terminateLater)
    XCTAssertEqual(world.deadlines, [3])
    world.deadline?()
    world.dartsQuestionAnswer?(Self.busy)

    XCTAssertEqual(world.replies, [true])
    XCTAssertEqual(world.confirms, [], "an answer past its time asks the owner nothing")
    XCTAssertEqual(world.journal, ["quit: no answer about terminals in 3 s"])
  }

  /// Escape is «Отмена», as Return is: the question is the real alert, and
  /// a press comes to it through the application's queue. Without the
  /// answer the alert is closed after 3 s with «Выйти», and the case fails.
  func testEscapeAnswersTheQuestionWithCancel() {
    let escape = Timer(timeInterval: 0.2, repeats: false) { _ in
      let press = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: NSApp.modalWindow?.windowNumber ?? 0, context: nil,
        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
        isARepeat: false, keyCode: 53)!
      NSApp.postEvent(press, atStart: false)
    }
    let fallback = Timer(timeInterval: 3, repeats: false) { _ in
      NSApp.stopModal(withCode: .alertSecondButtonReturn)
    }
    RunLoop.main.add(escape, forMode: .modalPanel)
    RunLoop.main.add(fallback, forMode: .modalPanel)
    defer { fallback.invalidate() }

    let quits = ConsoleQuit.alert(
      ["title": "Quit?", "message": "A command is running: a — zsh.",
       "cancel": "Cancel", "quit": "Quit"],
      activate: false)

    XCTAssertFalse(quits)
  }
}

/// The first argument of a console's viewer, asked of the kernel: `claude
/// attach` that `←` turned into `claude agents` is the same process with
/// another command line.
final class ViewerCommandTests: XCTestCase {
  private func run(_ path: String, _ arguments: [String]) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.standardInput = Pipe()
    try process.run()
    addTeardownBlock {
      if process.isRunning { process.terminate() }
      process.waitUntilExit()
    }
    return process
  }

  /// What [word] answers once it is not [before], or after two seconds.
  private func word(of pid: pid_t, other before: String?) -> String? {
    let deadline = Date().addingTimeInterval(2)
    var word = ViewerCommand.word(of: pid)
    while word == before, Date() < deadline {
      Thread.sleep(forTimeInterval: 0.05)
      word = ViewerCommand.word(of: pid)
    }
    return word
  }

  func testAChildIsNamedByItsFirstArgument() throws {
    let sleep = try run("/bin/sleep", ["30"])
    XCTAssertEqual(word(of: sleep.processIdentifier, other: nil), "30")
  }

  func testAChildThatExecsIsNamedByItsNewFirstArgument() throws {
    let sh = try run("/bin/sh", ["-c", "read x; exec /bin/sleep 31"])
    let pid = sh.processIdentifier
    XCTAssertEqual(word(of: pid, other: nil), "-c")
    (sh.standardInput as? Pipe)?.fileHandleForWriting.write(Data("go\n".utf8))
    XCTAssertEqual(word(of: pid, other: "-c"), "31")
  }

  func testAProcessThatIsNotOursIsNotAsked() {
    XCTAssertNil(ViewerCommand.word(of: 1))
  }
}

/// What a bottom terminal's shell is running, asked of the kernel: the window
/// asks it before Cmd-Q and before the owner stops watching an agent.
final class ShellChildrenTests: XCTestCase {
  private func shell(_ script: String) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script]
    process.standardInput = Pipe()
    try process.run()
    addTeardownBlock {
      if process.isRunning { process.terminate() }
      process.waitUntilExit()
    }
    return process
  }

  /// What [names] answers once it is [expected], or after ten seconds. A
  /// child forked and not yet exec'd still goes by the shell's name: a wait
  /// for any answer stopped at `sh` while load held the exec back.
  private func children(of pid: pid_t, becoming expected: [String]) -> [String]? {
    let deadline = Date().addingTimeInterval(10)
    var names = ShellChildren.names(of: pid)
    while names != expected, Date() < deadline {
      Thread.sleep(forTimeInterval: 0.05)
      names = ShellChildren.names(of: pid)
    }
    return names
  }

  func testAShellsChildIsNamedByItsProgram() throws {
    // `; :` keeps sh from replacing itself with sleep.
    let sh = try shell("sleep 30; :")
    XCTAssertEqual(children(of: sh.processIdentifier, becoming: ["sleep"]), ["sleep"])
  }

  func testAProcessThatIsNotOursIsNotAsked() {
    XCTAssertNil(ShellChildren.names(of: 1))
    XCTAssertNil(ShellFolder.path(of: 1))
  }

  /// The kernel's answer for where a shell of the app's stands: the folder
  /// it was started in, and the one it moved to.
  func testAShellsFolderIsTheKernels() throws {
    let start = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
    let sh = try shell("cd \"\(start)\" && read x")
    // Compared as the end compares it: the kernel's path unresolved never
    // equalled `start`, and the wait always ran its whole time out.
    func resolved() -> String? {
      ShellFolder.path(of: sh.processIdentifier).map {
        URL(fileURLWithPath: $0).resolvingSymlinksInPath().path
      }
    }
    let deadline = Date().addingTimeInterval(10)
    var folder = resolved()
    while folder != start, Date() < deadline {
      Thread.sleep(forTimeInterval: 0.05)
      folder = resolved()
    }
    XCTAssertEqual(folder, start)
  }

  func testAShellWithNothingRunningHasNoChildren() throws {
    let sh = try shell("read x")
    Thread.sleep(forTimeInterval: 0.2)
    XCTAssertEqual(ShellChildren.names(of: sh.processIdentifier), [])
  }

  /// An interactive sh on a terminal of its own, as a bottom terminal's.
  private func terminalShell() throws -> (pid: pid_t, master: Int32) {
    let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-i"), nil]
    let environment: [UnsafeMutablePointer<CChar>?] = [
      strdup("PATH=/usr/bin:/bin"), strdup("PS1=$ "), strdup("TERM=dumb"), nil,
    ]
    var master: Int32 = -1
    let pid = forkpty(&master, nil, nil, nil)
    if pid == 0 {
      execve("/bin/sh", arguments, environment)
      _exit(127)
    }
    for pointer in arguments + environment { free(pointer) }
    guard pid > 0 else { throw POSIXError(.EAGAIN) }
    addTeardownBlock {
      kill(-pid, SIGKILL)
      kill(pid, SIGKILL)
      // First: a shell leaving waits for its unread output to drain.
      close(master)
      var status: Int32 = 0
      waitpid(pid, &status, 0)
    }
    return (pid, master)
  }

  private func type(_ line: String, into master: Int32) {
    _ = line.withCString { write(master, $0, strlen($0)) }
  }

  /// How many children [pid] has once it has [count], or after two seconds.
  private func waitForChildren(of pid: pid_t, count: Int) -> Int {
    let deadline = Date().addingTimeInterval(2)
    var found = 0
    repeat {
      var pids = [pid_t](repeating: 0, count: 16)
      found = Int(proc_listchildpids(pid, &pids, Int32(16 * MemoryLayout<pid_t>.stride)))
      if found >= count { return found }
      Thread.sleep(forTimeInterval: 0.05)
    } while Date() < deadline
    return found
  }

  func testOnlyTheForegroundOfAShellsTerminalIsNamed() throws {
    let sh = try terminalShell()
    // A daemon a prompt theme leaves behind is a child, but not the
    // terminal's foreground: the shell is at its prompt.
    type("sleep 31 &\n", into: sh.master)
    XCTAssertEqual(waitForChildren(of: sh.pid, count: 1), 1)
    Thread.sleep(forTimeInterval: 0.2)
    XCTAssertEqual(ShellChildren.names(of: sh.pid), [])

    type("cat\n", into: sh.master)
    XCTAssertEqual(waitForChildren(of: sh.pid, count: 2), 2)
    XCTAssertEqual(children(of: sh.pid, becoming: ["cat"]), ["cat"])
  }
}

final class TeardownDeadlineTests: XCTestCase {
  private final class World {
    var waits: [TimeInterval] = []
    var fire: (() -> Void)?
    var ends = 0

    lazy var deadline = TeardownDeadline(
      after: { [unowned self] seconds, then in
        waits.append(seconds)
        fire = then
      },
      end: { [unowned self] in ends += 1 })
  }

  /// Measured 2026-12-12: the Dart VM's cleanup waited a minute, and once for
  /// good, on an isolate letting go of its FSEvents watch.
  func testTheProcessEndsOnceTheTeardownOutlastsItsSecond() {
    let world = World()

    world.deadline.arm()

    XCTAssertEqual(world.waits, [1])
    XCTAssertEqual(world.ends, 0, "not before the second is out")
    world.fire?()
    XCTAssertEqual(world.ends, 1)
  }

  func testArmedTwiceItWaitsOnce() {
    let world = World()

    world.deadline.arm()
    world.deadline.arm()

    XCTAssertEqual(world.waits, [1])
  }
}
