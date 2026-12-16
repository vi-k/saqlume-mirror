import Foundation
#if canImport(MachO)
import MachO
#endif

/// When the executable of the running process was built, or nil when it cannot
/// be read.
///
/// Read off the file rather than stamped in at build time, for the same reason
/// the panel reads its own (`lib/app/build_stamp.dart`): a stamp that is only
/// right when the right script was used lies exactly when it is needed.
///
/// **Not through `Bundle.main`.** The helper lives in `Contents/MacOS` of the
/// application's bundle, so its main bundle is the *application's* and
/// `executableURL` names the application's binary rather than this one. That is
/// the whole question here — which helper is running, not which one is on disk —
/// so the answer has to come from the process that is asking.
func runningExecutableBuildMoment(
    fileManager: FileManager = .default
) -> Date? {
    guard let path = runningExecutablePath() else { return nil }
    let attributes = try? fileManager.attributesOfItem(atPath: path)
    return attributes?[.modificationDate] as? Date
}

/// The path of the executable this process is running.
///
/// `_NSGetExecutablePath` is asked for the size first: it answers with the
/// buffer it needs when the one it was given is too small, and the length is not
/// bounded by anything worth guessing.
private func runningExecutablePath() -> String? {
    var size = UInt32(0)
    _ = _NSGetExecutablePath(nil, &size)
    guard size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
    return String(cString: buffer)
}
