import Foundation

/// Reads a project's `.saqlume/tracker/` folder into a `TrackerIndex`. Folders that are
/// not tasks or epics, and stray files, are ignored; symbolic links are
/// aliases left by a rename, never tasks.
enum TrackerScan {
    /// The highest number given out: the next task or epic gets the one
    /// after it, and nothing else gives a number.
    static let lastNumberFile = ".last-number"
    /// The file of a release's folder; the folder holds no tasks.
    static let releaseFile = "release.md"

    /// Whether the project has a tracker, `.saqlume/tracker`, without reading
    /// it. Both are folders of its own: a link by either name is none.
    static func exists(project: String) -> Bool {
        SaqlumeFolder.isThere(project) && SaqlumeFolder.isFolder(SaqlumeFolder.tracker(project))
    }

    /// Whether the project has a `.saqlume`, with a tracker or without:
    /// where its routines are looked for (task 616).
    static func hasHome(project: String) -> Bool { SaqlumeFolder.isThere(project) }

    /// Whether the project's folder is there at all: one on a disk taken
    /// away is not, and its tracker is away with it, not removed (the third
    /// review of task 182, finding 2).
    static func projectIsThere(_ project: String, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: project, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Whether the tracker of [project] has a folder of item [number], read
    /// or not: one whose file cannot be read now is not removed.
    static func holds(_ number: Int, project: String, fileManager: FileManager = .default) -> Bool {
        var state = State()
        let root = SaqlumeFolder.tracker(project)
        for entry in children(of: root, relative: "", fileManager: fileManager, state: &state) {
            if entry.name.number == number { return true }
            let inner = children(of: entry.path, relative: entry.relative, fileManager: fileManager, state: &state)
            if inner.contains(where: { $0.name.number == number }) { return true }
        }
        return false
    }

    /// The top folders a scan before task 426 read as routines: no
    /// `epic.md`, no release's file, no `task.md`, and `routine.md` or its
    /// name before task 393, `periodic.md` — in the order the scan of items
    /// tells them apart. Their numbers, ascending, with the folders relative
    /// to `.saqlume/tracker/`.
    static func formerRoutineFolders(
        project: String, fileManager: FileManager = .default
    ) -> [(number: Int, folder: String)] {
        let root = SaqlumeFolder.tracker(project)
        var state = State()
        var found: [(number: Int, folder: String)] = []
        for entry in children(of: root, relative: "", fileManager: fileManager, state: &state) {
            func has(_ name: String) -> Bool {
                fileManager.fileExists(atPath: (entry.path as NSString).appendingPathComponent(name))
            }
            guard !has("epic.md"), !has(releaseFile), !has("task.md"),
                has(RoutineFormat.file) || has(RoutineFormat.formerFile)
            else { continue }
            found.append((entry.name.number, entry.relative))
        }
        return found.sorted { $0.number != $1.number ? $0.number < $1.number : $0.folder < $1.folder }
    }

    static func scan(project: String, fileManager: FileManager = .default) -> TrackerIndex {
        let root = SaqlumeFolder.tracker(project)
        guard exists(project: project) else {
            var index = TrackerIndex(
                project: project, exists: false, items: [], aliases: [:], highestNumber: 0,
                lastNumber: nil, notes: nil)
            index.hasBareHome = hasHome(project: project)
            if index.hasBareHome { index.routines = RoutineScan.scan(project: project, fileManager: fileManager) }
            return index
        }

        let notesPath = (root as NSString).appendingPathComponent("notes.md")
        var state = State()
        var rows: [Row] = []
        for entry in children(of: root, relative: "", fileManager: fileManager, state: &state) {
            // Every numbered folder is walked, an item or not: a number below it
            // must never be handed out again.
            let inner = children(
                of: entry.path, relative: entry.relative, fileManager: fileManager, state: &state)
            for deeper in inner {
                var scratch = State()
                _ = children(
                    of: deeper.path, relative: deeper.relative, fileManager: fileManager,
                    state: &scratch)
                state.highest = max(state.highest, scratch.highest)
            }
            let epicFile = (entry.path as NSString).appendingPathComponent("epic.md")
            let isEpic = fileManager.fileExists(atPath: epicFile)
            let isRelease = !isEpic
                && fileManager.fileExists(
                    atPath: (entry.path as NSString).appendingPathComponent(releaseFile))
            // A routine of a number, before task 426, is no item here: the
            // desk moves it to `routines/` (`formerRoutineFolders`), and its
            // folder's number still counts for the highest.
            let kind: TrackerItemKind = isEpic ? .epic : isRelease ? .release : .task
            guard
                var row = makeRow(
                    entry, file: kind.file, isEpic: isEpic, isRelease: isRelease, epic: nil,
                    fileManager: fileManager)
            else { continue }
            if isEpic {
                row.children = inner.compactMap {
                    makeRow(
                        $0, file: "task.md", isEpic: false, epic: entry.name.number,
                        fileManager: fileManager)
                }.sorted(by: before)
            }
            rows.append(row)
        }
        rows.sort(by: before)
        let lastNumber = readLastNumber(root, fileManager)
        if let lastNumber { state.highest = max(state.highest, lastNumber) }

        var flat: [TrackerItem] = []
        var contents: [String: [String]] = [:]
        for row in rows {
            flat.append(row.item)
            flat += row.children.map(\.item)
            for one in [row] + row.children { contents[one.item.folder] = one.names }
        }
        var counts: [Int: Int] = [:]
        for item in flat { counts[item.number, default: 0] += 1 }
        let items = flat.map { item in
            counts[item.number, default: 1] > 1 ? item.marked(duplicate: true) : item
        }
        var index = TrackerIndex(
            project: project, exists: true, items: items, aliases: state.aliases,
            highestNumber: state.highest, lastNumber: lastNumber,
            notes: isRegularFile(notesPath, fileManager) ? notesPath : nil,
            contents: contents, workflowFile: fingerprint(of: root + "/workflow.md"),
            typesFiles: folderFingerprint(of: root + "/" + typesFolder))
        index.routines = RoutineScan.scan(project: project, fileManager: fileManager)
        return index
    }

    /// The project's folder of its own task types (task 424).
    static let typesFolder = "types"

    /// The size, modification time (nanoseconds) and inode of every entry
    /// of the folder at [path], by its name, as `lstat` sees it: the files
    /// of types and their icons, which the source reads without following a
    /// link (`TrackerWorkflowSource.readTypes`). A folder that is a link is
    /// one entry under the empty name; nil when there is no folder (task
    /// 424, step 7a).
    static func folderFingerprint(of path: String) -> [String: [Int64]]? {
        func stamp(_ path: String) -> [Int64]? {
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            let nanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
            return [Int64(info.st_size), nanoseconds, Int64(bitPattern: UInt64(info.st_ino))]
        }
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        guard info.st_mode & S_IFMT == S_IFDIR else { return stamp(path).map { ["": $0] } }
        var found: [String: [Int64]] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
            if let one = stamp((path as NSString).appendingPathComponent(name)) { found[name] = one }
        }
        return found
    }

    /// The size, modification time (nanoseconds) and inode of the file
    /// `path` leads to; nil when there is none. A link is followed, as the
    /// workflow source reads it (`TrackerWorkflowSource`): an edit of the
    /// file it leads to is a change of the index.
    private static func fingerprint(of path: String) -> [Int64]? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let nanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000
            + Int64(info.st_mtimespec.tv_nsec)
        return [Int64(info.st_size), nanoseconds, Int64(bitPattern: UInt64(info.st_ino))]
    }

    /// `.last-number` as a number, zero included; nil when it is missing,
    /// not a regular file, or not a number.
    static func readLastNumber(_ root: String, _ fileManager: FileManager = .default) -> Int? {
        let path = (root as NSString).appendingPathComponent(lastNumberFile)
        guard isRegularFile(path, fileManager),
            let text = try? String(contentsOfFile: path, encoding: .utf8)
        else { return nil }
        return parseLastNumber(text)
    }

    /// The text of `.last-number` as a number: digits, then whitespace.
    static func parseLastNumber(_ text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    private static func isRegularFile(_ path: String, _ fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
            == .typeRegular
    }

    // MARK: Walking

    private struct State {
        var aliases: [String: String] = [:]
        var highest = 0
    }

    private struct Entry {
        let name: TrackerFolderName
        let relative: String
        let path: String
    }

    private struct Row {
        var item: TrackerItem
        var children: [Row] = []
        /// What its folder holds, sorted.
        var names: [String] = []
    }

    private static func before(_ a: Row, _ b: Row) -> Bool {
        if a.item.order != b.item.order { return a.item.order < b.item.order }
        if a.item.number != b.item.number { return a.item.number < b.item.number }
        return a.item.folder < b.item.folder
    }

    /// The directories of a folder that are named like tasks, in no order.
    /// Links go to `state` and nowhere else; every such directory and link
    /// counts for the highest number, and no file does: a dated design put
    /// into a task's folder, `2026-11-30-explorer-2-design.md`, gave the
    /// next task 2027 where 27 was due (the owner, 2026-11-30).
    private static func children(
        of directory: String, relative: String, fileManager: FileManager, state: inout State
    ) -> [Entry] {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory)) ?? []
        var found: [Entry] = []
        for name in names {
            guard let folder = TrackerFolderName(name) else { continue }
            let path = (directory as NSString).appendingPathComponent(name)
            let rel = relative.isEmpty ? name : relative + "/" + name
            let type = (try? fileManager.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
            guard type == .typeSymbolicLink || type == .typeDirectory else { continue }
            if type == .typeDirectory, readsAsADate(name), !holdsAnItem(path, fileManager) {
                continue
            }
            state.highest = max(state.highest, folder.number)
            if type == .typeSymbolicLink {
                if let target = try? fileManager.destinationOfSymbolicLink(atPath: path) {
                    state.aliases[rel] = aliasTarget(target, relative: relative)
                }
            } else if type == .typeDirectory {
                found.append(Entry(name: folder, relative: rel, path: path))
            }
        }
        return found
    }

    /// Whether a name begins with a date, `2026-11-30-shots`: such a folder
    /// is a day's shots or report kept with a task, and it gave the next
    /// task 2027 as a dated file did. One that holds a task or an epic is
    /// still that item, whatever its slug reads.
    private static func readsAsADate(_ name: String) -> Bool {
        let parts = name.split(separator: "-", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
            parts[0...2].allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
            let month = Int(parts[1]), let day = Int(parts[2])
        else { return false }
        return (1...12).contains(month) && (1...31).contains(day)
    }

    private static func holdsAnItem(_ path: String, _ fileManager: FileManager) -> Bool {
        TrackerItemKind.files.contains {
            fileManager.fileExists(atPath: (path as NSString).appendingPathComponent($0))
        }
    }

    /// The link's target as a path relative to `.saqlume/tracker/`; an absolute target
    /// is kept as it is.
    private static func aliasTarget(_ target: String, relative: String) -> String {
        var text = target
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasPrefix("/") { return text }
        var path = relative.isEmpty ? [] : relative.split(separator: "/").map(String.init)
        for piece in text.split(separator: "/").map(String.init) {
            if piece == "." { continue }
            if piece == ".." {
                if !path.isEmpty { path.removeLast() }
            } else {
                path.append(piece)
            }
        }
        return path.joined(separator: "/")
    }

    // MARK: Items

    private static func makeRow(
        _ entry: Entry, file: String, isEpic: Bool, isRelease: Bool = false,
        epic: Int?, fileManager: FileManager
    ) -> Row? {
        makeRow(
            path: entry.path, relative: entry.relative, number: entry.name.number,
            fallbackTitle: slugTitle(entry.name), file: file, isEpic: isEpic, isRelease: isRelease,
            routine: nil, epic: epic, fileManager: fileManager)
    }

    /// The item of a routine's folder `routines/<key>` (task 426): the
    /// carrier of its feed, files and header, with no number — its `number`
    /// is 0 and its `routineKey` the key. Nil when it has no `routine.md`.
    static func routineItem(key: RoutineKey, project: String, fileManager: FileManager = .default) -> TrackerItem? {
        let relative = RoutineScan.folder(of: key)
        return makeRow(
            path: SaqlumeFolder.path(of: relative, in: project), relative: relative, number: 0,
            fallbackTitle: key.value, file: RoutineFormat.file, isEpic: false, routine: key, epic: nil,
            fileManager: fileManager)?.item
    }

    private static func makeRow(
        path folderPath: String, relative: String, number: Int, fallbackTitle: String, file: String,
        isEpic: Bool, isRelease: Bool = false, routine routineKey: RoutineKey?, epic: Int?,
        fileManager: FileManager
    ) -> Row? {
        let isRoutine = routineKey != nil
        let filePath = (folderPath as NSString).appendingPathComponent(file)
        guard fileManager.fileExists(atPath: filePath) else { return nil }
        // A link is not read: its target may lie outside `.saqlume/tracker/`, and the
        // title would show what is there.
        var info = stat()
        let isRegular = lstat(filePath, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
        let text = isRegular ? (try? String(contentsOfFile: filePath, encoding: .utf8)) ?? "" : ""
        let doc = TrackerFormat.parse(text)
        let names = ((try? fileManager.contentsOfDirectory(atPath: folderPath)) ?? [])
            .filter { isTaskEntry($0, in: folderPath) }.sorted()
        let images = names.filter(isImageName).count
        // Neither an epic, a release nor a periodic task has a task's
        // status, tags, type, release or wait.
        let other = isEpic || isRelease || isRoutine
        var item = TrackerItem(
            number: number, folder: relative, isEpic: isEpic, isRelease: isRelease, isRoutine: isRoutine,
            routine: isRoutine ? TrackerItemRoutine(doc) : nil,
            epic: epic, title: doc.title ?? fallbackTitle,
            status: other ? nil : doc.status,
            order: doc.order ?? number * 1024, created: doc.created, closed: doc.closed,
            entries: doc.entries.count - doc.typed.count, images: images, headerBroken: doc.headerBroken,
            duplicate: false, session: doc.session, mode: doc.mode,
            tags: other ? [] : doc.tags, type: other ? nil : doc.taskType,
            stage: isRoutine ? nil : doc.stage, entered: isRoutine ? [] : doc.entered,
            skipped: isRoutine ? [] : doc.skipped, accepted: isRoutine ? nil : doc.accepted,
            heard: isRoutine ? nil : doc.heard, atGate: isRoutine ? nil : doc.atGate,
            marked: !isRoutine && doc.workflowMark, waitSince: isRoutine ? nil : doc.waitSince,
            release: other ? nil : doc.releases.first, next: isRelease && doc.next,
            foundIn: other ? nil : doc.foundIn,
            waits: !other && doc.status == .waiting ? doc.waits : [],
            woke: other ? nil : doc.woke,
            // A periodic task's are its edits alone (task 334).
            offers: isRelease ? nil : TrackerItemOffer.list(doc.offers))
        item.stamp = stamp(text: text, folder: folderPath, names: names)
        item.routineKey = routineKey
        if !other, !doc.alsoIn.isEmpty { item.alsoIn = doc.alsoIn }
        // An epic has fields of its own (task 492).
        if !other || isEpic { item.fields = doc.fields }
        if !other {
            item.limits = TrackerItemLimits(doc)
            item.resumedWait = TrackerDesk.resumedWait(doc)
        }
        item.routineOrigin = other ? nil : doc.routineOrigin
        item.reviewRun = other ? nil : doc.liveReviewRun
        item.heldBy = doc.heldBy
        item.heldBefore = doc.heldBefore
        item.closeOrder = doc.closeOrder
        item.sessionProcess = doc.sessionProcess
        item.heardProcess = doc.heardProcess
        if let advice = doc.advice, doc.waitSince != nil {
            item.advice = advice.choice.rawValue
            item.adviceReason = advice.reason
        }
        if !other, names.contains(TrackerLineComments.file),
           let comments = try? TrackerLineComments.read(in: folderPath)?.comments {
            let open = comments.filter { !$0.closed }.count
            item.openComments = open == 0 ? nil : open
        }
        return Row(item: item, names: names)
    }

    /// An item's stamp (`TrackerItem.stamp`): a hash of the text of its
    /// file as the scan read it ([text], empty for none or a link, which is
    /// not read), and one of the names in its folder ([names], already
    /// without the hidden ones and an atomic write's own), each with its
    /// kind: a file, a folder or something else, as the answer about the
    /// item lists only its files (codex's review of task 159's backlog,
    /// finding 7). Of the text, not its time: an edit that puts the time
    /// back is still an edit, and a touch that changes nothing is none.
    /// FNV-1a, not `Hasher`: the same folder gives the same stamp in every
    /// helper, so a restart reads no tab again.
    static func stamp(text: String, folder: String, names: [String]) -> String {
        var hash = Fnv()
        hash.add(text.utf8)
        let file = hash.value
        hash = Fnv()
        for name in names {
            var info = stat()
            let path = (folder as NSString).appendingPathComponent(name)
            let kind: UInt8 =
                switch lstat(path, &info) == 0 ? info.st_mode & S_IFMT : 0 {
                case S_IFREG: 0x66  // f
                case S_IFDIR: 0x64  // d
                default: 0x6f  // o
                }
            hash.add(name.utf8)
            hash.add([0, kind, 0])
        }
        return "\(String(file, radix: 16))-\(String(hash.value, radix: 16))"
    }

    /// FNV-1a, 64 bits.
    private struct Fnv {
        private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

        mutating func add<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 {
            for byte in bytes {
                value ^= UInt64(byte)
                value = value &* 0x0000_0100_0000_01b3
            }
        }
    }

    private static func slugTitle(_ name: TrackerFolderName) -> String {
        guard let slug = name.slug else { return "#\(name.number)" }
        let title = slug.replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? "#\(name.number)" : title
    }

    /// Whether a name in an item's folder is a file of the item's, as the
    /// scan and the window list them. Not a hidden one: the Finder's
    /// `.DS_Store` is no change of the task's. Nor the file Foundation's
    /// atomic write puts beside one (`task.md.sb-dbecb6a4-02CwLa`) and
    /// renames over it a moment later: a scan in that moment would bring a
    /// new revision with the old title, and the window a file that is gone
    /// (`2026-12-06-flaky-outside-edit-report.md`). The history leaves it
    /// out too (`TrackerHistory.isAtomicWriteName`).
    static func isTaskFileName(_ name: String) -> Bool {
        !name.hasPrefix(".") && !TrackerHistory.isAtomicWriteName(name)
    }

    /// As `isTaskFileName`, for an entry of `folder`: a folder by an atomic
    /// write's shape is the task's, as the history keeps it (codex review
    /// 2026-12-06, round 2, aside). Only a name of that shape is looked at.
    static func isTaskEntry(_ name: String, in folder: String) -> Bool {
        if isTaskFileName(name) { return true }
        guard !name.hasPrefix(".") else { return false }
        var info = stat()
        return lstat((folder as NSString).appendingPathComponent(name), &info) == 0
            && info.st_mode & S_IFMT == S_IFDIR
    }

    /// The extensions of feed images (`PictureFile.extensions`).
    static let imageExtensions = PictureFile.extensions

    /// `img-<n>.<ext>` with `ext` one of `imageExtensions`.
    static func isImageName(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasPrefix("img-") else { return false }
        let rest = lower.dropFirst(4)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let tail = rest.dropFirst(digits.count)
        guard !digits.isEmpty, tail.first == "." else { return false }
        return imageExtensions.contains(String(tail.dropFirst()))
    }
}

extension TrackerItem {
    /// The item with [duplicate] set and the rest as it is, the fields
    /// set after the scan made it too: a twin's counts of its stage's
    /// limits were lost here before task 182.
    fileprivate func marked(duplicate: Bool) -> TrackerItem {
        var item = TrackerItem(
            number: number, folder: folder, isEpic: isEpic, isRelease: isRelease,
            isRoutine: isRoutine, routine: routine, epic: epic,
            title: title,
            status: status, order: order, created: created, closed: closed, entries: entries,
            images: images, headerBroken: headerBroken, duplicate: duplicate, session: session, mode: mode,
            tags: tags, type: type, stage: stage, entered: entered, skipped: skipped, accepted: accepted,
            heard: heard, atGate: atGate, marked: marked, waitSince: waitSince, release: release, next: next,
            foundIn: foundIn, waits: waits, woke: woke, offers: offers, stamp: stamp)
        item.limits = limits
        item.routineOrigin = routineOrigin
        item.routineKey = routineKey
        item.alsoIn = alsoIn
        item.heldBy = heldBy
        item.heldBefore = heldBefore
        item.closeOrder = closeOrder
        item.sessionProcess = sessionProcess
        item.heardProcess = heardProcess
        item.advice = advice
        item.adviceReason = adviceReason
        item.openComments = openComments
        return item
    }
}
