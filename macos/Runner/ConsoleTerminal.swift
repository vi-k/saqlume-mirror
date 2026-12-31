import Cocoa
import os

/// The name of a background job of Claude Code, as `claude agents` shows it
/// and `claude attach` takes it: eight hexadecimal digits.
///
/// The host builds no command line from it any more: Dart starts the viewer
/// and checks the name again (`isJobName` in `lib/console/console_launch.dart`).
/// It is still checked here, where a banner's job comes in from the panel and
/// back out of the notification centre, so the window is never handed a name
/// of another shape.
enum ConsoleJob {
  static func isJobName(_ word: String) -> Bool {
    word.utf8.count == 8
      && word.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
  }
}

/// The consoles' lines in the system journal, under the subsystem and the
/// category they had when the console was the host's: one `log show` reads
/// the lines from before the move and after it.
enum ConsoleJournal {
  static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "console")

  /// One line as Dart wrote it. Public, because the lines carry jobs, ttys
  /// and kinds of link and never what a conversation says; a private value
  /// reads as `<private>` in the journal and the line says nothing.
  static func note(_ line: String) {
    log.notice("\(line, privacy: .public)")
  }
}

/// The programs a bottom terminal's shell is running, by name: what the
/// window names before Cmd-Q lets them go, and before the owner stops
/// watching an agent whose terminal is busy.
///
/// Only the shell's own children, never their children: `make` running `cc`
/// is `make`. Only those in its terminal's foreground, as Terminal and iTerm2
/// see it: a prompt theme's daemon (gitstatusd, a zsh-async worker) or a job
/// sent to the background is a child for as long as the shell lives, and
/// would have every terminal busy forever. A shell with no terminal has all
/// of its children named. And only for a shell this app started: a pid Dart
/// sends is asked about only while it is ours, so a stale one that the
/// system gave to another process says nothing about that process.
enum ShellChildren {
  /// Nothing when [pid] is gone or is not a child of this app; an empty list
  /// when the shell waits at its prompt.
  static func names(of pid: pid_t) -> [String]? {
    guard let shell = info(of: pid), shell.pbi_ppid == UInt32(getpid()) else { return nil }
    let children = children(of: pid)
    let foreground = pid_t(bitPattern: shell.e_tpgid)
    // No terminal: no foreground to tell the children by.
    guard shell.e_tdev != UInt32.max, foreground > 0 else {
      return children.compactMap(name(of:))
    }
    if foreground == pid_t(bitPattern: shell.pbi_pgid) { return [] }
    let named = children.filter { child in
      info(of: child).map { pid_t(bitPattern: $0.pbi_pgid) == foreground } ?? false
    }.compactMap(name(of:))
    // The foreground is a group none of the shell's children leads any more:
    // its leader is named.
    return named.isEmpty ? [name(of: foreground)].compactMap { $0 } : named
  }

  fileprivate static func info(of pid: pid_t) -> proc_bsdinfo? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return info
  }

  /// Asked with room to spare, and again with more when the list filled it.
  /// `proc_listchildpids` answers how many pids it wrote, not how many bytes
  /// as `proc_listpids` under it does.
  private static func children(of pid: pid_t) -> [pid_t] {
    var room = 16
    for _ in 0..<4 {
      var pids = [pid_t](repeating: 0, count: room)
      let count = Int(proc_listchildpids(pid, &pids, Int32(room * MemoryLayout<pid_t>.stride)))
      guard count >= 0 else { return [] }
      if count < room { return Array(pids.prefix(count)) }
      room *= 4
    }
    return []
  }

  /// The kernel's short name, or the last part of the program's path when
  /// it has none; nothing for a child gone meanwhile.
  private static func name(of pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 {
      return String(cString: buffer)
    }
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return URL(fileURLWithPath: String(cString: buffer)).lastPathComponent
  }
}

/// The folder a terminal's shell stands in now: what the window names the
/// terminal by. Only for a shell this app started, as [ShellChildren].
enum ShellFolder {
  /// Nothing when [pid] is gone, is not a child of this app, or the kernel
  /// does not say.
  static func path(of pid: pid_t) -> String? {
    guard let shell = ShellChildren.info(of: pid), shell.pbi_ppid == UInt32(getpid()) else {
      return nil
    }
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    return path.hasPrefix("/") ? path : nil
  }
}

/// The first argument of a console's viewer: `attach` while it shows its
/// job, `agents` once `←` at an empty prompt has had `claude attach` exec
/// Claude Code's list in its own place, the same process under another
/// command line. Only for a viewer this app started, as [ShellChildren].
enum ViewerCommand {
  /// Nothing when [pid] is gone, is not a child of this app, or its command
  /// line cannot be read; an empty word for a command line of the program
  /// alone.
  static func word(of pid: pid_t) -> String? {
    guard let viewer = ShellChildren.info(of: pid), viewer.pbi_ppid == UInt32(getpid()) else {
      return nil
    }
    var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
      return nil
    }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
    return word(in: buffer.prefix(size))
  }

  /// `KERN_PROCARGS2` lays out `argc`, the executable path, padding zeros,
  /// then the arguments, each ending in a zero byte; the first is the
  /// program's own name.
  static func word(in buffer: ArraySlice<UInt8>) -> String? {
    guard buffer.count > MemoryLayout<Int32>.size else { return nil }
    let count = buffer.prefix(MemoryLayout<Int32>.size).withUnsafeBytes {
      $0.loadUnaligned(as: Int32.self)
    }
    guard count >= 1 else { return nil }
    guard count >= 2 else { return "" }
    var offset = buffer.startIndex + MemoryLayout<Int32>.size
    // The executable path, the zeros after it, then the program's name.
    while offset < buffer.endIndex, buffer[offset] != 0 { offset += 1 }
    while offset < buffer.endIndex, buffer[offset] == 0 { offset += 1 }
    while offset < buffer.endIndex, buffer[offset] != 0 { offset += 1 }
    offset += 1
    guard offset < buffer.endIndex else { return nil }
    let start = offset
    while offset < buffer.endIndex, buffer[offset] != 0 { offset += 1 }
    return String(decoding: buffer[start..<offset], as: UTF8.self)
  }
}

/// The consoles in the window's centre, as one terminal among the others.
///
/// Dart owns the consoles and says after every change what their ttys are and
/// which one the centre shows (`consoleTerminals`); this side only answers
/// from what it was told. That is what lets a row or a banner whose tty is a
/// console's bring that console forward in the centre, and the owner sitting
/// in the centre's console be seen. Asked from the watcher's queue and from
/// the main thread both, so what it answers from is behind a lock.
final class ConsoleTerminal: TerminalAdapter {
  let bundleIdentifier: String
  private let lock = NSLock()
  private var ttys: Set<String> = []
  private var shown: String?
  private var windowTerminals = 0
  /// The ttys of the window's terminals with no agent: a codex started in one
  /// is shown by that terminal, as a console shows its job.
  private var windowTtys: Set<String> = []
  private var keyed = false
  /// The window's own word on whether it is key, once [followKey] has a
  /// window to ask.
  private var isKey: (() -> Bool)?
  private var forward: (String) -> Void
  private var keyWatch: [NSObjectProtocol] = []

  init(
    bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.saqlume.Saqlume",
    bringForward: @escaping (String) -> Void = { _ in }
  ) {
    self.bundleIdentifier = bundleIdentifier
    forward = bringForward
  }

  deinit {
    for watch in keyWatch { NotificationCenter.default.removeObserver(watch) }
  }

  /// What brings a console forward in the centre. Set after the terminals
  /// are built: it is the delegate's, and the delegate builds them in `init`.
  var bringForward: (String) -> Void {
    get { lock.withLock { forward } }
    set { lock.withLock { forward = newValue } }
  }

  /// What Dart said last: every console's tty and the one the centre shows,
  /// and how many terminals with no agent the window has. The centre shows a
  /// console or one of those terminals; a shown tty that is neither is no
  /// terminal of this window.
  func remember(
    ttys: [String], shown: String?, windowTerminals: Int = 0, windowTtys: [String] = []
  ) {
    lock.withLock {
      self.ttys = Set(ttys)
      self.windowTerminals = windowTerminals
      self.windowTtys = Set(windowTtys)
      self.shown = shown.flatMap {
        self.ttys.contains($0) || self.windowTtys.contains($0) ? $0 : nil
      }
    }
  }

  func owns(_ tty: String) -> Bool {
    lock.withLock { ttys.contains(tty) }
  }

  /// Whether a quit has viewers or shells to wait for, and asks the window
  /// what they run. See `ConsoleQuit`.
  var hasConsoles: Bool {
    lock.withLock { !ttys.isEmpty || windowTerminals > 0 }
  }

  /// A console's tty comes forward whether the centre shows it or not: the
  /// hidden ones are alive, and showing one is instant. So does a terminal of
  /// the window with no agent, which a codex started in it runs on.
  func activate(tty: String) -> TerminalActivation {
    let (owned, none, forward) = lock.withLock {
      (
        ttys.contains(tty) || windowTtys.contains(tty), ttys.isEmpty && windowTtys.isEmpty,
        self.forward
      )
    }
    guard owned else { return none ? .noTerminal : .noSurface }
    if Thread.isMainThread {
      forward(tty)
    } else {
      DispatchQueue.main.async { forward(tty) }
    }
    return .activated
  }

  /// The centre's console, or its terminal of the window, while the window is
  /// the key one; nothing while the centre shows a page or the window is not
  /// the key one.
  ///
  /// The window is asked; the notifications are kept for the journal. On
  /// 2026-10-20 Control Center took the keyboard at 19:18:39 and gave it back
  /// at 19:18:59, and the flag the notifications kept said «not key» for a
  /// minute and a half while the owner pressed and typed in the console: he
  /// was in no terminal, and the session he sat in went on calling him.
  func ownerTerminal() -> String? {
    let (told, console, ask): (Bool, String?, (() -> Bool)?) = lock.withLock {
      (keyed, shown, isKey)
    }
    guard let console else { return nil }
    guard let ask else { return told ? console : nil }
    let key: Bool
    if Thread.isMainThread {
      key = ask()
    } else {
      key = DispatchQueue.main.sync { ask() }
    }
    if key != told {
      // Once per disagreement: the flag takes the window's word.
      lock.withLock { keyed = key }
      Self.log.notice(
        "window is \(key ? "key" : "not key", privacy: .public), its notifications said otherwise")
    }
    return key ? console : nil
  }

  func keyed(_ isKey: Bool) {
    lock.withLock { keyed = isKey }
  }

  /// Follows [window] becoming the key one and letting go: the console window
  /// used to say so itself, and the centre has no window of its own. [isKey]
  /// is what [ownerTerminal] asks; read on the main thread.
  func followKey(of window: NSWindow, isKey: @escaping (NSWindow) -> Bool = { $0.isKeyWindow }) {
    lock.withLock {
      self.isKey = { [weak window] in window.map(isKey) ?? false }
    }
    let center = NotificationCenter.default
    keyWatch = [
      center.addObserver(
        forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil
      ) { [weak self] _ in
        Self.log.notice("window became key")
        self?.keyed(true)
      },
      center.addObserver(
        forName: NSWindow.didResignKeyNotification, object: window, queue: nil
      ) { [weak self] _ in
        Self.log.notice("window resigned key")
        self?.keyed(false)
      },
    ]
  }

  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")
}

/// Cmd-Q pressed in the window reaches the quit from inside Flutter's
/// handling of that very key: the keyboard manager hands the keys to Dart one
/// at a time, the next only when the one before is done, and Cmd-Q comes
/// back to the menu from Dart's answer to it. A quit that waits there —
/// AppKit's own loop under `.terminateLater`, for as long as the owner reads
/// the plaque — keeps that key from ever being done, and every key after it
/// waits in the queue: the owner types and nothing arrives. Measured on
/// 2026-11-13: under the plaque AppKit gave every key to the window, and one
/// of a dozen reached Dart.
///
/// So such a quit is cancelled and asked again on the next turn of the main
/// queue, once the key is done. An Apple event — `osascript … quit`, the
/// Dock, a logout — is answered where it was asked: a cancelled one reads as
/// the owner's «Отмена» to whoever sent it.
struct QuitOffTheKey {
  private var postponed = false

  /// True when this quit is to be cancelled and asked again. The quit asked
  /// again goes on, whatever event AppKit still calls current.
  mutating func postpones(keyDown: Bool, appleEvent: Bool) -> Bool {
    if postponed {
      postponed = false
      return false
    }
    guard keyDown, !appleEvent else { return false }
    postponed = true
    return true
  }
}

/// Cmd-Q, with consoles in the window or without.
///
/// AppKit is told to wait (`.terminateLater`). With consoles Dart is asked
/// first what the bottom terminals run: nothing, and the quit goes on;
/// something, and the owner is asked whether to quit over it ([confirm]).
/// The question is the window's own plaque, not a modal alert: while it
/// waits, the window stays the owner's, and he can go where a command runs
/// and end it first — his word of 2026-11-13, «дай возможность и окно
/// оставить на экране, и перейти в сессию/терминал, чтобы завершить
/// работу». Then Dart writes the
/// drafts and the journal, and lets every viewer
/// go — Ctrl+Z to all of them at once, SIGHUP a second later to whoever
/// stayed. Without consoles there is no question, and the writing is all Dart
/// has to see to. AppKit is answered exactly once: when Dart says it is done,
/// or at [deadline] when it does not. Dart's word on what runs has a deadline
/// of its own, counted from asking it; the owner's answer has none, and the
/// letting go's is counted anew from «Выйти».
/// Every conversation carries on in the background either way. Nothing here
/// sends a signal: the viewers are Dart's, and a SIGKILL at quit is what this
/// exists to avoid.
final class ConsoleQuit {
  /// Dart's own release takes about a second; this is how long a Dart that
  /// never answers can hold the quit.
  static let deadline: TimeInterval = 3

  private let hasConsoles: () -> Bool
  private let question: (@escaping ([String: String]?) -> Void) -> Void
  private let confirm: ([String: String], @escaping (Bool) -> Void) -> Void
  private let ask: (@escaping () -> Void) -> Void
  private let after: (TimeInterval, @escaping () -> Void) -> Void
  private let reply: (Bool) -> Void
  private let note: (String) -> Void
  private let approved: () -> Void
  private var waiting = false
  private var askingNothing = false

  init(
    hasConsoles: @escaping () -> Bool,
    question: @escaping (@escaping ([String: String]?) -> Void) -> Void = { $0(nil) },
    confirm: @escaping ([String: String], @escaping (Bool) -> Void) -> Void = { question, answer in
      answer(ConsoleQuit.alert(question))
    },
    ask: @escaping (@escaping () -> Void) -> Void,
    after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { seconds, then in
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: then)
    },
    reply: @escaping (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) },
    note: @escaping (String) -> Void = ConsoleJournal.note,
    approved: @escaping () -> Void = {}
  ) {
    self.hasConsoles = hasConsoles
    self.question = question
    self.confirm = confirm
    self.ask = ask
    self.after = after
    self.reply = reply
    self.note = note
    self.approved = approved
  }

  /// The owner has answered already, as saqlume's removal does: its window
  /// said the terminals would close, and the app is in the Trash by now, where
  /// a «Cancel» would leave it running. Dart is still asked what runs: only
  /// then does the window take the drafts out of Codex. A question that waits
  /// for the owner already is Dart's to answer.
  func askNothing() { askingNothing = true }

  /// The answer to `applicationShouldTerminate`.
  func shouldTerminate() -> NSApplication.TerminateReply {
    // A second way out while the first one waits: AppKit is already waiting
    // for the one reply, and Dart is already asked.
    if waiting { return .terminateLater }
    let consoles = hasConsoles()
    waiting = true
    var returned = false
    var finished: Bool?
    // An answer that comes before `.terminateLater` went back to AppKit has
    // nothing to reply to: the quit is answered by the return instead.
    let finish: (Bool) -> Void = { [weak self] quit in
      guard let self, finished == nil else { return }
      finished = quit
      self.waiting = false
      // Before AppKit hears it: what AppKit does with a yes may never come
      // back (`TeardownDeadline`).
      if quit { self.approved() }
      if returned { self.reply(quit) }
    }
    let letGo: () -> Void = { [weak self] in
      guard let self else { return }
      var answered = false
      let answer: (String) -> Void = { [weak self] how in
        guard let self, !answered else { return }
        answered = true
        self.note("quit: \(how)")
        finish(true)
      }
      let (done, late) =
        consoles
        ? ("consoles let go", "consoles not let go")
        : ("drafts written", "drafts not written")
      self.ask { answer(done) }
      if answered { return }
      self.after(Self.deadline) { answer("\(late) in \(Int(Self.deadline)) s") }
    }
    // Nothing runs in a terminal that is not there.
    var questioned = !consoles
    if consoles {
      question { [weak self] asked in
        guard let self, !questioned else { return }
        questioned = true
        guard let asked, !self.askingNothing else { return letGo() }
        // Heard once: a window that answers twice is heard the first time.
        var confirmed = false
        self.confirm(asked) { [weak self] quit in
          guard let self, !confirmed else { return }
          confirmed = true
          if quit { return letGo() }
          self.note("quit: cancelled over running commands")
          finish(false)
        }
      }
    } else {
      letGo()
    }
    if !questioned {
      after(Self.deadline) { [weak self] in
        guard let self, !questioned else { return }
        questioned = true
        self.note("quit: no answer about terminals in \(Int(Self.deadline)) s")
        // Asked all the same, and not waited for: a Dart that is only slow
        // still lets its viewers go.
        self.ask {}
        finish(true)
      }
    }
    if let finished { return finished ? .terminateNow : .terminateCancel }
    returned = true
    return .terminateLater
  }

  /// The owner's answer, in the words Dart wrote: «Отмена» first and the
  /// default, «Выйти» second. True for «Выйти». Modal: asked only when the
  /// window cannot show its own plaque.
  ///
  /// Escape is «Отмена» too. NSAlert gives Escape only to a button titled
  /// «Cancel» in English, and this one has Return, so a monitor answers it
  /// while the alert is up. [activate] is false in tests only: a test host
  /// must not take the owner's keys.
  static func alert(_ question: [String: String], activate: Bool = true) -> Bool {
    if activate { NSApp.activate(ignoringOtherApps: true) }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = question["title"] ?? ""
    alert.informativeText = question["message"] ?? ""
    let cancel = alert.addButton(withTitle: question["cancel"] ?? "Cancel")
    let quit = alert.addButton(withTitle: question["quit"] ?? "Quit")
    cancel.keyEquivalent = "\r"
    quit.keyEquivalent = ""
    let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.keyCode == 53 else { return event }  // kVK_Escape
      NSApp.stopModal(withCode: .alertFirstButtonReturn)
      return nil
    }
    defer { escape.map(NSEvent.removeMonitor) }
    return alert.runModal() == .alertSecondButtonReturn
  }
}

/// The end of the process once its quit is approved, however long the
/// teardown after it takes.
///
/// A yes to `applicationShouldTerminate` has AppKit post
/// `willTerminate`, and Flutter's engine answers it by shutting the Dart VM
/// down, which waits for every isolate to end. An isolate holding a
/// `Directory.watch` ends by letting go of its FSEvents stream, and that
/// waits for `fseventsd`: on 2026-12-12 the window stood frozen on the
/// screen for a minute after its yes, twice, and once for good, until the
/// owner forced it; once more the letting go crashed in `CFRelease`. All the
/// while the process held no lock and no console, and the next copy could
/// not start: Launch Services still had this one. Nothing of the app's is
/// written in the teardown: Dart writes the drafts and lets its consoles go
/// before the yes, or its three seconds for that run out and the quit goes on
/// as it always did, and the teardown stops Dart's main isolate before it
/// waits on the others. So past [grace] the process ends where the teardown
/// stands.
final class TeardownDeadline {
  /// Nothing in the teardown is the app's to wait for, and the window stands
  /// frozen on the screen while it runs: the healthy ends measured on
  /// 2026-12-12 took 2 to 13 s from the yes.
  static let grace: TimeInterval = 1

  private let after: (TimeInterval, @escaping () -> Void) -> Void
  private let end: () -> Void
  private var armed = false

  init(
    // Not the main queue: the teardown is what holds it.
    after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { seconds, then in
      DispatchQueue.global(qos: .userInitiated).asyncAfter(
        deadline: .now() + seconds, execute: then)
    },
    end: @escaping () -> Void = {
      ConsoleJournal.note("quit: the teardown outlasted \(Int(TeardownDeadline.grace)) s; ended")
      _exit(0)
    }
  ) {
    self.after = after
    self.end = end
  }

  /// Called as the quit is approved, on the main thread.
  func arm() {
    guard !armed else { return }
    armed = true
    after(Self.grace, end)
  }
}
