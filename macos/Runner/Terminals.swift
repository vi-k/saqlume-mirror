import Cocoa
import os

/// What came of asking to bring a session's terminal forward.
///
/// A word rather than a boolean: the panel behaves the same for every refusal —
/// nothing at all happens — and a journal that only said «no» would leave the
/// next reader guessing between a missing terminal and a closed tab.
enum TerminalActivation: String {
  case activated
  /// No terminal this build knows how to talk to is installed.
  case noTerminal
  /// The terminal is there, and no window of it shows that tty.
  case noSurface
  /// The terminal answered with an error, or did not answer.
  case terminalRefused
  /// No terminal could be told which window to show, so the application the
  /// session lives in was brought forward and the owner finds the tab himself.
  ///
  /// Less than what he pressed for and much more than nothing: he lands in the
  /// right program instead of looking at a dashboard. It is what every terminal
  /// this build has never heard of gets, and what Ghostty and Warp get — the
  /// first publishes no tty, the second publishes nothing at all.
  case applicationOnly

  /// How much this answer tells the next reader.
  ///
  /// With more than one terminal on the machine the panel gets more than one
  /// answer, and the one worth keeping is the one that says the most: a
  /// terminal that answered with an error is a lead, a terminal that has no
  /// such tab is a fact about that terminal, and «nothing installed» is the
  /// answer of every terminal that is not there.
  var informativeness: Int {
    switch self {
    case .activated: 4
    case .applicationOnly: 3
    case .terminalRefused: 2
    case .noSurface: 1
    case .noTerminal: 0
    }
  }

  /// Whether the owner ended up where he pressed to go — landing in the right
  /// application is landing. The press that arrived is also the best word there
  /// is on which terminal he is now looking at, which is what the watcher below
  /// is told; when it did not arrive, nothing is claimed and nothing else is
  /// opened in its place.
  var arrived: Bool { self == .activated || self == .applicationOnly }
}

/// The two vocabularies for one thing, converted where the second is spoken.
///
/// Everything inside Saqlume calls a terminal `ttys041` — that is what cmux's
/// tree says, what travels the wire, and what the channel's own guard checks.
/// AppleScript and WezTerm both call the same thing `/dev/ttys041`. Comparing
/// one with the other is a search that matches nothing and a terminal that
/// answers «no such tab» about a tab in plain sight.
enum TerminalDevice {
  static func path(of tty: String) -> String { "/dev/" + tty }

  static func name(ofPath path: String) -> String {
    let prefix = "/dev/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
  }
}

/// Whether an application is running, asked of AppKit's own list.
///
/// Not `NSRunningApplication.runningApplications(withBundleIdentifier:)`, which
/// goes to LaunchServices and was measured lying: at one press it answered that
/// iTerm2 was not running while, in the same process and the same instant,
/// `NSWorkspace.shared.runningApplications` carried `com.googlecode.iterm2` in
/// its own list. The list is the cached one AppKit keeps up to date, and it
/// does not flicker.
func isApplicationRunning(_ bundleIdentifier: String) -> Bool {
  NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleIdentifier }
}

/// A terminal Saqlume knows how to talk to.
///
/// Two questions and nothing else: bring the window showing this tty forward,
/// and — when this terminal is the one in front — say which tty the owner is
/// looking at. Everything a terminal needs beyond that is its own business, and
/// the two implementations share nothing but this.
protocol TerminalAdapter: AnyObject {
  /// Which application this is, so the front one can be found without asking
  /// any of them.
  var bundleIdentifier: String { get }
  func activate(tty: String) -> TerminalActivation
  func ownerTerminal() -> String?
}

/// cmux, asked over its own command line to bring one of its surfaces forward.
///
/// Found by bundle identifier and driven by arguments, never by a shell. The
/// identifiers it is given are the ones it just handed back in its tree: nothing
/// the session's environment once said is trusted, because a surface moves and
/// the environment does not follow it. The tty is the one thing that comes from
/// outside, and the channel has checked its shape before it gets here.
final class CmuxTerminal: TerminalAdapter {
  static let bundleIdentifier = "com.cmuxterm.app"

  var bundleIdentifier: String { Self.bundleIdentifier }

  typealias Locate = () -> URL?
  typealias Run = (URL, [String]) throws -> Data

  /// Bringing cmux itself in front of the app the owner clicked in. Part of the
  /// sequence rather than something done to it afterwards: see `activate`.
  typealias BringForward = () -> Void

  private let locate: Locate
  private let run: Run
  private let bringForward: BringForward

  init(
    locate: @escaping Locate = {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: CmuxTerminal.bundleIdentifier)
    },
    run: @escaping Run = CmuxTerminal.runProcess,
    bringForward: @escaping BringForward = CmuxTerminal.bringCmuxForward
  ) {
    self.locate = locate
    self.run = run
    self.bringForward = bringForward
  }

  func activate(tty: String) -> TerminalActivation {
    guard let application = locate() else { return .noTerminal }
    let cli = application.appendingPathComponent("Contents/Resources/bin/cmux")
    do {
      let tree = try run(cli, ["tree", "--all", "--json", "--id-format", "uuids"])
      guard let place = Self.place(of: tty, in: tree) else { return .noSurface }
      let focusSurface = [
        "focus-panel", "--panel", place.surface,
        "--workspace", place.workspace, "--window", place.window,
      ]
      _ = try run(cli, ["focus-window", "--window", place.window])
      _ = try run(cli, focusSurface)
      // Then cmux is brought forward, and only then is the surface asked for
      // again — because bringing it forward puts back the surface it had.
      //
      // Measured on the owner's machine: he pressed the row for one session and
      // landed in another. The panel asked for the right terminal and cmux
      // answered that it had done it, and a moment later the tab in front was
      // the one that had been there before — the workspace's own memory of what
      // it was showing, restored over what was just asked for. Asking twice is
      // cheap; landing in another agent's session is not.
      bringForward()
      _ = try run(cli, focusSurface)
      return .activated
    } catch {
      // The word alone said «refused» for a whole afternoon while the cause sat
      // in the CLI's own words. Both are written down, as the terminal wrote
      // them, because the next reader needs the sentence and not the verdict.
      //
      // At the level of the rest of the press, and not at `error`: a terminal
      // that has never heard of this tty refuses as a matter of course, and the
      // press it belongs to may well have worked. Written as an error it read as
      // the cause of a failure — 2026-09-11 a report to the owner was built on
      // exactly that. The verdict is the line at the end of the walk.
      Self.log.notice(
        "cmux refused for \(tty, privacy: .public): \(String(describing: error), privacy: .public)")
      return .terminalRefused
    }
  }

  /// The terminal the owner is looking at, by cmux's own account, or nothing:
  /// no cmux, a tree it would not give, or a surface in front that is not a
  /// terminal. Whether cmux itself is in front is not cmux's to say.
  func ownerTerminal() -> String? {
    guard let application = locate() else { return nil }
    let cli = application.appendingPathComponent("Contents/Resources/bin/cmux")
    guard let tree = try? run(cli, ["tree", "--all", "--json", "--id-format", "uuids"]) else {
      return nil
    }
    return Self.activeTTY(in: tree)
  }

  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")

  struct Place: Equatable {
    let window: String
    let workspace: String
    let surface: String
  }

  /// Where in cmux's tree a tty is shown: window, workspace and surface, by the
  /// identifiers the tree itself carries. The first match wins; one tty is shown
  /// in one place.
  static func place(of tty: String, in tree: Data) -> Place? {
    guard let root = try? JSONSerialization.jsonObject(with: tree) as? [String: Any],
      let windows = root["windows"] as? [[String: Any]]
    else { return nil }
    for window in windows {
      guard let windowID = window["id"] as? String,
        let workspaces = window["workspaces"] as? [[String: Any]]
      else { continue }
      for workspace in workspaces {
        guard let workspaceID = workspace["id"] as? String,
          let panes = workspace["panes"] as? [[String: Any]]
        else { continue }
        for pane in panes {
          for surface in pane["surfaces"] as? [[String: Any]] ?? [] {
            guard let surfaceID = surface["id"] as? String,
              surface["tty"] as? String == tty
            else { continue }
            return Place(window: windowID, workspace: workspaceID, surface: surfaceID)
          }
        }
      }
    }
    return nil
  }

  /// The tty of the surface in front, which the tree names at its root as
  /// `active`. Nothing for a surface without one — a markdown page, a browser —
  /// and nothing for a name of a shape the kernel would not give.
  static func activeTTY(in tree: Data) -> String? {
    guard let root = try? JSONSerialization.jsonObject(with: tree) as? [String: Any],
      let active = root["active"] as? [String: Any],
      let surfaceID = active["surface_id"] as? String,
      let windows = root["windows"] as? [[String: Any]]
    else { return nil }
    for window in windows {
      for workspace in window["workspaces"] as? [[String: Any]] ?? [] {
        for pane in workspace["panes"] as? [[String: Any]] ?? [] {
          for surface in pane["surfaces"] as? [[String: Any]] ?? []
          where surface["id"] as? String == surfaceID {
            guard let tty = surface["tty"] as? String, NativeControlChannel.isTerminalName(tty)
            else { return nil }
            return tty
          }
        }
      }
    }
    return nil
  }

  /// Brings cmux in front of the app the owner clicked in.
  ///
  /// macOS 14 lets an app bring another forward only by handing over its own
  /// activation first; a bare `activate()` is ignored, and the tab switches
  /// inside a window that stays behind.
  static func bringCmuxForward() {
    guard
      let cmux = NSRunningApplication.runningApplications(
        withBundleIdentifier: CmuxTerminal.bundleIdentifier
      ).first
    else { return }
    // Written down because the handover is the one step nothing else can see.
    // The panel is a non-activating one, so Saqlume is usually not the active
    // application when a row is clicked — and activation can only be handed
    // over by whoever holds it. The owner saw the window come forward with the
    // keyboard left behind, and neither the outcome word nor cmux's own tree
    // says anything about that: both are about the surface, not about who is in
    // front.
    let held = NSApp.isActive
    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
    let key = Self.keyWindowName()
    // The same road everything else takes now: the handover alone is not enough
    // from an application that holds no activation.
    Terminals.bringForward(cmux)
    Self.log.notice(
      "cmux forward: saqlume active \(held, privacy: .public), front \(front, privacy: .public), key \(key, privacy: .public)")
  }

  /// Which of Saqlume's own windows holds the keyboard, if any.
  ///
  /// The one thing neither the outcome word nor the frontmost application says,
  /// and the one that named this defect: the terminal was already in front and
  /// the panel was still key, so the window the owner had asked for came
  /// forward without the typing. Written down at every handover because a
  /// window that is in front and a window that is typed into are two different
  /// things, and only the second one is what he asked for.
  private static func keyWindowName() -> String {
    guard let key = NSApp.keyWindow else { return "none" }
    return "\(type(of: key)):\(key.title)"
  }

  /// The real thing: a process with arguments, its output read to the end, an
  /// exit status other than zero reported as a throw.
  static func runProcess(_ executable: URL, _ arguments: [String]) throws -> Data {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = ["CMUX_QUIET": "1"]
    let output = Pipe()
    let errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let complaint = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw NSError(
        domain: "cmux", code: Int(process.terminationStatus),
        userInfo: [
          NSLocalizedDescriptionKey:
            "\(arguments.first ?? "?") exited \(process.terminationStatus): "
            + String(decoding: complaint, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        ])
    }
    return data
  }
}

/// A running `cmux events`, kept only to be stopped.
final class CmuxEventSubscription {
  private let stop: () -> Void

  init(cancel: @escaping () -> Void) {
    self.stop = cancel
  }

  func cancel() { stop() }
}

/// The other half of the cmux adapter: which of its terminals the owner is
/// looking at.
///
/// What one AppleScript-driven terminal is called and what to say to it.
///
/// Terminal.app and iTerm2 answer the same two questions in the same shape and
/// differ only in the words, so they are one class and two dialects rather than
/// two classes that would have to be kept in step by hand.
///
/// Every script addresses its application by identifier rather than by name:
/// iTerm2's bundle is `iTerm.app`, and a script that says «iTerm2» is asking
/// macOS to guess.
struct AppleScriptTerminalDialect {
  let bundleIdentifier: String
  /// Brings the window showing this device forward. Answers `ok` when it found
  /// one, `none` when the device is in some other terminal or in none.
  ///
  /// Given the device path, `/dev/ttys041`, because that is the vocabulary
  /// AppleScript speaks. Saqlume's own is the bare name.
  let focus: (String) -> String
  /// Answers the device path the owner is looking at, or nothing.
  let owner: String

  /// Terminal.app. A tab knows its tty and can be selected; its window can be
  /// brought to the front. Measured in its own dictionary, not assumed.
  static let terminal = AppleScriptTerminalDialect(
    bundleIdentifier: "com.apple.Terminal",
    focus: { tty in
      """
      set seen to 0
      tell application id "com.apple.Terminal"
        repeat with w in windows
          repeat with t in tabs of w
            if tty of t is "\(tty)" then
              set selected of t to true
              set frontmost of w to true
              activate
              return "ok"
            end if
            set seen to seen + 1
          end repeat
        end repeat
      end tell
      return "none:" & seen
      """
    },
    owner: """
      tell application id "com.apple.Terminal"
        if (count of windows) is 0 then return ""
        return tty of selected tab of front window
      end tell
      """
  )

  /// iTerm2. A tab holds sessions and the session is what knows the tty, so the
  /// walk is one level deeper. All three are selected rather than the session
  /// alone: selecting a session inside a tab that is not shown, in a window
  /// that is behind, moves nothing the owner can see.
  static let iTerm2 = AppleScriptTerminalDialect(
    bundleIdentifier: "com.googlecode.iterm2",
    focus: { tty in
      """
      set seen to 0
      tell application id "com.googlecode.iterm2"
        repeat with w in windows
          repeat with t in tabs of w
            repeat with s in sessions of t
              if tty of s is "\(tty)" then
                select w
                select t
                select s
                activate
                return "ok"
              end if
              set seen to seen + 1
            end repeat
          end repeat
        end repeat
      end tell
      return "none:" & seen
      """
    },
    owner: """
      tell application id "com.googlecode.iterm2"
        if (count of windows) is 0 then return ""
        return tty of current session of current window
      end tell
      """
  )
}

/// A terminal driven by AppleScript.
///
/// Run as `osascript`, a child process, the way cmux's command line is run —
/// not through `NSAppleScript` in this process. The owner's terminal is asked
/// off the main queue, and an Apple Event sent from there would either be
/// unsafe or have to block the main thread on a terminal that may be busy. A
/// child process is neither.
final class AppleScriptTerminal: TerminalAdapter {
  typealias Run = (String) throws -> String
  typealias IsRunning = (String) -> Bool

  private let dialect: AppleScriptTerminalDialect
  private let run: Run
  private let isRunning: IsRunning

  init(
    dialect: AppleScriptTerminalDialect,
    run: @escaping Run = AppleScriptTerminal.runScript,
    isRunning: @escaping IsRunning = isApplicationRunning
  ) {
    self.dialect = dialect
    self.run = run
    self.isRunning = isRunning
  }

  var bundleIdentifier: String { dialect.bundleIdentifier }

  /// Nothing is said to a terminal that is not running, and that is not an
  /// optimisation. The first Apple Event to an application raises the system's
  /// own permission dialog, and asking the owner to allow Saqlume to control a
  /// terminal he has not opened is a question he has no reason to answer.
  func activate(tty: String) -> TerminalActivation {
    guard isRunning(dialect.bundleIdentifier) else { return .noTerminal }
    do {
      // The answer is written down whole. «none» alone left no way to tell a
      // terminal that walked forty sessions and matched none from one that had
      // nothing to walk, and those are different defects.
      let answer = try run(dialect.focus(TerminalDevice.path(of: tty)))
      Self.log.notice(
        "\(self.dialect.bundleIdentifier, privacy: .public) for \(tty, privacy: .public): \(answer, privacy: .public)")
      return answer == "ok" ? .activated : .noSurface
    } catch {
      // The terminal's own words, the way cmux's are kept: refusing permission
      // reads as an error here like any other, and the next reader needs the
      // sentence rather than the verdict.
      let complaint = String(describing: error)
      Self.log.notice(
        "\(self.dialect.bundleIdentifier, privacy: .public) refused for \(tty, privacy: .public): \(complaint, privacy: .public)")
      return .terminalRefused
    }
  }

  func ownerTerminal() -> String? {
    guard isRunning(dialect.bundleIdentifier),
      let answer = try? run(dialect.owner)
    else { return nil }
    let name = TerminalDevice.name(ofPath: answer)
    return NativeControlChannel.isTerminalName(name) ? name : nil
  }


  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")

  /// The real thing: `osascript` reading the script from its standard input, so
  /// nothing about the script has to survive a command line.
  static func runScript(_ source: String) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    let input = Pipe()
    let output = Pipe()
    let errors = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    input.fileHandleForWriting.write(Data(source.utf8))
    input.fileHandleForWriting.closeFile()
    let answer = output.fileHandleForReading.readDataToEndOfFile()
    let complaint = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw NSError(
        domain: "osascript", code: Int(process.terminationStatus),
        userInfo: [
          NSLocalizedDescriptionKey: String(decoding: complaint, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        ])
    }
    return String(decoding: answer, as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// WezTerm, asked over its own command line.
///
/// The same shape as cmux and for the same reason: it has a command line that
/// names its panes and their ttys, so nothing has to be guessed and no Apple
/// Event is sent. `wezterm cli list` gives every pane with its `tty_name`,
/// `activate-pane` shows one, and `list-clients` names the pane that has the
/// focus.
final class WezTermTerminal: TerminalAdapter {
  static let bundleIdentifier = "com.github.wez.wezterm"

  typealias Locate = () -> URL?
  typealias Run = (URL, [String]) throws -> Data

  private let locate: Locate
  private let run: Run
  private let isRunning: (String) -> Bool
  private let bringForward: () -> Void

  init(
    locate: @escaping Locate = {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: WezTermTerminal.bundleIdentifier)
    },
    run: @escaping Run = CmuxTerminal.runProcess,
    isRunning: @escaping (String) -> Bool = isApplicationRunning,
    bringForward: @escaping () -> Void = {
      guard let application = NSRunningApplication.runningApplications(
        withBundleIdentifier: WezTermTerminal.bundleIdentifier
      ).first else { return }
      Terminals.bringForward(application)
    }
  ) {
    self.locate = locate
    self.run = run
    self.isRunning = isRunning
    self.bringForward = bringForward
  }

  var bundleIdentifier: String { Self.bundleIdentifier }

  func activate(tty: String) -> TerminalActivation {
    guard isRunning(Self.bundleIdentifier), let cli = cli() else { return .noTerminal }
    do {
      let panes = try run(cli, ["cli", "list", "--format", "json"])
      guard let pane = Self.pane(showing: tty, in: panes) else { return .noSurface }
      let show = ["cli", "activate-pane", "--pane-id", String(pane)]
      _ = try run(cli, show)
      // Then the application, and only then the pane again — the lesson cmux
      // taught: bringing an application forward puts back what it was showing.
      bringForward()
      _ = try run(cli, show)
      return .activated
    } catch {
      let complaint = String(describing: error)
      Self.log.notice("wezterm refused for \(tty, privacy: .public): \(complaint, privacy: .public)")
      return .terminalRefused
    }
  }

  func ownerTerminal() -> String? {
    guard isRunning(Self.bundleIdentifier), let cli = cli(),
      let clients = try? run(cli, ["cli", "list-clients", "--format", "json"]),
      let focused = Self.focusedPane(in: clients),
      let panes = try? run(cli, ["cli", "list", "--format", "json"]),
      let tty = Self.tty(ofPane: focused, in: panes),
      NativeControlChannel.isTerminalName(tty)
    else { return nil }
    return tty
  }

  private func cli() -> URL? {
    locate()?.appendingPathComponent("Contents/MacOS/wezterm")
  }

  /// The pane showing this tty, by the identifier `activate-pane` takes.
  static func pane(showing tty: String, in list: Data) -> Int? {
    let device = TerminalDevice.path(of: tty)
    return panes(in: list).first { $0.tty == device }?.id
  }

  static func tty(ofPane pane: Int, in list: Data) -> String? {
    guard let found = panes(in: list).first(where: { $0.id == pane }) else { return nil }
    return TerminalDevice.name(ofPath: found.tty)
  }

  /// Which pane the client has the focus in. One client is the ordinary case;
  /// when there are several, the first that names a pane answers, because a
  /// second answer would be a window the owner is not looking at.
  static func focusedPane(in list: Data) -> Int? {
    guard let clients = try? JSONSerialization.jsonObject(with: list) as? [[String: Any]] else {
      return nil
    }
    return clients.compactMap { ($0["focused_pane_id"] as? NSNumber)?.intValue }.first
  }

  private static func panes(in list: Data) -> [(id: Int, tty: String)] {
    guard let panes = try? JSONSerialization.jsonObject(with: list) as? [[String: Any]] else {
      return []
    }
    return panes.compactMap { pane in
      guard let id = (pane["pane_id"] as? NSNumber)?.intValue,
        let tty = pane["tty_name"] as? String
      else { return nil }
      return (id, tty)
    }
  }

  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")
}

/// kitty, asked over the socket its own configuration opens.
///
/// The one terminal here that is addressed by process rather than by tty: its
/// windows publish `pid` and the processes running in them, and no tty at all.
/// So the tty is turned into the set of processes attached to it, and the
/// window whose own process is in that set is the one to show.
///
/// It answers nothing until the owner turns its remote control on. kitty listens
/// only when told to and only where told, so the socket comes from the owner's
/// own `kitty.conf` — the same file kitty reads — with kitty's process appended
/// to it, which is what kitty does and what the file alone does not say.
final class KittyTerminal: TerminalAdapter {
  static let bundleIdentifier = "net.kovidgoyal.kitty"

  typealias Locate = () -> URL?
  typealias Run = (URL, [String]) throws -> Data

  private let locate: Locate
  private let run: Run
  private let isRunning: (String) -> Bool
  private let socket: () -> String?
  private let processes: (String) -> [pid_t]
  private let bringForward: () -> Void

  init(
    locate: @escaping Locate = {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: KittyTerminal.bundleIdentifier)
    },
    run: @escaping Run = CmuxTerminal.runProcess,
    isRunning: @escaping (String) -> Bool = isApplicationRunning,
    socket: @escaping () -> String? = KittyTerminal.listeningSocket,
    processes: @escaping (String) -> [pid_t] = TerminalOwner.processes(on:),
    bringForward: @escaping () -> Void = {
      guard let application = NSWorkspace.shared.runningApplications.first(where: {
        $0.bundleIdentifier == KittyTerminal.bundleIdentifier
      }) else { return }
      Terminals.bringForward(application)
    }
  ) {
    self.locate = locate
    self.run = run
    self.isRunning = isRunning
    self.socket = socket
    self.processes = processes
    self.bringForward = bringForward
  }

  var bundleIdentifier: String { Self.bundleIdentifier }

  func activate(tty: String) -> TerminalActivation {
    guard isRunning(Self.bundleIdentifier), let cli = cli(), let socket = socket() else {
      return .noTerminal
    }
    let attached = Set(processes(tty))
    guard !attached.isEmpty else { return .noSurface }
    do {
      let list = try run(cli, Self.arguments(socket, ["ls"]))
      guard let window = Self.window(running: attached, in: list) else { return .noSurface }
      let focus = Self.arguments(socket, ["focus-window", "--match", "id:\(window)"])
      _ = try run(cli, focus)
      // Then the application, and only then the window again — the lesson cmux
      // taught: bringing an application forward puts back what it was showing.
      bringForward()
      _ = try run(cli, focus)
      return .activated
    } catch {
      let complaint = String(describing: error)
      Self.log.notice("kitty refused for \(tty, privacy: .public): \(complaint, privacy: .public)")
      return .terminalRefused
    }
  }

  func ownerTerminal() -> String? {
    guard isRunning(Self.bundleIdentifier), let cli = cli(), let socket = socket(),
      let list = try? run(cli, Self.arguments(socket, ["ls"])),
      let process = Self.focusedWindowProcess(in: list),
      let tty = TerminalOwner.controllingTerminal(of: process),
      NativeControlChannel.isTerminalName(tty)
    else { return nil }
    return tty
  }

  private func cli() -> URL? {
    locate()?.appendingPathComponent("Contents/MacOS/kitty")
  }

  static func arguments(_ socket: String, _ rest: [String]) -> [String] {
    ["@", "--to", "unix:" + socket] + rest
  }

  /// The socket kitty is listening on, or nothing when it was never told to.
  ///
  /// `listen_on unix:/tmp/mykitty` in the configuration becomes
  /// `/tmp/mykitty-<pid>` on disk: kitty appends its own process, and the path
  /// as written connects to nothing at all.
  static func listeningSocket() -> String? {
    let configuration = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/kitty/kitty.conf")
    guard let text = try? String(contentsOf: configuration, encoding: .utf8),
      let base = listenOn(in: text),
      let kitty = NSWorkspace.shared.runningApplications.first(where: {
        $0.bundleIdentifier == KittyTerminal.bundleIdentifier
      })
    else { return nil }
    return "\(base)-\(kitty.processIdentifier)"
  }

  static func listenOn(in configuration: String) -> String? {
    for line in configuration.split(separator: "\n") {
      let words = line.split(separator: " ", omittingEmptySubsequences: true)
      guard words.count >= 2, words[0] == "listen_on" else { continue }
      let value = String(words[1])
      guard value.hasPrefix("unix:") else { return nil }
      return String(value.dropFirst("unix:".count))
    }
    return nil
  }

  /// The window one of these processes is running in.
  ///
  /// Both what kitty started and what is running in front of it are looked at:
  /// the first is the shell holding the terminal, the second is the agent when
  /// the shell has handed over.
  static func window(running processes: Set<pid_t>, in list: Data) -> Int? {
    for window in windows(in: list) {
      if processes.contains(window.process) { return window.id }
      if window.running.contains(where: processes.contains) { return window.id }
    }
    return nil
  }

  /// The process of the window the owner is actually looking at.
  ///
  /// Not simply the first window kitty calls focused. kitty marks the active
  /// window of **every** tab as focused, not only of the tab it is showing —
  /// measured on the owner's machine 2026-09-08, where two sessions sat in two
  /// tabs of one window and both were flagged at once. So the flag names one
  /// window per tab, and the first of them is the first tab whatever is in
  /// front. Taking it sent this back as the answer to «where is he now» after a
  /// press had put him in the second tab, and the session he had not answered
  /// was marked seen a sixth of a second later.
  ///
  /// The window is reached the way a person reaches it: the OS window in front,
  /// the tab it shows, the window focused in that tab. A flag that is absent
  /// excludes nothing — kitty is not the only thing that speaks this JSON, and
  /// silence is not evidence that this is the wrong tab.
  static func focusedWindowProcess(in list: Data) -> pid_t? {
    let shown = windows(in: list).filter { $0.screenIsFocused && $0.tabIsActive }
    return (shown.first { $0.isFocused } ?? shown.first)?.process
  }

  struct KittyWindow {
    let id: Int
    let process: pid_t
    let running: [pid_t]
    let isFocused: Bool
    /// Whether this window's tab is the one its OS window is showing.
    let tabIsActive: Bool
    /// Whether its OS window is the one the owner is in.
    let screenIsFocused: Bool
  }

  private static func windows(in list: Data) -> [KittyWindow] {
    guard let screens = try? JSONSerialization.jsonObject(with: list) as? [[String: Any]] else {
      return []
    }
    var found: [KittyWindow] = []
    for screen in screens {
      let screenIsFocused = screen["is_focused"] as? Bool ?? true
      for tab in screen["tabs"] as? [[String: Any]] ?? [] {
        let tabIsActive = tab["is_active"] as? Bool ?? true
        for window in tab["windows"] as? [[String: Any]] ?? [] {
          guard let id = (window["id"] as? NSNumber)?.intValue,
            let process = (window["pid"] as? NSNumber)?.int32Value
          else { continue }
          let running = (window["foreground_processes"] as? [[String: Any]] ?? [])
            .compactMap { ($0["pid"] as? NSNumber)?.int32Value }
          found.append(
            KittyWindow(
              id: id,
              process: process,
              running: running,
              isFocused: window["is_focused"] as? Bool ?? false,
              tabIsActive: tabIsActive,
              screenIsFocused: screenIsFocused))
        }
      }
    }
    return found
  }

  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")
}

/// The panes of tmux, which is not a terminal and sits inside one.
///
/// A session started inside tmux has the tty of its pane, and no terminal knows
/// that device: the terminal only knows the tty of the tmux client attached to
/// it. So the press does nothing at all for a session in tmux — not «this
/// terminal is not supported», but a button that quietly fails — and that is
/// what this answers.
///
/// It resolves rather than activates: the pane is selected here, and the tty
/// that comes back is the client's, for the terminals to bring forward.
///
/// Every question asks for one field and gets one line back. The first version
/// asked for four fields separated by tabs and never matched anything, because
/// tmux hands a tab back as `_`: the separator does not survive its own output.
/// Measured, after the underscore had already appeared once and been explained
/// away as a trick of the display.
final class TmuxPanes {
  typealias Run = (URL, [String]) throws -> Data

  /// Where a `tmux` installed by hand tends to be. Not asked of `PATH`: an
  /// application launched from the Dock does not have the owner's.
  static let candidates = [
    "/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux",
  ]

  private let locate: () -> URL?
  private let run: Run

  init(
    locate: @escaping () -> URL? = {
      TmuxPanes.candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        .map { URL(fileURLWithPath: $0) }
    },
    run: @escaping Run = CmuxTerminal.runProcess
  ) {
    self.locate = locate
    self.run = run
  }

  /// Selects the pane holding this tty and answers the tty of the client
  /// showing it. Nothing when tmux is not installed, does not hold this tty, or
  /// holds it in a session nobody is attached to — a detached session is in no
  /// window to bring forward.
  func resolve(tty: String) -> String? {
    guard let cli = locate() else { return nil }
    // The pane's own identifier rather than session, window and index: it is
    // one field, it is unique across tmux, and every command below takes it.
    guard let pane = answer(cli, ["list-panes", "-a", "-f", Self.filter(tty: tty), "-F", "#{pane_id}"]),
      let session = answer(cli, ["display-message", "-p", "-t", pane, "#{session_name}"])
    else { return nil }
    _ = try? run(cli, ["select-window", "-t", pane])
    _ = try? run(cli, ["select-pane", "-t", pane])
    guard let client = answer(cli, ["list-clients", "-F", "#{client_tty}", "-t", session]) else {
      return nil
    }
    return TerminalDevice.name(ofPath: client)
  }

  /// The pane visible to one attached client. Other clients produce empty lines;
  /// the conditional format also works on tmux versions without `list-clients -f`.
  func activePane(clientTTY: String) -> String? {
    guard let cli = locate(),
      let pane = answer(cli, [
        "list-clients", "-F",
        "#{?#{==:#{client_tty},\(TerminalDevice.path(of: clientTTY))},#{pane_tty},}",
      ])
    else { return nil }
    let tty = TerminalDevice.name(ofPath: pane)
    return NativeControlChannel.isTerminalName(tty) ? tty : nil
  }

  /// tmux does the matching, so nothing has to be taken apart afterwards.
  static func filter(tty: String) -> String {
    "#{==:#{pane_tty},\(TerminalDevice.path(of: tty))}"
  }

  /// One line, or nothing. A question that matched nothing answers with an
  /// empty output rather than an error, and that is the ordinary case here.
  private func answer(_ cli: URL, _ arguments: [String]) -> String? {
    guard let data = try? run(cli, arguments) else { return nil }
    let first = String(decoding: data, as: UTF8.self)
      .split(separator: "\n", omittingEmptySubsequences: true).first
      .map { $0.trimmingCharacters(in: .whitespaces) }
    guard let first, !first.isEmpty else { return nil }
    return first
  }
}

/// The application a session's terminal belongs to, found without asking any
/// terminal anything.
///
/// The last resort, and the only one that works for a terminal nobody wrote an
/// adapter for. A tty is a device; the kernel knows which processes are attached
/// to it, and walking up from any of them ends at the application that opened
/// the window. Warp gets here because it publishes nothing at all, Ghostty
/// because its scripting says window, tab and surface but never a tty.
enum TerminalOwner {
  /// The application that opened the window this tty belongs to.
  static func application(of tty: String) -> NSRunningApplication? {
    guard let device = device(of: tty) else { return nil }
    for pid in processes(attachedTo: device) {
      if let application = application(at: pid) { return application }
    }
    return nil
  }

  /// The processes attached to a terminal, by name. kitty publishes no tty for
  /// its windows, only the process it started, so this is what tells one of its
  /// windows from another.
  static func processes(on tty: String) -> [pid_t] {
    guard let device = device(of: tty) else { return [] }
    return processes(attachedTo: device)
  }

  /// The terminal a process is sitting in, which is the question above asked
  /// backwards. Nothing for a process with no controlling terminal — an
  /// application, for one.
  static func controllingTerminal(of pid: pid_t) -> String? {
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var found = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&name, UInt32(name.count), &found, &size, nil, 0) == 0, size > 0 else {
      return nil
    }
    let device = found.kp_eproc.e_tdev
    guard device != -1, let named = devname(device, S_IFCHR) else { return nil }
    return String(cString: named)
  }

  private static func device(of tty: String) -> dev_t? {
    var status = stat()
    guard stat("/dev/" + tty, &status) == 0, status.st_mode & S_IFMT == S_IFCHR else {
      return nil
    }
    return status.st_rdev
  }

  /// The processes attached to a terminal device.
  ///
  /// Asked twice — how big, then what — and the table can grow between the two:
  /// a session being pressed is a session spawning tools, and the second call
  /// then answers `ENOMEM` rather than filling the buffer. Read as «nothing is
  /// attached to that terminal», that turned the press into nothing at all, at
  /// random. The owner met it as Ghostty, Warp and kitty coming forward
  /// sometimes; a tight loop over a quiet terminal never showed it.
  ///
  /// So there is room to spare, and the whole question is asked again when even
  /// that was not enough.
  private static func processes(attachedTo device: dev_t) -> [pid_t] {
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_TTY, Int32(bitPattern: UInt32(device))]
    for _ in 0..<4 {
      var size = 0
      guard sysctl(&name, UInt32(name.count), nil, &size, nil, 0) == 0, size > 0 else { continue }
      let stride = MemoryLayout<kinfo_proc>.stride
      var found = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 8)
      var capacity = found.count * stride
      guard sysctl(&name, UInt32(name.count), &found, &capacity, nil, 0) == 0 else { continue }
      return found.prefix(capacity / stride).map(\.kp_proc.p_pid)
    }
    return []
  }

  /// Walking up from a process until an application answers for one of its
  /// ancestors. A shell has no application; its terminal does.
  ///
  /// The applications come from AppKit's own list, taken once, rather than from
  /// `NSRunningApplication(processIdentifier:)` at every step. That one goes to
  /// LaunchServices, and LaunchServices was caught on this same machine on this
  /// same day answering that a running iTerm2 was not running. Here one such
  /// answer does not cost an ancestor — it costs the whole walk, which carries
  /// on past the terminal to `launchd` and comes back with nothing, and the
  /// press does nothing at all. That is how the owner met it: Ghostty, Warp and
  /// kitty came forward sometimes.
  ///
  /// Bounded rather than trusting the chain to end: a process table read while
  /// processes come and go can hand back a parent that is no longer what it
  /// was, and a walk with no floor would be a hang in the main thread.
  private static func application(at pid: pid_t) -> NSRunningApplication? {
    let byProcess = Dictionary(
      NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular }
        .map { ($0.processIdentifier, $0) },
      uniquingKeysWith: { first, _ in first })
    var current = pid
    for _ in 0..<32 {
      guard current > 1 else { return nil }
      if let application = byProcess[current] { return application }
      guard let parent = parent(of: current), parent != current else { return nil }
      current = parent
    }
    return nil
  }

  private static func parent(of pid: pid_t) -> pid_t? {
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var found = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&name, UInt32(name.count), &found, &size, nil, 0) == 0, size > 0 else {
      return nil
    }
    return found.kp_eproc.e_ppid
  }
}

/// Every terminal this build knows, and the two rules for choosing between them.
///
/// There is no setting, and there should not be: a tty belongs to one terminal
/// on the machine, so asking them in turn answers the question the owner would
/// otherwise have to.
final class Terminals {
  private let adapters: [any TerminalAdapter]
  private let tmux: TmuxPanes?
  private let frontmost: () -> String?
  private let owner: (String) -> NSRunningApplication?
  private let bringForward: (NSRunningApplication) -> Void

  /// Every terminal of another program this build can talk to.
  static func otherApplications() -> [any TerminalAdapter] {
    [
      CmuxTerminal(),
      WezTermTerminal(),
      KittyTerminal(),
      AppleScriptTerminal(dialect: .terminal),
      AppleScriptTerminal(dialect: .iTerm2),
    ]
  }

  init(
    adapters: [any TerminalAdapter] = Terminals.otherApplications(),
    tmux: TmuxPanes? = TmuxPanes(),
    frontmost: @escaping () -> String? = {
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    },
    owner: @escaping (String) -> NSRunningApplication? = TerminalOwner.application(of:),
    bringForward: @escaping (NSRunningApplication) -> Void = Terminals.bringForward
  ) {
    self.adapters = adapters
    self.tmux = tmux
    self.frontmost = frontmost
    self.owner = owner
    self.bringForward = bringForward
  }

  /// Bringing another application to the front, by both roads at once.
  ///
  /// Handing over activation is the road that works when Saqlume holds it — and
  /// it usually holds nothing: the panel is a non-activating one, so a press in
  /// it leaves the application inactive, and there is no activation to yield.
  /// `activate()` from an inactive application is then up to macOS, which is
  /// how the owner met it: Ghostty, Warp and kitty came forward sometimes.
  /// Everything else has its own way up — cmux and WezTerm raise themselves
  /// when told which pane to show, and an AppleScript `activate` is the
  /// application activating itself — so this is the only path where the
  /// handover is the whole mechanism.
  ///
  /// So LaunchServices is asked as well. It activates on the caller's behalf
  /// and does not need the caller to be the active application; for an
  /// application already running it brings the existing one forward rather than
  /// starting another.
  static func bringForward(_ application: NSRunningApplication) {
    if #available(macOS 14.0, *) {
      NSApp.yieldActivation(to: application)
    }
    application.activate()
    guard
      let bundle = launchServicesURL(
        bundleIdentifier: application.bundleIdentifier, bundleURL: application.bundleURL)
    else { return }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.openApplication(at: bundle, configuration: configuration) { _, error in
      let asked = application.bundleIdentifier ?? "unnamed"
      if let error {
        HostErrors.shared.record(
          .terminal, "An application would not come forward.", error: error, fields: [.app: asked])
        return
      }
      // Whether it actually arrived, because «in front» is the only thing the
      // owner can see and neither call above reports it.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
        Terminals.log.notice("asked \(asked, privacy: .public) forward; front is \(front, privacy: .public)")
      }
    }
  }

  /// What LaunchServices may be asked to open to bring an application forward:
  /// its bundle, and nothing for an application without one. Such an
  /// application's URL is its bare executable, and LaunchServices does not
  /// bring that forward but runs it again in a terminal — the Android emulator's
  /// `qemu-system-aarch64` came up a second time in cmux, died on dyld, and the
  /// terminal took the front from the emulator just handed it (2026-11-05).
  static func launchServicesURL(bundleIdentifier: String?, bundleURL: URL?) -> URL? {
    bundleIdentifier == nil ? nil : bundleURL
  }

  /// The first terminal that brings the session forward wins; when none does,
  /// the answer is the one that said the most.
  func activate(tty: String) -> TerminalActivation {
    var best = TerminalActivation.noTerminal
    var said: [String] = []
    // First, because a session inside tmux has a tty no terminal has ever seen.
    // What comes back is the tty of the client showing that pane, and the pane
    // itself is already selected by the time it does.
    let tty = tmux?.resolve(tty: tty).map { client -> String in
      said.append("tmux->\(client)")
      return client
    } ?? tty
    for adapter in adapters {
      let outcome = adapter.activate(tty: tty)
      said.append("\(adapter.bundleIdentifier)=\(outcome.rawValue)")
      if outcome == .activated {
        Self.log.notice(
          "asked for \(tty, privacy: .public): \(said.joined(separator: " "), privacy: .public) -> \(outcome.rawValue, privacy: .public)")
        return outcome
      }
      if outcome.informativeness > best.informativeness { best = outcome }
    }
    // Nobody could be told which window to show, so the owner is at least put
    // in the right application. This is where a terminal without an adapter
    // ends up, and it is the whole of the support such a terminal gets.
    if let application = owner(tty) {
      bringForward(application)
      said.append("owner=\(application.bundleIdentifier ?? "unnamed")")
      best = .applicationOnly
    } else {
      // Said out loud, because a press that ends here is a press that did
      // nothing and there is nothing else on screen to say why.
      said.append("owner=none")
    }
    // Written down because the one word that reaches the panel is the loudest
    // of several, and which terminal said what is the whole of the answer when
    // the press does nothing. At `notice`, which is the level that survives on
    // disk: as `info` this line lived in memory for a few minutes and was gone
    // by the time anybody asked, while every terminal's ordinary refusal stood
    // there as an `error` — the only trace left of a press was the noise around
    // it. The word this returns is on the line, so the verdict needs no
    // reconstructing.
    Self.log.notice(
      "asked for \(tty, privacy: .public): \(said.joined(separator: " "), privacy: .public) -> \(best.rawValue, privacy: .public)")
    return best
  }

  /// The terminal the owner is looking at is the one in front, and no other
  /// answer is worth having: with two terminals open, the one behind would say
  /// which tab it shows just as readily, and it would be the wrong tab.
  func frontTerminal() -> (any TerminalAdapter)? {
    guard let front = frontmost() else { return nil }
    return adapters.first { $0.bundleIdentifier == front }
  }

  /// A terminal adapter sees the outer client; an agent inside tmux owns the
  /// active pane's tty. Looking up focus must never select a pane or window.
  func sessionTerminal(for tty: String) -> String {
    tmux?.activePane(clientTTY: tty) ?? tty
  }

  /// Whether the application in front is the one this tty belongs to.
  ///
  /// Asked about a terminal with no adapter: it cannot say which tab it is
  /// showing, but it can be recognised as the application the owner was sent
  /// to, and while he is still in it the answer he was given holds.
  func inFrontOwns(_ tty: String) -> Bool {
    guard let front = frontmost(), let application = owner(tty) else { return false }
    return application.bundleIdentifier == front
  }

  /// Which applications are worth waking up for.
  var bundleIdentifiers: [String] { adapters.map(\.bundleIdentifier) }

  fileprivate static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")
}

/// Which terminal the owner is looking at, and which tty inside it.
///
/// The terminal in front is the only one worth asking, and macOS is what says
/// which that is — so every activation and every deactivation of a terminal
/// this build knows is a reason to look again. One look per flurry, and only a
/// change is passed on.
///
/// cmux gets one thing more: it says when its focus moves, over the same socket
/// the click uses, because inside cmux the focus moves without any application
/// changing and macOS has nothing to report. Other adapters are polled while
/// their application is in front, because switching tabs there also sends no
/// application activation notification. The lines cmux sends are never read
/// for their content: a focus event arrives for windows that are not key and
/// workspaces that are not shown, and the tree already says what is shown.
final class OwnerTerminalWatcher {
  typealias Subscribe = (URL, [String], @escaping () -> Void, @escaping () -> Void) -> CmuxEventSubscription?
  typealias Schedule = (TimeInterval, @escaping () -> Void) -> Void

  /// Focus events come three to a millisecond; this many seconds after the last
  /// one, the tree is asked once.
  static let coalescing: TimeInterval = 0.15
  /// Tab changes in terminals without a focus stream are noticed on this cadence.
  static let pollingInterval: TimeInterval = 1
  /// How long a subscription that ended while cmux still runs waits before it
  /// is started again.
  static let resubscribeDelay: TimeInterval = 2
  static let eventNames = [
    "window.keyed", "window.unkeyed", "workspace.selected", "pane.focused", "surface.focused",
  ]

  private let terminals: Terminals
  private let locate: CmuxTerminal.Locate
  private let subscribe: Subscribe
  private let isRunning: () -> Bool
  private let schedule: Schedule
  private let workspace: NotificationCenter
  private let onChange: (String?) -> Void

  private let lock = NSLock()
  private var subscription: CmuxEventSubscription?
  /// Set once by [stop]: no subscription after it.
  private var stopped = false

  /// Which subscription is the current one. The exit callback is built before
  /// the subscription it belongs to exists, so it carries a number instead of a
  /// reference: an older process ending has nothing to say about the one
  /// running now, and used to throw it away.
  private var subscriptionGeneration = 0
  private var lookPending = false
  private var pollPending = false
  private var current: String?
  private var observers: [NSObjectProtocol] = []

  init(
    terminals: Terminals,
    locate: @escaping CmuxTerminal.Locate = {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: CmuxTerminal.bundleIdentifier)
    },
    subscribe: @escaping Subscribe = OwnerTerminalWatcher.stream,
    isRunning: @escaping () -> Bool = { isApplicationRunning(CmuxTerminal.bundleIdentifier) },
    schedule: @escaping Schedule = { delay, block in
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: block)
    },
    workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
    onChange: @escaping (String?) -> Void
  ) {
    self.terminals = terminals
    self.locate = locate
    self.subscribe = subscribe
    self.isRunning = isRunning
    self.schedule = schedule
    self.workspace = workspace
    self.onChange = onChange
  }

  deinit {
    observers.forEach(workspace.removeObserver)
  }

  /// What the watcher last passed on.
  var ownerTerminal: String? { lock.withLock { current } }

  func start() {
    // Coming and going is cmux's own business: these two keep its event
    // subscription alive, and no other terminal has one.
    let cmuxOnly: [(Notification.Name, () -> Void)] = [
      (NSWorkspace.didLaunchApplicationNotification, { [weak self] in self?.applicationLaunched() }),
      (NSWorkspace.didTerminateApplicationNotification, { [weak self] in self?.applicationTerminated() }),
    ]
    for (name, action) in cmuxOnly {
      observers.append(
        workspace.addObserver(forName: name, object: nil, queue: .main) { note in
          guard self.isKnownTerminal(note) else { return }
          action()
        })
    }
    // Switching applications is not: the owner leaving the terminal he was sent
    // to is a reason to look, and neither he nor the browser he went to is a
    // terminal this build knows. Filtered to terminals, that switch arrived as
    // no notification at all and the answer stood for good.
    let anyApplication: [(Notification.Name, () -> Void)] = [
      (NSWorkspace.didActivateApplicationNotification, { [weak self] in self?.applicationActivated() }),
      (NSWorkspace.didDeactivateApplicationNotification, { [weak self] in self?.applicationDeactivated() }),
    ]
    for (name, action) in anyApplication {
      observers.append(
        workspace.addObserver(forName: name, object: nil, queue: .main) { _ in action() })
    }
    subscribeIfNeeded()
    look()
  }

  func applicationLaunched() {
    subscribeIfNeeded()
    look()
  }

  func applicationTerminated() {
    let ended = lock.withLock { () -> CmuxEventSubscription? in
      defer { subscription = nil }
      return subscription
    }
    ended?.cancel()
    report(nil)
  }

  /// The window is quitting: its `cmux events` ends with it, and nothing opens
  /// another. Started with `--reconnect`, the process never ends by itself,
  /// and every one left behind lived on under launchd.
  func stop() {
    let ended = lock.withLock { () -> CmuxEventSubscription? in
      stopped = true
      defer { subscription = nil }
      return subscription
    }
    ended?.cancel()
  }

  func applicationActivated() { look() }

  func applicationDeactivated() { look() }

  /// A line from `cmux events`: a reason to look, not a fact to read.
  func eventArrived() { look() }

  /// Only the terminals. A browser coming forward moves nothing this watcher
  /// answers for, and a terminal going away is as much a reason to look as one
  /// arriving: what it leaves behind is usually not a terminal at all.
  private func isKnownTerminal(_ note: Notification) -> Bool {
    let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    guard let identifier = application?.bundleIdentifier else { return false }
    return terminals.bundleIdentifiers.contains(identifier)
  }

  private func subscribeIfNeeded() {
    guard isRunning(), let application = locate() else { return }
    let cli = application.appendingPathComponent("Contents/Resources/bin/cmux")
    let arguments =
      ["events"] + Self.eventNames.flatMap { ["--name", $0] }
      + ["--no-ack", "--no-heartbeat", "--reconnect"]
    // Asking and answering under one hold of the lock. Taken twice, with the
    // process started in between, two callers both saw «nobody has one» — the
    // launch notification arrives on the main queue and the retry after an exit
    // on a background one — and both started `cmux events`. The second store
    // overwrote the first subscription, whose process then ran to the end of the
    // session, asking the tree a second time on every focus with nothing left
    // holding it.
    var failed = false
    lock.withLock {
      // One that stands is no failure: every known terminal launched asks
      // here, not cmux alone.
      guard !stopped, subscription == nil else { return }
      subscriptionGeneration += 1
      let generation = subscriptionGeneration
      let opened = subscribe(
        cli, arguments,
        { [weak self] in self?.eventArrived() },
        { [weak self] in self?.subscriptionEnded(generation) })
      subscription = opened
      failed = opened == nil
    }
    if failed {
      // Once, and the rest keeps working: activation still asks the tree, and a
      // socket that refuses this refuses the tree too.
      HostErrors.shared.record(
        .terminal, "cmux events could not be started; focus inside cmux is not followed.")
    }
  }

  private func subscriptionEnded(_ generation: Int) {
    // Only its own. A process ending after the watcher has already opened a
    // newer one used to clear the field regardless, and two seconds later a
    // third subscription joined the second.
    let wasCurrent = lock.withLock { () -> Bool in
      guard subscriptionGeneration == generation else { return false }
      subscription = nil
      return !stopped
    }
    guard wasCurrent, isRunning() else { return }
    schedule(Self.resubscribeDelay) { [weak self] in self?.subscribeIfNeeded() }
  }

  private func look() {
    let alreadyLooking = lock.withLock { () -> Bool in
      defer { lookPending = true }
      return lookPending
    }
    guard !alreadyLooking else { return }
    schedule(Self.coalescing) { [weak self] in self?.lookNow() }
  }

  private func lookNow() {
    lock.withLock { lookPending = false }
    if let terminal = terminals.frontTerminal() {
      report(terminal.ownerTerminal().map { terminals.sessionTerminal(for: $0) })
      if terminal.bundleIdentifier != CmuxTerminal.bundleIdentifier {
        pollAgain()
      }
      return
    }
    // Nothing in front that can be asked. If it is the application the owner
    // was sent to, he is still there and the answer he was given holds: a
    // terminal with no adapter cannot say which tab it shows, and erasing what
    // the press established would leave the session marked as still waiting
    // for him while he sits in it.
    let last = lock.withLock { current }
    if let last, terminals.inFrontOwns(last) { return }
    report(nil)
  }

  private func pollAgain() {
    let alreadyScheduled = lock.withLock { () -> Bool in
      defer { pollPending = true }
      return pollPending
    }
    guard !alreadyScheduled else { return }
    schedule(Self.pollingInterval) { [weak self] in
      guard let self else { return }
      self.lock.withLock { self.pollPending = false }
      // Go through the same coalescing gate as application and cmux events.
      // The next look checks which application is in front before querying it;
      // if it is no longer a terminal, no further poll is scheduled.
      self.look()
    }
  }

  /// The owner pressed a row and the session's window came forward.
  ///
  /// The strongest word there is about where he went: he did not happen to
  /// arrive somewhere, he asked for this session by name. Said here rather than
  /// waited for, because for a terminal with no adapter there is nothing to
  /// wait for — nobody can be asked which tab is in front, and the row went on
  /// calling for him after he had answered it.
  func arrived(at tty: String) {
    report(tty)
  }

  private func report(_ tty: String?) {
    let changed = lock.withLock { () -> Bool in
      guard current != tty else { return false }
      current = tty
      return true
    }
    guard changed else { return }
    Self.log.info("owner terminal \(tty ?? "none", privacy: .public)")
    onChange(tty)
  }

  private static let log = Logger(subsystem: "com.saqlume.Saqlume", category: "terminal")

  /// The environment variable that marks the CLI child as the window's, with
  /// the window's pid as its value. The helper's orphan reaper looks for it.
  static let windowMarker = "SAQLUME_WINDOW_PID"

  /// The real thing: the CLI as a child process, each line of its output a call,
  /// its end a call. Never a shell.
  static func stream(
    _ executable: URL, _ arguments: [String],
    onLine: @escaping () -> Void, onExit: @escaping () -> Void
  ) -> CmuxEventSubscription? {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    // The marker is how the helper knows the child for one of ours once the
    // window is gone: a crashed or `kill -9`ed window leaves it to launchd,
    // and with `--reconnect` it lives on holding a pseudo-terminal. The pid
    // is only for the helper's journal; the parent being launchd is what says
    // the window has left.
    process.environment = [
      "CMUX_QUIET": "1",
      Self.windowMarker: String(ProcessInfo.processInfo.processIdentifier),
    ]
    let output = Pipe()
    // It reads nothing. Inherited, its input was whatever the window's was —
    // often the terminal of the shell that started it — and with
    // `--reconnect` it outlived the window and held that terminal for good.
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let splitter = LineSplitter(onLine: onLine)
    output.fileHandleForReading.readabilityHandler = { handle in
      splitter.feed(handle.availableData)
    }
    process.terminationHandler = { _ in
      let reader = output.fileHandleForReading
      reader.readabilityHandler = nil
      // The end can be heard before the last line, and the reader taken away
      // with it: a child that writes and exits at once lost its line 19 times
      // in 1500 in a plain process, and the runner's marker case lost it
      // (2026-11-26). What it wrote is in the pipe already, so it is read
      // without waiting; a grandchild still holding the pipe is not waited
      // for.
      splitter.feed(Self.drain(reader.fileDescriptor))
      onExit()
    }
    do {
      try process.run()
    } catch {
      output.fileHandleForReading.readabilityHandler = nil
      return nil
    }
    return CmuxEventSubscription(cancel: {
      if process.isRunning { process.terminate() }
    })
  }

  /// What the pipe holds now, read without blocking.
  private static func drain(_ descriptor: Int32) -> Data {
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = read(descriptor, &buffer, buffer.count)
      if count <= 0 { break }
      data.append(contentsOf: buffer[0..<count])
    }
    return data
  }
}

/// Bytes in, one call per complete line out. The reader's chunks do not respect
/// line ends, and half a line is not an event.
private final class LineSplitter {
  private let onLine: () -> Void
  private var buffer = Data()
  private let lock = NSLock()

  init(onLine: @escaping () -> Void) {
    self.onLine = onLine
  }

  func feed(_ data: Data) {
    guard !data.isEmpty else { return }
    let lines = lock.withLock { () -> Int in
      buffer.append(data)
      var count = 0
      while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
        buffer.removeSubrange(buffer.startIndex...newline)
        count += 1
      }
      return count
    }
    for _ in 0..<lines { onLine() }
  }
}

/// A banner press, remembered for the moment Saqlume itself comes forward.
///
/// A click on a banner activates the application the banner is from, and the
/// press hands that activation on to the terminal at the same time. Usually the
/// handover wins. On 2026-10-14 at 17:13:52 it lost: Saqlume finished becoming
/// active 0.16 seconds after cmux was asked forward and stayed in front of it,
/// the tab had switched behind it, and the watcher rightly found no terminal in
/// front — so the row was never marked as the one he was in. Once Saqlume is the
/// active application the handover is its to give, so the press is asked again.
struct BannerHandover {
  /// How long after the press an activation is still the press's own. The one
  /// measured came 0.16 seconds after it.
  static let window: TimeInterval = 2

  private var pending: (tty: String, at: Date)?

  mutating func pressed(tty: String, at time: Date) {
    pending = (tty, time)
  }

  /// The tty to ask for again, once, if this activation came of the press.
  mutating func becameActive(at time: Date) -> String? {
    defer { pending = nil }
    guard let pending, time.timeIntervalSince(pending.at) <= Self.window else { return nil }
    return pending.tty
  }
}
