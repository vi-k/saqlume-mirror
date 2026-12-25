import FlutterMacOS
import Foundation
import os

/// The errors of the Mac's side of the window, in the system's journal and in
/// the window's own, the one the owner sends from «Help → Save Log…» (task
/// 511).
///
/// What goes to the window's journal can be read by anyone the owner sends it
/// to, so a line of it is only what this code wrote: a message fixed when it
/// was compiled, the fields named in `Field` and, of the system's error, its
/// domain and number. The words of an error name files and folders, and stay in
/// the system's journal.
///
/// The window may not listen yet, or its engine may be gone: an error waits
/// here until the window has answered that it wrote it, and is told again with
/// the next error, as the window first asks this side anything (`deliver`) and
/// as the journal is about to be saved.
final class HostErrors {
  enum Category: String {
    case nativeControl = "native_control"
    case terminal
  }

  /// What a line may name beside its message, none of it the owner's words.
  enum Field: String {
    /// The bundle identifier of an application.
    case app
    /// The method of a channel, or the code its answer failed with.
    case method, code
  }

  /// Hands one line to the window; the answer is whether it was written.
  typealias Send = (_ line: [String: String], _ written: @escaping (Bool) -> Void) -> Void

  static let shared = HostErrors()

  /// The channel of the window's journal, `ErrorLog.channel`.
  static let channel = "saqlume/log"

  /// How many lines wait at most; the oldest are kept, for the first error is
  /// the one that explains the rest.
  static let mostWaiting = 100

  var send: Send?

  private struct Waiting {
    let number: Int
    let line: [String: String]
    var told = false
  }

  private var waiting: [Waiting] = []
  private var count = 0
  private let now: () -> Date

  init(now: @escaping () -> Date = Date.init) {
    self.now = now
  }

  /// Writes an error down, from any queue. `detail` goes to the system's
  /// journal alone, as the words of `error` do.
  func record(
    _ category: Category, _ message: StaticString, error: Error? = nil, fields: [Field: String] = [:],
    detail: String? = nil
  ) {
    let said = [
      "\(message)", fields.map { "\($0.key.rawValue): \($0.value)" }.sorted().joined(separator: ", "),
      detail ?? "", error?.localizedDescription ?? "",
    ].filter { !$0.isEmpty }.joined(separator: " | ")
    Logger(subsystem: "com.saqlume.Saqlume", category: category.rawValue)
      .error("\(said, privacy: .public)")

    var line = [
      "at": ISO8601DateFormatter().string(from: now()), "category": category.rawValue,
      "message": "\(message)",
    ]
    for (field, value) in fields { line[field.rawValue] = value }
    if let error { line["error"] = Self.numbers(of: error) }
    if Thread.isMainThread {
      take(line)
    } else {
      DispatchQueue.main.async { self.take(line) }
    }
  }

  /// Tells the window every line it has not written yet.
  func deliver() {
    guard let send else { return }
    let due = waiting.filter { !$0.told }
    for index in waiting.indices { waiting[index].told = true }
    // Off the list, for an answer that comes at once takes a line away.
    for (number, line) in due.map({ ($0.number, $0.line) }) {
      send(line) { [weak self] written in
        guard let self, let place = waiting.firstIndex(where: { $0.number == number }) else { return }
        if written {
          waiting.remove(at: place)
        } else {
          waiting[place].told = false
        }
      }
    }
  }

  private func take(_ line: [String: String]) {
    if waiting.count < Self.mostWaiting {
      count += 1
      waiting.append(Waiting(number: count, line: line))
    }
    deliver()
  }

  /// `NSCocoaErrorDomain 513 < NSPOSIXErrorDomain 13`: the error and the one
  /// under it, by domain and number alone.
  static func numbers(of error: Error) -> String {
    var said: [String] = []
    var next: NSError? = error as NSError
    while let error = next, said.count < 4 {
      said.append("\(error.domain) \(error.code)")
      next = error.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return said.joined(separator: " < ")
  }

  /// The lines over the window's channel, whose engine `messenger` answers
  /// with, or nothing while there is none.
  static func overChannel(_ messenger: @escaping () -> FlutterBinaryMessenger?) -> Send {
    { line, written in
      guard let messenger = messenger() else { return written(false) }
      FlutterMethodChannel(name: channel, binaryMessenger: messenger)
        .invokeMethod("hostError", arguments: line) { answer in written(answer as? Bool == true) }
    }
  }
}
