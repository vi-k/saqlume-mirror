#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Where the workflow that applies comes from.
enum TrackerWorkflowOrigin: String, Sendable {
    case project, user, standard
}

/// One place a workflow may come from, as the last choice found it. `problem`
/// is why a file that exists does not apply; `version` is the standard's
/// version a copy records, `nil` when it records none or does not parse, and
/// always `nil` for an addition. `extends` says the file reads as an addition,
/// whether it composes or not; its `warnings` are its own parse's and its
/// composing's.
struct TrackerWorkflowFile: Equatable, Sendable {
    let origin: TrackerWorkflowOrigin
    let path: String
    let exists: Bool
    let version: Int?
    let problem: TrackerWorkflowIssue?
    let warnings: [TrackerWorkflowIssue]
    let extends: Bool

    init(
        origin: TrackerWorkflowOrigin, path: String, exists: Bool, version: Int?,
        problem: TrackerWorkflowIssue?, warnings: [TrackerWorkflowIssue], extends: Bool = false
    ) {
        self.origin = origin
        self.path = path
        self.exists = exists
        self.version = version
        self.problem = problem
        self.warnings = warnings
        self.extends = extends
    }
}

extension TrackerWorkflowFile {
    /// This entry with [more] warnings, those it has not already, after its
    /// own: what the build of the project's types says of the file.
    func warning(_ more: [TrackerWorkflowIssue]) -> TrackerWorkflowFile {
        let new = more.filter { !warnings.contains($0) }
        guard !new.isEmpty else { return self }
        return TrackerWorkflowFile(
            origin: origin, path: path, exists: exists, version: version, problem: problem,
            warnings: warnings + new, extends: extends)
    }
}

extension TrackerWorkflow {
    /// This workflow with [cycle] for its task cycle, none when nil.
    func withTaskCycle(_ cycle: TrackerCycle?) -> TrackerWorkflow {
        guard cycles[.task] != cycle else { return self }
        var cycles = cycles
        cycles[.task] = cycle
        return TrackerWorkflow(
            version: version, firstThing: firstThing, cycles: cycles, releases: releases, warnings: warnings,
            offered: offered, taskLook: taskLook, sessions: sessions, repositories: repositories,
            epicFields: epicFields, noTask: noTask)
    }

    /// This workflow telling a session without a task [text].
    func withNoTask(_ text: String?) -> TrackerWorkflow {
        guard noTask != text else { return self }
        return TrackerWorkflow(
            version: version, firstThing: firstThing, cycles: cycles, releases: releases, warnings: warnings,
            offered: offered, taskLook: taskLook, sessions: sessions, repositories: repositories,
            epicFields: epicFields, noTask: text)
    }

    /// This workflow with [sessions] for the names of the project's sessions
    /// and [repositories] for its other repositories.
    func withProjects(sessions: TrackerSessionNaming?, repositories: TrackerRepositories?) -> TrackerWorkflow {
        guard self.sessions != sessions || self.repositories != repositories else { return self }
        return TrackerWorkflow(
            version: version, firstThing: firstThing, cycles: cycles, releases: releases, warnings: warnings,
            offered: offered, taskLook: taskLook, sessions: sessions, repositories: repositories,
            epicFields: epicFields, noTask: noTask)
    }
}

/// The workflow that applies, where it comes from, and every place looked at in
/// search order: the project's file (when there is a project), the user's,
/// then the standard. `base` is what an addition that applies lies over, `nil`
/// for a full file. `outdated` is the full copy at the bottom of the chain
/// when it is of an older standard than this build carries, or records no
/// version; `standardIsNewer` says the same as `outdated != nil` and stays a
/// parameter for the callers that build a choice by hand.
///
/// `types` are the project's task types (task 424,
/// `TrackerTypeBuild`): those of its list (`offered`, as named, else the
/// standard one) in its order, then the ones outside it that a file gives,
/// applying or with the problem why not. The task cycle of `workflow` is the feature's, before its
/// variant: the cycle of a task with no type. `typeFiles` are the files of
/// types looked at, the project's and the user's, with what the build says
/// of each. A choice built by hand without `types` has the types of the
/// standard level under its workflow (`TrackerTypeChoice.byHand`): the
/// standard three of its workflow's task cycle.
struct TrackerWorkflowChoice: Equatable, Sendable {
    let workflow: TrackerWorkflow
    let origin: TrackerWorkflowOrigin
    let files: [TrackerWorkflowFile]
    let standardIsNewer: Bool
    let base: TrackerWorkflowOrigin?
    let outdated: TrackerWorkflowOrigin?
    let types: [TrackerTypeChoice]
    let offered: [TrackerTypeKey]
    let typeFiles: [TrackerWorkflowFile]

    init(
        workflow: TrackerWorkflow, origin: TrackerWorkflowOrigin, files: [TrackerWorkflowFile],
        standardIsNewer: Bool, base: TrackerWorkflowOrigin? = nil,
        outdated: TrackerWorkflowOrigin? = nil, types: [TrackerTypeChoice]? = nil,
        offered: [TrackerTypeKey]? = nil, typeFiles: [TrackerWorkflowFile] = [],
        language: AppLanguage.Resolved = .en
    ) {
        self.origin = origin
        self.files = files
        self.standardIsNewer = standardIsNewer
        self.base = base
        self.outdated = outdated
        if let types {
            self.workflow = workflow
            self.types = types
            self.offered = offered ?? workflow.offered ?? TrackerTypeKey.standard
        } else {
            // By hand: the workflow over the standard level, as a full file
            // of its own; one with no task cycle takes the feature's.
            let built = TrackerTypeChoice.byHand(workflow, origin: origin, language: language)
            self.workflow = workflow.cycles[.task] == nil ? workflow.withTaskCycle(built.feature) : workflow
            self.types = built.types
            self.offered = offered ?? built.offered
        }
        self.typeFiles = typeFiles
    }

    /// How the project names its sessions (task 496), nil for one that does
    /// not say.
    var sessions: TrackerSessionNaming? { workflow.sessions }

    /// The project's other repositories (task 469), nil for one that names
    /// none.
    var repositories: TrackerRepositories? { workflow.repositories }

    /// The type of [key] as the project has it, nil for one it has not.
    func type(_ key: TrackerTypeKey) -> TrackerTypeChoice? {
        types.first { $0.key == key }
    }
}

/// Chooses the workflow that applies, anew on every call: the project's
/// `.saqlume/tracker/workflow.md`, else the user's file, else the standard in the
/// language asked for. A file that does not parse is passed over and says why.
/// A file that is an addition is composed over the workflow below it on every
/// call, so an edit of the base reaches it without the addition's file
/// changing; one that does not compose is passed over like one that does not
/// parse, and the base applies.
///
/// There is no watcher: each call looks at the files again and parses one only
/// when its path, size, modification time or inode changed since it was last
/// parsed, so an edit, or a replacement by `rename`, is seen on the next call.
///
/// `@unchecked Sendable` because the parse caches are mutable; every access to
/// them happens under `lock`. Files are read under the lock too, which keeps
/// two calls from parsing one file twice; only regular files no longer than
/// `TrackerWorkflow.maximumBytes` are read, so a call never waits on a pipe.
final class TrackerWorkflowSource: @unchecked Sendable {
    private struct Stamp: Equatable {
        let size: Int64
        let seconds: Int
        let nanoseconds: Int
        let inode: UInt64
    }

    private typealias Document = Result<TrackerWorkflowDocument, TrackerWorkflowIssue>

    private struct Parsed {
        let stamp: Stamp
        let result: Document
        let extends: Bool
        /// The text parsed: the marks of an answer are read of it
        /// (`chooseReading`).
        let text: String?
    }

    /// A file as the choice sees it: its entry, and the workflow when it applies.
    private struct Placed {
        let file: TrackerWorkflowFile
        let workflow: TrackerWorkflow?
        /// Full and recording an older standard than this build's.
        let outdated: Bool
    }

    /// The owner's own workflow.
    let userFile: URL
    private let standardFile: URL
    private let lock = NSLock()
    private var parsed: [String: Parsed] = [:]

    /// A type's file as last parsed (task 424).
    private struct TypeParsed {
        let stamp: Stamp
        let body: TrackerTypeSource.Body
    }

    private var typeParses: [String: TypeParsed] = [:]

    /// `userFile` is the user's own workflow; a copy of the standard to look at
    /// goes beside it as `workflow-standard.md`, the order as it applies as
    /// `workflow-effective.md`, or a project's as its own file
    /// ([effectiveFile(for:)]).
    init(userFile: URL) {
        self.userFile = userFile
        standardFile = userFile.deletingLastPathComponent()
            .appendingPathComponent("workflow-standard.md")
    }

    /// Where the order that applies for `project` is written: beside the
    /// user's file, `workflow-effective.md` outside a project and
    /// `workflow-effective-<its folder's name>.md` for one. One file for all
    /// showed, in a tab of the window opened for one project, the order of
    /// the next project looked at, by a name that said neither (task 77).
    /// Two projects whose folders have one name share a file.
    func effectiveFile(for project: URL?) -> URL {
        let name = project.map { "workflow-effective-\($0.lastPathComponent).md" }
            ?? "workflow-effective.md"
        return userFile.deletingLastPathComponent().appendingPathComponent(name)
    }

    func choose(project: URL?, language: AppLanguage.Resolved) -> TrackerWorkflowChoice {
        lock.lock()
        defer { lock.unlock() }
        return choosing(project: project, language: language) { read($0).map { ($0.result, $0.extends) } }
    }

    /// `choose` as it would be with the project's file at [path] — its
    /// `.saqlume/tracker/workflow.md` or one of its `.saqlume/tracker/types/` — reading
    /// [text], there or not: whether a change the desk is about to write
    /// still applies (step 6 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`). Nothing of it
    /// is kept.
    func choose(
        project: URL, language: AppLanguage.Resolved, replacing path: String, by text: String
    ) -> TrackerWorkflowChoice {
        choose(project: project, language: language, replacing: [path: text])
    }

    /// `choose` as it would be with each of the project's files [texts]
    /// names by its path reading its text: the files a new type or a new
    /// look of one writes together (step 8 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`); and with the
    /// files of types at [gone] not there (task 534).
    func choose(
        project: URL, language: AppLanguage.Resolved, replacing texts: [String: String], gone: Set<String> = []
    ) -> TrackerWorkflowChoice {
        lock.lock()
        defer { lock.unlock() }
        return choosing(project: project, language: language, replacing: texts, gone: gone) { candidate in
            if let text = texts[candidate] {
                let parsed = TrackerWorkflowDocument.read(text)
                return (parsed.document, parsed.extends)
            }
            return read(candidate).map { ($0.result, $0.extends) }
        }
    }

    /// `choose` as it would be with no `.saqlume/tracker/workflow.md` in [project],
    /// its files of types as they are: what applies under a file of the
    /// project's setup alone (`TrackerWorkflowSetup`, task 533).
    func chooseWithoutOwnFile(project: URL, language: AppLanguage.Resolved) -> TrackerWorkflowChoice {
        lock.lock()
        defer { lock.unlock() }
        return choosing(project: project, language: language) { _ in nil }
    }

    /// `choose`, and the text of the project's own file as this choice read
    /// it, nil when there is none or it is no text: the stages of the
    /// choice and the marks of the text are of one reading of the file
    /// (codex review of task 165, round 2, finding 7). Of the parse `choose`
    /// keeps too: the two choose alike while the file's stamp stays (round
    /// 3, finding 5).
    func chooseReading(project: URL, language: AppLanguage.Resolved)
        -> (choice: TrackerWorkflowChoice, projectText: String?)
    {
        lock.lock()
        defer { lock.unlock() }
        var text: String?
        let choice = choosing(project: project, language: language) { path in
            let found = read(path)
            text = found?.text
            return found.map { ($0.result, $0.extends) }
        }
        return (choice, text)
    }

    private func choosing(
        project: URL?, language: AppLanguage.Resolved, replacing: [String: String] = [:], gone: Set<String> = [],
        readProject: (String) -> (result: Document, extends: Bool)?
    ) -> TrackerWorkflowChoice {
        // The standard as it applies, its task cycle the feature's: what a
        // file over it lies over.
        let standard = TrackerWorkflowStandard.workflow(language)

        let userRead = read(userFile.path).map { ($0.result, $0.extends) }
        let user = place(.user, path: userFile.path, base: standard, standard: standard, read: userRead)
        let userApplies = user.workflow

        // The project's task types, level by level (task 424).
        func applying(_ placed: Placed, _ read: (result: Document, extends: Bool)?) -> TrackerWorkflowDocument? {
            guard placed.workflow != nil, case .success(let document)? = read?.result else { return nil }
            return document
        }
        let userTypes = readTypes(
            in: userFile.deletingLastPathComponent().appendingPathComponent("types").path, origin: .user)
        let userLevel = TrackerTypeLevel(
            origin: .user, workflowPath: userFile.path, workflow: applying(user, userRead),
            types: userTypes.types, strays: userTypes.strays, listed: true)
        let standardLevel = TrackerTypeLevel.standard(language, workflowPath: standardFile.path)

        var projectPlace: Placed?
        var projectRead: (result: Document, extends: Bool)?
        var projectTypes: (types: [TrackerTypeSource], strays: [TrackerWorkflowFile])?
        if let project {
            let tracker = URL(fileURLWithPath: SaqlumeFolder.tracker(project.path))
            let path = tracker.appendingPathComponent("workflow.md").path
            projectTypes = readTypes(
                in: tracker.appendingPathComponent("types").path, origin: .project, replacing: replacing,
                gone: gone)
            // The project's addition of the task cycle lies over the feature
            // as it would apply without the project's workflow.md: of every
            // file of types, the owner's `types/feature.md` and the project's
            // base of the feature among them, as the build of types lays it
            // (review of task 424, round 1, finding 1; round 2, finding 1).
            var base = userApplies ?? standard
            let below = TrackerTypeLevel(
                origin: .project, workflowPath: path, workflow: nil, types: projectTypes?.types ?? [],
                strays: [], listed: true)
            if let feature = TrackerTypeBuild.composedFeature(
                [below, userLevel, standardLevel], language: language)
            {
                base = base.withTaskCycle(feature)
            }
            projectRead = readProject(path)
            projectPlace = place(.project, path: path, base: base, standard: standard, read: projectRead)
        }

        var files: [TrackerWorkflowFile] = []
        if let projectPlace { files.append(projectPlace.file) }
        files.append(user.file)
        files.append(
            TrackerWorkflowFile(
                origin: .standard, path: standardFile.path, exists: true,
                version: TrackerWorkflowStandard.version, problem: nil,
                warnings: standard.warnings))

        var levels: [TrackerTypeLevel] = []
        if let projectPlace, let projectTypes {
            levels.append(
                TrackerTypeLevel(
                    origin: .project, workflowPath: projectPlace.file.path,
                    workflow: applying(projectPlace, projectRead), types: projectTypes.types,
                    strays: projectTypes.strays, listed: true))
        }
        levels.append(userLevel)
        levels.append(standardLevel)
        let built = TrackerTypeBuild.build(levels, language: language)
        files = files.map { $0.warning(built.workflowWarnings[$0.path] ?? []) }

        // How the project names its sessions (task 496): by its own file
        // alone, a short name being one project's, and by the fields its
        // types have, known only now.
        if let line = userApplies?.sessions?.line {
            let ignored = TrackerWorkflowIssue(
                line: line, message: "The names of the sessions are read in a project's own workflow alone; ignored.")
            files = files.map { $0.origin == .user ? $0.warning([ignored]) : $0 }
        }
        // Its other repositories: by its own file alone too, for their
        // folders lie by the project's (task 469).
        if let line = userApplies?.repositories?.line {
            let ignored = TrackerWorkflowIssue(
                line: line, message: "The repositories are read in a project's own workflow alone; ignored.")
            files = files.map { $0.origin == .user ? $0.warning([ignored]) : $0 }
        }
        var naming: TrackerSessionNaming?
        if let own = projectPlace?.workflow?.sessions {
            var said: [TrackerWorkflowIssue] = []
            naming = own.checked(
                kinds: { key in
                    built.types.filter { $0.problem == nil }.compactMap { type in
                        type.fields.first { $0.key == key }?.kind
                    }
                },
                warn: { said.append(TrackerWorkflowIssue(line: $0, message: $1)) })
            files = files.map { $0.origin == .project ? $0.warning(said) : $0 }
        }

        func choice(
            _ workflow: TrackerWorkflow, _ origin: TrackerWorkflowOrigin, outdated: TrackerWorkflowOrigin? = nil,
            base: TrackerWorkflowOrigin? = nil
        ) -> TrackerWorkflowChoice {
            TrackerWorkflowChoice(
                workflow: workflow.withTaskCycle(built.feature).withProjects(
                    sessions: origin == .project ? naming : nil,
                    repositories: origin == .project ? workflow.repositories : nil),
                origin: origin, files: files,
                standardIsNewer: outdated != nil, base: base, outdated: outdated, types: built.types,
                offered: built.offered, typeFiles: built.typeFiles, language: language)
        }

        if let projectPlace, let workflow = projectPlace.workflow {
            let overlay = projectPlace.file.extends
            // An addition over a full user's file names that copy when it is old.
            let outdated: TrackerWorkflowOrigin? =
                overlay
                ? (userApplies != nil && !user.file.extends && user.outdated ? .user : nil)
                : (projectPlace.outdated ? .project : nil)
            return choice(
                workflow, .project, outdated: outdated,
                base: overlay ? (userApplies != nil ? .user : .standard) : nil)
        }
        if let workflow = userApplies {
            let overlay = user.file.extends
            let outdated: TrackerWorkflowOrigin? = !overlay && user.outdated ? .user : nil
            return choice(workflow, .user, outdated: outdated, base: overlay ? .standard : nil)
        }
        return choice(standard, .standard)
    }

    /// Writes the standard in `language` beside the user's file, over whatever
    /// is there, so the owner can open it; returns where it went. It is the
    /// standard as one file, its copy (`TrackerWorkflowStandard.copyText`).
    func materializeStandard(_ language: AppLanguage.Resolved) throws -> URL {
        try FileManager.default.createDirectory(
            at: standardFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(TrackerWorkflowStandard.copyText(language).utf8)
            .write(to: standardFile, options: .atomic)
        return standardFile
    }

    /// Writes the order that applies for `project`, composed, as a full file
    /// beside the user's ([effectiveFile(for:)]), over whatever is there;
    /// returns where it went. It is there to be read: the note in it names
    /// the project, or says there is none, and says that editing it changes
    /// nothing. After the workflow comes each type of the choice, built
    /// (`TrackerWorkflowMarkdown.typeSection`, task 424): so the file is to
    /// read, and nothing reads it back.
    func materializeEffective(project: URL?, language: AppLanguage.Resolved) throws -> URL {
        let choice = choose(project: project, language: language)
        let effectiveFile = effectiveFile(for: project)
        let note: String
        switch (language, project) {
        case (.ru, let project?):
            note =
                "Порядок работы проекта \(project.path), как он действует и как его получают агенты. "
                + "Правки здесь ничего не меняют."
        case (.ru, nil):
            note =
                "Порядок работы вне проекта, как он действует и как его получают агенты. "
                + "Правки здесь ничего не меняют."
        case (_, let project?):
            note =
                "The workflow of the project at \(project.path) as it applies and as agents get it. "
                + "Edits here change nothing."
        case (_, nil):
            note =
                "The workflow outside any project as it applies and as agents get it. "
                + "Edits here change nothing."
        }
        try FileManager.default.createDirectory(
            at: effectiveFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        // After the workflow, each type of the choice as it is built (task
        // 424): the file is only read, nothing parses it.
        let types = choice.types.map { type in
            TrackerWorkflowMarkdown.typeSection(
                name: type.name, key: type.key, from: type.chain.map { $0.origin == .standard ? nil : $0.path },
                intro: type.intro, fields: type.fields, cycle: type.cycle, problem: type.problem,
                language: language)
        }
        let text = ([TrackerWorkflowMarkdown.render(choice.workflow, language: language, note: note)] + types)
            .joined(separator: "\n")
        try Data(text.utf8).write(to: effectiveFile, options: .atomic)
        return effectiveFile
    }

    // MARK: - Under the lock

    /// The file at `path` as an entry, and the workflow it gives: a full file
    /// as it is, an addition composed over `base`.
    private func place(
        _ origin: TrackerWorkflowOrigin, path: String, base: TrackerWorkflow,
        standard: TrackerWorkflow, read: (result: Document, extends: Bool)?
    ) -> Placed {
        // Where a reviewer may write is the owner's to say (task 390).
        func own(_ workflow: TrackerWorkflow) -> TrackerWorkflow {
            origin == .project ? workflow.withWrites(of: base) : workflow
        }
        guard let read else {
            return Placed(
                file: TrackerWorkflowFile(
                    origin: origin, path: path, exists: false, version: nil, problem: nil,
                    warnings: []),
                workflow: nil, outdated: false)
        }
        switch read.result {
        case .failure(let issue):
            return Placed(
                file: TrackerWorkflowFile(
                    origin: origin, path: path, exists: true, version: nil, problem: issue,
                    warnings: [], extends: read.extends),
                workflow: nil, outdated: false)
        case .success(.full(let full)):
            // A full file that does not say, as a copy from before task 612,
            // has the standard's.
            let workflow = own(full).withNoTask(full.noTask ?? standard.noTask)
            return Placed(
                file: TrackerWorkflowFile(
                    origin: origin, path: path, exists: true, version: workflow.version,
                    problem: nil, warnings: workflow.warnings),
                workflow: workflow,
                outdated: (workflow.version ?? Int.min) < TrackerWorkflowStandard.version)
        case .success(.overlay(let overlay)):
            switch overlay.applied(to: base) {
            case .failure(let issue):
                return Placed(
                    file: TrackerWorkflowFile(
                        origin: origin, path: path, exists: true, version: nil, problem: issue,
                        warnings: overlay.warnings, extends: true),
                    workflow: nil, outdated: false)
            case .success(let composed):
                let workflow = own(composed)
                return Placed(
                    file: TrackerWorkflowFile(
                        origin: origin, path: path, exists: true, version: nil, problem: nil,
                        warnings: workflow.warnings, extends: true),
                    workflow: workflow, outdated: false)
            }
        }
    }

    /// The files of types in [folder], `<key>.md` each, by name. A name off
    /// the key rule, `none.md` among them, gives no type and warns; a link
    /// is not read, the folder's nor a file's, as a write refuses one
    /// (`refuseALink`): what it leads to may be any file of the owner's.
    private func readTypes(
        in folder: String, origin: TrackerWorkflowOrigin, replacing: [String: String] = [:], gone: Set<String> = []
    ) -> (types: [TrackerTypeSource], strays: [TrackerWorkflowFile]) {
        // The files put in by their texts: read as them, not from the
        // folder, which may not be there yet.
        let put = replacing.filter { ($0.key as NSString).deletingLastPathComponent == folder }
        func stray(_ path: String, _ message: String) -> TrackerWorkflowFile {
            TrackerWorkflowFile(
                origin: origin, path: path, exists: true, version: nil, problem: nil,
                warnings: [TrackerWorkflowIssue(line: 1, message: message)])
        }
        var info = stat()
        var names: [String] = []
        if lstat(folder, &info) == 0 {
            if info.st_mode & S_IFMT == S_IFLNK {
                return ([], [stray(folder, "The folder of types is a link; it is not read.")])
            }
            if info.st_mode & S_IFMT == S_IFDIR {
                names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            }
        }
        names += put.keys.map { ($0 as NSString).lastPathComponent }
        var types: [TrackerTypeSource] = []
        var strays: [TrackerWorkflowFile] = []
        for name in Set(names).sorted() where name.hasSuffix(".md") && !name.hasPrefix(".") {
            let path = (folder as NSString).appendingPathComponent(name)
            if gone.contains(path) { continue }
            guard let key = TrackerTypeKey(rawValue: String(name.dropLast(3))) else {
                strays.append(
                    stray(
                        path,
                        "\(name) is not named by the rule of a type's key (a-z, 0-9 and -, not none); no type is read of it."
                    ))
                continue
            }
            if let text = put[path] {
                let body: TrackerTypeSource.Body =
                    switch TrackerTypeFile.parse(text, key: key) {
                    case .success(let file): .file(file)
                    case .failure(let issue): .broken(issue)
                    }
                types.append(TrackerTypeSource(key: key, origin: origin, path: path, body: body))
                continue
            }
            types.append(TrackerTypeSource(key: key, origin: origin, path: path, body: readType(path, key: key)))
        }
        // A file gone since is no longer kept; one put in by its text keeps
        // the parse of the file there.
        if !put.isEmpty || !gone.isEmpty { return (types, strays) }
        let kept = Set(types.map(\.path))
        for path in typeParses.keys where (path as NSString).deletingLastPathComponent == folder && !kept.contains(path) {
            typeParses[path] = nil
        }
        return (types, strays)
    }

    /// The parse of the type's file at [path], kept while its stamp stays.
    /// It is opened without following a link, so one put in its place
    /// between a look and the read is not read either.
    private func readType(_ path: String, key: TrackerTypeKey) -> TrackerTypeSource.Body {
        func broken(_ message: String) -> TrackerTypeSource.Body {
            .broken(TrackerWorkflowIssue(line: 1, message: message))
        }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            let error = errno
            typeParses[path] = nil
            if error == ELOOP { return broken("The type's file is a link; it is not read.") }
            return broken("The file cannot be read: \(String(cString: strerror(error))).")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            return broken("The file cannot be read: \(String(cString: strerror(errno))).")
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            typeParses[path] = nil
            return broken("The type's file is not a regular file.")
        }
        guard info.st_size <= TrackerWorkflow.maximumBytes else {
            typeParses[path] = nil
            return broken("The file is longer than \(TrackerWorkflow.maximumBytes) bytes.")
        }
        let stamp = Stamp(
            size: Int64(info.st_size), seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec, inode: UInt64(info.st_ino))
        if let known = typeParses[path], known.stamp == stamp { return known.body }
        let data: Data
        do {
            data = try handle.readToEnd() ?? Data()
        } catch {
            // Not kept: a change of its permissions leaves the stamp as it was.
            typeParses[path] = nil
            return broken("The file cannot be read: \(error.localizedDescription)")
        }
        let body: TrackerTypeSource.Body
        if let text = String(data: data, encoding: .utf8) {
            switch TrackerTypeFile.parse(text, key: key) {
            case .success(let file): body = .file(file)
            case .failure(let issue): body = .broken(issue)
            }
        } else {
            body = broken("The file is not UTF-8 text.")
        }
        typeParses[path] = TypeParsed(stamp: stamp, body: body)
        return body
    }

    /// The parse of the file at `path` and the text parsed, or `nil` when
    /// there is no file.
    private func read(_ path: String) -> (result: Document, extends: Bool, text: String?)? {
        var info = stat()
        guard stat(path, &info) == 0 else {
            let error = errno
            if error == ENOENT || error == ENOTDIR {
                parsed[path] = nil
                return nil
            }
            let issue = TrackerWorkflowIssue(
                line: 1, message: "The file cannot be read: \(String(cString: strerror(error)))."
            )
            return (.failure(issue), false, nil)
        }
        let stamp = Stamp(
            size: Int64(info.st_size), seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec, inode: UInt64(info.st_ino))
        if let known = parsed[path], known.stamp == stamp { return (known.result, known.extends, known.text) }
        let (result, extends, lasting, text) = parse(path, info)
        // A file that could not be read is not kept: a change of its
        // permissions leaves the stamp as it was.
        parsed[path] = lasting ? Parsed(stamp: stamp, result: result, extends: extends, text: text) : nil
        return (result, extends, text)
    }

    /// The parse, whether the file reads as an addition, whether the parse
    /// lasts as long as the stamp does, and the text parsed.
    private func parse(_ path: String, _ info: stat)
        -> (document: Document, extends: Bool, lasting: Bool, text: String?)
    {
        func problem(_ message: String, lasting: Bool = true)
            -> (document: Document, extends: Bool, lasting: Bool, text: String?)
        {
            (.failure(TrackerWorkflowIssue(line: 1, message: message)), false, lasting, nil)
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            return problem("The workflow is not a regular file.")
        }
        guard info.st_size <= TrackerWorkflow.maximumBytes else {
            return problem("The file is longer than \(TrackerWorkflow.maximumBytes) bytes.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            return problem(
                "The file cannot be read: \(error.localizedDescription)", lasting: false)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return problem("The file is not UTF-8 text.")
        }
        let read = TrackerWorkflowDocument.read(text)
        return (read.document, read.extends, true, text)
    }
}

/// The writes of a workflow file the owner asks for from the window, the
/// owner's own and a project's alike (`tracker_workflow`). Each goes through
/// a temporary file beside the place, so a reader sees the old file or the
/// new one, never half of one; none follows a link in the place.
enum TrackerWorkflowFiles {
    /// Writes `text` at `path` only where nothing is: a file, or a link,
    /// put there between the look and the write is left as it is, and the
    /// write refused with `workflowExists`.
    static func create(_ text: String, at path: String) throws {
        try create(Data(text.utf8), at: path)
    }

    /// `create` of [bytes]: a type's own icon is no text (task 424).
    static func create(_ bytes: Data, at path: String) throws {
        let temp = try temporary(bytes, beside: path)
        guard TrackerDesk.renameExclusively(temp, path) else {
            let error = errno
            unlink(temp)
            if error == EEXIST { throw TrackerRefusal.workflowExists }
            throw failure(path, error)
        }
    }

    /// Writes `text` over the file at `path`, or where none is; a link in
    /// its place is refused with `workflowIsALink`: what it leads to may be
    /// any file of the owner's.
    static func replace(_ text: String, at path: String) throws {
        try replace(Data(text.utf8), at: path)
    }

    /// `replace` of [bytes].
    static func replace(_ bytes: Data, at path: String) throws {
        try refuseALink(at: path)
        // The file's mode is kept, as the desk keeps its files'.
        let mode = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions]
        let temp = try temporary(bytes, beside: path, mode: mode)
        // `rename(2)` puts the file in the place of whatever is there, a
        // link made meanwhile included, and never writes through one.
        guard rename(temp, path) == 0 else {
            let error = errno
            unlink(temp)
            throw failure(path, error)
        }
    }

    /// Two files change places in one step: `rename(2)` with `RENAME_SWAP`.
    /// Answers 0, or -1 with `errno` set.
    static func swapPlaces(_ one: String, _ other: String) -> Int32 {
        renamex_np(one, other, UInt32(RENAME_SWAP))
    }

    /// Writes `text` over the file at `path` only while that file is `was`
    /// byte for byte (task 162). The new file and the old one change places
    /// in one step (`swap`, `swapPlaces` outside tests), and what came out
    /// is looked at: a file the owner's editor saved after the caller
    /// looked, by a new file or into the old one, goes back in place
    /// (`putBack`), and the write is refused with `workflowChanged`; so is
    /// one where the file has gone. A volume that cannot swap takes no
    /// write: a plain `rename` there would lose such a save without a word.
    /// A link in the place is refused, as `replace` refuses it.
    static func replace(
        _ text: String, at path: String, expecting was: Data,
        swap: (String, String) -> Int32 = swapPlaces
    ) throws {
        try replace(Data(text.utf8), at: path, expecting: was, swap: swap)
    }

    /// `replace(_:at:expecting:swap:)` of [bytes].
    static func replace(
        _ bytes: Data, at path: String, expecting was: Data,
        swap: (String, String) -> Int32 = swapPlaces
    ) throws {
        try refuseALink(at: path)
        let name = (path as NSString).lastPathComponent
        let mode = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions]
        let temp = try temporary(bytes, beside: path, mode: mode)
        guard swap(temp, path) == 0 else {
            let error = errno
            unlink(temp)
            switch error {
            case ENOENT: throw TrackerRefusal.workflowChanged
            case ENOTSUP:
                throw TrackerRefusal.workflowWriteFailed(
                    "the volume of \(name) cannot swap two files, and a write there could lose "
                        + "a save made meanwhile; edit \(name) by hand")
            default: throw failure(path, error)
            }
        }
        // `temp` holds what stood at `path`: the file as read, or another.
        if holds(temp, was) {
            unlink(temp)
            return
        }
        try putBack(temp, at: path, over: bytes, swap: swap)
        throw TrackerRefusal.workflowChanged
    }

    /// Puts the owner's file, taken out to `temp`, back at `path` in place
    /// of the one written there (`written`). What the swap back takes out
    /// is the written file, or a save the editor made since: that newer
    /// save takes the place in turn. A file gone from `path` meanwhile was
    /// taken away by the owner, and the older save goes with it. When no
    /// swap is possible, a plain `rename` puts the owner's file back; only
    /// when that fails too it stays at `temp`, and the refusal names it.
    private static func putBack(
        _ temp: String, at path: String, over written: Data, swap: (String, String) -> Int32
    ) throws {
        guard swap(temp, path) == 0 else {
            let error = errno
            if error == ENOENT {
                unlink(temp)
                return
            }
            guard rename(temp, path) == 0 else {
                throw TrackerRefusal.workflowWriteFailed(
                    "the file saved meanwhile is at \((temp as NSString).lastPathComponent): "
                        + String(cString: strerror(error)))
            }
            return
        }
        if holds(temp, written) {
            unlink(temp)
            return
        }
        // A second save of the editor's came out: it is newer than the one
        // just put back.
        guard rename(temp, path) == 0 else {
            let error = errno
            throw TrackerRefusal.workflowWriteFailed(
                "the file saved last is at \((temp as NSString).lastPathComponent): "
                    + String(cString: strerror(error)))
        }
    }

    /// Whether `path` is a regular file of `bytes`: a link to such a file
    /// is not, as its place is the owner's.
    static func holds(_ path: String, _ bytes: Data) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return false }
        return FileManager.default.contents(atPath: path) == bytes
    }

    /// Deletes the file, or the link, at `path`; false when there was none.
    @discardableResult
    static func remove(at path: String) throws -> Bool {
        guard unlink(path) == 0 else {
            let error = errno
            if error == ENOENT { return false }
            throw failure(path, error)
        }
        return true
    }

    /// Refused with `workflowIsALink` when a link stands at `path`.
    static func refuseALink(at path: String) throws {
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
            throw TrackerRefusal.workflowIsALink((path as NSString).lastPathComponent)
        }
    }

    /// [bytes] in a new file beside `path`, named as the desk names its
    /// temporary files (`TrackerDesk.temporaryPath`), with `mode` when one
    /// is given; the folder is made when there is none.
    private static func temporary(_ bytes: Data, beside path: String, mode: Any? = nil) throws -> String {
        let directory = path.parentPath
        let name = (path as NSString).lastPathComponent
        let temp = TrackerDesk.temporaryPath(for: path)
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try bytes.write(to: URL(fileURLWithPath: temp), options: .withoutOverwriting)
            if let mode {
                try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: temp)
            }
        } catch {
            unlink(temp)
            throw TrackerRefusal.workflowWriteFailed("could not write \(name)")
        }
        return temp
    }

    private static func failure(_ path: String, _ error: Int32) -> TrackerRefusal {
        .workflowWriteFailed(
            "could not write \((path as NSString).lastPathComponent): \(String(cString: strerror(error)))")
    }
}
