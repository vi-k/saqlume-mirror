import Foundation

/// One task type of a project as it applies (task 424,
/// `docs/records/2026-12-19-types-in-own-files-design.md`): its key, name,
/// look, the cycle a task of it goes by and the intro a session gets after
/// the workflow's. `cycle` is nil when the type does not apply, and
/// `problem` says why; `origin` is the level of the file it comes from, nil
/// when no file gives it. `offered` says it is in the project's choice: in
/// its list (`types`) and applying. A nil `sign` is the default sign
/// (`TrackerTypeSigns.fallback`). `icon` is the file of a sign `.file` that
/// passed its check (`TrackerTypeIcon.check`), looked for beside the file
/// whose tag names it; one that did not pass leaves `sign` nil, and that
/// file warns why: `refusedIcon` keeps its name and the warning.
struct TrackerTypeChoice: Equatable, Sendable {
    let key: TrackerTypeKey
    let name: String
    let sign: TrackerTypeSign?
    let icon: TrackerTypeIcon?
    let colour: String
    /// The type's cycle with its variant (`variant(for: key)`) taken.
    let cycle: TrackerCycle?
    let intro: String
    /// The fields the type declares as built (task 425): its base's with
    /// its own over them, held to a type's limits; none for a type that
    /// does not apply.
    let fields: [TrackerTypeField]
    let origin: TrackerWorkflowOrigin?
    let problem: String?
    let offered: Bool
    /// The files the type is built of, from the top down, as it applies:
    /// its own on each level down to a full one, or on to the type an
    /// addition `extends <another>` lies over, and that one's chain; empty
    /// for a type that does not apply. Where a stage's section is written
    /// is read of it (step 6 of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`).
    let chain: [TrackerTypeLink]
    /// The icon the heading names that did not pass its check, nil when
    /// none was refused.
    let refusedIcon: TrackerTypeRefusedIcon?
    /// The look the type would take were «Sign and colour…»
    /// (`setTrackerTypeLook`) to take the tags `sign` and `colour` off the
    /// file it changes (step 12a of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`): for the
    /// project's addition its base's, for the project's full type file the
    /// default sign and grey, for the feature of the task heading of the
    /// project's full `workflow.md` the standard feature's; for a type of
    /// no file of the project its own, as the addition the action writes
    /// then names no tag. Nil for a type that does not apply.
    let inherited: TrackerTypeInheritedLook?
    /// The tags of `sign` and `colour` the file «Sign and colour…» changes
    /// names of its own, those that read: a tag the window keeps though it
    /// says what [inherited] does (review of task 424, round 2, finding 4).
    /// Empty for a type of no file of the project, whose addition the
    /// action writes names none; nil for a type that does not apply.
    let ownTags: Set<String>?

    /// The sign as the heading names it (step 7b of
    /// `docs/records/2026-12-21-types-in-own-files-plan.md`): the word of
    /// the set or the icon's file name, a refused icon's too; nil for the
    /// default sign.
    var signWord: String? {
        switch sign {
        case .set(let word)?, .file(let word)?: word
        case nil: refusedIcon?.name
        }
    }

    /// The most types a chain of `extends` holds, the type itself included.
    static let deepest = 8

    /// The types of a choice built by hand, with no files of types: those
    /// of the standard level (`TrackerTypeLevel.standard`) under [workflow]
    /// as a full file of [origin], whose task cycle, when it has one, is the
    /// feature's, the bug and the tech debt its variants over it. The list
    /// is the workflow's, else the standard one; a key of it other than the
    /// three has no file and does not apply. The feature is nil when none
    /// applies.
    static func byHand(
        _ workflow: TrackerWorkflow, origin: TrackerWorkflowOrigin, language: AppLanguage.Resolved
    ) -> TrackerTypeBuild {
        TrackerTypeBuild.build(
            [
                TrackerTypeLevel(
                    origin: origin, workflowPath: "workflow.md", workflow: .full(workflow), types: [], strays: [],
                    listed: false),
                .standard(language, workflowPath: "workflow-standard.md"),
            ], language: language)
    }
}

extension TrackerTypeLevel {
    /// The standard as a level of the build (task 424): its `workflow.md`,
    /// the list of types on its task heading and no stages under it, at
    /// [workflowPath], and the files of its three types in `types/` beside
    /// it (`TrackerWorkflowStandard.typeText`), compiled in and parsed once.
    static func standard(_ language: AppLanguage.Resolved, workflowPath: String) -> TrackerTypeLevel {
        let parsed = TrackerStandardFiles.of(language)
        return TrackerStandardFiles.level(parsed.workflow, parsed.types, at: workflowPath)
    }
}

extension TrackerWorkflowStandard {
    /// The standard's workflow as it applies (task 424): its task cycle the
    /// feature's of its level, before its variant, as a file over it or a
    /// task with no type takes it.
    static func workflow(_ language: AppLanguage.Resolved) -> TrackerWorkflow {
        TrackerStandardFiles.of(language).applying
    }
}

/// A look [TrackerTypeChoice.inherited] names: a sign, the icon of a sign
/// `.file` that passed its check, a colour, and the name of an icon that
/// did not pass, which leaves `sign` nil, as the choice's own.
struct TrackerTypeInheritedLook: Equatable, Sendable {
    let sign: TrackerTypeSign?
    let icon: TrackerTypeIcon?
    let colour: String
    let refusedIcon: String?

    /// The sign as a heading would name it: as `TrackerTypeChoice.signWord`.
    var signWord: String? {
        switch sign {
        case .set(let word)?, .file(let word)?: word
        case nil: refusedIcon
        }
    }
}

/// An icon a type's heading names that did not pass its check
/// (`TrackerTypeIcon.check`): its file's name and what the file of the tag
/// says of it.
struct TrackerTypeRefusedIcon: Equatable, Sendable {
    let name: String
    let message: String
}

/// One file of the chain a type is built of (`TrackerTypeChoice.chain`):
/// the type it gives, its level and path, whether it is an addition, and
/// whether it is a type's own file or the task cycle of a workflow file
/// (the feature's). A standard file's path is where it would be beside
/// `workflow-standard.md`: it is compiled in, not on the disk.
struct TrackerTypeLink: Equatable, Sendable {
    let key: TrackerTypeKey
    let origin: TrackerWorkflowOrigin
    let path: String
    let addition: Bool
    let typeFile: Bool
}

/// The standard's files, parsed once a language: they are compiled in.
private struct TrackerStandardFiles: Sendable {
    let workflow: TrackerWorkflow
    let types: [TrackerTypeFile]
    let applying: TrackerWorkflow

    private static let english = TrackerStandardFiles(.en)
    private static let russian = TrackerStandardFiles(.ru)

    static func of(_ language: AppLanguage.Resolved) -> TrackerStandardFiles {
        switch language {
        case .en: english
        case .ru: russian
        }
    }

    private init(_ language: AppLanguage.Resolved) {
        switch TrackerWorkflow.parse(TrackerWorkflowStandard.text(language)) {
        case .success(let workflow): self.workflow = workflow
        case .failure(let issue):
            preconditionFailure(
                "The standard workflow (\(language.rawValue)) does not parse: line \(issue.line), \(issue.message)")
        }
        types = TrackerTypeKey.standard.map { key in
            guard let text = TrackerWorkflowStandard.typeText(key, language) else {
                preconditionFailure("The standard type \(key) has no file")
            }
            switch TrackerTypeFile.parse(text, key: key) {
            case .success(let file): return file
            case .failure(let issue):
                preconditionFailure(
                    "The standard type \(key) (\(language.rawValue)) does not parse: "
                        + "line \(issue.line), \(issue.message)")
            }
        }
        let level = Self.level(workflow, types, at: "workflow-standard.md")
        guard let feature = TrackerTypeBuild.build([level], language: language).feature else {
            preconditionFailure("The standard feature (\(language.rawValue)) does not apply")
        }
        applying = workflow.withTaskCycle(feature)
    }

    static func level(_ workflow: TrackerWorkflow, _ types: [TrackerTypeFile], at workflowPath: String)
        -> TrackerTypeLevel
    {
        let folder = (workflowPath.parentPath as NSString).appendingPathComponent("types")
        return TrackerTypeLevel(
            origin: .standard, workflowPath: workflowPath, workflow: .full(workflow),
            types: types.map { file in
                TrackerTypeSource(
                    key: file.key, origin: .standard,
                    path: (folder as NSString).appendingPathComponent("\(file.key).md"), body: .file(file))
            }, strays: [], listed: false)
    }
}

/// A file a level gives a type by, as the build of the project's types
/// reads it: a type's own file, the task cycle of the level's workflow file
/// (the feature's), or one that does not read and is passed over.
struct TrackerTypeSource: Sendable {
    enum Body: Sendable {
        case broken(TrackerWorkflowIssue)
        case file(TrackerTypeFile)
    }

    let key: TrackerTypeKey
    let origin: TrackerWorkflowOrigin
    let path: String
    let body: Body
}

/// What one level, the project, the user or the standard, has of types:
/// its workflow file when it applies (`workflow`, as parsed, an addition
/// not composed) and its type files. `strays` are the entries of what in
/// its folder of types gives no type (a name off the key rule, a link).
/// `listed` levels have their files among the choice's `typeFiles`; the
/// standard's are compiled in.
struct TrackerTypeLevel: Sendable {
    let origin: TrackerWorkflowOrigin
    let workflowPath: String
    let workflow: TrackerWorkflowDocument?
    let types: [TrackerTypeSource]
    let strays: [TrackerWorkflowFile]
    let listed: Bool
}

/// The build of a project's task types over its levels (task 424, step 4a
/// of `docs/records/2026-12-21-types-in-own-files-plan.md`).
///
/// A key is built from the top down: the topmost file of it that reads
/// applies, one that does not read or compose is passed over. On a level
/// the feature's file is `types/feature.md`, else the task cycle of the
/// level's workflow file: of a full one with stages, of an addition with a
/// section of a stage or an event. A full file is the type's cycle as it
/// is; an addition `extends` lies over the same type a level below, one
/// `extends <another>` over that type as it applies in the project, with
/// that type's variant (the feature's not: its except and type sections of
/// the feature are the feature's alone), the result's variant for its own
/// key taken. A base that is not there, does
/// not apply, lies in a circle or more than `deepest` types deep leaves the
/// type without a cycle. The writes a project's file names are the owner's
/// files' below it (task 390).
///
/// Once built, a key of `except` or of a type section that no type applying
/// has warns in its file and is left out, and a type the last stage's
/// `except` would leave without it does not apply.
struct TrackerTypeBuild: Sendable {
    let types: [TrackerTypeChoice]
    /// The project's list as named, or the standard one.
    let offered: [TrackerTypeKey]
    /// The feature's cycle before its variant: the task cycle of the
    /// workflow, and the cycle of a task with no type. Nil when the
    /// feature does not apply.
    let feature: TrackerCycle?
    let typeFiles: [TrackerWorkflowFile]
    /// What the build says of a workflow file, by its path.
    let workflowWarnings: [String: [TrackerWorkflowIssue]]

    static func noFile(_ key: TrackerTypeKey) -> String { "No file gives the type \(key)." }

    static func build(_ levels: [TrackerTypeLevel], language: AppLanguage.Resolved) -> TrackerTypeBuild {
        Builder(levels, language: language).run()
    }

    /// The feature's cycle as [levels] compose it, before its variant and
    /// before the keys no type has are left out: what an addition of the
    /// task cycle on a level above them lies over (review of task 424,
    /// round 1, finding 1). Nil when no file of them gives the feature.
    static func composedFeature(_ levels: [TrackerTypeLevel], language: AppLanguage.Resolved) -> TrackerCycle? {
        Builder(levels, language: language).composedFeature()
    }
}

/// A file of a type as the build sees it: a type's own, or the task cycle of
/// a workflow file, with the sign and colour its task heading names.
private enum Unit {
    case file(TrackerTypeFile)
    case workflowFull(TrackerCycle, TrackerTypeHeader?)
    case workflowOverlay(TrackerWorkflowOverlay)
    case broken(TrackerWorkflowIssue)
}

private struct Candidate {
    let key: TrackerTypeKey
    let origin: TrackerWorkflowOrigin
    let path: String
    let unit: Unit
    let listed: Bool
}

/// Where a type's `sign` tag stands: the file and its heading's line, and
/// the folder its icon is looked for in.
private struct SignAt {
    let path: String
    let line: Int
    let folder: String

    /// Where [header]'s own sign stands in the file at [path], nil when it
    /// names none. Its icon lies in [folder]: beside a type's file, in the
    /// folder of types beside a workflow file.
    init?(_ header: TrackerTypeHeader?, in path: String, folder: String) {
        guard let header, header.sign != nil else { return nil }
        self.path = path
        line = header.line
        self.folder = folder
    }
}

/// The look a file of a type gives without its own tags `sign` and
/// `colour`: its base's for an addition, the default for a full file.
private struct Bare {
    let sign: TrackerTypeSign?
    let signAt: SignAt?
    let colour: String
    /// The tags `sign` and `colour` the file names of its own
    /// (`TrackerTypeChoice.ownTags`).
    let own: Set<String>

    init(sign: TrackerTypeSign?, signAt: SignAt?, colour: String, of header: TrackerTypeHeader?) {
        self.sign = sign
        self.signAt = signAt
        self.colour = colour
        var own: Set<String> = []
        if header?.sign != nil { own.insert("sign") }
        if header?.colour != nil { own.insert("colour") }
        self.own = own
    }
}

/// A key built from one place of its chain down.
private final class Outcome {
    let key: TrackerTypeKey
    let composed: TrackerCycle?
    let name: String
    let sign: TrackerTypeSign?
    /// The file whose tag gives [sign] and the line of its heading: an
    /// icon is looked for beside it, and it warns when the icon does not
    /// pass. Nil for a sign that comes from no file's tag.
    let signAt: SignAt?
    let colour: String
    let intro: String
    let fields: [TrackerTypeField]
    let origin: TrackerWorkflowOrigin?
    let problem: String?
    let depth: Int
    /// Nothing from here down gives the type.
    let missing: Bool
    let path: String?
    /// What it lies over, the base of an addition.
    let under: Outcome?
    /// Its file is an addition; a type's own file, not a workflow's.
    let addition: Bool
    let typeFile: Bool
    /// The look its file gives without its own tags; nil when it does not
    /// apply.
    let bare: Bare?

    init(
        key: TrackerTypeKey, composed: TrackerCycle?, name: String, sign: TrackerTypeSign?, signAt: SignAt?,
        colour: String, intro: String, fields: [TrackerTypeField] = [], origin: TrackerWorkflowOrigin?,
        problem: String?, depth: Int, missing: Bool = false, path: String?, under: Outcome? = nil,
        addition: Bool = false, typeFile: Bool = false, bare: Bare? = nil
    ) {
        self.key = key
        self.composed = composed
        self.name = name
        self.sign = sign
        self.signAt = signAt
        self.colour = colour
        self.intro = intro
        self.fields = fields
        self.origin = origin
        self.problem = problem
        self.depth = depth
        self.missing = missing
        self.path = path
        self.under = under
        self.addition = addition
        self.typeFile = typeFile
        self.bare = bare
    }

    /// The files this outcome is built of, from the top down; empty when
    /// it does not apply.
    var chain: [TrackerTypeLink] {
        var links: [TrackerTypeLink] = []
        var at: Outcome? = self
        while let one = at, one.composed != nil, let path = one.path, let origin = one.origin {
            links.append(
                TrackerTypeLink(key: one.key, origin: origin, path: path, addition: one.addition, typeFile: one.typeFile))
            at = one.under
        }
        return links
    }
}

private final class Builder {
    private let levels: [TrackerTypeLevel]
    private let language: AppLanguage.Resolved
    private var candidates: [TrackerTypeKey: [Candidate]] = [:]
    private var keys: [TrackerTypeKey] = []
    private var tops: [TrackerTypeKey: Outcome] = [:]
    private var ats: [TrackerTypeKey: [Int: Outcome]] = [:]
    private var building: Set<TrackerTypeKey> = []
    /// The warnings of an addition's composing, its parse's among them, by
    /// path: they stand in for the parse's.
    private var composedWarnings: [String: [TrackerWorkflowIssue]] = [:]
    /// What the build adds of its own, by path.
    private var extra: [String: [TrackerWorkflowIssue]] = [:]
    /// Why a file that reads was passed over, by path.
    private var problems: [String: TrackerWorkflowIssue] = [:]

    init(_ levels: [TrackerTypeLevel], language: AppLanguage.Resolved) {
        self.levels = levels
        self.language = language
        for level in levels {
            var own: [TrackerTypeKey: [Candidate]] = [:]
            for source in level.types {
                let unit: Unit
                switch source.body {
                case .broken(let issue): unit = .broken(issue)
                case .file(let file): unit = .file(file)
                }
                own[source.key, default: []].append(
                    Candidate(
                        key: source.key, origin: source.origin, path: source.path, unit: unit,
                        listed: level.listed))
            }
            if let task = Self.featureUnit(level.workflow) {
                // The type's own file stands above the task cycle of its level.
                if let file = own[.feature]?.first, case .file = file.unit {
                    warn(
                        level.workflowPath, 1,
                        "types/feature.md gives the feature; the task cycle of this file is ignored.")
                }
                own[.feature, default: []].append(
                    Candidate(
                        key: .feature, origin: level.origin, path: level.workflowPath, unit: task,
                        listed: false))
            } else if let look = Self.taskLook(level.workflow) {
                warn(
                    level.workflowPath, look.line,
                    "The sign and colour of the task heading are the feature's when this file gives the feature, "
                        + "with stages or sections under it; ignored.")
            }
            for key in Self.ordered(Array(own.keys)) {
                if candidates[key] == nil { keys.append(key) }
                candidates[key, default: []] += own[key] ?? []
            }
        }
    }

    /// The task cycle of a level's workflow file as the feature's file, when
    /// it is one.
    private static func featureUnit(_ document: TrackerWorkflowDocument?) -> Unit? {
        switch document {
        case .full(let workflow)?: workflow.cycles[.task].map { Unit.workflowFull($0, workflow.taskLook) }
        case .overlay(let overlay)? where overlay.hasTaskSections: .workflowOverlay(overlay)
        default: nil
        }
    }

    /// The sign and colour the task heading of a level's workflow file
    /// names, nil without either.
    private static func taskLook(_ document: TrackerWorkflowDocument?) -> TrackerTypeHeader? {
        switch document {
        case .full(let workflow)?: workflow.taskLook
        case .overlay(let overlay)?: overlay.taskLook
        case nil: nil
        }
    }

    /// [keys] with the standard first, in their order, then by the alphabet.
    private static func ordered(_ keys: [TrackerTypeKey]) -> [TrackerTypeKey] {
        TrackerTypeKey.standard.filter(keys.contains)
            + keys.filter { !TrackerTypeKey.standard.contains($0) }.sorted { $0.rawValue < $1.rawValue }
    }

    private func warn(_ path: String, _ line: Int, _ message: String) {
        let issue = TrackerWorkflowIssue(line: line, message: message)
        if !(extra[path] ?? []).contains(issue) { extra[path, default: []].append(issue) }
    }

    /// The name a problem gives a file: a type's with its folder.
    private static func fileName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let folder = (path.parentPath as NSString).lastPathComponent
        return folder == "types" ? "types/\(name)" : name
    }

    private static func problem(_ path: String?, _ issue: TrackerWorkflowIssue) -> String {
        guard let path else { return issue.message }
        return "\(fileName(path)), line \(issue.line): \(issue.message)"
    }

    // MARK: - The chain of a key

    private func top(_ key: TrackerTypeKey) -> Outcome {
        if let known = tops[key] { return known }
        building.insert(key)
        let outcome = at(key, 0)
        building.remove(key)
        tops[key] = outcome
        return outcome
    }

    private func at(_ key: TrackerTypeKey, _ index: Int) -> Outcome {
        if let known = ats[key]?[index] { return known }
        let list = candidates[key] ?? []
        let outcome = index < list.count ? make(list[index], list: list, index: index) : missing(key)
        ats[key, default: [:]][index] = outcome
        return outcome
    }

    private func missing(_ key: TrackerTypeKey) -> Outcome {
        Outcome(
            key: key, composed: nil, name: TrackerWorkflowStandard.typeName(key, language) ?? key.rawValue, sign: nil,
            signAt: nil, colour: TrackerTypeColours.fallback, intro: "", origin: nil, problem: TrackerTypeBuild.noFile(key),
            depth: 0, missing: true, path: nil)
    }

    /// The index of the first file of [list] a level below the one at [index].
    private func below(_ list: [Candidate], _ index: Int) -> Int {
        var next = index + 1
        while next < list.count, list[next].origin == list[index].origin { next += 1 }
        return next
    }

    private func make(_ candidate: Candidate, list: [Candidate], index: Int) -> Outcome {
        let key = candidate.key
        let path = candidate.path
        let lower = below(list, index)
        // A type's icon lies beside its file; the feature's of a workflow
        // file, in the folder of types beside it, where icons live.
        let iconFolder: String
        if case .file = candidate.unit {
            iconFolder = path.parentPath
        } else {
            iconFolder = (path.parentPath as NSString).appendingPathComponent(TrackerScan.typesFolder)
        }

        /// The file is passed over for [issue]; with nothing under it the
        /// type does not apply, and says why.
        func passOver(_ issue: TrackerWorkflowIssue) -> Outcome {
            if case .broken = candidate.unit {} else { problems[path] = issue }
            let rest = at(key, index + 1)
            guard rest.missing else { return rest }
            return inactive(issue, header: nil)
        }
        func inactive(_ issue: TrackerWorkflowIssue, header: TrackerTypeHeader?) -> Outcome {
            Outcome(
                key: key, composed: nil,
                name: header?.name ?? TrackerWorkflowStandard.typeName(key, language) ?? key.rawValue,
                sign: header?.sign, signAt: SignAt(header, in: path, folder: iconFolder),
                colour: header?.colour ?? TrackerTypeColours.fallback, intro: "",
                origin: candidate.origin, problem: Self.problem(path, issue), depth: 0, path: path)
        }
        /// The type not applying for its base, [issue] at the file's mark:
        /// its file says so too (review of task 424, round 1, finding 9).
        func unbased(_ issue: TrackerWorkflowIssue, header: TrackerTypeHeader?) -> Outcome {
            problems[path] = issue
            return inactive(issue, header: header)
        }
        /// The outcome of [cycle], the project's writes made the owner's.
        func applying(
            _ cycle: TrackerCycle, name: String, sign: TrackerTypeSign?, signAt: SignAt?, colour: String,
            intro: String, fields: [TrackerTypeField] = [], depth: Int, under: Outcome?, bare: Bare
        ) -> Outcome {
            var cycle = cycle
            if candidate.origin == .project {
                let owned = cycle.withWrites(of: at(key, lower).composed)
                for issue in owned.warnings { warn(path, issue.line, issue.message) }
                cycle = owned.cycle
            }
            let addition: Bool
            let typeFile: Bool
            switch candidate.unit {
            case .file(let file):
                addition = file.base != .none
                typeFile = true
            case .workflowOverlay:
                addition = true
                typeFile = false
            case .workflowFull, .broken:
                addition = false
                typeFile = false
            }
            return Outcome(
                key: key, composed: cycle, name: name, sign: sign, signAt: signAt, colour: colour, intro: intro,
                fields: fields, origin: candidate.origin, problem: nil, depth: depth, path: path, under: under,
                addition: addition, typeFile: typeFile, bare: bare)
        }
        /// The fields of the file, [own] and [drops] over [base], held to a
        /// type's limits: a field of its own warns at its line, one of the
        /// base at the file's mark [markLine] (task 425).
        func fields(
            over base: [TrackerTypeField], own: [TrackerTypeField], drops: [TrackerTypeFieldDrop], markLine: Int
        ) -> [TrackerTypeField] {
            let composed = TrackerTypeField.composed(base: base, own: own, drops: drops) { line, message in
                warn(path, line, message)
            }
            return TrackerTypeField.limited(composed) { field, message in
                warn(path, own.contains(field) ? field.line : markLine, message)
            }
        }
        /// [overlay] over [base], or the file passed over when it does not
        /// compose. [cycle] is the base's cycle it lies over: the same type's
        /// below as composed, another type's as it applies, with its variant.
        func over(
            _ base: Outcome, cycle baseCycle: TrackerCycle?, _ overlay: TrackerWorkflowOverlay,
            header: TrackerTypeHeader?, intro: String, file: TrackerTypeFile?, depth: Int
        ) -> Outcome {
            // An addition of a heading alone leaves its base's cycle as it
            // is, the lines of its stages too: the bug of the standard is the
            // feature's variant, as it was.
            let result =
                overlay.hasTaskSections
                ? overlay.taskCycle(over: baseCycle)
                : .success((baseCycle, overlay.warnings))
            switch result {
            case .failure(let issue):
                return passOver(issue)
            case .success(let composed):
                composedWarnings[path] = composed.warnings
                guard let cycle = composed.cycle else {
                    return passOver(TrackerWorkflowIssue(line: 1, message: "This cycle has no stages."))
                }
                let sign = header.map { $0.signInvalid ? nil : ($0.sign ?? base.sign) } ?? base.sign
                // A sign of its own stands in this file; one it takes from
                // its base, in the base's.
                let signAt =
                    header.map { $0.signInvalid ? nil : (SignAt($0, in: path, folder: iconFolder) ?? base.signAt) }
                    ?? base.signAt
                let colour =
                    header.map { $0.colourInvalid ? TrackerTypeColours.fallback : ($0.colour ?? base.colour) }
                    ?? base.colour
                return applying(
                    cycle, name: header?.name ?? base.name, sign: sign, signAt: signAt, colour: colour,
                    intro: Self.joined(base.intro, intro),
                    fields: fields(
                        over: base.fields, own: file?.fields ?? [], drops: file?.fieldDrops ?? [],
                        markLine: file?.markLine ?? 1),
                    depth: depth, under: base,
                    bare: Bare(sign: base.sign, signAt: base.signAt, colour: base.colour, of: header))
            }
        }
        /// [overlay] over the same type a level below, or the type not
        /// applying when that is not there or does not apply.
        func overBelow(
            _ overlay: TrackerWorkflowOverlay, header: TrackerTypeHeader?, intro: String,
            file: TrackerTypeFile? = nil
        ) -> Outcome {
            let markLine = file?.markLine ?? 1
            let base = at(key, lower)
            guard base.composed != nil else {
                let why =
                    base.missing
                    ? "The type \(key) lies over the same type below, and there is none."
                    : "The type \(key) lies over the same type below, which does not apply."
                return unbased(TrackerWorkflowIssue(line: markLine, message: why), header: header)
            }
            return over(
                base, cycle: base.composed, overlay, header: header, intro: intro, file: file, depth: base.depth)
        }

        switch candidate.unit {
        case .broken(let issue):
            return passOver(issue)
        case .workflowFull(let cycle, let look):
            // The task heading's tags over the standard feature's look: a
            // wrong one gives the default sign or grey.
            let header = TrackerWorkflowStandard.featureHeader(language)
            let sign = look.map { $0.signInvalid ? nil : ($0.sign ?? header.sign) } ?? header.sign
            let colour =
                look.map { $0.colourInvalid ? TrackerTypeColours.fallback : ($0.colour ?? header.colour) }
                ?? header.colour
            return applying(
                cycle, name: header.name ?? key.rawValue, sign: sign,
                signAt: SignAt(look, in: path, folder: iconFolder),
                colour: colour ?? TrackerTypeColours.fallback, intro: "", depth: 1, under: nil,
                bare: Bare(
                    sign: header.sign, signAt: nil, colour: header.colour ?? TrackerTypeColours.fallback, of: look))
        case .workflowOverlay(let overlay):
            return overBelow(overlay, header: overlay.taskLook, intro: "")
        case .file(let file):
            let header = file.header
            switch (file.base, file.document) {
            case (.none, .full(let workflow)):
                guard let cycle = workflow.cycles[.task] else {
                    return passOver(TrackerWorkflowIssue(line: 1, message: "This cycle has no stages."))
                }
                if header.name == nil {
                    warn(path, header.line, "The type's file has no # heading; the type is named by its key.")
                }
                return applying(
                    cycle, name: header.name ?? key.rawValue, sign: header.sign,
                    signAt: SignAt(header, in: path, folder: iconFolder),
                    colour: header.colour ?? TrackerTypeColours.fallback, intro: file.intro,
                    fields: fields(over: [], own: file.fields, drops: file.fieldDrops, markLine: file.markLine),
                    depth: 1, under: nil,
                    bare: Bare(sign: nil, signAt: nil, colour: TrackerTypeColours.fallback, of: header))
            case (.type(let other), .overlay(let overlay)) where other != key:
                // The problem points at the mark.
                let line = file.markLine
                if building.contains(other) {
                    return unbased(
                        TrackerWorkflowIssue(
                            line: line, message: "The type \(key) lies over \(other), which lies over it in turn."),
                        header: header)
                }
                let base = top(other)
                guard base.composed != nil else {
                    let why =
                        base.missing
                        ? "The type \(key) lies over \(other), and no file gives \(other)."
                        : "The type \(key) lies over \(other), which does not apply."
                    return unbased(TrackerWorkflowIssue(line: line, message: why), header: header)
                }
                let depth = base.depth + 1
                if depth > TrackerTypeChoice.deepest {
                    return unbased(
                        TrackerWorkflowIssue(
                            line: line,
                            message:
                                "The type \(key) lies over a chain of more than \(TrackerTypeChoice.deepest) types."),
                        header: header)
                }
                // The base as it applies in the project: the post's except
                // leaves a stage of the feature out of a type over the post.
                // The feature's own is not taken: its except and its type
                // sections of the feature say what is the feature's alone,
                // as in the one task cycle of before, and so the bug over it
                // keeps what every type but the feature had.
                let cycle = other == .feature ? base.composed : base.composed?.variant(for: other)
                return over(base, cycle: cycle, overlay, header: header, intro: file.intro, file: file, depth: depth)
            case (_, .overlay(let overlay)):
                return overBelow(overlay, header: header, intro: file.intro, file: file)
            case (_, .full):
                // A file read with a base is an addition: not met.
                return passOver(TrackerWorkflowIssue(line: 1, message: "The type's file does not read."))
            }
        }
    }

    /// An intro after its base's through an empty line, as an addition's
    /// text goes after its base's.
    private static func joined(_ base: String, _ own: String) -> String {
        if own.isEmpty { return base }
        if base.isEmpty { return own }
        return TrackerWorkflowScan.literal(base) + "\n\n" + own
    }

    // MARK: - The whole

    /// The keys a file names by `except` and type sections, with their lines.
    private static func typeKeys(_ unit: Unit) -> [(line: Int, key: TrackerTypeKey)] {
        func ofCycle(_ cycle: TrackerCycle?) -> [(line: Int, key: TrackerTypeKey)] {
            (cycle?.stages ?? []).flatMap { stage in
                stage.except.union(stage.typeTexts.keys).sorted { $0.rawValue < $1.rawValue }.map { (stage.line, $0) }
            }
        }
        switch unit {
        case .broken: return []
        case .workflowFull(let cycle, _): return ofCycle(cycle)
        case .workflowOverlay(let overlay): return overlay.typeKeys
        case .file(let file):
            switch file.document {
            case .full(let workflow): return ofCycle(workflow.cycles[.task])
            case .overlay(let overlay): return overlay.typeKeys
            }
        }
    }

    func composedFeature() -> TrackerCycle? {
        top(.feature).composed
    }

    func run() -> TrackerTypeBuild {
        // The list: the nearest workflow file that names one.
        var offered = TrackerTypeKey.standard
        var listPath: String?
        for level in levels {
            let named: [TrackerTypeKey]?
            switch level.workflow {
            case .full(let workflow)?: named = workflow.offered
            case .overlay(let overlay)?: named = overlay.offered
            case nil: named = nil
            }
            if let named {
                offered = named
                listPath = level.workflowPath
                break
            }
        }
        for key in offered where candidates[key] == nil { keys.append(key) }
        for key in keys { _ = top(key) }
        let applying = Set(keys.filter { top($0).composed != nil })

        // Keys no type applying has warn in their file and are left out.
        var unknown: Set<TrackerTypeKey> = []
        for key in keys {
            for candidate in candidates[key] ?? [] {
                for (line, named) in Self.typeKeys(candidate.unit) where !applying.contains(named) {
                    warn(candidate.path, line, "Unknown task type \"\(named)\" is ignored.")
                    unknown.insert(named)
                }
            }
        }

        // A type the last stage's except names would have nowhere to close.
        var broken: [TrackerTypeKey: String] = [:]
        for key in keys where applying.contains(key) {
            let outcome = top(key)
            guard let cycle = outcome.composed, cycle.last.except.contains(key) else { continue }
            // The file the except comes from: the lowest of the chain whose
            // cycle has it.
            var source = outcome
            while let under = source.under, under.composed?.last.except.contains(key) == true { source = under }
            let issue = TrackerWorkflowIssue(
                line: source.composed?.last.line ?? 1,
                message: "The last stage of the task cycle is every type's; except cannot leave it out.")
            if let path = source.path { warn(path, issue.line, issue.message) }
            broken[key] = Self.problem(source.path, issue)
        }
        let applies = applying.subtracting(broken.keys)

        if let listPath {
            for key in offered where !applies.contains(key) {
                warn(listPath, 1, "The type \"\(key)\" of the types list does not apply; it is left out of the choice.")
            }
        }

        // A type's own icon, checked once by its path: two types may take
        // one from the same file.
        var icons: [String: Result<TrackerTypeIcon, TrackerTypeIcon.Refusal>] = [:]
        /// [sign] with its icon checked beside [signAt]; one that does not
        /// pass warns in that file when [warns]: an inherited look is no
        /// type's, and its file says nothing of it.
        func look(_ sign: TrackerTypeSign?, at signAt: SignAt?, warns: Bool = true)
            -> (sign: TrackerTypeSign?, icon: TrackerTypeIcon?, refused: TrackerTypeRefusedIcon?)
        {
            guard case .file(let name)? = sign else { return (sign, nil, nil) }
            // The standard has no icons of its own: a sign of a file comes
            // from a file's tag.
            guard let at = signAt else { return (nil, nil, nil) }
            let folder = at.folder
            let path = (folder as NSString).appendingPathComponent(name)
            let checked = icons[path] ?? TrackerTypeIcon.check(named: name, in: folder)
            icons[path] = checked
            switch checked {
            case .success(let icon):
                return (sign, icon, nil)
            case .failure(let refusal):
                if warns { warn(at.path, at.line, refusal.message(name)) }
                return (nil, nil, TrackerTypeRefusedIcon(name: name, message: refusal.message(name)))
            }
        }

        func choice(_ key: TrackerTypeKey) -> TrackerTypeChoice {
            let outcome = top(key)
            let cycle = applies.contains(key) ? outcome.composed?.leavingOut(unknown).variant(for: key) : nil
            let own = look(outcome.sign, at: outcome.signAt)
            // «Sign and colour…» changes the project's top file, else writes
            // an addition of no tag over the type as it applies.
            let inherited: TrackerTypeInheritedLook?
            let ownTags: Set<String>?
            if cycle == nil {
                inherited = nil
                ownTags = nil
            } else if outcome.origin == .project, let bare = outcome.bare {
                let bareLook = look(bare.sign, at: bare.signAt, warns: false)
                inherited = TrackerTypeInheritedLook(
                    sign: bareLook.sign, icon: bareLook.icon, colour: bare.colour, refusedIcon: bareLook.refused?.name)
                ownTags = bare.own
            } else {
                inherited = TrackerTypeInheritedLook(
                    sign: own.sign, icon: own.icon, colour: outcome.colour, refusedIcon: own.refused?.name)
                ownTags = []
            }
            return TrackerTypeChoice(
                key: key, name: outcome.name, sign: own.sign, icon: own.icon, colour: outcome.colour, cycle: cycle,
                intro: outcome.intro, fields: cycle == nil ? [] : outcome.fields, origin: outcome.origin, problem: broken[key] ?? outcome.problem,
                offered: cycle != nil && offered.contains(key), chain: cycle == nil ? [] : outcome.chain,
                refusedIcon: own.refused, inherited: inherited, ownTags: ownTags)
        }
        // A type outside the list that a file gives is there with its
        // problem when it does not apply: a task of it is told why.
        let others = Self.ordered(keys.filter { !offered.contains($0) && candidates[$0] != nil })
        let types = (offered + others).map(choice)

        var typeFiles: [TrackerWorkflowFile] = []
        for level in levels where level.listed {
            typeFiles += level.strays
            for source in level.types {
                let parsed: [TrackerWorkflowIssue]
                let problem: TrackerWorkflowIssue?
                var extends = false
                switch source.body {
                case .broken(let issue):
                    parsed = []
                    problem = issue
                case .file(let file):
                    switch file.document {
                    case .full(let workflow): parsed = workflow.warnings
                    case .overlay(let overlay): parsed = overlay.warnings
                    }
                    problem = problems[source.path]
                    extends = file.base != .none
                }
                typeFiles.append(
                    TrackerWorkflowFile(
                        origin: source.origin, path: source.path, exists: true, version: nil, problem: problem,
                        warnings: TrackerWorkflowIssue.byLine(
                            (composedWarnings[source.path] ?? parsed) + (extra[source.path] ?? [])),
                        extends: extends))
            }
        }

        var workflowWarnings: [String: [TrackerWorkflowIssue]] = [:]
        for level in levels {
            let path = level.workflowPath
            var issues = composedWarnings[path] ?? []
            if let problem = problems[path] { issues.append(problem) }
            issues += extra[path] ?? []
            if !issues.isEmpty { workflowWarnings[path] = issues }
        }

        return TrackerTypeBuild(
            types: types, offered: offered,
            feature: applies.contains(.feature) ? top(.feature).composed?.leavingOut(unknown) : nil,
            typeFiles: typeFiles, workflowWarnings: workflowWarnings)
    }
}

extension TrackerCycle {
    /// This cycle without the type keys [keys] in its stages' `except` and
    /// type sections: keys no type of the project has (task 424).
    func leavingOut(_ keys: Set<TrackerTypeKey>) -> TrackerCycle {
        guard !keys.isEmpty else { return self }
        let stages = stages.map { stage in
            TrackerStage(
                id: stage.id, name: stage.name, gate: stage.gate, optional: stage.optional,
                gateOnEntry: stage.gateOnEntry, text: stage.text, line: stage.line,
                except: stage.except.subtracting(keys), typeTexts: stage.typeTexts.filter { !keys.contains($0.key) },
                limits: stage.limits, acceptName: stage.acceptName, brief: stage.brief, judge: stage.judge,
                agents: stage.agents)
        }
        return TrackerCycle(stages: stages, events: events, order: order)
    }
}
