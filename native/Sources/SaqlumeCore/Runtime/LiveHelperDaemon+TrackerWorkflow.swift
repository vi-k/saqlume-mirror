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
            try TrackerWorkflowFiles.create(TrackerWorkflowStandard.text(language), at: user)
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
            let text = TrackerWorkflowMarkdown.overlayTemplate(
                over: over, forProject: true, language: language)
            path = try await changeProjectWorkflow(main, .copyWorkflow(text: text, extends: true))
        case .resetUser:
            try TrackerWorkflowFiles.remove(at: user)
        case .replaceWithStandard(.user):
            try TrackerWorkflowFiles.replace(TrackerWorkflowStandard.text(language), at: user)
            path = user
        case .copyToProject:
            let main = try Self.named(main)
            // What applies now: the owner's file read as it is, or the
            // standard in the app's language. A project file there, whether
            // it applies or not, is never written over.
            let choice = source.choose(project: URL(fileURLWithPath: main), language: language)
            let text: String
            switch choice.origin {
            case .project:
                throw TrackerRefusal.workflowExists
            case .user where choice.base != nil:
                // An addition has no copy of its own to give: the project's
                // file is the composed order, or it would lie over the same
                // addition and say its paragraphs twice.
                let owners = source.choose(project: nil, language: language)
                text = TrackerWorkflowMarkdown.render(owners.workflow, language: language, note: nil)
                // A composed order may not fit in one file (task 169's
                // review): a copy that does not read is not written.
                if case .failure(let issue) = TrackerWorkflow.parse(text) {
                    throw TrackerRefusal.workflowWriteFailed(
                        "the composed workflow does not read as one file: \(issue.message)")
                }
            case .user:
                guard let read = try? String(contentsOfFile: user, encoding: .utf8) else {
                    throw TrackerRefusal.workflowWriteFailed("could not read workflow.md")
                }
                text = read
            case .standard:
                text = TrackerWorkflowStandard.text(language)
            }
            path = try await changeProjectWorkflow(main, .copyWorkflow(text: text))
        case .forgetProject:
            _ = try await changeProjectWorkflow(try Self.named(main), .forgetWorkflow)
        case .replaceWithStandard(.project):
            path = try await changeProjectWorkflow(
                try Self.named(main), .replaceWorkflow(text: TrackerWorkflowStandard.text(language)))
        case let .stageNote(note, stage, key, text):
            path = try await noteStage(
                try Self.named(main), note, stage: stage, key: key, text: text, source: source, language: language)
        }
        // The owner's file changed: every list the window reads carries the
        // workflow again, without waiting for a sampling cycle.
        await noticeTrackerWorkflowChange()
        var payload = Self.workflowFilesAnswer(
            source.choose(project: main.map { URL(fileURLWithPath: $0) }, language: language))
        if let path { payload["path"] = .string(path) }
        return HelperRouteResponse(type: "tracker_workflow", payload: payload)
    }

    /// A press on the notes of the project's task stage `stage` (task 103):
    /// the project's file changed by `TrackerWorkflowNotes` through its desk,
    /// made as an addition over what applies without it when there is none.
    /// A file there that does not apply takes no note (`workflowBroken`):
    /// the note would reach no session; nor does a change after which it
    /// would not apply. Answers where the file is.
    private func noteStage(
        _ main: String, _ note: TrackerWorkflowNotes.Action, stage: String, key: TrackerWorkflowNotes.Key,
        text: String?, source: TrackerWorkflowSource, language: AppLanguage.Resolved
    ) async throws -> String {
        let project = URL(fileURLWithPath: main)
        let choice = source.choose(project: project, language: language)
        let file = main + "/" + TrackerScan.folderName + "/" + TrackerDesk.workflowFile
        try TrackerWorkflowFiles.refuseALink(at: file)
        // Read once: the desk writes only over these very bytes, a byte
        // order mark the text loses included (review of task 162).
        let bytes = FileManager.default.contents(atPath: file)
        let was = bytes.flatMap { String(data: $0, encoding: .utf8) }
        // A file that is there but does not read is not missing: no file is
        // made in its place (review of task 103, finding 17).
        if was != nil || FileManager.default.fileExists(atPath: file), choice.origin != .project {
            let problem = choice.files.first { $0.origin == .project }?.problem
            throw TrackerRefusal.workflowBroken(
                problem.map { "line \($0.line): \($0.message)" } ?? "it does not apply")
        }
        guard let cycle = choice.workflow.cycles[.task], let target = cycle.stage(stage) else {
            throw TrackerRefusal.workflowChanged
        }
        let below = source.choose(project: nil, language: language).workflow
        let before = was ?? TrackerWorkflowMarkdown.overlayTemplate(over: below, forProject: true, language: language)
        let after: String
        switch note {
        case .add:
            // As the feed writes a time, with its offset; with the returns
            // of its minute the feed has now (task 163).
            let desk = try await trackerDesk(for: main)
            let zone = desk.zone
            let added = TrackerWorkflowNotes.stamp(dependencies.clock(), zone: desk.writingZone)
            let index = await desk.listing().index
            let root = desk.root
            let seen = await Task.detached {
                Self.returnsSeen(to: stage, at: added, index: index, root: root, cycle: cycle, zone: zone)
            }.value
            after = try TrackerWorkflowNotes.adding(
                text ?? "", key: key, added: added, seen: seen, stage: target, to: before, language: language)
        case .drop:
            after = try TrackerWorkflowNotes.dropping(key, stage: target, from: before)
        case .dismiss:
            after = try TrackerWorkflowNotes.dismissing(key, stage: target, in: before, language: language)
        }
        if after == was { return file }
        let applies: Result<TrackerWorkflow, TrackerWorkflowIssue> =
            switch TrackerWorkflowDocument.parse(after) {
            case let .success(.full(workflow)): .success(workflow)
            case let .success(.overlay(overlay)): overlay.applied(to: below)
            case let .failure(issue): .failure(issue)
            }
        if case let .failure(issue) = applies {
            throw TrackerRefusal.workflowBroken("after the change, line \(issue.line): \(issue.message)")
        }
        return try await changeProjectWorkflow(
            main, .noteStage(stage: stage, task: key.task, action: note, was: bytes, text: after))
    }

    /// The project an action about a project names; the decoding has made
    /// sure there is one.
    private static func named(_ project: String?) throws -> String {
        guard let project else { throw HelperRouteValidationError.invalidPayload }
        return project
    }

    /// `change` of the project's `.tracker/workflow.md` through its desk and
    /// a commit of its tracker; answers where the file is. A project without
    /// a tracker has nowhere to keep one (`tracker_missing`), and no
    /// `.tracker` is made for it.
    private func changeProjectWorkflow(_ project: String, _ change: TrackerChange) async throws -> String {
        let desk = try await trackerDesk(for: project)
        guard await desk.listing().index.exists else { throw TrackerRefusal.noTracker }
        let (index, revision) = try await desk.applying(change)
        await noteTrackerRevision(project: index.project, revision: revision)
        return desk.root + "/" + TrackerDesk.workflowFile
    }

    /// What `describe` answers: the workflow that applies, every file looked
    /// at in search order — the project's, the owner's, the standard — with
    /// its version and why it is passed over, and whether the standard is
    /// newer than the copy that applies.
    static func workflowFilesAnswer(_ choice: TrackerWorkflowChoice) -> [String: JSONValue] {
        func issue(_ issue: TrackerWorkflowIssue) -> JSONValue {
            .object(["line": .number(Double(issue.line)), "message": .string(issue.message)])
        }
        return [
            "origin": .string(choice.origin.rawValue),
            "files": .array(choice.files.map { file in
                .object([
                    "origin": .string(file.origin.rawValue),
                    "path": .string(file.path),
                    "exists": .bool(file.exists),
                    "version": file.version.map { .number(Double($0)) } ?? .null,
                    "problem": file.problem.map(issue) ?? .null,
                    "warnings": .array(file.warnings.map(issue)),
                    "extends": .bool(file.extends),
                ])
            }),
            "standard_is_newer": .bool(choice.standardIsNewer),
            // What an addition that applies lies over, and the full copy
            // that is of an older standard: the origin, or null.
            "base": choice.base.map { .string($0.rawValue) } ?? .null,
            "outdated": choice.outdated.map { .string($0.rawValue) } ?? .null,
        ]
    }

    /// Looks at the owner's workflow file and the app's language, which no
    /// watch of a tracker hears: when either changed since the last look,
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
        let seen = TrackerWorkflowStamp(
            userFile: Self.stamp(of: trackerWorkflowSource().userFile.path),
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
        await publish(current.replacingTrackers(trackerEntries, workflowMark: trackerState.workflowMark))
    }

    /// Looks at each watched tracker's `.tracker/workflow.md` as the source
    /// reads it, through a link: a link may lead outside the tracker, where
    /// its watch hears no edit (review 2026-12-02, M8). A changed file has
    /// the desk read its folder again, a new revision when its index changed
    /// with it; the first look at a desk only remembers. The desks are told
    /// apart from the caller, as `noticeTrackerWorkflowChange` tells them.
    private func noticeProjectWorkflowChanges() {
        var moved: [TrackerDesk] = []
        for (project, desk) in trackerState.desks where trackerState.watches[project] != nil {
            let seen = Self.stamp(of: desk.root + "/" + TrackerDesk.workflowFile)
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
