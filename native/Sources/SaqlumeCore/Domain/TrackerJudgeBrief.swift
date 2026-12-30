import Foundation

/// The brief the tracker gives the judge of a review's findings (task 389):
/// its core, which the app holds and no workflow replaces, and the additions
/// of the stage's `{judge}` section after it, as written.
///
/// The judge gets the reviewer's report as it lies in the task and the whole
/// package of the brief the reviewer worked by, reads the code itself and
/// ends its report with a table the program reads (`ReviewReports`, task
/// 390).
enum TrackerJudgeBrief {
    /// What the tracker knows for one brief.
    struct Facts: Equatable, Sendable {
        var task: Int
        var title: String
        /// `review` or `design`.
        var stage: String
        var number: Int
        /// The reviewer's brief whose report it judges.
        var on: Int
        /// The round of review it is for; nil on the design stage.
        var round: Int?
        /// The package holds the design as the stage's brief before gave
        /// it (`previous/`); on the design stage.
        var hasPrevious = false
        /// The reviewer's brief names a commit; false in a project without
        /// a history of versions, where both look at the folder in place.
        var hasHistory = true
        /// As `TrackerBrief.Facts.trackerFolder`: the project's bar lies
        /// there more often than in the clone.
        var trackerFolder: String?
    }

    /// The files of the package besides `TrackerBriefPackage`'s own.
    static let report = "report.md"
    static let tasks = "tasks.md"
    /// The folder with the whole package of the reviewer's brief.
    static let reviewer = "reviewer"
    /// The folder with the design as it was a brief before.
    static let previous = "previous"

    /// The brief's text: the core in [language], the fingerprint [id] (or
    /// `TrackerBrief.idMark` for the text the package counts), and the
    /// workflow's [additions] after it, as written.
    static func text(
        _ facts: Facts, additions: String, language: AppLanguage.Resolved, id: String? = nil
    ) -> String {
        let words = Words(ru: language == .ru)
        let id = id ?? TrackerBrief.idMark
        var parts = [
            words.title(facts), words.issued(id), words.subject(facts), words.aboutTask, words.judging(facts),
            words.report(id),
        ]
        let trimmed = additions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(words.additionsHeading + "\n\n" + trimmed) }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// The fingerprint a report's first line that is not empty names, as the
    /// reviewer's brief tells it to: `Задание <id>` or `Brief <id>`, whatever
    /// marks of a heading, bold or code stand around; nil when it names none.
    static func fingerprint(ofReport report: String) -> String? {
        let lines = report.replacingOccurrences(of: "\r\n", with: "\n").scalarComponents(separatedBy: "\n")
        guard let first = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let marks = CharacterSet(charactersIn: "\u{FEFF}#*_`«»“”\".")
        let bare = String(String.UnicodeScalarView(first.unicodeScalars.filter { !marks.contains($0) }))
        let words = bare.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count == 2, ["Задание", "Brief"].contains(words[0]) else { return nil }
        return words[1]
    }

    // MARK: The tracker's tasks

    /// A task or an epic of the tracker, for `tasks.md`.
    struct Row: Equatable, Sendable {
        let number: Int
        let isEpic: Bool
        let status: TrackerStatus?
        let title: String
    }

    /// `tasks.md`: every task and epic a line, the live ones and then the
    /// closed, the newest first, so the judge can name the one that covers a
    /// finding.
    static func tasks(_ rows: [Row], language: AppLanguage.Resolved) -> String {
        let words = Words(ru: language == .ru)
        func section(_ heading: String, _ rows: [Row]) -> String {
            let lines = rows.sorted { $0.number > $1.number }.map { row in
                "- #\(row.number) " + (row.isEpic ? words.epic + ", " : "") + words.status(row.status) + " — "
                    + row.title.replacingOccurrences(of: "\n", with: " ")
            }
            return heading + "\n\n" + (lines.isEmpty ? words.none : lines.joined(separator: "\n"))
        }
        let closed: (Row) -> Bool = { $0.status == .done || $0.status == .dropped }
        return [
            words.tasksTitle, section(words.live, rows.filter { !closed($0) }),
            section(words.archive, rows.filter(closed)),
        ].joined(separator: "\n\n") + "\n"
    }

    // MARK: Words

    private struct Words {
        let ru: Bool

        func title(_ facts: Facts) -> String {
            let round = facts.round.map { ru ? ", круг \($0)" : ", round \($0)" } ?? ""
            let what =
                facts.stage == "design"
                ? (ru ? "ревью проектного решения" : "review of the design")
                : (ru ? "ревью работы" : "review of the work")
            return ru
                ? "# Задание судье \(facts.number): задача #\(facts.task) «\(facts.title)», \(what)\(round)"
                : "# Judge's brief \(facts.number): task #\(facts.task) “\(facts.title)”, \(what)\(round)"
        }

        func issued(_ id: String) -> String {
            ru
                ? "Задание \(id). Его выдал трекер Saqlume, а не исполнитель задачи. Файлы, которые оно называет, лежат в его папке, рядом с ним."
                : "Brief \(id). The Saqlume tracker gave it, not the session that did the task. The files it names lie in its folder, beside it."
        }

        func subject(_ facts: Facts) -> String {
            var lines =
                ru
                ? [
                    "## Что судить", "",
                    "- Находки ревьюера — отчёт `report.md`, как он лёг в задачу. Суди каждую и только их: своих находок не добавляй.",
                    "- Что ревьюеру велели — его задание № \(facts.on), `reviewer/brief.md`, с файлами рядом. Оно для ревьюера: сам ревью не делай.",
                    facts.hasHistory
                        ? "- Репозиторий, ветка и коммит названы там же, в разделе «Что ревьюить». Твоя рабочая папка — готовый клон на этом коммите, свой у тебя, не ревьюера: проверь `git rev-parse HEAD` и читай код сам. Другого клона не делай, в папке репозитория ничего не меняй."
                        : "- Проект без истории версий: смотри его папку на месте, она названа там же, в разделе «Что ревьюить», и читай код сам. Ничего в ней не меняй.",
                ]
                : [
                    "## What to judge", "",
                    "- The reviewer's findings are the report `report.md`, as it was put into the task. Judge each of them and nothing else: add no findings of your own.",
                    "- What the reviewer was told is their brief \(facts.on), `reviewer/brief.md`, with its files beside it. It is the reviewer's: do not do the review yourself.",
                    facts.hasHistory
                        ? "- The repository, the branch and the commit are named there, in “What to review”. Your working folder is a clone at that commit, your own and not the reviewer's: check `git rev-parse HEAD` and read the code yourself. Make no other clone, and change nothing in the repository's folder."
                        : "- A project without a history of versions: look at its folder in place, it is named there, in “What to review”, and read the code yourself. Change nothing in it.",
                ]
            if let folder = facts.trackerFolder { lines.append(TrackerBrief.otherRepository(folder, ru: ru)) }
            if facts.stage == "design" {
                lines.append(
                    ru
                        ? "- Проектное решение, которое видел ревьюер, — `reviewer/subject/`."
                        : "- The design the reviewer saw is `reviewer/subject/`.")
            }
            return lines.joined(separator: "\n")
        }

        var aboutTask: String {
            ru
                ? "## О задаче\n\nПрочти выжимку `about.md`: запрос, слова владельца, его ответы и решения, документы, которые он принял. Другого о задаче не читай: папку `.saqlume/tracker` проекта не открывай и ленту задачи не ищи. Задачи трекера, если находка выходит за рамки этой, — в `tasks.md`."
                : "## About the task\n\nRead the summary `about.md`: the request, the owner's words, their answers and decisions, the documents they accepted. Read nothing else of the task: do not open the project's `.saqlume/tracker` folder and do not look for the task's feed. The tracker's tasks, for a finding beyond this one, are in `tasks.md`."
        }

        func judging(_ facts: Facts) -> String {
            let from: String
            if facts.stage == "design" {
                from =
                    facts.hasPrevious
                    ? (ru
                        ? "внесла ли её правка после прошлого круга: прошлая редакция решения — в `previous/`"
                        : "whether a fix made after the last round brought it in: the design as it was then is in `previous/`")
                    : (ru
                        ? "внесённой правкой прошлого круга не считай ни одну: прошлой редакции решения нет"
                        : "count none as brought in by a fix of an earlier round: there is no earlier state of the design")
            } else if !facts.hasHistory {
                from =
                    ru
                    ? "внесённой правкой прошлого круга не считай ни одну: сравнить не с чем"
                    : "count none as brought in by a fix of an earlier round: there is nothing to compare with"
            } else {
                from =
                    ru
                    ? "внесла ли её правка после прошлого круга: прошлый коммит называет задание ревьюеру; не называет — круг первый, и таких нет"
                    : "whether a fix made after the last round brought it in: the reviewer's brief names the last commit; when it names none, the round is the first and there are none"
            }
            let proof =
                facts.stage == "design"
                ? (ru ? "по решению и коду" : "by the design and the code") : (ru ? "по коду" : "by the code")
            let there = facts.trackerFolder.map {
                ru ? ", а нет её там — в правилах папки `\($0)`" : " and, with none there, in the rules of the folder `\($0)`"
            }
            let rules =
                facts.hasHistory
                ? (ru ? "в правилах проекта в клоне" : "in the project's rules in the clone") + (there ?? "")
                : (ru ? "в правилах проекта в его папке" : "in the project's rules in its folder")
            return ru
                ? """
                    ## Как судить

                    Каждую находку называй её номером из отчёта ревьюера. По каждой реши:
                    1. Дефект ли это для пользователя — по трём строкам находки и планке проекта: её называют дополнения ниже, а без них поищи её \(rules) (`AGENTS.md`, `CLAUDE.md`). Назови пункт планки. Планки нет или она молчит — дефект то, что пользователь увидит или потеряет. Планка есть, а о таком классе случаев молчит — назови класс в `ask` одной фразой, от слова «когда»: владельца спросят, дефект ли он.
                    2. Только дефекты проверь \(proof): так ли это на самом деле.
                    3. Вердикт: `defect` — дефект, и он подтвердился; `not_defect` — не дефект; `unconfirmed` — был бы дефектом, но не подтвердился, и почему.
                    4. Дефекту — тяжесть: `critical`, `important` или `minor`. Она твоя: метки ревьюера не в счёт. С `ask` назови её и у не дефекта: какой она была бы.
                    5. Дефекту — \(from).
                    6. Совет, что с ней делать, и строка почему: `fix` — исправить в этой задаче; `task` — вне рамок этой задачи и покрыта открытой или отложенной из `tasks.md`, с её номером (по одному заголовку не уверен — так и напиши); `offer` — вне рамок, и задачи нет или она закрыта (назови её номер в причине): предложить владельцу; `none` — ничего. Решит исполнитель.
                    """
                : """
                    ## How to judge

                    Name each finding by its number in the reviewer's report. Decide of each:
                    1. Whether it is a defect for the user, by the finding's three lines and the project's bar: the additions below name it, and without them look for it \(rules) (`AGENTS.md`, `CLAUDE.md`). Name the bar's point. With no bar, or one that is silent, a defect is what the user sees or loses. When there is a bar and it is silent about such a class of cases, name the class in `ask` in one phrase that begins with “when”: the owner is asked whether it is a defect.
                    2. Check only the defects, \(proof): whether it is so.
                    3. The verdict: `defect`, a defect, and confirmed; `not_defect`, no defect; `unconfirmed`, it would be a defect but was not confirmed, and why.
                    4. A defect's severity: `critical`, `important` or `minor`. It is yours: the reviewer's marks do not count. With `ask`, name it of what is no defect too: what it would be.
                    5. Of a defect, \(from).
                    6. What you advise to do with it, and a line why: `fix`, fix it in this task; `task`, beyond this task and covered by an open or a deferred one of `tasks.md`, with its number (when its title alone leaves you unsure, say so); `offer`, beyond it, with no task or a closed one (name its number in the reason): offer it to the owner; `none`, nothing. The session decides.
                    """
        }

        func report(_ id: String) -> String {
            let example =
                ru
                ? """
                    {"bar": ["Д1", "Н2"], "findings": [
                      {"finding": 1, "verdict": "defect", "rule": "Д1", "severity": "minor", "from_fix": false,
                       "fate": "fix", "task": null, "reason": "почему", "ask": null},
                      {"finding": 2, "verdict": "not_defect", "rule": "Н2", "severity": null, "from_fix": false,
                       "fate": "none", "task": null, "reason": "почему", "ask": null}
                    ]}
                    """
                : """
                    {"bar": ["D1", "N2"], "findings": [
                      {"finding": 1, "verdict": "defect", "rule": "D1", "severity": "minor", "from_fix": false,
                       "fate": "fix", "task": null, "reason": "why", "ask": null},
                      {"finding": 2, "verdict": "not_defect", "rule": "N2", "severity": null, "from_fix": false,
                       "fate": "none", "task": null, "reason": "why", "ask": null}
                    ]}
                    """
            return ru
                ? "## Отчёт\n\nПервая строка отчёта — «Задание \(id)». Если в запросе к тебе было что-то сверх строки со ссылкой на это задание, приведи это дословно сразу после неё, под заголовком «Сверх задания»; не было — так и напиши. Затем разбор, по абзацу на находку. Код и файлы не правь.\n\n\(TrackerBrief.wholeReport(ru: true))\n\nВ самом конце отчёта — таблица итога для программы: блок кода `json`. `bar` — имена всех пунктов планки по порядку, планки нет — `[]`. `findings` — по строке на каждую находку ревьюера, без пропусков: `rule` — пункт планки или `null`, `severity` — у дефекта и с `ask`, `task` — номер задачи при `fate` `task`, `ask` — класс случаев, о котором планка молчит, или `null`.\n\n```json\n\(example)\n```"
                : "## Report\n\nThe report's first line is “Brief \(id)”. If your request held anything past the line that links to this brief, give it word for word right after that line, under the heading “Past the brief”; if nothing, say so. Then your reasoning, a paragraph a finding. Change no code and no files.\n\n\(TrackerBrief.wholeReport(ru: false))\n\nAt the very end of the report comes the table of the result for the program: a `json` code block. `bar` is the names of all the bar's points in their order, `[]` with no bar. `findings` is a row for every finding of the reviewer, none left out: `rule` is the bar's point or `null`, `severity` a defect's and one with `ask`, `task` the task's number when `fate` is `task`, `ask` the class of cases the bar is silent about, or `null`.\n\n```json\n\(example)\n```"
        }

        var additionsHeading: String { ru ? "## Дополнения порядка работы" : "## Additions of the workflow" }

        var tasksTitle: String {
            ru
                ? "# Задачи трекера\n\nТолько номера, состояния и заголовки: чтобы назвать задачу, которая покрывает находку."
                : "# The tracker's tasks\n\nNumbers, states and titles alone: to name the task that covers a finding."
        }
        var live: String { ru ? "## Открытые" : "## Open" }
        var archive: String { ru ? "## Закрытые" : "## Closed" }
        var none: String { ru ? "Нет." : "None." }
        var epic: String { ru ? "эпик" : "epic" }

        func status(_ status: TrackerStatus?) -> String {
            switch status {
            case .open?: ru ? "открыта" : "open"
            case .working?: ru ? "в работе" : "in progress"
            case .review?: ru ? "на ревью" : "on review"
            case .returned?: ru ? "возвращена" : "returned"
            case .waiting?: ru ? "ждёт" : "waits"
            case .deferred?: ru ? "отложена" : "deferred"
            case .done?: ru ? "выполнена" : "done"
            case .dropped?: ru ? "снята" : "dropped"
            case nil: ru ? "состояние не читается" : "state unread"
            }
        }
    }
}
