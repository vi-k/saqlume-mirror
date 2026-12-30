import Foundation

/// Reads a project's routines from `.saqlume/routines/<key>/routine.md`
/// (task 426). A folder whose name is no key, or that has no
/// `routine.md`, is no routine; links are no routines either.
enum RoutineScan {
    /// The folder of routines in `.saqlume/`.
    static let folderName = "routines"

    /// The folder of routine [key], as the desk calls it.
    static func folder(of key: RoutineKey) -> String { folderName + "/" + key.value }

    static func scan(project: String, fileManager: FileManager = .default) -> RoutineIndex {
        let base = SaqlumeFolder.path(of: folderName, in: project)
        var index = RoutineIndex()
        for name in (try? fileManager.contentsOfDirectory(atPath: base)) ?? [] {
            guard let key = RoutineKey(name) else { continue }
            var info = stat()
            let path = (base as NSString).appendingPathComponent(name)
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  let item = TrackerScan.routineItem(key: key, project: project, fileManager: fileManager)
            else { continue }
            index.live[key] = item
            index.contents[item.folder] = ((try? fileManager.contentsOfDirectory(atPath: path)) ?? [])
                .filter { TrackerScan.isTaskEntry($0, in: path) }.sorted()
        }
        return index
    }
}

extension RoutineScan {
    /// Whether routine [key]'s folder is there, read or not: a folder whose
    /// file does not read now is not a routine removed.
    static func holds(_ key: RoutineKey, project: String, fileManager: FileManager = .default) -> Bool {
        var info = stat()
        let path = SaqlumeFolder.path(of: folder(of: key), in: project)
        return lstat(path, &info) == 0
    }
}
