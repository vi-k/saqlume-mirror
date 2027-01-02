/// The workflow that applies when neither the project nor the user has one of
/// their own, in each language of the app.
///
/// The texts are compiled in, as `BundledMigrations` is: the package carries no
/// resources. Both languages have the same keys, marks and events; only the
/// words differ. A stage text says what the stage must end with; how to get
/// there is the project's own rules, so the texts name no script, path or
/// document of any one project.
///
/// The standard is three files of a level (task 424): its `workflow.md`
/// (`text`), with the list of types on its task heading and no stages under
/// it, and the files of its types (`typeText`): the feature's, the task cycle
/// of before word for word, and the bug's and the tech debt's over it. A copy
/// of the standard (`copyText`) is one `workflow.md` with the feature's
/// stages under its task heading: the feature's file of its level.
enum TrackerWorkflowStandard {
    /// The version a copy records in its first line. Raise it when the texts
    /// change in a way a copy should hear about.
    static let version = 47

    /// The standard's `workflow.md`: its first thing, the task heading with
    /// the list of types and no stages, the epic and the release.
    static func text(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: english
        case .ru: russian
        }
    }

    /// The standard as one file, the one its copies are: `text` with the
    /// feature's stages under its task heading, as the standard was before
    /// its types went into files of their own (task 424).
    static func copyText(_ language: AppLanguage.Resolved) -> String {
        switch language {
        case .en: englishCopy
        case .ru: russianCopy
        }
    }

    /// The name of a standard type in [language] (task 424), nil for any
    /// other key.
    static func typeName(_ key: TrackerTypeKey, _ language: AppLanguage.Resolved) -> String? {
        let names: (en: String, ru: String)
        switch key {
        case .feature: names = ("Feature", "Фича")
        case .bug: names = ("Bug", "Баг")
        case .debt: names = ("Tech debt", "Техдолг")
        default: return nil
        }
        switch language {
        case .en: return names.en
        case .ru: return names.ru
        }
    }

    /// The look of the standard feature, which the task cycle of a full
    /// workflow file, a feature's file with no heading of its own, takes too.
    static func featureHeader(_ language: AppLanguage.Resolved) -> TrackerTypeHeader {
        let look = typeLook(.feature)
        return TrackerTypeHeader(
            name: typeName(.feature, language), sign: look.map { .set($0.sign) }, colour: look?.colour, line: 1)
    }

    /// The sign and colour of a standard type, nil for any other key.
    static func typeLook(_ key: TrackerTypeKey) -> (sign: String, colour: String)? {
        switch key {
        case .feature: ("sparkles", "sky")
        case .bug: ("bug", "red")
        case .debt: ("debt", "yellow")
        default: nil
        }
    }

    /// The own file of a standard type (task 424), nil for any other key:
    /// the feature's, its heading and the task cycle of before word for
    /// word, `except: bug` and the type sections with it; the bug's and the
    /// tech debt's, each the feature with a heading of its own, its variant
    /// left to the feature's `except` and type sections.
    static func typeText(_ key: TrackerTypeKey, _ language: AppLanguage.Resolved) -> String? {
        guard let heading = heading(key, language) else { return nil }
        guard key == .feature else { return "<!-- saqlume-workflow: extends feature -->\n" + heading }
        switch language {
        case .en: return heading + "\n" + englishFeatureStages + "\n"
        case .ru: return heading + "\n" + russianFeatureStages + "\n"
        }
    }

    /// The `#` heading of a standard type's file with its sign and colour.
    private static func heading(_ key: TrackerTypeKey, _ language: AppLanguage.Resolved) -> String? {
        guard let name = typeName(key, language), let look = typeLook(key) else { return nil }
        return "# \(name) {sign: \(look.sign), colour: \(look.colour)}\n"
    }

    /// The list of the standard's types on its task heading.
    private static let types = "{types: " + TrackerTypeKey.standard.map(\.rawValue).joined(separator: " ") + "}"

    private static let english = englishIntro + "\n# Task \(types)\n\n" + englishCycles
    private static let englishCopy =
        englishIntro + "\n# Task \(types)\n\n" + englishFeatureStages + "\n\n" + englishCycles
    private static let russian = russianIntro + "\n# Задача \(types)\n\n" + russianCycles
    private static let russianCopy =
        russianIntro + "\n# Задача \(types)\n\n" + russianFeatureStages + "\n\n" + russianCycles

    private static let englishIntro = #"""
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

You may defer a task nobody should take up now, put a deferred one back into
the plan, and lift a task's wait on others, as the owner's setting lets you:
deferring in the answers of take_task and describe_tracker says what set_task
asks for it, your reason or the owner's words. What the owner says of a task
goes before your own decision. Do not defer what you are stuck on: for that
call the owner. Lift a wait when there is nothing left to wait for, not to
get round a task the work cannot do without, and one the owner asked for only
on their word. Tell the owner which task you deferred, put back or let wait
no more, and why.

"""#

    private static let englishFeatureStages = #"""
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
When the task has come to mean something else, propose a new title with
set_title.

## Design {id: design, gate, optional, except: bug}
First do what the accepted requirements named to do the moment they were
accepted: a request to the owner, some preparation. Work out how to do it: the
approach, what it touches, the options and why this one. A check of the design
the project's rules ask for is the review below. Put the design into the task
with put_file: it is for agents. The stage ends with a design the owner
approved. When there is nothing to design: in interactive mode enter the stage,
propose to the owner to skip it with ask_owner, optional, the reason and the
judge's verdict, and hand over; in auto skip the stage and give the reason.
When the task has come to mean something else, propose a new title with
set_title.

Before the gate, have the design reviewed. Commit the work, put the
design's documents into the task with put_file and call start_review with
folder, the copy of the work, and files, the design's documents; then end
your turn. Saqlume gives a fresh reviewer and then a fresh judge, neither
of them you, the tracker's briefs, puts their reports into the task and
writes the round's result with the judge's advice, as at Review; it tells
you when the round is judged. The fates and the bar go as at Review. The
owner's questions with their options another fresh judge judges, given the
requirements, the design, the code it touches and the project's bar: for
each question it advises an option and a line why. Fix the defects before
the gate. A second round only when the fixes changed the approach, with
reason, how; a third on the owner's word, with quote. Proposing to skip
the stage, do no review. Handing the gate over, name the design's documents
in files of set_task review; in auto, in files of set_stage stepping
forward.

At the gate put a sheet for the owner into the task with put_file: an HTML
page. It is one `.html` file: its styles inside, its pictures embedded as
`data:` addresses, nothing from the net; it reads in the light and the dark
theme. Put it as a file, by path: text takes 1 MB at most. Make the sheet a
picture only when the project's rules or the owner ask for one. The sheet does
not retell the design but shows what to choose and where a mistake may be, top
to bottom:
- "Your choice": only where the choice is the owner's: it changes what the
  user or the owner gets, it cannot be undone later, or the requirements
  left it to them. The options under letters, the judge's advice and a line
  why; many questions go in a table. In interactive mode ask each with
  ask_owner too, the same options, the judge's verdict and its advice as recommend, then
  hand over: the owner presses an answer, and the stage is not accepted
  until each is answered. Wait for the last answer, then put them all in
  and hand the stage over again: an answer takes the hand-over back by
  itself;
- "Decided without you": a line for each decision you made;
- "What cannot be undone later", or "nothing" and why;
- the mockup, when the task changes what a user sees: the scene the
  question is about, with no question the main one changed;
- "Step by step": "before | after" for the main path and for each failure,
  in lanes for the parts of the system; for a choice between options, a
  column for each. In a task with a mockup, only what is behind the screen,
  when the screen hangs on data or time.

Lay out words, tables and simple diagrams on the page itself; draw its
pictures with what the project has: a stand, a test, Graphviz, Mermaid. The
feed shows a page as a link to it, and PNG, JPEG, GIF and WebP as pictures.
When the project's rules or the owner ask for text graphics, print the steps
in the console too: they do not go on the sheet. In auto still put the sheet
into the task and follow the judge's advice; ask with ask_owner only a choice
you can neither make yourself nor undo. A third round of review, in auto too,
only on the owner's word.

A task that changes what a user sees (a screen, a window, its layout, a text,
an icon, a popup or a tooltip, what happens under the pointer) does not skip
this stage, and its design carries a mockup, which stands on the sheet. Draw
it as close to the real thing as the project allows: with the project's own
components when it can draw them into a picture (a stand, a test), otherwise
laid out on the page itself or as a drawing. The mockup shows, each with a
caption, every state the task changes or touches, of those the project has:
empty and full, a long text, a narrow and a wide window, hover and popups, an
error, the light and the dark theme, each language of the interface. What
changes over time (appears, moves, updates on its own) a picture cannot show:
list such scenes under it in words, what happens and what stays in place.
Options for the owner to choose from go side by side on one sheet, under
the same letters as in "Your choice". For such a task the stage ends with a
mockup the owner approved, and Build makes what was approved.

## Plan {id: plan, optional}
First do what the accepted documents named to do the moment they were accepted
and that is not done yet. The plan's first step is those actions, with a check
that they were done. Break the work into small steps and say how each one will
be checked. Put the plan into the task with put_file. When the work is a single
step, skip the stage and give the reason.

## Build {id: build}
Do the work by the plan and by the project's rules: code, tests, documentation.
When the plan was skipped, begin with what the accepted documents named to do
the moment they were accepted and that is not done yet, and check it was done.
The stage ends with the change made and working, and the tests of what changed
green. Here cover with tests how it behaves; what the owner will look at on the
trial and may ask to redo (the look, the layout, the texts) gets its tests at
the end of the trial. The project's full checks are not run here: they come
last, after the trial and the review. After fixing failed tests, run those
tests by name; run all the tests of what changed once, when they are green.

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
"mockup | made" into the task with put_file, as a picture. Take the mockup
from the sheet: a picture embedded in the page out of it, what is laid out on
the page shot by a browser. Name each difference in substance (what is there,
where, its text, how it behaves), not in how the mockup was drawn, or say
there are none. A difference you can mend you mend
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
Commit the work and have Saqlume review it: start_review with folder, the
copy of the work; then end your turn. Saqlume gives a fresh reviewer and
then a fresh judge, neither of them you, the tracker's briefs, puts their
reports into the task and writes the round's result: each finding with the
judge's verdict, the point of the bar, a defect's severity and the fate
the judge advises. It tells you when the round is judged, or why the
review waits. The section below names who reviews and who judges. The task
goes on from this stage only after a round's result.

The fates are yours. Where you decide otherwise than the judge advised, say
so with post_review: the finding by its number in the result, its fate and
why; the verdict, the point of the bar and the severity stay the judge's.
A finding advised offer you offer with offer_task with finding, or give it
another fate. A round begun on which nothing was run, such as a minor fix
closed by a test, says why in no_round.

The project's rules set the bar. Where there is none or it says nothing of
a finding, Saqlume asks the owner "Is it a defect when …?" itself and
follows the judge until they answer; their answer corrects the round's
result. Write it into the project's rules as a point of the bar.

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
begins with set_stage onto this same stage and start_review. Rounds after
the first go on the delta: only the fix and what it touched; the brief
counts it from the last round's brief.

A critical defect on the last round the limit allows (data lost, files
spoiled, a feature stuck) means the approach is wrong: call the owner
before you fix it. A large fix on that round goes to the owner before it
too. A fix that changes the design (a record's format, a data schema, the
order of parsing), not a few lines, brings findings of its own, and no
round is left to find them.

When the rounds are spent and the fix of a critical or important defect
is not checked, whether a round found the defect or the check did after
the last round, do not go on: post the table of the rounds into the feed
and call the owner with set_task review with reason. Name the options, a
round past the limit or a change of approach, and the one you advise.
Their "continue" gives one round past the limit. If the stage's time ran
out too, the first "continue" gives more time, the second the round.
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

### Who reviews {agents}
reviewer: codex, claude opus high
judge: claude opus high, codex

## Verify {id: verify}
Run the project's checks the way its rules say, in full and once, when the
code no longer changes: whatever could change it (the owner's choice, the
trial, the review) is behind. The stage ends with all of them green but
for failures not yours. A failure gets fixed, not explained away; go back to Build if it takes that,
and go through the stages after it again. A critical or important defect
found here, after the review, is checked by a round of it: go back to
Review, cover the fix with a test that fails on the old code and go on as
Review says; a minor one its test closes. A failure in code the task does
not touch you hold against the main branch: if it fails there the same
way, it is not yours. Find the work that brought it (the branch's
history, the tracker's tasks) and tell its task with post_task; if that
task is archived, give the failure to a fresh judge, as a finding at
Review, and if the judge says to, offer it to the owner with offer_task.
Name the failures not yours at Acceptance.

Tasks of one epic, or of one session, are checked as a group, by one run,
unless the project's rules say otherwise. An epic's plan names its groups; a
session with several tasks and no epic makes them itself, three to five tasks
as a rule, those that change the same thing or depend on each other in one
group, and says so in their feeds. A task here before the others waits for
its group on this stage, the tests of what it changed green and its review
passed: no full run for it alone, carry the others on. The run goes where the
work of the whole group is together: on a shared branch, or on the main one
when the work is already there. A group does not wait for a task that is
stuck, such as one waiting for the owner: that one goes into the next group. Checked by itself is a task that is urgent, one that is risky (it
changes how data is stored or fixes a loss of it), and one the owner asks to
check so.

When the group's run fails, repeat what failed once: a failure may be
chance, and then name it in what you write of the run. Failed again, hold it
against the main branch as above, or, when the group's work is already in it,
against the main branch before the group. Green there, find the task that
brought it, beginning with the one whose changes lie nearest; when each is
green by itself, they break each other: put them together one at a time. Fix
it in that task: a critical or important defect takes it alone back to
Review. After the fix repeat what failed and what the fix touches, not the
whole run, unless the project's rules say otherwise. What cannot be fixed
soon leaves the group: take the task's work out, repeat without it what
failed and the checks of the tasks that depended on it, and the others go on.
Write into the feed of each task of the group what was run, together with
which tasks, and what was found in it.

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
"""#

    private static let englishCycles = #"""
# Epic

## Plan {id: plan, gate}
Read the epic and its tasks. Plan the work: the order, what depends on what,
what can go in parallel and where the owner's word is needed. Sort the tasks
into groups for the full check, three to five in each as a rule, a small epic
whole: a group is checked by one run, as the task's Verify says. Tasks that
change the same thing or depend on each other go into one group; urgent and
risky ones are checked by themselves. Post the plan into the epic's feed or
put it in with put_file. The stage ends with a plan the owner approved.

## Work {id: work}
Carry the tasks through by the plan; each goes through its own stages. The
full check of a group is yours to run, once, when its tasks have come to
Verify. Keep the epic's feed up to date: what is done, what comes next, what
is in the way. Whatever you offer the owner with offer_task a fresh judge
judges first, and the offer carries the judge's verdict and recommendation.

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
sure each of them is done and sum up the changes for users. If the project's
rules split releases, by package or by date, sort the tasks yourself: add a
missing release with add_release, move a task with move_task {task, release},
and put it into one more beside its releases with
move_task {task, release, add: true}. A task whose change ships in several
packages goes into the release of each, never into two releases of one
package; the changes of a package say its part of it. Before you hand the
release over, check the releases of each of its tasks. The owner accepts the
composition that ships at the gate.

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

# Without a task
If the owner asks for a change to the project, offer to run it as a task
before your first edit. Look for one in the tracker (describe_tracker: open
and deferred): found, offer to take it; not found, to add one. Ask and end
the turn with no file changed; looking into it is fine. Give the
answers in suggestions in the owner's manner, their words, their capitals or
none: add a task; take #N; for a deferred one only "#N back into the plan"; do
it without a task. No judge is needed.

Do a trifle at once, unasked: a typo, a word of text, a comment. What changes
behaviour or looks is no trifle, even one line; if it turns out to be more,
stop and offer a task.

Offer none for questions and talk. If the owner told you to add or take one,
do not ask again. If they agree to add one: add_task and take_task; to take one:
take_task; to put one back: set_task open with reason and quote, then
take_task. Then go by its stages. If they decline, do it without a task and do
not ask about this work again; about other work, ask.
"""#

    private static let russianIntro = #"""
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

Задачу, за которую сейчас не стоит браться никому, можно отложить,
отложенную — вернуть в план, а с ждущей — снять ожидание других задач, так,
как разрешает настройка владельца: deferring в ответах take_task
и describe_tracker говорит, что для этого нужно в set_task, твоя причина или
слова владельца. Сказанное владельцем о задаче сильнее твоего решения.
Не откладывай то, на чём застрял: для этого есть зов владельца. Ожидание
снимай, когда ждать больше нечего, а не чтобы обойти задачу, без которой
работе не обойтись; велел ждать владелец — только по его слову. Скажи
владельцу, какую задачу ты отложил, вернул или избавил от ожидания и почему.

"""#

    private static let russianFeatureStages = #"""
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
Смысл задачи изменился — предложи новое название через set_title.

## Проектирование {id: design, gate, optional, except: bug}
Сначала сделай действия, которые принятые требования назначили на миг своего
принятия: просьбу владельцу, подготовку. Продумай, как это сделать: подход, что
он затрагивает, какие были варианты и почему выбран этот. Проверка проектного
решения, которой просят правила проекта, — это ревью ниже. Положи проектное
решение в задачу через put_file: оно для агентов. Итог этапа — проектное
решение, одобренное владельцем. Если проектировать нечего: в интерактивном
режиме войди на этап, предложи владельцу пропустить его через ask_owner
с optional, причиной и вердиктом судьи, и сдай; в авто пропусти этап и назови
причину.
Смысл задачи изменился — предложи новое название через set_title.

До ворот отдай проектное решение на ревью. Закоммить работу, положи
документы решения в задачу через put_file и позови start_review с folder —
копией работы — и files — документами решения, затем кончи ход. Saqlume
даст задания трекера свежему ревьюеру, а за ним свежему судье — не тебе,
положит их отчёты в задачу и запишет итог круга с советом судьи, как
на «Ревью», и скажет тебе, когда круг рассужен. Судьбы находок и планка —
как на «Ревью». Вопросы владельцу с вариантами судит другой свежий судья:
дай ему требования, проектное решение, код, который оно затрагивает,
и планку проекта. По каждому вопросу он советует вариант и строку почему.
Дефекты исправь до ворот. Второй круг — только если правки сменили подход,
с reason — чем; третий — по слову владельца, с quote. Предлагая пропустить
этап, ревью не делай. Сдавая ворота, назови документы решения в files
у set_task review, а в авто — в files у шага вперёд set_stage.

Владельцу на воротах положи через put_file лист — страницу HTML. Это один файл
`.html`: стили внутри, картинки вшиты адресами `data:`, из сети ничего;
читается в светлой и тёмной теме. Клади его файлом, через path: у text предел
1 МБ. Картинкой лист делай, только если её просят правила проекта или
владелец. Лист не пересказывает проектное решение, а показывает, что выбрать
и где может быть ошибка, сверху вниз:
- «Тебе выбрать» — только где выбор владельца: он меняет то, что получают
  пользователь или владелец, его потом не отменить, или его оставили
  владельцу требования. Варианты под буквами, совет судьи и строка почему;
  много вопросов — таблицей. В интерактивном режиме каждый задай ещё
  и через ask_owner, с теми же вариантами, вердиктом судьи и его советом в recommend,
  и сдай этап: владелец отвечает кнопкой, а принять этап, пока не ответит
  на все, не может. Дождись последнего ответа, внеси все разом и сдай этап
  снова: ответ сам снимает сдачу;
- «Решено без тебя» — по строке на решение, принятое тобой;
- «Что потом не отменить» — или «ничего» и почему;
- макет, если задача меняет то, что видит пользователь: сцена, о которой
  вопрос, а без вопроса — главная изменённая;
- «По шагам»: «было | стало» для главного пути и для каждого сбоя,
  дорожками — части системы; при выборе между вариантами — колонка
  на вариант. В задаче с макетом — только то, что за экраном, когда экран
  зависит от данных или времени.

Слова, таблицы и простые схемы верстай на самой странице, картинки для неё
рисуй тем, что есть у проекта: стенд, тест, Graphviz, Mermaid. Запись
о странице лента показывает ссылкой, PNG, JPEG, GIF и WebP — картинкой. Если
правила проекта или владелец просят псевдографику, шаги напечатай ещё
и в консоли: на лист она не идёт. В авто лист всё равно положи в задачу и иди
по совету судьи; через ask_owner спроси только выбор, который не можешь
ни сделать сам, ни отменить. Третий круг ревью и в авто — только по слову
владельца.

Задача, которая меняет то, что видит пользователь (экран, окно, раскладку,
текст, значок, всплывающее окно или подсказку, поведение под указателем), этот
этап не пропускает, и её проектное решение несёт макет: он стоит на листе.
Рисуй макет как можно ближе к настоящему: компонентами самого проекта, если он
умеет рисовать их в картинку (стенд, тест), иначе вёрсткой на самой странице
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
Сначала сделай ещё не сделанные действия, которые принятые документы назначили
на миг своего принятия. Первый шаг плана — эти действия с проверкой, что они
сделаны. Разбей работу на небольшие шаги и для каждого скажи, как его
проверить. Положи план в задачу через put_file. Если работа в один шаг,
пропусти этап и назови причину.

## Реализация {id: build}
Сделай работу по плану и по правилам проекта: код, тесты, документацию. Если
план пропущен, начни с ещё не сделанных действий, которые принятые документы
назначили на миг своего принятия, и проверь, что они сделаны. Итог этапа —
изменение сделано и работает, тесты изменённого зелёные. Здесь покрой тестами
поведение; то, что владелец будет смотреть на пробе и может попросить
переделать (вид, расположение, тексты), покрывай тестами в конце пробы. Полные
проверки проекта здесь не гоняют: они идут последними, после пробы и ревью.
Упавшие тесты после правки гоняй поимённо; все тесты изменённого — один раз,
когда они зелёные.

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
рисовал макет, если проект так умеет, и положи через put_file картинкой лист
«макет | сделано». Макет возьми с листа: картинку, вшитую в страницу, достань
из неё, свёрстанное на странице сними браузером. Назови каждое
расхождение по сути (что есть, где стоит, какой текст, как ведёт себя), а не
по способу рисования, или скажи, что их нет. Расхождение, которое можно исправить, исправь до показа. Неустранимое или то, что ты считаешь лучше макета, остаётся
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
Закоммить работу и отдай её на ревью Saqlume: start_review с folder —
копией работы, затем кончи ход. Saqlume даст задания трекера свежему
ревьюеру, а за ним свежему судье — не тебе, положит их отчёты в задачу
и запишет итог круга: каждую находку с вердиктом судьи, пунктом планки,
тяжестью дефекта и судьбой, которую советует судья. Когда круг рассужен
или почему ревью ждёт, Saqlume скажет тебе сам. Кто ревьюит и кто судит,
называет подраздел ниже. Дальше этапа задача идёт только после итога
круга.

Судьбы находок решаешь ты. Где решаешь иначе, чем советует судья, скажи
это через post_review: находку её номером в итоге, судьбу и почему;
вердикт, пункт планки и тяжесть остаются судьи. Находку с советом offer
предложи через offer_task с finding или дай ей другую судьбу. Начатый
круг, в котором ничего не запускали, например правка мелкого дефекта
закрыта тестом, — no_round с причиной.

Планку задают правила проекта. Если её нет или она молчит о находке,
Saqlume сам спросит владельца «Считать ли дефектом, когда …?» и до ответа
поступает по совету судьи; ответ сам исправит итог круга. Запиши его
пунктом планки в правила проекта.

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
круг нужен и после смены подхода. Начинает его set_stage на этот же этап
и start_review. Круги после первого — по дельте: только правка и то, что
она задела; задание считает её от задания прошлого круга.

Критичный дефект на последнем разрешённом круге (потеря данных, порча
файлов, вставшая функция) значит, что подход неверен: зови владельца
до правки. Крупная правка на этом круге — тоже до правки к владельцу.
Правка, меняющая устройство (формат записи, схему данных, порядок
разбора), а не несколько строк, вносит свои находки, а круга, который их
найдёт, уже не будет.

Круги кончились, а правка критичного или важного дефекта не проверена —
найденного кругом или после последнего круга, например на «Проверке», —
дальше не иди: напиши в ленту таблицу кругов и позови владельца через
set_task review с reason. Назови варианты — круг сверх предела или смена
подхода — и свой совет. Его «продолжай» даёт один круг сверх предела.
Если время этапа тоже вышло, первое «продолжай» даёт время, второе —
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

### Кто ревьюит {agents}
reviewer: codex, claude opus high
judge: claude opus high, codex

## Проверка {id: verify}
Прогони проверки проекта так, как велят его правила, — целиком и один раз,
когда код больше не меняется: всё, что может его поменять (выбор владельца,
проба, ревью), уже позади. Итог этапа — все они зелёные, кроме чужих
падений. Падение чинят,
а не объясняют; если для этого нужно, вернись к реализации и пройди
следующие этапы заново. Критичный или важный дефект, найденный здесь,
после ревью, проверяет круг ревью: вернись на «Ревью», закрой правку
тестом, падающим на старом коде, и дальше — как велит «Ревью»; мелкий
закрывает тест. Падение в коде, которого задача не трогает, сверь
с основной веткой: падает там так же — оно чужое. Найди по истории ветки
и задачам трекера работу, которая его внесла, и сообщи её задаче через
post_task; если она в архиве — отдай падение свежему судье, как находку
на «Ревью», и, если он велит, предложи владельцу через offer_task. Чужие
падения назови на Приёмке.

Задачи одного эпика или одной сессии проверяют группой, одним прогоном, если
правила проекта не велят иного. Группы эпика называет его план; сессия
с несколькими задачами без эпика составляет их сама, обычно по три–пять
задач, а те, что правят одно и то же или зависят друг от друга, держит
в одной группе, и пишет об этом в их ленты. Задача, которая пришла сюда
раньше других, ждёт свою группу на этом этапе: тесты изменённого у неё
зелёные, ревью пройдено. Полный прогон ради неё одной не гоняй, веди
остальные. Прогон идёт там, где собрана работа всей группы: на общей ветке или
на основной, если работа уже в ней. Группа не ждёт задачу, которая встала,
например ждёт владельца: та идёт в следующую группу. Отдельно проверяют
задачу срочную, рискованную (меняет хранение данных или чинит их потерю)
и ту, о которой так просит владелец.

Упал прогон группы — повтори упавшее один раз: сбой бывает случайным, и тогда
назови его в записи о прогоне. Упало снова — сверь с основной веткой, как
сказано выше, а если работа группы уже в ней — с основной веткой до группы.
Там зелено — найди виновную задачу, начиная с той, чьи правки ближе; если
по отдельности все зелёные, задачи мешают друг другу: собирай их по одной.
Чини в виновной задаче: критичный или важный дефект возвращает на «Ревью»
только её. После правки повтори упавшее и то, что правка задела, а не весь
прогон, если правила проекта не велят иного. Что быстро не чинится, уходит
из группы: вынь работу этой задачи, повтори без неё упавшее и проверки
задач, которые от неё зависели, и остальные идут дальше. В ленту каждой
задачи группы напиши, что прогнали, вместе с какими задачами и что нашли
в ней.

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
"""#

    private static let russianCycles = #"""
# Эпик

## План {id: plan, gate}
Прочти эпик и его задачи. Составь план: порядок, что от чего зависит, что
можно делать параллельно и где нужно слово владельца. Раздели задачи
на группы для полной проверки, обычно по три–пять, маленький эпик — целиком:
группу проверяет один прогон, как сказано на «Проверке» задачи. Задачи,
которые правят одно и то же или зависят друг от друга, держи в одной группе;
срочные и рискованные проверяют отдельно. Напиши план в ленту эпика или
положи его через put_file. Итог этапа — план, одобренный владельцем.

## Работа {id: work}
Веди задачи по плану; каждая проходит свои этапы. Полную проверку группы
гоняешь ты, один раз, когда её задачи дошли до «Проверки». Держи ленту эпика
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
что каждая сделана, и сведи изменения в список для пользователей. Если
правила проекта делят выпуски — по пакетам, по срокам, — разложи задачи сама:
недостающий выпуск заведи add_release, задачу перенеси
move_task {task, release}, а в ещё один выпуск рядом с её выпусками положи
move_task {task, release, add: true}. Задачу, правка которой выходит
в нескольких пакетах, положи в выпуск каждого из них, но не в два выпуска
одного пакета; в изменениях пакета напиши её часть для него. Перед сдачей
проверь выпуски каждой задачи. Состав, который выйдет, владелец примет
на воротах.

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

# Без задачи
Если владелец просит изменить проект, до первой правки предложи ему вести это
задачей. Поищи в трекере (describe_tracker: открытые и отложенные): нашёл —
предложи взять, не нашёл — завести. Спроси и кончи ход, файлов не меняя;
читать и разбираться можно. Ответы дай в suggestions в манере владельца,
его словами, с прописной или со строчной: завести задачу; взять #N; отложенную —
только «#N верни в план»; делать без задачи. Судья не нужен.

Пустяк делай сразу, не спрашивая: опечатку, слово в тексте, комментарий. Что
меняет поведение или вид, не пустяк, даже одна строка; оказалось больше —
остановись и предложи задачу.

На вопросы и разговор задачу не предлагай. Владелец сам велел завести или
взять — не переспрашивай. Согласился завести — add_task и take_task;
взять — take_task; вернуть — set_task open с reason и quote, потом
take_task. Дальше по этапам. Отказался — делай без задачи и об этой
работе не спрашивай, о другой спроси.
"""#
}
