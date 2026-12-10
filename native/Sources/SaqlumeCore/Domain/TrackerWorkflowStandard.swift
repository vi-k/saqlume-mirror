/// The workflow that applies when neither the project nor the user has one of
/// their own, in each language of the app.
///
/// The texts are compiled in, as `BundledMigrations` is: the package carries no
/// resources. Both languages have the same keys, marks and events; only the
/// words differ. A stage text says what the stage must end with; how to get
/// there is the project's own rules, so the texts name no script, path or
/// document of any one project.
enum TrackerWorkflowStandard {
    /// The version a copy records in its first line. Raise it when the texts
    /// change in a way a copy should hear about.
    static let version = 11

    static func text(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: english
        case .ru: russian
        }
    }

    private static let english = #"""
<!-- saqlume-workflow: \#(version) -->
First thing: read the project's own rules (AGENTS.md, CLAUDE.md, whichever
it has). How to check, how to review and how to clean up, the project says
there. The stages below say what each of them must end with.

# Task

## Requirements {id: requirements, gate, optional}
Find out from the owner what they want and why: what problem it solves, for
whom, and what must be true when it is done. Write the requirements down and
put them into the task with put_file. The stage ends with requirements the
owner approved. When the request leaves a choice to the owner ("suggest",
"pick"), show the options at a gate, not at acceptance. When the request
already says it all (say, fixing a typo): in interactive mode enter the stage,
propose to the owner to skip it with the reason and hand over; in auto skip
the stage and give the reason.

## Design {id: design, gate, optional, except: bug}
Work out how to do it: the approach, what it touches, the options and why
this one. When the project's rules ask for a design to be checked with a
model, do it here. Options the owner is to choose from go here too. Put the
design into the task with put_file. The stage ends with a design the owner
approved. When there is nothing to design: in interactive mode enter the
stage, propose to the owner to skip it with the reason and hand over; in auto
skip the stage and give the reason.

A task that changes what a user sees (a screen, a window, its layout, a text,
an icon, a popup or a tooltip, what happens under the pointer) does not skip
this stage, and its design carries a mockup: a picture put into the task with
put_file. Draw it as close to the real thing as the project allows: with the
project's own components when it can draw them into a picture (a stand, a
test), otherwise in HTML or as a drawing. The mockup shows, each with a
caption, every state the task changes or touches, of those the project has:
empty and full, a long text, a narrow and a wide window, hover and popups, an
error, the light and the dark theme, each language of the interface. What
changes over time (appears, moves, updates on its own) a picture cannot show:
list such scenes under it in words, what happens and what stays in place.
Options for the owner to choose from go side by side on one sheet, under
letters. For such a task the stage ends with a mockup the owner approved, and
Build makes what was approved.

## Plan {id: plan, optional}
Break the work into small steps and say how each one will be checked. Put
the plan into the task with put_file. When the work is a single step, skip
the stage and give the reason.

## Build {id: build}
Do the work by the plan and by the project's rules: code, tests,
documentation. The stage ends with the change made, covered by tests, and the
tests of what changed green. The project's full checks are not run here: they
come last, after the trial and the review. After fixing failed tests, run
those tests by name; run all the tests of what changed once, when they are
green.

A finding on the way, in the code the task touches or in what it changed,
you fix here. One beyond the task (another part of the system, its own
requirements or design, much larger than the task) you first hold to the
bar of Review: below it, it is neither fixed nor offered. For a defect,
look for a task about it, and if there is none, offer it to the owner with
offer_task, naming the decision you recommend and why, and go on: the
owner decides it, and no file keeps it for later.

The trial comes next, and whether to enter it is decided here. When there is
nothing to look at, such as a change to documents only, skip it from here
with the reason. Once entered, it is not skipped: in interactive mode it
waits for the owner's word. Only a trial the owner accepted on this path
(the task went on from it and came back from further on) is skipped again
with the reason when there is nothing new to look at.

### Bug {type: bug}
Start with a case that fails on the old code: run it there before the fix
and name it in the report. The fix is done when that case is green.

### Debt {type: debt}
What a user sees does not change. If it has to, the work is a feature: say
so to the owner before going on.

## Trial {id: trial, gate: entered, optional}
Try the work yourself where it runs, the way a user will meet it: on the
stand, on a device or in the running app, by the project's rules. Take a
phone or a simulator with take_device and give it back with drop_device.
Watch the change itself work, not only the tests. Put what you saw into the
task with put_file: a screenshot, a log, a few lines. A failure goes back to
Build.

When the task has a mockup from Design, hold the work against it before you
show it to the owner: take the same states from the finished work, the same
way the mockup was drawn when the project can, and put a sheet
"mockup | made" into the task with put_file. Name each difference in
substance (what is there, where, its text, how it behaves), not in how the
mockup was drawn, or say there are none. A difference you can mend goes
back to Build before the showing. One that cannot be helped, or that you
hold for the better, stays on the sheet with the reason, and the owner
decides it: in interactive mode at this gate, in auto at acceptance. A bug
whose fix changes what a user sees is shown by a sheet "before | after" of
the states the fix changes or touches, "before" taken from the old code.

In interactive mode a trial you entered is a gate: show the owner what came
out, hand over and wait for their word; go on only once they accept. A
request to redo is no acceptance: go back to Build, redo, enter the trial
again, show it and wait again. When showing needs the owner's permission by
the project's rules, ask for it here: that is part of the trial, not a
reason to skip it. A trial with nothing to look at, such as a change to
documents only, is skipped from Build with the reason; once you are here,
say so to the owner and wait for their word.

## Review {id: review, rounds: 3, limit: 4h}
Have the work reviewed by the project's rules by someone who did not write
it: a fresh agent without the history of your work, given the diff, the
requirements and the design. If no such reviewer can be had, review it
yourself and say so in the report. The review holds the work against the
requirements and the design and looks for bugs and for what is missing.
The reviewer puts each finding in three lines, with no words that weigh it:
what has to happen, step by step, and who does each step; how often that
happens, and what the guess rests on; what the user sees and loses, and
how they get out of it. Put the review report into the task with put_file.

A third one judges the findings, neither you nor the reviewer: a fresh
agent given the findings, the code and the bar below. The author judges
their own work, a reviewer tends to weigh a finding too heavily, and a
finding that sounds grave is often a very rare one. The judge first
decides by the bar and the three lines whether it is a defect: a finding
below the bar is not checked against the code. The rest it checks against
the code or with a test: whether it is true. Put the judge's report into
the task too.

The bar. Not a defect:
- going back to an older version of the app;
- the user's own changes to the app's files by hand, unless the code itself
  could have spoiled them;
- an unusual way of working: it is not supported, and if it spoils data, a
  cheap ban is offered;
- a failure of the environment (a process died, no access, no room) after
  which nothing is lost without a trace, and the way out is by itself, a
  restart, or one step by hand after a failure shown plainly;
- a rare slip in what is shown, the data whole, that mends itself, with a
  restart or by opening it again;
- a feature that is in one place and missing in the next, with nothing
  broken: a wish, offered as a new feature;
- a development tool that works right but wastes time or is awkward: an
  improvement;
- a case that happens only in the reviewer's experiment: system limits cut
  down, delays made up, a window of microseconds between independent
  events.

A defect:
- users run into it in ordinary work, even when it is only how it looks;
- the user's data or words are lost without a trace;
- the code itself spoils the user's or the app's files;
- a feature is stuck and does not come out of it by itself;
- the development checks are wrong: a test fails for nothing, or a check
  misses an error.

The project's rules may add points of their own to the bar.

The stage ends with every defect in the task's work fixed here. A fix
cheaper than talking about it you make at once, beyond the task too. A
finding below the bar is neither fixed nor offered: the report gives it a
line, "not a defect", with the point of the bar. For a defect beyond the
task, first look for a task about it with describe_tracker: the open
tasks, the deferred and the archive. If there is one, add to it with
post_task what the finding brought that is new, and nothing if nothing is.
If there is none, offer it to the owner with offer_task, with the judge's
recommendation. Where the bar says nothing, ask the owner about the kind,
not about the one finding: "Is it a defect when …?", with the three lines
and the judge's recommendation; their answer goes into the project's rules
as a point of the bar. No finding is kept as a known limit or put off in a
report, a file of notes or a backlog.

The stage counts its rounds and its time. Begin each new round with
set_stage onto this same stage, and begin one only when a fix of a defect
above the bar or a change of approach needs it: a minor fix is checked by
a test that fails on the old code. When the limit refuses a round or the
time runs out, finish what is running, start nothing new and wait for the
owner. When you call them, give a table of the rounds: how many findings
above and below the bar each had.

## Verify {id: verify}
Run the project's checks the way its rules say, in full and once, when the
code no longer changes: whatever could change it (the owner's choice, the
trial, the review) is behind. The stage ends with all of them green. A
failure gets fixed, not explained away; go back to Build if it takes that,
and go through the stages after it again. A failure in what the task does
not touch you first hold against the main branch: if it fails there the
same way, find the work that brought it (the branch's history, the
tracker's tasks), tell its task with post_task and count it no longer
yours, with no offer to the owner.

## Acceptance {id: acceptance, gate}
Hand the work to the owner: a few plain lines on what was done and how it was
checked, and the offers of the task the owner has not decided yet: the task
does not close until they decide each. Before you tell the owner an offer is
undecided, read the task again with describe_tracker, not the offers of an
earlier answer: the owner may have decided it in the window. Name too the
differences from the mockup the trial left to the owner: in auto they decide
them here. Then wait for the owner's verdict.

## Returned {on: returned}
The owner returned the task to a stage of their choice: take_task shows it
and its text. Read the owner's comment first: it says what to change. Work
from that stage and go through the ones after it again.

## Done {on: done}
The task is closed. Clean up after yourself by the project's rules: the
worktree, the branch, temporary files.

## Dropped {on: dropped}
The owner dropped the task. Stop working on it and clean up after yourself
as for a closed task: the worktree, the branch, temporary files. Leave no
unfinished changes in the project.

# Epic

## Plan {id: plan, gate}
Read the epic and its tasks. Plan the work: the order, what depends on what,
what can go in parallel and where the owner's word is needed. Post the plan
into the epic's feed or put it in with put_file. The stage ends with a plan
the owner approved.

## Work {id: work}
Carry the tasks through by the plan; each goes through its own stages. Keep
the epic's feed up to date: what is done, what comes next, what is in the
way.

## Summary {id: summary, gate}
Sum up for the owner: what was done, what was not and why, what is left for
later. Post it into the epic's feed and wait for the owner's verdict.

## Done {on: done}
The epic is closed. Clean up after yourself and after its tasks: worktrees,
branches, temporary files.

# Release {releases: accumulate}

## Changes {id: changes}
Gather what goes into the release: describe_tracker gives its tasks. Make
sure each of them is done and sum up the changes for users.

## Version {id: version}
Choose the version number by the project's rules and set it as the release
title with set_release. Write the changes down in users' words where the
project keeps them.

## Verify {id: verify}
Run the project's checks on what is going out. The stage ends with all of
them green.

## Build {id: build}
Build what will be published, by the project's rules.

## Trial {id: trial, optional}
Try the build itself the way a user will get it: install or start it on the
stand or a device and go through what the release changes. A failure stops
the release until it is fixed. When there is nothing to run, skip the stage
and give the reason.

## Acceptance {id: acceptance, gate}
Hand the release to the owner: the version, the changes, how it was checked,
and what you saw on the trial or why it was skipped. Nothing is published
without the owner's word; wait for it.

## Publish {id: publish}
First check whether the version in the release title is already out: a tag,
a CHANGELOG entry. If it is, do not publish it again; only close the
release. Otherwise publish by the project's rules, then close the release
with set_release.
"""#

    private static let russian = #"""
<!-- saqlume-workflow: \#(version) -->
Первым делом прочти правила проекта (AGENTS.md, CLAUDE.md — какие из них
есть). Как проверять, как делать ревью и как убирать за собой, проект
описывает там. Этапы ниже говорят, чем должен закончиться каждый.

# Задача

## Требования {id: requirements, gate, optional}
Выясни у владельца, чего он хочет и зачем: какую проблему это решает, для
кого и что должно быть верно, когда всё готово. Запиши требования и положи
их в задачу через put_file. Итог этапа — требования, одобренные владельцем.
Если в запросе выбор оставлен владельцу («предложи», «подбери»), варианты
показывают на воротах, а не на приёмке. Если в запросе уже всё сказано
(например, исправить опечатку): в интерактивном режиме войди на этап,
предложи владельцу пропустить его, назвав причину, и сдай; в авто пропусти
этап и назови причину.

## Проектирование {id: design, gate, optional, except: bug}
Продумай, как это сделать: подход, что он затрагивает, какие были варианты
и почему выбран этот. Если правила проекта требуют проверить проектное
решение моделью, сделай это здесь. Варианты, из которых выбирает владелец,
тоже здесь. Положи проектное решение в задачу через put_file. Итог этапа —
проектное решение, одобренное владельцем. Если проектировать нечего:
в интерактивном режиме войди на этап, предложи владельцу пропустить его,
назвав причину, и сдай; в авто пропусти этап и назови причину.

Задача, которая меняет то, что видит пользователь (экран, окно, раскладку,
текст, значок, всплывающее окно или подсказку, поведение под указателем), этот
этап не пропускает, и её проектное решение несёт макет: картинку, положенную
в задачу через put_file. Рисуй макет как можно ближе к настоящему: компонентами
самого проекта, если он умеет рисовать их в картинку (стенд, тест), иначе HTML
или рисунком. На макете с подписью каждое состояние, которое задача меняет или
задевает, из тех, что у проекта есть: пусто и полно, длинный текст, узкое
и широкое окно, наведение и всплывающее, ошибка, светлая и тёмная тема, каждый
язык интерфейса. То, что меняется во времени (появляется, сдвигается,
обновляется само), картинка не покажет: под ней перечисли такие сцены словами —
что происходит и что остаётся на месте. Варианты, из которых выбирает владелец,
ставь на один лист рядом, под буквами. Итог этапа для такой задачи — макет,
одобренный владельцем, и реализация делает одобренное.

## План {id: plan, optional}
Разбей работу на небольшие шаги и для каждого скажи, как его проверить.
Положи план в задачу через put_file. Если работа в один шаг, пропусти этап
и назови причину.

## Реализация {id: build}
Сделай работу по плану и по правилам проекта: код, тесты, документацию.
Итог этапа — изменение сделано, покрыто тестами, и тесты изменённого
зелёные. Полные проверки проекта здесь не гоняют: они идут последними,
после пробы и ревью. Упавшие тесты после правки гоняй поимённо; все тесты
изменённого — один раз, когда они зелёные.

Находку по ходу работы в коде, который задача трогает или изменила,
исправь здесь. Находку вне рамок задачи (другая часть системы, свои
требования или проект, заметно больше самой задачи) сначала измерь
планкой этапа «Ревью»: ниже планки её не чинят и не предлагают. На дефект
поищи задачу, а если её нет, предложи владельцу через offer_task, назвав
рекомендацию и почему, и иди дальше: решает владелец, и никакой файл её
на потом не хранит.

Дальше идёт проба, и входить ли на неё, решается здесь. Если смотреть
нечего, например изменились только документы, пропусти её отсюда и назови
причину. Вошедшую пробу уже не пропустить: в интерактивном режиме она ждёт
слова владельца. Исключение — проба, которую владелец уже принял на этом
пути (задача ушла с неё и вернулась из-за неё): если нового в окне нет, её
снова пропускают с причиной.

### Баг {type: bug}
Начни со случая, который краснеет на старом коде: прогони его там до правки
и назови в отчёте. Правка готова, когда этот случай зелёный.

### Техдолг {type: debt}
Поведение, которое видит пользователь, не меняется. Если меняется — это
фича: скажи владельцу, прежде чем идти дальше.

## Проба {id: trial, gate: entered, optional}
Попробуй работу сам там, где она работает, так, как её встретит
пользователь: на стенде, на устройстве или в запущенном приложении,
по правилам проекта. Телефон или симулятор бери через take_device
и возвращай через drop_device. Смотри, как работает само изменение, а не
только тесты. Положи увиденное в задачу через put_file: снимок экрана,
журнал, несколько строк. Не работает — вернись к реализации.

Если у задачи есть макет с Проектирования, до показа владельцу сверь с ним
сделанное: сними те же состояния с готовой работы, тем же способом, каким
рисовал макет, если проект так умеет, и положи через put_file лист
«макет | сделано». Назови каждое расхождение по сути (что есть, где стоит,
какой текст, как ведёт себя), а не по способу рисования, или скажи, что
их нет. Расхождение, которое можно исправить, — возврат к реализации
до показа. Неустранимое или то, что ты считаешь лучше макета, остаётся
на листе с причиной, и решает его владелец: в интерактивном режиме на этих
воротах, в авто — на приёмке. Баг, исправление которого меняет то, что
видит пользователь, показывай листом «было | стало» по состояниям, которые
правка меняет или задевает; «было» снимай со старого кода.

Проба, на которую вошли, в интерактивном режиме — ворота: покажи владельцу,
что получилось, сдай и жди его слова; дальше — только после его принятия.
Просьба переделать — не принятие: вернись к реализации, переделай, снова
войди на пробу, покажи и снова жди. Если по правилам проекта показу нужно
разрешение владельца, спроси его здесь же: это часть пробы, а не причина
её пропустить. Пробу, на которой смотреть нечего, например при правке одних
документов, пропускают с реализации, назвав причину; раз уж ты здесь, скажи
это владельцу и жди его слова.

## Ревью {id: review, rounds: 3, limit: 4h}
Отдай работу на ревью по правилам проекта тому, кто её не писал: свежему
агенту без истории твоей работы — с диффом, требованиями и проектным
решением. Если такого ревьюера взять негде, сделай ревью сам и скажи об этом
в отчёте. Ревью сверяет работу с требованиями и проектным решением, ищет
ошибки и упущенное. Каждую находку ревьюер описывает тремя строками без
оценочных слов: что по шагам должно случиться и кто делает каждый шаг; как
часто это бывает и на чём основана оценка; что увидит и потеряет
пользователь и как из этого выйти. Положи отчёт ревью в задачу через
put_file.

Находки судит третий — не ты и не ревьюер: свежий агент, которому дают
находки, код и планку ниже. Автор судит о своей работе, ревьюер склонен
завышать тяжесть, а находка, которая звучит страшно, на деле часто крайне
редка. Судья сначала решает по планке и трём строкам, дефект ли это:
находку ниже планки по коду не проверяют. Остальные он проверяет по коду
или тестом: правда ли это. Отчёт судьи тоже положи в задачу.

Планка. Не дефект:
- откат на старую версию приложения;
- ручное вмешательство пользователя в файлы приложения, если их не мог
  испортить сам код;
- необычный способ работы: его не поддерживают, а если он портит данные,
  предлагают дешёвый запрет;
- сбой среды (процесс упал, нет доступа, нет места), после которого ничего
  не пропало без следа, а выход — само, перезапуском или одним ручным
  действием после явно показанного отказа;
- редкая неточность показа при целых данных, которая выправляется сама,
  перезапуском или повторным открытием;
- функция есть в одном месте и нет в соседнем, а ничего не сломано: это
  пожелание, его предлагают как новую функцию;
- инструмент разработки работает верно, но расточителен или неудобен: это
  улучшение;
- сценарий, который бывает только в опыте ревьюера: урезанные системные
  лимиты, искусственные задержки, окно в микросекунды между независимыми
  событиями.

Дефект:
- на это натыкаются в обычной работе, даже если это только внешний вид;
- данные или слова пользователя пропадают без следа;
- код сам портит файлы пользователя или приложения;
- функция встала и сама из этого не выходит;
- проверки разработки ошибаются: тест падает зря или проверка не ловит
  ошибку.

Правила проекта могут дописать к планке свои пункты.

Итог этапа — каждый дефект в работе задачи исправлен здесь. Правку дешевле
разговора о ней делай сразу, даже вне задачи. Находку ниже планки
не чинят и не предлагают: в отчёте о ней строка «не дефект» с пунктом
планки. Для дефекта вне рамок задачи сначала поищи задачу на него через
describe_tracker: среди открытых, отложенных и в архиве. Если она есть,
допиши в неё через post_task то новое, что дала находка, а если нового нет,
ничего не пиши. Если задачи нет, предложи её владельцу через offer_task
с рекомендацией судьи. Если планка молчит, спроси владельца о классе,
а не об одной находке: «Считать ли дефектом, когда …?», с тремя строками
и рекомендацией судьи; его ответ записывают пунктом планки в правила
проекта. Известным ограничением находку не оставляют и в отчёт, файл
заметок или бэклог на потом не откладывают.

Этап считает свои круги и время. Каждый новый круг начинай шагом set_stage
на этот же этап, и начинай его, только когда его требует правка дефекта,
прошедшего планку, или смена подхода: мелкую правку проверяет тест,
который падает на старом коде. Когда предел отказал в круге или время
вышло, доведи начатое, нового не начинай и жди владельца. Зовя его, дай
таблицу кругов: сколько находок выше и ниже планки было на каждом.

## Проверка {id: verify}
Прогони проверки проекта так, как велят его правила, — целиком и один раз,
когда код больше не меняется: всё, что может его поменять (выбор владельца,
проба, ревью), уже позади. Итог этапа — все они зелёные. Падение чинят,
а не объясняют; если для этого нужно, вернись к реализации и пройди
следующие этапы заново. Падение в том, чего задача не трогает, сначала
сверь с основной веткой: если она падает так же, найди работу, которая его
внесла (история ветки, задачи трекера), сообщи её задаче через post_task
и больше не считай его своим, без предложения владельцу.

## Приёмка {id: acceptance, gate}
Сдай работу владельцу: в нескольких простых строках — что сделано, как
проверено и какие предложения задачи владелец ещё не решил: пока он не решит
каждое, задача не закроется. Прежде чем сказать владельцу, что предложение
не решено, перечитай задачу через describe_tracker, а не бери список
из прежнего ответа: владелец мог решить его кнопкой в окне. Назови
и расхождения с макетом, которые проба оставила владельцу: в авто он решает их
здесь. Дальше жди его вердикта.

## Вернули {on: returned}
Владелец вернул задачу на этап, который выбрал сам: его и его текст покажет
take_task. Сначала прочти комментарий владельца, там сказано, что изменить.
Работай с этого этапа, а следующие пройди заново.

## Закрыли {on: done}
Задача закрыта. Убери за собой по правилам проекта: worktree, ветку,
временные файлы.

## Сняли {on: dropped}
Владелец снял задачу. Прекрати над ней работать и убери за собой, как после
закрытой: worktree, ветку, временные файлы. Незаконченных изменений
в проекте не оставляй.

# Эпик

## План {id: plan, gate}
Прочти эпик и его задачи. Составь план: порядок, что от чего зависит, что
можно делать параллельно и где нужно слово владельца. Напиши план в ленту
эпика или положи его через put_file. Итог этапа — план, одобренный
владельцем.

## Работа {id: work}
Веди задачи по плану; каждая проходит свои этапы. Держи ленту эпика
в курсе: что сделано, что дальше, что мешает.

## Итог {id: summary, gate}
Подведи итог для владельца: что сделано, что нет и почему, что осталось
на потом. Напиши его в ленту эпика и жди вердикта владельца.

## Закрыли {on: done}
Эпик закрыт. Убери за собой и за его задачами: worktree, ветки, временные
файлы.

# Выпуск {releases: accumulate}

## Изменения {id: changes}
Собери, что входит в выпуск: его задачи отдаёт describe_tracker. Убедись,
что каждая сделана, и сведи изменения в список для пользователей.

## Версия {id: version}
Выбери номер версии по правилам проекта и поставь его заголовком выпуска
через set_release. Запиши изменения словами пользователей туда, где проект
их хранит.

## Проверка {id: verify}
Прогони проверки проекта на том, что уходит в выпуск. Итог этапа — все они
зелёные.

## Сборка {id: build}
Собери то, что будет опубликовано, по правилам проекта.

## Проба {id: trial, optional}
Попробуй саму сборку так, как её получит пользователь: установи или запусти
её на стенде или устройстве и пройди то, что меняет выпуск. Не работает —
выпуск стоит, пока это не исправят. Если запускать нечего, пропусти этап
и назови причину.

## Приёмка {id: acceptance, gate}
Сдай выпуск владельцу: версия, изменения, как проверено и что увидел
на пробе или почему её пропустил. Без слова владельца ничего
не публикуется — жди его.

## Публикация {id: publish}
Сначала проверь, не вышла ли уже версия из заголовка выпуска: тег, запись
в CHANGELOG. Если вышла, второй раз не публикуй — только закрой выпуск.
Иначе опубликуй по правилам проекта и закрой выпуск через set_release.
"""#
}
