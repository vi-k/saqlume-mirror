import Foundation

/// A reviewer's brief from the tracker (task 388): what the desk records
/// for it as the task goes.
extension TrackerDesk {
    /// The stage whose first entry records where the work began.
    static let buildStage = "build"

    /// On the task's first step onto the build stage, the main branch's tip
    /// becomes its `start`: the base its review is counted from. Only the
    /// first: the owner's Return and a step back leave it, or a show merged
    /// into the main branch since would fall out of the review (design,
    /// round 3, finding 1). A task that entered the stage before this build
    /// gets none, and its brief says what that costs. A project outside git
    /// has no start.
    func writeStart(into doc: inout TrackerDocument, entering key: String, before: TrackerStageState) {
        guard key == Self.buildStage, doc.start == nil, !before.entered.contains(Self.buildStage) else { return }
        if let tip = ProjectGit.main(of: project)?.tip { doc.set("start", tip) }
    }

    /// A task back from the closed: one done is new work on what is merged
    /// already, and starts from the main branch's tip now; one dropped is
    /// the same unfinished work, its start kept (design, round 4,
    /// finding 2).
    func reopenStart(of row: TrackerArchiveRow, in doc: inout TrackerDocument) {
        guard row.status != .dropped else { return }
        doc.header.removeAll { $0.key == "start" }
        if let tip = ProjectGit.main(of: project)?.tip { doc.set("start", tip) }
    }

    /// The most documents a gate names.
    static let mostGateFiles = 20

    /// [names] as the documents of a task's gate (task 388): each a file of
    /// the task's own folder, as put_file names it, and not the task's own
    /// text; else `noGateFile` with the first that is none. Each once, in
    /// the order given.
    func gateFiles(_ names: [String], of item: TrackerItem) throws -> [String] {
        var out: [String] = []
        for name in names where !out.contains(name) {
            var folder: ObjCBool = false
            let path = absolute(item.folder + "/" + name)
            guard name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$"#, options: .regularExpression) != nil,
                !["task.md", "epic.md", "release.md", "notes.md"].contains(name),
                (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil,
                FileManager.default.fileExists(atPath: path, isDirectory: &folder), !folder.boolValue
            else { throw TrackerRefusal.noGateFile(item.number, name) }
            out.append(name)
        }
        return out
    }

    /// The documents [files] named handing over gate [stage], or stepping
    /// forward from it in auto: `gate_files` and a note the owner sees at
    /// the gate. On design none named are the files the stage's last brief
    /// reviewed; elsewhere none named takes the list away: no gate keeps
    /// another's.
    func nameGateFiles(
        _ files: [String]?, of item: TrackerItem, stage: String, in doc: inout TrackerDocument, by name: String,
        notes: inout [TrackerNote]
    ) throws {
        var files = files ?? []
        if files.isEmpty, stage == Self.designStage, let last = doc.briefs.last(where: { $0.stage == "design" }) {
            files = packageFiles(item, last.number).keys.filter { $0.hasPrefix("subject/") }
                .map { String($0.dropFirst("subject/".count)) }.sorted()
                .filter { exists(absolute(item.folder + "/" + $0)) }
        }
        guard !files.isEmpty else {
            doc.setKeys("gate_files", [])
            return
        }
        let named = try gateFiles(files, of: item)
        doc.setKeys("gate_files", named)
        notes.append(.gateFiles(stage: stage, files: named, by: name))
    }

    /// The documents named at gate [stage], recorded as passed: each file's
    /// blob as it is now, by which the tracker's history gives it back
    /// (`accepted_files`), `:auto` unless the owner accepted it. The list
    /// named goes: the next gate names its own. A file gone since is left
    /// out.
    func recordGateFiles(of stage: String, in doc: inout TrackerDocument, item: TrackerItem, byOwner: Bool) {
        let named = doc.gateFiles
        guard !named.isEmpty else { return }
        let length = TrackerHistory.head(root)?.count ?? 40
        let files = named.compactMap { name -> TrackerAcceptedFile? in
            guard let data = FileManager.default.contents(atPath: absolute(item.folder + "/" + name)) else {
                return nil
            }
            return TrackerAcceptedFile(
                stage: stage, name: name, blob: TrackerFolderContent.blobHash(data, hashLength: length),
                byOwner: byOwner)
        }
        doc.setAcceptedFiles(files, of: stage)
        doc.setKeys("gate_files", [])
    }

    // MARK: Giving a brief

    /// The stage of design, whose brief reviews the design's files.
    static let designStage = "design"

    /// `review_brief` (task 388): a new brief for a reviewer of task
    /// [number]'s stage, its package written into the task's `briefs/<N>/`,
    /// its number into the header and a note into the feed; `lastBrief`
    /// says which. Built again with the number and paths of the stage's
    /// last brief and the same byte for byte, it is that one, and nothing is
    /// written: a reviewer that fell is started again on it.
    func issueBrief(
        number: Int, by caller: TrackerAgent, folder: String, files: [String]?, workflow: TrackerWorkflowChoice,
        language: AppLanguage.Resolved, expecting: TrackerHeld?
    ) throws -> Bool {
        let place = try briefPlace(number: number, by: caller, workflow: workflow, expecting: expecting)
        let (item, file, _, doc, cycle, stage) = place
        let key = stage.id
        let isDesign = key == Self.designStage

        var subject: [String] = []
        if isDesign {
            guard let files, !files.isEmpty else { throw TrackerRefusal.briefFiles(number) }
            subject = try gateFiles(files, of: item)
        }
        var facts = try copyFacts(folder, task: number)
        facts.task = number
        facts.title = doc.title ?? item.title
        facts.stage = isDesign ? "design" : "review"
        facts.files = subject.map { "subject/" + $0 }
        if !isDesign {
            facts.round = Self.roundToHand(doc, stage: key)
            try reviewFacts(&facts, doc: doc, stage: key, cycle: cycle)
        }

        let about = briefAbout(of: item, doc: doc, cycle: cycle, language: language)
        var other = about.files
        other[TrackerBriefPackage.about] = Data(about.text.utf8)
        for name in subject {
            other["subject/" + name] = FileManager.default.contents(atPath: absolute(item.folder + "/" + name))
        }
        func package(_ n: Int) -> TrackerBriefPackage {
            var numbered = facts
            numbered.number = n
            return TrackerBriefPackage(
                brief: { TrackerBrief.text(numbered, additions: stage.brief, language: language, id: $0) },
                other: other)
        }

        // The same as the stage's last brief: that one again.
        if let last = doc.briefs.last(where: { $0.stage == facts.stage }) {
            let again = package(last.number)
            if packageFiles(item, last.number) == again.files {
                lastBrief = TrackerBriefIssued(number: last.number, id: again.id, folder: briefFolder(item, last.number))
                // Given again on an entry of the stage since: the feed says
                // so, or the hand-over would be marked as without one
                // (review of task 388, round 1, finding 8).
                guard !Self.briefSinceEntry(doc, stage: facts.stage) else { return false }
                try writing(into: item.folder) {
                    let out = TrackerFormat.appending(
                        entry(note: .briefGiven(last.number, stage: facts.stage, by: caller.name)), to: try read(file))
                    try commit(out, file: file, folder: item.folder)
                }
                return true
            }
        }
        let n = doc.nextBriefNumber
        let made = package(n)
        try writing(into: item.folder) {
            try writePackage(made, into: briefFolder(item, n))
            let now = try read(file)
            var changed = TrackerFormat.parse(now)
            guard !changed.headerBroken else { throw TrackerRefusal.headerBroken(number) }
            changed.setBriefs(changed.briefs + [TrackerBriefIssue(number: n, stage: facts.stage, commit: facts.commit)])
            let out = TrackerFormat.appending(
                entry(note: .briefGiven(n, stage: facts.stage, by: caller.name)),
                to: TrackerFormat.replacingHeader(in: now, with: changed))
            try commit(out, file: file, folder: item.folder)
        }
        lastBrief = TrackerBriefIssued(number: n, id: made.id, folder: briefFolder(item, n))
        return true
    }

    /// Where a brief of task [number] is given, the reviewer's or the
    /// judge's: the task with its file, and the stage it stands on, design or
    /// one that asks the results of rounds. Who hands the round's result
    /// gives its briefs: the holder, or the epic's lead a task nobody else
    /// holds.
    func briefPlace(
        number: Int, by caller: TrackerAgent, workflow: TrackerWorkflowChoice, expecting: TrackerHeld?
    ) throws -> (
        item: TrackerItem, file: String, text: String, doc: TrackerDocument, cycle: TrackerCycle, stage: TrackerStage
    ) {
        let item = try item(number)
        guard !item.isEpic, !item.isRelease else { throw TrackerRefusal.noSuchItem(number) }
        let (file, text, doc) = try readHeader(of: item)
        if doc.status == .done || doc.status == .dropped { throw TrackerRefusal.closed(number) }
        let held = doc.held
        if let held, !isHeld(held, by: caller), held != expecting { throw TrackerRefusal.taken(number) }
        let may = isHeld(held, by: caller)
            || (isHeld(epicDoc(of: item)?.held, by: caller) && (held == nil || held == expecting))
        guard may, doc.status == .working || doc.status == .review else { throw TrackerRefusal.notHeld(number) }
        guard let cycle = Self.cycle(of: item, in: workflow), let key = doc.stage, let stage = cycle.stage(key),
            key == Self.designStage || stage.limits.findings
        else { throw TrackerRefusal.noReviewHere(number, doc.stage ?? "") }
        return (item, file, text, doc, cycle, stage)
    }

    /// The round of [stage] post_review takes next: the open one, or else
    /// the one after. A task from before findings has its round under way
    /// open, as agentReview counts it.
    static func roundToHand(_ doc: TrackerDocument, stage: String) -> Int {
        let begun = TrackerStageLimits.rounds(doc.stageCounts[stage], onIt: doc.stage == stage)
        let handed = doc.stageCounts[stage]?.reviewed ?? max(begun - 1, 0)
        return begun > handed ? begun : begun + 1
    }

    /// The summary of [item] as it is now, for a brief's `about.md`.
    func briefAbout(
        of item: TrackerItem, doc: TrackerDocument, cycle: TrackerCycle, language: AppLanguage.Resolved
    ) -> TrackerBriefAbout.Summary {
        let epic = item.epic.flatMap { try? self.item($0) }
        let epicDoc = epic.flatMap { try? readHeader(of: $0).doc }
        return TrackerBriefAbout.summary(
            task: .init(number: item.number, doc: doc, folder: "task"),
            epic: epic.flatMap { epic in epicDoc.map { .init(number: epic.number, doc: $0, folder: "epic") } },
            language: language,
            reading: TrackerBriefAbout.Reading(
                picture: { [self] place, name in
                    let owner = place == "epic" ? epic : item
                    return owner.flatMap { FileManager.default.contents(atPath: absolute($0.folder + "/" + name)) }
                },
                blob: { [root] hash in TrackerHistory.blobs(root, [hash])?[hash] },
                current: { [self] name in FileManager.default.contents(atPath: absolute(item.folder + "/" + name)) },
                stageName: { cycle.stage($0)?.name ?? $0 },
                zone: zone))
    }

    /// The package's folder of brief [n] of [item], relative to `.tracker/`.
    func briefFolder(_ item: TrackerItem, _ n: Int) -> String { item.folder + "/briefs/\(n)" }

    /// The files of brief [n] of [item] as they lie, by path in the package;
    /// empty when there is none.
    func packageFiles(_ item: TrackerItem, _ n: Int) -> [String: Data] {
        Self.files(under: absolute(briefFolder(item, n)))
    }

    /// The regular files under [path], by path relative to it.
    static func files(under path: String) -> [String: Data] {
        var out: [String: Data] = [:]
        guard let walk = FileManager.default.enumerator(atPath: path) else { return out }
        for case let relative as String in walk {
            let whole = path + "/" + relative
            var info = stat()
            guard lstat(whole, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                let data = FileManager.default.contents(atPath: whole)
            else { continue }
            out[relative] = data
        }
        return out
    }

    /// Writes [package] as the folder [folder], relative to `.tracker/`:
    /// whole into a folder beside it, then moved into place, so a package
    /// is never half there. One already there is never written over.
    func writePackage(_ package: TrackerBriefPackage, into folder: String) throws {
        let target = absolute(folder)
        let failed = TrackerRefusal.writeFailed("could not write \(folder)")
        guard !exists(target) else { throw failed }
        try Self.writeWhole(package.files, at: target, failed: failed)
    }

    /// Writes [files] as the folder [target] through a temporary folder
    /// beside it and one `rename`.
    static func writeWhole(_ files: [String: Data], at target: String, failed: Error) throws {
        let parent = target.parentPath
        let temp = parent + "/.saqlume-" + UUID().uuidString.lowercased()
        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: temp, withIntermediateDirectories: true)
            for (path, data) in files {
                let whole = temp + "/" + path
                try fm.createDirectory(atPath: whole.parentPath, withIntermediateDirectories: true)
                try data.write(to: URL(fileURLWithPath: whole), options: .withoutOverwriting)
            }
            guard rename(temp, target) == 0 else { throw failed }
        } catch {
            try? fm.removeItem(atPath: temp)
            throw failed
        }
    }

    /// What the working copy [folder] says: its root, branch and commit,
    /// refused when it is no copy of the project's repository or holds
    /// work not committed. A project outside git is looked at in place.
    private func copyFacts(_ folder: String, task number: Int) throws -> TrackerBrief.Facts {
        var facts = TrackerBrief.Facts(
            task: number, title: "", stage: "", number: 0, round: nil, repository: project, branch: nil,
            commit: nil, base: nil, about: TrackerBriefPackage.about)
        guard let projectRoot = ProjectGit.root(of: project) else { return facts }
        var isFolder: ObjCBool = false
        guard folder.hasPrefix("/"), FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder),
            isFolder.boolValue, let root = ProjectGit.root(of: folder),
            let shared = ProjectGit.commonDir(root), shared == ProjectGit.commonDir(projectRoot)
        else { throw TrackerRefusal.briefFolder(folder) }
        let left = try ProjectGit.uncommitted(root)
        guard left.paths.isEmpty else { throw TrackerRefusal.uncommitted(number, left.paths, more: left.more) }
        guard let commit = ProjectGit.head(root) else { throw TrackerRefusal.briefFolder(folder) }
        facts.repository = root
        facts.branch = ProjectGit.branch(root)
        facts.commit = commit
        return facts
    }

    /// The facts of a review of the work: its base from the task's start,
    /// or from the main branch's tip without one, and the commits of the
    /// range the main branch has since.
    private func reviewFacts(
        _ facts: inout TrackerBrief.Facts, doc: TrackerDocument, stage: String, cycle: TrackerCycle
    ) throws {
        guard let commit = facts.commit, let main = ProjectGit.main(of: project) else { return }
        // The delta from the commit of the brief the last round named.
        if let previous = Self.previousCommit(doc, stage: stage, cycle: cycle) {
            facts.previousCommit = previous
            facts.previousIsAncestor = ProjectGit.isAncestor(previous, of: commit, in: facts.repository)
        }
        // A task that entered build before this version has no start: the
        // main branch's tip when it first did, by the feed's note, stands
        // in; a show merged the work into the tip now, and the range from
        // it would be empty (trial of task 388).
        let byTime = doc.start == nil
            ? Self.firstEntered(Self.buildStage, in: doc).flatMap {
                ProjectGit.tip(of: main.branch, before: $0, in: facts.repository)
            }
            : nil
        var start = doc.start ?? byTime ?? main.tip
        if doc.start == nil {
            facts.noStart = true
            facts.startByTime = byTime != nil
        }
        if !ProjectGit.isAncestor(start, of: main.tip, in: facts.repository) { start = main.tip }
        guard let base = ProjectGit.mergeBase(commit, start, in: facts.repository) else { return }
        facts.base = base
        facts.merged = try ProjectGit.merged(from: base, to: commit, mainTip: main.tip, in: facts.repository).map {
            TrackerBrief.Merged(commit: $0.commit, subject: $0.subject)
        }
    }

    /// The commit of the brief the last result of [stage] named: where the
    /// next round's delta counts from. Only results since the owner last
    /// returned the task to the stage or one before it count: the rounds
    /// begin anew then, and the review is a full one; their Anew at the
    /// limit keeps the delta (design, round 3, finding 3; round 4,
    /// finding 1). A last result that named no brief: none, a full review.
    static func previousCommit(_ doc: TrackerDocument, stage: String, cycle: TrackerCycle) -> String? {
        let at = cycle.index(of: stage) ?? Int.max
        // The last result, and whether it stands since the last reset: a
        // correction takes the place of the result it corrects, so one
        // handed after a return does not bring back a result the return
        // reset (review of task 388, round 1, finding 4). Opening a closed
        // task again resets as a return does: it is new work, or a round
        // begun anew (finding 5).
        var last: (result: TrackerReviewResult, standing: Bool)?
        for entry in doc.entries {
            if entry.author == "note",
                (returnedTo(entry.text).map { (cycle.index(of: $0) ?? Int.max) <= at } ?? false)
                    || entry.text.trimmingCharacters(in: .whitespacesAndNewlines) == "reopened by the owner"
            {
                last?.standing = false
            } else if let result = TrackerFormat.reviewResult(in: entry) {
                if result.corrected {
                    // It corrects the last result handed, of its stage.
                    if let before = last, before.result.stage == result.stage {
                        var kept = result
                        kept.brief = kept.brief ?? before.result.brief
                        last = (kept, before.standing)
                    }
                } else if result.stage == stage {
                    last = (result, true)
                }
            }
        }
        guard let last, last.standing, last.result.stage == stage, let brief = last.result.brief else { return nil }
        return doc.briefs.first { $0.number == brief }?.commit
    }

    /// When the task first entered [stage], by its note `stage <key> by
    /// <name>`; nil when the feed has none.
    static func firstEntered(_ stage: String, in doc: TrackerDocument) -> Date? {
        doc.entries.first { entry in
            entry.author == "note"
                && entry.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("stage \(stage) by ")
        }.flatMap { TrackerFormat.entryDate($0.at) }
    }

    /// The stage an owner's return note names (`returned to stage <key> by
    /// owner`), nil for any other text.
    static func returnedTo(_ text: String) -> String? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = line.prefix { $0 != "\n" }
        let head = "returned to stage ", tail = " by owner"
        guard first.hasPrefix(head), first.hasSuffix(tail) else { return nil }
        return String(first.dropFirst(head.count).dropLast(tail.count))
    }

    /// Whether the stage's brief was given since the task last entered
    /// [stage] (task 388): a design handed over without one is marked.
    static func briefSinceEntry(_ doc: TrackerDocument, stage: String) -> Bool {
        for entry in doc.entries.reversed() where entry.author == "note" {
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("brief "), text.contains(" of stage \(stage) given to ") { return true }
            if text.hasPrefix("stage \(stage) by ") || returnedTo(text) == stage { return false }
        }
        return false
    }
}

/// The brief `review_brief` gave (task 388): its number, its fingerprint
/// and its package's folder relative to `.tracker/`.
struct TrackerBriefIssued: Equatable, Sendable {
    let number: Int
    let id: String
    let folder: String
}
