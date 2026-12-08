import AppKit
import ScreenCaptureKit

/// A window of the screen as the window server lists it, with only what
/// choosing one needs.
struct ScreenWindow: Equatable {
  let id: UInt32
  /// 0 for an app's ordinary windows; menus, the Dock and panels above the
  /// windows sit higher.
  let layer: Int
  /// The app's name, as the menu bar shows it.
  let owner: String
  let bundleID: String?
  /// What the title bar says. The window server tells it only to an app the
  /// owner let record the screen.
  let title: String?
  let onScreen: Bool
}

/// The window an agent asked for, as the plaque names it to the owner and as
/// the picture is then taken of it.
struct ScreenCaptureWindow: Equatable {
  let id: UInt32
  let app: String
  let title: String?
}

enum ScreenCaptureFailure: Error, Equatable {
  /// Saqlume may not record the screen. The owner grants it in System
  /// Settings, and the app has to start again before the grant is seen.
  case recordingNeeded
  case failed(String)
}

/// Pictures for an agent of the owner's: the main display, or one window of
/// any app, through ScreenCaptureKit. See
/// `docs/records/2026-10-20-screen-capture-design.md`.
///
/// Until 2026-10-20 an agent could only see Saqlume's own window, drawn by
/// Flutter, and an agent asked for a screenshot took it through cmux, which
/// records the screen with no plaque at all. The owner's word that day:
/// pictures of the screen, on his plaque.
enum ScreenCapture {
  /// The topmost of the ordinary windows on the screen whose app is [app] —
  /// its name or its bundle identifier, case aside — and whose title has
  /// [title] in it, when one is given. [windows] come front to back.
  static func choose(_ windows: [ScreenWindow], app: String, title: String?) -> ScreenWindow? {
    let app = app.lowercased()
    let part = title?.lowercased()
    return windows.first { window in
      window.layer == 0 && window.onScreen
        && (window.owner.lowercased() == app || window.bundleID?.lowercased() == app)
        && (part.map { window.title?.lowercased().contains($0) == true } ?? true)
    }
  }

  /// Whether Saqlume may record the screen; asks the system once when it may
  /// not. macOS shows its question the first time an app asks and never
  /// again, so asking on every refused call costs nothing.
  private static func mayRecord() -> Bool {
    if CGPreflightScreenCaptureAccess() { return true }
    CGRequestScreenCaptureAccess()
    return false
  }

  /// Where the owner gives the right: **Privacy & Security → Screen & System
  /// Audio Recording**.
  static let recordingSettings = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

  /// Asks for the right, which puts Saqlume in the pane's list, and opens the
  /// pane: macOS asks no question of its own for this right, and an app that
  /// was refused once is never asked again. The switch there is the owner's.
  static func askForRecording() {
    CGRequestScreenCaptureAccess()
    NSWorkspace.shared.open(recordingSettings)
  }

  /// The windows on the screen, front to back.
  private static func windowsOnScreen() -> [ScreenWindow] {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
    else { return [] }
    return list.compactMap { info in
      guard let id = info[kCGWindowNumber as String] as? UInt32,
        let owner = info[kCGWindowOwnerName as String] as? String
      else { return nil }
      let pid = info[kCGWindowOwnerPID as String] as? pid_t
      return ScreenWindow(
        id: id,
        layer: info[kCGWindowLayer as String] as? Int ?? 0,
        owner: owner,
        bundleID: pid.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier },
        title: (info[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 },
        onScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? true)
    }
  }

  static func findWindow(
    app: String, title: String?,
    done: @escaping (Result<ScreenCaptureWindow?, ScreenCaptureFailure>) -> Void
  ) {
    guard mayRecord() else { return done(.failure(.recordingNeeded)) }
    let found = choose(windowsOnScreen(), app: app, title: title)
    done(.success(found.map { ScreenCaptureWindow(id: $0.id, app: $0.owner, title: $0.title) }))
  }

  /// A PNG of the window numbered [window], or of the main display when
  /// there is none, at [scale] pixels a point. [excluded] are Saqlume's own
  /// windows the picture must not show: the plaque in the corner of the
  /// screen. Answered on the main queue.
  static func png(
    window: UInt32?, scale: Int, excluded: [Int],
    done: @escaping (Result<Data, ScreenCaptureFailure>) -> Void
  ) {
    let answer: (Result<Data, ScreenCaptureFailure>) -> Void = { result in
      DispatchQueue.main.async { done(result) }
    }
    guard mayRecord() else { return answer(.failure(.recordingNeeded)) }
    guard #available(macOS 14.0, *) else {
      return answer(.failure(.failed("pictures need macOS 14")))
    }
    Task {
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: true)
        let filter: SCContentFilter
        let size: CGSize
        if let window {
          // The very window the plaque named. One that has gone since is a
          // failure, never another window of the same app.
          guard let shown = content.windows.first(where: { $0.windowID == window }) else {
            return answer(.failure(.failed("the window has gone")))
          }
          filter = SCContentFilter(desktopIndependentWindow: shown)
          size = shown.frame.size
        } else {
          guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
          else { return answer(.failure(.failed("no main display"))) }
          let hidden = content.windows.filter { excluded.contains(Int($0.windowID)) }
          filter = SCContentFilter(display: display, excludingWindows: hidden)
          size = CGSize(width: display.width, height: display.height)
        }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width) * scale
        configuration.height = Int(size.height) * scale
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: configuration)
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { return answer(.failure(.failed("no PNG of the picture"))) }
        answer(.success(png))
      } catch {
        answer(.failure(.failed("\(error.localizedDescription)")))
      }
    }
  }
}
