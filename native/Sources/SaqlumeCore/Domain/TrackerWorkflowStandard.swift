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
    static let version = 35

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

Whatever you offer the owner with offer_task, from any stage, a fresh judge
judges first, neither you nor whoever found it, as at Review. Before that
look for a task on it yourself (describe_tracker: open, deferred, archive)
and give the judge what you found.
If the judge does not say to offer it, make no offer; if the judge found
your text wrong, correct it first. So too every question you ask the owner
with ask_owner: the judge says whether it is the owner's to decide and
whether the options are right and whole, and you ask it with verdict, what
the judge found, and, when it has options, recommend, the option it
advises. Only whether to show the change goes unjudged: ask it with show:
true alone.

Handing a stage over to the owner with set_task review, say why you advise
them to accept: recommend accept with recommend_reason, one line. To advise
skipping the next stage, ask them with ask_owner, optional, and the
judge's verdict: the stage then is not held by it.

Leaving a stage forward with set_stage, or handing it over with set_task
review, say in outcome what was done on it, one or two sentences in the
owner's words: the window shows it on the stage's card.

A deferred task the owner puts back into the plan, or you do on their order
typed into your console since it was deferred: set_task open with quote,
their line of the task's number and words of putting back alone ("#178
back into the plan"). Do not put one back on your own reading of their
words; for other words ask them to press Into the plan.

# Task

## Requirements {id: requirements, gate, optional}
Find out from the owner what they want and why: what problem it solves, for
whom, and what must be true when it is done. Write the requirements down and
put them into the task with put_file. The stage ends with requirements the
owner approved. When the request leaves a choice to the owner ("suggest",
"pick"), show the options at a gate, not at acceptance, each choice asked
with ask_owner. When the request
already says it all (say, fixing a typo): in interactive mode enter the stage,
propose to the owner to skip it with ask_owner, optional, the reason and the
judge's verdict, and hand over; in auto skip the stage and give the reason.
Handing the gate over, name the requirements' document in files of set_task
review; in auto, in files of set_stage stepping forward: a reviewer's brief
takes it once the owner accepts.

## Design {id: design, gate, optional, except: bug}
Work out how to do it: the approach, what it touches, the options and why
this one. A check of the design the project's rules ask for is the review
below. Put the design into the task with put_file: it is for agents. The
stage ends with a design the owner approved. When there is nothing to
design: in interactive mode enter the stage, propose to the owner to skip it
with ask_owner, optional, the reason and the judge's verdict, and hand over;
in auto skip the stage and give the reason.

Before the gate, give the design for review. Commit the work and take the
reviewer's brief from the tracker: review_brief with folder, the copy of
the work, and files, the design's documents. Give a fresh reviewer, by the
project's rules, the line the answer names, whole, and nothing beside it:
the brief holds the requirements, the owner's words and the documents, and
the reviewer reads the code itself. With no review_brief, give it the
requirements, the design and the code it touches, and say so in the feed.
It holds the design against the requirements and looks for what is dear to
fix later: a mechanism the system already has; two owners of one state; a
failure, a restart, old data, two sessions at once; decisions that cannot
be undone later (a file format, a protocol, a shared API); a simpler way.
It puts each finding in three lines, with no weighing words: what has to
happen, step by step, and who does it; how often, and why so; what the user
sees and loses and how they get out of it. Put its report into the task
with put_file as it came and take the judge's brief from the tracker:
judge_brief with report, the report's file. Give a fresh judge, neither you
nor the reviewer, the line the answer names, whole, and nothing beside it:
the brief holds the report, the reviewer's brief with the design, the
summary of the task and the tracker's tasks. With no judge_brief, give it
the findings, the requirements, the design, the code it touches and the
project's bar, and say so in the feed. It decides by the three lines
whether a finding is a defect and checks
only defects against the design and the code; below the bar a finding gets
a line, "not a defect", with the point of the bar; where the bar says
nothing, ask the owner "Is it a defect when …?" with ask_owner, optional,
with the judge's verdict, and until they answer follow the judge. Write their answer into the project's rules as a point of
the bar. The owner's questions with their options another fresh judge
judges, given the requirements, the design, the code it touches and the
project's bar: for each question it advises an option and a line why. Fix
the defects before the gate and put the judge's report into the task too;
each report begins with its brief's fingerprint. A second round only when
the fixes changed the approach; a third on the owner's word. Proposing to
skip the stage, do no review. Handing the gate over, name the design's
documents in files of set_task review; in auto, in files of set_stage
stepping forward.

At the gate put a sheet for the owner into the task with put_file, as a
picture. It does not retell the design but shows what to choose and where a
mistake may be, top to bottom:
- "Your choice": only where the choice is the owner's: it changes what the
  user or the owner gets, it cannot be undone later, or the requirements
  left it to them. The options under letters, the judge's advice and a line
  why; many questions go in a table. In interactive mode ask each with
  ask_owner too, the same options, the judge's verdict and its advice as recommend, then
  hand over: the owner presses an answer, and the stage is not accepted
  until each is answered. Wait for the last answer, then put them all in;
  take the hand-over back (set_stage to this stage) only when an answer
  changes what you handed over;
- "Decided without you": a line for each decision you made;
- "What cannot be undone later", or "nothing" and why;
- the mockup, when the task changes what a user sees: the scene the
  question is about, with no question the main one changed;
- "Step by step": "before | after" for the main path and for each failure,
  in lanes for the parts of the system; for a choice between options, a
  column for each. In a task with a mockup, only what is behind the screen,
  when the screen hangs on data or time.

Draw the sheet with what the project has: a stand, HTML shot by a browser,
Graphviz, Mermaid. The feed shows PNG, JPEG, GIF and WebP as pictures. When
the project's rules or the owner ask for text graphics, print the steps in
the console too: they do not go on the sheet. In auto still put the sheet
into the task and follow the judge's advice; ask with ask_owner only a
choice you can neither make yourself nor undo. A third round of review, in
auto too, only on the owner's word.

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
the same letters as in "Your choice". For such a task the stage ends with a
mockup the owner approved, and Build makes what was approved.

## Plan {id: plan, optional}
Break the work into small steps and say how each one will be checked. Put
the plan into the task with put_file. When the work is a single step, skip
the stage and give the reason.

## Build {id: build}
Do the work by the plan and by the project's rules: code, tests,
documentation. The stage ends with the change made and working, and the tests
of what changed green. Here cover with tests how it behaves; what the owner
will look at on the trial and may ask to redo (the look, the layout, the
texts) gets its tests at the end of the trial. The project's full checks are
not run here: they come last, after the trial and the review. After fixing failed tests, run
those tests by name; run all the tests of what changed once, when they are
green.

A finding on the way, in the code the task touches or in what it changed,
you fix here. One beyond the task (another part of the system, its own
requirements or design, much larger than the task) you do not weigh
yourself: put it in three lines and give it to a fresh judge of its own,
with the code, the project's bar and the tasks you found on it; the judge
of the reviewer's report at Review gets that report alone.

Showing the work to the owner is the trial's, not Build's: once it is ready
to look at, go on to the trial. The trial comes next, and whether to enter it
is decided here. When there is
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
task with put_file: a screenshot, a log, a few lines.

Mend what the trial finds here, without going back to Build: what does not
work, a difference from the mockup, what the owner asks to redo. After a fix
run the tests of what changed and try it again. Go back to Build only when the
redo changes the approach (what Design or Plan settled) or grows into new
work.

When the task has a mockup from Design, hold the work against it before you
show it to the owner: take the same states from the finished work, the same
way the mockup was drawn when the project can, and put a sheet
"mockup | made" into the task with put_file. Name each difference in
substance (what is there, where, its text, how it behaves), not in how the
mockup was drawn, or say there are none. A difference you can mend you mend
before the showing. One that cannot be helped, or that you
hold for the better, stays on the sheet with the reason, and the owner
decides it by an ask_owner question: in interactive mode at this gate, in
auto at acceptance. A bug
whose fix changes what a user sees is shown by a sheet "before | after" of
the states the fix changes or touches, "before" taken from the old code.

In interactive mode a trial you entered is a gate: show the owner what came
out, hand over and wait for their word; go on only once they accept. A
request to redo is no acceptance: redo it here, show it again and wait
again. A task handed over goes back to work by set_stage to this same
stage, with rework: true when the owner asked for a change. When showing needs the owner's permission by
the project's rules, ask for it here with ask_owner {show: true}, and
hand over at once: the owner answers or accepts the trial without a showing.
"Show it": set_stage to this stage, show it and hand over again. A trial with nothing to look at, such as a change to
documents only, is skipped from Build with the reason; once you are here,
say so to the owner and wait for their word.

Before you leave the trial, cover with tests what the owner looked at and
what you changed here, and have the tests of what changed green.

## Review {id: review, rounds: 3, limit: 4h, findings}
Commit the work and take the reviewer's brief from the tracker:
review_brief with folder, the copy of the work. Give a fresh agent without
the history of your work, by the project's rules, the line the answer
names, whole, and nothing beside it: the brief holds the range of commits,
the requirements, the owner's words and the documents of the gates. With
no review_brief, give the diff, the requirements and the design, and say
so in the feed. The reviewer holds the work against them and looks for
bugs and for what is missing. It puts each finding in three lines, with no weighing words:
what has to happen, step by step, and who does it; how often, and why so;
what the user sees and loses and how they get out of it.

A fresh agent judges the findings, neither you nor the reviewer. Put the
reviewer's report into the task with put_file as it came and take the
judge's brief from the tracker: judge_brief with report, the report's file.
Give the judge the line the answer names, whole, and nothing beside it: the
brief holds the report, the reviewer's brief, the summary of the task and
the tracker's tasks, and the judge reads the code itself. With no
judge_brief, say so in the feed and give it the findings, the code, the
project's bar and the tracker's tasks: the open and the deferred by number
and title (describe_tracker), and what the archive holds on the findings'
words. A report with no findings goes to the judge too. A finding a task already covers the
judge names by that task's number. For each finding it first
decides by the three lines whether it is a defect, checks only defects
against the code or with a test, and gives a verdict and a
recommendation, and a defect its severity: critical, important or
minor, its own, not the reviewer's marks. Its report ends with a table
of all this. The fate is yours to decide. Put the judge's report into the task
too; each report begins with its brief's fingerprint.

Once the findings are judged, before fixing, hand the round's result with
post_review: the round set_stage named, who reviewed and on which model,
each finding with its verdict, the point of the bar and its fate, a
defect with its severity (critical, important, minor) and from_fix
when a fix of an earlier round brought it in, every point of the bar, the
reviewer's brief's number in brief and the judge's in judge_brief; the
verdicts and the severities are the judge's; a clean round is
findings: []. The task goes on
from this stage only after it. When a verdict or a fate changes later,
hand the last round again with corrected: true. A round begun that is
none, such as a minor fix closed by a test, says why in no_round.

The project's rules set the bar. Where there is none or it says nothing,
ask the owner about the kind of finding with ask_owner, optional: "Is it a
defect when …?", with the three lines, the judge's verdict and recommendation, and
do not wait: until they answer, follow the judge's recommendation. Write their answer into
the project's rules as a point of the bar.

The stage ends with the defects in the task's work fixed. A fix cheaper
than talking about it you make at once, beyond the task too. Below the
bar a finding is neither fixed nor offered, unless the point of the bar
says otherwise: the report gives it a line, "not a defect", with the
point of the bar. For a defect beyond the task, look for its task
(describe_tracker: open, deferred, archive): if it is open or deferred,
add what is new to it with post_task; if it is archived or there is
none, offer_task with the judge's verdict and recommendation, naming the
archived one. Nothing is left as a known limit or put off into a
report, notes or a backlog.

The fix of a critical or important defect is checked by a new round, even
a fix of a few lines: the tracker holds the task on this stage until a
round comes out clean of such defects, and no_round does not stand in for
it. A fix of a minor defect is closed by a test that fails on the old
code, with no new round. A change of approach takes a new round too. It
begins with set_stage onto this same stage. Rounds after the first go on
the delta: only the fix and what it touched; the brief counts it from the
last round's brief.

A critical defect on the last round the limit allows (data lost, files
spoiled, a feature stuck) means the approach is wrong: call the owner
before you fix it. A large fix on that round goes to the owner before it
too. A fix that changes the design (a record's format, a data schema, the
order of parsing), not a few lines, brings findings of its own, and no
round is left to find them.

When the rounds are spent and the fix of a critical or important defect
is not checked, do not go on: post the table of the rounds into the feed
and call the owner with set_task review with reason. Name the options, a
round past the limit or a change of approach, and the one you advise.
Their "continue" gives one round past the limit. If the stage's time ran
out too, the first "continue" gives half an hour, the second the round.
Only the owner lets the task go with the fix unchecked, in the words that
accept the stage: do not advise it.

When the limit refuses a round, finish what is running and wait for the
owner's word; when the stage's time runs out, finish what is running and
start no new round.

When you call the owner, give a table of the rounds: a row a round, with
columns critical, important, minor, below the bar, and how many of the
round's findings the fixes of earlier rounds brought in; the severity is
the judge's. Important findings on every round, some of them brought in by
fixes, are a sign of the approach, not of loose ends: say so beside the
table and offer the owner a change of approach as an option of yours.
Write that the findings grow finer only if their severity falls.

## Verify {id: verify}
Run the project's checks the way its rules say, in full and once, when the
code no longer changes: whatever could change it (the owner's choice, the
trial, the review) is behind. The stage ends with all of them green but
for failures not yours. A failure gets fixed, not explained away; go back to Build if it takes that,
and go through the stages after it again. A failure in code the task does
not touch you hold against the main branch: if it fails there the same
way, it is not yours. Find the work that brought it (the branch's
history, the tracker's tasks) and tell its task with post_task; if that
task is archived, give the failure to a fresh judge, as a finding at
Review, and if the judge says to, offer it to the owner with offer_task.
Name the failures not yours at Acceptance.

## Acceptance {id: acceptance, gate}
Hand the work to the owner: a few plain lines on what was done and how it was
checked, and the findings (offer_task) and questions (ask_owner) of the task
the owner has not decided yet: the task does not close until they decide
each, but for the optional questions. Before you tell the owner one is
undecided, read the task again with describe_tracker, not the offers of an
earlier answer: the owner may have decided it in the window. Name too the
differences from the mockup the trial left to the owner: in auto they decide
them here. In auto name the choices you made for the owner at Design, by the
judge's advice. Then wait for the owner's verdict. A redo asked for here goes
back to Build and through the stages after it again: the review and the
checks come after the change.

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
way. Whatever you offer the owner with offer_task a fresh judge judges
first, and the offer carries the judge's verdict and recommendation.

## Summary {id: summary, gate}
Sum up for the owner: what was done, what was not and why, what is left for
later. Post it into the epic's feed, hand the epic over with set_task review
and wait for the owner's verdict as a live session: their Accept on the epic
or the phrase the answer's accept_word names; give them both. Your work as
its lead ends with the epic's close, not before: until then do not end, clear
or leave the session, do not offer the owner a command or skill that does and
do not say the session may be closed. Once they accept, post what came of it
into the epic's feed and close the epic with set_task done: its answer says
what to do next.

## Done {on: done}
The epic is closed. Clean up after yourself and after its tasks by the
project's rules: your work's notes, worktrees, branches, temporary files.
With that your work as its lead is over: end the session as the project's
rules say.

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
and what you saw on the trial or why it was skipped. The owner accepts it
with Accept on the release's card in the window or with the phrase
set_task review answers ("#7 accept release"): give them both. Their
words accept only the composition you handed over; if it changed since,
hand the release over again. Nothing is published before it; wait for it.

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

Всё, что ты предлагаешь владельцу через offer_task, с любого этапа сначала
судит свежий судья — не ты и не тот, кто нашёл, — как на «Ревью». До суда
сам поищи об этом задачу (describe_tracker: открытые, отложенные, архив)
и дай судье, что нашёл. Судья не велел предлагать — не предлагай; нашёл ошибки в твоём тексте —
сначала исправь их. Так же и каждый вопрос владельцу через ask_owner: судья
говорит, решать ли это владельцу и верны ли и полны варианты, а ты задаёшь
вопрос с verdict — что нашёл судья, — а с вариантами и с recommend —
вариант, который он советует. Без судьи — только вопрос о показе правки:
его задают одним show: true.

Сдавая этап владельцу через set_task review, скажи, почему советуешь
принять: recommend accept и recommend_reason — строкой. Пропустить
следующий этап советуй вопросом через ask_owner с optional и вердиктом
судьи: этап он тогда не держит.

Уходя с этапа вперёд через set_stage или сдавая его через set_task review,
напиши в outcome, что на нём сделано, — одну-две фразы словами владельца:
окно показывает их в карточке этапа.

Отложенную задачу возвращает в план владелец или ты по его распоряжению,
набранному в твоей консоли после откладывания: set_task open с quote — его
строкой из одних номеров задач и слов возврата («#178 верни в план»).
По своему толкованию его слов задачу в план не возвращай; на другие слова
попроси его нажать «В план».

# Задача

## Требования {id: requirements, gate, optional}
Выясни у владельца, чего он хочет и зачем: какую проблему это решает, для
кого и что должно быть верно, когда всё готово. Запиши требования и положи
их в задачу через put_file. Итог этапа — требования, одобренные владельцем.
Если в запросе выбор оставлен владельцу («предложи», «подбери»), варианты
показывают на воротах, а не на приёмке, и каждый выбор спрашивают через
ask_owner. Если в запросе уже всё сказано
(например, исправить опечатку): в интерактивном режиме войди на этап,
предложи владельцу пропустить его через ask_owner с optional, причиной
и вердиктом судьи, и сдай; в авто пропусти этап и назови причину.
Сдавая ворота, назови документ требований в files у set_task review,
а в авто — в files у шага вперёд set_stage: принятый владельцем, его
возьмёт задание ревьюеру.

## Проектирование {id: design, gate, optional, except: bug}
Продумай, как это сделать: подход, что он затрагивает, какие были варианты
и почему выбран этот. Проверка проектного решения, которой просят правила
проекта, — это ревью ниже. Положи проектное решение в задачу через
put_file: оно для агентов. Итог этапа — проектное решение, одобренное
владельцем. Если проектировать нечего: в интерактивном режиме войди на этап,
предложи владельцу пропустить его через ask_owner с optional, причиной
и вердиктом судьи, и сдай; в авто пропусти этап и назови причину.

До ворот отдай проектное решение на ревью. Закоммить работу и возьми
задание ревьюеру у трекера: review_brief с folder — копией работы —
и files — документами решения. Свежему ревьюеру по правилам проекта
отдай строку из ответа целиком и ничего к ней не добавляй: в задании
требования, слова владельца и документы, а код ревьюер читает сам. Нет
review_brief — отдай требования, проектное решение и код, который оно
затрагивает, и скажи об этом в ленте. Ревьюер сверяет решение
с требованиями и ищет то, что дорого исправить потом: механизм, который в системе уже есть; два хозяина одного
состояния; сбой, перезапуск, старые данные, две сессии сразу; решения,
которые потом не отменить (формат файла, протокол, общий API); путь проще.
Каждую находку он описывает тремя строками, без оценок: что по шагам должно
случиться и кто это делает; как часто и почему так; что увидит и потеряет
пользователь и как из этого выходит. Его отчёт положи в задачу через
put_file как есть и возьми у трекера задание судье: judge_brief
с report — файлом отчёта. Свежему судье — не себе и не ревьюеру — отдай
строку из ответа целиком и ничего к ней не добавляй: в задании отчёт,
задание ревьюеру с решением, выжимка о задаче и задачи трекера. Нет
judge_brief — отдай находки, требования, проектное решение, код, который
оно затрагивает, и планку проекта и скажи об этом в ленте. Судья по трём
строкам решает, дефект ли находка, и только дефекты проверяет
по проектному решению и коду; ниже планки — строка «не дефект» с пунктом
планки; планка молчит — спроси владельца «Считать ли дефектом, когда …?»
через ask_owner с optional и вердиктом судьи и до ответа поступай по совету судьи. Ответ запиши пунктом планки в правила
проекта. Вопросы владельцу с вариантами судит другой свежий судья: дай ему
требования, проектное решение, код, который оно затрагивает, и планку
проекта. По каждому вопросу он советует вариант и строку почему. Дефекты
исправь до ворот, отчёт судьи тоже положи в задачу; каждый отчёт
начинается с отпечатка своего
задания. Второй круг — только если правки сменили подход; третий — по слову
владельца. Предлагая пропустить этап, ревью не делай. Сдавая ворота, назови
документы решения в files у set_task review, а в авто — в files у шага
вперёд set_stage.

Владельцу на воротах положи лист — картинку через put_file. Он
не пересказывает проектное решение, а показывает, что выбрать и где может
быть ошибка, сверху вниз:
- «Тебе выбрать» — только где выбор владельца: он меняет то, что получают
  пользователь или владелец, его потом не отменить, или его оставили
  владельцу требования. Варианты под буквами, совет судьи и строка почему;
  много вопросов — таблицей. В интерактивном режиме каждый задай ещё
  и через ask_owner, с теми же вариантами, вердиктом судьи и его советом в recommend,
  и сдай этап: владелец отвечает кнопкой, а принять этап, пока не ответит
  на все, не может. Дождись последнего ответа и внеси все разом; сдачу
  отзывай (set_stage на этот же этап), только если ответ меняет сданное;
- «Решено без тебя» — по строке на решение, принятое тобой;
- «Что потом не отменить» — или «ничего» и почему;
- макет, если задача меняет то, что видит пользователь: сцена, о которой
  вопрос, а без вопроса — главная изменённая;
- «По шагам»: «было | стало» для главного пути и для каждого сбоя,
  дорожками — части системы; при выборе между вариантами — колонка
  на вариант. В задаче с макетом — только то, что за экраном, когда экран
  зависит от данных или времени.

Рисуй лист тем, что есть у проекта: стенд, HTML, снятый браузером,
Graphviz, Mermaid. Лента показывает картинкой PNG, JPEG, GIF и WebP. Если
правила проекта или владелец просят псевдографику, шаги напечатай ещё
и в консоли: на лист она не идёт. В авто лист всё равно положи в задачу
и иди по совету судьи; через ask_owner спроси только выбор, который
не можешь ни сделать сам, ни отменить. Третий круг ревью и в авто — только
по слову владельца.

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
ставь на один лист рядом, под теми же буквами, что в «Тебе выбрать». Итог
этапа для такой задачи — макет, одобренный владельцем, и реализация делает
одобренное.

## План {id: plan, optional}
Разбей работу на небольшие шаги и для каждого скажи, как его проверить.
Положи план в задачу через put_file. Если работа в один шаг, пропусти этап
и назови причину.

## Реализация {id: build}
Сделай работу по плану и по правилам проекта: код, тесты, документацию.
Итог этапа — изменение сделано и работает, тесты изменённого зелёные.
Здесь покрой тестами поведение; то, что владелец будет смотреть на пробе
и может попросить переделать (вид, расположение, тексты), покрывай тестами
в конце пробы. Полные проверки проекта здесь не гоняют: они идут
последними, после пробы и ревью. Упавшие тесты после правки гоняй поимённо; все тесты
изменённого — один раз, когда они зелёные.

Находку по ходу работы в коде, который задача трогает или изменила,
исправь здесь. Находку вне рамок задачи (другая часть системы, свои
требования или проект, заметно больше самой задачи) сам не меряй: опиши
её тремя строками и отдай своему свежему судье с кодом, планкой проекта
и задачами, которые ты о ней нашёл: судья отчёта ревьюера на «Ревью»
получает только этот отчёт.

Показ владельцу — дело пробы, а не реализации: готово к показу — переходи
на пробу. Дальше идёт проба, и входить ли на неё, решается здесь. Если смотреть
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
журнал, несколько строк.

Найденное на пробе исправляй здесь же, не возвращаясь к реализации: то, что
не работает, расхождение с макетом, просьбу владельца переделать. После
правки прогони тесты изменённого и попробуй снова. К реализации возвращайся,
только когда переделка меняет подход (то, что решили проектирование или
план) или вырастает в новую работу.

Если у задачи есть макет с Проектирования, до показа владельцу сверь с ним
сделанное: сними те же состояния с готовой работы, тем же способом, каким
рисовал макет, если проект так умеет, и положи через put_file лист
«макет | сделано». Назови каждое расхождение по сути (что есть, где стоит,
какой текст, как ведёт себя), а не по способу рисования, или скажи, что
их нет. Расхождение, которое можно исправить, исправь до показа. Неустранимое или то, что ты считаешь лучше макета, остаётся
на листе с причиной, и решает его владелец ответом на вопрос ask_owner:
в интерактивном режиме на этих воротах, в авто — на приёмке. Баг, исправление которого меняет то, что
видит пользователь, показывай листом «было | стало» по состояниям, которые
правка меняет или задевает; «было» снимай со старого кода.

Проба, на которую вошли, в интерактивном режиме — ворота: покажи владельцу,
что получилось, сдай и жди его слова; дальше — только после его принятия.
Просьба переделать — не принятие: переделай здесь же, покажи снова и снова
жди. Сданную задачу возвращают в работу шагом set_stage на этот же этап,
с rework: true, когда владелец просил изменить. Если по правилам проекта показу нужно
разрешение владельца, спроси его здесь же через ask_owner {show: true} и сразу сдай:
владелец ответит или примет пробу без показа. «Показать» — set_stage на этот
же этап, покажи и сдай снова. Пробу, на которой смотреть нечего, например при правке одних
документов, пропускают с реализации, назвав причину; раз уж ты здесь, скажи
это владельцу и жди его слова.

Перед уходом с пробы покрой тестами то, что смотрел владелец и что ты
правил здесь, и тесты изменённого должны быть зелёными.

## Ревью {id: review, rounds: 3, limit: 4h, findings}
Закоммить работу и возьми задание ревьюеру у трекера: review_brief
с folder — копией работы. Свежему агенту без истории твоей работы
по правилам проекта отдай строку из ответа целиком и ничего к ней
не добавляй: в задании диапазон коммитов, требования, слова владельца
и документы ворот. Нет review_brief — отдай дифф, требования и проектное
решение и скажи об этом в ленте. Ревьюер сверяет работу с ними, ищет
ошибки и упущенное. Каждую находку он описывает тремя
строками, без оценок: что по шагам должно случиться и кто это делает; как
часто и почему так; что увидит и потеряет пользователь и как из этого
выходит.

Находки судит свежий агент — не ты и не ревьюер. Отчёт ревьюера положи
в задачу через put_file как есть и возьми у трекера задание судье:
judge_brief с report — файлом отчёта. Отдай судье строку из ответа целиком
и ничего к ней не добавляй: в задании отчёт, задание ревьюеру, выжимка
о задаче и задачи трекера, а код судья читает сам. Нет judge_brief — скажи
об этом в ленте и отдай находки, код, планку проекта и задачи трекера:
открытые и отложенные с номером и заголовком (describe_tracker) и что
нашлось в архиве по словам находок. Отчёт без находок тоже отдай судье.
Находку, которую уже покрывает задача, судья называет номером этой задачи.
По каждой находке он сначала по трём строкам решает,
дефект ли это, только дефекты проверяет по коду или тестом и даёт вердикт
и рекомендацию, а дефекту — тяжесть: critical (критичный), important
(важный) или minor (мелкий), свою, а не метки ревьюера. Его отчёт кончается
таблицей всего этого. Судьбу находки решаешь ты. Отчёт судьи тоже положи
в задачу; каждый отчёт начинается с отпечатка своего задания.

Когда находки рассужены, до правок, сдай итог круга через post_review:
номер круга из ответа set_stage, кто ревьюил и на какой модели, каждую
находку с вердиктом, пунктом планки и судьбой, дефект — с тяжестью
(critical, important, minor) и с from_fix, если его внесла правка
прошлого круга, все пункты планки, номер задания ревьюеру в brief
и судье — в judge_brief; вердикты и тяжесть — судьи; чистый круг —
findings: []. Дальше этапа задача идёт только после итога.
Изменился потом вердикт или судьба находки — сдай последний круг заново
с corrected: true. Начатый круг, которого не будет, например правка
мелкого дефекта закрыта тестом, — no_round с причиной.

Планку задают правила проекта. Если её нет или она молчит, спроси
владельца о классе находок через ask_owner с optional: «Считать ли дефектом,
когда …?», с тремя строками, вердиктом и рекомендацией судьи, и ответа не жди: до него
поступай по рекомендации судьи. Ответ запиши пунктом планки в правила проекта.

Итог этапа — дефекты в работе задачи исправлены. Правку дешевле разговора
о ней делай сразу, даже вне задачи. Ниже планки не чинят и не предлагают,
если пункт планки не велит иного: в отчёте строка «не дефект» с пунктом
планки. Дефекту вне задачи поищи задачу (describe_tracker: открытые,
отложенные, архив): открытая или отложенная — допиши в неё новое через
post_task; в архиве или нет её — offer_task с вердиктом и рекомендацией
судьи, назвав архивную.
Известным ограничением ничего не оставляют и в отчёт, заметки или бэклог
не откладывают.

Правку критичного или важного дефекта проверяет новый круг, даже правку
в несколько строк: трекер держит задачу на этапе, пока круг не окажется
чистым по таким дефектам, и no_round его не заменяет. Правку мелкого
дефекта закрывает тест, падающий на старом коде, без нового круга. Новый
круг нужен и после смены подхода. Начинает его set_stage на этот же этап.
Круги после первого — по дельте: только правка и то, что она задела;
задание считает её от задания прошлого круга.

Критичный дефект на последнем разрешённом круге (потеря данных, порча
файлов, вставшая функция) значит, что подход неверен: зови владельца
до правки. Крупная правка на этом круге — тоже до правки к владельцу.
Правка, меняющая устройство (формат записи, схему данных, порядок
разбора), а не несколько строк, вносит свои находки, а круга, который их
найдёт, уже не будет.

Круги кончились, а правка критичного или важного дефекта не проверена —
дальше не иди: напиши в ленту таблицу кругов и позови владельца через
set_task review с reason. Назови варианты — круг сверх предела или смена
подхода — и свой совет. Его «продолжай» даёт один круг сверх предела.
Если время этапа тоже вышло, первое «продолжай» даёт полчаса, второе —
круг. Отпустить задачу с непроверенной правкой может только сам
владелец, словами, которыми принимают этап: не советуй этого.

Предел отказал в круге — доведи начатое и жди слова владельца; время
этапа вышло — доведи начатое и нового круга не начинай.

Зовя владельца, дай таблицу кругов: строка на круг, колонки критичные,
важные, мелкие, ниже планки и сколько находок круга внесли правки
прошлых кругов; тяжесть — от судьи. Важные находки на каждом круге, и часть их внесли
правки, — признак подхода, а не недочистки: скажи это рядом с таблицей
и предложи владельцу смену подхода своим вариантом. «Находки становятся
тоньше» пиши, только если тяжесть падает.

## Проверка {id: verify}
Прогони проверки проекта так, как велят его правила, — целиком и один раз,
когда код больше не меняется: всё, что может его поменять (выбор владельца,
проба, ревью), уже позади. Итог этапа — все они зелёные, кроме чужих
падений. Падение чинят,
а не объясняют; если для этого нужно, вернись к реализации и пройди
следующие этапы заново. Падение в коде, которого задача не трогает, сверь
с основной веткой: падает там так же — оно чужое. Найди по истории ветки
и задачам трекера работу, которая его внесла, и сообщи её задаче через
post_task; если она в архиве — отдай падение свежему судье, как находку
на «Ревью», и, если он велит, предложи владельцу через offer_task. Чужие
падения назови на Приёмке.

## Приёмка {id: acceptance, gate}
Сдай работу владельцу: в нескольких простых строках — что сделано, как
проверено и какие находки (offer_task) и вопросы (ask_owner) задачи владелец
ещё не решил: пока он не решит каждый, кроме необязательных вопросов, задача
не закроется. Прежде чем сказать владельцу, что решения нет, перечитай задачу
через describe_tracker, а не бери список из прежнего ответа: владелец мог
решить кнопкой в окне. Назови
и расхождения с макетом, которые проба оставила владельцу: в авто он решает их
здесь. В авто назови и выборы, которые ты сделал за владельца
на проектировании, по совету судьи. Дальше жди его вердикта. Переделка,
о которой просят здесь, идёт назад на реализацию и снова через этапы после
неё: ревью и проверки идут после правки.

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
в курсе: что сделано, что дальше, что мешает. Всё, что ты предлагаешь
владельцу через offer_task, сначала судит свежий судья, и предложение несёт
его вердикт и рекомендацию.

## Итог {id: summary, gate}
Подведи итог для владельца: что сделано, что нет и почему, что осталось
на потом. Напиши его в ленту эпика, сдай эпик через set_task review и жди
вердикта владельца живой сессией: его «Принять» на эпике или фразу
из accept_word ответа — назови ему и то и другое. Работа ведущей кончается
закрытием эпика, не раньше: до него не завершай, не очищай сессию и не выходи
из неё, не предлагай владельцу команд и скиллов, которые это делают, и
не говори, что сессию можно закрыть. Принял — напиши в ленту эпика, чем
кончилось, и закрой эпик через set_task done: что делать дальше, скажет его
ответ.

## Закрыли {on: done}
Эпик закрыт. Убери за собой и за его задачами по правилам проекта: записи
своей работы, worktree, ветки, временные файлы. На этом работа ведущей
окончена: заверши сессию по правилам проекта.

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
на пробе или почему её пропустил. Владелец принимает его кнопкой
«Принять» в карточке выпуска в окне или фразой из ответа set_task review
(«#7 выпуск принимаю»): назови ему и то и другое. Слова принимают только
тот состав, что ты сдал; изменился с тех пор — сдай выпуск заново. До
приёмки ничего не публикуется — жди её.

## Публикация {id: publish}
Сначала проверь, не вышла ли уже версия из заголовка выпуска: тег, запись
в CHANGELOG. Если вышла, второй раз не публикуй — только закрой выпуск.
Иначе опубликуй по правилам проекта и закрой выпуск через set_release.
"""#
}
