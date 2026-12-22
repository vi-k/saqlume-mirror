#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// The window's «New type…» and «Sign and colour…» (task 424, step 8 of
// `docs/records/2026-12-21-types-in-own-files-plan.md`; «Как заводится новый
// тип» of `docs/records/2026-12-19-types-in-own-files-design.md`): the
// project's files of types written through its desk, one commit of its
// tracker each.

extension LiveHelperDaemon {
    /// «New type…»: the project's `.tracker/types/<key>.md`, [key] the slug
    /// of [name] as a task's folder takes it, from nothing (a stage, a
    /// gate) or over [base], an applying type of the project; the key last
    /// in the list of the project's `workflow.md`, made as an addition with
    /// the whole list that applies when the project has none, so that the
    /// types it had stay in its choice. [icon], a file picked anywhere,
    /// goes in beside it as `<key>.<svg|png>` once it passes the check of
    /// an icon, and [sign] is then not read. A key the project has a type
    /// of, by any file, or a file of in its folder of types, is refused;
    /// so is a change after which a type that applied would not, or would
    /// go by other stages, or leave the choice, or after which the new type
    /// would not be in it. Answers the key and where the file is.
    func newTrackerType(
        _ main: String, name raw: String, base: TrackerTypeKey?, sign: String?, colour: String?, icon: String?,
        source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) async throws -> (key: TrackerTypeKey, path: String) {
        let name = raw.trimmingCharacters(in: .whitespaces)
        if let problem = TrackerTypeFileText.nameProblem(name) { throw TrackerRefusal.badTypeName(problem) }
        let slug = TrackerSlug.make(name)
        guard let key = TrackerTypeKey(rawValue: slug) else {
            throw TrackerRefusal.badTypeName(
                slug.isEmpty
                    ? "The name \"\(name)\" keeps no letter or digit for a key"
                    : "The name \"\(name)\" gives the key \(slug), which no type may take")
        }
        let project = URL(fileURLWithPath: main)
        let choice = source.choose(project: project, language: language)
        let tracker = Self.trackerRoot(main)
        let relative = Self.typeFile(key)
        let path = tracker + "/" + relative
        var info = stat()
        if choice.type(key)?.origin != nil || lstat(path, &info) == 0 { throw TrackerRefusal.typeExists(key) }
        if let base, choice.type(base)?.cycle == nil {
            throw TrackerRefusal.badType(nil, key: base, offered: choice.types.filter(\.offered).map(\.key))
        }

        var writes: [TrackerFileWrite] = []
        var signWord = sign
        var iconWrite: TrackerFileWrite?
        if let icon {
            let picked = try Self.pickedIcon(icon, key: key, tracker: tracker, besides: path)
            iconWrite = picked.write
            signWord = picked.name
        }
        let text = TrackerTypeFileText.new(name: name, base: base, sign: signWord, colour: colour, language: language)
        writes.append(TrackerFileWrite(file: relative, was: nil, bytes: Data(text.utf8)))
        if let iconWrite { writes.append(iconWrite) }

        // The key into the list, as named where it is named.
        var texts = [path: text]
        let workflow = tracker + "/" + TrackerDesk.workflowFile
        if !choice.offered.contains(key) {
            let after: String
            let was: Data?
            if choice.files.first(where: { $0.origin == .project })?.exists == true {
                guard choice.origin == .project else {
                    let problem = choice.files.first { $0.origin == .project }?.problem
                    throw TrackerRefusal.workflowBroken(
                        problem.map { "line \($0.line): \($0.message)" } ?? "it does not apply")
                }
                try TrackerWorkflowFiles.refuseALink(at: workflow)
                guard let bytes = FileManager.default.contents(atPath: workflow),
                    let text = Self.text(bytes)
                else { throw TrackerRefusal.workflowWriteFailed("could not read workflow.md") }
                guard let added = TrackerTypeFileText.addingType(key, to: text, list: choice.offered, language: language)
                else {
                    throw TrackerRefusal.workflowWriteFailed(
                        "the task heading of workflow.md holds a comment; add \(key) to its types by hand")
                }
                after = added
                was = bytes
            } else {
                // None of its own: an addition with the whole list, or the
                // types that apply now would leave the choice.
                after = TrackerTypeFileText.addingType(
                    key, to: TrackerWorkflowDocument.extendsMark + "\n", list: choice.offered, language: language)
                    ?? ""
                was = nil
            }
            writes.append(TrackerFileWrite(file: TrackerDesk.workflowFile, was: was, bytes: Data(after.utf8)))
            texts[workflow] = after
        }

        let then = source.choose(project: project, language: language, replacing: texts)
        try Self.keepsTheTypes(choice, then, workflow: texts[workflow] != nil)
        guard let made = then.type(key), made.cycle != nil, made.offered else {
            throw TrackerRefusal.workflowBroken(
                "after the change, " + (then.type(key)?.problem ?? "the type \(key) is not in the project's choice"))
        }
        let written = try await changeProjectWorkflow(
            main, .typeFiles(key: key, made: true, writes: writes, removals: []), file: relative)
        return (key, written)
    }

    /// «Sign and colour…» of the type [key]: the tags `sign` and `colour` of
    /// the `#` heading of the project's `.tracker/types/<key>.md`, the rest
    /// of it as it is; a nil one taken away, so that an addition takes its
    /// base's and a full file the default. A type the project has no file
    /// of, the standard's or the owner's, gets one, an addition over it of
    /// a heading alone with the name that applies: its look changes in this
    /// project alone. A file of the project with no `#` heading gets one
    /// after its mark. [icon] goes in as in `newTrackerType`; the icon the
    /// file named before, when no other file of the project's types names
    /// it, goes away in the same commit. A type the project has not is
    /// `badType`. The feature whose file is the task heading of the
    /// project's `workflow.md` takes its look on that heading
    /// (`setFeatureLookInWorkflow`): a file of its own would leave the
    /// heading's stages out. Answers the key and where the file is.
    func setTrackerTypeLook(
        _ main: String, key: TrackerTypeKey, sign: String?, colour: String?, icon: String?,
        source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) async throws -> (key: TrackerTypeKey, path: String) {
        let project = URL(fileURLWithPath: main)
        let choice = source.choose(project: project, language: language)
        guard let type = choice.type(key), type.origin != nil else {
            throw TrackerRefusal.badType(nil, key: key, offered: choice.types.filter(\.offered).map(\.key))
        }
        guard type.cycle != nil else {
            throw TrackerRefusal.workflowBroken(type.problem ?? "the type \(key) does not apply")
        }
        let tracker = Self.trackerRoot(main)
        let relative = Self.typeFile(key)
        let path = tracker + "/" + relative
        try TrackerWorkflowFiles.refuseALink(at: path)
        // Read once: the desk writes only over these very bytes.
        var info = stat()
        let there = lstat(path, &info) == 0
        let bytes = FileManager.default.contents(atPath: path)
        let was = bytes.flatMap(Self.text)
        if there {
            guard was != nil else { throw TrackerRefusal.workflowWriteFailed("could not read \(relative)") }
            if let problem = choice.typeFiles.first(where: { $0.path == path })?.problem {
                throw TrackerRefusal.workflowBroken("\(relative), line \(problem.line): \(problem.message)")
            }
        } else if let top = type.chain.first, top.origin == .project, !top.typeFile {
            return try await setFeatureLookInWorkflow(
                main, key: key, sign: sign, colour: colour, icon: icon, choice: choice, source: source,
                language: language)
        }

        var signWord = sign
        var iconWrite: TrackerFileWrite?
        if let icon {
            let picked = try Self.pickedIcon(icon, key: key, tracker: tracker, besides: path)
            iconWrite = picked.write
            signWord = picked.name
        }
        let before = was ?? TrackerWorkflowDocument.extendsMark + "\n"
        guard let after = TrackerTypeFileText.settingLook(in: before, name: type.name, sign: signWord, colour: colour)
        else {
            throw TrackerRefusal.workflowWriteFailed(
                "the # heading of \(relative) holds a comment; change its sign and colour by hand")
        }

        // The icon the file named before, when nothing names it after.
        let removals = Self.leftIcon(
            was.flatMap { Self.ownIcon(of: $0, key: key) }, now: signWord, tracker: tracker, besides: path)
        if after == was, iconWrite == nil, removals.isEmpty { return (key, path) }

        let then = source.choose(project: project, language: language, replacing: [path: after])
        try Self.keepsTheTypes(choice, then, workflow: false)
        var writes = [TrackerFileWrite(file: relative, was: bytes, bytes: Data(after.utf8))]
        if let iconWrite { writes.append(iconWrite) }
        let written = try await changeProjectWorkflow(
            main, .typeFiles(key: key, made: false, writes: writes, removals: removals), file: relative)
        return (key, written)
    }

    /// «Sign and colour…» of the feature whose file is the task heading of
    /// the project's `workflow.md`, full or an addition: the tags `sign`
    /// and `colour` of that heading, its list and the rest of the file as
    /// they are, a nil one taken away. [icon] goes into the project's
    /// folder of types as `feature.<svg|png>`, where the heading's icon is
    /// looked for; the one it named before, when no file names it after,
    /// goes away in the same commit.
    private func setFeatureLookInWorkflow(
        _ main: String, key: TrackerTypeKey, sign: String?, colour: String?, icon: String?,
        choice: TrackerWorkflowChoice, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) async throws -> (key: TrackerTypeKey, path: String) {
        let tracker = Self.trackerRoot(main)
        let path = tracker + "/" + TrackerDesk.workflowFile
        try TrackerWorkflowFiles.refuseALink(at: path)
        // Read once: the desk writes only over these very bytes.
        guard let bytes = FileManager.default.contents(atPath: path), let was = Self.text(bytes)
        else { throw TrackerRefusal.workflowWriteFailed("could not read workflow.md") }

        var signWord = sign
        var iconWrite: TrackerFileWrite?
        if let icon {
            let picked = try Self.pickedIcon(icon, key: key, tracker: tracker, besides: path)
            iconWrite = picked.write
            signWord = picked.name
        }
        guard let after = TrackerTypeFileText.settingTaskLook(in: was, sign: signWord, colour: colour) else {
            throw TrackerRefusal.workflowWriteFailed(
                "the task heading of workflow.md holds a comment; change its sign and colour by hand")
        }
        let removals = Self.leftIcon(Self.taskIcon(of: was), now: signWord, tracker: tracker, besides: path)
        if after == was, iconWrite == nil, removals.isEmpty { return (key, path) }

        let then = source.choose(project: URL(fileURLWithPath: main), language: language, replacing: [path: after])
        try Self.keepsTheTypes(choice, then, workflow: true)
        var writes = [TrackerFileWrite(file: TrackerDesk.workflowFile, was: bytes, bytes: Data(after.utf8))]
        if let iconWrite { writes.append(iconWrite) }
        let written = try await changeProjectWorkflow(
            main, .typeFiles(key: key, made: false, writes: writes, removals: removals))
        return (key, written)
    }

    /// The removal of the icon [old] a file of the project named before,
    /// when it names [now] after and no other file names it: neither a file
    /// of types in the project's folder other than [besides] nor the task
    /// heading of its `workflow.md`. Empty for no icon, or one that is no
    /// regular file.
    private static func leftIcon(_ old: String?, now: String?, tracker: String, besides: String)
        -> [TrackerFileRemoval]
    {
        guard let old, old != now else { return [] }
        let folder = tracker + "/" + TrackerScan.typesFolder
        let oldPath = folder + "/" + old
        let workflow = tracker + "/" + TrackerDesk.workflowFile
        var info = stat()
        guard !iconNamed(old, in: folder, besides: besides),
            workflow == besides || !workflowNames(old, at: workflow),
            lstat(oldPath, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            let bytes = FileManager.default.contents(atPath: oldPath)
        else { return [] }
        return [TrackerFileRemoval(file: TrackerScan.typesFolder + "/" + old, was: bytes)]
    }

    /// The icon of its own the task heading of the workflow file [text]
    /// names, nil for a sign of the set, none, or a file that does not read.
    private static func taskIcon(of text: String) -> String? {
        let look: TrackerTypeHeader?
        switch TrackerWorkflowDocument.read(text).document {
        case .success(.full(let workflow)): look = workflow.taskLook
        case .success(.overlay(let overlay)): look = overlay.taskLook
        case .failure: look = nil
        }
        guard case .file(let name)? = look?.sign else { return nil }
        return name
    }

    /// The icon of its own the task heading of [text], the owner's
    /// workflow copied for the project, names: its write from the owner's
    /// folder of types [folder] into the folder of types of the project's
    /// [tracker], where the heading's icon is looked for. Nil for none, for
    /// one that does not pass the check of an icon (`TrackerTypeIcon.pick`),
    /// and for one the project has a file, or anything else, by that name:
    /// it is not written over.
    static func copiedTaskIcon(of text: String, from folder: String, tracker: String) -> TrackerFileWrite? {
        guard let name = taskIcon(of: text), TrackerTypeSigns.isIconName(name) else { return nil }
        let file = TrackerScan.typesFolder + "/" + name
        var info = stat()
        guard lstat(tracker + "/" + file, &info) != 0, errno == ENOENT,
            case .success(let picked) = TrackerTypeIcon.pick((folder as NSString).appendingPathComponent(name))
        else { return nil }
        return TrackerFileWrite(file: file, was: nil, bytes: picked.bytes)
    }

    /// Whether the project's `workflow.md` at [path] names the icon [name]
    /// on its task heading, or, when it does not read, anywhere in its
    /// text, as it may once it is fixed. A link is not read.
    private static func workflowNames(_ name: String, at path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            let text = try? String(contentsOfFile: path, encoding: .utf8)
        else { return false }
        if case .failure = TrackerWorkflowDocument.read(text).document { return text.contains(name) }
        return taskIcon(of: text) == name
    }

    /// [bytes] as UTF-8 text with its byte order mark, nil when they are
    /// no UTF-8: `String(data:encoding:)` drops the mark, and the file
    /// written back would lose it.
    static func text(_ bytes: Data) -> String? {
        guard String(data: bytes, encoding: .utf8) != nil else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func trackerRoot(_ main: String) -> String {
        main + "/" + TrackerScan.folderName
    }

    /// A type's file relative to `.tracker/`.
    private static func typeFile(_ key: TrackerTypeKey) -> String {
        TrackerScan.typesFolder + "/\(key).md"
    }

    /// The icon at [path] the owner picked for the type [key], once it
    /// passes (`TrackerTypeIcon.pick`): its name beside the type's file,
    /// `<key>.<svg|png>`, and its write there, over an icon of that name
    /// only as it is now. A picture there that a file of the project other
    /// than [besides], the one that is to name the icon, names is another
    /// type's and is not written over: the name is then the first of
    /// `<key>-2.<ext>`, `<key>-3.<ext>` and on that no other file names a
    /// picture of (review of task 424, round 1, finding 11). One that does
    /// not pass is `badIcon`: nothing is written.
    private static func pickedIcon(_ path: String, key: TrackerTypeKey, tracker: String, besides: String) throws
        -> (name: String, write: TrackerFileWrite)
    {
        switch TrackerTypeIcon.pick(path) {
        case .failure(let refusal):
            throw TrackerRefusal.badIcon(refusal.refusal((path as NSString).lastPathComponent))
        case .success(let picked):
            let folder = tracker + "/" + TrackerScan.typesFolder
            let workflow = tracker + "/" + TrackerDesk.workflowFile
            func anothers(_ name: String) -> Bool {
                var info = stat()
                guard lstat(folder + "/" + name, &info) == 0 else { return false }
                return iconNamed(name, in: folder, besides: besides)
                    || (workflow != besides && workflowNames(name, at: workflow))
            }
            var name = "\(key).\(picked.ext)"
            var next = 2
            while anothers(name) {
                name = "\(key)-\(next).\(picked.ext)"
                next += 1
            }
            let file = TrackerScan.typesFolder + "/" + name
            let target = tracker + "/" + file
            var info = stat()
            var was: Data?
            if lstat(target, &info) == 0 {
                if info.st_mode & S_IFMT == S_IFLNK { throw TrackerRefusal.workflowIsALink(name) }
                guard info.st_mode & S_IFMT == S_IFREG, let old = FileManager.default.contents(atPath: target) else {
                    throw TrackerRefusal.workflowWriteFailed("\(file) is not a regular file")
                }
                was = old
            }
            return (name, TrackerFileWrite(file: file, was: was, bytes: picked.bytes))
        }
    }

    /// The icon of its own the heading of the type's file [text] names, nil
    /// for a sign of the set, none, or a file that does not read.
    private static func ownIcon(of text: String, key: TrackerTypeKey) -> String? {
        guard case .success(let file) = TrackerTypeFile.parse(text, key: key), case .file(let name)? = file.header.sign
        else { return nil }
        return name
    }

    /// Whether a file of types in [folder] other than [besides] names the
    /// icon [name]: by its heading's sign, or, for one that does not read,
    /// anywhere in its text, as it may once it is fixed. A link is not read.
    private static func iconNamed(_ name: String, in folder: String, besides: String) -> Bool {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for entry in entries where entry.hasSuffix(".md") && !entry.hasPrefix(".") {
            let path = folder + "/" + entry
            guard path != besides else { continue }
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                let text = try? String(contentsOfFile: path, encoding: .utf8)
            else { continue }
            guard let key = TrackerTypeKey(rawValue: String(entry.dropLast(3))) else { continue }
            switch TrackerTypeFile.parse(text, key: key) {
            case .success(let file):
                if file.header.sign == .file(name) { return true }
            case .failure:
                if text.contains(name) { return true }
            }
        }
        return false
    }

    /// Refused (`workflowBroken`) when, with the files changed, a type that
    /// applied [before] would not apply [after], would go by other stages
    /// or leave the project's choice; and, when [workflow] is written, when
    /// the project's `workflow.md` would not apply.
    private static func keepsTheTypes(
        _ before: TrackerWorkflowChoice, _ after: TrackerWorkflowChoice, workflow: Bool
    ) throws {
        if workflow, after.origin != .project {
            let issue = after.files.first { $0.origin == .project }?.problem
            throw TrackerRefusal.workflowBroken(
                "after the change, " + (issue.map { "line \($0.line): \($0.message)" } ?? "workflow.md does not apply"))
        }
        for one in before.types {
            guard let cycle = one.cycle else { continue }
            guard let then = after.type(one.key), let thenCycle = then.cycle else {
                throw TrackerRefusal.workflowBroken(
                    "after the change, " + (after.type(one.key)?.problem ?? TrackerTypeBuild.noFile(one.key)))
            }
            if thenCycle.asItGoes != cycle.asItGoes {
                throw TrackerRefusal.workflowBroken("after the change, the type \(one.key) would go by other stages")
            }
            if one.offered, !then.offered {
                throw TrackerRefusal.workflowBroken(
                    "after the change, the type \(one.key) would leave the project's choice")
            }
        }
    }
}

extension TrackerCycle {
    /// This cycle, a type's built with its variant taken, as a task of the
    /// type goes by it: every stage's line 0, as a change of the look of a
    /// type moves the lines of its stages, not the stages; and with no
    /// `except` and no type sections, which say what the types over it
    /// leave out and add, and each of those is held to its own stages.
    /// A new type's key the feature named beforehand by `except` or a type
    /// section changes neither the feature's stages nor the bug's (review
    /// of task 424, round 1, finding 10).
    fileprivate var asItGoes: TrackerCycle {
        TrackerCycle(
            stages: stages.map { stage in
                TrackerStage(
                    id: stage.id, name: stage.name, gate: stage.gate, optional: stage.optional,
                    gateOnEntry: stage.gateOnEntry, text: stage.text, line: 0, except: [],
                    typeTexts: [:], limits: stage.limits, acceptName: stage.acceptName,
                    brief: stage.brief, judge: stage.judge, agents: stage.agents)
            }, events: events, order: order)
    }
}
