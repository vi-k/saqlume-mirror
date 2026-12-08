import Darwin
import Foundation

/// One copy of the app at a time, held by a lock on a file.
///
/// A second copy started while one is running shows the first one's window and
/// leaves. The owner asked for it on 2026-10-19, after a build from a
/// neighbouring session's worktree came up beside theirs: it opened a console
/// of the same conversation later than theirs, the helper gave the
/// conversation to the later viewer, and the owner's own row turned into
/// someone else's terminal, hatched, whose press raised the other window.
///
/// A lock rather than the list of running applications. The lock is the
/// kernel's: two copies started together cannot both take it, and a copy that
/// is killed lets go of it without writing anything. The test host never asks
/// for it, so `scripts/check.sh` runs beside the owner's app, and the owner's
/// app starts while a run is under way.
///
/// The file is in the per-user temporary folder, not in Application Support:
/// that folder is the helper's, and the app creates nothing there.
final class SingleInstance {
  /// What the claim found.
  enum Claim {
    /// The lock is this process's until `release()`.
    case taken(SingleInstance)
    /// Another process holds it; its PID, when the file says it.
    case heldBy(pid_t?)
    /// The file could not be opened. The app runs without the lock rather
    /// than not at all.
    case unavailable
  }

  static let defaultURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("com.saqlume.Saqlume.app.lock")

  private var descriptor: Int32

  private init(descriptor: Int32) {
    self.descriptor = descriptor
  }

  deinit { release() }

  /// Takes the lock, trying `attempts` times `pause` apart before giving up
  /// to the holder. The pause is for a restart: a copy sent `SIGTERM` lets go
  /// only when it has exited, a moment after the command that stopped it
  /// returned.
  static func claim(
    at url: URL = defaultURL,
    attempts: Int = 5,
    pause: useconds_t = 100_000,
    pid: pid_t = getpid()
  ) -> Claim {
    let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { return .unavailable }
    for attempt in 1...max(attempts, 1) {
      if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
        let line = Array("\(pid)\n".utf8)
        _ = ftruncate(descriptor, 0)
        _ = pwrite(descriptor, line, line.count, 0)
        return .taken(SingleInstance(descriptor: descriptor))
      }
      guard errno == EWOULDBLOCK else {
        close(descriptor)
        return .unavailable
      }
      if attempt < attempts { usleep(pause) }
    }
    let holder = readPID(descriptor)
    close(descriptor)
    return .heldBy(holder)
  }

  /// Lets the next copy start. Called as the quit begins rather than at the
  /// very end: a quit waits up to three seconds for the consoles, and a launch
  /// in those seconds would otherwise give way to a copy that is leaving.
  func release() {
    guard descriptor >= 0 else { return }
    flock(descriptor, LOCK_UN)
    close(descriptor)
    descriptor = -1
  }

  private static func readPID(_ descriptor: Int32) -> pid_t? {
    var buffer = [UInt8](repeating: 0, count: 32)
    let count = pread(descriptor, &buffer, buffer.count, 0)
    guard count > 0 else { return nil }
    let text = String(decoding: buffer[0..<count], as: UTF8.self)
    return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
  }
}
