import Foundation

/// The brief the tracker gives a reviewer (task 388): its core, which the
/// app holds and no workflow replaces (the owner's choice 1C), with the
/// facts the tracker learned itself, and the additions of the stage's
/// `{brief}` section after it, as written.
///
/// The core keeps the reviewer to the brief: the clone the app made it at the
/// named commit (task 390),
/// the summary of the task and nothing else of it, findings in three lines,
/// the brief's fingerprint on the report's first line and, word for word,
/// anything the reviewer was told past the line that sent it here.
enum TrackerBrief {
    /// What the tracker learned for one brief.
    struct Facts: Equatable, Sendable {
        var task: Int
        var title: String
        /// `review` or `design`.
        var stage: String
        var number: Int
        /// The round of review it is for; nil on the design stage.
        var round: Int?
        /// The working copy's root and branch; nil in a project without a
        /// history of versions.
        var repository: String
        var branch: String?
        var commit: String?
        /// Where the review of the work begins; nil on the design stage.
        var base: String?
        /// The commits of the range merged into the main branch since the
        /// work began.
        var merged: [Merged] = []
        /// The commit of the brief the last round's result named; nil when
        /// the review is a full one.
        var previousCommit: String?
        /// Whether `previousCommit` comes before `commit`: no, after a
        /// rebase, and the changes are compared with `range-diff`.
        var previousIsAncestor = true
        /// The task's start was not recorded: the base is the main branch's
        /// tip now.
        var noStart = false
        /// With `noStart`: the base is the main branch's tip when the task
        /// first entered build, by the time in the feed.
        var startByTime = false
        /// The project's folder, where the tracker lies, when the work is in
        /// another of its repositories (task 469); nil in the tracker's own.
        var trackerFolder: String?
        /// With `noStart`, in a project of several repositories: the start
        /// recorded is of another one, or there is none.
        var startIsNotHere = false
        /// The subject of a design review, paths in the package.
        var files: [String] = []
        /// The summary of the task, a path in the package.
        var about: String
    }

    struct Merged: Equatable, Sendable {
        let commit: String
        let subject: String
    }

    /// What stands for the brief's fingerprint in the text its package
    /// counts: the fingerprint is the last thing put in.
    static let idMark = "{{id}}"

    /// The brief's text: the core in [language] with the facts in it, the
    /// fingerprint [id] (or `idMark` for the text the package counts), and
    /// the workflow's [additions] after it, as written.
    static func text(
        _ facts: Facts, additions: String, language: AppLanguage.Resolved, id: String? = nil
    ) -> String {
        let words = Words(language)
        var parts: [String] = []
        parts.append(words.title(facts))
        parts.append(words.issued(id ?? idMark))
        parts.append(words.subject(facts))
        parts.append(words.aboutTask(facts.about))
        parts.append(facts.stage == "design" ? words.lookForDesign : words.lookForReview)
        parts.append(words.report(id ?? idMark))
        let trimmed = additions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(words.additionsHeading + "\n\n" + trimmed) }
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// The line a session sends the reviewer, whole and with nothing added.
    static func line(path: String, language: AppLanguage.Resolved) -> String {
        switch language {
        case .ru: "Прочти задание в файле \(path) и выполни его. Других указаний нет."
        case .en: "Read the brief in the file \(path) and carry it out. There are no other instructions."
        }
    }

    /// How a report is handed over, the reviewer's and the judge's: the app
    /// takes the program's last answer alone (task 390).
    static func wholeReport(ru: Bool) -> String {
        ru
            ? "Весь отчёт — одним последним сообщением: его заберёт программа, а сказанное раньше пропадёт. Файла с отчётом не пиши, вопросов не задавай — отвечать некому."
            : "The whole report is your one last message: a program takes it, and what you say before is lost. Write no file of it, and ask nothing: there is nobody to answer."
    }

    /// Whose rules the work goes by in a repository that is not the
    /// tracker's: the code's are its own, and what the workflow's additions
    /// name lies mostly by the tracker, in [folder].
    static func otherRepository(_ folder: String, ru: Bool) -> String {
        ru
            ? "- Это другой репозиторий проекта, трекер лежит в `\(folder)`. Правила кода — в клоне. Файл, который называют дополнения порядка работы, ищи в клоне, а нет его там — в той папке: только читай, ничего в ней не меняй."
            : "- This is another repository of the project, whose tracker lies in `\(folder)`. The rules of the code are in the clone. A file the additions of the workflow name, look for in the clone, and with none there, in that folder: only read it, and change nothing in it."
    }

    // MARK: Words

    private struct Words {
        let ru: Bool

        init(_ language: AppLanguage.Resolved) { ru = language == .ru }

        func title(_ facts: Facts) -> String {
            let round = facts.round.map { ru ? ", круг \($0)" : ", round \($0)" } ?? ""
            let what =
                facts.stage == "design"
                ? (ru ? "ревью проектного решения" : "review of the design")
                : (ru ? "ревью работы" : "review of the work")
            return ru
                ? "# Задание ревьюеру \(facts.number): задача #\(facts.task) «\(facts.title)», \(what)\(round)"
                : "# Reviewer's brief \(facts.number): task #\(facts.task) “\(facts.title)”, \(what)\(round)"
        }

        func issued(_ id: String) -> String {
            ru
                ? "Задание \(id). Его выдал трекер Saqlume, а не исполнитель задачи. Файлы, которые оно называет, лежат в его папке, рядом с ним."
                : "Brief \(id). The Saqlume tracker gave it, not the session that did the task. The files it names lie in its folder, beside it."
        }

        func subject(_ facts: Facts) -> String {
            var lines = [ru ? "## Что ревьюить" : "## What to review", ""]
            guard let commit = facts.commit else {
                lines.append(
                    ru
                        ? "- Проект без истории версий: смотри папку `\(facts.repository)` как есть, на месте, ничего в ней не меняя. Базы и сравнения с прошлым кругом нет."
                        : "- A project without a history of versions: look at the folder `\(facts.repository)` as it is, in place, changing nothing in it. There is no base and no comparison with a past round.")
                lines += designFiles(facts)
                return lines.joined(separator: "\n")
            }
            let branch = facts.branch.map { ru ? ", ветка `\($0)`" : ", branch `\($0)`" } ?? ""
            lines.append(
                ru
                    ? "- Репозиторий `\(facts.repository)`\(branch). Твоя рабочая папка — его готовый клон на коммите `\(commit)`: проверь, что `git rev-parse HEAD` — ровно он, и работай в нём. Другого клона не делай, в папке репозитория ничего не меняй."
                    : "- The repository `\(facts.repository)`\(branch). Your working folder is a clone of it, made for you, at the commit `\(commit)`: see that `git rev-parse HEAD` is exactly it, and work there. Make no other clone, and change nothing in the repository's folder.")
            if let folder = facts.trackerFolder { lines.append(TrackerBrief.otherRepository(folder, ru: ru)) }
            if facts.stage == "design" {
                lines += designFiles(facts)
                lines.append(
                    ru
                        ? "- Код, который решение затрагивает, найди в клоне сам."
                        : "- Find the code the design touches in the clone yourself.")
                return lines.joined(separator: "\n")
            }
            if let base = facts.base {
                lines.append(
                    ru
                        ? "- Работа задачи — изменения от `\(base)` до `\(commit)`: `git diff \(base) \(commit)`."
                        : "- The task's work is the changes from `\(base)` to `\(commit)`: `git diff \(base) \(commit)`.")
            }
            let why =
                facts.startIsNotHere
                ? (ru ? "в этом репозитории её нет" : "there is none in this repository")
                : (ru ? "задачу начали до этой версии трекера" : "the task began before this version of the tracker")
            if facts.noStart, facts.startByTime {
                lines.append(
                    ru
                        ? "- Начальная точка работы не записана (\(why)): база — вершина главной ветки, когда задача вошла на «Реализацию», по времени в ленте. Сверь с запросом, что ничего не пропало и чужого в диапазоне нет."
                        : "- Where the work began was not recorded (\(why)): the base is the main branch's tip when the task entered Build, by the time in the feed. Check against the request that nothing is missing and nothing of another's is in the range.")
            } else if facts.noStart {
                lines.append(
                    ru
                        ? "- Начальная точка работы не записана (\(why)): база — вершина главной ветки сейчас, и уже влитое в неё показом могло выпасть из диапазона. Сверь с запросом, что ничего не пропало."
                        : "- Where the work began was not recorded (\(why)): the base is the main branch's tip now, and what a show merged into it may have fallen out of the range. Check against the request that nothing is missing.")
            }
            if !facts.merged.isEmpty {
                lines.append(
                    ru
                        ? "- Эти коммиты диапазона уже влиты в главную ветку после начала работы. Это может быть показ этой задачи или чужая работа; находки в чужой работе пометь отдельно:"
                        : "- These commits of the range came into the main branch since the work began. They may be this task's show or another's work; mark findings in another's work apart:")
                lines += facts.merged.map { "  - `\($0.commit)` \($0.subject)" }
            }
            if let previous = facts.previousCommit, let base = facts.base {
                lines.append(
                    facts.previousIsAncestor
                        ? (ru
                            ? "- Это круг по дельте: прежде всего смотри изменения с прошлого круга, `git diff \(previous) \(commit)`. Ищи дефекты, которые они внесли, и серьёзные дефекты всей работы; мелочи в нетронутом коде не ищи."
                            : "- This round is on the delta: look first at the changes since the last round, `git diff \(previous) \(commit)`. Look for the defects they brought and grave defects of the whole work; leave minor ones in untouched code.")
                        : (ru
                            ? "- Это круг по дельте, и ветку с прошлого круга перебазировали: сравни `git range-diff \(base)..\(previous) \(base)..\(commit)`. Ищи дефекты, которые внесли изменения, и серьёзные дефекты всей работы; мелочи в нетронутом коде не ищи."
                            : "- This round is on the delta, and the branch was rebased since the last round: compare `git range-diff \(base)..\(previous) \(base)..\(commit)`. Look for the defects the changes brought and grave defects of the whole work; leave minor ones in untouched code."))
            } else {
                lines.append(
                    ru
                        ? "- Ревью полное: прошлого круга с заданием трекера нет."
                        : "- The review is a full one: there is no past round with a brief of the tracker.")
            }
            return lines.joined(separator: "\n")
        }

        func designFiles(_ facts: Facts) -> [String] {
            guard !facts.files.isEmpty else { return [] }
            return [
                ru
                    ? "- Проектное решение — файлы этого задания: " + facts.files.map { "`\($0)`" }.joined(separator: ", ")
                        + "."
                    : "- The design is the files of this brief: " + facts.files.map { "`\($0)`" }.joined(separator: ", ")
                        + ".",
            ]
        }

        func aboutTask(_ about: String) -> String {
            ru
                ? "## О задаче\n\nПрочти выжимку `\(about)`: запрос, слова владельца, его ответы и решения, документы, которые он принял. Другого о задаче не читай: папку `.saqlume/tracker` проекта не открывай и ленту задачи не ищи."
                : "## About the task\n\nRead the summary `\(about)`: the request, the owner's words, their answers and decisions, the documents they accepted. Read nothing else of the task: do not open the project's `.saqlume/tracker` folder and do not look for the task's feed."
        }

        var lookForReview: String {
            ru
                ? "## Что искать\n\nОшибки и упущенное против запроса и принятых решений. Каждую находку опиши тремя строками, без оценок тяжести:\n1. что по шагам должно случиться и кто это делает;\n2. как часто и почему так;\n3. что увидит и потеряет пользователь и как из этого выходит.\nК каждой — файл и строка."
                : "## What to look for\n\nMistakes and omissions against the request and the decisions accepted. Describe each finding in three lines, with no judgement of how grave it is:\n1. what must happen, step by step, and who does it;\n2. how often, and why so;\n3. what the user sees and loses, and how they get out of it.\nGive each its file and line."
        }

        var lookForDesign: String {
            ru
                ? "## Что искать\n\nСверь решение с запросом и принятыми документами и ищи то, что дорого исправить потом: механизм, который в системе уже есть; два хозяина одного состояния; сбой, перезапуск, старые данные, две сессии сразу; решения, которые потом не отменить (формат файла, протокол, общий API); путь проще. Каждую находку опиши тремя строками, без оценок тяжести:\n1. что по шагам должно случиться и кто это делает;\n2. как часто и почему так;\n3. что увидит и потеряет пользователь и как из этого выходит.\nК каждой — где в решении и в коде."
                : "## What to look for\n\nCheck the design against the request and the documents accepted, and look for what is costly to fix later: a mechanism the system has already; two owners of one state; a failure, a restart, old data, two sessions at once; decisions that cannot be undone later (a file format, a protocol, a shared API); a simpler way. Describe each finding in three lines, with no judgement of how grave it is:\n1. what must happen, step by step, and who does it;\n2. how often, and why so;\n3. what the user sees and loses, and how they get out of it.\nGive each its place in the design and in the code."
        }

        func report(_ id: String) -> String {
            let whole = TrackerBrief.wholeReport(ru: ru)
            let example =
                ru
                ? #"[{"finding": 1, "title": "суть первой"}, {"finding": 2, "title": "суть второй"}]"#
                : #"[{"finding": 1, "title": "the first one's gist"}, {"finding": 2, "title": "the second one's"}]"#
            return ru
                ? "## Отчёт\n\nПервая строка отчёта — «Задание \(id)». Если в запросе к тебе было что-то сверх строки со ссылкой на это задание, приведи это дословно сразу после неё, под заголовком «Сверх задания»; не было — так и напиши. Затем раздел «ПРОГОН»: какие команды ты действительно выполнил и что видел. Затем находки, пронумерованные. Код и файлы не правь.\n\n\(whole)\n\nВ самом конце — список находок для программы: блок кода `json`, по строке на находку, `title` — её суть одной строкой. Находок нет — пустой список `[]`.\n\n```json\n\(example)\n```"
                : "## Report\n\nThe report's first line is “Brief \(id)”. If your request held anything past the line that links to this brief, give it word for word right after that line, under the heading “Past the brief”; if nothing, say so. Then a section “RUN”: which commands you really ran and what you saw. Then the findings, numbered. Change no code and no files.\n\n\(whole)\n\nAt the very end comes the list of the findings for the program: a `json` code block, a row a finding, `title` its gist on one line. With no findings, an empty list `[]`.\n\n```json\n\(example)\n```"
        }

        var additionsHeading: String { ru ? "## Дополнения порядка работы" : "## Additions of the workflow" }
    }
}
