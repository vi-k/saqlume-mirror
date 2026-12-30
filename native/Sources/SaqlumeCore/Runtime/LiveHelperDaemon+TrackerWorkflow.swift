#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// The window's route to the workflow files (`tracker_workflow`): the Settings
// card's look at the owner's own file and the standard, and the tracker's ⋯
// over a project's copy. See «Файл порядка работы» and «Окно» of
// `docs/records/2026-11-30-tracker-stages-design.md`.

extension LiveHelperDaemon {
    /// Looks at the workflow files or changes one, for the owner's window
    /// alone. Every answer says what the files are after the action, as
    /// `describe` does, and the actions that leave a file to open say where
    /// it is (`path`). The owner's file is written here; the project's only
    /// by its desk, as a change committed to the tracker's history.
    func trackerWorkflowFiles(
        project: String?, action: TrackerWorkflowAction, context: RequestContext
    ) async throws -> HelperRouteResponse {
        guard try await passesOwnersLocks(context) else { throw TrackerRouteRefusal.ownerOnly }
        let main = try project.map { path -> String in
            guard let main = Self.trackerProject(of: path) else { throw TrackerRouteRefusal.notAProject }
            return main
        }
        let source = trackerWorkflowSource()
        let language = resolvedLanguage()
        let user = source.userFile.path
        var path: String?
        var key: TrackerTypeKey?
        switch action {
        case .describe:
            break
        case .showStandard:
            do {
                path = try source.materializeStandard(language).path
            } catch {
                throw TrackerRefusal.workflowWriteFailed("could not write workflow-standard.md")
            }
        case .editUser:
            do {
                try TrackerWorkflowFiles.create(
                    TrackerWorkflowMarkdown.overlayTemplate(
                        over: TrackerWorkflowChoice.standard(language).workflow,
                        forProject: false, language: language),
                    at: user)
            } catch TrackerRefusal.workflowExists {
                // The owner's own is there: it opens as it is.
            }
            path = user
        case .copyUser:
            try TrackerWorkflowFiles.create(TrackerWorkflowStandard.copyText(language), at: user)
            path = user
        case .showEffective:
            let project = main.map { URL(fileURLWithPath: $0) }
            do {
                path = try source.materializeEffective(project: project, language: language).path
            } catch {
                // The file of the project's own, or the one outside any.
                let name = source.effectiveFile(for: project).lastPathComponent
                throw TrackerRefusal.workflowWriteFailed("could not write \(name)")
            }
        case .extendProject:
            let main = try Self.named(main)
            // Over what applies without the project's file: the owner's, or
            // the standard. The desk never writes over a file there.
            let over = source.choose(project: nil, language: language).workflow
            let template = TrackerWorkflowMarkdown.overlayTemplate(
                over: over, forProject: true, language: language)
            let (text, was) = try Self.withSetup(template, main, alone: true, source: source, language: language)
            path = try await changeProjectWorkflow(main, .copyWorkflow(text: text, extends: true, was: was))
        case .resetUser:
            try TrackerWorkflowFiles.remove(at: user)
        case .replaceWithStandard(.user):
            try TrackerWorkflowFiles.replace(TrackerWorkflowStandard.copyText(language), at: user)
            path = user
        case .copyToProject:
            let main = try Self.named(main)
            // What applies now: the owner's file read as it is, or the
            // standard in the app's language. A project file there, whether
            // it applies or not, is never written over, but one of the
            // project's setup alone, which the copy carries (task 533).
            let choice =
                Self.setup(of: main, source: source, language: language).alone
                ? source.chooseWithoutOwnFile(project: URL(fileURLWithPath: main), language: language)
                : source.choose(project: URL(fileURLWithPath: main), language: language)
            // The feature from a file of types of its own, the owner's
            // `types/feature.md` or the project's: the copy's task heading
            // takes no stages, which would stand above that file and change
            // what every type goes by (review of task 424, round 1, finding
            // 2). The files of types stay where they are.
            let ownFeature = choice.type(.feature)?.chain.first.map { $0.typeFile && $0.origin != .standard } ?? false
            let text: String
            switch choice.origin {
            case .project:
                throw TrackerRefusal.workflowExists
            case .user where choice.base != nil || ownFeature:
                // An addition has no copy of its own to give: the project's
                // file is the composed order, or it would lie over the same
                // addition and say its paragraphs twice. A full file whose
                // task stages the owner's feature file passes over is
                // written without them.
                let owners = source.choose(project: nil, language: language)
                var workflow = owners.workflow
                if ownFeature {
                    // The list stands on the task heading with no stage:
                    // without it the heading would not be written at all.
                    // Its look is the feature file's, not the heading's.
                    workflow = TrackerWorkflow(
                        version: workflow.version, firstThing: workflow.firstThing,
                        cycles: workflow.cycles.filter { $0.key != .task }, releases: workflow.releases,
                        warnings: workflow.warnings, offered: workflow.offered ?? owners.offered, taskLook: nil,
                        epicFields: workflow.epicFields, noTask: workflow.noTask)
                }
                text = TrackerWorkflowMarkdown.render(workflow, language: language, note: nil)
                // A composed order may not fit in one file (task 169's
                // review): a copy that does not read is not written.
                if case .failure(let issue) = TrackerWorkflow.parse(text) {
                    throw TrackerRefusal.workflowWriteFailed(
                        "the composed workflow does not read as one file: \(issue.message)")
                }
            case .user:
                // The owner's file as it is, its byte order mark included.
                guard let bytes = FileManager.default.contents(atPath: user), let read = Self.text(bytes) else {
                    throw TrackerRefusal.workflowWriteFailed("could not read workflow.md")
                }
                text = read
            case .standard:
                text = ownFeature ? TrackerWorkflowStandard.text(language) : TrackerWorkflowStandard.copyText(language)
            }
            // The icon of its own the copy's task heading names lies in the
            // owner's folder of types; the project's feature looks for it in
            // the project's (task 424). The owner's files of types stay.
            let types = source.userFile.deletingLastPathComponent().appendingPathComponent(TrackerScan.typesFolder)
            let icon = Self.copiedTaskIcon(of: text, from: types.path, tracker: SaqlumeFolder.tracker(main))
            let (copy, was) = try Self.withSetup(text, main, alone: true, source: source, language: language)
            path = try await changeProjectWorkflow(main, .copyWorkflow(text: copy, icon: icon, was: was))
        case .forgetProject:
            let main = try Self.named(main)
            let setup = Self.setup(of: main, source: source, language: language)
            if let was = setup.bytes, let text = TrackerWorkflowSetup.alone(setup.sections) {
                // The project's short name and repositories are no part of
                // its order of work: they stay (task 533).
                if !setup.alone { _ = try await changeProjectWorkflow(main, .keepSetup(was: was, text: text)) }
            } else {
                _ = try await changeProjectWorkflow(main, .forgetWorkflow)
            }
        case .replaceWithStandard(.project):
            let main = try Self.named(main)
            let (text, was) = try Self.withSetup(
                TrackerWorkflowStandard.copyText(language), main, alone: false, source: source, language: language)
            path = try await changeProjectWorkflow(main, .replaceWorkflow(text: text, was: was))
        case let .shortName(name):
            path = try await setShortName(try Self.named(main), name, source: source, language: language)
        case let .stageNote(note, stage, key, text):
            path = try await noteStage(
                try Self.named(main), note, stage: stage, key: key, text: text, source: source, language: language)
        case let .newType(name, base, sign, colour, icon):
            (key, path) = try await newTrackerType(
                try Self.named(main), name: name, base: base, sign: sign, colour: colour, icon: icon, source: source,
                language: language)
        case let .typeLook(type, sign, colour, icon):
            (key, path) = try await setTrackerTypeLook(
                try Self.named(main), key: type, sign: sign, colour: colour, icon: icon, source: source,
                language: language)
        case let .typeUse(type):
            return HelperRouteResponse(
                type: "tracker_workflow",
                payload: try await trackerTypeUse(try Self.named(main), key: type, source: source, language: language))
        case let .dropType(type, to, erase):
            try await dropTrackerType(
                try Self.named(main), key: type, to: to, erase: erase, source: source, language: language)
            key = type
        case let .offerType(type):
            try await offerTrackerType(try Self.named(main), key: type, source: source, language: language)
            key = type
        case let .defaultType(type):
            try await makeTrackerTypeDefault(try Self.named(main), key: type, source: source, language: language)
            key = type
        }
        // The owner's file changed: every list the window reads carries the
        // workflow again, without waiting for a sampling cycle.
        await noticeTrackerWorkflowChange()
        let choice = source.choose(project: main.map { URL(fileURLWithPath: $0) }, language: language)
        // What the disk has of the repositories the project lists is git's to
        // say, and is asked for the owner's look alone (task 469).
        var missing: [TrackerWorkflowIssue] = []
        if let main, choice.repositories != nil {
            missing = await Task.detached { ProjectRepositories(project: main, choice: choice).problems() }.value
        }
        // Under a file of the project's setup alone the order of work is the
        // shared one, and the answer says so (task 533).
        let setup = main.map { Self.setup(of: $0, source: source, language: language) }
        let applies =
            setup?.alone == true
            ? main.map { source.chooseWithoutOwnFile(project: URL(fileURLWithPath: $0), language: language) } : nil
        var payload = Self.workflowFilesAnswer(choice, repositories: missing, applies: applies)
        payload["setup"] = .bool(setup?.alone == true)
        payload["keeps_setup"] = .bool(setup?.sections.isEmpty == false)
        if let path { payload["path"] = .string(path) }
        // The type a new type or a new look of one is of (task 424).
        if let key { payload["key"] = .string(key.rawValue) }
        return HelperRouteResponse(type: "tracker_workflow", payload: payload)
    }

    /// The setup of the project [main] (`TrackerWorkflowSetup`, task 533) in
    /// its `.saqlume/tracker/workflow.md` as it is now: the file's bytes, whether it
    /// is of the setup alone and applies, and the sections. A link, whose
    /// file is the owner's to change, a file that is no text and none have
    /// no setup.
    private static func setup(
        of main: String, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) -> (bytes: Data?, alone: Bool, sections: [[String]]) {
        let path = SaqlumeFolder.path(of: TrackerDesk.workflowFile, in: main)
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_size <= TrackerWorkflow.maximumBytes,
            let bytes = FileManager.default.contents(atPath: path), let text = text(bytes)
        else { return (nil, false, []) }
        return (bytes, TrackerWorkflowSetup.isAlone(text), TrackerWorkflowSetup.sections(of: text))
    }

    /// [text], an order of work for the project [main], with the setup of
    /// its file, and the bytes that file is to be written over by; the text
    /// alone and nil for a file without. [alone]: only a file of the setup
    /// alone gives it, as any other is never written over (`workflowExists`
    /// of the desk). Refused (`workflowBroken`) when the project's short
    /// name, fields or repositories would come out others.
    private static func withSetup(
        _ text: String, _ main: String, alone: Bool, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) throws -> (text: String, was: Data?) {
        let setup = setup(of: main, source: source, language: language)
        guard let was = setup.bytes, setup.alone || (!alone && !setup.sections.isEmpty) else { return (text, nil) }
        let after = TrackerWorkflowSetup.adding(setup.sections, to: text)
        guard let kept = TrackerWorkflowSetup.alone(setup.sections) else { return (after, was) }
        // As the sections say it by themselves: a file that does not apply
        // says nothing now.
        let project = URL(fileURLWithPath: main)
        let path = SaqlumeFolder.path(of: TrackerDesk.workflowFile, in: main)
        let before = source.choose(project: project, language: language, replacing: path, by: kept)
        let then = source.choose(project: project, language: language, replacing: path, by: after)
        guard then.origin == .project else {
            let issue = then.files.first { $0.origin == .project }?.problem
            throw TrackerRefusal.workflowBroken(
                "after the change, " + (issue.map { "line \($0.line): \($0.message)" } ?? "workflow.md does not apply"))
        }
        guard then.sessions?.name == before.sessions?.name,
            then.sessions?.fields ?? [] == before.sessions?.fields ?? [],
            repositories(then) == repositories(before)
        else {
            throw TrackerRefusal.workflowBroken(
                "after the change, the project's short name or repositories would not read as they do")
        }
        return (after, was)
    }

    private static func repositories(_ choice: TrackerWorkflowChoice) -> [[String?]] {
        (choice.repositories?.rows ?? []).map { [$0.path, $0.main] }
    }

    /// The project's short name set to [name], nil to take it away (task
    /// 533), by `TrackerWorkflowSetup.naming`, one commit of its tracker. A
    /// file that does not apply takes none (`workflowBroken`): the name
    /// would reach no session; nor does a change after which the name, or a
    /// type that applied, would come out another. The directory of projects
    /// is read again at once, so that the words of other projects know the
    /// new name. Answers where the file is.
    private func setShortName(
        _ main: String, _ name: String?, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) async throws -> String {
        let project = URL(fileURLWithPath: main)
        let path = SaqlumeFolder.path(of: TrackerDesk.workflowFile, in: main)
        try TrackerWorkflowFiles.refuseALink(at: path)
        // Read once: the desk writes only over these very bytes.
        let bytes = FileManager.default.contents(atPath: path)
        let was = bytes.flatMap(Self.text)
        let choice = source.choose(project: project, language: language)
        if was != nil || FileManager.default.fileExists(atPath: path), choice.origin != .project {
            let problem = choice.files.first { $0.origin == .project }?.problem
            throw TrackerRefusal.workflowBroken(
                problem.map { "line \($0.line): \($0.message)" } ?? "it does not apply")
        }
        let after: String?
        switch TrackerWorkflowSetup.naming(was, name: name, language: language) {
        case .same:
            guard await (try trackerDesk(for: main)).listing().index.exists else { throw TrackerRefusal.noTracker }
            return path
        case .commented:
            throw TrackerRefusal.workflowWriteFailed(
                "the heading of the sessions' names in workflow.md holds a comment; change the name by hand")
        case let .text(text): after = text
        case .remove: after = nil
        }
        let then =
            after.map { source.choose(project: project, language: language, replacing: path, by: $0) }
            ?? source.chooseWithoutOwnFile(project: project, language: language)
        try Self.keepsTheTypes(choice, then, workflow: after != nil)
        guard then.sessions?.name == name, then.sessions?.fields ?? [] == choice.sessions?.fields ?? [],
            Self.repositories(then) == Self.repositories(choice)
        else {
            throw TrackerRefusal.workflowBroken("after the change, the project's short name would not read as set")
        }
        let written = try await changeProjectWorkflow(main, .shortName(name, was: bytes, text: after))
        await refreshTrackerDirectory([main])
        return written
    }

    /// A press on the notes of the project's task stage `stage` (task 103):
    /// a project's file changed by `TrackerWorkflowNotes` through its desk.
    /// The stage is looked for in the cycle of the type of the return's task
    /// (task 424); a task that goes by no cycle is refused as the desk
    /// refuses it (`typeUnknown`). A rule goes into the project's file of the
    /// type whose stage it is (`noteFile`); a rule taken out, or a return let
    /// go that is a rule already, in the file where it stands. A file there
    /// that does not apply takes no note (`workflowBroken`): the note would
    /// reach no session; nor does a change after which a type that applied
    /// would not. Answers where the file is.
    private func noteStage(
        _ main: String, _ note: TrackerWorkflowNotes.Action, stage: String, key: TrackerWorkflowNotes.Key,
        text: String?, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) async throws -> String {
        let project = URL(fileURLWithPath: main)
        let choice = source.choose(project: project, language: language)
        let desk = try await trackerDesk(for: main)
        let index = await desk.listing().index
        // The return's task, live or in the archive: its type's cycle.
        let type: TrackerTaskType?
        if let item = index.items.first(where: { $0.number == key.task && $0.kind == .task && !$0.duplicate }) {
            type = item.type
        } else {
            type = index.archive?.rows.first { $0.number == key.task && $0.kind == .task }?.type
        }
        let typeKey =
            type
            ?? (choice.type(.feature)?.offered == true && choice.workflow.cycles[.task] != nil
                ? .feature : choice.types.first { $0.offered }?.key)
        guard let cycle = TrackerDesk.cycle(of: .task, type: type, in: choice), let typeKey,
            let typed = choice.type(typeKey)
        else { throw TrackerDesk.typeUnknown(key.task, type: type, in: choice) }
        guard let target = cycle.stage(stage) else { throw TrackerRefusal.workflowChanged }

        let files = Self.noteFiles(project, choice)
        let place: NoteFile
        switch note {
        case .add:
            place = try Self.noteFile(of: target, typed, project: project, choice: choice, language: language)
        case .drop:
            guard let found = files.first(where: { $0.marks(of: target).rules.contains { $0.key == key } }) else {
                throw TrackerRefusal.workflowChanged
            }
            place = found
        case .dismiss:
            place =
                try files.first { $0.marks(of: target).knows(key) }
                ?? Self.noteFile(of: target, typed, project: project, choice: choice, language: language)
        }
        let file = place.path
        try TrackerWorkflowFiles.refuseALink(at: file)
        // Read once: the desk writes only over these very bytes (review of
        // task 162), and the text keeps their byte order mark, which
        // `String(data:encoding:)` drops: the file written back would lose
        // it.
        let bytes = FileManager.default.contents(atPath: file)
        let was = bytes.flatMap(Self.text)
        // A file that is there but does not read is not missing: no file is
        // made in its place (review of task 103, finding 17).
        if was != nil || FileManager.default.fileExists(atPath: file), let problem = Self.notApplying(place, choice) {
            throw TrackerRefusal.workflowBroken(problem)
        }
        // The mark is no line's: the notes go in without it, and it goes
        // back in front.
        let mark = was?.hasPrefix("\u{FEFF}") == true ? "\u{FEFF}" : ""
        let before: String
        if let was {
            before = String(was.dropFirst(mark.count))
        } else if place.kind == .workflow {
            let below = source.choose(project: nil, language: language).workflow
            before = TrackerWorkflowMarkdown.overlayTemplate(over: below, forProject: true, language: language)
        } else {
            // A type's file of its own: an addition over the same type below.
            before = TrackerWorkflowDocument.extendsMark + "\n"
        }
        let changed: String
        switch note {
        case .add:
            // As the feed writes a time, with its offset; with the returns
            // of its minute the feed has now (task 163).
            let zone = desk.zone
            let added = TrackerWorkflowNotes.stamp(dependencies.clock(), zone: desk.writingZone)
            let root = desk.history
            let names = trackerMentions(in: index.project)()
            let seen = await Task.detached {
                Self.returnsSeen(to: stage, at: added, index: index, root: root, cycle: cycle, zone: zone, by: names)
            }.value
            changed = try TrackerWorkflowNotes.adding(
                text ?? "", key: key, added: added, seen: seen, stage: target, to: before, kind: place.kind,
                language: language)
        case .drop:
            changed = try TrackerWorkflowNotes.dropping(key, stage: target, from: before, kind: place.kind)
        case .dismiss:
            changed = try TrackerWorkflowNotes.dismissing(
                key, stage: target, in: before, kind: place.kind, language: language)
        }
        let after = mark + changed
        if after == was { return file }
        // What applies with the file changed: the file itself, and every
        // type that applied before.
        let then = source.choose(project: project, language: language, replacing: file, by: after)
        // The file itself still applies: a type's file that would not read,
        // one past the bytes a file may have among them, leaves its type to
        // the files below it without a word (review of task 424, round 1,
        // finding 5).
        if let problem = Self.notApplying(place, then) {
            throw TrackerRefusal.workflowBroken("after the change, " + problem)
        }
        for one in choice.types where one.cycle != nil && then.type(one.key)?.cycle == nil {
            let problem = then.type(one.key)?.problem ?? TrackerTypeBuild.noFile(one.key)
            throw TrackerRefusal.workflowBroken("after the change, \(problem)")
        }
        return try await changeProjectWorkflow(
            main, .noteStage(stage: stage, task: key.task, action: note, was: bytes, text: after, file: place.relative),
            file: place.relative)
    }

    /// A project's file a stage's notes are written in: its path, the same
    /// relative to `.saqlume/tracker/`, and how its stages stand in it.
    private struct NoteFile {
        let path: String
        let relative: String
        let kind: TrackerWorkflowNotes.Kind

        /// The marks of [stage] in the file as it is now; none when it is
        /// not there or no text.
        func marks(of stage: TrackerStage) -> TrackerWorkflowNotes.Marks {
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return .init() }
            return TrackerWorkflowNotes.marks(in: text, stage: stage, kind: kind)
        }
    }

    private static func trackerFolder(_ project: URL) -> URL {
        URL(fileURLWithPath: SaqlumeFolder.tracker(project.path))
    }

    private static func workflowNoteFile(_ project: URL) -> NoteFile {
        NoteFile(
            path: trackerFolder(project).appendingPathComponent(TrackerDesk.workflowFile).path,
            relative: TrackerDesk.workflowFile, kind: .workflow)
    }

    private static func typeNoteFile(_ project: URL, _ key: TrackerTypeKey) -> NoteFile {
        NoteFile(
            path: trackerFolder(project).appendingPathComponent("types").appendingPathComponent("\(key).md").path,
            relative: "types/\(key).md", kind: .type)
    }

    /// The project's files a stage's marks may stand in: its `workflow.md`,
    /// then its files of types, by name.
    private static func noteFiles(_ project: URL, _ choice: TrackerWorkflowChoice) -> [NoteFile] {
        let folder = trackerFolder(project).appendingPathComponent("types").path
        let keys = choice.typeFiles.compactMap { file -> TrackerTypeKey? in
            guard file.origin == .project, (file.path as NSString).deletingLastPathComponent == folder else {
                return nil
            }
            let name = (file.path as NSString).lastPathComponent
            guard name.hasSuffix(".md") else { return nil }
            return TrackerTypeKey(rawValue: String(name.dropLast(3)))
        }
        return [workflowNoteFile(project)] + keys.sorted { $0.rawValue < $1.rawValue }.map { typeNoteFile(project, $0) }
    }

    /// The project's file a rule of [stage] of [type]'s cycle goes into
    /// (task 424). The type whose stage it is: the first of [type]'s chain
    /// whose file has a section of the stage or is a full one — so a type
    /// over another without a section of its own gives its base's. The
    /// project's file of that type in the chain takes it, an addition or a
    /// full one with the section; with none, the feature's goes into
    /// `workflow.md` as before, made as an addition when there is none,
    /// unless the project has `types/feature.md` or a full `workflow.md`
    /// with no task stages; any other into a new `types/<key>.md`.
    private static func noteFile(
        of stage: TrackerStage, _ type: TrackerTypeChoice, project: URL, choice: TrackerWorkflowChoice,
        language: AppLanguage.Resolved
    ) throws -> NoteFile {
        let chain = type.chain
        var owner = chain.last?.key ?? type.key
        for link in chain {
            if !link.addition {
                owner = link.key
                break
            }
            let text =
                link.origin == .standard
                ? (link.typeFile ? TrackerWorkflowStandard.typeText(link.key, language) : nil)
                : try? String(contentsOfFile: link.path, encoding: .utf8)
            if let text,
                TrackerWorkflowNotes.hasSection(of: stage, in: text, kind: link.typeFile ? .type : .workflow)
            {
                owner = link.key
                break
            }
        }
        if let link = chain.first(where: { $0.key == owner && $0.origin == .project }) {
            let workflow = workflowNoteFile(project)
            return link.typeFile ? typeNoteFile(project, owner) : workflow
        }
        let own = typeNoteFile(project, owner)
        guard owner == .feature else { return own }
        var info = stat()
        if lstat(own.path, &info) == 0 { return own }
        let workflow = choice.files.first { $0.origin == .project }
        // A full file of the project that applies has no task stages: it is
        // not the feature's.
        if workflow?.exists == true, choice.origin == .project, workflow?.extends == false { return own }
        return workflowNoteFile(project)
    }

    /// Why [file], which is there, takes no note: it does not apply; nil
    /// when it does.
    private static func notApplying(_ file: NoteFile, _ choice: TrackerWorkflowChoice) -> String? {
        guard file.kind == .type else {
            guard choice.origin != .project else { return nil }
            let problem = choice.files.first { $0.origin == .project }?.problem
            return problem.map { "line \($0.line): \($0.message)" } ?? "it does not apply"
        }
        let name = (file.path as NSString).lastPathComponent
        if let entry = choice.typeFiles.first(where: { $0.path == file.path }), let problem = entry.problem {
            return "types/\(name), line \(problem.line): \(problem.message)"
        }
        guard let key = TrackerTypeKey(rawValue: String(name.dropLast(3))), let type = choice.type(key) else {
            return "it does not apply"
        }
        return type.cycle == nil ? (type.problem ?? "it does not apply") : nil
    }

    /// The project an action about a project names; the decoding has made
    /// sure there is one.
    private static func named(_ project: String?) throws -> String {
        guard let project else { throw HelperRouteValidationError.invalidPayload }
        return project
    }

    /// `change` of the project's `.saqlume/tracker/workflow.md`, or of its [file]
    /// relative to `.saqlume/tracker/`, through its desk and a commit of its
    /// tracker; answers where the file is. A project without
    /// a tracker has nowhere to keep one (`tracker_missing`), and no
    /// `.saqlume/tracker` is made for it.
    func changeProjectWorkflow(
        _ project: String, _ change: TrackerChange, file: String = TrackerDesk.workflowFile
    ) async throws -> String {
        let desk = try await trackerDesk(for: project)
        guard await desk.listing().index.exists else { throw TrackerRefusal.noTracker }
        let (index, revision) = try await desk.applying(change)
        await noteTrackerRevision(project: index.project, revision: revision)
        return desk.root + "/" + file
    }

    /// What `describe` answers: the workflow that applies, every file looked
    /// at in search order — the project's, the owner's, the standard — with
    /// its version and why it is passed over, and whether the standard is
    /// newer than the copy that applies. Each level's files of types follow
    /// its workflow file, in the same shape, with their `name` in the folder
    /// beside it, as `types/post.md` (task 424): what the build says of
    /// them — a sign not of the set, an icon that does not pass — reaches
    /// the window as a workflow file's does. A workflow file has no `name`.
    /// With what is wrong with the [repositories] the project's file lists.
    /// [applies] is the choice the order of work is of when it is not
    /// [choice], whose files are told: under a file of the setup alone.
    static func workflowFilesAnswer(
        _ choice: TrackerWorkflowChoice, repositories: [TrackerWorkflowIssue] = [],
        applies: TrackerWorkflowChoice? = nil
    ) -> [String: JSONValue] {
        let order = applies ?? choice
        func issue(_ issue: TrackerWorkflowIssue) -> JSONValue {
            .object(["line": .number(Double(issue.line)), "message": .string(issue.message)])
        }
        func entry(_ file: TrackerWorkflowFile, name: String? = nil) -> JSONValue {
            var fields: [String: JSONValue] = [
                "origin": .string(file.origin.rawValue),
                "path": .string(file.path),
                "exists": .bool(file.exists),
                "version": file.version.map { .number(Double($0)) } ?? .null,
                "problem": file.problem.map(issue) ?? .null,
                "warnings": .array(
                    (file.warnings + (file.origin == .project && name == nil ? repositories : [])).map(issue)),
                "extends": .bool(file.extends),
            ]
            if let name { fields["name"] = .string(name) }
            return .object(fields)
        }
        var files: [JSONValue] = []
        for file in choice.files {
            files.append(entry(file))
            let folder = (file.path as NSString).deletingLastPathComponent + "/"
            for type in choice.typeFiles where type.origin == file.origin {
                let name =
                    type.path.hasPrefix(folder)
                    ? String(type.path.dropFirst(folder.count)) : (type.path as NSString).lastPathComponent
                files.append(entry(type, name: name))
            }
        }
        return [
            "origin": .string(order.origin.rawValue),
            "files": .array(files),
            "standard_is_newer": .bool(order.standardIsNewer),
            // What an addition that applies lies over, and the full copy
            // that is of an older standard: the origin, or null.
            "base": order.base.map { .string($0.rawValue) } ?? .null,
            "outdated": order.outdated.map { .string($0.rawValue) } ?? .null,
        ]
    }

    /// Looks at the owner's workflow file, the owner's folder of types beside
    /// it and the app's language, which no watch of a tracker hears: when
    /// any changed since the last look,
    /// every tracker the window reads gets a new revision, and the window
    /// reads its list, and the workflow it carries, again. The first look
    /// only remembers. Each watched tracker's own workflow file is looked
    /// at too (`noticeProjectWorkflowChanges`). Asked on every sampling
    /// cycle, after a change of the settings, before a list is answered and
    /// after the window's own press.
    ///
    /// A change also moves the snapshot's `trackerWorkflowMark`, which the
    /// window's Settings card and workflow dialog read the files again by,
    /// whether a tracker is read or not; the snapshot goes out at once, as
    /// a cycle with the monitoring off publishes none — unless the caller
    /// publishes its own next (`publishing: false`): `update_settings` does,
    /// with the new settings, and a copy of the last snapshot sent before it
    /// would show the old ones meanwhile. The desks are told apart from the
    /// caller: one busy in git does not hold up a sampling cycle.
    func noticeTrackerWorkflowChange(publishing: Bool = true) async {
        noticeProjectWorkflowChanges()
        let userFile = trackerWorkflowSource().userFile
        let seen = TrackerWorkflowStamp(
            userFile: Self.stamp(of: userFile.path),
            userTypes: TrackerScan.folderFingerprint(
                of: userFile.deletingLastPathComponent().appendingPathComponent(TrackerScan.typesFolder).path),
            language: resolvedLanguage())
        let before = trackerState.workflowStamp
        trackerState.workflowStamp = seen
        guard let before, before != seen else { return }
        trackerState.workflowMark += 1
        let desks = trackerState.desks.compactMap { project, desk in
            trackerState.watches[project] == nil ? nil : desk
        }
        if !desks.isEmpty {
            Task {
                for desk in desks { await desk.workflowChanged() }
            }
        }
        guard publishing, let current = shared.snapshot() else { return }
        await publish(replacingTrackers(in: current))
    }

    /// Looks at each watched tracker's `.saqlume/tracker/workflow.md` as the source
    /// reads it, through a link: a link may lead outside the tracker, where
    /// its watch hears no edit (review 2026-12-02, M8); and at its
    /// `.saqlume/tracker/types/`, each file of a type and icon (task 424). A changed
    /// file has
    /// the desk read its folder again, a new revision when its index changed
    /// with it; the first look at a desk only remembers. The desks are told
    /// apart from the caller, as `noticeTrackerWorkflowChange` tells them.
    private func noticeProjectWorkflowChanges() {
        var moved: [TrackerDesk] = []
        for (project, desk) in trackerState.desks where trackerState.watches[project] != nil {
            let seen = TrackerProjectWorkflowStamp(
                workflowFile: Self.stamp(of: desk.root + "/" + TrackerDesk.workflowFile),
                typesFiles: TrackerScan.folderFingerprint(of: desk.root + "/" + TrackerScan.typesFolder))
            let before = trackerState.projectWorkflowStamps[project]
            trackerState.projectWorkflowStamps[project] = seen
            if let before, before != seen { moved.append(desk) }
        }
        guard !moved.isEmpty else { return }
        Task {
            for desk in moved { await desk.rescan() }
        }
    }

    /// The size, modification time (nanoseconds) and inode of the file
    /// `path` leads to, as the source reads it; nil when there is none.
    private static func stamp(of path: String) -> [Int64]? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        let nanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        return [Int64(info.st_size), nanoseconds, Int64(bitPattern: UInt64(info.st_ino))]
    }
}
