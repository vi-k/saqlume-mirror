# Changelog

All notable changes to saqlume will be documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project uses
[semantic versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **saqlume for Mac opens without commands in Terminal.** It comes as a disk
  image, signed with a Developer ID and checked by Apple: open it, drag saqlume
  to **Applications** and open it there. The README says what to do with the
  screen recording permission when you update from 0.5.0.
- **saqlume tells you when a new version is out.** It asks once whether to
  check for new versions, and if you say yes, looks on GitHub once a day, with
  the window closed too. A line over the consoles then names the version and
  opens its page; you download and install it yourself. **Settings → Updates**
  turns the check on and off, says what it found and checks at once. GitHub
  learns only the number of your version and your network address.
- **One folder for all saqlume keeps in a project.** The tracker, the routines
  and what the project's queues are lie in `.saqlume` in the project, with one
  git history and one private repository for all of it; files of yours you put
  there are committed with the rest. The project's own git does not see the
  folder: saqlume names it in `.git/info/exclude`, and nothing about it goes
  into an open project's `.gitignore`.
- **Routines without a tracker.** A project can have routines and no tracker:
  with neither, the **Routines** tab has the button of a new routine. Deleting
  the tracker leaves the routines, the queues and the history.
- **A project's queues stand in its `.saqlume/queues.json`.** The names, places
  and purposes and the rule of merges are in the project's folder, what you
  allowed stays with saqlume on this Mac. Change the file by hand, or get it
  with a clone, and saqlume asks you on the **Queues** tab before a command
  goes by it.
- **Ask an agent what saqlume can do.** In a session of saqlume's "what can you
  do?" gets one answer about the agent and about saqlume, and any session of
  Claude Code or Codex answers questions about saqlume from its README, by
  topics and in the window's language. The README now begins with **In short**.
  A new installation adds saqlume's MCP server to Claude Code by itself, once,
  so that the first session can already answer.
- **A task's number in a suggestion is a link.** In the Conversation a
  Command-click on `#12`, `tez#41` or a routine's `@key` in one of a session's
  suggestions opens the task or the routine, in the earlier suggestions too.
  On its other words the click puts the suggestion into the prompt, and a plain
  click anywhere on it sends it, as before.
- **The header of a Conversation is as high as you make it.** Drag the line
  under the plates of a session's tasks, or the one under the summary below
  them, to give them more room or less; double-click it to have them as high as
  they need again. While you drag, faint lines show where to bring it for the
  height the plates have in your other sessions, as the terminal's strip does.
  Both lines are equally bright. Each session keeps its own height, after a
  restart too.
- **The views of tasks are tabs.** **In full**, **Compact** and **In a line**
  stand side by side with new signs, the one shown lit, where one button went
  round them: over a Conversation, on a project's **In Progress** and in an
  epic's tab. **In a line** is on all three now, and **In Progress** and each
  epic keep a view of their own. A session sets for you which view each of the
  three starts with, a Conversation with an epic apart from one with tasks
  alone: ask it. With hundreds of tasks a press shows at once: those in sight
  turn first.
- **A session with no task offers to add one first.** Ask a session to change a
  project that has a tracker, and while it holds no open task it proposes,
  before its first edit, to take the task there is for it or to add one, with
  the answers as buttons. A typo or a word it corrects at once, and a question
  it just answers. What such a session is told is a section of the workflow,
  **Without a task**, which your own workflow or a project's can add to,
  replace or drop. It works in saqlume's window and in any terminal, in Claude
  Code and Codex. saqlume adds the hook for it by itself; Codex asks you to
  review it once in `/hooks`.
- **What loads the machine, in one block.** The new **Load** block on the
  **Queues** tab says how many cores and how much memory are taken, and by what
  of saqlume's: a row for each session with all it runs and the simulator or
  emulator it holds, rows for devices nobody holds, for what closed sessions
  left, for build daemons, routines and terminals, and one sum for everything
  outside saqlume. From its cards you stop a session, a run or a program, ask
  for a device, take it or turn a simulator or an emulator off, and the heading
  holds the queue of heavy runs.
- **Queues other programs keep.** A session can show in saqlume the queue of a
  program of yours, a build server say: the new block **Queues elsewhere** on
  the **Queues** tab says what runs there and what waits, by a command you
  allow. Until you have one, the last row of the tab puts the request for it
  into the prompt of the session you have open, for you to name the program and
  send.
- **An epic's tasks in progress fold too.** On an epic's **Tasks** tab, on a
  project's **In Progress** tab and at the top of a Conversation an epic's tasks
  at work stand under a row of their own, **In progress**, with their number, as
  **Pending** and **Done** do. A click folds them, and the window remembers it.
  They are open at first.
- **Search in the In Progress block.** Its heading has the magnifier of the
  Backlog, the Deferred and the Archive: it finds the tasks, the epics and the
  releases there by number, by words of the title and by fields, a task of an
  epic under its folded group too. While words are typed only what they find
  stands, those waiting for you too, and the heading counts all as before.
- **The search of the tracker's blocks lights what it found.** In the Backlog,
  In Progress, the Deferred and the Archive the words typed are lit in a row's
  title and in the fields under it, and a number typed in the row's number.
- **A task's important fields on its tab.** The fields a type marks
  `important`, as many as it likes, stand after the number on the tab over the
  centre, `#41 TT-3279 !2409`, and between the number and the title where the
  tab's whole name is said. They stand there too on a task's plates over a
  Conversation and on its epic's page, and in the heading of its own tab. An
  epic's show the same way. In a task's row they wrap instead of being cut. On
  a plate and in a heading a number whose field says how it opens is a link, as
  in a row: a click opens its page, a click beside it does what it did.
- **An address in a field shows as its number.** Where a session wrote a merge
  request's whole address into a field that says how its numbers open, the row,
  the card and the tab show `!2522`, as for a task whose field has the number.
  The search finds it by either, and by `#42` where the field writes its
  numbers so. A session named by the field takes the number too. The value
  stays as written.
- **Pictures in a Markdown file's text.** A Markdown file's tab shows a local
  picture where it stands on a line by itself, its caption under it: PNG, JPEG,
  GIF, WebP, BMP and SVG, and HEIC and TIFF on a Mac. A tall or a wide one is
  made smaller to be seen whole, a click opens it, and it changes as its file
  does. ⌘-click on a picture in a link opens the link and not the picture, a
  badge of a README say. Pictures from the net are not loaded: their captions
  stand for them, as before.
- **Links in fields, and fields of an epic.** A text field of a task type can
  say how a number in it opens, `- TT-{n}: https://…/TT-{n}`, several patterns
  a field; then each number in the task's row, card and tab opens its page, and
  so does a whole address in any text field. An epic has fields too, declared
  under `# Epic` in `.saqlume/tracker/workflow.md`, and `set_fields` sets them
  with `epic`. The search of a block, and a session's search of the archive and
  the deferred tasks, looks at the fields: `3367` finds the task with
  `TT-3367`, `#3367` that number alone. An epic is now found by its own number,
  title and fields.
- **Hooks in an agent's own folder of settings.** Claude Code and Codex can run
  with another folder (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`), for a second account
  say, and saqlume had no hooks there and did not say so. Now it says it once,
  in a notification and by a row in **Alerts**, and the folder has a row of its
  own in Settings, where **Install** puts the hooks, the status line and the
  server in. No hooks are put there without your press. Sessions of such a
  folder are also told apart when two of them work in one project.
- **A session that has finished asks whether to end it.** Once a session's last
  task, epic or release is closed and it has cleaned up after itself, its row
  says **finished**, and its Conversation asks over the prompt: **End the
  session?** **End it** deletes the session as the red bin on its row does;
  **Keep it**, or a message to it, leaves it in the panel. Nothing ends until
  you answer. A session with no task offers the same when it has done what you
  asked. A lead you end from its epic's ⋯ asks there too.
- **Ask a session to change a setting.** Tell one of saqlume's sessions what
  should be otherwise, and it finds the setting, changes it on your words and
  tells you what that does, at once and with no restart. It works for how many
  heavy runs go at once (two until now, any number up to that of the cores from
  now on), sleep, Telegram, the language, the theme, the check for updates, how
  readily each incident calls, and the look of the window: the consoles' font
  and weights, the signs, the status bar, the rows of the charts, the code
  editor, the delay of sending, the journal of your actions and the check of
  the limits. Whether agents may run commands and take pictures, monitoring,
  and how long the buttons of a plaque wait, change only at your press: a
  session asks, and a plaque says who asks and why, what is now and what will
  be, with **Change** and **Keep as is**. What you changed, and what you chose
  not to, a session can tell you. What you changed is in `settings.conf` in
  saqlume's folder, which you can edit by hand too; a wrong line keeps the
  value from before and calls you with a notification. The sessions of Claude
  Code and Codex cannot edit that file: such an edit or command is refused, and
  the session is told to change the setting on your words. Codex asks you to
  look at the new hook in `/hooks` once.
- **The times saqlume goes by can be asked for too.** How long a phone's lease
  lasts, how much time **Continue** adds to a stage, the shortest interval of a
  routine, from what charge a shut lid is let go, how long incidents and
  sessions are remembered, how often the machine is looked at, and some thirty
  more were fixed until now. Before a change that deletes what is older, the
  session tells you what will go. Where two of them go together, name one: the
  other is worked out, and the session tells you what it became. Let the lid go
  at 30%, and it is held again from 35%.

- **A session says what it waits for.** A session whose build, check or
  subagent still runs tells saqlume whether it waits for that or for you.
  Waiting for its own, its row says **waits for its own**, looks at work and
  does not call you, unless the time it set itself has passed; then it calls
  once. Waiting for you, it calls at once, over whatever still runs, and the
  banner says its words. The card of its row and the end of its Conversation,
  after its state, say what it waits for and till when. Until now saqlume
  guessed by the clock: a session called after ten minutes of its own work, and
  one with a question kept quiet. Sessions open since before the update go by
  the old rules until they are started again.
- **Routines run by hand.** A routine may have no schedule: **By hand** keeps a
  command or a session of the project ready, and ▶ on its row runs it, as it
  runs a routine that repeats. A command run by hand goes in the background,
  **In the lower terminal** under the project's Conversation, or **In its own
  terminal**: there it reads what you type, has the local network and every
  folder your terminals have, and has no limit; the button on its row brings
  its terminal back while it goes. A session sets it with `place` in `add_task`
  and `propose_edit`.
- **A tab for routines.** The right panel has a **Routines** tab (⌃⌘S), and the
  one block of routines is three: **By Hand**, **One-Time** and **Periodic**,
  each with a **+** of its own, with the closed ones in an **Archive** apart. A
  block carried to another tab says there what it is, **Routine Archive** or
  **Task Archive**.
- **What a task changed.** **Changes** in the bar of a task's tab opens a tab
  of every file the task changed, each with its lines added and removed, and of
  the stretches of its work: before the review, after each round of it, after
  each return of yours; several taken together have one count of files and
  lines. The file open has the whole centre, and the list is a tab of the right
  panel, **Changes** (⌃⌘C), there only while the centre shows changes; leave
  them, and the panel is as it was. What others brought in meanwhile is left
  out. It opens from the feed and from the **Changes** block too, follows the
  work as it goes, and stays once the task is closed and its branch is gone.
- **A session offers to take its task's name.** A session that takes a task,
  an epic or a release under another name suggests `/rename saqlume#12`, the
  project's folder and the number, as a session started on it is named. One
  click renames it; without a click the name stays. A session at work on
  another task or leading an epic keeps its name when it takes one more task.
- **A project names its sessions.** `# Sessions {name: tez, field: tickets mr}`
  in the project's `.saqlume/tracker/workflow.md` gives a short name in place
  of the folder's, `tez#12`, and names a task's session by its ticket,
  `TT-3386`, once the field is filled. ▶, a new session in the project's
  folder, the sessions of its routines and the `/rename` a session suggests all
  go by it.
- **A link to a task of another project.** `tez#41` or `tez #41`, the
  project's name before the number, is a link to task 41 of the project tez in
  a task's feed and in the Conversation, by the folder's name or the short
  one; `#41` alone is the project's own, as before. Your words go by the same
  rule: «tez #41 accept plan» accepts nothing here. Every session is told at
  its start to write another project's task so.
- **A project of several repositories.** `# Repositories` in the project's
  `.saqlume/tracker/workflow.md` lists the others its tasks change, a line
  each: `- ../api {main: develop}`. A task done in one of them is reviewed by
  the app and shown in **Changes** as any other: its session names the working
  copy once, and the commits compared with are of that repository.
- **Comments on the lines a task changed.** Press **+** by a line in a task's
  **Changes**, or C, and write to the session about it; **Send** sends all you
  wrote together, or returns the task with them. The session answers each one,
  fixed or not done and why, and you close it. A comment keeps to its lines as
  the work goes on, and says when they have changed. What was not sent survives
  a restart, and **Accept** asks about it first. A session answers with a tool
  of its own, `answer_comments`.
- **What a session changed.** A session that holds no task has a tab of changes
  too, from the **Changes** block and from under your messages in its
  Conversation: a stretch for every message of yours, without what you or
  others changed between its turns. Comments on its lines go straight to its
  console, or wait for it where saqlume cannot type.
- **Where a picture changed.** A changed picture in a task's **Changes** has
  what differs outlined and the rest quieted; a click or the space bar shows it
  as it was. **Side by side**, **Swipe**, **In place** and **Overlay** are the
  other ways to compare, and saqlume remembers the one you chose. A pinch and a
  drag keep the place from one way to another.
- **In Progress by a day.** In a project whose types of task have a date field,
  the In Progress block has the order button and the funnel of the Backlog:
  every task by its day, the nearest first, whether it waits for you or not,
  and the periods to hide, **No date** among them. The number by the funnel
  says how many tasks it hides, and the × shows them again. The block keeps its
  own choice, apart from the Backlog's.
- **Limits asked for, not only heard.** While the window is in sight, saqlume
  asks your own `claude` and `codex` how much of the limits is used, for every
  login shown and with no session at work: at launch, once in 14 minutes and
  right after a reset. The status bar also says a model's own weekly limit from
  75%, and the card says it always, with the credits left. saqlume reads no
  login's token. **Settings → Launch** turns it off.
- **A limit running out calls you.** saqlume says when a limit of Claude or
  Codex is 90% used and again when it is used up, and once when it has reset,
  ahead of time included: by a banner and, with a chat linked, in Telegram. The
  five hours' reset is told only if they had been used up. A limit running out
  stands among the alerts until it resets, and **Settings → Alerts** moves the
  marks or turns the calls off.
- **Answer codex's questions in the Conversation.** What codex asks while it
  works stands as a line over the prompt, and a press opens it with its ways,
  as a question of Claude Code's. The prompt stays yours: you may write to
  codex and answer nothing, and Esc folds the question back with what you
  marked. You may answer some of several questions and leave the rest. If
  codex's console has something typed or a question open, nothing is sent there
  and your answer stays on the card; if the turn is over by then, it waits in
  the prompt. A codex in another terminal shows its question and is answered
  there.
- **A question codex asks while it works calls you.** When codex asks you
  something with its ways (`request_user_input_async`) and goes on with the
  turn, its row calls as a waiting one does, the robot ringing, and a banner
  says the question: «asks: <question>». **Seen**, a visit to its terminal or
  your answer stops the call; a later question calls again, and the end of the
  turn hands the call to the wait.
- **Pictures from Claude Code's console in the tracker.** A picture sent with a
  message to a session is kept with the words, beside the task and the epic
  they are kept for. Only its mark, `[Image #1]`, stood there before. It takes
  Claude Code 2.1.348 or later; a picture that cannot be copied is left out,
  and the words stay.
- **A message's pictures in the Conversation.** A picture sent with a message
  stands on the Conversation's page over its words, as in a task's feed,
  whether it went from the window or from the agent's own console, Claude
  Code's or codex's, and in conversations read from an agent's record too. A
  click opens it beside the console. In a mosaic of several, a picture much
  wider or taller than the rest loses a little of its edges, no longer half
  of it; in a task's feed too.
- **The tracker writes the reviewer's brief.** A session no longer writes the
  task for its reviewer: it takes the brief from the tracker with
  `review_brief`, on Design and on Review, and gives the reviewer one line that
  says where to read it. The brief holds the request, your words in the task
  and its epic, your answers, the documents you accepted at the gates and the
  range of commits; a round after the first is on the delta from the last
  round's brief. Briefs lie numbered in the task's folder, the feed says who
  got each, and a round's result names the brief it reviewed by; a result
  without one, and a design handed over without one, are marked. A workflow's
  stage may add to the brief under `### Reviewer's brief {brief}`.
- **And the judge's.** The judge of a review's findings gets the reviewer's
  report as it came, not the session's words about it. The session puts the
  report into the task and takes the judge's brief with `judge_brief`, which
  holds the report, the reviewer's whole brief, the summary of the task and the
  tracker's tasks by number and title. The judge's report ends with a table of
  its verdicts. A round's result names the judge's brief too; a result without
  one, and a design handed over without one, are marked. A workflow's stage may
  add to it under `### Judge's brief {judge}`, the place to name your bar. The
  standard workflow is version 35.
- **The app runs the review.** A session no longer runs its reviewer and judge,
  nor writes the round's result: it commits its work, calls `start_review` and
  ends its turn. The app runs a reviewer and then a judge unseen, each a fresh
  `codex` or `claude` in its own clone of the commit, puts both reports into
  the task and writes the result with the judge's verdicts, severities and
  advised fates; the session hears of it and says with `post_review` only where
  it decides a fate otherwise. While the review goes, a bar under the task's
  stages says who reviews or judges and for how long, with **Log** and
  **Stop**; its row says the review goes on, and the session's row is no wait
  for you and calls nobody. An agent that is not installed, not logged in, out
  of its limit, crashed, silent for 90 minutes or wrote a report that does not
  read, the next of the list stands in for; with nobody left the review waits
  for a limit and begins again by itself, or a banner calls you to **Try
  again**, or you let the task go with no review by accepting the stage. Where
  the bar says nothing of a finding, the app asks you itself, and your press
  corrects the result. Where the session decided otherwise than the judge
  advised, the advice and the reason stand under the finding. Work you
  **Return** is reviewed again: a review from before the return does not let
  the session skip a round. A design is reviewed the same way. Who reviews and
  judges a stage's `### Who reviews {agents}` section says; the standard has
  `reviewer: codex, claude opus high` and `judge: claude opus high, codex`. The
  standard workflow is version 36.
- **One check for a group of tasks.** Sessions ran a project's full tests, or
  its stand, for every task. The standard workflow now has them check the tasks
  of an epic, or of one session, as a group, by one run: the epic's plan names
  the groups, three to five tasks in each as a rule, and a failure is traced to
  its task, fixed there, and only what it touched is run again. An urgent or a
  risky task is checked by itself, and so is one you ask to. A project's own
  rules come first. The standard workflow is version 42.
- **Commands in suggestions.** A session can suggest a command for you to run,
  written `! command`: a click runs it in the agent's console as if you had
  typed it there. In Codex too: before, the window did not know its prompt in
  shell mode and gave the click up after a minute and a half. A command that
  cannot be undone the session leaves as a draft, for you to look at and run
  yourself.
- **Runs of a closed routine.** A routine closed into the archive shows the
  same **Runs** list over its conversation as it did while open, read only:
  when each run ended, how long it took, its end and report. A press opens the
  run's log while saqlume still keeps it; a run whose log is gone says **log
  deleted**. Routines closed before this update show their runs too.

- **A turn Claude Code cut, in the Conversation.** When Claude Code cuts a turn
  itself, on a refused permission or for a reason of its own, the Conversation
  keeps a red entry where it broke off, saying why, as it does for an API
  error, with **continue** and **try again** under it. It stays after your next
  prompt and across restarts, and it speaks the window's language, the earlier
  ones too when you change it. Your own Esc and another session's stop leave no
  entry, as before.
- **Saving .saqlume.** The folder with a remote is saved from the status bar:
  an item left of your Claude limits shows when it was last saved, turns amber
  when something new has waited more than a day, and a press sends the history.
  saqlume only sends: changes it has not seen are left alone and named in red.
  The README says how to restore the folder from its repository.
- **Heavy runs take turns.** Two sessions that each start a full test suite or
  a full build no longer fight over the Mac: the helper keeps a queue of heavy
  runs with two places, for the sessions of every project saqlume runs. A run
  takes a place through the wrapper `saqlume-run`, waits while both are taken
  and is told its share of cores and memory. saqlume's own sessions, Claude
  Code and Codex, are told to start their heavy runs this way, see the queue
  with `describe_load`, and find the wrapper in `SAQLUME_RUN_BIN`; your own
  runs from a terminal go at once. The new **Runs** block shows who holds the
  places, who waits and how many cores each run uses, holds the queue and stops
  a run. The cores of a Gradle or Kotlin daemon left from an earlier build
  count as the cores of the command it works for. A heavy run of a session that
  went past the queue stands there under **outside the queue** with its reason,
  and the session is told once. It is judged by the cores it asks for, so one
  that a busy Mac leaves a core or two is noticed too.
- **Change the order of heavy runs.** The card of a waiting run in the **Runs**
  block has **Up in the queue** and **Down in the queue**. The card stays put
  while its row moves, so one press can follow another. The order survives a
  restart.
- **Sessions go through the queue by themselves.** A command of saqlume's own
  session, in Claude Code or Codex, that would start a heavy run past the queue
  is not started, and the session is told how to run it through the queue.
  Whole test suites and builds count as heavy until measured; after that
  saqlume goes by what it measured, for every worktree of the project. One test
  and an analyzer are never held, and a session sure that its run is light says
  so with `# saqlume: light` at the end of the command. A run that a shell
  function of the command starts, `run() { flutter test "$@"; }; run test/app`,
  counts as if it were written out.
- **Queues of a project's own.** A project can have queues for what its
  sessions must do in turn, such as merging into `main`: a session proposes one
  with `set_queue`, and it is there once you allow it. Any command takes its
  turn with `saqlume-run --queue <name>`, from any session or a terminal. A
  template lands branches one after another, rebasing and checking each
  (`set_landing`, `saqlume-run --land <branch>`). The new **Queues** tab shows
  who holds each queue and who waits, with the heavy runs and the queues for
  the devices of the whole Mac over them.
- **Wait for any of several devices.** A session that can work on any of
  several phones, emulators or simulators names them all, `take_device` with
  `devices`, and with `wait` stands in the queue of each. The first that comes
  free is its own, and it leaves the other queues. One of them may be
  disconnected or shut down: it comes to the session once it is there. **Device
  queues** and the cards say which sessions wait for any of several, and show a
  device that is waited for while it is not there.
- **A device can be kept longer while others wait.** A session that holds a
  phone, an emulator or a simulator could not extend it once another session
  queued, so sessions took hours to spare. Now it can add an hour in all, at
  once or in parts, by calling `take_device` again with `for`; `extend_until`
  in the answer says how far it can go.
- **A session hears that it holds a place for nothing.** When a heavy run of
  saqlume's own session has held its place for half an hour and hardly uses the
  processor while another run waits, saqlume tells the session once: by a note
  while it works, by words typed into its console once its turn is over. The
  same goes for any command that holds a place in a project's queue that long
  with others behind it. saqlume stops nothing and does not call you.
- **Runs for when you're away.** A routine with **Only when you're away from
  the Mac** ticked waits until you leave: the screen is locked, the lid is
  closed with no external display, or there has been no input for the Mac's own
  idle time. Its heavy steps that run through `saqlume-run` wait behind every
  other run and give their place to them. What it does when you come back is
  yours to choose in **Settings**, and for one routine in its own settings:
  lower its priority, which it does until you choose, go on, pause or ask you.
  `saqlume-run --class idle` puts any run in this class.
- **Pausing a run.** An idle run and a routine's command can be paused from the
  **Runs** block, and a task's run from its tab: its processes are frozen, its
  place goes to the next run, and **Go on** takes it up where it stood. Instead
  of being stopped, a run meant for your absence is paused on battery and when
  the Mac is hot, and an idle run when another run needs its place. A daemon
  that lives apart from the run, such as Gradle's or Kotlin's, is not frozen
  and finishes the build it began.
- **The whole turn in the Conversation.** A text the agent wrote before calling
  a tool no longer disappears: it stands in the Conversation in quiet ink, with
  its time. The turn's last text is white, and so is the one right before it
  when that one is longer: an answer written before a last call no longer hides
  behind a short closing line.
- **A log of what you do in the window.** Buttons, menu items, keys, switches
  of tab and session, drags and sent prompts go into a file on this Mac,
  `~/Library/Application Support/Saqlume/actions/actions.jsonl`: when, what,
  where and over which session, task or kind of file. You or a session can look
  up there what came before a bug, and whether a message was typed or pressed.
  What you type, the contents of files, conversations and the clipboard, and
  names never go there; only a press on a session's suggestion keeps its text
  and the session's name. The log takes 5 MB at most. **Help → Save Log…**
  takes it without those texts and names, and **Settings → Action log** turns
  it off.
- **How long a send from a Conversation waits.** A prompt, a picker's answer or
  a decision on an offer sent from a Conversation waits before it goes, and Esc
  takes it back meanwhile, the first Esc in the open offers too, before it
  folds them. **Settings → Conversation** chooses how long: **At once**, 1, 2
  or 3 seconds, 3 until you choose. At once sends with nothing to take back,
  but for a prompt sent while you compact the session, which still waits for
  the compaction to end.
- **Routines.** A routine is work on a schedule that never closes by itself: a
  look at the mail for new issues every half hour, the models run at night. The
  **+** of the new **Routines** block makes one under its key, filled from its
  title: `@check-mail` is its address and names its folder,
  `.saqlume/routines/check-mail/`. It runs every so many minutes, hours or
  days, at a time of day on the days of the week you mark, once a month on the
  day you pick, the last day of a month that lacks it, or once, on the date and
  at the time you pick, and runs a command, an agent's session, or a command
  and then a session with what the command found, stopped past its limit, 2
  hours unless you pick another; a Codex turn is interrupted with its
  subagents, the window open or not, and its conversation stays. The block puts
  each routine's key first on its rule's line, with its next and last run and a
  pill such as **RUNNING**, **WAITING FOR YOU** or **OVERDUE**, and folds the
  closed ones under **Closed · N**; a routine's tab holds **Run now**,
  **Pause**, **Resume** and **Close**, and **Runs** with each run's report and
  log. A closed routine goes into the routines' own archive. A routine of one
  run that found nothing is done and goes there, one that found something or
  failed waits for you, and **New time** gives it another run. saqlume's helper
  keeps the schedule, so commands run while the window is closed, and runs
  missed while the Mac slept make one **missed** line and one run that catches
  up. A command a session set waits for your **Allow**. A session with no login
  picked for its routine starts under the one the project's sessions use, or,
  when they use different ones, the one you last started Claude Code with
  there; one that cannot sign in fails its run, which says so. A run that found
  something, met its condition or failed says so in a banner. A session ends a
  run with `finish_run` and asks for one with `run_routine`; the tasks its runs
  add name the routine by its key, and `@check-mail` in a feed or a
  conversation is a link to its tab. A command gets `SAQLUME_ROUTINE_KEY` and
  is started by `saqlume-run-routine <key>`. A routine that repeats wears two
  arrows in a circle, one of one run an alarm clock. What a build before wrote,
  when routines were periodic tasks with a number among the tasks', goes on
  working: as it starts, the helper renames `periodic.md` to `routine.md` and
  moves each routine apart from the tasks in one commit of the tracker, a run
  going on goes on, a command gets its variables under the old names too,
  `saqlume-run-periodic` stays beside `saqlume-run-routine`, and the window
  moves the tabs and drafts of a routine to its key.
- **The session's model as the session names it.** A session's card shows the
  model its hooks last named, marked reported: Claude Code 2.1.345 and later
  names it on its tool calls and the end of a turn, codex on nearly every
  event. A model switched with `/model` shows from the next such hook, by its
  whole name, where the card used to keep the command line's or the setting's.
  A subagent's model is not the session's. Until a hook names one — a session
  that has not used a tool yet, or after the helper restarts — the card says
  the command line's or the setting's, as before.

- **A file's changes.** A click on a file in the **Changes** block opens it in
  a tab as its changes since the last commit: the whole file, the lines added
  on green and those removed on red among them, with **+** and **-** by the
  line numbers. **Changes** joins the switch at the right of the tabs for any
  file whose text is not the commit's, a code file's too, and the tab keeps it
  over a restart. A file renamed in the index is compared with its old name.
  A right-click on a file in the block opens it in a tab, in the code editor
  or in the Finder.

- **Pictures in the Conversation's prompt.** ⌘V and **Edit → Paste** in the
  prompt at the foot of the Conversation paste a picture — a screenshot, or
  pictures copied in the Finder — and pictures dropped from the Finder go in
  too. Each waits over the words as a thumbnail with its ×, as in a task's
  comment, and goes to Claude Code or codex as a picture before the words. A
  picture alone is a prompt too. The pictures stay with the prompt's draft
  over a restart and come back with a prompt the session did not take.

- **A project's page.** The first row of a project's section in Agents,
  **Project**, shows the project's page in the centre: its name, its folder and
  **New session**. The right panel follows the project while the page is shown,
  the tracker, Git and the files, even with no session in it. A section is a
  project's when you pinned its folder, or when a session works there and the
  folder is the main checkout of a repository or keeps a tracker; the row wears
  GitHub's or GitLab's mark when the repository is there, and in a pinned
  section with no session it stands where **New session** stood. Files opened
  on the page stand in tabs beside it, the page's first tab closes it,
  Control-Tab goes through it, and the page comes back after a restart.
- **Make it a section.** The card of a lone session under the heading of
  another folder has a pin, **Make it a section**: it pins the folder of the
  session's project, and the session moves into a section of its own.
- **A session asks you, and what waits for your decision stands together.**
  When a choice is yours, a session asks with `ask_owner`: the question stands
  in the task's conversation with the session's own answers, the one it
  recommends with a ★, and a field for an answer of your own. Until you answer,
  the session does not go on to the next stage and the stage is not accepted; a
  question marked **no need to answer** holds nothing and goes when you accept
  the stage. Answer in words in the session's console, and it closes the
  question quoting you. The pill of a task, **TO DECIDE · N**, counts its
  findings and its questions, and the stage handed over beside them. Where the
  next stage is optional, **Accept and skip “Plan”** stands beside **Accept**.
- **What waits for your decision, in one list at the foot of the
  Conversation.** The questions, the findings and the stage to accept of the
  tasks a session holds, and of every task of the epic it leads, stand under
  its Conversation's prompt: **▸ To decide · 3**, in the colour that calls you.
  A click opens them over that line, a tab for each, with its title, its task,
  its text and the feed's buttons. The list is as tall as its longest tab and
  no taller than a third of the Conversation, so the prompt does not move as
  you go over the tabs. A decided one leaves, the next one shows, and the task
  made of a finding does not open; decided in the task itself or in another
  Conversation, it leaves too. Each session keeps its list open or folded, and
  the tab shown, over a restart. While Claude Code's picker stands, the list
  stays folded under it. After a click in it, ← and → go over the tabs, ↑ and ↓
  over the buttons and into the field of your own answer, Enter presses one,
  and Esc folds the list and gives the keys back.
- **Answering a question of permission in the Conversation.** While a
  Claude Code session waits for your permission to run a command, touch a
  file or go to the web, the answers stand under its question as in the
  terminal: **1. Yes**, **2. Yes, and don't ask again: rtk git \***, **3. No**.
  A click answers, and the one you chose is marked with ✓. The answers are
  Claude Code's own suggestions: the window sends back only the number of the
  one you clicked. When the terminal answers first, the answers go; a click
  that comes after it is told the question was answered in the terminal. If
  the answer did not get there, the answers take a click again. A question
  not shown whole — a command cut or with a secret masked, a call with more
  than its line shows, such as a command to run out of the sandbox — and one
  of Codex, of an MCP tool or of a subagent, is still answered in the
  console. So is an edit of a file that gives the session new powers or runs
  code on its own, whose diff only the terminal shows: an agent's settings,
  hooks, skills and MCP servers (`.claude`, `.codex`, `.gemini`,
  `.claude.json`, `.mcp.json`), git's folder and config, a shell's profile,
  `~/Library/LaunchAgents` and `.ssh`. The helper brings Claude Code's hooks up to date itself when the
  new version starts.

- **The tasks a session finished, in its Conversation.** At the foot of the
  tasks over a session's Conversation, under **Done**, stand those it held when
  they closed: all of them, however long ago, the first done at the top. The
  section is open until you fold it. When nothing else is over the
  Conversation, they stand there with no **Done** above them, always open. The
  done tasks of an epic shown are under the epic's own **Done**. A task the
  session let go of and another closed is not among them, nor is one dropped.
  When there are many, they take half of the Conversation's height at most and
  scroll there. A file the Conversation names by its name alone is now found in
  the folders of the tasks the session let go of, closed by another or not, and
  of those it closed too, after the tasks it holds now; the menu to choose
  among several offers them all. The tracker remembers who held a task when it
  closed, who held it before and in what order a session's tasks closed, the
  archive too, and after `/clear` the session's new id takes them over in every
  tracker the app has open.

- **Limits of a stage.** A stage of the tracker's workflow may limit its
  rounds and its time (`rounds: 3`, `limit: 2h`; the standard Review has
  both), and the app keeps the count, not the session. A round past the limit
  is refused and the task waits for you; when the time runs out, the session
  finishes what it does and the task waits for you while it works, with a
  notification. **Stop** and **Continue ▾** (one more round, half an hour
  more, or anew) answer the stop, a session may call you itself, and the
  counts show beside the current stage and on the task's card.

- **How full a Claude session's context is.** The session's line in the status
  bar now ends with its context, `context 41%`: the share of the window before
  Claude Code compacts it, as `/context` counts it (of the whole window with
  auto-compact off), grey below 75%, orange from 75% and red from 90%, as the
  limits are. Hover it for a card with the tokens of the whole window,
  `123K of 1M tokens`, and about where Claude Code compacts, worked out from
  the percent, `compacts at 400K`. It comes from the same status line command
  as the limits, for every Claude Code session from its first answer, a key
  login's too; after `/compact` it goes until the next answer. The last number
  outlives a restart of the helper, so an idle session keeps showing it. The
  bar's right-click menu now stands in three groups, **Session**, **Account**
  and **Machine**.

- **Findings offered to you instead of a backlog nobody reads.** A finding
  beyond the task an agent holds no longer goes off into a file for later: the
  agent offers it to you with `offer_task`, and it stands in the task's
  conversation with **Make a task**, **Fix it here** and **Drop** under it, the
  task's row and card saying **TO DECIDE · N** while some wait. The task does
  not close until you decide each, whichever way it closes: the agent's `done`,
  your **Accept**, **Done** or **Dropped**, or its epic closing; the window
  lists the findings left at that moment so you decide them there. An agent
  adds a task put off for later, or one in another project, only quoting your
  words to it. The standard workflow says the same: a finding is fixed in its
  task or rejected as not confirmed, never kept as a known limit. The agent may
  name the decision it recommends: that button wears a ★, under the offer and
  in the dialog alike, and hovering it shows the agent's reason. In a narrow
  conversation the buttons wrap onto the next line instead of running past its
  edge.

- **A turn an API error ended.** When Claude Code's turn breaks off on an
  error — the connection lost mid-response, a usage limit, a sign-in, a
  refused request — its row waits for you at once instead of working on for
  ten minutes: a red calling robot with crossed-out eyes until you see it, a
  red waiting one after. Its card and console line say which of the four it
  was, and the banner says **turn broke off: usage limit** and the like. The
  conversation shows the error itself, in red, as Claude Code wrote it.
  Saqlume now also asks Claude Code for its own **Interrupt**. Both are new
  hooks, and the first start of this version writes them beside the ones
  already installed. Needs Claude Code 2.1.337 or later.
- **A codex turn an error ended, in the Conversation.** When codex's turn
  breaks off on an error — a usage limit, a model at capacity, a request its
  policy refused — the Conversation shows the error in red, as codex wrote it,
  with **continue** and **try again** under it, as it does for Claude Code,
  and the row waits for you instead of working on for ten minutes. codex
  tells its hooks nothing of such a turn: Saqlume reads the error from the end
  of the turn in the thread's own file.
- **A session corrects a request.** A session can now replace the request of
  a tracker task or epic with `set_request`, when it says what you want wrongly
  or no longer, unless another live session holds it. The feed notes which
  session changed it and why, and shows only what changed: the words that went
  struck through, those that came in green.
- **How the work goes, on a project's page.** A project with a tracker shows
  under its folder how its work went over the last 7 or 30 days or all time,
  each number with the period before's under it: how many tasks passed review
  at the first round and how many rounds the rest took, the defects first and
  later rounds found, how the bar sorted the findings and which of its points
  caught nothing, what reached you at Trial and Acceptance and how much of it
  you accepted at the first handing, the offers you decided and how often as
  advised, and how long a usual task took and how much of it waited for you.
  A click on a number lists its tasks and findings. **Over time** draws the
  same as charts, with the changes marked on them: a new model of the
  reviewer, the judge or the author, a rule added to a stage, a point new to
  the bar; **Before and after** counts the numbers from a change.
  **Reviewers** sets the models side by side. Your words before returns and
  changes asked stand there too: **To a rule** writes a rule of the stage
  under **Owner's notes** in the project's workflow file, **Not needed** stops
  showing them, and each rule shows the returns after it, with **Remove**. A
  closed task whose feed the tracker's history no longer has is counted as
  unread from the archive.
- **The result of a round of review.** Sessions hand what a round of review
  found with `post_review`: the models of the reviewer, the judge and the
  author, the points of the bar, and each finding with its verdict, point and
  what was done with it. The task's feed shows it as «Review, round 2 (codex):
  4 defects, 1 not a defect», the findings under it. A stage marked
  `findings`, as the standard Review now is, counts a round by its result: the
  round stays open until the result comes, the task does not leave the stage
  forward before it, and a step forgotten or a round begun before the stage is
  counted all the same. When you ask for a change at a gate, the session takes
  the work back with `rework`, and it counts as a change asked rather than a
  second handing.
- **A task waiting on others.** A tracker task that cannot go on until other
  tasks close waits on them: **WAITS #10** on its pill, a link to #10, its
  stage kept and a bar of the stages it has gone through, held by nobody. You
  set it with **Waits on…** in its card; a session sets the task it works on,
  one on review only on your word, and an epic's lead an open task of the epic.
  The last of them closed, the task opens by itself on its stage: the epic's
  lead hears of it, or it shows as **MAY GO ON** in In Progress. **Lift the
  wait** opens it sooner.
- **A task's page.** A click on a task, an epic or a release in any of the
  tracker's blocks opens it at its one place in the centre: on the page of the
  session in the window that holds or leads it, on its epic's page for a task
  of an epic, or on a page of its own, with the files opened from it beside
  it. A session that takes the item takes its page along, files and all, and
  the centre goes with it; when the session lets it go, its tab leaves the
  session's page, and if you were on it, the centre takes you to the item's
  own place. A task moved into another epic moves to that epic's page. The
  rows of the items the centre is at wear the blue frame a session's row
  wears among the agents, and the window remembers the page over a restart.
- **Deferred and Archive blocks.** The tracker's tab shows its deferred and
  its closed tasks in blocks of their own, after **Releases**, **In
  Progress** and **Backlog**; the + of the Deferred makes a deferred task.
- **The tasks a session holds head its Conversation.** At the top of the
  Conversation each tracker task, epic or release the session holds has a line
  of its own in violet: the sign of its state (`!` while it waits for you, none
  while it is worked on), its number and title, and on the right its state and
  stage, as `in progress · Build`. A click opens its tab.
- **Your Claude limits in the status bar.** The first items on the right of the
  status bar show how much of your Claude subscription's five-hour and weekly
  limits each of your Claude logins has used, as `c1 5h 32% · 7d 57%`, the
  login's name after Claude's sign, grey below 75%, orange from 75% and red
  from 90%, whichever session the centre shows. A login's numbers that have not
  changed for over an hour are faded, and over a day they are gone; where the
  bar is short of room, the last logins give way whole. Hover one for when each
  limit resets, and right-click the bar to hide them. Claude Code gives the
  limits out only to the command of its status line, so saqlume puts its own
  command into the `statusLine` of `~/.claude/settings.json` and runs your line
  inside it: your line gets the same input and prints what it printed before,
  and **Remove** gives it back as it stood. saqlume reads only the session's
  id, the two limits and how full the context is. After the update, Claude
  Code's hooks ask for **Repair** once to put the command in. An earlier
  version of saqlume does not know this command, and its own **Remove** does
  not give your line back: before going back to one, remove Claude Code's hooks
  in **Settings → Agent hooks**.
- **One palette, a colour for every block, and a second row of colours.** The
  palette is one strip of one size in a section's card in **Agents**, in the
  menus of the Conversation's and a terminal's handles, and in a block's card;
  with nothing picked, the colour worn by default is ringed. Every block
  besides **Agents** can wear a colour of the palette, grey until you pick
  one, or with the robot the colour of the section the session in the centre
  stands in. **Charts**, **Alerts** and **Processes** can follow the machine
  instead: with the triangle under the robot, the block turns red while
  a critical incident is open, orange while a warning incident is, and grey
  while none is or the machine is not watched; a hook waiting for you leaves
  it as it is. Under the twelve colours a second row holds the same twelve
  muted. The Conversation's handle says **Tasks** over the tasks' colours,
  where it said **Tasks and Now**.
- **Stages in the tracker.** A tracker's task and epic go through the stages of
  a workflow: the standard one takes a task through requirements, design, plan,
  build, trial, review, verify and acceptance, the full checks last, and an
  epic through its plan, work and summary. The session on a task moves along
  them with the new `set_stage` tool and is told at each stage what to do
  there; a stage marked optional may be skipped with a reason, but a session
  working with you skips no gate: it enters it, proposes the skip or the
  options there and waits. At a gate, a session working with you hands the work
  over and waits for **Accept** or **Return ▾** in the task's card or tab; one
  working on its own passes the gates in between, and the last waits for you in
  either mode. A session closes a task only on its last stage and after your
  word, and when you close, drop or return a task, its session hears what the
  workflow says to do then. A task's status in the panel shows its stage after
  a dot, and its tab the row of its stages. **Tracker workflow** in Settings
  makes your own copy of the standard to edit, and **Project workflow…** in the
  ⋯ of In progress makes a copy for one project inside its `.saqlume/tracker/`;
  a file that does not read is set aside with the line that is wrong, and a
  newer standard is offered, never put in its place unasked. Tasks made before
  keep the old rules until a session moves them onto a stage.
- **Releases in the tracker.** With the standard workflow, a task that is done
  goes into the next release, which the tracker block shows above the epics
  with its count of tasks and its stage. A release goes through stages of its
  own, from changes and its version to acceptance and publishing, led by a
  session that ▶ on it starts, as on an epic, with the new `take_release` and
  `set_release` tools; once the lead starts, the release gathers no more tasks,
  and the next task done makes a new one. Before publishing, **Accept** lists
  the release's tasks and holds in either mode: a task moved in or out
  afterwards takes the acceptance back, and a task not done holds the release,
  with **Move the unfinished to the next** in its card. Closed, a release goes
  into the archive with the list of what it shipped. **Release ▾** in a task's
  card and tab moves the task into another open release, into a new one or out
  of any, a release's tab does the same for its tasks, and **Found in release
  ▾** says which shipped version a bug was found in. An open release with no
  task is deleted from its card, and its tab takes its name. `{releases: none}`
  in the workflow turns releases off and leaves the open ones as they are until
  they are on again. A build of saqlume from before releases cannot read the
  archive index once a release is closed: it puts back the index as it was
  before that release, and the release and every task archived after it drop
  out of the index, their folders kept only in the tracker's history.
- **A session waiting for a phone hears of it at once.** When a phone is
  handed to the next in its queue, the window types the note into that
  session's console: the phone is the session's for ten minutes, and a session
  that had ended its turn used to hear of it only with its next command, often
  after the ten minutes. A job or subagents still going under the ended turn
  do not hold the note back, and a Claude Code session with no console in the
  window gets one opened out of sight. While the session is at work, asks you
  something or has your draft in its prompt, the note waits, and goes in once
  that is over, if the phone is still held for the session. A window that was
  restarted meanwhile types it too. The note comes once: typed into the
  console, it is no longer handed over with the next command too, and a
  subagent's command no longer takes it from the session. The same holds for
  the note of **Take now** and of a hand-over the window types into the
  session holding the phone.
- **Code in colour.** A fenced code block in markdown is drawn in colours by
  its language, the one its fence names (```` ```dart ````), in the colours
  Claude Code's answers have in the console: keywords blue, strings red,
  numbers and comments green, types, keys and attributes cyan, functions
  yellow, annotations grey, the rest the colour of the text. It works in a
  markdown file's tab in both looks, in a session's Conversation, your own
  messages among them, and in a task's feed. The grammars are Prism's, for some
  forty languages, and Saqlume's own for two Prism lacks: Dafny
  (```` ```dafny ````, `.dfy`) and TLA+ (```` ```tla ````, `.tla`), a PlusCal
  algorithm in its comment drawn as PlusCal (```` ```pluscal ```` on its own),
  and a `.cfg` beside a `.tla` as TLC's model configuration; a block of a
  language it does not know, or longer than 64 KiB, keeps code's one colour.
- **TLA+ in its symbols.** A `.tla` file's tab and a ```` ```tla ```` block
  read as text draw the operators as the symbols they stand for: `/\` as ∧,
  `\/` as ∨, `\in` as ∈, `==` as ≜, `\A` as ∀, `<<` as ⟨ and some seventy
  more, each in the middle of the operator's own cells, so columns lined up
  in the file stay lined up. Comments and strings stay as written, and so
  does the text: a selection, a find and Cmd-C take the operators. The
  tab's switch, Symbols or Source, shows the file as written. A TLC `.cfg`
  beside it draws its substitution `N <- Def` as ← too.
- **Code files open in a tab.** A Command-click on a code file (`.dart`,
  `.swift`, `.py`, `.ts`, `.json`, `.yaml`, a `Dockerfile` and some forty
  languages more) opens it in a tab beside the session's console, read only
  and in the same colours, at the line the link names. Its lines are
  numbered in a quiet column on the left and not wrapped: a wide file
  scrolls sideways as one, under its numbers. Lines of code, a file's or
  a code block's, are selected and copied without the indent they have in
  common, their own indents within kept: a first line taken from its
  first character keeps what it is deeper than the lines after it. The
  colours come a moment
  after the text, cut away from the window; a file over 1 MiB, or one that
  takes longer than two seconds, stays in one colour. **Open in Code
  Editor** of the right button's menu still opens it there.
- **Line numbers in a markdown file's source.** A markdown file's tab in the
  **Source** look numbers its lines in a quiet column on the left, as a code
  file's tab does. A line too long for the tab wraps with no number on the
  lines it wraps into, so the numbers are the file's own, as in an editor and
  in a link like `notes.md:12`. The **Text** look has none.
- **Copy Path.** The right button's menu on a file or folder named in a
  console or a markdown view, and on a file's tab, has **Copy Path**: the
  whole path, to paste elsewhere. **Copy Relative Path** next to it copies
  the path from the project's folder, the git checkout the file lies in;
  in a worktree inside the project, from the main checkout. A tab's tooltip
  writes the home folder `~`.
- **Pinned sections.** The pin in the card of a section of the **Agents**
  block keeps it with one session in it or none. A pinned section with no
  session shows a **New session** row that opens the folder picker there.
- **A project's folder asks no folder.** **New session** from a section, a
  folder's heading or a recent folder of **File → New Session in Folder** whose
  folder is a project's goes straight to the new session's dialog. A project's
  folder is one with a checkout (`.git`, a worktree's too), a `.saqlume`, or a
  build file (`pubspec.yaml`, `package.json`, `Cargo.toml` and the like). For
  any other folder the picker opens there as before.
- **Task tracker.** A project can keep its tasks in a `.saqlume/tracker/`
  folder: a task is a folder with a `task.md` that holds the request and a
  conversation with pasted pictures, an epic holds tasks. A task is a feature,
  a bug or tech debt, its sign before its number in sky, red or orange. The
  **Tracker** tab shows the tracker of a project that has one, a task opens in
  its own tab, and **Start a tracker** or **Move to a tracker** makes one, from
  the open tasks of the project's task file if there is one. The project's own
  git does not see the folder. Agents read it with the `describe_tracker` tool.
- **Find with ⌘F.** In a markdown file's tab and in a session's History, ⌘F
  opens a find bar: every match is marked, and the one shown is brought into
  sight. Return and ⌘G go to the next match, Shift-Return and ⇧⌘G to the one
  before, and Esc closes the bar, the match left selected. The text is
  searched as it reads, its marks left out, and case does not matter. ⌘F
  in an agent's console finds in its History, opening it with all the
  entries where it is closed.
- **Pictures open in a tab.** A Command-click on a PNG, JPEG, GIF, WebP or BMP
  path opens the picture in a tab beside the session's console, as a markdown
  file opens, and **Open in Tab** of the right button's menu offers it too.
  It is shown whole, at its own size when it fits; pinch or ⌘+ and ⌘− zoom
  it, ⌘0 shows it at its actual size and ⌘9 fits it again, as in Preview,
  a drag moves it, and a checkerboard shows what is transparent. The line
  under it gives these keys, the zoom (100% being its actual size) and its
  size in pixels. A picture overwritten under the same name is shown
  anew. **Open in Code Editor** still hands it to the Mac's own viewer.
- **Text files open in a tab.** A Command-click on a `.txt` or `.log` path
  opens it in a tab beside the session's console, as a markdown file opens,
  read only: its lines as written, a long one wrapped, no mark read in them.
  ⌘F finds in it, and the tab follows the file as it is written.
  **Open in Code Editor** of the right button's menu still opens it there.
- **Commands you run with `!` stand in History.** A command you run with `!` in
  a Claude Code or Codex session stands in its History as you typed it, behind
  a `!` where a prompt has its `❯`, at the point where you ran it, without its
  output: Claude Code's at once, Codex's within five seconds.
- **A picker's question stays in the Conversation.** Once you answer
  a Claude Code picker, each of its questions stands in the Conversation
  behind a `?`, its header in bold and its options as a list, with your
  answer to it right under it. The **Prompts** filter shows the questions
  too, without their options; the **Goals** filter and the map leave them
  out.
- **A helper that stops answering leaves a sample of its threads.** When it
  stands still for twenty seconds, the helper samples itself into
  `~/Library/Application Support/Saqlume/stalls/`, the five newest kept, and
  says so in the system log, so that what held it can be found.
- **Why two numbers of one machine differ.** Under the pointer, the number by
  the panel's **Processor** and **Memory** charts says that it is an average and
  over how long, and the one on the Overview's tiles that it is the last
  reading.
- **The saved log has the errors of the Mac's side.** A helper that would not
  register, a picture that could not be written, a window with no engine:
  **Help → Save Log…** puts them into the file beside the window's own errors.
  A line has what failed and the system's error number, never the system's
  words, which name files and folders.

### Changed

- **A full test run is no longer an incident.** **Repeated processes** opens at
  more than 60 processes of one name in an agent's tree, where it opened at 20,
  and ends at 30: a run of all tests, or a session with many worktrees, was
  reported as a crowd. **Low** opens at 80 and **High** at 20, and numbers you
  set yourself stay. Its description says what it counts: different scripts of
  one shell count together.
- **Closing a task or a session takes you back.** Close the tab of a task, an
  epic, a release or a routine, and the window shows what was on the screen
  before it, by the order of Control-Tab: the Conversation its link was in,
  another task, a file. It showed the tab on the left, and a task opened from a
  Conversation left you on its project's page. A session you delete or end goes
  back the same way, where it left you on the page of its project.
- **A task no session holds opens on its project's page.** A task, an epic or a
  release that no session in the window has taken opens in a tab there, and the
  **Project** row lights up in the **Agents** block, so you see which project
  it is of. It had a page of its own, with nothing lit on the left. Taken, it
  goes to its session, and let go, it comes back. The tabs you had open on such
  pages are on the pages of their projects after the update.
- **What went up stays in sight in the Conversation.** The goal, the step, your
  prompts and the agent's answers that go up past the top of the page stay in a
  header over it, in the order they came, so you see what the part on the
  screen belongs to: up to one goal, one step, two prompts and two answers, a
  line each, the lines of a prompt joined with ` / `. A prompt after an answer
  starts it anew under the goal. A click on a line brings its entry into sight.
  It takes the place of the summary, which stood there always and spoke of the
  Conversation's end alone; the tasks the session holds stay above. saqlume no
  longer keeps your messages and the agent's answers a second time for the
  summary, in `summaries.json`.

- **With no tracker the Tracker tab holds no blocks, and with no routine either
  the Routines tab holds none.** The Tracker says that the project has no
  tracker and has the button that starts one, Routines has the button of a new
  routine, and no block can be moved there. A block you moved there from
  another tab shows on its own tab in such a project, and is back where you put
  it where there is a tracker.
- **Outside git the Source Control tab holds no blocks.** It says that the
  project has no repository and has the button that starts one, `git init` with
  no commit, and no block can be moved there. A block you moved there from
  another tab shows on its own tab in such a project. The blocks come by
  themselves once there is a repository, whoever made it, and go when it is
  gone.
- **Files keep a tab each and go past the edge.** The files no longer go into
  one tab, **Files N**, where they do not fit: the tasks and the files stand in
  one strip that scrolls sideways, with a trackpad or the mouse wheel. The tab
  shown scrolls into sight by itself and stays there as the window narrows,
  and closing another leaves the strip where it is, so several can be closed
  in a row. A file's name is cut only where its tab is wider than the strip. A
  tab carried to the edge turns the strip and stays where you let it go.
- **A task a session takes opens no tab.** The tabs over a session's console
  were filled by themselves, one for each task, epic and release the session
  took. Now you open the ones you want: by a click in the panel or over the
  Conversation, or by a link such as `#13`. What is open stays open: the task
  you are looking at as a session takes it, and a tab that goes with its task
  from one session to another. The tabs opened by themselves before the update
  stay until you close them.
- **The top of the Conversation is the In progress tab of the session.** What a
  session holds stands over its Conversation as in the project's **In
  progress** tab: its tasks and epics by number, an epic with every task of it,
  whichever session holds it, and what the session has done at the foot.
  **Pending** and **Done** inside an epic are folded there until you click
  them, and what you unfold is kept for the session. The button of the views is
  in the bar of tabs, as over **In progress**, no longer on the first epic's
  band.
- **A routine's plate says what its run does.** Over the Conversation of the
  session doing a routine's run, the routine's plate has the pill of its row in
  the panel, **RUNNING**, **WAITING FOR YOU** or **RUN PAUSED** say, in all
  three views. Until now it had its key and title alone.
- **A click anywhere on a plate opens its task.** Over a session's
  Conversation a click anywhere on a task's plate or on the band of an epic or
  a release opens its tab, not one on the number and title alone, and so does
  a click anywhere on an epic's band over its task's tab. The sign of the kind
  no longer turns the kind there: it opens the task too, and the kind is turned
  on its card and in its tab. In a project's **In progress** tab a click opens
  the task itself, not its session's Conversation first.
- **A suggested command goes on its own.** In a session's Conversation, while a
  command (`/…` or `!…`) stands in the prompt or is on its way, the other
  suggestions take no click, and while the prompt holds anything else, the
  commands take none: sent together, the phrases became part of the command.
  The ones that take no click are fainter than those you chose. One you put
  into the prompt and wiped unsent has its colour back, and a command sent
  leaves the other suggestions live.
- **An epic's tasks in three sections.** Under an epic in the panel stand **In
  progress**, **Pending** and **Done** in place of open, deferred and closed.
  All three are folded at first, and saqlume remembers what you unfold. A task
  that waits for you stands in **In progress**, one put off is the last in
  **Pending**. A search, a tag or the person of In Progress shows the tasks it
  finds in a folded section too.
- **No state said twice.** A task or an epic in the panel no longer wears the
  state the heading over it says already: **OPEN** in the Backlog, **IN
  PROGRESS** in In Progress, **DEFERRED** in Deferred. A state the heading does
  not say, such as **WAITS** or **RETURNED**, stays.
- **A task's state is plain to see in the panel.** The states of tasks, epics
  and releases, **IN PROGRESS** and the rest, are filled with their colour in
  the panel's rows and on their cards, as in the task's tab. So are a routine's
  state and **TO DECIDE**, in the panel and in the tab. The pale tint they had
  was lost on a block of the same colour.
- **Compact keeps a task to one line.** In the **Compact** view of a session's
  tasks over its Conversation, and of an epic's in its tab, a long title is cut
  with an ellipsis, and the stages and the word of a review going stand at the
  right of the same line, not under it. Hover what is cut to read the whole of
  it.
- **A busy device's answer names the others.** A session that finds its
  simulator, emulator or phone taken is told which others of the same kind run,
  which are free, and who has the rest. One that takes a second device is
  reminded of the first and asked to give it back if nothing runs on it, and
  one that names a shut down simulator or emulator is told to start it, not
  that there is no such phone. Sessions are also told to create no simulator or
  emulator without your word.
- **Wide tables keep their words whole.** In the Conversation, a task's feed
  and Markdown files a table's columns no longer shrink to scraps of words, in
  any language: a path or a name made of parts is cut after its signs when room
  runs short, and a table still too wide scrolls sideways under the trackpad,
  level with your fingers and coasting after them, one axis a gesture. A thin
  strip under it says how much of it you see and where, and a new entry no
  longer takes it back to its start.
- **A task's feed is its history.** What you tell a session in its console no
  longer stands in the feeds of its tasks and epic: the session writes a short
  entry where your words changed something, and is reminded once if it did not.
  Your words are kept beside the task as you said them, **Your words** in the
  tab's bar shows them, and they accept a gate as before. While a live session
  works on the task, the comment field writes to that session and says so; what
  you sent leaves the feed when the session answers it there, and a message you
  change is told to it again. Feeds written before stay as they are.
- **A task's feed folds its service entries.** A session taking the task,
  going on to a stage or putting a file no longer fills the feed: one row for
  each stage says how many such entries there are, and a press opens them at
  their places. What you decided and what the sessions reported stay in sight,
  and so do the pictures and the HTML pages they put there.
  A question you answered shows the question and your answer, and a round of
  review its count with how grave the defects are; a press opens the rest. It
  is so in the feeds written before too.

- **One Esc brings back everything still waiting in a Conversation.**
  Decide an offer and the next tab opens immediately. Answer a picker and
  its card disappears. Each pending decision, picker answer and prompt
  counts down **3, 2, 1** right under it in the conversation over the delay
  you chose, beside a reminder that Esc takes it back. Esc restores the tabs, the marked answers and the prompts in send order.
- **A long markdown file shows at once in its Text look.** Its first lines
  show as the tab opens and the rest is laid out below them as you read, as
  in the Source look, where before the window stood still until the whole
  file was laid out. A file from 256 KiB is read away from the window, and a
  tab shown again takes it as it was read. Right after the file opens, the
  scrollbar's thumb dragged to the bottom stops at the part laid out so far
  and moves up as the rest comes in; **End** goes to the file's end.

- **Conversations are always kept on disk.** A session's conversation is in
  `conversations/` from its first message and outlives a restart of the
  helper. The Conversation no longer asks where to keep it on its first open,
  the **Conversations** card is gone from Settings, and its switch from the
  Conversation's menu.
- **No scrollbar in the panel's blocks.** The rows of a block scroll with the
  wheel and the trackpad as before, but no thumb shows over them, in the long
  blocks too: the row cut at the edge says there are more. A view inside a
  block's rows keeps its own.
- **Jump to bottom waits for words below.** In History and in a task's feed
  the button no longer shows while only the blank lines at the bottom are
  out of sight: the agent's state, or the feed's actions, in sight is the
  bottom.
- **The panel's blocks wear the colours of Agents.** The heading's band and
  the ground of every block, on either side and on every tab, are those of a
  section of Agents in the same colour, in the dark theme and the light one;
  they were paler before.
- **Your words accept a gate by its name.** A bare "accept" accepts nothing
  now: a line of your words ends with "accept" and the gate's name beside it,
  "accept design" or «проектирование принимаю», and on a task's last stage
  "accept task". A gate of your own workflow may mark the form its name takes
  in these words, `accept: ручную проверку`. The quiet line under **Accept**
  says the phrase, on the last stage too, and a session asking you to look
  gives it to you word for word, the task's number first. When your words speak
  of accepting and do not count, the feed offers **Accept “Design”** right
  under them, which does what **Accept** does. A session's suggestion that
  would not count, with no number or a bare word, is refused before it reaches
  the buttons under its console.
- **A task's tab draws its heading as the Conversation does.** The heading of a
  task's tab is no longer lines of text on the console's grid: the task is a
  plate of its block's colour, its number and title in the window's font, its
  stages as pills, and a task of an epic stands under its epic's band, a click
  on which opens the epic. An epic and a release are a section of their own.
  The properties go into one bar of signs: the folder, the tags, the kind, the
  epic, the release, **Found in** and the mode, as a person and a robot, with
  the card's buttons at the right; the value and **click to choose** are in a
  sign's tip, and the menus are those of before. What a task waits on stands as
  small plates with their important fields, a click on one opening its task. An
  epic has two tabs under its heading: **Tasks**, its tasks as **In Progress**
  of the project's page shows them, with the same view and folds, and
  **Conversation**, its feed, where an epic that waits for you opens. An
  archived task only shows its bar, with no menus.
- **Every offer is judged before it reaches you.** A session that finds
  something beyond its task first gives it to a fresh agent, which decides by
  the project's bar whether it is a defect, and offers it only if that judge
  says to. What the judge found stands in yellow over the session's words, in
  the task and in the list under the Conversation, and the ★ on the button the
  judge recommends is yellow too. A task you make of the offer opens with the
  judge's words. The tracker refuses an offer that comes without them, and the
  standard workflow (version 18) says so for every stage. Offers made before
  stay as they were. A session's questions are judged too (version 22): the
  judge's words stand in yellow over the question and its ★ is yellow, a
  question with no verdict is refused, and a session proposes to skip a stage
  by such a question. Only whether to show the change is asked unjudged, in
  the tracker's own words.
- **The fix of a grave defect is checked by a round of review.** A task could
  leave Review with a critical or important defect of its last round fixed and
  nobody having looked at the fix. Now a stage marked `findings` lets it on, in
  either mode, only once a round after the fix comes out clean of such defects;
  a minor one is still closed by a test. With no round left the session calls
  you with a table of the rounds, and **Continue**, or "continue" in your
  words, gives one past the limit; if the stage's time ran out too, the first
  gives half an hour, the second the round. Only you let the task go with the
  fix unchecked, in the words that accept the stage ("#12 accept review"), said
  after the defect was found; leave to skip the stage counts only if given
  after it as well. The standard workflow (version 33) says the same.
- **An epic is cleaned up after once it is closed, as a task is.** The Summary
  of the standard workflow (version 31) told the lead to remove the worktrees,
  the branches and the temporary files before it closed the epic. Now, once you
  accept, the lead posts what came of it and closes the epic, and the answer
  says what to clean up; an epic you close yourself gets the same words. The
  lead still keeps its session until the epic is closed, and the window ends it
  only after the clean-up.
- **A design is reviewed before you see it, and you get a sheet.** In the
  standard workflow (version 17) a session gives its design to a fresh
  reviewer and the findings to a fresh judge by the project's bar, as at
  Review, and fixes the defects before the Design gate. What you get there
  is a sheet, not the design: what is yours to choose, with the judge's
  advice; what it decided without you; what cannot be undone later; and the
  steps before and after, failures included. In auto the session goes by the
  judge's advice and names those choices at acceptance. The sheet is an HTML
  page (version 43), one file with its pictures inside: its words can be
  selected and its tables read without zooming, and a ⌘-click on its name in
  the task's feed opens it. A project that wants a picture says so in its own
  workflow, and a full copy of an older standard asks for a picture until it is
  updated.
- **A redo asked for at Trial is done at Trial.** In the standard workflow
  (version 16) a session mends what the trial finds, and what you ask to redo,
  on the trial itself and shows it again; it goes back to Build only when the
  redo changes the approach. Build ends with the change working and its
  behaviour tested, and does not show it to you: what you look at gets its
  tests at the end of the trial, so the tests of a look you turned down are not
  written in vain. A session takes a task it has handed over back to work with
  `set_stage` to the gate it waits on, rather than stepping back; on the last
  stage, where the review and the checks are behind, a redo still goes back.
- **The prompt and the picker as Claude Code draws them.** The Conversation's
  prompt has no grey ground any more: it stands between two orange rules with
  `❯` at the left edge, and a long hint on a narrow window no longer leaves an
  empty line under one line of text. A task's comment field and **What needs
  doing** of a new task look the same, from one line up to eight; **Create**
  stands right under the lower rule. A picker's question stands between teal
  rules, the question after `?` in plain teal, its choices marked ○●
  or, where several may be chosen, with a square: filled in teal with a tick
  once chosen, a thin frame until then. The tab of a question wears the same
  square, filled once it has an answer. **Your own answer** is an item with
  a mark of its own (in a question of several choices it goes beside the
  choices marked, after them), and the
  item under `❯` lit as **Submit** is when it has the keys. The tab shown is
  filled; **Submit** lists «question: answer» over its button and sends
  with a question left unanswered too, or all of them, as Claude Code's own
  **Submit** does: those questions go without an answer. The keys go as in
  Claude Code: ↑/↓ move the pointer, Enter and Space choose, ←/→ and Tab,
  Shift-Tab go over the tabs (in your own answer ←/→ only while it is
  empty), Command-Enter sends. The draft keeps the tab shown and where the
  pointer stood.
- **Esc on a picker takes the question back.** Esc on a picker's card in the
  Conversation does what Esc in Claude Code's terminal does: the question
  goes, the turn stops and the session waits for your prompt. A menu open over
  the page closes first, and while an input method composes in your own
  answer, Esc is its own. If the helper does not answer, the card comes back
  as it was, with a red line at its foot.
- **A question sent without an answer says so in the Conversation.** Under a
  picker's question that went unanswered, where its answer would stand, the
  Conversation writes *no answer*, quiet and in italics, behind the answer's
  `❯`. A picker sent with no question answered now stays in the Conversation
  too, each of its questions with *no answer* under it; before, it left nothing
  there. A question taken back with Esc is not shown.
- **A picker's answer reads «question: answer; question: answer».** In the
  summary's prompt and on the Conversation's page, older answers too, in
  place of «question → answer / question → answer».
- **What a task's tab left unsent waits for you.** A comment with its pictures,
  files and cursor, a reply, an edit of a comment or of the request: none of
  them goes by itself any more, neither as you leave the tab nor at
  Command-Q. They wait on the disk, a closed tab's too, and come back with the
  tab after a restart of the window. Esc lets an edit or a reply go, and an
  edit gives back the comment put aside for it.
- **The tasks at the top of the Conversation, as the panel draws them.** The
  tasks, epics and releases a session holds stand in the colours of their
  blocks: an epic or a release is a section with its band, an epic's progress
  on it, and its tasks under it, each as a section inside another on the Agents
  panel: in the epic's colour a step on, its ground a step stronger, with a
  line of that colour round it; a task of a block of another colour keeps its
  own. Tasks of no epic stand under the sections, a plate each, as a section at
  the top. Their words lean toward the colour they stand on, as a row's in a
  section of the Agents panel, and so do the words of the tracker's rows on the
  panel: toward their block's colour, their epic's, or that of the block of
  releases. On the panel an epic or a release stands in its block as a section
  inside another on the Agents panel, on a ground of the block's colour a step
  stronger, no longer grey and with no line round it, and an epic's tasks are
  rows on that ground. So a line round a row of the tracker's blocks says one
  thing: it is open in front of you, or the session you are looking at holds
  it. An epic in that frame wears it round its whole section, and the task its
  session works at in it gets one of its own only on that task's tab. A row
  under the pointer, or whose card is open, is lit as a row of the Agents panel
  is: a faint ground over its own, no grey ground and line, so a task keeps its
  epic's colour. Each stage is a pill of its own: passed with a green tick,
  skipped with a red cross, the stage now solid, those ahead in a contour. The
  pill of a task's state on its plate is solid in the state's colour, so **IN
  PROGRESS** and **WAITS FOR YOU** read on any colour. Three views are there,
  each a tab with a sign at the right of the bar of tabs: **In full**,
  **Compact**, with the stages as small cells, and **In a line**, each task a
  short plate with its number, its important fields and its stage now. A
  session starts in full while its tasks are of no epic, and compact with an
  epic; the view you turn to is kept for it. The tasks the session closed stand
  in a contour of the Archive's colour, those of an epic in its section.
- **No grey on a coloured plate of the tracker.** At the top of the
  Conversation, in a task's tab and in the Tracker tab, everything quiet on a
  plate in a block's colour leans to that colour: the pills **OPEN**,
  **WAITS**, **DEFERRED** and **CANCELLED**, a skipped stage's struck name, the
  words of the archive's band, the buttons and the fields of the folder and the
  tags on a tab's bar, the release tab's **Tasks** and its words, codex's sign
  beside the session that holds a task, and the cards of a task, an epic and a
  release, their line and progress bar too. A release's section in the Tracker
  tab takes the colour of the **Releases** block. A block with no colour chosen
  stays grey, and the colours of work, waiting and errors stay theirs. An
  epic's progress bar, in its row and its card, is done in the colour of the
  epic's name beside it, as the bar at the top of the Conversation is done in
  its band's words: its green sank into a green, a yellow or a sky block.
- **Each task a tab of its own.** Every task, epic and release open over the
  centre is a tab of its own with a close, named by its number: **#13**,
  **Epic #10**, **Release #5**; the pointer on it shows its title and stage.
  The **Tasks N** and **Done N** groups are gone: an epic's other tasks open
  from the panel. Where the tabs do not fit, they scroll sideways, those of the
  tasks never cut. A task's tab wears the colour of the block its task stands
  in, grey while the block has none, and its close the colour of the tab's
  words; the tab's own colour in its menu is gone. A task done or dropped wears
  the Archive's colour at once, on its tab and on its page's heading, even
  while its epic is open; the epic's band over it keeps the epic's.

- **A click on a task shows its session's Conversation first.** A click on a
  task, an epic or a release in the panel, or on its banner, shows the
  Conversation of the session holding it; a click again opens the item's tab.
  A link such as `#13` opens the tab at once. A tab closed beside a session
  stays closed while the session holds the item, over a restart too. An
  item's own page has a close: it goes with its tabs and out of Control-Tab,
  and the centre goes back to what it showed before.

- **Your word «принимаю» moves a task on, and only it.** A task waiting at a
  gate goes on, and one on its last stage closes, on your words only when a
  line of your last entry about it ends with the accepting word, each line read
  by itself, so the next may speak of another task: «принимаю» in your
  language, Russian typed in Latin letters too («prinimayu»), or «accept» in
  any. Before it you may write changes for the session to make first, «вариант
  А, принимаю»; after it, a skip of stages ahead, «принимаю, пропусти
  проектирование». A question, «годится», or a later entry of yours is no
  acceptance: the session waits. The tracker reads this itself, not the
  session, so a session can no longer take a note of yours for an acceptance.
  Under **Accept** a quiet line says so. The words may also skip an optional
  stage the task already went to by mistake. A task stopped at a stage's limit
  goes on the same way: a line of your last entry in its feed ends with
  «продолжай» or «продолжи» («prodolzhay»), or «continue», and a quiet line
  under **Continue** says so.
- **Your word «принимаю» moves an epic on from its gate too.** An epic its lead
  handed over at a gate before its last stage, Plan say, goes on when your last
  words to it since then accept the same way: in the lead's console or in a
  comment on the epic, «план годится, принимаю», with a skip of its stages
  ahead if you like. Words naming the epic (`#207`) count for it; words naming
  a task of it are that task's. Words naming none count for the epic while no
  task that could take them waits for you: in the lead's console, a task the
  lead may close; in a comment on the epic, any task of it. With both waiting,
  name the one you mean (`#207 принимаю`), as the quiet line under **Accept**
  and the lead asking you to look then say. Words you wrote before the
  hand-over do not count. **Accept** still works, a quiet line under it says
  the word does too, and the epic's last stage you still close yourself: there
  your words naming none go to its task on review, as before.
- **A feed's time says its zone and its seconds.** Each new entry of a
  tracker task's or epic's feed is headed with its time, its seconds and the
  offset from UTC of the Mac that wrote it: `## 2026-12-07 10:26:53 +05:00 ·
  owner`. Entries written before keep their headings and are read as before.
  The conversation still shows the hours and minutes, the offset only beside
  an entry written in another zone. A change of clocks or of the Mac's zone
  no longer mixes up which entry came first, and **How the work goes** puts
  your words in an epic's feed with the return they asked for. An older version
  of Saqlume does not know the new headings: it shows a new entry run into
  the one before it.
- **A task's number without its title.** In a task's conversation and in a
  session's Conversation, #12 stays a link to the task, ⌘-clicked, but shows
  the number alone; a title the session wrote after it stays as written. A
  number in code with other words or inside another link, one by label or an
  address written bare, stays theirs: ⌘-click goes where the link says. A
  number in raw HTML, a comment's `<!--#12-->` or an attribute's
  `href="#12"`, is no link at all.
- **An epic's tab stands apart.** Beside the console of a session leading an
  epic, the epic's tab is named **Epic** and never joins a group with the
  tasks, however little room there is. Right after it stand all the epic's
  tasks as one tab, **Tasks 3**, with no close; those the session holds show
  their stage in its list and no longer stand a second time among its tasks.
- **Goal and Step, not Task and Now.** The two lines a session writes about
  itself are called its goal and its step, so that they are not taken for the
  tracker's tasks: in the row's card, in the Conversation's introduction and in
  Settings; the Conversation's **Tasks** filter is now **Goals**. In Russian
  a background job of Claude Code is «фоновое задание» now, not «фоновая
  задача», and the sleep mode **Awake until tasks end** is **Awake while
  agents work**.
- **Tracker is now Backlog.** It lists only the open tasks, with the epics
  among them by number, and its funnel no longer filters by status.
- **Open or deferred, on a new task's pill.** A new task says **OPEN** atop
  its tab, and a press turns it to **DEFERRED**; the **Defer** box beside
  **Create** is gone, and so is **Open** in the cards, which a click on the row
  does now.
- **A folder's new name is offered under the folder.** The line that offers a
  task's folder its new title's name stands right under the folder, not under
  the stages.
- **The incidents in the status bar wear the blocks' red and orange.** The
  sign of the open incidents is red over a critical one and orange over
  a warning, the colours **Charts**, **Alerts** and **Processes** wear when
  they follow the machine, where a warning was amber on the dark theme and
  grey-blue on the light one. While the machine is not watched it is grey,
  as those blocks are.
- **The Conversation stays where you put it.** Over the whole console it
  no longer goes down on its own when you press a suggestion, type into the
  console or the session asks a question there, nor comes back when the step
  is over: only you switch between the Conversation and the console.
- **The Conversation has its own tab beside the console's.** The tabs over a
  session's console are always there, with files open or none: Console, then
  Conversation in its handle's colour. A click on Conversation shows it over
  the whole console, a click on Console brings the console back with the
  Conversation under it as you left it. The right button on the Conversation's
  tab opens its handle's menu, and ⌘Y over a file shows the Conversation.
- **The Conversation has its own prompt.** At the foot of the Conversation's
  tab a field takes what you write to the session: Enter sends it through the
  session's console, Shift-Enter starts a new line, and what you leave unsent
  stays with the session while the window is open. A suggestion pressed on
  the tab goes into the field on a line of its own instead of being sent.
  What the session does not take comes back into the field with a note.
- **Several questions of a session stand on tabs in the Conversation.** As in
  Claude Code's own picker, each question has a tab, ticked once it has an
  answer, and the last tab, **Submit**, shows the answers together over
  **Answer**. Choosing an option, or Return in your own answer, goes on to
  the next question with the keys, and Return on **Submit** answers.
- **Every tab over the centre stays in sight.** The tabs no longer scroll.
  A task the session holds says its stage after its name; three such tasks
  and more stand as one tab, **Tasks 3**. A task done or dropped stands
  after them with its close. Where the tabs do not fit, the files go into
  one tab, **Files 5 · notes.md**, then the tasks done, then the tasks held,
  and past that the longest names are cut. The pointer on such a tab lists
  its tabs, to show one or close it.
- **The Conversation's tasks and steps are sky blue.** The Task and the Now
  of the Conversation, the summary's line and its handle wear the palette's
  sky until you pick another colour in the handle's menu; before, they were
  green.
- **Earlier suggestions in History take a Command-click.** Suggestions the
  conversation has moved past stay grey and still take no plain click, but a
  Command-click puts one into the prompt, as on the strip; under the pointer it
  lights up while Command is held. A web address or a file's path in a
  suggestion is no link there: a Command-click on it takes the suggestion and
  opens nothing.
- **A place in a phone's queue outlasts the lease ahead.** A session queued
  with `wait` keeps its place at least until the lease it stands behind ends
  and ten minutes after, however long that lease is, and behind the term the
  next in line starts too. Before, a place lasted two hours at most, so a
  session that found a phone held for four did not queue at all. The guard's
  refusal and `take_device` now tell a session to queue and tell the owner,
  not one or the other.
- **Agents hear saqlume in the window's language.** What its hooks tell an
  agent session — a reminder to say what it is doing, a phone granted, taken or
  asked back — and the guard's reason for refusing a phone command now come in
  the language of **Settings → Language**, English or Russian. The command and
  the phone are quoted as they are.
- **Yesterday says yesterday.** An entry of the Conversation or its summary
  said yesterday shows `yest. 23:50` (`вчера 23:50` in Russian) in place of
  its date; today's shows the clock alone, older ones the day as before.
- **Esc takes back a tab you just opened.** A file or a picture opened from
  a tab into a new tab of its own has its name slanted until you show
  another tab or press its own; meanwhile Esc closes it and shows the tab it
  was opened from. A picture's tab no longer closes on Esc otherwise.
- **Recent folders are the ones you chose.** **File → New Session in
  Folder** lists only the folders you started a session in from the window,
  not every folder a session worked in: an agent's own worktrees no longer
  fill it.
- **A markdown link opens at its line.** A Command-click on `notes.md:12` or
  `notes.md#L12` opens the file's tab with line 12 at the top, lit for a
  moment and fading, even when the tab is shown already; **Open in Tab** and
  **Open in Code Editor** of the right button's menu go to that line too.
- **History lights what it takes you to.** A press on a stroke of the map
  takes its entry to the top of History lit the same way, fading, and so
  does a click on an entry of a filtered page, which opens it in the whole
  conversation. A click that moves a point or two on a stroke of the map is
  still a press on it rather than a drag. A line is lit in yellow, which
  the green of History's tasks and steps does not hide.

- **History per session, the summary always in it.** Each session keeps its own
  History, open or closed, at its own height and with its own filter, across
  restarts. A session you have not touched starts with its History closed, and
  opening it shows everything at a third of the height. The summary stands at
  the top of History whenever History is open, even before the session has said
  anything, and has no fold of its own: ⌘I and **View → Summary** are gone.
- **The summary says less, and plainer.** It shows the session's task first,
  then your messages of the turn in up to three lines, and no longer the
  agent's current step. Messages too long for three lines are put on one line
  each, their lines a quiet ` / ` apart, and so are a picker's answers. From
  the second answer on, `answers: 3` stands under them: a click takes History
  to the first answer since your last message, showing everything if the
  filter left answers out. Nothing opens over the console under the pointer
  any more, neither a whole message nor an answer.
- **The Conversation in four heights, one key between two.** The Conversation
  is put away, the summary alone, at half with its page, or over the whole
  console (⌥⌘Y). A press on its handle does what ⌘Y does: it turns the
  Conversation between the two heights chosen under **⌘Y switches** in the
  handle's menu, **Show / Put Away** (the default), **Half / Summary** or
  **Full Height / Half**. The same menu takes it to each of the four heights,
  the key that does so beside each. Dragged to the top, the handle lays it over
  the whole console; left with under three lines of page, the summary alone;
  below the summary, it is put away. **Summary** is no longer a filter.
- **A gone session's phone goes after five minutes.** A lease used to last its
  whole term after its session ended, and the phone stood idle with others
  waiting for it. Now it ends once the session has been gone for five minutes
  and has not come back; the first five minutes after saqlume starts do not
  count. When the Mac sleeps past the end of a lease, the phone goes to the
  first in the queue who was waiting when the lease ended; before, every wait
  that ran out in the sleep was dropped, and the phone woke up free.
- **Closing your first tab shows the console.** With the tabs of the tasks a
  session holds pinned beside its console, closing the first tab after them
  opened the last pinned task. Now it shows the console; any other tab still
  gives way to the one on its left.
- **A deferred task has no stage under way.** The stage it had reached was
  bold, as if the work went on. It is as quiet as a dropped task's now, in the
  window and in what sessions read, and stands out again once the task is back
  in the plan.
- **⌘G goes on finding from the console.** With the Conversation open over the
  console and words looked for in it, **Find Next** and **Find Previous** go
  through its matches while the console keeps the keys. They did nothing there.
- **A session is told it may put its app on a phone someone holds.** Saqlume let
  it install or uninstall another app beside a session that had named its own,
  while the words given to every session said not to touch the phone at all.
- **Your words reach a session that runs no commands.** What you wrote to a
  session and Saqlume could not type into its console came with its next
  command, and a session that only hands out work through the tracker heard it
  late. It comes with its next call of the tracker too: reading a task, taking
  it, changing its status or writing in its feed. A subagent's call takes
  nothing. Codex asks you once to review the new hook in `/hooks`; until then
  all works as before.
- **Warnings are read on a light ground.** In the light theme the orange, red
  and yellow of the charts said a warning in words too, pale on the status bar
  and the panel. The words, numbers and small signs are in deeper shades of
  them now; the charts keep their colours, and the dark theme is as it was.

### Removed

- **To Do.** saqlume no longer keeps a project's tasks in a `TODO.md` or shows
  and edits such a file as a list: a project's tasks are in its tracker. The
  tab is now **Tracker**, still ⌃⌘T, and its block is **Backlog**, each where
  you put it and in the colour you gave it. In a project with no tracker,
  **Move to a tracker** copies the open tasks of its file into a new one, the
  sections as epics, and **Start a tracker** makes an empty one. Your files
  stay as they are and open as any Markdown file does.
- **The menu bar item.** saqlume no longer puts its robot in the menu bar. The
  status bar at the bottom of the window shows what your agents are doing and
  the incidents, the Dock icon brings a closed window back, and a request from
  an agent waits on its plaque in the corner of the screen while the window is
  hidden.

### Fixed

- **The Conversation goes on with new answers.** One left at its end stood a few
  points over it once the tracker had a new task, the window grew wider or, in
  a low window, the find bar closed, and the next answer came under the bottom,
  unseen.
- **The agent's state stays at the end of the Conversation.** In a window just
  started it went missing once the numbers of the tracker's tasks on the page
  became links, till the session did something.
- **A press on a session's row brings its Terminal or iTerm2 window forward in
  the released app too.** The app people download lacked the right to ask those
  two for a window, and macOS refused without a word.
- **A task you read stays in sight as its session lets it go.** When the
  session that leads an epic closed or let go of a task of it you were reading,
  its console came instead of the task. And when it closed or let go of the
  epic itself, the tab of a task of it stayed beside its console.
- **On Linux a Ctrl-click on a suggestion puts it into the prompt.** In the
  Conversation it did nothing, though the suggestion lit up under the pointer.
- **A message that opens with an HTML tag is yours.**
  `<button>OK</button> — make it an icon` was taken for a notice of the agent's
  own program: a session with no task was not told to offer you one, and
  nothing else that goes by your words saw the message. Now the agents' own
  tags are told from yours. An element of your own with a hyphen,
  `<my-button>`, is yours too when it is not closed, or when your words follow
  on the line where the last one closes; any other such message still looks
  like a notice. An old conversation read back from Claude Code's file goes by
  the same, and shows a message you began with a pasted text again.
- **⌘-click on "To current session" puts the task where you see it.** With the
  Conversation open the words went into the console's line under it; now they
  stand in the Conversation's prompt, after what is written there. With a file
  or a task open over the session, the session comes forward. And while
  something you sent has not gone yet, or a command stands in the prompt, the
  task is not put in, with a sound: it could take the place of what you sent,
  or go with it.
- **In Progress and an epic's tasks no longer stutter.** The tab on a
  project's page, the tab of an epic's tasks and the tasks over a session's
  Conversation drew every plate at each step of a scroll, those off the screen
  too, and built them all again at every word from the sessions. With hundreds
  of tasks that took a tenth of a second at a time. Now a scroll moves what is
  drawn already, and the plates are built again only when something on them
  changed.
- **The window works less while sessions do.** Every word from the sessions,
  several a second while they work, drew the whole centre of the window and
  the side panels again, whatever stood there. Now a word draws only the part
  it is about.
- **The view turns with a stage's card open.** The card closes; it could fail
  over the plate that went.
- **No Take on a device that does not run.** The card of a stopped simulator or
  emulator you pinned offered **Take**, which was always refused. Now it offers
  to start the device, and Take comes once it runs.
- **Small words stay whole in the pictures of a feed.** A large sheet or
  screenshot in a task's feed, in the Conversation or waiting over a field lost
  strokes of its small letters, and thin lines with them, when it stood more
  than twice smaller than it is. Now it is made smaller with nothing lost.
- **A copied table cell has its words alone.** ⌘C on a chosen cell of a
  Markdown file with a link by a label, `[words][label]`, copied its marks too;
  now it copies what the cell shows.
- **⌘O and ⌥⌘R work on a project's page.** They open the project's folder in
  the code editor and in Finder, as the page's own buttons do, and the buttons
  name them. ⌘O works over a Codex session too; until now both opened only the
  folder of a Claude Code session in the centre. The card of a session names
  the keys only while that session is in the centre: they never opened the
  folder of another.
- **What you have seen stays seen.** After an update of saqlume, or a restart
  of its helper, a session that waits for you, or that a background job holds,
  called again though you had marked it **Seen**, and the count of how long
  the job holds it began anew. Now both go on from where they were; a turn that
  ended in between still calls.
- **A session's request to change a setting waits for you.** After an update of
  saqlume, or a restart of its helper, the plaque with **Change** and **Keep as
  is** went away with no answer, and the session, told that one would come,
  waited for it. Now the plaque stays till you press.
- **A prompt with a file's name in it shows once.** A name whose letters keep
  their marks apart, as many a file's on a Mac does (`й`, `ё`, `ĭ`), left the
  prompt in the Conversation twice, once quiet and once as sent, and could have
  the quiet one marked as not delivered. The agent got it once all along.
- **A quote is copied as it is highlighted.** In a session's Conversation, a
  task's feed and a file's text a selection highlighted only the words of a
  quote, while the copy brought the bar `│` of every line but the first. Now
  where the selection starts decides: on the bar, the bars are highlighted and
  copied on every line of the quote; on the words, neither.
- **So is a message's mark.** A selection over several messages highlighted
  only the words, while the copy brought the `⏺` of every message but the
  first. Now it goes by the start here too: from the mark, the marks and the
  indents under them are highlighted and copied, with the bars of quotes; from
  the words, none of them. The time on the right is never copied, and the
  indent of an item inside a list, copied before, is highlighted as well.
- **Words stay apart in a copy.** Where a line wrapped before a bold word, a
  code word or a link, the copy ran it into the word before: `cd` and **ef**
  came out as `cdef`. The space is copied now.
- **A click, then Shift and a click, selects.** In the same places the text
  between a click and a click with Shift is selected; before, something had to
  be selected with a drag first.
- **The last report of a session has its suggestions.** When a background task
  ended while a session was finishing its turn, the report it wrote then stood
  with nothing to press under it: the suggestions were left under the one
  before. The session is asked for new ones now.
- **What you begin to write to a new Codex session stays.** Written in its
  Conversation before the session showed up in the panel, it was lost when that
  took longer than a minute, and the session was not in the section you started
  it from. Both hold now, however long it takes.
- **What you send a session still coming up gets there.** A session Claude Code
  unloaded takes seconds to come up, or minutes on a busy Mac, and a message
  sent meanwhile came back after ten seconds. Now it waits as long as it takes,
  through the question Claude Code may ask first, and goes by itself; the
  Conversation shows it over the prompt, and Esc takes it back. Suggestions and
  tasks from the tracker wait with it and go in the order you sent them, your
  answers on tasks after them. If the session never comes up, your words are
  back in the prompt.
- **What Claude Code writes before a command shows while the command runs.** The
  Conversation got the text only when the command ended, minutes after the
  console with a long one; now it comes within seconds of Claude Code saving it.
- **A task's number in backticks is a link too.** Some sessions write `#42` in
  backticks, and the Conversation and a task's feed showed it as code with
  nothing to press. A number, `tez#41` or a routine's `@key` alone in backticks
  is now the link it is without them; code with other words stays code.
- **Sessions are told to write a task as `#12`.** Some wrote `№12`, which is no
  link in the Conversation or a feed. Each session is told so as it starts, not
  only for its entries in a feed; sessions open since before the update are not.
- **A question over running work calls you again.** Claude Code 2.1.358 marks a
  session whose command still runs in another way, and saqlume took its
  question at the end of the turn for work going on.
- **A new session's prompt is not wiped as you write it.** A new session could
  get the terminal of a console saqlume had just let go, and for a few seconds
  its Conversation was the other session's: what you wrote went into that
  session's draft, and the field came up empty. The Conversation is the new
  session's own from the first second, for Codex too.
- **No stop where it is always refused.** The card of saqlume itself, its
  helper, a terminal, or the shared service of Codex or Claude Code no longer
  offers to stop it, and says why. The service no longer stands among the
  **Orphans** under the session that happened to start it. A refused stop of a
  process now speaks of the process, not of a session.
- **A build daemon is not an orphan.** Gradle leaves its daemon running for the
  next builds, of other sessions too, and the Processes block listed it under
  **Orphans** as `java` and said that nothing waits for it. Gradle and Kotlin
  daemons now stand under a line of their own, **Build daemons**, by their own
  names, idle ones too, and the card says what they are.
- **Emoji & Symbols is back in the Edit menu.** On a Mac whose language is not
  English, macOS did not know saqlume's **Edit** menu for one and left out the
  items it adds to every app's: **Emoji & Symbols**, **Start Dictation…** and
  **AutoFill**.
- **A question asked while saqlume restarts is not lost.** Updating saqlume
  took every agent's hooks away for a few seconds, and a question Claude Code
  asked then never reached the Conversation. The hooks now stand throughout.
  And if a background session waits on a question saqlume could not take, the
  Conversation shows it with its options and says to answer in the console.
- **A session unloaded while it waits for a phone keeps its place.** Claude
  Code unloads a background session that has been idle for a while, and Codex a
  conversation nobody has open; the session then lost its place in the queue,
  and nobody told it. The place of a session of saqlume's now stands while it
  is unloaded. When its turn comes the window brings it back out of sight and
  types the note in, and tries again each minute; a session not back in five
  minutes loses the phone to the next in the queue. With the window closed the
  phone passes such a session by, and its place stands until the window is open
  again. A session saqlume ends for good, or one that is deleted, leaves the
  queue at once.
- **The queue for a phone survives a restart of saqlume.** Each restart, an
  update's included, emptied the queues for the phones, emulators and
  simulators without a word to the sessions in them, and a phone could then go
  to whoever asked first. The places are now kept with the lease: the same
  sessions in the same order, and none has to ask again.
- **A Telegram alert waits out a lost network.** With no network for about a
  minute saqlume gave up on the alert and nobody ever saw it. It now waits,
  however long that takes, and goes out once Telegram answers; the same while
  Telegram itself is down. An incident that ended and came back meanwhile is
  announced again, not left at its all-clear. A message Telegram refuses is
  still dropped after five tries, so that it does not hold up the ones behind
  it, and the system log now says so.
- **A path with spaces opens without backticks too.** A Command-click on a path
  with spaces or `—` in its name opened it only when it was written in
  backticks. Now it opens from a code block, from a command's output and from
  plain words as well, in the Conversation and in the console, when the file is
  there.
- **An epic with a question and no session leading it stands in In Progress.**
  Once you let its session go before answering, the block's heading still
  counted the epic among those waiting for you, while the epic itself stood in
  the Backlog. It now stays in In Progress with its tasks until you answer.
- **A Codex conversation left mid-turn stays a conversation.** Since Codex
  0.180.0 `/new` and `/resume` work while a turn runs, and the turn goes on
  without the window. saqlume took it for the window's new conversation: the
  one at work lost its row, its tasks and its phone, and nothing called you
  when it asked for a permission or ended. It now keeps them, in a row of its
  own, until Codex lets it go or the window comes back to it. A conversation
  at rest still hands all it has to the new one.
- **A helper you unregistered stays unregistered.** **Unregister helper** held
  only until the window was opened again: saqlume then registered the helper
  itself. It now keeps it off until you press **Register helper**, which the
  window offers beside «The helper is unregistered», and no longer calls the
  quiet helper a fault. On Linux a status systemd did not give no longer reads
  as nothing installed.
- **Removing saqlume on Linux takes a helper set up elsewhere.** A helper
  installed from an environment with another `XDG_DATA_HOME` stayed after the
  removal said it was done, and its service came back with the next session.
  The removal now finds it by its service, and **Move local data to the Trash**
  takes its data folder too, named in the dialog under the window's. A folder
  the Trash cannot take is said before the window closes its terminals, and
  what stayed is named.
- **Claude's MCP server on Linux names the helper's program.** A window that
  saw another `XDG_DATA_HOME` than the helper's wrote Claude's `saqlume` server
  with a path where no `saqlume-mcp` stood: Saqlume's tools never started in
  Claude, the settings called the name taken by another server, and neither
  removing the hook nor removing saqlume took the server away. The window now
  writes the path the helper published the program at, and adds no server
  while the helper has none.
- **The run queue on Linux with a helper set up elsewhere.** A window that saw
  another `XDG_DATA_HOME` than the helper's gave its terminals and the agents
  it starts no `SAQLUME_RUN_BIN`, so scripts that go by it ran past the queue.
  **Save Log…** left the helper's log out in the same way when
  `XDG_STATE_HOME` differed. The window now takes both folders from the
  helper's service.
- **Removing saqlume with the helper unregistered.** The removal stopped at
  its first step with «repeat the action in a few seconds», and repeating did
  not help. It now asks whether to register the helper for the time being,
  then removes as ever. Any command that finds the helper unregistered says
  so and names **Register helper**, rather than the same advice; on Linux a
  failed install is said in your language, not in the helper program's
  English.
- **A maximized window under Plasma's panel after a login.** With **Open at
  login** on, a window left maximized could open before the panel did and keep
  the height of the whole screen, its status bar under the panel. It now ends
  at the panel, whichever of the two comes first.
- **Orphans on Linux.** Inside the user's session on Linux an orphan goes to
  the user's `systemd`, not to process 1, and the helper looked for process 1
  alone: the Orphans group stayed empty, an early orphan went without its
  session, and stopping a session left such a process out. Now the user's own
  `systemd` adopts as launchd does on the Mac.
- **Deleting an epic with its tasks takes back the acceptance of their
  release.** A task of an open release, deleted with its epic or on its own,
  left the release's acceptance standing, and publishing it was then refused
  with no word of why. Now each open release of a deleted task loses its
  acceptance, or its handing over goes stale, with the note «task #N was
  deleted» in its feed.
- **No alert about Codex's hook where there is no Codex.** Saqlume writes the
  hooks of every agent on its first launch, and on a machine without Codex the
  alert «Codex hook awaits /hooks» stood in **Alerts** for good, with a banner.
  Now the alert and its banner wait until Codex is there: found where a session
  would start it, or a session or conversation of it in the panel.
- **Two fingers sideways scroll the wide tables of Claude Code.** Claude Code
  cuts a table or a code block wider than its window and scrolls it sideways by
  the mouse, and the console did not pass it a trackpad's sideways gesture. It
  does now, in the lower terminal and in terminal tabs too: the content goes
  with the fingers and coasts, and a gesture scrolls one way, sideways or up
  and down. A program that does not take the mouse gets nothing from it.
- **A question Claude Code ends its turn with while its work goes on.** A
  session that asked you something at the end of its turn with a subagent or
  a shell still out stood as **waiting for input** over the work. Now its row
  says the work, **running subagents** or **background job**, and calls with
  the question as a question codex asks mid-turn does: the robot ringing, a
  banner «asks: <question>». **Seen** stops the call, and the wait after the
  work ends rings nothing new for a question you have seen. The same row no
  longer falls to **working** after ten minutes with no hook while the job
  is out. A question with no words in a banner says «waits for you».
- **A grave defect the check finds asks your Continue once.** When the full
  check found a critical or important defect after review's last round, the
  session went back to review and called you, and your **Continue** only let
  it go on: it then asked you a second time for the round. Now the first
  **Continue**, pressed or said, gives the round, and Review and Verify in
  the standard workflow tell the session this way. A call on review the task
  never left since its last round goes on with the work alone, as before. The
  standard workflow is version 37.
- **No empty heading in Agents.** A folder whose sections you set apart, with
  no session of its own, hung there as a heading with nothing under it. Now it
  is left out, and its sections stand in its place. To take them back inside,
  use **Take the folders back inside “…”** in the card of any of them. A
  folder you pinned stays as before. Once a session works in the folder again,
  it comes back with its colour, place and fold.
- **A new picture in a task no longer shows as a deleted one.** Delete the
  last picture of a task and add another, and the feed could draw the old one
  in its place until the window was restarted.
- **A picture's mark is no link to a task.** The number in `[Image #6]`, in
  words that came from a session's console, opened task 6 of the tracker.
- **A routine on a Mac that sleeps.** With its lid shut a Mac wakes for less
  than a minute at a time, and a routine's session started in such a moment was
  cut by the next sleep and its run failed as **its session did not start**,
  though it was alive. Now a run by schedule starts its session once the Mac
  has been awake for a minute, sleep takes nothing from the time the session
  has to take its run, and a session whose turn the sleep cut is told to go on.
  **Run now** starts at once, as before. A session that is there and did not
  take its run is named so.

- **What Codex sends you mid-turn is in the Conversation.** Codex can send
  you a message, or a question with its options, and go on working: its
  console showed it, the Conversation did not. Now it stands there as an
  answer does, a few seconds after it was sent, the options of a question a
  line each. The turn goes on: a question is answered in words, as any
  prompt. And what Codex wrote in the first seconds of a new conversation is
  no longer lost when its first turn is a short one.

- **A new task you have not created survives a quit.** A new task, epic or
  routine written in its tab and not created yet was lost at Command-Q, and
  with no console or terminal in the window nothing even asked about it. Now it
  waits on the disk: after the start its tab stands where it was, with all you
  typed, and the question of quitting no longer names it. Created or thrown
  away, it is gone for good.

- **A Codex in a terminal of the window stops calling while you are in it.**
  With that terminal in the centre, a Codex that finished its turn called you
  from its row and with a banner all the same, and went on until something else
  ended the wait. Now it is seen at once, as a session in its console is. Under
  a file's tab it still calls: you do not see it there.

- **A session under a file's tab calls you when it is done.** With a file or a
  task open in a tab over a Claude Code console, a finished answer was taken as
  seen: the row did not call and no banner came out. Now it calls as from any
  other place, and a Codex in a terminal of the window does the same. A press
  on its banner shows the session itself, not the file over it.

- **⌘Z in the Conversation's prompt stays in its session.** After another
  session was shown, ⌘Z brought the words written for the session before into
  its prompt, where Enter would have sent them. Each conversation now has its
  own steps to take back.

- **⌘C copies what you select in your own answer.** With words selected on the
  Conversation's page first, ⌘C in the field of your own answer, to the
  agent's question or to one offered under the prompt, copied the page's
  words. A selection in the field now takes the page's away, and the other
  way round, as in the prompt. The summary under the console is heard the same
  way: select there, then again what the field had selected, and ⌘C copies the
  field's words.

- **⌘Z in a task's field keeps to what you are writing.** A task's comment and
  an edit of its request or of a comment share one field, and ⌘Z in an edit
  brought the unsent comment into it, where Enter saved it over the request;
  after the edit, ⌘Z brought the edit's words into the comment. Each now has
  its own steps to take back.

- **Words added while an edit is being saved stay.** What you typed in a
  task's request or in your own comment between Enter and the save was lost
  as the field closed. The field now stays open on them, the edit not yet
  sent.

- **The tracker speaks your language throughout.** Every entry saqlume itself
  writes into a feed is said in Russian in a Russian window and in plain
  English in an English one, the entries of old files too: a task closed,
  dropped or reopened, a move between epics, releases and an acceptance taken
  back, the limits of a stage, the end of a routine's run and its next run set
  once. Some of them showed as the files keep them, such as
  `stage design time limit 4h reached`. When a press in the tracker does not go
  through, the window now says what did not come out and what to do about it,
  where it used to show the helper's English sentence; a task that cannot be
  waited on is named, with the reason.

- **A colon in a session's name no longer changes what the feed says of it.**
  A session named `QA: chat` that handed a task over read as `QA` calling you
  for `chat`, and the stage it skipped on your words lost the quote.

- **The Russian window is on first-name terms everywhere** and no longer
  guesses whether its owner is a man.

- **A prompt sent from the window no longer answers Claude Code's own
  question.** When Claude Code shows a question or a menu where its input line
  was — a limit reached, another account, a tool's permission, the agent's
  question — a prompt, a task or a suggestion sent from the window was lost
  there or became the answer, and its Enter took the first way, which could
  be «exit». Now nothing is typed there: the prompt comes back into the
  Conversation's field with its pictures and says the session is waiting for
  an answer in the terminal.

- **Words copied from a card keep their lines.** Several words chosen in a card
  of the panel, a session's card, the limits' card or a dialog were copied run
  together, «Stages on the card#24 · 24-taskREVIEW»; they are copied as they
  stand on the screen, the words of a row a space apart and each row on a line
  of its own. A command wrapped by the card's width is still copied as one
  line. The command and the script in the dialog that allows a routine are
  copied with the rest of it: they were left out.

- **«Not sent» goes once a picture without words is sent again.** It stayed
  over the empty field after the second, successful send, and after the
  picture was let go.

- **The warning of a folder Claude Code does not trust says what happens.**
  Claude Code 2.1.341 asks in the console whether to trust the folder when
  the session is launched, and the session does not start without that
  trust; the new session dialog said the session would start and never wake
  once unloaded.

- **A long file's Source look right after it opens.** A link to a heading
  far down the file goes to the heading, **⌘A** then **⌘C** copies the whole
  file, and **End** goes to its last line, while the rest of the file is
  still being laid out; before, each stopped at the part laid out so far.

- **A line of code between backticks is not a code block.** A markdown line
  like ```` ```bash xattr -dr …``` ```` drew the rest of the file as code in a
  markdown file's tab; it is words with code in them, as on GitHub. The
  README's install command, which had been joined into such a line, is a code
  block of its own again.
- **Pictures copied in the Finder, all of them.** ⌘V in a task's comment took
  only the first of several pictures copied in the Finder; it takes them all,
  a TIFF or HEIC among them as a picture. A picture that could not be written
  to the disk is said under the field rather than lost without a word.
- **A file dropped goes where it is let go.** The Conversation's prompt and a
  console hidden under another tab no longer take a file dropped from the
  Finder over the tab shown.
- **The owner's comment reaches a session Claude Code started again.** A
  background session goes on in a new process after Claude Code restarts it,
  and the window looked for its console by the old one: a comment in the
  feed of a task it holds was typed nowhere, and the session heard of it
  only at its next call. Now a holder whose process is gone is the session
  under its id, as the tracker itself reads it.
- **A long suggestion in the Conversation is one button.** A suggestion that
  wraps onto several lines lit up only the line under the pointer, as if each
  line were a button of its own. Now the pointer on any of its lines lights
  all of them at once, and a click there, with Command too, takes the whole
  suggestion. Its lines wrap under its first word, not back under its ★.
- **A comment in a task's feed is that task's, whatever number it names.**
  «Accept, and leave the rest to #83», written in the feed of a task at a
  gate, went to task 83 and opened nothing: the gate waited for a second
  word. A comment written in a task's own feed now counts for that task
  whole, another task's number in it being a reference. Words typed into a
  session's console and comments in an epic's feed still go to the task
  they name, as one console and one epic serve several tasks.
- **A login's limits stay its own when a session moves to another login.** A
  background job moved from one login to another sent its next numbers before
  saqlume had seen the move, and they went to the old login: its week at 100%
  read as the new login's 52% while `/usage` still said 100%. saqlume now takes
  the login from the status line's own process, so each login gets only its own
  numbers.
- **A conversation resumed in another session keeps its own work.** When one
  Claude Code session runs `/clear` and another opens its old conversation
  with `/resume`, saqlume tells the two apart by their process. A task, a
  phone and a note stay with the session that took them, under its new id
  too: the resumed conversation no longer takes the other's task or phone,
  and the owner's words and the events of the stages go into the console of
  the session that holds the task. The same holds while both sessions are
  open: a phone the first holds is busy for the second and refuses its
  commands, a place in a phone's queue stays with its own session, the
  words you type into one session's console reach only the feeds that
  session holds, and ▶, **End the session** and the notes of a phone's
  lease go to the row of the session that holds the work, not to the other
  row of the same conversation.
- **A change made outside reaches the app when macOS loses its event.**
  Under load macOS drops some of the events it tells of changes in a
  folder, and says nothing of it: a task file an agent wrote, a Markdown
  file open in a tab, the tracker's files or a project's tree could stay as
  they were until something else changed. The app now also looks at the
  files it watches every few seconds — at their times and sizes, not their
  text — and takes in what changed. A project's whole tree is looked at
  less often, and the bigger the tree the rarer, so that the looks take at
  most a hundredth of a core.
- **A task edited in an editor shows in its open tab.** An edit of a task's
  request or of an entry made in an editor, which changed neither its title
  nor its count of entries, did not reach the tab open on it until something
  else changed. A tab now reads its task again when the task itself changes,
  its folder too, and no longer when another task does.
- **A session an agent started through a wrapper stands under that agent.**
  When Claude or Codex runs another agent through a program that only runs
  the command it is given — `rtk proxy`, `env`, `nice`, `nohup`, `timeout`,
  `time`, `caffeinate`, `stdbuf` — its row stands in the family of the agent
  that started it, as it would without the wrapper. It used to stand alone,
  or among the services as «started by rtk». A session grown from an agent's
  service is still a service, wrapper or not.
- **A task's tab no longer closes when its session finishes it.** The tab
  you were on becomes the task's own page as the session lets it go, and stays
  when the session ends.
- **A section nested deep stands apart from its parent.** On the dark ground
  the ground of a section five deep in its parent's colour was laid as the
  grey's and lay darker than the section around it; deeper still, on either
  ground, the section's colour went white or black and its ground grey. Every
  level now lies a step further from the panel than the one around it, on a
  ground in its own colour.
- **A sleep-flag write left behind by the helper is waited for.** When the
  helper stopped or crashed while the privileged command behind a firm lid hold
  was still writing the machine-wide sleep flag, the next helper knew nothing
  of that write. It could put away its note that the flag was saqlume's while
  the flag was still down, and the write then raised the flag with nobody left
  to lower it: the Mac stayed awake, lid open or shut, until
  `sudo pmset -a disablesleep 0` by hand. Each write now leaves a note of the
  process writing it, and the next helper waits for that process to end before
  it writes the flag or puts the note away.
- **A slow sleep-flag write no longer lands after the release.** When the
  privileged command behind a firm lid hold took longer than five seconds,
  saqlume stopped `sudo` and moved on, while `pmset` under it could still raise
  the machine-wide sleep flag after the hold was released. The Mac then stayed
  awake, lid open or shut, until `sudo pmset -a disablesleep 0` by hand. The
  command is now waited for to its end. Until then the hold shows as not firm
  and nothing else writes the flag, and a release due meanwhile lowers it once
  the command is over.
- **Your own sleep flag is left alone.** When the privileged command behind a
  firm lid hold was refused while raising the machine-wide sleep flag, saqlume
  kept its note that the flag was its own. A flag raised afterwards by
  `sudo pmset -a disablesleep 1` or by another app then looked like saqlume's,
  and the next release lowered it. The note now goes as soon as nothing of
  saqlume's can raise the flag: after a refused write, or when the flag is
  found down already.
- **The sleep flag comes down even if the first try fails.** When the
  privileged command behind a firm lid hold failed to lower the machine-wide
  sleep flag on release, nothing tried again, and the Mac would not sleep at
  all, lid open or shut, until the next hold or a restart of the helper. A
  failed lowering is now tried again on every following decision not to hold,
  without touching the lid bit.
- **A restarted helper keeps the lid it was holding.** When the helper
  restarted under a closed lid it was keeping awake for running agents, it
  decided about sleep before it had counted them, took the zero for no
  agents and let the Mac sleep five seconds later if its first look at the
  processes took longer. It now leaves the hold standing until it has
  counted.
- **A phone let go stays free after a restart.** When the helper could not
  read its database at start, it went on with no phone leased, and the
  leases of the last run came back at the next restart, even those given
  back meanwhile. The helper now reads the database again every few seconds
  until it can; a phone taken or given back in the meantime stays as it was
  decided.
- **A lease that was not saved is answered with what was done.** When the
  helper could not write a lease down, `take_device`, `drop_device` and the
  panel's lease presses answered the error `lease_not_saved`, though the lease
  held: an agent could not tell whether it had the phone, waited for it or
  found it held, and a session the owner took the phone from was not told. The
  answer now says what was done and carries `saved: false`, and only when the
  call's own phone was not written: a call also writes again other phones whose
  earlier write failed, and those are not its to report.
- **Approving in the console.** Your words to a session now go into the
  feed of the task it holds too, not only of the epic it leads, so «#48
  принимаю» typed in its console lets the session close the task. Words
  that name some of its tasks go into those only (an epic it leads still
  gets them all); a picture's mark such as `[Image #1]` names no task. A
  text you paste at the very start of a message is your words too.
- **A session closes a task only on words about it, and quotes them.** Your
  words count for the task whose number they name (`#48 принимаю`); words
  without a number typed into the console count only if the task was the
  one the session could close on review when you said them, and words naming
  another task count for none of the session's. A comment in the task's
  own feed, such as «👍», counts for it; a comment on an epic without a
  number counts for its one task on review, if there was one. Words
  without a number written before this version count for none: say them
  again. `#48 принимаю` said to the lead of an epic, or commented on it,
  lets the session holding task 48 close it, and that session is told.
  The session's words you quote in a reply are not yours. To close, the
  session quotes your words, and the feed shows your whole message:
  «session app closed the task on the owner's words: “#48 принимаю”». A
  question such as «#48 готова?» or a «не» before «принимаю» is there to
  see.
- **Your words pass a stage's gate too.** A task waiting for you at a gate
  before its last stage, such as Design, goes on once you say so after it was
  handed over, in the session's console or in the task's feed, the same words
  that let a session close a task: `#65 дизайн принимаю`. The session quotes
  them, and the feed shows «session app accepted stage “Design” on the owner's
  words: “#65 дизайн принимаю”». **Accept** works as before; with no words from
  you, the gate holds. A session started before this version cannot quote at a
  gate and asks you to press the button.
- **Every session sees what saqlume tells it about its summary.** Claude Code
  cuts what an MCP server tells a session at 4096 characters, and saqlume's
  words ran past that: the paragraph on `set_summary` and its suggestions
  was cut away, so sessions often ended a turn with no suggestions under the
  console. The words are now about a quarter as long, under 1800 characters, and say
  only what a session needs before its first call; the rest is in the
  tools' descriptions, and how the lead of an epic works comes with the epic
  when a session reads it.
- **Suggestions after a background task's report too.** A turn that a
  background task's notice or a subagent's report starts used to end with
  no suggestions under the console, though the session told you something
  in it. Now such a turn is sent back once for them when the session has
  none; a quiet turn ends as it is. A line the window types into a console
  (`Saqlume: …`) is not your message: it no longer clears the suggestions
  and your last message under the console, nor sends the session back a
  second time. An answer in your language that quotes English at length,
  in quotation marks within a line or as a blockquote, is no longer sent
  back to be written again.

- **The window no longer keeps an older snapshot.** The helper publishes its
  snapshot from several tasks at once, and they could reach the window out of
  order: a lease, a pin or a session's row could go back to how it stood a
  moment before and stay so until the next change. Each snapshot is now
  numbered as the helper keeps it, and one that arrives after a newer one is
  dropped.
- **An emulator's row in Devices.** The card of an emulator that has not said
  its AVD no longer offers **Take**, which the helper always refused; an
  emulator that stops under the pointer dims its sign with its name; and one
  AVD run twice (`emulator -read-only`) gives two rows told apart by their
  ports.
- **Phone leases survive `/clear` and a helper restart.** Four gaps in the
  phone lease, found by a model of it: a handover whose end passed before
  the desk's timer could hand the phone to whoever asked first, past the
  owner or the queue; a session that came back under a new id after
  `/clear` could stay in the queue for the phone it now held; a waiter's
  place could be dropped between its `/clear` and the move to its new id;
  and a helper restarted between `/clear` and its next look left the lease
  with the old id until it ran out. The handover now completes on the next
  take, the place goes when its holder holds the phone, the old id counts
  as live until the move, and the helper keeps each Claude Code row's last
  conversation on disk.
- **A long conversation's History is no longer empty.** The helper sent a
  conversation whole, and one past about a thousand entries went over the
  most the window takes in a message: the window dropped its connection to
  the helper and History stood empty. A conversation now comes in pages,
  and the window reads them one after another.
- **History opens faster.** The helper's sampling cycle asked the disk for
  the name of every process on the machine, and every request to the helper,
  History's among them, waited behind it: History took two to fifteen
  seconds. Names are now read off the path; Claude Code's jobs and codex's
  threads are read beside the cycle; a terminal's name and the grant for
  the lid are remembered rather than asked every cycle. History now answers
  in a tenth of a second.
- **History keeps up on a busy Mac.** macOS ran the helper as a background
  daemon, behind every app, so on a machine busy with builds or tests it got
  the processor a tenth of the time it was ready and History again took
  seconds. The helper now runs with the priority of an app.
- **A new Claude Code session has its saqlume tools at once.** A background
  job Claude Code hands to a process it started beforehand went its first
  half minute without `set_summary` and the other saqlume tools; now they
  come within seconds.
- **A busy helper no longer hides `set_summary`.** A session that started
  while saqlume's helper was not answering got no saqlume tools at all, and
  went its whole turn without them; now it has `set_summary` and the phone
  lease at once, and the rest as soon as the helper answers.
- **Clients that stop reading no longer stall the helper.** A window paused
  in a debugger or a hung agent that asked for something long and stopped
  reading held a thread of the helper each, and enough of them stopped it
  answering anyone; now each holds only its own connection.
- **A file name without its folders is looked for outside git too.** In a
  session whose folder is no git checkout, a name such as `post1-ru.png` that
  lies in a folder under it gave neither a menu nor a file; now it is looked
  for under the session's folder, unless that is your home folder or above.
- **A leased phone keeps its name in Devices.** While the window had no list
  of phones from the helper, a held phone or simulator stood under its bare
  serial or UDID; now the lease carries the name the helper last listed it
  by, and the row and its card show it.
- **The notice of a silent helper no longer outlives it.** «The helper did
  not answer, and the window is connecting to it again» stayed over the
  window after the helper answered again. Once it is back, the notice turns
  green and says that what you pressed while it was silent is still to be
  repeated.
- **A Codex window keeps its phone after `/new`.** `/new` and `/resume` give a
  Codex window another thread, and a phone leased under the old one stayed
  there: the guard refused the window its own phone, and the card called the
  holder ended. The lease and the tracker's tasks now follow the window to its
  new thread once Codex names it. A Codex with a server of its own
  (`--no-daemon`) is not followed: its old thread's phone goes five minutes
  later.
- **A Codex window keeps its tasks through `/new`.** Right after `/new` the
  window's first turn could be told that its own epic or task was held by
  another session, and while the helper moved the window's tasks to the new
  thread, another session could take them for a moment. The new thread now
  takes what the old one held, and no one else takes it in between.
- **A Codex window's phone is its own on both threads after `/new`.** For a
  while after `/new` the window stands on its old thread and the new one,
  and its phone, still leased under the old thread, was another's to the
  new one: `take_device` queued the window behind its own phone, and the
  guard refused its commands. The window now extends, uses and drops its
  phone from either thread, and `describe_devices` calls it its own.
- **A Codex window's `/new` is followed across a restart.** When saqlume
  restarted after Codex wrote a window's new thread down and before it saw the
  window there, it forgot the thread the window stood on before: that
  thread's tasks and phone stayed with a thread nobody runs, for any session
  to take. The thread of each window is now kept on disk, and the first look
  after the restart hands them on.
- **A tracker call from a Codex thread just started says to try again.** Until
  saqlume first sees a window on a thread `/new` or `/resume` just gave it, a
  few seconds at most, the thread's tracker calls are refused, and the refusal
  told the agent to open the conversation in a saqlume window, where it already
  was. It now says to try again in a few seconds.
- **The guard no longer sends Codex without saqlume's server to
  `take_device`.** Codex starts the MCP servers its configuration lists, so
  with no `saqlume` server there a session has no `take_device`, and the guard
  still told it to take the phone first. Such a session now uses a free phone
  without a lease and is told to ask you for a held one, as Claude Code without
  the server already was.
- **Reinstalling Codex's hooks no longer asks to trust them again.** Codex
  remembers a trusted hook by its place in its file, and **Install** and
  **Repair** wrote saqlume's hooks after everyone else's, so Codex asked to
  review them again. They are now written back where they stood.
- **A phone handed from the queue stays a hand-over across a restart.** The ten
  minutes the first in the queue gets to ask for a phone were kept in memory
  only; after a restart of saqlume its first ask kept the ten minutes instead
  of starting the term it asked for. They are now kept with the lease.
- **The guard reads more commands.** `env -iS` and other letters run together
  with `-S`, a phone name written with any apostrophe, and an empty `-d ""` are
  read as the shell reads them. A command naming no phone is refused while a
  lease stands and saqlume has not yet listed the phones since it started. The
  hook program reads the command within the guard's second too, and a build
  named by a symbolic link is read where it points.
- **Devices no longer shows a phone that is gone.** Two lists of phones asked
  side by side could arrive in the wrong order, and the older put back a phone
  already unplugged until the next look; the queue in a card no longer lists
  sessions that ended or stopped waiting. A lease the helper could not write is
  tried again within seconds.
- **VoiceOver says what the tracker's controls are set to.** The ticks of the
  filter and of the order say whether they are ticked, **waiting for you** and
  the closed releases whether they are on, and the rows, those of the Archive
  too, are buttons.
- **VoiceOver reads the text in sight.** In the Conversation, in files and in
  tasks it had none to read, or the one shown first; now it follows the
  scrolling.

## [0.5.0] - 2026-11-16

### Added

- **History.** A session's conversation hangs over its console: your prompts
  and the agent's answers one after another, with the task and the steps the
  session reports about itself. A strip along the console's top opens it, as
  ⌘Y and **View → History** do; it comes down over the console without
  shrinking it, and a drag on the strip sizes it. **All**, **Summary**,
  **Tasks** and **Prompts** choose what it shows. Its first open asks whether
  conversations are kept in memory only, the default, or on disk;
  **Settings → Conversation history** changes it later.
- **The summary under the console.** What the session works on and its
  current step, which the agent writes itself with saqlume's `set_summary`
  MCP tool, your last message to it and its answers since. ⌘I and **View →
  Summary** fold it and open it again. At the end of a turn the agent may
  leave suggestions there: a click sends one as it is, a Command-click puts it
  into the prompt for you to finish. In Claude Code and Codex a hook at the end
  of a turn sends a session back once when it has not passed its suggestions
  since your last message.
- **A status bar along the bottom of the window.** The name and state of the
  session in the centre on its left; on its right the incidents, your agents,
  keep awake, the closed lid, the helper's link, memory, the processor and
  heat. Keep awake opens the menu of the sleep modes, and the red robot of the
  closed lid switches the hold. Right-click the bar to show or hide each part.
- **Terminals without an agent.** **File → New Terminal** (⌘T) opens your login
  shell in your home folder in the centre of the window, with a row under
  **Terminals** in the Agents block; **+** in its card opens another in the
  folder its shell stands in.
- **Open a session's folder in a code editor.** The **</>** in a session's
  card, and ⌘O or **File → Open in Code Editor** in its console, open the
  folder in an editor of the VS Code family: Visual Studio Code, Cursor,
  Windsurf, VSCodium or Antigravity IDE. **Settings → Code editor** picks
  which, or asks each time.
- **A log to send with a problem.** saqlume writes the window's errors with
  their stack traces to `~/Library/Logs/Saqlume/`, a week of launches, your
  home folder as `~` and nothing you or an agent said. **Help → Save Log…**
  gathers it into one `saqlume-log-<date>.jsonl.gz` and shows it in the
  Finder; the file also carries the helper's own log, without names or
  folders, and macOS's reports from the last week if saqlume, its helper or
  its hook crashed. **Help → Show Log in Finder** opens the folder.

- **A map of the History.** A strip two characters wide on the History's
  right, on the status bar's ground and edged on its left in the panels'
  dividers' colour, marks the session's task (`set_summary`) with a thin
  green line across it and each step with a green dot in its middle; a step
  said with its task, or a step after a step, is left out where the two
  would run together; a conversation with neither has its prompts marked
  across it in the text's colour. A frame in the History's colour shows
  the part in sight. A click on a mark brings its entry to the top of the
  part in sight, a click or a drag elsewhere moves the part in sight there,
  and the mark under the pointer turns a line in the frame's colour and
  shows its first line.
- **A session is reminded of a stale "now" line.** A session that has said
  what it is doing with `set_summary` and keeps working is reminded, before
  its next Bash command, when it takes up a step of its task list and does
  not say so within a minute, or when its line has stood for ten minutes
  since the line, your last message or the last reminder. The reminder
  that came with your messages did not reach a session working on alone.
- **Take a phone back from a session.** The card of a phone a live agent
  session holds offers **Take now**, **Ask to hand it over, take it in 5 min** and
  **Ask to hand it over, next in line in 5 min** in place of **Release**. Take now ends the session's lease at once;
  the other two give the session five minutes to finish, then the phone is
  yours or the next in line's. saqlume types a note about it into the
  session as your prompt, where a press on its row would open it, and the
  guard hands the note to the session before its next Bash command. A
  session in the queue gets one from the guard when the phone becomes its.
- The card of a worktree whose folder is gone has a bin that forgets it. Git
  forgets that one record and keeps the branch; `git worktree prune` forgets
  every gone folder at once.
- **Android or Apple at a glance.** While the Devices block lists phones of
  both platforms, each row has a second sign after its state: Android's robot
  head for an Android phone or emulator, Apple's apple for an iPhone or a
  simulator.
- **An iOS simulator can be leased.** A booted simulator is taken like a
  phone, by its UDID or by its name when no other simulator or iPhone has it,
  and the lease is kept under the UDID. The guard reads `xcrun simctl`
  commands, `booted` among them, and `xcodebuild -destination` with `id=` or
  `name=`. In the Devices block a booted simulator has a row with the
  emulator's sign, and a press on it brings Simulator to the front; a stopped
  one keeps a dimmed row while it is leased or pinned, and the triangle in its
  card boots it and opens it in Simulator. Its card says
  "simulator · ready · iOS 26.5".
- **Session names in cards are links.** Every card that names a session —
  the holder of a phone, a process's session, the session another one was
  started from, the agents in a worktree — puts the sign of its program
  before the name, Claude's or OpenAI's, and a press on the name does what a
  press on the session's row does. A phone's holder wore its row's state
  before; it wears its program now.
- **Words in cards can be selected.** Drag over a card's words to select them
  and copy them with ⌘C. Links in a card keep the hand.
- **Orphans in the Processes block.** A process an agent session started
  whose parent has ended — launchd took it in, and nothing waits for it —
  stands at the bottom of the list under a line named **Orphans**, idle ones
  too: the list used to show busy processes only, and an idle orphan never
  appeared. Its card says what standing there means. The helper keeps which
  session started each process in its database, so an orphan is still known
  after the helper restarts; a process that lost its parent before this
  version is not.
- **Pin an emulator to the Devices block.** The pin in an emulator's card
  keeps its dimmed row once it is closed, leased or not, so it can be started
  from the panel; the row goes when the pin is taken out and no lease holds it.
- **Show an emulator's window, or start it.** A press on the row of a running
  Android emulator brings its window to the front, unless it was started with
  `-no-window`. A closed emulator that is leased keeps a dimmed
  row in the Devices block, "emulator · stopped" in its card, so its lease can
  be seen and released; the triangle in its card starts it with its window,
  and the row says it is starting until adb lists it.
- **An Android emulator can be leased.** A running emulator is taken like
  a phone, by its port (`emulator-5554`) or its AVD name (`Pixel_4`), and the
  lease is kept under the AVD name, so it stays with that emulator when it
  starts again on another port. Its row in the Devices block has a sign of its
  own instead of Wi-Fi and goes by the AVD name with spaces (`Pixel 4`), and its
  card says "emulator" where a phone says how it is reached. A lease a previous
  build kept under an emulator's port is dropped when the helper starts.
- **Phone lease.** Agent sessions take a test phone, extend the lease, give
  the phone back and queue for it with three MCP tools (`take_device`,
  `drop_device`, `describe_devices`), listed to every session. A guard in the
  hooks of Claude Code and Codex makes a session take the phone first: without
  a lease a command that touches a phone is refused, even on a free phone, and
  only installs and uninstalls go through, onto a held phone only when its
  holder named other apps. A target saqlume cannot lease (a name no phone
  goes by) is not guarded, and while monitoring is off every command
  goes through. The guard in Codex has not yet been checked on a live session.
  The Devices block shows a padlock and the end time on a held phone, and its
  card tells who holds it and who waits; **Take** and **Release** there are
  yours. Leases are kept in saqlume's database. agy has neither the guard nor
  the tools. Codex asks you to trust the new hook once, in `/hooks`. After
  updating, the hook settings ask for **Repair** («the phone guard is
  missing») until **Repair** or **Install** is pressed.
- **Lease journal.** A phone's card in the Devices block lists, under
  **Without a lease**, the last five installs and uninstalls the guard let
  through for an agent session that did not hold that phone: the time, the
  command, the app and the session. saqlume keeps the last 20 for each phone,
  for seven days; installs from outside agent sessions are not seen. The name
  of the agent session holding a phone wears the sign of its row, and a press
  on the name opens that session, as a press on its row does.
- Blocks of the panel can be carried with the mouse by their heading: put
  one down over or under another block, on either side, under the agents,
  or below the last block of a side. A copy of the heading shows where it
  will go. A click on the heading still opens its page. Held near the top
  or the bottom of a side, the carried heading scrolls the side's list; so
  does the carried heading of a section of the agents.
- **View → Signs → Robots / Cups.** Cups draw the states of a session, the
  eyes of the Sleep block, the status item and the Dock icon in place of the
  robots, with the same motion where the robot moves. The choice is kept with
  the window's layout; robots are the default. The Dock shows the cup only
  while saqlume runs; Finder and notifications keep the app icon.
- A background conversation of saqlume's that waits for you can be restarted
  under another login from its card: the person button opens the logins,
  and the one picked unloads the conversation and wakes it signed in with
  that login. While a turn goes the button stays, dead, and a turn that
  starts while the menu is open leaves the conversation alone. On an unloaded
  conversation the button only changes the login and leaves it unloaded. «+» on a session
  now offers the logins too, the session's own chosen.
- A session's card says which version of its program the session runs,
  right after the program's name: `Claude 2.1.312`. An unloaded
  conversation's card names the version that last ran it.
- ⌘1 and ⌘2, also in the **View** menu, open the Overview and the Alerts.
  Pressed in a session, the key remembers it, and the same key again brings
  the session back. ⌘, does the same for the Settings.
- A press on the row of the session in front of you opens its card when the
  card is closed, and so does a second press on a row you just pressed; the
  session is in front already.
- A section of the Agents block can wear a colour of a set of grey and twelve:
  its ground, the band under its heading, its name, its sign and the buttons on
  its heading. A section is grey until you pick one, and a section inside
  another takes its parent's a shade apart. The circle on a section's heading
  opens the set, and **As it was** takes your pick away. Sections lose their
  frame and stand further apart. The quiet words of a row, its name a little,
  the marks of rows that ask nothing and the count of the hidden ones lean to
  their section's colour. A session's card stands on the ground its row stands
  on, a section inside another's included, and says its quiet words in the
  row's colour.
- An agent in a background session can ask saqlume for what such a session
  lacks. `capture_screen` takes a PNG of the main display, or of one app's
  window, which the agent names, with part of its title when the app has
  several, into `~/Library/Application Support/Saqlume/captures/` (the newest
  20 are kept); `describe_app` says which build of saqlume runs and since
  when. saqlume takes the picture with its own Screen Recording permission.
  **Settings → Agent requests → Screen pictures** chooses **Ask each time**,
  the default, **Always allow** or **Always deny**; asked, a plaque names the
  session and what it wants pictured, and the agent waits up to two minutes.
- An agent can ask saqlume to run a command for it with `run_in_app`, and the
  window, not the helper, starts it, so the command gets what macOS has
  allowed the app — the local network above all, which a background session
  cannot reach. Only a process inside a session saqlume watches may ask.
  Unless **Settings → Agent requests → Commands from agents** says always
  allow or always deny, a plaque asks you once per session, naming the
  session, its folder, the command and the agent's reason: **Deny** or
  **Allow**, for this session, or for all sessions with **Remember the answer
  for all sessions** ticked. Neither is a default button and the plaque takes
  no focus; a press elsewhere on it opens the session. While the window is
  out of sight the plaque stands in the top right corner of the screen.
  Whenever a request waits, the window open or hidden, a white dot in the
  menu bar icon's other corner says so. The agent hears `awaiting_owner` at
  once and asks `describe_run` for the status, the exit code and the output
  file under `~/Library/Application Support/Saqlume/runs/`; `stop_run` sends
  the command SIGTERM. The settings card lists the last 50 runs.
- `scripts/saqlume-ask.py` asks the helper one question from a shell and
  prints the answer as JSON, and the project skill
  `.claude/skills/saqlume-agent-tools/SKILL.md` tells agents which questions
  to ask freely, which only with the owner's word, how to capture the window
  and run a command through it, and what a background session should not try.
- A running Claude Code background conversation has two buttons on its row
  instead of the red power sign. The red stop square, a new sign, asks once
  and unloads it with Claude Code's own `claude stop <job>`: a turn in
  progress is cut off, which the question says when one is going, the
  conversation is kept up to that point, and the row turns unloaded and is no
  longer watched, as a stop from saqlume left it. The bin deletes it in one
  go, asking once, with `claude rm <job>`, which stops the job first. To end
  a conversation completely you used to stop it, wait for the row to turn
  unloaded and only then delete it. A session with no Claude Code job keeps
  the red power sign.

- Every button on a panel row says what it does when the pointer rests on
  it for a moment, the way the buttons on a block's heading already did:
  stop, unload and delete, watch and tag a session, pin and stop a process,
  repair the hooks, and the buttons on phone rows.

- Saqlume runs as a single copy. A second copy started while one is running,
  such as a build from another folder, brings the running one's window
  forward and quits. Two copies used to open consoles of the same
  conversation, and the session's row then belonged to whichever opened
  last: hatched as someone else's terminal in the other window, and a press
  on it raised the other copy.
- A session that a Claude Code plugin started names that plugin on its row
  in the Service section, ahead of the session's own word and in yellow:
  `claude-mem: observer-sessions`. Its card reads "started by the plugin
  claude-mem" instead of naming the runtime the plugin runs on, `bun`. The
  helper reads the plugin from where Claude Code keeps what it installs,
  `~/.claude/plugins/cache/<marketplace>/<plugin>/…`, looking up the process
  tree past a shell, and sends it as `parent_plugin`.
- A Claude Code session renamed with `/rename` in its window before it went
  to the background keeps its name in the panel. Claude Code 2.1.302 writes
  such a name into the conversation only, so the background job goes by its
  eight digits, and restarting it does not bring the name back. The row now
  goes by the name you gave, in yellow, and its card says what happened and
  what to type: `/rename <name>` inside the session, which gives the name back
  to Claude Code too. This also covers a window renamed before its first
  prompt, which Claude Code sends to the background as a new conversation.
- A new Claude Code session starts from the window. **+** in the heading of
  the Agents block and ⌘N (**File → New Session…**) open a folder picker at
  the home folder; **+** on a folder's heading, **+** on a section of the
  owner's and **File → New Session in Folder** (the ten folders worked in
  lately) open it in their folder, and a session started there from a section
  goes into it. A session working in a folder other than its heading's has its
  own **+**, which skips the picker and takes that session's folder and
  login. A dialog then asks for the name, the folder's name with -2, -3 when
  a session of the folder has it, selected whole, and, with several logins,
  for the login: the one the folder's sessions use, none when they use
  several, the folder's last one from saqlume when it has no sessions.
  **Start** runs `claude --bg --name=<name>` in a console of the centre, and
  Claude Code asks about trusting the folder in that console. Once the
  session is in the background, the same console attaches to it, and the
  centre keeps it as it keeps any conversation. A launch that fails keeps
  Claude Code's own words on the screen, with how it ended under them,
  **Try again** and **Close**, which brings back what the centre showed
  before. The logins are seeded once from `~/.claude-auth-*` with the shared
  one, and **Settings → Launch** adds, removes and hides them; **Add
  login…** opens the picker in the folder the logins share. A login's word
  comes from its folder's name, as on the rows.
- A Claude Code conversation whose process was taken away is still a row.
  Claude Code unloads a background conversation after eight hours at rest and
  keeps it as a job, which `claude agents --all` lists; the panel now lists it
  too, in the folder it works in, called «unloaded». It stands as bright as a
  session waiting for you, its sign a white ghost with a yellow lamp, among
  the waits you have already seen: it goes on the moment you bring it back.
  One you stopped from saqlume is not watched and stands quiet, last in its
  section. It calls nobody, keeps the Mac awake for nothing and has nothing
  to stop. Its card says how its last turn went, when it was unloaded and the
  two commands that bring it back, `claude agents` and `claude attach <job>`.
  A section you moved it into and a silence you gave it stay with it, and the
  section goes with the conversation to the process that brings it back.
- A conversation Claude Code unloaded can be deleted from its row. The red bin
  where a live row has its stop asks first, then runs Claude Code's own
  `claude rm <job>`, and the row leaves the list; a console on it in the centre
  gives way to the Overview. A worktree with uncommitted changes or unpushed
  commits stays, and saqlume shows what Claude Code said about it, as it says
  when Claude Code could not be asked or did not answer within 30 seconds.
- A row whose session runs in a terminal outside saqlume, one no console of
  saqlume's own holds, stands hatched across, over its highlight too when you
  are working in it. saqlume can bring that window forward but cannot show
  the session itself.
- A console of saqlume's own, in the centre of the window. A press on a Claude
  Code conversation no terminal shows, running in the background or unloaded,
  opens it there, where Claude Code's own `claude attach` draws it, and a click
  on its banner brings the window forward with it. Each conversation has a
  console of its own, and the ones out of sight keep running, so going back to
  one is instant. Up to ten stay open: an eleventh lets go of the one shown
  least recently. A conversation let go carries on in the background, as after
  Ctrl+Z; stopping watching its session and quitting saqlume let it go the same
  way, while closing the window keeps every console, and watching it again
  opens it as a press on its row does. When the viewer leaves by itself —
  Ctrl+Z in the console, `claude stop`, `claude rm` — the console says
  «The conversation is closed» and offers **Connect again**; one that could not
  start says why and offers **Try again**. `←` opens Claude Code's list of
  conversations in the same console, and a press on the row of the one you left
  that way brings it back. While the centre shows a console, the conversation's
  row is lit as the row of the terminal you are in is, the window's title names
  the conversation, and sitting in it counts as having seen it; after a restart
  the centre shows it again while the conversation is still there. Links are
  links, as in other terminals: the text with the address behind it, opened by
  Command-click, rather than the address spelled out in brackets. A path to a
  file is a link as well: Command-click on `docs/handoff.md:12` opens the file,
  found from the folder the conversation works in, and a word in brackets
  inside a name, as in `2026-10-17[2]-report.md`, is part of it, while a stop
  or a comma that ends the sentence right after the path is not. A path that
  Codex broke over two or three lines itself, after a hyphen, opens whole from
  any of its parts when the whole names a file. An HTML file opens in the
  browser. Shift-Return
  starts a new line in the prompt, Command-Left and Command-Right go to the
  start and the end of the line, as in any text field of a Mac, and Command-C
  and Command-V copy and paste. The console wears the theme chosen in
  saqlume's settings rather than the system's, and shows no scroll bar: Claude
  Code draws on the alternate screen, which has nothing to scroll.
- A project terminal under each conversation's console, below a grey strip that
  says **Terminal**, on a ground darker than the console's. ⌘J or **View →
  Terminal** opens your login shell in the session's folder with the keyboard
  in it; the same key moves the focus to a shell already open, and hides one in
  focus. A press on the strip opens or closes it; the strip drags to size it,
  the closed one opens where it is let go, and the open one dragged below three
  rows closes. Each session remembers whether its terminal was open and how
  tall, across restarts. zsh, bash and fish keep a history per session, so ↑
  brings back this session's commands and a new session starts with none, and
  every command the shell keeps also goes into the project's history, shared by
  the repository and its worktrees. ⌘↑ at the prompt shows it filtered by the
  line being typed, and Ctrl-R stays the shell's own search. A choice replaces
  the line and never runs it. While the project's history has commands, a faint
  first line above the prompt names both keys, ↑ for the session's history and
  ⌘↑ for the project's, or says the session's own is empty. `exit` closes the
  terminal; the next press starts a new shell. The shell gets the nine
  variables a terminal of the system gives it, `PATH` as saqlume got it, and
  builds the rest from your own files.
- While a command runs in a project terminal, its console is not let go for
  an eleventh, and quitting saqlume or stopping watching its session asks
  first, naming each session and what runs in it, with **Cancel** the default.
  A window that does not answer the question within three seconds quits all
  the same.
- Until the helper first connects, the sessions block asks `claude agents` for
  Claude Code's background conversations and lists them, so a console opens
  from the first second. The list goes for good with the helper's first report,
  and it never reads what a conversation says.
- `claude agents` and `claude attach` have rows of their own, as what they are.
  While one stands in Claude Code's list of conversations, or in a conversation
  saqlume cannot tell, it is a row in the folder it was started in, as bright
  as a live one, called by the command it was started as, with a blue window
  holding a list for its sign. It is never at work, calls nobody, keeps the
  Mac awake for nothing and has no buttons: a press brings its tab forward,
  and in a conversation it says «in a conversation». Stopped by Ctrl+Z, it
  says «stopped» instead, and its card says that `fg` in the same tab brings
  it back. While it shows a conversation saqlume can tell, the conversation's
  row has the tab, and the view has no row.
- An Android phone is called by the name it goes by: its row says «Galaxy A55
  5G» rather than `SM_A556E`, and its card under the pointer adds the maker,
  the model and the Android it runs — «Samsung Galaxy A55 5G», «SM_A556E ·
  Android 16 · API 36». A phone nobody named goes by the name it is sold
  under, or by its model as before. saqlume asks the phone once, on the cable
  and on Wi-Fi alike, and keeps the answers with the remembered address, so a
  phone that has gone is still called by its name. An address remembered
  before this learns them at the next press that reaches the phone.
- An iPhone that Xcode finds ready and `flutter devices` does not list says
  so: the row wears the outlined error and its card reads «not in its device
  list right now — Flutter will not see it». Flutter takes its list from
  `xcdevice`, which can disagree with CoreDevice for minutes after the Mac or
  the phone changes networks; saqlume now asks both.
- Hooks that need repair are said outside Settings, the way a hook awaiting
  trust already is: once in a notification, by a row in the panel's Alerts and
  by a yellow menu bar icon. After an update the published hook bridge is
  older than the new build, and until now only the Settings page said so. The
  row carries a wrench that repairs the hooks of every agent in one press; a
  press on the row itself opens Settings scrolled to the agent hooks.
- A **pair** button on the row of an iPhone that Xcode reaches but has not
  paired with — the phone whose card says «not paired — Flutter will refuse
  it». It does what Xcode's Devices window does, through CoreDevice. A phone
  that already trusts this Mac is paired in a fraction of a second; one that
  does not asks its owner first, and the row says to look at the phone.
- Tags of your own for the sessions in a project folder — «regression», «next
  sprint», «urgent bugs». The sessions wearing one tag stand together in a
  section of the Agents block under its name. A button on a session's row
  opens a menu of the folder's tags: put one on the session, take it off, or
  start a new one, which opens Settings at the new Agent tags card with the
  folder chosen and puts the tag on the session once it is made. The card
  lists your tags by folder, renames and deletes them; deleting one sends its
  sessions back to the folder. A tag nobody wears is not drawn, and stays in
  the menu. Arrows in a section's heading move it above or below its
  neighbours, so sections need not stand in the order of their names. A
  section's name is written in the colour of who made it: teal for the panel's
  own — a folder, and what programs started — and blue for a tag of yours.
- A section of the Agents block can be hidden. Point at its heading and press
  the crossed-out eye: its sessions stay as they were, and the section leaves
  the panel until one of them calls you — then its name comes back with the
  row that calls, and nothing else of it. The control in the block's heading
  that put away the sessions you stopped watching puts away the sections you
  hid as well, and counts both. While it shows everything they stand where
  they stood, faded, each with a button that brings it back.
- A third, smallest size for the panel's Charts block: the small charts with
  no times under them, and the stepped charts (network, swap, lid, heat) half
  as tall again in rows that hold no chart of values. The ten-minute lines
  stay, and the right edge is now. The control in the block's heading steps
  from the full height down through the three and back to full.
- Two views for the panel's Agents block, and one control for them: every
  session, and without the ones you stopped watching and the sections you
  hid. A section with nobody left in sight goes with them. The control in the
  block's heading is the button of the Charts and Processes blocks: a press
  switches between the two. Beside it stand the numbers of what is out of
  sight now — the sessions at work under the robot, green with its yellow
  lamp as on their rows, the ones you put away under the crossed robot — and
  none while nothing is.

### Changed

- A long conversation opens in the History at its end at once: the lines
  above are laid out a little at a time after it shows, and what is in
  sight stays where it is while they come. A conversation of some 1,800
  entries laid all of its lines out first.
- The Settings and the Overview open scrolled where you left them, rather
  than at the top. The Alerts still open at the top.
- The frost line round the Agents block while it holds still stands a point
  off its sections on both sides; it used to touch them by the divider. The
  divider between a side and the centre is a point narrower to make room.
- A section inside another in the Agents block is a thin line of its colour
  round what it holds, with no ground of its own and no band under its
  heading.
- A session working in a git worktree is offered the tags of the checkout the
  worktree belongs to, and stands under that checkout's tag once it wears one;
  **New tag…** on its row makes the tag there.
- A folded section of the Agents block says how many of its sessions it keeps
  out of sight, as «+3» after its name: all of them but the ones calling you,
  which stay under its heading.
- The row of the session you are working in stands on bright blue to a
  little short of its right side, so it no longer blends with the bands under
  the section headings, in a thin line of the same blue round the whole row.
  The mark stands in a room of the section's ground cut out of the blue and
  rounded like the line, where its colours read, and the name, a quiet
  session's too, and the right edge are in two dark blues.
- The sleep modes say what they do to sleep: **Sleep allowed**, **Awake until
  tasks end** and **Keep awake**.
- Opening Saqlume by hand, from the Dock or the Finder, brings its window to
  the front. A launch at login still leaves the focus where it is.
- A Claude Code conversation open both in a Saqlume console and in another
  terminal stays Saqlume's: its row is not hatched as another program's,
  and a press opens the Saqlume console. It used to belong to whichever
  terminal opened it last.
- The app's icon in the Dock and Finder is the panel's robot now, cream with
  a yellow lamp on the green plate, where a cup with a prompt and steam
  stood.
- A row of the Processes block names the session the process is the work of,
  in yellow and ahead of the program: `skills: grep`. Before, only its card
  did. An agent's own process, `claude` or `codex`, now goes by its session
  too, in the row and in the card.
- saqlume is one window now, with a Dock icon. The floating panel and the
  dashboard window became its two sides and its centre: your sessions on the
  left, the other blocks on the right, and the Overview, the Alerts, the
  Settings or a conversation's console in the centre. The layout — which block
  stands where, the widths, the folded sides and what the centre shows — is
  kept by the app and comes back after a restart; the panel's arrangement is
  taken over once. Each block has a ⋯ that moves it to the Agents panel or
  another tab, and the mouse carries it by its heading. The status item raises
  the window, and its first item is **Show window**.
- The menu bar icon is the panel's robot, drawn as a session's row draws it
  and in the same colours, standing still on the dark ground of a panel
  section. It says what your agents are doing, the loudest of them: asleep
  while none of yours is at work, green with its yellow lamp lit while one
  is, yellow with its antenna bent when one waits for you and you have seen
  it, orange and ringing when one is calling you. Sessions a program started
  and the ones you stopped watching do not count. A dot in its lower right
  corner is the state: green when all is well, orange for a warning, red for
  a critical incident, grey while the helper is not connected. Agents at work
  no longer turn the icon blue. The ground brings its own contrast to any
  wallpaper and to a light or dark menu bar. The tooltip says both in
  words.
- The panel's, the window's and the menu's own buttons are drawn in the hand
  of the app's icon too. The buttons that dock the panel at an edge are a
  window with a strip down that edge; a block's size control is two chevrons,
  apart where a press makes the block larger and together where it makes it
  smaller. The window's rail wears the icon's cup for the overview, a warning
  triangle for alerts and sliders for settings. In the menu bar's menu the
  details wear a window with its rail, the settings the same sliders and the
  way out a power sign. The panel's last glyphs follow: data no longer fresh
  is marked by a clock; the hooks' repair wears
  the wrench of an iPhone's preparation; and the menu that moves a session
  ticks its section with the tick of a session seen and offers a new tag
  with a plus. An incident's row keeps its coloured circle, the one the
  Telegram bot uses. The window follows: its notices, its alerts, the
  explanations of its charts, copying, renaming and deleting a section and
  dragging a block wear signs of the same hand, in rings where the window
  had a family of rings, and a stale window wears the panel's clock. No
  glyph of the Material set is left in the app.
- Killing a session from saqlume stops watching it too, as **Stop watching**
  does, before the first signal goes out. A conversation Claude Code keeps
  after the kill is then not mistaken for one it unloaded for its time. A kill
  the helper refused leaves the session watched, and a session you had
  stopped watching keeps that. A session stopped outside saqlume is still
  watched.
- A session's row wears a robot, the one of the Sleep block's **While agents
  run**, and the robot moves. At work it blinks both eyes, a
  yellow lamp on its antenna; calling you, rings flash twice beside the
  antenna; waiting for you, it swings its bent antenna from right to left and
  back; asleep, it shuts its eyes; ended, its antenna is broken off; unloaded,
  it is a ghost; and suspected stuck, its antenna is a hook and now and then
  its picture breaks up like a television losing its signal. A background job
  shows the robot at work in a terminal's window. Rows of one state blink out
  of step. The Sleep block's modes are robots too: asleep with its eyes shut,
  the robot at work, wide awake with big eyes, and shut flat like a closed
  laptop for the lid.
- The sections of the Agents block stand four points from the panel's edges,
  nearer than the rest of the panel at eight. The ground of the row you are
  working in runs from frame to frame of its section, while its name stays in
  line with its neighbours.
- An empty Alerts block is one line: «Nothing open» stands at the right end
  of its heading's line, where a row's value would, rather than under it.
- The panel's Agents block stands in sections by folder. A folder that holds two
  of your sessions or more is a section on a ground of its own, framed in a thin
  grey line, inside the section of the folder above it, with as much room under
  the last section inside as at its sides. The sessions no such section holds
  stand in a section of the folder holding all of them, beside the others
  rather than around them, so that no session with a folder stands outside one.
  A call rises to the top of its own section, and a folded section keeps its
  calls in sight; a call under a tag of yours inside a folded folder
  stands under that tag's name. The sessions you stopped watching no longer
  stand under a heading of their own: each stands last in its section with a
  crossed-out bell, and a control in the block's heading hides them all. While
  they are hidden a heading counts them apart — «my (2+3)» is two sessions in
  sight and three put away — and a section keeps its heading for them, with one
  session in sight or with none. Before its name a folder's section wears a
  folder, the section of a tag of yours the tag's sign, and the sessions a
  program started a gear. The row of the session you are working in stands on
  a pale blue, the blue of your tags, rather than on a grey one step off the
  sections' own.
- The marks of the panel's Agents block are drawn in the hand of the app's
  own icon rather than taken from Material's set: a session at work wears the
  icon's coffee cup with its steam, in grey,
  one calling you that cup solid with two rings going up from it,
  in a warm white, one waiting the cup upside down with its prompt turned
  all the way round and its last drop falling, the drop a cream, one asleep
  the same duller, one that
  has ended the same in grey, one you stopped watching the working cup
  crossed out with a brighter line, one the helper suspects is stuck
  a question mark, and one holding a job the working cup, small, inside
  a terminal's frame, or the calling cup with its rings once the job
  calls you. The buttons on a session's row are drawn
  in the same hand:
  a tag to put one of yours on it, a tick to say you have seen it,
  the crossed cup to stop watching it and a power sign, in red, to stop it.
  On a row of the Processes block the stop button wears that power sign too,
  and the pin is drawn the same way: a tilted pushpin, outlined while the
  program is not pinned and filled once it is.
  The number beside the Agents heading's control for the sessions you
  stopped watching wears the crossed cup too. A section's heading is drawn
  the same
  way: arrows to move it, a shut eye to hide it and an open one to bring it
  back, and a chevron that folds it. The Sleep block's modes are drawn
  the same way too: a moon to let the Mac sleep, a robot to keep it awake
  while agents work, and a sun to keep it awake always; and the lid button
  is a shut laptop whose lid is a robot's face. The Devices block follows:
  a plug for a phone on the cable, two arcs over a dot for one on Wi-Fi,
  either crossed out once it has gone, a padlock for a phone that does not
  trust this Mac and a warning triangle for one that does not answer; on
  its rows a cross, a solid triangle to start the adb server, two sheets
  to copy a name, a link to pair an iPhone and a wrench to prepare it,
  a magnifier to look for a remembered phone again and, in red, an eraser
  to forget one. Its marks are coloured as the agents' are: the link
  in the green of work, the padlock in the orange of a call, the warning
  in red, and a link crossed out stays grey, quieter than its line, as the
  crossed cup of a session you stopped watching.
  The green of work
  is one colour in both themes now, a lighter step of the icon's own.
- A block that holds its rows still under the pointer says so with icicles
  rather than a snowflake beside its heading: a cluster hangs from its frame
  at the top right and another at the bottom left, over the block below,
  which does not move for them.
- The panel's hover cards are opaque: the rows under a card no longer show
  through it.
- The Devices block lists the phones on their link first, Android and then
  iPhone, and the ones it only remembers under them.
- The sleep switch is no longer a block: the keep-awake robot in the status
  bar opens a menu of the three modes, the one in force ticked, and **Hold a
  closed lid too** under a rule, with how long the hold may stand; it no
  longer says «No limit» when the hold has none. The closed lid is a robot of
  its own beside it: red while it is held, and a press switches the hold.
  **Settings → Stay awake** keeps the same choices.
- The panel's menus, a block's ⋯ and the sleep switch's, are drawn at a
  desktop's size: a line of small print to each item, as in the menu that
  moves a session into a section, rather than Material's 48-point rows. The
  rule between their groups is drawn bright enough to see.
- The hook bridge repairs itself. After an update the published bridge is the
  previous build's, and the helper now republishes it — when it starts, and
  when the app is replaced under a helper that goes on running — for the
  agents whose hooks are installed and for no other. The notification, the
  row in Alerts and **Repair** remain for a repair that failed and for
  entries that are not what this build writes.

### Removed

- The panel's buttons that put it against an edge of the screen, and the
  dashboard's rail of sections: the window's sides and its «View» menu do
  their work.
- The menu bar's menu no longer has «Made-up charts».
- The copy button in a device's card. The name `flutter run -d` wants stands in
  the card's words, which can be selected and copied.

### Fixed

- Switching consoles no longer freezes the window, buttons' ripples and all,
  while macOS's file event service (`fseventsd`) is busy. The window
  watches folders for the Git, Worktree and To Do blocks from an isolate of
  its own, and keeps a watch it let go of for a while, so switching back to
  a console just shown starts none.
- A leased phone that no list in the Devices block has, such as an Android
  phone off its cable or an iPhone the block was told to forget, keeps a
  dimmed row while the lease lasts. Its card shows the lease and can release
  it. Before, such a lease could not be seen or released from the panel.
- The end of a lease shows its day when it is not today: "until Nov 7 01:10"
  rather than "until 01:10", which read as an hour already past.
- "Held: … until …" on a phone's card is one sentence to translate, not two
  pieces put together.
- Two To Do tasks with the same words each keep their own sent mark. A mark
  now follows its task's line, even when the file changed while the To Do
  block was closed.
- Editing the second of two To Do tasks with the same words no longer
  rewrites the first one when a task is added above it from outside. The
  field closes and writes nothing, as it does for any task that moves.
- Escape while an input method is composing in a To Do field belongs to the
  input method. The field stays open, as it already did for Enter.

- An agent that asks for a phone just after the helper restarts, before its
  session's id is known, is told to ask again after its next step. It used to
  be told that it was in no session at all.
- A Claude Code session that runs without Saqlume's tools — the server taken
  out of its configuration, or started with `--strict-mcp-config` — can use a
  phone nobody holds. The guard used to tell it to take the phone with a tool
  it did not have, and every phone stayed closed to it. A phone someone else
  holds stays closed, and the refusal now sends it to you.
- A phone on the network whose serial could not be read — it dropped off
  mid-question, or did not answer in time — is asked again half a minute
  later. It used to stand under its address for as long as it stayed listed,
  and a lease taken over the network and one over the cable could name the
  same phone twice.
- A phone that did not answer who made it, its name and its Android — it
  dropped off mid-question, or did not answer in time — is asked again half a
  minute later. Its card used to stand without them for as long as the phone
  stayed connected.
- A Claude Code session keeps the phone it leased after `/clear` and
  `/resume`. The same process goes on under a new session id, and the lease
  and the place in the queue stayed with the old one: the guard refused the
  session its own phone and the card said the session had ended. They follow
  the process now, within a few seconds of the command.
- The yellow notice that the helper is not answering, and the faded panel with
  it, wait five seconds before they show. On a busy Mac the window gives up on
  a slow answer and is back with the helper a moment later, and the notice used
  to blink over the console for that moment and shake its text.
- A background Claude Code conversation you unload stays in the Agents block:
  its unloaded row stands on the scan its session's row goes. For one scan it
  had no row at all, five seconds on a quiet Mac and up to a minute on a busy
  one.
- A conversation brought back from the unloaded ones while the pointer rests
  on the Agents block takes the place of its old row. A second row of the same
  name used to appear beside it, and the old one stayed as a ghost.
- A background Claude Code conversation that is being unloaded stays in its
  place until it goes, and so does one whose process a scan missed, as the
  first scans after the helper restarts do. Such a row lost the job it runs
  for a few seconds, and stood hatched as somebody else's at the very end of
  the Agents block.
- The line between a side and the console stands at the console's edge. It
  stood in the middle of the strip the pointer catches, and a thin band of the
  side's colour showed past it on the console.
- A fold of the Agents block's top heading stays with that heading. The top
  heading is the folder every session shares, and a session started outside
  it makes the folder a section around them all instead. That section used to
  come folded by the heading's fold, and the sessions seemed gone. Folding,
  hiding and ordering the top heading now go by a name of their own, and a
  fold made on it before this version does not carry over.
- A background Claude Code conversation shows the login it signs in with.
  Claude Code runs such a conversation in a process it started beforehand,
  whose environment names another login or none, and hands it the login of
  the window the conversation was started from; the word beside its name now
  comes from there rather than from the process. A conversation Claude Code
  unloaded shows that login too.
- Sessions a program starts through Claude Code's TypeScript or Python SDK
  count as a program's again, as those started through its CLI SDK do: the
  observer sessions of a memory plugin had begun to stand among your own work.
- A phone that cannot be reached over Wi-Fi no longer sends you to a cable it
  is already on. When the Mac and the phone are on different networks, say
  the Mac on a phone's hotspot and the phone on the office Wi-Fi, the panel
  says so and asks you to join the Mac to the phone's Wi-Fi. A phone on the
  cable that stays silent at its Wi-Fi address after the press is told apart
  from a phone that left the network.
- A phone on Android's Wireless debugging can be disconnected from its row,
  as a phone moved onto Wi-Fi could. The adb server finds such a phone itself
  and lists it by the service it announces rather than by an address, so its
  row had no button; its card now also shows the serial printed on the phone.
  Its row wears a sign of its own, a radio, and its card says it is on
  Wireless debugging, so that the same phone moved onto Wi-Fi beside it no
  longer reads as the same row twice.
- Clicking a banner brings its terminal forward even when saqlume itself comes
  forward a moment after the click. The terminal could stay behind saqlume,
  with its tab already switched, and the panel did not mark the session's row
  as the one you were in.
- A conversation resumed under a new process (`claude -r`) keeps the tag you
  gave it. The place was kept by the process, so when the old process ended,
  the conversation stood in its folder again as if it had never been tagged.
  Now, when the old row is gone, its tag goes to the live session carrying
  the same conversation, unless you have tagged that session yourself.
- A session you stopped watching stays unwatched when its conversation moves on
  to another process: sent to the background from its window, resumed with
  `claude -r`, unloaded by Claude Code or brought back. That includes a silence
  or a tag given moments before the move, such as on an unloaded conversation
  you open right away, and a background conversation Claude Code has carried on
  under a new session id. The silence was kept by the process, so the
  conversation called you again from the new one. A silence given while the
  session was working still lasts until that work stops. The tag of a window
  that sent its conversation to the background now goes with the conversation
  also when saqlume saw the window first; it used to be lost a few seconds
  later. The settings window no longer brings back a silence that ended or
  moved while it was open.
- A Claude Code session sent to the background is one row again. Since Claude
  Code 2.1.296 such a conversation goes on in a process of its own under a
  supervisor, and the window you sent it from stays as a view of it. saqlume
  drew the supervisor and the terminal it holds as two more sessions under the
  row, did not see the conversation at all, and kept the row at «working» — the
  last word the window wrote before it was parked — for as long as it stayed
  open, holding the Mac awake. The row now says what the conversation says,
  takes its hook events and counts its processes. A background session no
  window shows has a row of its own, as `claude agents` lists it, with no
  terminal to go to. It calls you when it asks a question or when its turn
  ended where you did not see it; one that was resting when you closed its
  window, or when saqlume first saw it, waits quietly, already seen.
- `claude agents` and `claude attach` are no longer sessions. The view you
  manage Claude Code's background sessions from, and a background session
  opened in another terminal, hold no conversation of their own, yet saqlume
  drew each as one more row, unnamed and called after the folder it was
  started in.
- A Claude Code conversation in the background has the tab it is watched in.
  The window that sent it to the background, `claude agents` and `claude
  attach` can each show any of the supervisor's conversations, and saqlume
  now reads from Claude Code's own files which one each of them shows: that
  conversation's row takes the tab, a press brings it forward, and sitting in
  it counts as having seen the row. The window is no longer a row of its own
  standing for the conversation it sent away, and a tag you gave it goes to
  the conversation. A conversation that has not drawn a turn yet is told only
  when `claude attach` opened it.
- A session no longer leaves the list when a second window opened on the
  same conversation is closed within a few seconds. The second process was
  never seen naming the session, so its end was taken for the end of the
  first; the row stayed away for as long as that session ran.
- The panel no longer flickers in stray colours while another app keeps the
  GPU busy. Since Flutter 3.47 the panel was drawn with Impeller, and with a
  browser saturating the GPU every move of the pointer over the panel broke
  frames: text in blue and purple, a red block over the agent rows. saqlume
  now draws with Skia, which shows the same frames clean under the same load.
- A Codex run started with `codex exec` (`codex e`) or `codex review` is
  counted as started by a program, the way `agy -p` already was. Such a run
  takes its one turn and exits, yet the end of that turn called you: an agent
  session that asked two `codex exec` runs a question got a banner for a run
  that was already on its way out.
- A session started by a plugin's background service no longer stands under
  the session whose plugin brought that service up. After a restart the first
  Claude Code session starts claude-mem's daemon, and every observer session
  then stood under that session's row as its own work, with a click leading to
  its tab. They are back among the sessions that programs started.
- A Codex or Claude Code session compacting its context reads as working.
  `/compact` said nothing saqlume listened to, so the row kept the word of the
  turn before — waiting for you — for as long as the compaction ran. saqlume
  now asks both agents for `PreCompact` and `PostCompact`; afterwards the
  session is back where it was: waiting after `/compact`, still working when
  the agent compacted inside a turn. Settings ask once to repair the hooks of
  both, and Codex then asks you to trust the two new ones in `/hooks`.

## [0.4.1] - 2026-09-28

### Added

- A Claude Code session's row says which login it signs in with, when you keep
  several: `c1` beside the name of a session started with
  `CLAUDE_SECURESTORAGE_CONFIG_DIR=~/.claude-auth-1`, `work` for
  `~/.claude-work`, and the same word in its card. `CLAUDE_CONFIG_DIR` counts
  when the first is not set, the way Claude Code itself picks the login.
  `/status` inside such a session names whichever login last wrote the
  configuration they share, so it could not answer this. The word comes from
  the environment the session was started with — one variable, never stored.
- An iPhone's row says whether `flutter run` will take the phone, when Xcode
  is installed. saqlume asks Xcode's CoreDevice what Flutter asks it: a phone
  that is not paired wears a lock, and one whose Developer Mode CoreDevice
  cannot confirm wears an outlined error, with the reason on its card. Flutter
  refuses such a phone even when Developer Mode is on, if CoreDevice has not
  loaded what it knows about it; a **prepare for debugging** button on the row
  does what Xcode does before a build and fixes that in about three seconds.
  A phone macOS has dropped from its list stays lit while Xcode still reaches
  it. Without Xcode nothing is asked: saqlume looks for it by its files, never
  through `xcrun` or Xcode's own `devicectl` script, which can install
  packages.

### Fixed

- An agy run started with `-p` (`--print`, `--prompt`) is counted as started
  by a program, the way a Claude Code session started through its SDK already
  was. Such a run has nobody at a terminal, yet it called you whenever it
  parked on a long command of its own and its turn ended: another agent session
  that started `agy -p` sent two banners in three minutes that only that
  session could answer.
- Codex sessions keep their names and their own processes on Codex 0.157.1
  and later, where a session hands its threads to one shared server. A row
  showed its directory instead of the name given with `/rename`, and the
  session that happened to start the server carried the server, its MCP
  servers and every other session's commands, so their load read as its work.
  saqlume now recognises the shared server, leaves it out of every session,
  gives each command to the session whose thread it runs for, and follows
  `/new` to the new thread. A session alone in its directory is named before
  its first turn; two Codex sessions in one directory wait for theirs.
- A row's own button pressed while the pointer rests on the list — stop
  watching, seen, a pin — moves the row to its place at once, instead of when
  the pointer leaves. A pin answers with the new order straight away rather
  than on the next measurement, about five seconds later.
- A session muted while it was working stays muted until it stops and starts
  again; the next measurement used to unmute it.
- The README said a session's name never reaches Telegram. Since 0.4.0 an
  incident about one session names it, and the name goes with the incident
  into the history, the export and Telegram; the README now says so.

## [0.4.0] - 2026-09-25

### Added

- A devices block in the panel for the phones adb sees. A button moves a phone
  on the cable onto Wi-Fi: saqlume restarts adb on the phone in TCP mode, reads
  its Wi-Fi address and connects to it. Addresses that worked are remembered,
  so a phone can be reconnected without the cable after the adb server goes
  away. saqlume never starts or kills an adb server by itself; raising one is a
  button, and the only part of this that needs the `adb` binary.
- iPhones and iPads in the same block, read from `usbmuxd`: no Xcode, no
  Homebrew, and no trust prompt on the phone. A device is asked its name on the
  cable only, and one that is not attached stays in the list, dimmed.
- A copy button on each device row that can be run on. It puts on the
  clipboard the id `flutter run -d` expects: the adb serial or network address
  of an Android phone, the UDID of an iPhone or iPad.
- A red bin that forgets a remembered phone address or iPhone.
- agy sessions are watched. saqlume recognises `~/.local/bin/agy` by its
  signature, keeps the Mac awake while agy works, reads its state through a
  hook in `~/.gemini/config/hooks.json`, and names a session by `/rename` or by
  the title agy gave the conversation.
- A firm closed-lid hold. `sudo install-lid-grant.sh`, shipped inside the app,
  allows exactly two `pmset` commands and lets the hold survive the charger
  going in under a shut lid. Without the grant, a warning goes out the moment
  the charger goes in, while there is still time to open the lid.
- A Codex hook that still needs review in `/hooks` stands as an alert row in
  the panel and turns the menu bar icon yellow until you trust it there; a
  banner says so once.
- A session held by a background job for half an hour calls you with a banner,
  even while its window is open.
- Session cards name the model and where that came from, the program that
  started a session you did not start, and the session a child session came
  out of. Process cards name the session they came out of.
- A session and the sessions it started stand together in the panel: a child
  is indented under its parent, and the family takes the place of its most
  urgent member.
- Every session state has a mark of its own, drawn as an outline and coloured
  by whose move is next.
- Undelivered hook events and connections the helper refuses are written to the
  system log, and every session in the snapshot carries when its hooks last
  reported.

### Changed

- Incidents about an agent session name the session. Copies of one program a
  session left running in one directory are one incident that counts them —
  «flutter_tester ×2 from «kj» in app are holding 200% of a core» — while each
  copy is still judged against the threshold for a single process.
- The menu bar icon is the cup from the app icon, with the state as a dot in its
  corner, and can be found on any wallpaper.
- The panel is shorter. The charts are one block, with a control that halves
  their height; sessions you stopped watching and sessions a program started
  fold away behind a heading; the list of processes is five rows by default and
  can be seven or ten.
- Device rows say how a phone is reached with a mark, tell two phones of one
  model apart by their serials, hold still while the pointer is on the block,
  and show their buttons only under the pointer.
- Session and process cards group their lines, draw the part that answers in
  yellow, and open no line with a capital.
- The Active agents tile counts sessions per vendor.
- Hook settings offer one Repair button for the shared hook bridge.

### Removed

- Kazakh. The languages are English, Russian and System, and the Kazakh README
  no longer travels with the app. A saqlume set to Kazakh comes up in the
  language this Mac reads.

### Fixed

- A process an agent left running is no longer also counted against its
  session as a suspected loop.
- Device presses: a phone that does not answer is said to be away rather than
  the server blamed; each phone keeps its own failure message, with a cross to
  dismiss it, until its row goes; a press in progress shows a spinner and what
  it is doing; and the rest of the panel no longer waits behind adb.
- A phone that changes its Wi-Fi address no longer stands in the block twice,
  and reconnecting no longer turns its name into an IP address.
- Sessions: leaving one no longer takes a live neighbour off the list
  (`claude -c`); a session that changes directory keeps its hooks; `codex exec`
  runs report their own state and no longer take another session's; an ended
  session leaves the panel at once; a silenced session comes back when it works
  again; an interrupted Codex turn reads as the end of a turn; a turn whose
  closing hook event was lost follows the agent's session file; sessions a
  program started no longer call for you.
- Hooks: the panel notices a hook that stops running while it is open, no
  longer calls a Codex hook ready before Codex has reviewed it, and reads an
  oversized payload to the end before refusing it.
- The closed-lid hold also holds a system-sleep assertion, and a Mac that
  sleeps through a held lid is reported once, with the lid named as the cause.
- Incidents leave the panel when they end, are dated from when the trouble
  began, and their all-clear says how long the trouble ran. Minutes are rounded
  the same way everywhere, and «10 min seconds ago» is gone.
- A click on a session row no longer opens the dashboard when the session's
  window cannot be brought forward.
- Walking into a session's tab during its twenty seconds of confirmation counts
  as seeing it.
- Dashboard tile captions take two lines instead of being cut off; fold
  headings stand in the line they break; an agy session keeps its name while
  agy is quiet.

## [0.3.0] - 2026-09-10

### Added

- Six configurable chart rows in the panel. Each row has two chart selectors
  and can be hidden. Selecting the same chart twice fills the row; selecting
  None leaves that half empty. The first three rows are enabled by default, and
  new chart rows are placed above Agents when upgrading.
- Synchronized hover cursors and value tooltips on all charts in each window.
  State charts describe the state without exposing numeric level codes.
- Built-in display history in a combined Lid and screen chart. Both lines turn
  red only when the lid is closed and the built-in screen is on.
- Separate Network and Swap step charts. Network records DNS configuration;
  unmeasured history stays blank. Swap shows incident severity.
- Automatic Codex and Claude hook setup on a new installation, including when
  either agent has not been installed yet. Updates preserve removed hooks.
- A custom macOS application icon: a coffee mug with a terminal prompt.
- A rule that reports an interruption of the closed-lid hold after the Mac
  wakes, including the sleep duration and whether the kernel blamed the lid.
- Application version and application/helper build dates in debug builds.

### Changed

- The dashboard uses smaller desktop controls, headings and spacing, with the
  entire selected navigation row highlighted.
- Default chart order is Processor, Memory, Network, Swap, Lid and screen, and
  Heat. Dashboard charts each occupy their own row.
- Panel charts use half-hour labels, ten-minute grid lines and brighter
  half-hour lines. Dashboard charts use hourly lines with brighter three-hour
  lines. Axis labels are grey; panel side padding and chart gaps are eight
  points.
- Heat uses green, yellow, orange and red for increasing severity. Vertical
  step transitions use the more severe state's colour. Chart explanations
  describe the measurements and their limitations.
- Processes appear only in the panel, with Yours and System highlighted in
  yellow.
- The sleep block and settings card are named Stay awake.

### Fixed

- Confirmed hook waiting states no longer turn into inferred idle states after
  ten minutes of silence. Work or session termination clears waiting, while
  temporary process recognition failures preserve pending state events.
- A transition into waiting must persist for twenty seconds before it appears
  or triggers a notification. Resumed work cancels the transition; confirmed
  waiting triggers the notification immediately.
- The built-in screen is put to sleep while the lid is held closed and no other
  displays are connected.
- The active agent follows tab changes in iTerm2, Terminal.app, WezTerm and
  kitty. Sessions inside tmux are matched to the active pane.
- The Agents heading no longer acts as a button without a dashboard section.
- Processor and Memory no longer contain incident ribbons.

## [0.2.0] - 2026-09-09

### Added

- A rule for the network going. Saqlume watches whether the machine can still
  turn a name into an address, rather than whether a path exists: an agent dies
  of a name that will not resolve while the route is perfectly fine. It says
  nothing while the network is down, because a notification would have to
  travel the network that is missing, and sends one message when the names come
  back — with how long they were gone, and whether the shut lid was what took
  them.
- The compact panel tells its silences apart. Before the first answer it says
  it has no news yet; when the helper stops answering it dims what it holds and
  puts the age of the reading in the strip. Both used to read as an empty
  machine, and the second was reported as a hang.

### Fixed

- A copy of the helper no longer puts down the owner's lid. The closed-lid hold
  is one machine-wide flag with no owner and no reference count, and every
  helper cleared it on the way up — right for the account's own helper after a
  crash, wrong for the copies a test run or a bundle check raises. One of those
  cleared it under a shut lid and the Mac slept.
- A stop asked for over IPC is written to the journal again. The flag that lets
  an uninstall hold its tongue was hung on the stop rather than on the removal,
  so a helper that went down deliberately looked exactly like one that had
  disappeared.
- A length of time shorter than a minute is said rather than rounded away to "0
  min". Both phrasebooks carried their own copy of the same renderer, and both
  turned a real reading into one that said nothing had happened.
- The stale mark fits the strip it stands on. The whole sentence did not fit
  the room between the system's buttons and the panel's own, and arrived
  elided.

### Changed

- The hooks card in settings says what a hook is worth rather than only what it
  is: that nothing breaks without one, and that Codex keeps no session file of
  its own, so without a hook its state is a guess from load.

## [0.1.0] - 2026-09-09

The first version. Everything below is new.

### Added

- A menu bar app with a dashboard: the last day of the machine's load, the
  agent sessions running right now with their names, states, durations and
  resources, the incidents of the last thirty days, and settings.
- A background helper that keeps monitoring, sleep prevention and Telegram
  running whether or not a window is open, and that `launchd` restarts if it
  dies.
- Agent session discovery for Codex and Claude Code, by executable path and
  code signature, with sessions of one project told apart by name, start time
  and resource use.
- Sleep prevention while sessions are running.
- Eight rules over the machine and the agent trees: a burst of new processes,
  sustained CPU, a tree of identical descendants, an agent that looks stuck in
  a loop, memory pressure, thermal pressure, swap growth and a disk running
  out.
- Telegram notifications for those rules, with the token in the Keychain and
  commands accepted only from the chat the owner linked.
- A two-step stop: what would be stopped is shown first, and the target is
  re-checked at the moment of the stop rather than trusted from before.
- Optional agent hooks, which let an agent report its own state instead of
  having it inferred from load. Installing them leaves entries that are not
  saqlume's untouched.
- Local storage with fixed retention: samples for 24 hours, incidents, finished
  sessions and stop audits for 30 days. A database that cannot be repaired is
  quarantined and the helper keeps its critical functions in memory until it
  can be replaced.
- A diagnostic export that shows every file and field before writing anything,
  and update checks that are off until turned on and carry no identifying
  headers.
- A removal that undoes each integration in order and moves the data to the
  Trash rather than deleting it.
