import Foundation

/// The summary of a task a reviewer reads (task 388): `about.md` of a
/// brief's package. The tracker gathers it by who wrote each entry and by
/// its own history: the request and the epic's, sessions' edits of them as
/// a diff, the owner's words, the questions put to them with their answers,
/// their decisions on offers and the documents they accepted, as accepted.
/// Nothing a session wrote goes in but the diff of its edit: no reasons,
/// no verdicts, no reports, no results of rounds.
enum TrackerBriefAbout {
    /// One item, the task or its epic.
    struct Item {
        let number: Int
        let doc: TrackerDocument
        /// Where its files are, as the package names them: `task` or `epic`.
        let folder: String
    }

    /// What the summary reads past the documents.
    struct Reading {
        /// A picture of the item's folder, by name.
        var picture: (_ folder: String, _ name: String) -> Data?
        /// The contents of a blob of the tracker's history.
        var blob: (_ hash: String) -> Data?
        /// The task's file as it is now, by name; nil when it is gone.
        var current: (_ name: String) -> Data?
        /// A stage's name for the reader, by key.
        var stageName: (_ key: String) -> String
        var zone: TimeZone = .current
    }

    struct Summary: Equatable {
        let text: String
        /// The files of the package besides the text, by path in it.
        let files: [String: Data]
    }

    static func summary(
        task: Item, epic: Item?, language: AppLanguage.Resolved, by names: TrackerMentions, reading: Reading
    ) -> Summary {
        let words = Words(language)
        var files: [String: Data] = [:]
        var parts: [String] = []

        func withPictures(_ text: String, of item: Item) -> String {
            var out = text
            for name in Set(TrackerFormat.pictures(in: text)).sorted() {
                guard let data = reading.picture(item.folder, name) else { continue }
                let path = "\(item.folder)/\(name)"
                files[path] = data
                out = out.replacingOccurrences(of: "](\(name))", with: "](\(path))")
            }
            return out
        }

        parts.append(words.title(task.number, task.doc.title ?? ""))
        for item in [task] + (epic.map { [$0] } ?? []) {
            let isEpic = item.folder == "epic"
            var section = [isEpic ? words.epicRequest(item.number, item.doc.title ?? "") : words.request]
            let body = item.doc.body.trimmingCharacters(in: .whitespacesAndNewlines)
            section.append(body.isEmpty ? words.empty : withPictures(body, of: item))
            for edit in requestEdits(in: item.doc) {
                section.append(words.edited(at: edit.at, by: edit.by) + "\n\n```diff\n" + edit.diff + "\n```")
            }
            parts.append(section.joined(separator: "\n\n"))
        }

        // The owner's words, in time: the task's, and the epic's said to it.
        var said: [(moment: Date, order: Int, at: String, text: String)] = []
        for item in [task] + (epic.map { [$0] } ?? []) {
            for entry in item.doc.entries where entry.author == "owner" {
                if item.folder == "epic",
                    !TrackerDesk.saidTo(entry.text, addressee: task.number, by: names).contains(task.number)
                {
                    continue
                }
                let text = TrackerDesk.unquoted(entry.text).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let place = item.folder == "epic" ? words.inEpic : words.inTask
                said.append(
                    (
                        TrackerFormat.moment(entry.at, zone: reading.zone) ?? .distantPast, said.count,
                        "\(entry.at) · \(place)", withPictures(text, of: item)
                    ))
            }
        }
        said.sort { ($0.moment, $0.order) < ($1.moment, $1.order) }
        parts.append(
            ([words.ownersWords] + (said.isEmpty ? [words.none] : said.map { "### \($0.at)\n\n\($0.text)" }))
                .joined(separator: "\n\n"))

        // The questions with the owner's answers: the task's, and the
        // epic's put to it as its words are (review of task 388, round 1,
        // finding 2).
        var asked: [String] = []
        for item in [task] + (epic.map { [$0] } ?? []) {
            let isEpic = item.folder == "epic"
            var ends: [Int: TrackerQuestionEnd] = [:]
            for entry in item.doc.entries {
                if let outcome = TrackerFormat.questionEnd(in: entry) { ends[outcome.question] = outcome.end }
            }
            for question in TrackerFormat.questions(in: item.doc) {
                if isEpic,
                    !TrackerDesk.saidTo(question.title + "\n" + question.text, addressee: task.number, by: names)
                        .contains(task.number)
                {
                    continue
                }
                let name = isEpic ? words.epicQuestion(question.number) : words.question(question.number)
                // Without its text: the session writes it, and it retells the
                // rounds before (review of task 388, round 1, finding 1; the
                // owner's answer A to question 10).
                var lines = ["### \(name): \(question.title)"]
                if !question.options.isEmpty {
                    lines.append("")
                    lines += question.options.enumerated().map { "\($0.offset + 1). \($0.element)" }
                }
                lines += ["", words.answer(ends[question.number])]
                asked.append(lines.joined(separator: "\n"))
            }
        }
        if !asked.isEmpty { parts.append(([words.questions] + asked).joined(separator: "\n\n")) }

        let offers = TrackerFormat.offers(in: task.doc)
        if !offers.isEmpty {
            var decided: [Int: TrackerOfferDecision] = [:]
            for entry in task.doc.entries {
                if let decision = TrackerFormat.offerDecision(in: entry) { decided[decision.offer] = decision }
            }
            parts.append(
                ([words.offers]
                    + offers.map { offer in
                        let decision =
                            decided[offer.number]
                            ?? task.doc.offers[offer.number].map { TrackerOfferDecision(offer: offer.number, state: $0) }
                        return "- \(words.offer(offer.number)) «\(offer.title)»: \(words.decision(decision))"
                    }).joined(separator: "\n"))
        }

        // The documents of the stages passed, as passed.
        let accepted = task.doc.acceptedFiles
        // A step from a gate in auto leaves no note of passing it: its
        // documents say it passed.
        var passed = passedGates(in: task.doc)
        for file in accepted where !passed.contains(file.stage) { passed.append(file.stage) }
        var documents: [String] = []
        for stage in passed {
            let named = accepted.filter { $0.stage == stage }
            guard !named.isEmpty else {
                documents.append("- " + words.notNamed(reading.stageName(stage)))
                continue
            }
            for file in named {
                let path = "accepted/\(stage)/\(file.name)"
                var line = "- \(words.stageLabel(reading.stageName(stage))): `\(path)`"
                if let data = reading.blob(file.blob) {
                    files[path] = data
                } else {
                    line = "- \(words.stageLabel(reading.stageName(stage))): `\(file.name)` — \(words.lost)"
                }
                if !file.byOwner { line += " — " + words.notByOwner }
                let now = reading.current(file.name).map {
                    TrackerFolderContent.blobHash($0, hashLength: file.blob.count)
                }
                if now != file.blob { line += " — " + words.changedSince }
                documents.append(line)
            }
        }
        if !documents.isEmpty { parts.append(([words.documents] + documents).joined(separator: "\n")) }

        return Summary(text: parts.joined(separator: "\n\n") + "\n", files: files)
    }

    /// The gates the task passed, by key, in the order they passed, each
    /// once: by the owner's press, on their word, or in auto.
    static func passedGates(in doc: TrackerDocument) -> [String] {
        var keys: [String] = []
        func add(_ key: String) { if TrackerStageRules.isKey(key), !keys.contains(key) { keys.append(key) } }
        for entry in doc.entries where entry.author == "note" {
            let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let first = text.prefix { $0 != "\n" }
            if let key = TrackerDesk.acceptedStage(entry) {
                add(key)
            } else if first.hasPrefix("stage "), let space = first.dropFirst(6).firstIndex(of: " "),
                first[space...].hasPrefix(" accepted by ")
            {
                add(String(first[first.index(first.startIndex, offsetBy: 6)..<space]))
            } else if first.hasPrefix("gate "), first.hasSuffix(" passed: mode auto") {
                add(String(first.dropFirst(5).dropLast(" passed: mode auto".count)))
            }
        }
        return keys
    }

    /// Sessions' edits of the request, without their reasons.
    static func requestEdits(in doc: TrackerDocument) -> [(at: String, by: String, diff: String)] {
        doc.entries.compactMap { entry in
            guard TrackerDesk.isRequestEditNote(entry) else { return nil }
            var lines = entry.text.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
            let head = String(lines.removeFirst().dropFirst("request edited by ".count))
            let by = head.range(of: ": ").map { String(head[..<$0.lowerBound]) } ?? head
            while lines.last == "" { lines.removeLast() }
            return (entry.at, by, lines.joined(separator: "\n"))
        }
    }

    // MARK: Words

    private struct Words {
        let ru: Bool

        init(_ language: AppLanguage.Resolved) { ru = language == .ru }

        func title(_ number: Int, _ title: String) -> String {
            ru
                ? "# О задаче #\(number) «\(title)»\n\nВыжимку собрал трекер Saqlume: запрос, слова владельца, его ответы и решения, документы, которые он принял. Написанного исполнителем здесь нет."
                : "# About task #\(number) “\(title)”\n\nThe Saqlume tracker gathered this summary: the request, the owner's words, their answers and decisions, the documents they accepted. Nothing the session that did the task wrote is here."
        }

        var request: String { ru ? "## Запрос" : "## Request" }
        func epicRequest(_ number: Int, _ title: String) -> String {
            ru ? "## Запрос эпика #\(number) «\(title)»" : "## Request of epic #\(number) “\(title)”"
        }
        var empty: String { ru ? "(пусто)" : "(empty)" }
        func edited(at: String, by: String) -> String {
            ru ? "Сессия \(by) изменила запрос \(at):" : "Session \(by) edited the request at \(at):"
        }
        var ownersWords: String { ru ? "## Слова владельца" : "## The owner's words" }
        var inTask: String { ru ? "в задаче" : "in the task" }
        var inEpic: String { ru ? "в эпике" : "in the epic" }
        var none: String { ru ? "Нет." : "None." }
        var questions: String { ru ? "## Вопросы владельцу" : "## Questions to the owner" }
        func question(_ number: Int) -> String { ru ? "Вопрос \(number)" : "Question \(number)" }
        func epicQuestion(_ number: Int) -> String {
            ru ? "Вопрос \(number) в эпике" : "Question \(number) in the epic"
        }

        func answer(_ end: TrackerQuestionEnd?) -> String {
            switch end {
            case .option(let number, let option)?:
                return ru ? "Ответ владельца: вариант \(number) «\(option)»." : "The owner's answer: option \(number) “\(option)”."
            case .words(let words)?:
                return (ru ? "Ответ владельца своими словами:" : "The owner's answer in their words:") + "\n\n" + words
            case .onWord(_, _, let quote)?:
                return (ru ? "Словами владельца, закрыто сессией:" : "In the owner's words, closed by the session:")
                    + "\n\n" + quote
            case .withdrawn?:
                return ru ? "Без ответа: вопрос снят." : "No answer: the question was withdrawn."
            case .lapsed?, nil:
                return ru ? "Без ответа." : "No answer."
            }
        }

        var offers: String { ru ? "## Решения владельца по предложениям" : "## The owner's decisions on offers" }
        func offer(_ number: Int) -> String { ru ? "Предложение \(number)" : "Offer \(number)" }

        func decision(_ decision: TrackerOfferDecision?) -> String {
            switch decision?.state {
            case .task?:
                let task = decision?.task.map { " #\($0)" } ?? ""
                let project = decision?.project.map { ru ? " в проекте \($0)" : " in \($0)" } ?? ""
                return ru ? "завести задачу\(task)\(project)" : "make a task\(task)\(project)"
            case .fix?: return ru ? "исправить здесь" : "fix it here"
            case .drop?: return ru ? "снять" : "drop it"
            default: return ru ? "без решения" : "not decided"
            }
        }

        var documents: String { ru ? "## Принятые документы" : "## Documents accepted" }
        func stageLabel(_ name: String) -> String { ru ? "Этап «\(name)»" : "Stage “\(name)”" }
        func notNamed(_ name: String) -> String {
            ru
                ? "Документы этапа «\(name)» не названы: сверяйся с запросом и словами владельца."
                : "The documents of stage “\(name)” are not named: check against the request and the owner's words."
        }
        var notByOwner: String { ru ? "владелец не принимал" : "the owner did not accept it" }
        var changedSince: String { ru ? "файл с тех пор меняли" : "the file was changed since" }
        var lost: String { ru ? "принятый текст не найден в истории трекера" : "the text accepted is not in the tracker's history" }
    }
}
