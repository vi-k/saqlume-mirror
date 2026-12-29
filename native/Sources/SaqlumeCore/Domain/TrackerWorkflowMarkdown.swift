import Foundation

/// Writes workflows out as files: the whole composed order as a full file,
/// and the starting file of a new addition.
enum TrackerWorkflowMarkdown {
    // MARK: - Full file

    /// A full file for the workflow. `note` goes into a comment under the mark.
    /// The releases mode is always explicit, so the file reads back as it is,
    /// and so is the list of types of the task heading (task 424).
    /// A text several types share comes out once (task 161): types with the
    /// same text share a section, and a beginning of whole paragraphs they
    /// all have goes into a section of them all before their own. When the
    /// file so written would read back other type texts, as when the
    /// beginning cuts a code block or the file comes out longer than a file
    /// may be, the types of one text still share a section, and only when
    /// that too would read back otherwise each type has its own.
    ///
    /// Each text is written as `TrackerWorkflowScan.literal` says (task 169),
    /// so the file reads on after it as it was: a code block it leaves open
    /// is closed, and a `<!--` in it is written `<!\--`, so no `-->` after
    /// it makes a comment of what lies between. It reads back so written.
    static func render(
        _ workflow: TrackerWorkflow, language: AppLanguage.Resolved, note: String?
    ) -> String {
        for sharing in [TypeSharing.beginnings, .wholeTexts] {
            let text = render(workflow, language: language, note: note, sharing: sharing)
            if case .success(let read) = TrackerWorkflow.parse(text),
                sameTypeTexts(read, workflow)
            {
                return text
            }
        }
        return render(workflow, language: language, note: note, sharing: .none)
    }

    /// How much of the type texts of a stage is written once (task 161).
    enum TypeSharing {
        /// Types of one text share a section, and the paragraphs every text
        /// begins with go first into a section of all of them.
        case beginnings
        /// Types of one text share a section.
        case wholeTexts
        /// Each type has its own section.
        case none
    }

    /// Texts are the same byte for byte: Swift's `==` takes two spellings of
    /// one letter (é and e with an accent) for one, and writing them as one
    /// would change a file name in a command (task 161's review).
    private static func same(_ a: String, _ b: String) -> Bool {
        a.utf8.elementsEqual(b.utf8)
    }

    /// Whether the type texts [read] has are [workflow]'s, each as written
    /// on its own.
    private static func sameTypeTexts(_ read: TrackerWorkflow, _ workflow: TrackerWorkflow) -> Bool {
        func bytes(_ workflow: TrackerWorkflow, _ kind: TrackerCycleKind, _ form: (String) -> String)
            -> [[String: [UInt8]]]?
        {
            workflow.cycles[kind]?.stages.map { stage in
                var bytes = Dictionary(
                    uniqueKeysWithValues: stage.typeTexts.map { ($0.key.rawValue, Array(form($0.value).utf8)) })
                // The additions to a reviewer's brief and a judge's, under
                // keys no type has.
                if !stage.brief.isEmpty { bytes["{brief}"] = Array(form(stage.brief).utf8) }
                if !stage.agents.isEmpty { bytes["{agents}"] = Array(stage.agents.text.utf8) }
                if !stage.judge.isEmpty { bytes["{judge}"] = Array(form(stage.judge).utf8) }
                return bytes
            }
        }
        return [TrackerCycleKind.task, .epic, .release].allSatisfy {
            bytes(read, $0, { $0 }) == bytes(workflow, $0, TrackerWorkflowScan.literal)
        }
    }

    private static func render(
        _ workflow: TrackerWorkflow, language: AppLanguage.Resolved, note: String?,
        sharing: TypeSharing
    ) -> String {
        var head: [String] = []
        if let version = workflow.version { head.append("<!-- saqlume-workflow: \(version) -->") }
        if let note {
            // A closing mark inside would end the comment early.
            head.append("<!-- \(note.replacingOccurrences(of: "-->", with: "-- >")) -->")
        }
        var sections: [String] = []
        if !head.isEmpty { sections.append(head.joined(separator: "\n")) }
        let written = TrackerWorkflowScan.literal
        if !workflow.firstThing.isEmpty { sections.append(written(workflow.firstThing)) }

        for kind in [TrackerCycleKind.task, .epic, .release] {
            // The list of the project's types stands on the task heading,
            // which it keeps with no stage under it (task 424).
            let offered = kind == .task ? workflow.offered.flatMap { $0.isEmpty ? nil : $0 } : nil
            guard let cycle = workflow.cycles[kind] ?? offered.map({ _ in TrackerCycle(stages: [], events: [:]) })
            else { continue }
            var title = "# " + cycleName(kind, language)
            if kind == .release { title += " {releases: \(workflow.releases.rawValue)}" }
            if kind == .task {
                // The feature's sign and colour stand beside the list, a
                // wrong one not written.
                var tags: [String] = []
                if let offered { tags.append("types: " + offered.map(\.rawValue).joined(separator: " ")) }
                switch workflow.taskLook?.sign {
                case .set(let word)?, .file(let word)?: tags.append("sign: \(word)")
                case nil: break
                }
                if let colour = workflow.taskLook?.colour { tags.append("colour: \(colour)") }
                if !tags.isEmpty { title += " {" + tags.joined(separator: ", ") + "}" }
            }
            sections.append(title)
            if kind == .epic { sections += workflow.epicFields.map(fieldSection) }
            sections += cycleSections(cycle, language: language, sharing: sharing)
        }
        if let noTask = TrackerNoTask.markdown(workflow.noTask, language) { sections.append(noTask) }
        if let sessions = workflow.sessions?.markdown(language) { sections.append(sessions) }
        if let repositories = workflow.repositories?.markdown(language) { sections.append(repositories) }
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// A task type as «Как действует» writes it after the workflow (task
    /// 424): `# Type: <name> {type: <key>}`, where it comes from ([from],
    /// its files from the top down, nil for the standard's word alone),
    /// its intro, and its stages and events as built, its variant taken,
    /// so with no `except` and no type sections; one that does not apply,
    /// its [problem] in place of its stages. Only to be read: no reader
    /// takes such a heading.
    static func typeSection(
        name: String, key: TrackerTypeKey, from: [String?], intro: String, fields: [TrackerTypeField] = [],
        cycle: TrackerCycle?, problem: String?, language: AppLanguage.Resolved
    ) -> String {
        // The standard's word, and the same after «over».
        let words: (type: String, from: String, standard: String, overStandard: String, over: String, off: String) =
            switch language {
            case .en: ("Type", "From", "the standard", "the standard", "over", "Does not apply")
            case .ru: ("Тип", "Откуда", "стандарт", "стандарта", "поверх", "Не действует")
            }
        var sections = ["# \(words.type): \(TrackerWorkflowScan.escapingOpeners(name)) {type: \(key.rawValue)}"]
        guard let cycle else {
            sections.append("\(words.off): \(problem ?? "")")
            return sections.joined(separator: "\n\n") + "\n"
        }
        // The standard's files are compiled in: their word, not a path.
        var places: [String?] = []
        for place in from where places.isEmpty || places.last != place { places.append(place) }
        if !places.isEmpty {
            let said = places.enumerated().map { at, place in
                place ?? (at == 0 ? words.standard : words.overStandard)
            }.joined(separator: " \(words.over) ")
            sections.append("\(words.from): \(said)")
        }
        let intro = intro.trimmingCharacters(in: .whitespacesAndNewlines)
        if !intro.isEmpty { sections.append(TrackerWorkflowScan.literal(intro)) }
        sections += fields.map(fieldSection)
        let plain = TrackerCycle(
            stages: cycle.stages.map { stage in
                TrackerStage(
                    id: stage.id, name: stage.name, gate: stage.gate, optional: stage.optional,
                    gateOnEntry: stage.gateOnEntry, text: stage.text, line: stage.line, limits: stage.limits,
                    acceptName: stage.acceptName, brief: stage.brief, judge: stage.judge, agents: stage.agents)
            }, events: cycle.events, order: cycle.order)
        sections += cycleSections(plain, language: language)
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// [field] as the section of a type's file that declares it (task 425):
    /// `### <name> {field: <key>, <kind>[, important][, owner]}`, its options
    /// or its links, then its hint.
    static func fieldSection(_ field: TrackerTypeField) -> String {
        var tags = ["field: \(field.key)", field.kind.rawValue]
        if field.important { tags.append("important") }
        if field.owner { tags.append("owner") }
        var lines = ["### \(TrackerWorkflowScan.escapingOpeners(field.name)) {\(tags.joined(separator: ", "))}"]
        lines += field.options.map { "- \($0.key): \(TrackerWorkflowScan.escapingOpeners($0.name))" }
        lines += field.links.map { "- \($0.pattern): \($0.address)" }
        let hint = field.hint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hint.isEmpty { lines.append(TrackerWorkflowScan.literal(hint)) }
        return lines.joined(separator: "\n")
    }

    /// The sections of [cycle]'s stages and events as a full file writes
    /// them under its heading: each stage with its tags, its text, its type
    /// texts under `###` and its additions, then its events.
    static func cycleSections(
        _ cycle: TrackerCycle, language: AppLanguage.Resolved, sharing: TypeSharing = .wholeTexts
    ) -> [String] {
        let written = TrackerWorkflowScan.literal
        var sections: [String] = []
        for stage in cycle.stages {
            var tags = ["id: \(stage.id)"]
            if stage.gate { tags.append(stage.gateOnEntry ? "gate: entered" : "gate") }
            if stage.optional { tags.append("optional") }
            if let form = stage.acceptName {
                tags.append("accept: " + TrackerWorkflowScan.escapingOpeners(form))
            }
            // In a steady order, the standard keys first (task 424).
            let except = TrackerTypeKey.ordered(stage.except)
            if !except.isEmpty {
                tags.append("except: " + except.map(\.rawValue).joined(separator: " "))
            }
            if let rounds = stage.limits.rounds { tags.append("rounds: \(rounds)") }
            if let seconds = stage.limits.seconds {
                tags.append("limit: " + TrackerStageLimit.duration(seconds))
            }
            if stage.limits.findings { tags.append("findings") }
            // A `<!--` in the name is kept as the texts' (task 169's review).
            let name = TrackerWorkflowScan.escapingOpeners(stage.name)
            sections.append(
                section("## \(name) {\(tags.joined(separator: ", "))}", written(stage.text)))
            // Type texts under `###`, so they read back as they are
            // (task 104).
            // Grouped as written, so a file written again from what
            // this one reads is this one.
            for part in typeSections(stage.typeTexts.mapValues(written), sharing: sharing) {
                let names = part.types.map { typeName($0, language) }.joined(separator: ", ")
                let keys = part.types.map(\.rawValue).joined(separator: " ")
                sections.append(section("### \(names) {type: \(keys)}", written(part.text)))
            }
            // Who reviews and who judges (task 390).
            if !stage.agents.isEmpty {
                sections.append(
                    section("### \(agentsName(language)) {\(TrackerWorkflowReading.agentsTag)}", stage.agents.text))
            }
            // The additions to a reviewer's brief (task 388).
            if !stage.brief.isEmpty {
                sections.append(
                    section("### \(briefName(language)) {\(TrackerWorkflowReading.briefTag)}", written(stage.brief)))
            }
            // And to a judge's (task 389).
            if !stage.judge.isEmpty {
                sections.append(
                    section("### \(judgeName(language)) {\(TrackerWorkflowReading.judgeTag)}", written(stage.judge)))
            }
        }
        for event in [TrackerEvent.returned, .done, .dropped] {
            guard let text = cycle.events[event] else { continue }
            sections.append(
                section("## \(eventName(event, language)) {on: \(event.rawValue)}", written(text)))
        }
        return sections
    }

    /// The type sections of a stage, in the order of the types, as much of
    /// the texts written once as `sharing` says. A reader joins a type's
    /// sections by an empty line, so the shared beginning and the rest read
    /// as the whole.
    static func typeSections(_ texts: [TrackerTaskType: String], sharing: TypeSharing)
        -> [(types: [TrackerTaskType], text: String)]
    {
        let types = TrackerTypeKey.ordered(texts.keys)
        guard sharing != .none else { return types.map { ([$0], texts[$0]!) } }

        var groups: [(types: [TrackerTaskType], text: String)] = []
        for type in types {
            let text = texts[type]!
            if let index = groups.firstIndex(where: { same($0.text, text) }) {
                groups[index].types.append(type)
            } else {
                groups.append(([type], text))
            }
        }
        guard sharing == .beginnings, groups.count > 1 else { return groups }

        let paragraphs = groups.map { $0.text.scalarComponents(separatedBy: "\n\n") }
        var common = 0
        while paragraphs.allSatisfy({ common < $0.count }),
            paragraphs.allSatisfy({ same($0[common], paragraphs[0][common]) })
        {
            common += 1
        }
        // No paragraph every text begins with: nothing to take out.
        guard common > 0 else { return groups }

        var result = [(types, paragraphs[0].prefix(common).joined(separator: "\n\n"))]
        for (group, parts) in zip(groups, paragraphs) where parts.count > common {
            result.append((group.types, parts.dropFirst(common).joined(separator: "\n\n")))
        }
        return result
    }

    private static func section(_ heading: String, _ text: String) -> String {
        text.isEmpty ? heading : heading + "\n" + text
    }

    private static func cycleName(_ kind: TrackerCycleKind, _ language: AppLanguage.Resolved)
        -> String
    {
        switch (kind, language) {
        case (.task, .en): "Task"
        case (.task, .ru): "Задача"
        case (.epic, .en): "Epic"
        case (.epic, .ru): "Эпик"
        case (.release, .en): "Release"
        case (.release, .ru): "Выпуск"
        }
    }

    /// The name of the heading of a stage's additions to a reviewer's
    /// brief: for a reader, not the program.
    private static func briefName(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "Reviewer's brief"
        case .ru: "Задание ревьюеру"
        }
    }

    /// The same of who reviews and who judges.
    private static func agentsName(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "Who reviews"
        case .ru: "Кто ревьюит"
        }
    }

    /// The same of its additions to a judge's brief.
    private static func judgeName(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: "Judge's brief"
        case .ru: "Задание судье"
        }
    }

    /// The name of a type section's heading: for a reader, not the program.
    /// A key other than the standard three is its own name (task 424).
    private static func typeName(_ type: TrackerTaskType, _ language: AppLanguage.Resolved)
        -> String
    {
        let names: (en: String, ru: String)
        switch type {
        case .feature: names = ("Feature", "Фича")
        case .bug: names = ("Bug", "Баг")
        case .debt: names = ("Debt", "Техдолг")
        default: return type.rawValue
        }
        switch language {
        case .en: return names.en
        case .ru: return names.ru
        }
    }

    private static func eventName(_ event: TrackerEvent, _ language: AppLanguage.Resolved)
        -> String
    {
        switch (event, language) {
        case (.returned, .en): "Returned"
        case (.returned, .ru): "Вернули"
        case (.done, .en): "Done"
        case (.done, .ru): "Закрыли"
        case (.dropped, .en): "Dropped"
        case (.dropped, .ru): "Сняли"
        }
    }

    // MARK: - Template

    /// The starting file of an addition over `base`: the mark, a hint in a
    /// comment, then every cycle and stage of the base as an empty section. An
    /// empty section changes nothing, so the file is the base from the start.
    /// Skeleton headings carry the id only: other tags on an adding section warn.
    static func overlayTemplate(
        over base: TrackerWorkflow, forProject: Bool, language: AppLanguage.Resolved
    ) -> String {
        var sections = [
            TrackerWorkflowDocument.extendsMark + "\n"
                + hint(over: base, forProject: forProject, language: language)
        ]
        for kind in [TrackerCycleKind.task, .epic, .release] {
            guard let cycle = base.cycles[kind] else { continue }
            sections.append("# " + cycleName(kind, language))
            for stage in cycle.stages {
                sections.append("## \(stage.name) {id: \(stage.id)}")
            }
        }
        sections.append(TrackerNoTask.title(language))
        return sections.joined(separator: "\n\n") + "\n"
    }

    /// The comment: each action as a whole heading, naming real stages of the
    /// base's task cycle. Replace the second to last stage; drop the last
    /// optional one without a gate or with one that holds only once entered
    /// (the trial), else the first; a new stage goes after the one before the
    /// dropped, else after the first; a new first one goes before the first.
    /// A stage not for bugs is the first optional one before the last, else
    /// the first before it: the last stage is every type's (task 104).
    private static func hint(
        over base: TrackerWorkflow, forProject: Bool, language: AppLanguage.Resolved
    ) -> String {
        let stages = base.cycles[.task]?.stages ?? []
        let first = stages.first
        let replaced = stages.count >= 2 ? stages[stages.count - 2] : first
        let droppedIndex =
            stages.lastIndex { $0.optional && (!$0.gate || $0.gateOnEntry) }
            ?? (stages.isEmpty ? nil : 0)
        let dropped = droppedIndex.map { stages[$0] }
        let beforeDropped = droppedIndex.flatMap { $0 > 0 ? stages[$0 - 1] : nil } ?? first
        let notLast = stages.dropLast()
        let excepted = notLast.first { $0.optional } ?? notLast.first

        // A closing mark inside a name would end the comment early.
        func safe(_ text: String) -> String { text.replacingOccurrences(of: "-->", with: "-- >") }
        func heading(_ name: String, _ id: String, _ tag: String) -> String {
            safe("## \(name) {id: \(id), \(tag)}")
        }
        let replace = replaced.map { heading($0.name, $0.id, "replace") } ?? ""
        let drop = dropped.map { heading($0.name, $0.id, "drop") } ?? ""
        let demo = language == .ru ? "Демо" : "Demo"
        let scout = language == .ru ? "Разведка" : "Scout"
        let newStage = heading(demo, "demo", "after: \(beforeDropped?.id ?? "")")
        let newFirst = heading(scout, "scout", "before: \(first?.id ?? "")")
        let except = excepted.map { heading($0.name, $0.id, "except: bug") } ?? ""
        let typed = "### \(typeName(.bug, language)) {type: bug}"

        // Continuation lines stand under the text after the label. Each
        // example heading ends its line, so it is copied whole.
        let pad = String(repeating: " ", count: 25)
        let lines: [String]
        switch language {
        case .ru:
            let common = forProject ? "общему" : "стандартному"
            let ofCommon = forProject ? "общего" : "стандартного"
            lines = [
                "<!-- Дополнение к \(common) порядку работы. Агенты этот комментарий не видят.",
                "     Всё, о чём файл молчит, берётся из \(ofCommon) порядка, и его правки",
                "     приходят сюда сами. Пустой раздел ничего не меняет.",
                "",
                "     Дописать к этапу:   текст под его заголовком.",
                "     Заменить этап:      \(replace)",
                pad + "и под ним новый текст целиком.",
                "     Убрать этап:        \(drop)",
                "     Новый этап:         \(newStage)",
                "     Новый первый этап:  \(newFirst)",
                "     Этапа нет у типа:   \(except)",
                "     Текст для типа:     \(typed)",
                pad + "под заголовком этапа, а под ним — текст",
                pad + "для задач этого типа.",
                "     Сессии без задачи:  # Без задачи",
                pad + "под ним — что ей сказать ещё; с {replace} —",
                pad + "вместо прежнего («заводи задачу сразу»),",
                pad + "с {drop} — не говорить ничего.",
            ] + (forProject ? [
                "     Имена сессий:       # Сессии {name: имя, field: ключ-поля}",
                pad + "краткое имя проекта вместо папки и поля",
                pad + "задачи, по которым зовут её сессию.",
                "     Другие репозитории: # Репозитории",
                pad + "и под ним по строке на каждый:",
                pad + "- ../папка {main: основная-ветка}",
            ] : []) + [
                "     Ключ (id) — строчная латиница, цифры и дефис. -->",
            ]
        case .en:
            let word = forProject ? "common" : "standard"
            lines = [
                "<!-- An addition to the \(word) workflow. Agents do not see this comment.",
                "     Whatever this file leaves out comes from the \(word) workflow, and its",
                "     edits reach here by themselves. An empty section changes nothing.",
                "",
                "     Add to a stage:     text under its heading.",
                "     Replace a stage:    \(replace)",
                pad + "and the whole new text under it.",
                "     Drop a stage:       \(drop)",
                "     New stage:          \(newStage)",
                "     New first stage:    \(newFirst)",
                "     Not for a type:     \(except)",
                "     Text for a type:    \(typed)",
                pad + "under a stage's heading, and under it the",
                pad + "text for tasks of the type.",
                "     With no task:       # Without a task",
                pad + "and under it what else to tell such a session;",
                pad + "with {replace}, instead of what it is told",
                pad + "(\"add a task at once\"), with {drop}, nothing.",
            ] + (forProject ? [
                "     Session names:      # Sessions {name: short, field: field-key}",
                pad + "the project's short name for its folder's,",
                pad + "and the task fields its session goes by.",
                "     Other repositories: # Repositories",
                pad + "and under it a line for each:",
                pad + "- ../folder {main: main-branch}",
            ] : []) + [
                "     An id is lowercase latin letters, digits and hyphens. -->",
            ]
        }
        return lines.joined(separator: "\n")
    }
}
