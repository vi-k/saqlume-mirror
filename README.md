# saqlume

coding agent console

> **Your move.**

English · [Русский](README.ru.md)

On Linux, start with [README.linux.md](README.linux.md).

saqlume is an app for macOS that watches the coding agents running on your
Mac — Codex, Claude Code and agy — and keeps them from getting lost.

It tells you which of your agent sessions is waiting for you, and takes you to
the one you pick in a single press. Working, waiting for input, waiting for
permission, running subagents, holding a background job, possibly stuck: the
panel says which, for every session on the Mac, and how long it has been that
way. It also keeps the machine awake while they work, records what they and the
machine are doing, warns you when something looks wrong, and stops a runaway
process tree only after you confirm it.

It runs entirely on your machine. There is no account, no server, and no
network listener.

This describes version `0.6.0`.

## In short

- **Watches your agents.** The **Agents** panel shows the sessions of Claude
  Code, Codex and agy: which one works and which one waits for you. A click on
  a row opens it.
- **Starts sessions.** **New session** asks for the folder, the agent and the
  name; the console, the Conversation and the project's files are in one
  window.
- **Keeps a task tracker.** It takes the project's tasks, epics and releases
  through their stages, and the decisions wait for you at the gates.
- **Shows the changes.** The files, git and what a session or a task changed;
  you can leave the agent a comment on a line.
- **Runs routines.** A command or an agent goes on a schedule, on an event or
  by hand.
- **Keeps the computer awake** while agents work, and with the lid closed too,
  if you turn that on.
- **Looks after the machine.** Heavy runs wait in a queue, charts show the
  load, and saqlume warns you when something looks wrong, in Telegram as well.
- **Shares out the phones.** One session at a time holds a phone, an emulator
  or a simulator.
- **Is set up in words.** Ask an agent: "let three runs go at once".
- **Stays on your machine.** No account and no server.

## Installing

saqlume needs macOS 13 or newer and runs on Apple silicon and on Intel.

1. Download `Saqlume.dmg` from the [latest
   release](https://github.com/vi-k/saqlume-mirror/releases/latest) and open it.
2. Drag saqlume to **Applications**.
3. Open it from there, and allow the background item macOS asks about.

saqlume is signed with a Developer ID and checked by Apple, so macOS asks once
whether to open an app downloaded from the internet, and that is all.

The third step is the one that matters: the monitoring is done by a background
helper, a separate program inside the app bundle, and until macOS lets it run
nothing is watched. saqlume registers the helper itself the first time it
opens, and again after an update — but macOS holds the item until a person
allows it, and that part is yours. While it is holding, the app says so and
offers **Open Login Items**; allow saqlume there. **Settings → Helper service →
Register helper** does the same thing by hand, for when something has gone
wrong.

If you take the helper off yourself (**Unregister helper**), saqlume keeps it
off: it does not register it again at the next launch or after an update. The
window says «The helper is unregistered» with **Register helper** beside it,
and that press, or the same one in Settings, brings it back.

Quitting the app does not stop the helper — monitoring, sleep prevention and
Telegram continue without a window open.

**Updating from 0.5.0.** Quit saqlume and put the new one in its place in
**Applications**; your settings and history stay. The new version has another
signature, and macOS may notice it in two places:

- It may ask once for the password of your keychain, where the Telegram token
  is. Answer **Always Allow**.
- If you had allowed screen recording, that permission does not carry over,
  though its switch still looks on. Open **System Settings → Privacy &
  Security → Screen & System Audio Recording**, select saqlume and remove it
  with **−**. Then press **Grant** in saqlume's own Settings, turn saqlume on
  in that list and open saqlume again. If saqlume still cannot take the screen,
  clear the old permission in Terminal and grant it again:

  ```bash
  tccutil reset ScreenCapture com.saqlume.Saqlume
  ```

**New versions.** saqlume asks once, in a line over the consoles, whether to
check for new versions. With **Check** its helper asks GitHub once a day, with
the window closed too, and when a version is out, a line over the consoles says
so until you dismiss it: **Open the release page** takes you to the download.
saqlume downloads and installs nothing itself. **Settings → Updates** turns the
check on and off, says what the last one found, and has **Check now**, which
works with the daily check off too. **Privacy** says what GitHub learns.

saqlume is an ordinary Mac app with a Dock icon and one window. On the left of
the window is the **Agents** panel with your sessions. The Overview, the
Alerts, the Settings or a conversation's console are in the centre. On the
right is one panel with a column of tab buttons at the window's edge:
**Health** with the alerts, the charts, the processes and the phones,
**Explorer** with the files of the console's folder, **Source Control** with
the worktrees, the changed files and git, **Tracker** with the tasks of the
console's project, **Routines** with its routines and **Queues** with the load
of the machine, the project's queues, the heavy runs and the queues for the
devices. The Source Control and Tracker buttons count the changed files and the
open tasks, the Routines button the routines waiting for you or for your
**Allow**, the Queues button the commands waiting in the project's queues. A
button opens its tab, and the open tab's button folds the panel away and brings
it back. So do ⌃⌘H, ⌃⌘E, ⌃⌘G, ⌃⌘T, ⌃⌘S and ⌃⌘U, also under **View → Panels**.
Each project remembers its own tab. Drag a block by its heading to move it up,
down, to the Agents panel or onto a tab's button, where the tab opens if you
hold it a moment; the card that opens beside the heading moves it too, or takes
it off the panel. A click on the heading folds the block. Other blocks go above
the project's queues or below them; the queues themselves you move only among
each other (see **Project queues**). The two arrows that show in the heading
under the pointer give the block the whole height of the panel and leave the
others their headings; a click on another heading moves the height there, and
the same arrows bring every block back as it stood. Each project remembers how
you left the blocks of Explorer, Source Control, Tracker and Routines. The
Agents panel always stays. Closing the window leaves saqlume running: click its
Dock icon to bring the window back. To have saqlume start with your Mac, use
**Open at login** in the same section of the settings.

**Your own set of blocks.** Each panel has its own. Right-click the panel's
title or its empty room, or click the ⋯ at the end of the title (on the Agents
panel the title is its heading): a menu opens with every block, in six
sections. A click on a block puts it on this panel or takes it off, and the
menu stays open for the next one; a click outside the menu closes it. The same
block can stand on several panels at once and is folded on each by itself. A
block you took off every panel stays away until you tick it again. **Empty
now** beside a block says that it is on the panel but has nothing to show yet:
the queues for the devices, for one, appear once a device is taken. If you took
off the charts or the alerts, a click on the processor, the memory, the heat or
the alerts in the status bar opens the Overview or the Alerts page instead.

**Panels of your own.** Right-click the column of tab buttons and choose **New
panel…**: give the panel a name and one of 24 signs, and say whether it is in
every project or only in this one. It opens empty, and its menu fills it. The
same right-click lists the panels of the project you are in: a click on one
hides its button here or brings it back, and **In every project** does so
everywhere at once. One panel always stays. A tab of saqlume's own that you hid
also comes back by its shortcut and from **View → Panels**, where your panels
are listed too, with no shortcuts. A block that stands only on a hidden panel
shows on its own tab. Drag a button up or down to change the order; it is the
same in every project. To change the name and the sign of your panel or to
delete it, right-click its button or open its ⋯ menu. The blocks of a deleted
panel that stand nowhere else go back to their own tabs.

**A project outside git.** Where neither the project's folder nor the one its
session works in is in a git repository, the Source Control tab holds no blocks
and takes none. It says so, with the button **Start a repository**, which runs
`git init` in the project's folder: with no commit, and your files as they are.
The blocks come once there is a repository, made by the button or by a
session's command. A block you carried to the tab from another one shows on its
own tab till then. The home folder and the root of the disk get no button.

**Explorer.** The **Files** block shows a tree of the whole working copy the
console's session works in, with the branch as its first row; outside git it
shows the session's folder. **Open Files** above it lists the files open beside
the console. A click on a file opens it in a tab that the next click replaces;
a double click keeps it. The tabs stand over the console after **Console** and,
for an agent's session, its **Conversation**: first the epics the session holds
or leads and its other tasks and releases, then the other tasks open, such as
one done, then the files. Each task, epic and release is a tab of its own with
a close, named by its number: **#13**, **Epic #10**, **Release #5**, its type's
fields marked `important` after it; the pointer on it shows its title and
stage. A task a session takes opens no tab by itself: click it in the panel or
over the session's Conversation, or click its number in a text, to open one.
Tabs that do not fit go past the edge: the tasks and the files scroll sideways
together, with a trackpad or the mouse wheel, and fade out at an edge with more
past it. The tab shown scrolls into sight by itself. Over a page of the window,
such as Settings, files open in tabs of the page's own, the first of them named
after the page in place of **Console**. Names wear the colours of their git
state, and the tree opens down to the file shown. While the session works in a
worktree, a second block shows the main checkout. The tree takes no keys: they
stay with the console. Drag a row onto a console, or a file from the Finder,
and its path is typed at the prompt, from the console's folder when the file
lies in it. Right-click a row for **New File…**, **New Folder…**, **Rename…**
and **Delete**: a name is typed in the row itself, Enter or a click elsewhere
gives it, Esc takes it back, and Delete puts the file in the Trash at once,
where it can be put back from. Drag a row onto a folder to move it there. The
magnifier in the heading filters the tree by file names, through the whole
folder, not only what is open: in a git repository what git keeps and does not
ignore. As in VS Code's Go to File, the letters typed need only come in their
order, so `capbook` finds `capture_book.dart`; they are marked in the names
found, and the file matched best is lit. ↑ and ↓ move between the files found
and Enter opens the one lit; the × beside the field clears and closes it, as
Esc does. ⌘-click chooses rows one by one and ⇧-click a run of them; dragged or
deleted, the rows chosen go together.

**Pictures in Markdown.** A Markdown file open in a tab shows its pictures in
the text: a local picture that stands on a line by itself, or several of them
side by side, with its caption under it. **Source** shows the file as written.
A picture wider or taller than the view is made smaller to be seen whole; a
click opens it in a tab (SVG, HEIC and TIFF outside saqlume), and ⌘-click on a
picture in a link opens the link. PNG, JPEG, GIF, WebP, BMP and SVG are shown,
and HEIC and TIFF on a Mac; a picture written over, added or deleted changes on
the page by itself. Pictures from the net are not loaded: such a one, or one
that cannot be read, is its caption, a link you can ⌘-click.

**Comments on a picture or a page.** An agent brings a mock as a picture or an
HTML page: open it in a tab and press **Comment** at the right of the tabs, or
⌘' (Ctrl+' on Linux). On a picture drag a frame around a place, or click it; on
a page what is under the pointer is outlined, and a click chooses that button
or text itself, while the page's own buttons and links rest; a frame dragged
there takes any part of the page, such as a piece of a picture or several
blocks. Write what to change there in the field beside it. Enter adds the
comment, and ⇧Enter starts a new line. It goes into the prompt of the
Conversation the tab stands over, or, in a tab opened from a task's page, into
that task's comment field; the line under the field says which. There it is a
line such as **Frame 3**, with a link to the file and, for a page, the element,
your words under it, and the picture with its numbered frames: a picture goes
whole, a page as a shot of the place. Nothing is sent until you send it. Erase
the line and its frame goes, put it back and the frame is back; the × on the
thumbnail takes the picture and its frames and leaves your words. Esc closes
the field, then the choosing, then the tab. The file itself is never changed. A
picture drawn anew has no frames, and yours stay with the old one. A click
chooses an `iframe` only as a whole.

**A file's changes.** A click on a file in the **Changes** block, when it is
text saqlume can show in a tab, opens its changes since the last commit there:
the whole file, the lines added on green and the lines removed on red among
them, with **+** and **-** by the line numbers. A file renamed in the index is
compared with its old name in the commit. **Changes** at the right of the tabs,
after **Source**, stands over any file whose text is not the commit's and goes
back and forth. A right-click on a file in the block opens it in a tab, in the
code editor or in the Finder.

**What a task changed.** **Changes** in the bar of a task's tab opens a tab of
all the task changed: the file open takes the whole centre, with its lines
added and removed, and the right panel opens on **Changes**, a tab that is
there only while the centre shows changes. It lists the files, and above them
the stretches of the work, **After code review 1** or **After the return**,
each with its files and lines; a click shows only that stretch, and ⇧-click
takes every stretch from the one chosen to it, with one count for them all
under the list. The list has a width of its own: drag the panel's edge. ⌃⌘C or
the tab's button folds it away, and the head of the file then says which
stretch it shows. The panel's other tabs open beside the file as usual, and
once you leave the changes the panel is as it was. **Edits** under an entry of
the feed, on a round of review or on your return, opens the stretch after it,
and **Changes of #12**, the first row of the **Changes** block, opens the
changes of the task at work in the console shown. The arrows over the file, or
N and P, go from edit to edit and on to the next file. The strip at the right
of the file is a map of the whole of it: red where lines were removed, green
where they were added, and a click goes there. A changed picture has what
differs outlined and the rest quieted, and a click or the space bar shows it as
it was and back. The words over it choose another way: **Side by side**,
**Swipe** with an edge to drag across, **In place**, where a click turns one
into the other, and **Overlay** with a slider. A pinch and a drag keep the
place from one way to another. The task's documents stand in a group of their
own. Commits that others brought in meanwhile, a rebase among them, are left
out; where others' edits fell on the same lines, the file wears a warning sign.
The tab follows the work as it goes and stays once the task is closed and its
branch is gone. saqlume keeps the snapshots in its own folder and writes
nothing into your project's git. A task begun before this version shows what
can still be put together.

**Comments on the changes.** Point at a line in a task's **Changes** and press
the **+** beside its number, or C, to write to the session about it. Drag from
the **+** to take several lines, or ⇧-click another **+**. The button over the
file takes a comment on the whole file, a picture too. Enter keeps the comment,
marked **Not sent**; a click on its words changes it, and it waits for you
through a restart. **Send 3** above the list of the files lists what is not
sent, with room for words to all of it, and sends everything at once. At a gate
the list says what becomes of the task: it stays where it is, or goes back with
the comments to the stage chosen in **Return to a stage…**, and then the button
is **Send and return**. The session answers each one, **Fixed.** or **Not
done:** and why, and you close it yourself, or write more and send it again.
Comments follow their lines from one stretch to another; where a line has
changed since, the comment says so and shows the lines it was about. The feed
has one entry for all that went together, with what became of each, and a click
on a place opens it in the changes. Comments accept nothing, whatever their
words. **Accept** asks first when some are not sent.

**What a session changed.** A session has such a tab of its own, with a task or
without: **Session changes** in the **Changes** block, while its console is
shown, or **Edits** under a message of yours in its Conversation. The stretches
go by your messages, the last one first, and the messages after which nothing
changed are folded into one row. The time the session held a task is one
stretch with the task's number, which leads to the task's own changes. What you
or others changed between its turns is left out; what anyone edits in the
session's folder while it works counts as its work, and the tab says so.
Comments go straight to the session's console, and its Conversation shows them
as one line, which opens them. Where saqlume has no console to type into, in a
terminal of your own, the session reads them as it works or when you write to
it, and until then they are marked **Not there yet**. saqlume keeps a session's
changes as long as its Conversation: three days without a message, or till
`/clear`. Comments you had not sent by then wait up to 30 days more, under
**Comments not sent** in the **Changes** block, to copy or delete.

**Task tracker.** A project can keep its tasks in a `.saqlume/tracker/` folder:
each task is a folder with a `task.md` that holds the request and the
conversation about it, an epic is a folder with its tasks inside, and pictures
pasted into a comment with ⌘V lie beside it. saqlume is the only one that
writes there, and a file you change in an editor is picked up as it is. What
you type into a task's comment field and do not send, a comment, a reply or an
edit, never goes by itself: it waits when you leave the tab, close it or quit,
and comes back with the tab; untouched for 30 days, it is deleted. A new task,
epic or routine you have not created yet waits over a quit too: after the start
its tab stands where it was, with all you typed. Where a project has no
tracker, the Tracker tab and the project's page offer **Start a tracker**, and
where it has a file of tasks such as `TODO.md`, **Move to a tracker** copies
the file's open tasks into a new tracker, its sections becoming epics. The file
stays as it is. The tracker stands in blocks of its own (**Five blocks**,
below), and a task opens on its page (**A task's page**, below). **DONE** in a
task's card, or **Done** under the pill of its state atop its tab, marks it
done, and **CANCELLED** or **Dropped** there closes it as not done; the window
asks first while a session works on it. A closed task or epic goes into the
tracker's archive: the **Archive** block shows it, its tab opens read-only, and
**Reopen** brings it back under its number. The bin in the card and tab of an
item not in the archive, **Delete the task…** or **Delete the epic…**, takes it
away with its folder, after asking; for an archived one it is **Delete from
archive** in its tab; an epic with tasks asks whether they go with it or stay
where it stood, out of any epic. The window asks a session working on the item
to stop. The item's number is not given out again. The tracker needs git: every
change is a commit in the history of the project's `.saqlume` folder (**The
.saqlume folder**, below), where a deleted or archived item stays. Agents read
the tracker with the `describe_tracker` tool and write to it through saqlume
with twenty-five more: `post_task` answers in a task's conversation,
`take_task` takes a task up, `set_task` says it is ready for you to look at,
defers it or puts it back in the plan, `set_stage` moves it from stage to
stage, `offer_task` offers you a task for a finding beyond the task the agent
holds, `set_offer` makes such an offer a task for later when you ask for it in
words, `ask_owner` asks you a question and `set_question` closes it on your
words or takes it back, `answer_comments` answers your comments on the changes
(**Comments on the changes**, above), `add_task` adds a task (one put off for
later, or one in another project, only on your words, which the agent quotes),
`add_epic` adds an epic, `add_release` adds a release, `move_task` moves a task
into an epic or out of one, or into a release or out of one, `set_type` sets a
task's kind, `set_fields` the values of its fields (**A type's fields**,
below), `set_request` corrects the request of a task or an epic, with a note in
its conversation of who changed it, why and which words went and came,
`set_title` proposes a new title for a task or an epic that came to mean
something else (**Rename** under it gives the title at once; in auto mode, or on
your words, the agent changes it itself), with a note of the same kind,
`put_file` puts a design, plan or report into a task's folder, `start_review`
has the app review a design or a round of review (**Limits of a stage**,
below), `post_review` says why the session decides a finding otherwise than the
judge advised, `take_release` and `set_release` lead a release (**Releases**,
below), `finish_run` and `run_routine` end a run of a routine and ask for one,
and `propose_edit` and `set_edit` propose an edit of a routine and decide it on
your words (**Routines**, below). A task's tab reads like a session's
Conversation: its heading stays on top and draws the task as the header over a
session's Conversation does, a plate of its block's colour with its kind's
sign, its number and title, its stages as pills, and on the right the pill of
its state, which a press opens the statuses you can give it from. A task of an
epic stands under its epic's band, a click on which opens the epic. Under the
stages runs a bar of signs: the folder to rename in place, the tags, the kind,
the epic, the release, **Found in**, the mode of work as a person and a robot,
and at the right the buttons of its card: ▶ runs a task outside an epic in a
session, the bin deletes it. A sign's tip says its value; a press opens the
same menu the card has. A title you change offers the folder its name right
under the bar. An epic's tab has two tabs of its own under its heading:
**Tasks**, its tasks as **In Progress** of the project's page shows them, with
the same view and the same folds, and **Conversation**, its feed. An epic that
waits for you opens on **Conversation**, which has a dot while it waits; any
other opens on the tab you left it on. An archived task only shows its bar. The
request is the feed's first entry, yours, which you answer and change as you do
an entry of yours but never delete, its words going into the field at the
bottom to be changed, and the folder's files stand under it. Your entries come
with ❯, a session's with ⏺ and the tracker's own notes with ◇, read as Markdown
with links to files, and the pointer over an entry shows reply, edit and delete
in the blank line under it. A task's number, such as #12, begins its title in
the panel, a second line of the title starting under it; here and in a
session's Conversation it is a link to the task, the number alone, and ⌘-click
opens it at its place. A task of another project is written with the project's
name before the number, tez#41 or tez #41: its folder's name, or the short one
its `.saqlume/tracker/workflow.md` gives. The link opens the task in that
project, and a number with no name is always of the project at hand. A task
that another live session works on is not taken a second time, and `dropped`
stays yours. So does `done`, except that a task on review you have approved, in
its conversation or in its session's console, is closed by the session holding
it or by the lead of its epic. The feed keeps the story of the task, so what
you tell a session in its console does not stand there: the session writes a
short entry where your words changed something. Your words themselves lie
beside the task as you said them, and **Your words** in the bar shows them
among the entries. What only tells how the work goes, such as a stage taken up
or a file put, is folded into one row for each stage, «▸ Design · 24 service
entries»: a press on it opens the entries at their places, and another folds
them. A question you answered stands as the question and your answer, and a
press opens its text and what the judge said. While a live session works on the
task, or leads its epic when nobody holds it, the field at the bottom writes to
that session and says so. What you send stands in the feed as sent to the
session until it answers there, and then its answer stays. With no live session
it is a comment, and it reaches the session that takes the task. A session of
saqlume's that holds a task and was unloaded still holds it: what you or
another session write in its feed wakes it unseen, in the background, and its
notes are typed in once its prompt is up; its ▶ opens it. While the window is
closed nothing wakes it, and on opening the window wakes every such session at
once. One woken is not woken again until it reads the task it was woken for.

**The .saqlume folder.** What saqlume keeps for a project lies in one folder in
it, `.saqlume`: `tracker/`, `routines/`, `queues.json` with what the project's
queues are, and any file of yours you put beside them. It has a git history of
its own, and a change saqlume makes there is a commit in it. Your files are
committed with the next one of them, except what a `.gitignore` in `.saqlume`
leaves out. The project's own git does not see the folder: saqlume names it in
the project's `.git/info/exclude`, which stays on your Mac, so an open project
says nothing of it, and `git add .` does not take it. Where the project's git
has the folder already, the window says so and offers **Untrack**: the tracker,
the routines and the queues are not written till then. A line of the project's
own `.gitignore` can take the folder back, as `*` with `!*/` does: then the
window says that git sees it and what to add.

**Saving .saqlume.** The folder's history stays on your Mac until you give it a
remote. Make an empty **private** repository for it: it holds your requests,
what you and the agents wrote and the pictures you pasted. One repository takes
all of the folder. Add it to the folder's own git:

```sh
git -C <project>/.saqlume remote add origin <address>
```

An item of the status bar, left of your Claude limits, then saves the folder of
the project the centre shows: a tick and the time when everything is saved, the
tray and the time in grey when something new is not saved yet, amber when
nothing has been saved yet or something new has waited more than a day; the
date stands in place of the time for a save of another day. A press sends the
history; a ring and the percent show how far it has gone. saqlume only sends:
it never takes changes from the repository and never writes over them. If the
repository holds changes this Mac has not, the item says **changes elsewhere**
in red; nothing is lost, and you sort them out with git. A press that fails
says why in red: no connection, no login, no access, the server refused. The
card under the pointer says it in full, with git's own words. The press sends
to the remote `git push` would choose, passing over a name the folder has no
remote for (such as a `remote.pushDefault` from your global git settings), to
the branch of the same name or to its upstream there, runs none of the folder's
git hooks, and never asks for a password. It sends with your login shell's
`PATH` and ssh agent (`SSH_AUTH_SOCK`), as a terminal of yours would: a login
git keeps in its credential helper or in your ssh keys works, one that lives
only in another variable of your shell, such as a token, does not. Right-click
the bar to hide the item; it is under **Session**.

To bring the folder back, on this Mac or another, clone it beside the project
and move it in place; the project must have no `.saqlume` then:

```sh
git ls-remote --heads <address>
git clone -b <branch> <address> <project>/.saqlume-restored &&
  mv <project>/.saqlume-restored <project>/.saqlume
```

The first command names the branch. Do not clone straight into `.saqlume`:
saqlume would see an empty folder there and start a new history before git
fills it. The numbers go on where they stopped, and the archive opens its
closed tasks again. The queues come back as they were described, and wait for
you to allow them on this Mac. A long history can break off on the way, as a
large clone over a slow line does; the half-cloned copy then stays out of
place. Delete `.saqlume-restored` and run the clone again.

**Kinds and deferred tasks.** Every task has a kind, one of its project's
types: a feature, a bug or tech debt, unless the project has types of its own
(**Your own task types**, below). The block shows the kind as a sign before the
task's number: sky sparkles for a feature, a red beetle for a bug, a yellow
wrench for tech debt. An epic wears a peak in its colour there instead, and in
its card, on its tab and over the Conversation; the epic's sign in a task's bar
of signs is the same peak, grey for a task in no epic. A new task is of the
project's first type, a feature in the standard, unless you pick another; in a
task's card a press on the sign turns the kind to the next type of the project,
and in its tab the kind in the bar of signs opens the list of types. A task
nobody is taking up now can be deferred: **DEFERRED** among the statuses its
card offers, a press on the **OPEN** pill atop a new task, which turns it to
**DEFERRED**, or the + of the **Deferred** block. A deferred task stands in the
Deferred block, one of an epic in the epic's section, no session works on it,
and its epic does not close while it is there. **OPEN** in its card, or **Into
the plan** under the pill of its state atop its tab, puts it back in the plan.

A session defers a task, puts it back and lifts its wait on other tasks too,
and **Deferred and waiting tasks** in Settings says how. **The session
itself**, the default: when it sees fit, and the reason stays in the task's
conversation. **On your word**: when you name the task by its number in the
session's console, in your own words, or answer the question it asked you about
the task; your words stay in the conversation. **On an exact command**: when
you type `#12 defer`, `#12 back into the plan` or `#12 lift the wait` in the
console, with no other words. A task another running session works on is not
deferred by this one, and your own buttons always work. Only your press changes
the setting; a session can ask for the change.

A session adds a task already deferred, or one in another project's tracker,
only on your words to it, which it quotes: the task's conversation opens with
them. Work that belongs to another project with a tracker, such as a bug in a
tool the session uses, goes into that project's tracker by the project's
folder: there the task is always deferred, its conversation opens with which
session added it and from which project, and from other projects only that
session puts files into it.

**What waits for your decision.** A session's finding, its question and a stage
handed over wait for you in one place: the task's row, card and tab say **TO
DECIDE · 2** while a finding or a question waits, the acceptance of the stage
counted with them, and a click on it opens the task at the first of them. A
stage alone has no such pill: **REVIEW** says it, on an epic **WAITS FOR YOU**.

**Findings.** What a session finds beyond the task it holds it does not put off
by itself: it offers it to you, once a fresh agent, the judge, has found it
worth your time by the project's rules and found no task that covers it
already. What the judge found stands in yellow over the session's words. The
finding stands in the task's conversation with **Make a task**, **Fix it here**
and **Drop** under it. **Make a task** adds a deferred task, here or in the
other project the finding names, and the task opens with the judge's words;
**Fix it here** tells the session to do it in this task; **Drop** takes the
finding off. The one the judge recommends wears a yellow ★, and hovering it
says why; any of the three is still yours to press. A task does not close while
one of its findings waits: **Accept** on the last stage, **DONE**,
**CANCELLED** and closing its epic first list the findings left with the same
buttons, and **Fix it here** among them keeps the task open for its session.

**Questions.** When the choice is yours, a session asks you with its own
answers, each on a line of its own. A fresh judge has looked at the question
first: what it found stands in yellow over the session's words, and the answer
it recommends wears a yellow ★, with the reason on hover. Only whether to show
a change in the window comes unjudged, in saqlume's own words. Press an answer,
or type your own in the field under them and press Enter; what you type is kept
until you send it, or until 30 days pass without your coming back to the task.
⌘-click an answer to put its words into the field instead, to correct them
before you send. Until you answer, the session does not go on to the next stage
and the stage is not accepted: **Accept** is quiet, and **Answer first:
question 2** over it takes you to the question. An answer at a gate usually
sends the task back to its session, which takes the answer into the documents
and hands the stage over again. Words in the session's console answer too: the
session closes the question with them, quoting you. A question marked **no need
to answer** holds nothing, and accepting the stage takes it off; that is how a
session asks whether to show you the work on Trial. Closing the task yourself
takes its questions off as well.

All that waits on the tasks a session holds, and on every task of the epic it
leads, also stands in one list at the foot of its Conversation, under the
prompt: **▸ To decide · 3**. A click opens it over that line, a tab for each:
the questions, the findings and the stage to accept, with the task each belongs
to (a click on the number opens the task), the text and the same buttons. The
list is no taller than a third of the Conversation, and a long text scrolls
inside it. Decide them one after another: a decided one leaves the list, the
task **Make a task** adds does not open, and once the last is decided the list
goes. While Claude Code's picker stands in the Conversation, the list stays
folded under it. After a click in the list, ← and → go over the tabs, ↑ and ↓
over the buttons and into the field of your own answer, Enter presses the one
lit, and Esc takes back the decisions and prompts you sent this session that
have not gone yet: each waits three seconds first. With none waiting, it folds
the list and gives the keys back to the prompt.

The session's row in **Agents** shows the same number, before its load, on an
orange plate, and its card names what waits: `question #12, acceptance #14`. The
agent's own question or request for permission adds one. The number stays after
you have looked at the session and goes once you have decided; on a session you
no longer watch it is grey.

**Tasks waiting on others.** A task that cannot go on until other tasks of the
tracker close waits on them: **WAITS #10** on its pill. **Waits on…** among the
statuses its card offers asks for their numbers; a session sets the task it
works on to wait on its own, one on review only on your word, and an epic's
lead an open task of its epic. A waiting task keeps its stage and stands in the
Backlog, one of an epic in the epic's section, no session takes or moves it,
and its epic does not close while it waits. Its card and tab name what it waits
on, each number a link to its task, the tab as small plates with their
important fields and their stage or state, and a press on the pill of its row
opens the first. Once the last of them closes or is removed, it is open again
on its stage: the epic's lead hears of it, and with no lead to hear it the task
stands in In Progress as **MAY GO ON** until a session takes it or you open its
tab. **Lift the wait** in its card opens it sooner, and **Waits on…** there
changes what it waits on. A session lifts the wait too, as **Deferred and
waiting tasks** in Settings lets it.

**Five blocks.** The Tracker tab of a project with a tracker holds five blocks,
in this order and each moved and folded as any other. In a project with no
tracker the tab holds no blocks and takes none: it says so, with the button
that starts one, and a block you carried there from another tab shows on its
own tab until there is a tracker. The **Routines** tab does the same, and a
block carried from one of the two to the other shows on neither while there is
no tracker. **Releases** lists the open releases, the next one first, and the
ring in its heading adds the closed ones under them; its + makes a new release.
**In Progress** lists the tasks at work, waiting for you or returned, the tasks
you may go on with after a wait, the epics and releases waiting at a gate, and
the epics with a question you have to answer, those waiting for you first; its
heading counts them and how many wait, and the person in it keeps only those
waiting. **Backlog** lists the open and the waiting tasks and **Deferred** the
deferred ones, by number, and **Archive** the closed ones, the last closed
first; the epics stand among the tasks, a task of an epic under its epic. In
the Backlog and In Progress an epic's section stands its tasks in groups, **In
progress** (under way or waiting for you), **Pending** (open and waiting, the
deferred ones last) and **Done** (done and dropped, archived too), each under a
row with its count that folds it. All three are folded at first, and the window
remembers each fold in each block; a search, a tag ticked in the funnel or the
person of In Progress shows the tasks it finds whatever is folded. A task or an
epic wears its state only where the heading over it does not say it already.
The Archive has no groups. While a task's tab or page is shown, a fold over it,
its group's or its epic's, keeps that task in sight in its frame; the fold
stays as it was. A row under the title shows the stages as small cells, as
**Compact** does, the current one's name after them, and **on its own** after
that; a release shows its count of tasks after its cells. The session holding a
task or leading an epic is named in its card, not on its row. The + of the
Backlog makes an open task, the + of the Deferred a deferred one; the Archive
has none. The funnel in the heading of these three ticks which tasks it shows:
by tag, each with its count, and by kind. The magnifier opens a line that finds
a task by its number, the words of its title or the values of its fields. While
the filter hides tasks the heading says how many, and an × in the heading shows
them all again. A tag pressed on a row, in a card or in a tab keeps only that
tag's tasks. The tasks are not dragged: the **Epic** line in a task's card and
tab moves it into another epic or out of any. A task you create scrolls into
view; if the filter hides it, a line under the heading says so and **Show**
brings the usual filter back. Every block wears the band and the ground of a
section of the Agents panel in the same colour. An epic stands in its block as
a section inside another there: in the block's colour a step on, its ground a
step stronger, no line round it; its tasks are rows on that ground, one right
under another, as sessions in a section. A release stands in the **Releases**
block the same way. A line round anything in the tracker's blocks is the blue
frame of where you are. The words of a row lean toward the colour of what it
stands on, as a row's in a section of the Agents panel: its block's colour, its
epic's, or, in a release's section, that of the **Releases** block. Nothing
quiet on a coloured plate keeps the grey: the pills **OPEN**, **WAITS**,
**DEFERRED** and **CANCELLED**, the cards and their buttons lean to the plate's
colour too, here, in a task's tab and at the top of the Conversation.

**A task's page.** A click on a task, an epic or a release in any block, or on
its banner, opens it at its one place in the centre. One a session in the
window holds or leads shows that session's Conversation first; a click again,
with the Conversation shown, opens the item's tab beside it, and the tab stays
on the clicks after that. A task of an epic nobody holds opens beside the
console of the session leading the epic. Anything else, an epic nobody leads
too, opens in a tab on the page of its project, whose **Project** row lights up
in the **Agents** block, so you see which project it is of; the files opened
from it stand beside it. A click on that row shows the project's own tab, and
the tabs of its tasks stay. A link such as `#13` in a feed or in the
Conversation opens the item's tab at once. A tab closed beside a session stays
closed while the session holds the item, over a restart too; a click on the
item with the Conversation shown, its link or its line over the Conversation
opens it again. Closing the tab you are on takes you back to what was on the
screen before it, by the order of Control-Tab: the Conversation its link was
in, another task, a file. With nothing before it, as after a restart, the tab
on its left is shown, or the Conversation, on a project's page the project's
own tab. When a session takes the item, its tab leaves the project's page, the
files stay there, and if you were reading it the centre goes along to its tab
beside the session. When the session lets it go, its tab leaves the session,
and if you were on that tab, the centre takes you to it beside the session
leading its epic, or on the project's page. The rows of the items the centre is
at stand in a blue frame, as a session's row does among the agents: an epic's
or a release's round its whole section. A task of an epic in that frame wears
its own only while its tab is shown. The window remembers the tabs over a
restart.

**Stages.** A task goes through the stages of a workflow, and the session
working on it moves along them with `set_stage`, told at each stage what to do
there. The standard workflow takes a task through Requirements, Design, Plan,
Build, Trial, Review, Verify and Acceptance, so the project's full checks run
once, when the code no longer changes. A task's type adds to that: a bug goes
without Design, and at Build its session starts with a case that fails on the
old code; at Build of debt the session keeps what users see as it is. Change
the type, and the task goes by the new type's stages at once. Requirements,
Design, Plan and Trial may be skipped with a reason, and Requirements, Design
and Acceptance are gates, where the session hands the work to you and waits.
Design is not skipped when the task changes what a user sees: the session draws
there a mockup of every state the task touches, and at Trial it puts the
finished work beside the mockup and names each difference; a bug whose fix
changes what a user sees is shown before and after. Trial is a gate once the
session enters it (`gate: entered` in the workflow file): it shows you what
came out and waits for your word. What you ask to redo it redoes right there
and shows again; it goes back to Build only when the redo changes the approach.
An epic goes through its Plan, Work and Summary the same way. A session working
**With me** passes no gate on its own: it enters every gate, even one it would
skip, puts there the proposal to skip it or the options for you, and waits;
only Trial it skips with a reason when there is nothing to look at. One working
**On its own** passes the gates in between and waits only at the last. In the
panel a task's pill says its status alone and its stages stand as cells under
the title, an epic at a gate says WAITS FOR YOU, and a task's tab shows its
stages as pills right under its title, its pill saying the status alone: passed
with a tick, skipped with a cross and the reason in a tooltip, the current one
solid and those ahead in a contour. A task or epic waiting at a gate offers
**Accept** in its card and its tab, which lets the session go on, **Accept and
skip “Plan”** where the next stage is an optional one, and **Return ▾**, which
sends it back to the current stage or an earlier one, in the tab with what you
have typed in its comment field. When the session advises you to accept,
**Accept** stands with a star, its reason in a tooltip. A task's gate opens on
your words too, as the quiet line under **Accept** says: end a line of your
last words in the session's console or in the task's feed with "accept" and the
gate's name, as in "accept design", or the words of your language,
«проектирование принимаю» in Russian, and the session goes on. When several
tasks wait at the same gate, name yours: "#12 accept design". A bare "accept"
accepts nothing: the name says which gate you accept. Each line is read by
itself, so the next line may say something else, such as "take #143" for
another task. On the same line put that after a comma: "accept design, take
#143". Saqlume reads the words itself, not the session: a question, "looks
fine" or other words after them on their line accept nothing. Before them,
write the changes you want first, as in "option A, accept design"; after them,
the stages ahead to skip, as in "accept requirements, skip design": gates, or
an optional stage the task went to by mistake. The stage's name may be
inflected, and its key will do too. When your words speak of accepting but do
not count, the feed offers **Accept “Design”** right under them, which does
what **Accept** does. On the last stage, **Accept** is your word that the work
is done, and so are your words with a line ending with "accept task": the
session closes the task and cleans up after itself. No session closes a task
before its last stage; you may, after a question. When you close, drop or
return a task, its session hears what the workflow says to do then. A task made
before the tracker had stages keeps the old rules until a session moves it onto
a stage. The standard workflow comes in English and Russian, in the app's
language.

**Limits of a stage.** A stage may limit its rounds and its time: mark its
heading `rounds: 3` and `limit: 4h` (or `45m`, `1h30m`), as the standard Review
is marked, `## Review {id: review, rounds: 3, limit: 4h, findings}`. A round is
each entry into the stage and each start of it over again, as after fixing what
a review found. On a stage marked `findings`, as the standard Review is, a
round ends with its result, and the app writes it, not the session. The session
commits its work and calls `start_review`; the app runs a reviewer and then, if
it found anything, a judge, unseen, each a fresh `codex` or `claude` in its own
clone of the commit, with none of the history of the work. The reviewer's brief
holds the task's request, your words in the task and its epic, your answers,
the documents you accepted at the gates and the range of commits to look at; a
round after the first is on the delta from the last round's brief. It lies in
the task's folder, `briefs/<N>/`, with a fingerprint the reviewer's report
begins with. The judge's brief holds that report, the reviewer's whole brief,
the summary of the task and the numbers and titles of the tracker's tasks, and
the judge's report ends with a table of its verdicts. Their reports go into the
task, and the result into its feed as «Review, round 2 (codex): 4 defects: 1
important, 3 minor; 1 not a defect»; a press on it opens each finding with the
judge's verdict, the point of the bar, its severity and the fate the judge
advises. The session hears of the result and fixes what is to be fixed; where
it decides a fate otherwise than the judge, it says why with `post_review`, and
the finding shows both. While the review goes, the task's tab shows a bar under
its stages: who reviews or judges and for how long, **Log** and **Stop**. Its
row says that the review goes on, and the session does not stand as waiting for
you. An agent that is not installed or not logged in, whose limit is spent,
that crashed, gave no answer in 90 minutes or wrote a report that does not
read, the next one of the list stands in for. With nobody left the review
waits: it begins again by itself when a spent limit resets, and otherwise on
your **Try again**, which a banner calls you to. Where the bar says nothing of
a finding, the app asks you «Is it a defect when …?» itself; only a press on an
option answers it, and the answer corrects the result. A design is reviewed the
same way before its gate, again only if its approach changes. Who reviews and
who judges a stage's `### Who reviews {agents}` section says, a line each, in
order: `reviewer: codex, claude opus high`, each `<vendor> [model [effort]]`,
`-` for the program's own model; a reviewer of the author's own vendor is
tried last. `writes:` in your own file names the folders beside its clone an
agent may write into, for the tests it runs. A stage may add to the briefs
under the headings `### Reviewer's brief {brief}` and
`### Judge's brief {judge}`; the second is the place to name your bar, what
counts as a defect in the project. Until the result comes, the round stays
open: coming back to the stage goes on with the same round, and the task leaves
the stage forward only on the words that accept it, such as "#12 accept
review". Nor does it leave, in either mode, while the last result has a
critical or important defect fixed in the task: a round after the fix has to
come out clean of such defects, and only a minor one is closed by its test.
With no round left the session calls you with a table of the rounds, and your
**Continue** gives one past the limit. If the stage's time ran out too, the
first **Continue** gives more time, the second the round. To let the task go
with the fix unchecked, write the words that accept the stage, such as "#12
accept review": the session does not advise it. An acceptance you gave before
the defect was found, of the stage or of the whole task, does not cover it, nor
does leave to skip the stage, and the tracker waits for your word again. The
time runs while the session holding the task is busy, its background jobs
included, and while the app's review goes. The app keeps the count, not the
session: a round past the limit is refused, and the task waits for you on
review, its card saying the stage used its rounds. When the time runs out, the
session finishes what it is doing but starts no new round, and the task waits
for you while it works: **Stop** tells the session to stop and wait, and
**Continue ▾** gives the stage **One more round** (half an hour more with it
where the stage has a time limit), **30 more minutes** when its time ran out,
or counts it **Anew**. The half hour is added to the stage's limit, or, when
the session finishing what it was doing has already worked past that limit, to
the time the stage has worked. A notification tells you when a stage's time
runs out. A session that sees it will not finish within the limits calls you
itself, and **Continue** lets it go on. Ending a line of your last words in the
task's feed or the session's console with «continue» (in Russian «продолжай» or
«продолжи») works as the first item of **Continue ▾**: one more round, 30 more
minutes, or, when the session called you itself, just going on, as the quiet
line under **Continue** says. **Anew** is the button's alone, and **Return ▾**
counts the stage anew too. Accepting a gate and going on past a limit are two
words. When a session calls you at a gate, they count in either order, even in
one line («accept trial, continue»). Said before the stage after the gate
stops, «continue» counts for nothing: a trial you accepted stays accepted when
the stage after it, one not marked `findings`, is out of rounds, and you say
«continue» once it stops. Out of rounds, the standard Review lets the task in
without a stop and begins no round. When a session calls you at a gate,
**Accept** stands beside **Continue**: accepting the stage answers the call
too. The counts are shown after the current stage in the task's tab and on its
card, as round 2 of 3 · 40 min of 2 h.

**Your own workflow.** **Tracker workflow** in Settings changes the workflow
for every project, and the **Tracker** card on a project's page for that one
project, in its `.saqlume/tracker/`; a project's file comes before yours.
Either can be an addition or a full copy. While there is no file, **Edit** in
Settings and **Make an addition** on the project's page write an addition: a
file that lists the stages of the workflow beneath it, each with nothing under
it, so that it changes nothing yet. Write under a stage to add to its text.
Mark its heading `replace` to put your own text in its place, `drop` to remove
the stage, or `after: key` or `before: key` to put a stage of your own beside
another. Mark it `except: bug` to leave the stage out of bugs (or `feature`,
`debt`, or the key of a type of your own), and write a `### Bug {type: bug}`
heading under it for text that only bugs get, a `### Reviewer's brief {brief}`
or `### Judge's brief {judge}` heading for lines the tracker adds to the
reviewer's or the judge's brief at that stage, or a `### Who reviews {agents}`
heading for who reviews and judges it. Mark a gate `accept:` with its name as
the words that accept it say it:
`## Ручная проверка {id: manual, gate, accept: ручную проверку}` gives «ручную
проверку принимаю» (at a release's gate before Publish your words name the
release: «#7 accept release»). The quiet line and the sessions name the gate
so, and your words may use either this form or the name; in an addition the
mark works without `replace` too. In an addition, name a stage by its `id`, as
the starting file does: the workflow beneath may be in the other language, and
a name will not be found there. The comment at the top of the file shows each
of these but `accept:`, `{brief}`, `{judge}` and `{agents}` as a heading to
copy. What the file says nothing about comes from the workflow beneath it,
which is yours under a project's addition, if you have one, and the standard
otherwise, so what you change there reaches the addition by itself. The
comments in a workflow file, in an addition and in a full copy, are not seen by
agents. **Make a full copy**, shown while you have no file of your own, writes
a whole file instead, which replaces the workflow beneath it and which you keep
up yourself. **Edit**, **Make an addition** and **Make a full copy** open the
file in the code editor. **View the standard** shows the standard in a tab of
the window, and **Restore the standard…** deletes your file; on a project's
page, **Back to the shared one…** drops the project's. **View what applies**
writes out the workflow as the sessions get it, additions put together, each
project's to a file of its own, and shows it in a tab as well; editing that
file changes nothing. When the project's dialog shows a file in a tab, the
dialog closes so that the tab can be seen. A file that does not read, or an
addition that breaks a rule of the workflow, such as leaving a task without a
gate at its last stage, is not used: the workflow beneath it applies, and the
window says which of its lines is wrong. When saqlume brings a newer standard,
the window offers to show it and to replace your full copy with it; an addition
has nothing to replace, since the new standard reaches it by itself.

**Your own task types.** A project whose tasks are not features and bugs, such
as a blog whose tasks are posts, gives them a type of its own, with its own
stages, name, sign and colour. **New type** in the **Task types** card of the
project's page makes one. Type its name, and the key made of it, `post` for
Post, shows under it before anything is written: the tasks and the archive keep
the key, and it cannot be changed later. Then pick the base, **From scratch**
or a type of the project to lie over, the sign and the colour: **Create**
writes `.saqlume/tracker/types/<key>.md`, adds the key to the project's list of
types and opens the file in the code editor. A type's file reads as the task
section of a workflow file. Its one `#` heading is the type's name with its
sign and colour, the text before the first stage is what a session working on
such a task gets after the opening text of the workflow, and its `##` sections
are its stages and events, with the marks and limits of a task's stages and a
gate last:

```markdown
# Post {sign: comment, colour: orange}
A task here is one post. The owner always publishes it.

## Material {id: material, optional}
Gather what the post is about.

## Draft {id: draft}
Write the post.

## Out {id: out, gate}
The owner publishes the post and accepts the task here.
```

A type's file whose first line is `<!-- saqlume-workflow: extends -->` is an
addition over the same type a level below, read as an addition of a workflow
file is: write under a stage, or mark it `drop`, `replace`, `after:` or
`before:`. With a key, as in `<!-- saqlume-workflow: extends feature -->`, it
lies over that type as it applies in this project, so what the project changes
in its feature reaches the type too; such a file names its type in its heading.
What an addition's heading leaves out, the name, the sign or the colour, is its
base's. A stage of the base marked `except:` with the type's key is left out of
the type, and the text of its `### … {type: <key>}` goes to it; both take the
key of any type the project has. A type over one that is not there or does not
apply, over itself in a circle, or more than eight types deep does not apply.

**Sessions with no task.** A session that holds no open task of the project's
tracker is told, beside each message of yours, to offer one before it changes
anything: to take the task there is for it, or to add one. It does a trifle at
once and answers a question as it is. What it is told is the section
`# Without a task` of the workflow. Write under that heading in your addition
or the project's to add to it, mark it `{replace}` to put your own words in its
place, such as "add a task at once, without asking", or `{drop}` to have
nothing said.

**Session names.** A heading in the project's `.saqlume/tracker/workflow.md`
says what its sessions are called: `# Sessions {name: tez, field: tickets mr}`.
`name` is a short name in place of the folder's: a session is `tez#12`, not
`tez-taxi-monorepo#12`. `field` names text fields of the tasks, the preferred
first: a session on a task goes by the first one filled, `TT-3386`, and by the
number while all are empty. Of several values separated by commas the first is
taken. Either tag may stand alone. An epic goes by its number. The names change
for new sessions alone; the window still calls the project by its folder.

The short name can also be set on the project's page, right under the project's
name: **Set a short name** opens a field, and so does a press on a name already
set. Enter or **Save** writes it into the heading for you. It begins with a
letter of any language and goes on with letters, digits, `_` and `-`, 20
characters at the most. Other projects link to this one's tasks by it too,
`tez#41`. If another project of yours already goes by that name, a line under
it warns you. An empty field brings the folder's name back.

**Other repositories of a project.** A project may be done in several
repositories: the tracker lies in the app, and some of its tasks change the
server. List the others in the project's `.saqlume/tracker/workflow.md`, a line
each, with the branch the work comes to there:

```markdown
# Repositories

- ../shop-api {main: develop}
- ~/dev/shop-admin {main: main}
```

A path goes from the project's folder, from `~/` or is whole, ten lines at the
most. A task is done in one repository. As the work begins its session names
the working copy, the main one or a worktree: in such a project saqlume does
not guess it, and while it is not named the task's **Changes** says so. From
then on the review, the commits it compares with and **Changes** are of that
copy's repository. The reviewer and the judge are told where the tracker lies,
so they find a bar that lies beside it. Once there is work in the copy, the
task cannot go to another repository. Only a list in the project's own file
counts, not one in your workflow file. The project's page says what is wrong
with the list, with the number of the line.

A file with nothing but the names of sessions and the repositories does not
change the workflow: the project goes by the shared one or the standard. When
the project goes back to the shared workflow, or its file is replaced with the
standard, both headings stay.

The list of a project's types is the `types` tag on the task heading of its
`workflow.md`, as in `# Task {types: post feature}`. Its order is the order of
the type menu, the filter and the press on the sign, and its first type is a
new task's, and that of a session's `add_task` without a type. The list of the
nearest workflow file that has one applies, the project's before yours; with
none anywhere, a project has `feature bug debt`. A task heading with a list
needs no stages under it when every type of the list is a file. A type's file
left out of the list gives no new task, but the tasks already of its type go on
by it. Types are looked for as workflow files are: the project's
`.saqlume/tracker/types/`, then `types/` beside your workflow file in
`~/Library/Application Support/Saqlume/`, then the standard; a type of yours
reaches a project only when a list names it. The standard's three types are
files too, the bug and tech debt over the feature. The `# Task` section of a
workflow file, with its stages, is the feature's file of its level, as it
always was, and its `sign` and `colour` tags are the feature's; a
`types/feature.md` on the same level gives the feature instead. A task whose
type its project no longer has wears a grey warning sign, and no session takes
or moves on a task whose type is gone or does not apply until you change its
type or mend the file. With no type of the list that applies, no task can be
made, and the new task's tab says which file to fix. **View what applies**
writes each type after the workflow: the files it is built of and its stages,
or why it does not apply. **Tracker workflow** and the project's page say what
is wrong in a type's file, such as a sign or colour not of the set, an icon
that does not pass or a name off the rule of a key, by the file's name after
the lines of the workflow file of its level.

**A type's sign and colour.** The `sign` of a type's heading is a sign of the
set: `sparkles`, `bug`, `debt`, `comment`, `pencil`, `magnifier`, `chart`,
`code`, `checklist`, `globe`, `phone`, `person`, `gauge`, `chip`, `tree`,
`branch`, `link`, `tag`, `pin`, `eye`, `memory`, `clock` or `sliders`. Its
`colour` is one of the palette of sections: `grey`, `red`, `orange`, `yellow`,
`lime`, `green`, `teal`, `sky`, `blue`, `indigo`, `violet`, `magenta` or
`pink`. A full file without `sign` is drawn with a solid circle, and without
`colour` in grey; a name that is not of the set or the palette gives the circle
or grey too. The sign may be an icon of your own: `sign: megaphone.svg` names
an SVG or PNG file beside the type's file, in the same `types/` folder, by a
name of a–z, 0–9, `.`, `_` and `-` with no folder in it; the feature of a
workflow file looks for its icon in the `types/` folder beside that file. The
icon is drawn as a silhouette in the type's colour, by its opacity alone, so
that it stands among the signs of the set in either theme. A PNG without
transparency would be a solid square and is not used, and the background
rectangle of an SVG comes out as a filled square. An icon is at most 256 KB;
one that does not pass is drawn as the circle. An icon changed on disk is drawn
anew while the window is open. A click on the type on the project's page, or
**Sign and colour…** at the foot of the menu the kind's sign opens on a task's
tab, changes the sign and colour of the type in this project: it rewrites only
the tags of the type's `#` heading, and for a type the project has no file of,
the standard's or yours, it writes an addition of the heading alone. **As the
base's** leaves the tag out, so that the base's applies. **Own icon…** picks an
SVG or PNG file: the window copies it beside the type's file as `<key>.svg` or
`<key>.png` and deletes the icon no file names any more; a file that does not
pass is not copied, and the window says why. Two keys of a stage mean the same
in any type. On the stage `design` the app reviews the task's design, as it
reviews work on Review, and the session hands the stage over to you only
reviewed. The first entry onto `build` marks where the main branch is, the
start its review counts the task's work from. A stage without that meaning
takes another key, as the post's Draft takes `draft`.

**A type's fields.** A type may give its tasks fields of their own, such as the
day a post goes out and the channels it goes out in. Each field is a `###`
section under the type's `#` heading, before the first stage; its heading is
the field's name, and its tags are its key and its kind:

```markdown
# Post {sign: pencil, colour: orange}
A task here is one post.

### Day out {field: day, date, important}
The day the post goes out.

### Channels {field: channels, choices, important}
- ru: Russian
- en: English
- linkedin: LinkedIn
Where the post goes out. LinkedIn gets about one post a week.

## Draft {id: draft}
Write the post.

## Out {id: out, gate}
The owner publishes the post and accepts the task here.
```

A task keeps a field's value under its key in the header of its `task.md`, as
`field.day: 2026-12-23` and `field.channels: ru, en`. The key follows the rule
of a stage's key and cannot be changed without rewriting the headers; the name,
at most 60 characters and the key when there is none, is what the window shows
and changes freely. The kind is one of four. `date` is a day of the calendar,
written `YYYY-MM-DD`, with no time and no zone, so that a post's day is the
same day anywhere. `choice` is one of a list, and `choices` some of it, kept as
their keys in the order of the list with `, ` between. `text` is one line of at
most 200 characters. The options of a `choice` or `choices` are its lines
`- <key>: <name>`, or `- <key>` for an option named by its key, at most 40; the
header keeps the key, so an option's name changes freely too. A line
`- <pattern>: <address>` of a `text` field makes links of its numbers (below).
The other lines of the section are a hint the session gets with the type.
`important` shows the value on the task's tab and in its row; `owner` leaves
the field to you, and a session that sets it is refused. A type has at most 20
fields. An addition takes its base's fields in their order: a field with a key
of the base's replaces that field whole in its place, a field with a new key
comes after them, and `### {field: <key>, drop}` takes one of the base's away.
Fields are declared in a type's own file, and an epic's under `# Epic` of the
workflow file (below): a `{field: …}` section under its `# Task` or under a
stage stays in the text, with a warning. A field that does not read, such as
one with no kind, two kinds or a `choice` without options, is left out, and
**Tracker workflow** and the project's page say why by its line; the type still
applies. **View what applies** writes each type's fields as they apply, and the
file of a new type says in its comment how to declare one.

**A field's links.** A `text` field may say how a number in it opens:

```markdown
### Tickets {field: tickets, text, important}
- TT-{n}: https://jira.example.com/browse/TT-{n}
Keys in Jira, a comma between.

### MR {field: mr, text, important}
- !{n}: https://gitlab.example.com/app/-/merge_requests/{n}
- api!{n}: https://gitlab.example.com/api/-/merge_requests/{n}
```

`{n}` stands for the digits, once in the pattern and as often as you like in
the address, which begins with `http://` or `https://`; a pattern has no
spaces, and a field has at most 10 of them. The value stays as it was,
`!2409, api!3362`, and each number in it is a link of its own. A number stands
apart from the words round it, so that `api!3362` is no `!3362` and `TT-3279a`
no link. A whole address in a `text` field is a link with nothing declared, and
one that a pattern of the field makes is shown as its number: a value
`https://gitlab.example.com/app/-/merge_requests/2409` reads `!2409`, and the
search finds it by either. A longer address, such as one of a comment there,
stays whole, and the edit has the value as written. A line with a web address
and `{n}` that does not read stays in the hint, with a warning.

**The state of a PR or an MR.** A link in a task's fields to a pull request on
GitHub or a merge request on GitLab has a sign after it, in every place that
shows the field: a cross when its CI failed or it conflicts with its target
branch, a ring with a dot while its CI runs, a tick once the CI passed, a tick
on a disc once it is approved, and signs of their own for one that is merged,
closed, a draft or just open. Rest the pointer on the link, and a card says it
in words: the title, the CI, a conflict, who still has to approve, how many
threads are unresolved and when saqlume last asked. saqlume asks with the login
of your `gh` or `glab`, and the card tells you how to sign in where there is
none; GitHub answers of a public repository without one, though less often. It
asks while the link is in sight, every five minutes and every minute while the
CI runs, and of a link in a closed task only when you open its card. **State of
PRs and MRs** in Settings takes the signs away, and then nothing is asked.

**An epic's fields.** An epic has no type, so its fields are declared where its
stages are: sections `### … {field: …}` under `# Epic` of
`.saqlume/tracker/workflow.md`, before its first stage. They read as a type's
do, links and all, and in an addition they lie over the base's by the same
rules. An epic's tab, card and row show them, you edit them in its tab, and a
session sets them with `set_fields` and `epic`.

The window shows a task's fields wherever the task stands. The fields marked
`important` that have a value stand after the number on the task's tab, in the
order they are declared: `#41 TT-3279 !2409`, and between the number and the
title on its plates over a Conversation and in an epic's tab, and in the
heading of its own tab. They stand under the task's title in every block too,
the Archive included, above its tags: «Wed 23.12 · Russian, English», a day
with its weekday, and with its year when it is not this year's. The card under
the pointer lists every field with a value as «Name · value». The bar under a
task's stages holds each field as its kind's sign and its value, its name in
the tip. A press on a field of a live task edits it: a month's calendar for a
date, with an item to take the date away; the options for a choice, the chosen
one ticked; ticks that leave the menu open for choices; and a line in place of
the value for text, sent with Return or when you leave it and taken back with
Esc. A link opens its page in the browser, in a row and a card too, and a value
with links has a pencil after it for the edit; the tab of an archived task,
which has no card, gives such a value whole. An empty field shows its sign with
a + for you to fill in, whichever session holds the task; the tab of an
archived task hides its empty fields. A value that does not do, such as a day
not of the calendar or an option the type's file no longer has, stands as
written in a quiet colour with a warning sign, its tip says why, and the next
edit replaces it.

The search of a block looks at the fields too, and so does a session's search
of the archive and the deferred tasks. `#12` finds number 12, and `#12` in a
field that writes its numbers `#{n}`; `12` finds it and what has 12 as a whole
number in a `text` field, so `3367` finds `TT-3367` and `!3367`, and `12` finds
no date and no hour. Other words are looked for in the title, in the values and
in the names of the options chosen. An epic is found by its own number, title
and fields as well, whichever of its tasks are found. In Progress has the same
search: while words are typed, only what they find stands there, so an epic or
a release that waits for you goes too when they do not find it, and the heading
still counts them all. What was found is lit in the row: the words in the title
and in the fields under it, or the number itself. A row found by a field it
does not show, or by a day, has nothing lit.

A block whose tasks' types have a date field has an order button in its
heading: **By number**, as before, and an item for each date field, under its
name. By a day, the tasks from today on come first, the nearest first, then the
days gone, the freshest first, and the tasks with no day last, by number; an
epic stands by the earliest day to come of its live tasks, or else by the
freshest gone. In the Archive the same items stand beside **By the time
closed** and **By number**. The funnel has a group for each date field, under
its name, or a submenu for each when there are two or more: **Earlier**,
**Today**, **In the next 7 days**, from tomorrow on, **Later** and **No date**.
An unticked period hides its tasks, and a task shows only when each field's
group lets it through. The Archive has no periods. Today is your Mac's day in
its time zone. Date fields of different types with the same key are one field
for the order and the funnel, named by the first type in the project's list
that has it. The window remembers each block's order and periods.

By a day, In Progress stands all its tasks together, those waiting for you not
first; a release waiting at a gate stands with the tasks of no day. **By
number**, the block's usual order, keeps those waiting first. Its funnel has
the periods alone, no kinds or tags, and hides a task waiting for you as any
other, but not an epic or a release that waits itself. The number by the funnel
says how many tasks it hides; the heading still counts them all and how many
wait.

A session reads the fields in `describe_tracker`: each type with its fields,
and each task with the values it has, a value that does not do also under
`field_problems`. It sets them with `set_fields` on a task that it or no
session holds, all at once or none, and may give `add_task` the values of a new
task's fields. A field the type lacks, a value the field does not take and a
field marked `owner` are refused, and nothing is written. With the values it
read given as `expected`, a field you changed in the meantime is refused too,
so that the session does not undo your choice. Each field `set_fields` changes
leaves a note in the task's conversation of who set it and to what. What you
set writes nothing in the conversation, but the session holding the task hears
of it. A new type leaves the task's values in its header: the fields the new
type lacks are not shown and come back with the old type. A closed task's row
in the archive keeps its values, so the Archive shows them and stands by them.

**A project's page.** The **Project** tab has the project's short name, a
button for a new session, and the project's folder with links to the Finder, to
your code editor and to its page on GitHub or GitLab. The **Tracker** card
below has a button each for a new **Task**, **Epic** and **Scenario**, and says
which workflow the project goes by, with the buttons that change it. While
there is no tracker, a button in its place starts one and copies the open tasks
of the project's task file into it.

**The types of a project's tasks.** Under it the **Task types** card lists the
types a task of the project can have, the first of them, marked **default
type**, given to a new task unless another is chosen. The star, **Make
default**, puts a type first. A click on a type changes its sign and colour,
**Open type file** opens the file the project has for it, and **New type**
makes another. The bin deletes a type: when open tasks have it, the window asks
which type to give them, and says how many would lose their stage or have
fields hidden. Closed tasks keep the type. A deleted type stands under **Not
offered**, and **Return** offers it again, though the tasks given another type
keep that one. A type of the project's own that no task and no other type uses
is erased with its file, and no button brings it back; the window says so
before you delete it. The last type a new task can get cannot be deleted.

**The project's work in the centre.** The page of a project with a tracker has
three tabs: **Project**, **In Progress** and **Analytics**. **In Progress**
shows the same tasks and epics as the block of that name, over the whole
centre, with their stages and, under the title, what the session does now. They
stand by number; the tab itself says how many wait for you. Under an epic, **In
progress**, **Pending** and **Done** fold by a click. Tasks done and epics
closed stay at the foot of the tab for a day. A click on a plate opens its own
tab at once, not its session's Conversation. The three tabs with signs at the
right of the bar of tabs turn the view of them all: in full, compact or in a
line. An epic's tab has its own three, beside its **Tasks** and
**Conversation**, and each epic keeps its own view.

**How the work goes.** The **Analytics** tab of a project's page shows how its
work went over the last 7 or 30 days or all time, each number with the period
before's under it. **Review**: how many tasks passed review at the first round,
how many took two or three and more, how many met the limit of rounds, and how
many defects first rounds and later ones found. **The bar**: how the judge
sorted the findings, defects, not defects and unconfirmed, by point of the bar,
how often the bar said nothing, and which points caught nothing. **What reached
you**: at Trial and Acceptance, how many times work was handed to you, how much
of it you accepted at the first handing, and how often you asked for changes
there or sent it back. **Offers**: how you decided them, how often as the
session advised, and how many wait for you now. **Times**: the tasks closed, by
kind, how long a usual one took from its first take to its close, and how much
of that it waited for you. **Reviewers** sets the models that reviewed side by
side, once there are two. A click on a number lists its tasks, and its findings
where it counts findings; a task in the list opens. **Over time** draws the
main ones as charts by day, week or month, with the changes marked on each: a
new model of the reviewer, the judge or the author, three results in a row, a
rule added to a stage, a point new to the bar. The pointer on a point says what
it came of, a click lists its tasks, and **Before and after** in a change's row
counts the numbers from that change, beside as long before it. Under what
reached you stand the rules of each stage and your words before returns and
changes asked. **To a rule** puts the words in a field to edit into a rule, and
**Add** writes it: one line under **Owner's notes** of that stage in the
project's workflow file, or of the type's file when the stage is its own, which
sessions get with the stage's text from then on. **Not needed** stops showing
them. Each rule shows when it was added and how many returns came after it, and
**Remove** takes it out. A project without a file of its own gets an addition
that holds the rule; a project whose file does not apply takes no rule until
the file is fixed. A stage has at most ten rules of up to 500 characters each.
Results of review gather from this version on, and changes asked at a gate are
told apart from it too; before it, only steps back count.

**Releases.** With the standard workflow, a task that is done goes into the
next release: the first one done makes it, and the **Releases** block shows it
first as **Next release**, with its count of tasks and its stage. A task made
before the tracker had stages and never moved onto one goes into none, and a
dropped task leaves an open release. A release goes through stages of its own,
Changes, Version, Verify, Build, Trial, Acceptance and Publish, led by a
session that ▶ on it starts, as on an epic; two more tools are the lead's:
`take_release` makes it the lead, and `set_release` gives the release its
version as its title and, on the last stage, closes it. Once the lead has moved
it onto a stage, the release gathers no more tasks, and the next task done
makes a new next release; until it has a version, a started release is called
by its number, as Release 9. The gate before Publish holds in either mode: its
**Accept** lists the tasks of the release, and your press accepts those very
tasks. Your words accept it too, «#7 accept release» in its card or in the
lead's console, but only the tasks it was handed over with: once one has moved
in or out since, they accept nothing, and the lead hands the release over
again. A task moved into the release or out of it after your acceptance, or
deleted with its epic or on its own, takes it back, and the release waits for
you again. A task of it that is not done holds the release: it is not accepted,
published or closed, and its card offers **Move the unfinished to the next**
instead. Closed, the release goes into the archive with the list of what it
shipped. **Release: next ▾** in a task's card, the rocket on its tab's bar,
moves the task into another open release, into a **New release…** named by a
version or a word, such as hotfix 0.5.1, or out of any; set before the task is
done, it sends the task there rather than into the next. A change that ships in
several packages goes into the release of each: **Add to release** puts the
task into another open release beside its own, a done task its closed release
shipped too. The button then names every release of the task, the menu ticks
them, and each open one has its own **Take out of …**; a closed release keeps
its tasks. A release's tab lists its tasks, each with **Take out of the
release** and **To release ▾**, and says where else a task is, «also in 0.5.0».
A task for a bug in a shipped version can say so with **Found in release ▾**,
the magnifier on the tab's bar, a list of the closed releases, newest first. A
session sorts releases too, where the project's rules split them, by package or
by date: `add_release` adds a release, and `move_task` moves a task, done or
not, into another open release or out of any; with `add` it puts the task
beside its releases, and a task in more than one names the release it leaves
with `from`. Its move is noted with the session's name in the conversation of
each open release the task left or entered and, while the task is not closed,
in its own; those releases' leads hear of it. The lead hands its release over
naming the tasks it summed up. A move after that stales the handing over, and
neither your words nor the button accept the release until its lead hands it
over again: you accept the composition the lead saw. `{releases: none}` on the
workflow's Release heading, or a full copy with no Release section, turns
releases off: no task goes into one, and the releases already open stay in the
block marked releases off and take no change until they are on again.

▶ on an epic starts a session in the project's folder that leads the epic, and
asks how it works: **With me** (it waits for your word at every gate of the
workflow, see **Stages** above) or **On its own** (it passes the gates in
between, and each task's work still waits for you). The lead writes into the
epic's feed what it decided or is doing, so the epic keeps the story once the
session is gone. What you type into its console, other than its `/` and `!`
commands, is kept beside the epic, and **Your words** in the bar shows it. The
epic's ⋯ switches between the two and releases the session. **Close the epic**,
the tick on its card, waits until each of its tasks is done, dropped or on
review, and closes those on review with the epic. At the epic's Summary your
verdict is **Accept** or the phrase its lead names ("#12 accept epic"), as on a
task: the lead closes the epic, its tasks on review with it, and then cleans up
after itself and its tasks; with no lead live the epic closes at once. The
lead's work ends with the epic's close, not before: until then it keeps its
session and offers you no command that ends or clears it. A session whose last
open task, epic or release is closed, by you or by the session on your verdict,
is ending, and so is an epic's lead once you press **End the session** in its
⋯. saqlume tells it so with the close. If the two of you agreed on what it
takes next, it takes that and goes on. Otherwise it cleans up after itself as
its project's rules say and calls saqlume's `ready_to_end`. A session with no
open work calls it too, once it has done what you asked and nothing is left to
ask you. Its row then says **finished**, and its Conversation asks over the
prompt: **End the session?** Nothing ends until you answer. **End it** deletes
the session the way the red bin on its row does, with no second question.
**Keep it** leaves the session in the panel, and so does writing to it; one
with no task is then not asked about again until you write to it. The mouse
answers at once; from the empty prompt, ↑ moves the keys to the question and
Escape takes them back. While words of yours stand unsent in the prompt, **End
it** cannot be pressed. A session that does not say it has wrapped up is not
asked about; while a lead wraps up, the ⋯ offers **End the session now**, which
unloads it at once and keeps its conversation. A lead already open in the
window is opened instead. ▶ on a task outside an epic sends it **To the current
session** or **To a new session…**, which asks how it works, as ▶ on an epic
does; the ⋯ of the task's card switches between the two, and a task of an epic
works the way its epic does. An epic or a task outside an epic working on its
own says **on its own** on its row, after its stages. A session started on a
task or an epic is named after the project's folder and the number, as
`saqlume#12`; one that takes it under another name suggests
`/rename saqlume#12` to you, unless it is at work on something else too. A
project may name its sessions its own way: see **Session names** above. What
you write in a task's or an epic's conversation reaches the session that works
on it: typed into its console when the window shows it, otherwise as a note the
session gets before its next command.

**Routines.** A routine is a task saqlume runs on a schedule, on an event or by
hand: a look at the mail for new issues every half hour, the models run every
night, a check of the release tomorrow at nine, the app started in a terminal.
It has no number: its address is its key, `@check-mail`, small Latin letters,
digits and dashes, which names its folder, `.saqlume/routines/check-mail/`. A
project needs no tracker for it: with neither, the **Routines** tab offers
**New routine**. A key written so in a task's feed or a conversation is a link
to its tab. They stand in the **Routines** tab of the right panel, a block for
each kind: **By Hand**, **One-Time**, **Periodic** and **On Events**, and those
closed in **Archive**. The **+** of a block makes a routine of its kind, with
its key, filled from the title until you type your own, when it runs, what it
runs and its limit, each picked from what the form offers; a press in its tab
changes all but the key later. A key another routine has, open or closed, is
taken. A periodic one runs every so many minutes, hours or days, the next run
counted from the end of the last and at least 5 minutes after it; at a time of
day on the days of the week you mark; once a month, on the day you pick, at a
time of day. One of one run runs on the date and at the time you pick, which is
to be ahead. A month without that day has its run on its last day, so the 31st
is the last day of every month. A routine of one run that found nothing is done
and goes into the archive; one that found something, met its condition or
failed stops and waits for you, and **New time** in its tab gives it another
run. A time a run asks for never moves a routine of one run: it is said in the
run's line, for you to see. A time of day is in the time zone the Mac had when
the task was given one. With **Only when you're away from the Mac** ticked
under **When**, a run that comes due waits until you are away (**While you are
away**, below). It runs a command, typed or a file picked with **Choose
file…**, an agent's session with the agent, login and model you pick, or a
command and then, when it ends with `found` (below), a session with what it
found. A run longer than its limit, 2 hours unless you pick another, is stopped
and fails; a session's time waiting for you does not count. A block lists each
routine with its sign, a person for one run by hand, two arrows in a circle for
one that repeats, an alarm clock for one of one run and a bolt for one on
events, its key and its rule on one line, the key first, its next run, its last
run, **not run yet** for one of one run that has not run, and a pill:
**RUNNING**, **RUN PAUSED**, **WAITING FOR YOU**, **AWAITING IDLE**,
**PAUSED**, **CONDITION MET**, **NEEDS ALLOW** or **OVERDUE**. The routines
whose pill says **PAUSED** stand last, under **Paused · N**, folded until you
press it; one paused while its run goes keeps its place and the run's pill
until the run ends. ▶ on the row of one that repeats or is run by hand runs it
now. In another tab, or among the Agents, a block goes by its whole name,
**Periodic Routines** or **Routine Archive**, and the tasks' **Archive** is
**Task Archive** outside Tracker. A task's tab holds the rule, what it runs,
the limit and the next run, which a press moves once, with a reason, while no
run goes; **Run now**, **Pause** and **Resume** for the schedule, **Pause the
run** and **Go on** for the run itself, and **Close** as done or dropped.
**Runs** above the conversation lists the latest runs, each with when, how
long, its end and its report; a press opens the run's log, or the console of
its session while it lives. A closed routine goes into the routines' own
archive, `.saqlume/routines/archive.jsonl`, and its tab keeps the same list,
read only, with **Reopen**; a run whose log is no longer kept says **log
deleted**. saqlume's helper keeps the schedule, so commands run while the
window is closed, and a session waits until the window is open and the Mac has
been awake for a minute: a Mac with its lid shut wakes for moments, too short
for a session. **Run now** waits for no such minute. Runs missed while the Mac
slept or saqlume did not run make one line, **missed**, and one run that
catches up. The routine's folder holds `routine.md`, `runs.jsonl` with the last
500 runs and `state.json`, the task's memory that its runs read and write; the
logs, the last 30 a task, lie in
`~/Library/Caches/com.saqlume.Saqlume.helper/routine-runs/`.

**By hand.** A routine run by hand has no time and no pause: it goes when you
press ▶ on its row or **Run now** in its tab, or when a session or a script
asks for it, and however a run ends, it stays ready for the next. When it runs
a command alone, **Where** in its settings, opened by a press on the command in
its tab, says where the command goes: **In the background**, as any other
routine's, **In the lower terminal**, under this project's Conversation open in
the centre, or **In its own terminal**, one of the window's that goes by the
routine's title. With no such Conversation in the centre, or its terminal busy,
the lower one gives way to the routine's own. ▶ shows the terminal with the
keys in it, and while the command goes, the button on the row brings it back; a
run a session or a script asked for opens its terminal out of sight. A command
in a terminal reads what you type, has the local network and all the folders
your terminals have, and needs saqlume's window open. It has no limit and no
log. Ctrl-C ends the run with no failure, and so does closing the terminal; a
failure has no banner while you look at its terminal. The aliases and functions
of your shell's files are not there: read the file in the command itself,
`. ~/.nvm/nvm.sh; nvm use`, or put it in a script. A command moved from the
background to a terminal by a session waits for your **Allow**.

**On events.** A routine on events has no schedule: it runs when one of the
incidents saqlume watches for begins, gets worse or ends, as the disk filling
up, Low Power Mode, a battery running down, a login near its limit or the
network gone. Under **When** you pick **On an event**, the event and its
moments, and **Another event** adds one more. It hears what happens while it is
open: what came while it was paused or waited for **Allow** it is never told.
Runs are apart by at least as much as **Between runs** says, 5 minutes unless
changed; what happens meanwhile waits, and the next run gets all of it. A run
that failed is tried once more, and its events with it. When ten runs in a row
each began on something that happened during the run before it or within five
minutes after, the routine is paused and waits for you: its runs were setting
each other off. A row says which of its events will not come as things stand,
because their alert is off, monitoring is off or this Mac has no such thing. A
disk so full that the run's beginning cannot be written holds the run back: the
row says so, and it starts once there is room.

A command in the background runs in the project's folder through your shell,
with the PATH your terminal has. The helper runs it, so macOS gives it neither
the local network nor your Documents, Desktop and Downloads folders: for those,
let the task run an agent's session, or run it by hand in a terminal. A command
a session set, or one changed in the file rather than in the window, does not
run until **Allow** in its tab. The command gets `SAQLUME_ROUTINE_KEY`, the
routine's key, `SAQLUME_ROUTINE_RUN`, the run's id, `check-mail-12`,
`SAQLUME_ROUTINE_STATE`, the path of a copy of `state.json`, not there until
the first is written, which it may rewrite with JSON of up to 64 KiB, kept even
when the command fails, `SAQLUME_ROUTINE_RESULT`, the path of its result file,
and `SAQLUME_ROUTINE_EVENTS`, the path of a JSON file with what the run was
told of, `{"events": […], "dropped": 0}`, each event with its `kind`, `moment`,
`at` and `data`, and `over` when the incident has ended since. A run told of
something also gets the last of it as `SAQLUME_ROUTINE_EVENT`,
`low_power_mode:ended`. A nonzero exit or a signal is a failure, and zero
without a result file is nothing new. The result file holds lines of
`key: value`: `outcome: nothing`, `found` or `stopped`, the last when the
condition is met and the runs stop; `report:` one line; `next:` a time with its
zone, as `2027-01-02T09:00:00+05:00`, from a minute to 90 days ahead, and
`reason:` why, to move the next run once. Any other key or value fails the run
as `bad result`. The report is the file's, or else the last line the command
printed.

A session gets the run in its prompt, takes it with `take_task` and ends it
with `finish_run`: nothing, found or the condition met, a one-line report, its
full report for the log, the task's memory and, if it says so, the next run.
When the routine's text says to add tasks for what it finds, it does so with
`add_task`, marked with the routine's key, after looking among those its runs
added before. A session that found nothing is removed once its turn is over,
its row gone from the list, so empty runs do not pile up; once you write to it,
in its prompt or its Conversation, it stays yours. One that found something or
met the condition stays for you. Claude Code runs in the background and only in
a folder it already trusts: start a session there once from the window. With no
login picked for the task, its session takes the one the project's sessions
use; when they use different ones, the one you last started Claude Code with
there from saqlume, or else the latest session's. A session that cannot sign
in, or whose first turn breaks off, is ended and its run fails within about a
minute, saying why; for a login, pick another in the task's settings or sign in
to that one again. A session that ended its turn without taking its run is
asked once more, and one whose turn the Mac's sleep cut is told to go on. A
Codex session that took its run and whose turn broke off looks like one whose
turn ended, and the run waits for you.

A run that found something, met its condition or failed says so in a banner,
and so does a task overdue for half an hour; a press opens the task's tab,
whether its project is open in the window or not. What ended while the window
was closed comes as one banner a task: the most important end, with how many
more. A session adds a routine with `add_task` and its `schedule` when your
words to it ask for one, which it quotes; its command waits for your **Allow**,
and a session of an agent runs at its times from the start. It can give the
task a script of its own: the script goes into the task's folder as `run.sh`,
and **Allow** shows you the command and the script before it allows them. A
script changed after waits for your **Allow** again, as a command changed
outside the window does. A session asks for a run with `run_routine`, and a
script or a git hook with `saqlume-run-routine <key>` in
`~/Library/Application Support/Saqlume/bin/`, run in the project's folder. It
says one line and exits with 0 when the run began, 1 when it was refused (no
such routine, it is paused, stopped or closed, or its command goes in a
terminal and the window is closed), 2 for anything but a key, 3 when saqlume
did not answer and 4 when a run goes on already.

A session never changes a routine by itself: it proposes an edit with
`propose_edit`, of the title, the text, the settings or the script, with why
and what a judge found. The edit waits for you in the task's conversation, with
what goes and what comes, **Accept** and **Reject**; the routine's row says
**WAITING FOR YOU** with a pill that takes you to it, and the Conversation of
the session that proposed it shows it under the prompt. An edit of what the
task runs, its runner, command or script, is accepted only in the task's tab,
through **Allow**, which shows the command and the script before it allows
them. An edit written over a task that changed since can only be rejected, and
a new edit takes the place of the one waiting. When your words ask for it, the
session decides the edit itself with `set_edit`, quoting them, but cannot
accept one of what the task runs.

**Old names.** Routines were called periodic tasks before, and what a build
before wrote or set under that name goes on working. When the helper first
readies a project's tracker after the update, it renames each routine's
`periodic.md` to `routine.md` in one commit of the tracker; until then it reads
the old name. The logs move from `periodic-runs/` to `routine-runs/` as the
helper starts, each once its run is over. A command gets every
`SAQLUME_ROUTINE_*` variable under its old name too, `SAQLUME_PERIODIC_*`, so a
script that reads the old names, and a command given before that runs
`$SAQLUME_PERIODIC_FOLDER/run.sh`, run as they did. `saqlume-run-periodic`
stands beside `saqlume-run-routine`, and `run_periodic` beside `run_routine`.
Only the number is gone: all of them take the key, and `SAQLUME_ROUTINE_KEY`
stands in place of `SAQLUME_PERIODIC_TASK`. A saqlume from before the update,
run again, no longer shows the routines in its block: their files and history
stay.

**Routines apart from tasks.** Before, a routine took a number from the tasks'
count and its folder lay among the tasks'. When the helper starts, or first
readies a project's tracker, after the update, it moves each routine to
`.saqlume/routines/<key>/`, the key made from its folder's name, and the closed
ones from the tasks' archive into the routines' own, in one commit of the
tracker; the tasks its runs added name it by its key. Its tabs and drafts in
the window go from its number to its key. A run going on goes on: its session
ends it by the number its prompt gave. A saqlume from before the move, run
again, sees none of the routines moved.

**Status bar.** A status bar runs along the bottom of the window. On its left
stand the name and state of the session the centre shows, and last how full its
context is before Claude Code compacts it; then, where its project's `.saqlume`
has a remote, whether it is saved (**Saving .saqlume**, above); on its right
how much of your Claude limits each of your logins has used and of your Codex
limits (see below), the incidents, your agents, keep awake, the closed lid, the
helper's link, memory, the processor and heat. Keep awake opens the menu that
chooses when the Mac may sleep, the same choice as **Settings → Stay awake**;
memory, the processor and heat open the charts. Right-click the bar to show or
hide each of its parts, grouped under **Session**, **Account** and **Machine**.

**Versions of Claude Code and Codex.** **Tools → Claude and Codex Versions…**
opens a terminal that lists the versions of Claude Code and Codex on your Mac
and which sessions still run the old ones. It offers to update Claude Code and
Codex and to delete the versions nothing uses, and asks before each step. When
the script is done, the terminal closes at a press of any key, and stays open
if the script fails. While old versions lie unused, a line at the top of
**Health** says how much space they take; a press on it opens the same
terminal.

**The console in the centre.** A Claude Code conversation that no terminal
shows — one running in the background, or one Claude Code unloaded — opens in a
console in the centre when you press its row or its banner. The console runs
Claude Code's own `claude attach`, so the conversation looks and answers as it
does in a terminal. Leaving the conversation closes its console, and the window
goes back to what it showed before, or to **Overview**: ← at an empty prompt,
which goes to Claude Code's list of conversations, and Ctrl-C both do. The
conversation carries on in the background, and a press on its row opens it
again. Deleting or ending the session you are on goes back the same way, or to
its project's page with nothing before it. A console whose terminal below runs
a command stays: after ← it goes back to its conversation within a second. The
consoles you are not looking at keep running, and going back to one is instant;
up to ten stay open, and an eleventh lets go of the one you looked at least
recently. Closing the window keeps them all. Quitting saqlume lets every
console go the way Ctrl+Z does: the conversations carry on in the background,
and a press on a row opens one again.

**The terminal under a conversation.** Under a conversation's console there is
a terminal for its project, below a grey strip that says **Terminal**. Press ⌘J
or **View → Terminal**: your login shell opens in the session's folder and
takes the keyboard. With the shell open and the console in focus, ⌘J moves the
focus to the shell; once more, and the shell hides. A press on the strip opens
or closes the terminal; the open one also closes with × at the right end of its
handle. Drag the strip to make the terminal taller or shorter; the closed strip
opens where you let it go, and the open one dragged nearly to the bottom
closes. Each session remembers whether its terminal was open and how tall.
After a restart every terminal is closed and keeps its height: its shell starts
when you open it, under what the terminal showed before and a faint line saying
when that was. Each session has its own history: ↑ brings back the commands
typed in this session's terminal, and a new session starts with none. Every
command also goes into the project's history, which every session of the
repository and its worktrees shares. ⌘↑ at the prompt shows it by the cursor,
filtered by what you have typed, and the letters you type go on to the shell. A
command that starts with `cd` is shown leading from the folder the shell stands
in to the one it led to, and loses its `cd` where you are there already; it
also goes into the history of the project it leads to. Ctrl-R stays the shell's
own search through the session's history. A faint line above the first prompt
says which key opens which history, and says so when the session's own history
is empty. It names ⌥⌘R too, which opens the folder the shell stands in in
Finder; while the project's history is empty, that is all it names. A choice
takes the place of the line and runs nothing until you press Return. zsh, bash
and fish keep their histories this way, and the project's history gets only
what the shell would keep itself. A line that starts with a space stays out
only where the shell leaves such lines out of its own history: zsh with
`setopt hist_ignore_space`, bash with `HISTCONTROL=ignorespace`, fish always.
Neither is on in a new Mac's zsh or bash. Any other shell keeps its usual
history, and ⌘↑ opens nothing there. `exit` closes the terminal, and the next
press starts a new shell. While a command runs in it, the console is not let go
to make room for an eleventh, and quitting saqlume or **Stop watching** its
session asks you first, naming each session and what it runs; **Cancel** is the
default.

**A terminal with no agent.** **File → New Terminal** (⌘T) opens a terminal
with no agent in it: your login shell, in your home folder, in the centre of
the window. It gets a row under **Terminals** in the Agents block, and **+** in
its card opens another one in the folder its shell stands in.

**Conversation.** Beside a session's **Console** stands its **Conversation**:
your prompts and the agent's answers one after another, with the goal and the
steps the session reports about itself through saqlume's `set_summary` tool. A
text the agent writes before calling a tool stands there too, in quiet ink: the
turn's last text is in the usual colour, and so is the one right before it when
that one is longer. It is a tab of its own over the centre, always there for an
agent's session, with no close. The **Console** tab is indigo, the
**Conversation** tab orange, and a task's tab wears the colour of the block its
task stands in, In Progress, Backlog, Deferred, Releases or Archive, whether a
session holds it or not, grey while the block has none. A task done or dropped
wears the Archive's colour at once, even while its epic is open. A tab is
filled while shown and its name alone in a muted colour otherwise; a line in
the shown tab's colour runs under the tabs. The right button on the **Console**
or the **Conversation** tab offers the palette, and the colour picked holds for
every session of the window; a task's tab takes its colour from its block's.
The Conversation's colour is worn by its filters and the line under them too, a
task's by the line under its page's heading. A little room parts the
Conversation from the tasks' tabs, and those from the files. A click on it, or
⌘Y (**View → Conversation**), shows the Conversation over the whole console; a
click on **Console**, or ⌘Y again, brings the console back with the keyboard,
and nothing else switches between the two. Over a file shown, ⌘Y shows the
Conversation. The right button on the tab opens its menu. At the foot of the
Conversation stands a prompt of its own: Return sends what you write there to
the session, Shift-Return starts a new line. What you send waits three seconds
first, and Esc takes back all still in that wait; **Settings → Conversation**
changes the wait. ⌘V there pastes a picture — a screenshot, or pictures copied
in the Finder — and a picture dropped from the Finder goes in too: each waits
over the words as a thumbnail with its ×, and goes to the agent as a picture
before them. A message's pictures stand on the page over its words, as in a
task's feed, whether you sent it from the window or from the agent's own
console; a click opens one beside the console. What the session does not take
comes back into the prompt with a note under it. A prompt you send from the
window, by the prompt or a suggestion, stands at the end of the page at once,
dimmed until the session's hook brings it; if the agent has been quiet for half
a minute and it still has not come, its mark turns red and **not delivered**
stands in place of its time. Under the pointer, the red mark says what the
window knows: the prompt has not appeared in the conversation, why is not
known, and you can send it again. A command (`/…` or `!…`) stands there too,
but one that has not come goes quietly instead: Claude Code's own commands
never reach the Conversation. While the session waits for your permission, the
question stands last on the page: **Waiting for permission:** and the tool's
name, and under it what the tool is about to do, a command or a file; a click
on it shows the console. For Claude Code's own tools (commands, files, the web)
the answers stand under it as in the terminal: **Yes** first, **No** last, and
between them what Claude Code offers, such as **Yes, and don't ask again: …**.
A click on one answers; the one you chose is marked with ✓. When the terminal
answers first, the answers go; a click that comes after it is told the question
was answered in the terminal. A question it cannot show whole, with more than
its line says among them (a command to run out of the sandbox), and one of
Codex, of an MCP tool or of a subagent, you answer in the console. So is the
edit of a file that gives the session new powers or runs code by itself, such
as an agent's settings, hooks and skills, git's folder and config, a shell's
profile, a launch agent or `.ssh`: the window shows only its path, and the
console shows the diff. Questions the session asks with options come as a card
under the page, several of them on tabs, as in Claude Code: ↑ and ↓ move the
pointer, Return and Space choose, ←, → and Tab go over the tabs, Return in your
own answer goes on to the next question, and **Submit** on the last tab, or
⌘Return, answers. In a question of several choices your own answer goes beside
the choices marked. Esc takes the question back from the session, as Esc in the
terminal does: the turn stops and the session waits for your prompt. While the
card stands, the prompt is hidden and keeps what you wrote, and the suggestions
take no clicks. Codex asks without stopping, so its question does not take the
prompt: it stands as a line over it, **Codex asks: …**, and a click opens the
same card. There Esc only folds it back, with what you marked, and you may
answer some of the questions and leave the rest. The question goes when Codex
ends its turn. If you have opened it in Codex's console, or begun a line there,
answer in the console: saqlume types nothing over it. When the console asks a
question of its own where its input line stood, as Claude Code does when it
resumes a long conversation, or Codex with a numbered list, a line over the
prompt says **The console is waiting for an answer to its question**, and a
click on it shows the console. An answer or a decision on a task you press
meanwhile waits for it, and so does a prompt you send to Claude Code, and the
line says so, a prompt standing quiet under it till it goes: they are typed
into the session once you answer the console and a compaction you chose there
has ended. A session Claude Code unloaded comes up in seconds, or in minutes on
a busy Mac: what you send it meanwhile — prompts, suggestions, tasks from the
tracker — waits as long as it takes and goes by itself, one by one in your
order. The line says **The session is still coming up**, the prompts waiting
stand under it, and Esc takes them back into the field. A prompt to Codex comes
back into the field, refused. An answer or a decision goes as a note if the
console closes first, and a prompt comes back into the field. **All**,
**Goals** and **Prompts**, hanging over the top of the page on its right,
choose what it shows, and a narrow map on its right marks the goals, the steps
and your prompts: a click on a mark brings that place into sight. ⌘F finds
words in it, in the console too, showing the Conversation with all its entries;
it finds in a markdown file opened in a tab as well: every match is marked,
Return and ⌘G go to the next one, Shift-Return and ⇧⌘G to the one before, and
Esc closes the search with the match selected. ⌘G and ⇧⌘G go on in the open
Conversation from the console too, which keeps the keys. In the Conversation
and in a task the search goes from the bottom up: the first match is the lowest
one on the screen, or else the nearest above, and the next is above it.
Conversations are kept on disk ([Privacy](#privacy)).

**Quoting a piece of an answer.** Select the words on the page and press ⌘', or
choose **Quote** in the right button's menu: they go into the prompt under the
page as a quote, each line after `>`, and the cursor stands under them for your
words. Quote several pieces and answer each; ⌘Z takes a quote back. A block of
code stays code. While the prompt holds a command (`/…` or `!…`), nothing is
quoted into it. In a task's feed the quote goes into the field at the bottom.
The tracker does not take quoted words for yours: an acceptance or a task's
number inside a quote does nothing.

What goes up past the top of the page stays in a header over it, so you always
see what the part on the screen belongs to: the goal, the step, the last two of
your prompts and the last two answers, in the order they came. A prompt after
an answer starts the header anew, with the goal alone left in it, and a new
goal or prompt pushes out the one it takes the place of as you scroll. Each
takes one line, cut short where it is longer; the lines of a prompt are joined
with ` / `. A click on a line brings its entry into sight, a Command-click on a
task's number in it opens the task, and its words select and copy like the
page's. With everything in sight there is no header.

**The tracker over the Conversation.** At the top of the Conversation, over its
page, stand the tracker's tasks, epics and releases the session holds, as in
the project's **In progress** tab, in the colours of their blocks and in the
order of their numbers. An epic or a release is a section: its number and title
on its band, an epic's state and progress at the band's right. Under an epic's
band stand all its tasks, whichever session holds them: **In progress**, open
until you click it, then **Pending** and **Done**, folded until you click them;
what you fold and unfold is kept for the session. A task in an epic's section
stands as a section inside another on the Agents panel: in its epic's colour a
step on, as a nested section takes its parent's, with a line of that colour
round it, which the panel does not draw; one of no epic stands on a plate of
that colour, as a section at the top. A click anywhere on a plate or a band
opens its tab. Their words lean toward the colour they stand on, as a row's in
a section of the Agents panel. On a plate stand its kind sign, its number and
title, and on the right the pill of its state, solid in the state's colour.
Under the title its stages stand a pill each: a stage passed with a green tick,
one skipped with a red cross and the pointer on it saying why, the stage now
solid, those ahead in a contour; a task that waits for you has its stage now in
the calling colour. At the foot stand the tasks and epics the session held when
they closed, under **Done**: all of them, however long ago, the first done at
the top. That section is open at first, and folded it stays so for the session.
With nothing else over the Conversation they stand there at once, with no
**Done** over them and never folded. The done tasks of an epic shown are in its
own **Done** instead, and one dropped is in the Archive alone. At the right of
the bar of tabs, while the Conversation is shown, stand three tabs with signs,
one for each view: **In full**, as above; **Compact**, each task in one line:
the stages as small cells at the right with the stage now named, and a pill
only when it says more than that the task is at work, a title too long for the
line cut and the pointer on it showing the whole of it; and **In a line**, the
tasks one after another on short plates, each its number, its important fields
and its stage now, a done one its state in the stage's place, the pointer on
the number showing the title. A routine whose run the session does has no
stages: its plate has the pill of its row, **RUNNING** or **WAITING FOR YOU**
say, in all three. **In progress** and an epic's tab have the same three. A
session starts in full while its tasks are of no epic, and compact with an
epic, unless you ask for another (**Settings you ask for** below); the view you
press is kept for the session. The plates take up to half of the Conversation
and scroll beyond that; drag the line under them, or the one under the header
below them, to give them more room or less, and double-click it to go back.
While you drag, faint lines show where to bring it for the height the plates
have in your other sessions. Each session keeps its own height, after a restart
too. A task the session let go of and another closed is not under **Done**. A
file the Conversation names by its name alone is looked for in the folders of
the tasks the session holds, then of those it let go of and those it closed;
when several have it, a Command-click on it offers a menu of them. At the end
of a turn the agent may leave suggestions, messages you might send it next.
Under the console they stand on the **Terminal** strip: a click sends one as it
is, and a Command-click puts it into the console's prompt for you to finish. In
the Conversation they stand under the agent's answer: a click sends one, after
what you have written in the Conversation's prompt, and a Command-click puts it
into that prompt. A draft the session left for you to finish (marked ✎ in the
Conversation) a click only puts in. A command (`/…` or `!…`) goes to the agent
alone: while one is in the Conversation's prompt or on its way, the other
suggestions there take no click, and while the prompt holds anything else, the
commands take none. A session may suggest a command for you to run, written
`! command`: a click runs it in the agent's console as if you had typed it
there, and one that cannot be undone the session leaves as a draft. The earlier
ones go grey there and take only a Command-click, and one you chose goes grey
in both places; wipe it from the Conversation's prompt unsent and its colour
comes back. The ones that take no click now are fainter still. When a turn
ended on an error and the agent left no suggestions after it, the window offers
its own, **★ continue** and **try again**, under the error in the Conversation
and on the **Terminal** strip, and they work the same way. A turn Claude Code
cut itself, on a refused permission or for a reason of its own, leaves the same
red entry where it broke off, which says why in the window's language. In the
Conversation a Command-click on a task's number in a suggestion opens the task,
except in a command run with `!`. An address or a path in a suggestion opens
nothing: the click is the suggestion's. A session that keeps working is
reminded to update its step.

**A new session.** To start a new Claude Code session, press **+** in the
heading of the **Agents** block on the left, or ⌘N (**File → New Session…**),
and pick a folder. **+** on a folder's heading in the Agents block starts in
that folder: a project's folder (a git checkout, a `.saqlume`, or a build file
such as `package.json`) goes straight to the new session's dialog, and any
other opens the picker there. **File → New Session in Folder** lists the last
ten folders you started a session in from the window, and starts in them the
same way. **+** on a tag's section does the same with the tag's folder, and a
new session started there goes under that tag. If Claude Code does not trust
the folder yet, the dialog says so: at the launch Claude Code asks in the
console whether to trust it, and without that trust the session does not start.
**Trust this folder** under the warning writes Claude Code's trust of the
folder into its own file ahead of the launch, as accepting its trust prompt
there would. Claude Code looks for a trust no higher than the root of the git
repository a folder is in, so a new repository inside a trusted folder needs
its own. The home folder has no such button: Claude Code never keeps its trust.
A session working in a folder other than its heading's has a **+** of its own:
it skips the picker and starts in that session's folder, under its login. The
folder sign on a section's heading, and in the card of a session's row, opens
that folder in Finder, and **</>** in a session's card opens it in a code
editor: Visual Studio Code, Cursor, Windsurf, VSCodium, Antigravity IDE or Zed.
⌥⌘R and ⌘O, or **File → Show in Finder** and **File → Open in Code Editor**, do
the same for what the centre shows: a session, or a project on its page. The
buttons name these keys only there. Where Zed puts the folder, in a window of
its own or beside the projects of the window in front, is Zed's own setting
`default_open_behavior`. **Settings → Code editor** picks which editor, or has
saqlume ask each time.

**Sections and tags.** The sessions stand in sections by folder. Tags of your
own group them further within a folder, «regression» or «next sprint», say:
**Put under a tag** on a session's row puts one on it, takes it off, or starts
a **New tag…**, and **Settings → Agent tags** renames and deletes them. Drag a
section by its heading to put it above or below its neighbours; the crossed-out
eye hides the section until one of its sessions calls you. A folder becomes a
section once two sessions work in it. The pin in a section's card keeps the
section with one session or none. A lone session under another folder's heading
has **Make it a section** in its card: it pins the folder of its project, and
the session moves into a section of its own.

**The project's row.** A project's section starts with a **Project** row: a
folder you pinned, or one where a session works that is the main checkout of a
repository or keeps a tracker. The row wears GitHub's or GitLab's mark when the
repository's `origin` is there and shows the project's page in the centre: its
name, its folder and **New session**, and for a project with a tracker two more
tabs, **In Progress** and **Analytics**. While the page is shown, the right
panel shows that project, even with no session in it. In a pinned section with
no session, the **Project** row is the only one.

**Colours of sections and blocks.** A section of the **Agents** block can wear
a colour of its own, so that you find a project by eye: its ground, the band
under its heading, and its name and buttons. A section is grey until you pick
one; a section inside another takes its parent's, a shade lighter on the dark
theme and darker on the light one. The circle on a section's heading opens the
palette: grey and twelve colours in the first row, and the same twelve muted in
the second, each under its own. The colour you pick stays, and **As it was** at
the end of the row takes your pick away. Any other block can wear a colour of
the palette too, picked in the card the ⋯ at the end of its heading opens: it
is grey until you pick one, and the robot gives it the colour of the section
the session in the centre stands in. **Charts**, **Alerts** and **Processes**
can follow the machine instead: with the triangle under the robot, the block
turns red while a critical incident is open, orange while a warning incident
is, and grey while none is or while the machine is not watched: the helper is
silent or monitoring is off. The incidents in the status bar wear the same
colours. A hook waiting for you does not change it.

**The new session's name.** Once the folder is picked, a small dialog asks for
the session's name. It starts as the folder's name, or the short one the
project gives its sessions (**Session names** above), with -2, -3 and so on
when a session of that folder already has it, and is selected, so you can type
your own over it. **Start** runs `claude --bg --name=<name>` in that folder in
a console in the centre of the window. If Claude Code asks whether you trust
the folder, answer it in that same console. Once the session goes to the
background, the same console shows it, as it shows any conversation. If the
launch fails, Claude Code's own words stay on the screen, with **Try again**
and **Close** under them; **Close** brings back what the centre showed before.

**The theme of a new session.** A Claude Code session started from saqlume
wears saqlume's own theme, so its text, grey lines, prompt ground and selection
are the colours the window draws the Conversation in. Before the launch saqlume
writes `saqlume.json` into the `themes` folder of Claude Code's configuration —
`~/.claude/themes`, or the one under `CLAUDE_CONFIG_DIR` — and adds
`--settings '{"theme":"custom:saqlume"}'` to the command. When the window
switches between dark and light, saqlume rewrites that file, and every session
wearing it turns with the window a moment later, without a restart. Your own
theme setting stays as it is, and sessions you start yourself keep it; `/theme`
lists saqlume's as well. If the file cannot be written, the session starts in
your own theme.

**Several logins.** If you have several Claude Code logins, the new session's
dialog shows them too. It picks the login the folder's sessions use; when they
use different ones, it picks none, and **Start** waits for your choice. A
folder with no sessions gets the login it was last started with from saqlume.
The first time, saqlume takes your `~/.claude-auth-*` folders and the shared
login; **Settings → Launch** adds, removes and hides them, and its **Add
login…** opens the picker in the folder that holds your logins.

**A new Codex session.** When Codex is installed too, the new session's dialog
asks which agent to start and offers the one you started last; **+** on a
session's row starts the same agent as that session. Codex has one login, so
the dialog asks none for it. It has no background mode and no flag for a name:
**Start** opens a terminal of the window in that folder, runs `codex` there and
makes the session saqlume's. Once Codex shows its prompt and waits for you,
saqlume types `/rename <name>` into it and presses Return; a line you had typed
there by then is cleared first. If Codex shows no prompt within a minute — held
at its folder or update screen, say — saqlume types nothing: the row then goes
by the name in yellow, and its card offers `/rename <name>` to type into the
terminal or to copy. That terminal has no row under **Terminals**: the Codex
session's row stands for it and is highlighted while the centre shows it.
Leaving Codex — Ctrl-C, `/quit`, or ← to its list of agents — closes the
terminal, and the window goes back to what it showed before; the conversation
goes on in Codex's server, and its row remains in the panel: as it is while the
server keeps it, about half an hour, and grey and unloaded after that, as an
unloaded Claude Code conversation is. A press on the row opens it again. If
Codex ends with an error, its terminal stays with the error on the screen and
comes back under **Terminals**.

**The robot.** The robot in the status bar shows what your agents are doing: it
sleeps while none of them is at work, its lamp is lit while one is, its antenna
bends when one waits for you, and it rings when one is calling you. A press on
it opens the session that has shown it the longest.

## What it does

- **Finds agent sessions** by their executable and its code signature, and
  tells sessions of the same project apart by name, start time and resources.
- **Says which Claude Code login a session signs in with**, if you keep
  several. A session started with `CLAUDE_SECURESTORAGE_CONFIG_DIR` (or
  `CLAUDE_CONFIG_DIR`) set shows a short word beside its name: `c1` for
  `~/.claude-auth-1`, `work` for `~/.claude-work`. `/status` inside such a
  session names whichever login last wrote the configuration they share; the
  word is the login the session actually uses. A plain `claude` shows none.
  A background conversation shows the login of the window it was started
  from, even when Claude Code runs it in a process it started beforehand, and
  so does a conversation Claude Code unloaded.
- **Counts the sessions a session started** — `codex exec`, `claude -p` — on
  its row, before its load: `›9`. They have no rows of their own. The card says
  which programs they are, how many are at work and how many wait for you; the
  load of the session includes theirs.
- **Takes you to the session** you pressed, in whichever terminal it lives. A
  Claude Code conversation no terminal shows opens in a console in the centre
  of the window.
- **Names a session in any card as a link.** A card that names a session — the
  holder of a phone, the session of a process, the agents in a worktree — puts
  the sign of its program before the name, Claude's or OpenAI's, and a press on
  the name does what a press on the session's row does. The words of every card
  can be selected with the mouse and copied.
- **Keeps the Mac awake** while agent sessions are running, and lets it sleep
  when they are not. It can hold a closed lid too — **Settings → Stay awake →
  Hold a closed lid too**, off unless you ask for it, and let go on its own
  when the Mac gets hot, when the charge falls below 20%, or after a time limit
  you set there (eight hours unless you change it). With the lid held closed
  and no other displays connected, saqlume also puts the built-in screen to
  sleep. Opening the lid lets macOS wake it normally.

  How firm that hold is depends on one privilege. Without it saqlume can only
  set a kernel flag that macOS clears whenever it reconsiders the lid — and
  plugging the charger in while the lid is shut is what makes it reconsider:
  macOS spends about seventy seconds on a startup chime it cannot show, clears
  the flag, and the Mac sleeps. saqlume warns you the moment the charger goes
  in, while there is still time to open the lid; pulling the charger out is
  safe. Grant the privilege once and the hold survives all of it:

  ```
  sudo /Applications/saqlume.app/Contents/Resources/install-lid-grant.sh
  ```

  It allows exactly two commands — `pmset -a disablesleep 1` and the same with
  `0` — and nothing else. `--print` shows the line before anything is
  installed, `--remove` takes it back and lowers the flag saqlume raised, and
  the **Sleep** tile says what kind of hold you have. One caution: the flag
  those commands set belongs to the machine and outlives the app, so stop the
  helper before deleting saqlume — otherwise the Mac can be left unable to
  sleep at all, and only `sudo pmset -a disablesleep 0` brings it back.
- **Warns** through Telegram when a rule fires: a burst of processes, sustained
  CPU, a tree of identical descendants, an agent that looks stuck in a loop,
  memory pressure, thermal pressure, swap growth, a disk running out or a limit
  of Claude or Codex running out.
- **Stops a tree** only on your explicit confirmation, and re-checks the target
  at the moment of the stop rather than trusting what it saw earlier.
- **Unloads or deletes a Claude Code background conversation** from its row's
  card. The red stop square asks once and runs `claude stop <job>`: a turn in
  progress is cut off, the conversation is kept up to that point, and its row
  turns unloaded. The bin, on a running conversation or an unloaded one, also
  asks once and runs Claude Code's own `claude rm <job>`, which stops the job
  if it is running and deletes it and its worktree, if it has one. A worktree
  with uncommitted changes or unpushed commits stays, and saqlume shows what
  Claude Code said about it. A Codex conversation no window shows has only the
  bin: it asks once and runs `codex delete --force <id>`, which deletes the
  conversation for good. Codex unloads such a conversation by itself, half an
  hour after its last window closed; its row then turns grey and unloaded and
  keeps the bin. A Codex conversation saqlume never showed as a row has no row
  at all, unloaded or not. The row of a Codex window has the bin alone: it asks
  once, closes the window and deletes the conversation with
  `codex delete --force <id>`. A window whose conversation Codex has not saved
  yet — it saves none before its name or its first turn — the bin just closes.
  Codex cannot unload a conversation at once, so a Codex window has no stop
  square. On a running conversation, and on a Codex window in a terminal of
  saqlume's window, they work only while the centre shows that session: on any
  other row they are dimmed, and the tooltip says to open it in the centre
  first. A conversation in another program's terminal keeps both on every row:
  the centre cannot show it. The question opens with a plate that names the
  session as its row does — its sign, name, state, folder and job, or `codex`
  for a Codex window.
- **Shows the phones adb sees**, in a panel block of its own, and moves one
  onto Wi-Fi with a single press: it reads the phone's own Wi-Fi address,
  restarts adb on the phone in TCP mode, and connects to that address. The
  address a phone answered at is remembered, so when the adb server
  disappears — which it does — you can reconnect without reaching for the
  cable. A phone is called by the name it goes by, such as «Galaxy A55 5G»,
  rather than a model code like `SM_A556E`, and its card under the pointer adds
  the maker, the model and the Android it runs. saqlume never starts an adb
  server by itself and never kills one: a server started in the wrong place
  holds the port while being unable to reach the phone, and killing a server
  takes every running `adb logcat` with it. Raising one is a button, and it is
  the only thing here that needs the `adb` binary at all — the rest is a
  conversation with the server nothing else can disturb.
- **Shows the iPhones and iPads macOS sees**, in the same block, below the
  phones adb sees. A row carries the name you gave the device, a mark for how
  it is attached — the cable or Wi-Fi sync — and, under the pointer, its UDID,
  its model and which iOS it runs. It all comes from `usbmuxd`, the service
  macOS already runs for these devices: nothing here needs Xcode or Homebrew,
  and nothing asks your phone to trust this computer. A device is asked down
  the cable only, and what it says is kept, so a row drawn over Wi-Fi costs the
  phone not one word — and a phone that has never been on the cable goes by its
  UDID until it is. A device that has said its name stays in the list when it
  is not attached, dimmed: on Wi-Fi sync it can come and go by the minute, and
  a row that went with it moved everything below. The card of the dimmed row,
  under the pointer, offers an eraser that forgets the device; one that is
  still about comes back by its UDID and gets its name back from the next
  cable. No press here moves one of these onto Wi-Fi: Wi-Fi sync is a checkbox
  in Finder, ticked once for the life of a phone, and iOS has no counterpart to
  `adb tcpip`.

  Where that checkbox is: attach the device with a cable, open Finder, and pick
  the device in the sidebar under **Locations**. It stands there once the
  device is unlocked and has been told to trust this Mac — Finder's own ask,
  and the one saqlume never makes. Then, with **General** chosen at the top of
  the window, tick **Show this iPhone when on Wi-Fi** (**Show this iPad when on
  Wi-Fi** for an iPad) and press **Apply**. The cable can go after that: macOS
  keeps seeing the device whenever both are on the same network, and that is
  what draws these rows.

  A device can drop out of the list while the phone is plainly on the network,
  and its row goes dim — or away, if saqlume has never heard its name. That is
  macOS rather than the phone: a check `usbmuxd` makes on its own fails, it lets the
  device go, and then waits for the network to announce something new — which
  can be an hour. Pulling the cable out does the same, because plugging it in
  gives the phone a USB network interface, and `usbmuxd` drops the network
  device when it sees one. Neither is reachable from saqlume, and macOS does
  not allow restarting the service. What does work is making macOS look again:

  ```
  sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder
  ```

  The row lights up again within seconds. With Xcode installed a row that
  saqlume knows by name does not go dim while Xcode still reaches the phone:
  Xcode finds phones on its own, and building on one works all the same.
- **Says whether `flutter run` will take an iPhone**, when Xcode is installed.
  Flutter asks Xcode's CoreDevice whether a phone is paired and has Developer
  Mode on, and refuses the phone otherwise — even one with Developer Mode on,
  when CoreDevice has not yet loaded what it knows about it. saqlume asks the
  same service. A phone Flutter would refuse wears a lock (not paired) or an
  outlined error (Developer Mode not confirmed) instead of its link, and the
  card under the pointer says which, or that Xcode finds it ready. On the
  first, the card offers a **Pair with this Mac** button when Xcode reaches the
  phone: it pairs the phone with Xcode, and the phone may ask whether to trust
  this Mac — unlock it and answer. On the second, again when Xcode reaches the
  phone, it offers **Prepare for debugging**: that does what Xcode does before
  a build, in about three seconds. These are the two presses here that reach
  the phone itself. A phone Xcode finds ready can still be missing from
  `flutter devices`: Flutter takes its list from another Xcode tool,
  `xcdevice`, and the two can disagree for minutes after the Mac or the phone
  changes networks. saqlume asks that tool as well, and such a phone wears the
  outlined error while its card says it is not in Xcode's device list right
  now. It passes by itself. Without Xcode none of this is asked and the rows
  are as described above: saqlume looks for Xcode by its files and starts
  nothing.
- **Shows the name to run on.** The card under the pointer of every device that
  can be run on carries what `flutter run -d` wants: for an Android phone the
  name the adb server lists it under — its serial on the cable, its address on
  the network, and `adb -s` takes it as well — and for an iPhone or iPad its
  UDID. Select it with the mouse and copy it with ⌘C.
- **Records** host and agent samples for 24 hours, and incidents, finished
  sessions and stop audits for 30 days.

## Terminals

Pressing a session's row goes as far as its terminal allows, and no setting
says which one that is: a tty belongs to one terminal, so saqlume asks the
installed ones in turn and the one holding it answers.

**The tab itself, in front of you:**

| Terminal | How |
| --- | --- |
| [cmux](https://cmux.com) | its own command line |
| [WezTerm](https://wezterm.org) | its own command line |
| Terminal.app | AppleScript |
| [iTerm2](https://iterm2.com) | AppleScript |
| [kitty](https://sw.kovidgoyal.net/kitty/) | its remote control, once you switch it on |
| [tmux](https://github.com/tmux/tmux), inside any of the above | selects the pane, then brings that terminal forward |

kitty answers nothing until it is told to listen, and it listens only where it
is told. Put this in `~/.config/kitty/kitty.conf` and restart it:

```
allow_remote_control socket-only
listen_on unix:/tmp/mykitty
```

`socket-only` rather than `yes`: only something that can reach the socket may
drive kitty, and a program running inside kitty may not. Without these two
lines kitty gets the window and not the tab, like the terminals below.

The two driven by AppleScript ask macOS for permission the first time, one
dialog per terminal: **saqlume wants to control Terminal**. Refusing costs the
press and nothing else — it falls back to the row below.

**The window only:**

| Terminal | Why |
| --- | --- |
| [Ghostty](https://ghostty.org) | its scripting names windows, tabs and surfaces, but never a tty |
| [Warp](https://warp.dev) | no scripting, no command line, and a URL scheme that has never heard of a tty |
| anything else | nothing to ask |

For these, saqlume finds the application the session's terminal belongs to —
the kernel knows which processes are attached to a tty, and walking up from one
of them ends at the application that opened the window — and brings it forward.
You land in the right program and find the tab yourself, which is less than the
press promises and much more than nothing.

## Agent hooks

Hooks let an agent report what it is doing — waiting for permission, running
subagents, how far along it is — instead of saqlume inferring it from CPU. They
are optional: session discovery and sleep prevention work without them.

On the first launch of a new installation, saqlume connects hooks for Codex,
Claude and agy, even if an agent has not been installed yet. Updates and later
launches do not reconnect hooks you removed. If automatic setup fails, use
**Install** or **Repair** in Settings.

Codex runs a hook only after you have reviewed it in its own `/hooks` screen,
and saqlume cannot do that for you. Until you have, saqlume says so once in a
notification and keeps a row about it in the **Alerts** of the Health tab; both
go by themselves once you trust the hook in Codex. Where Codex is not
installed, neither appears: they wait until Codex is found where a session
would start it, or until a session of it shows in the panel. Codex remembers a
trusted hook by its place in its file, so **Install** and **Repair** write
saqlume's hooks back where they stood, and the hooks of other programs keep
their places too.

Hooks that need repair are said the same way: once in a notification and by a
row in **Alerts**. After an update the hook bridge saqlume published is older
than the new build, and saqlume republishes it by itself. You are asked only
when that did not work, or when an agent's own entries are not what this build
writes. The row carries a wrench: one press repairs the hooks of every agent,
the same as **Repair** in Settings.

An agent run with a folder of settings of its own (`CLAUDE_CONFIG_DIR`,
`CODEX_HOME`), for a second account say, does not read the usual hooks: it
reads its own folder alone. Run a session in such a folder with no hooks of
saqlume's, and saqlume says so once in a notification and by a row in
**Alerts**; the × on the row means "do not offer". The folder gets a row of its
own in Settings under its agent, where **Install** puts the hooks, saqlume's
server and, for Claude Code, the status line there. saqlume puts no hooks into
that folder without the press; hooks of its own that already stand there it
keeps in repair by itself, as it does the usual ones. When Codex's `hooks.json`
there is a link to another folder's file, saqlume does not change it: the row
says where the link leads and has no buttons.

agy keeps its hooks under a name, and saqlume writes one name of its own into
`~/.gemini/config/hooks.json`; every other name in that file is left exactly as
it was. It is the global file rather than a project one, because agy reads a
project's hooks only in a folder you have trusted. agy also runs its hooks
inside the agent's own turn rather than beside it, so saqlume asks it for four
events rather than all five.

For Claude Code saqlume also puts itself into the `statusLine` of
`~/.claude/settings.json`, the line Claude Code runs to draw its status line.
It does this to show your Claude limits in saqlume's status bar, as
`5h 32% · 7d 57%`: orange from 75% and red from 90%, grey below. Claude Code
gives a session's limits out to that command alone. saqlume reads from it the
session's id, the five-hour and weekly limits and how full the context is, and
nothing else. From its own environment it takes which login the session signs
in with, so that each login gets its own numbers. Your own status line stays
exactly as it was: it runs inside saqlume's command, gets the same input and
prints what it printed before. **Remove** in Settings gives your line back as
it stood. Every login has its limits there, its name after Claude's sign, as
`c1 5h 32% · 7d 57%`, whichever session the centre shows. Where the bar is
short of room, the last logins give way whole. Hover them to see when each
limit resets, and right-click the bar to hide them. The limits are there only
for Pro, Max and Ultra subscriptions. The same command gives the session's
context, as `context 41%` at the end of the session's line: the share of the
window before Claude Code compacts it, as `/context` counts it, in the limits'
colours; with auto-compact off, the share of the whole window. Hover it to see
the tokens, the whole window and about where Claude Code compacts, worked out
from the percent: `compacts at 400K`. It shows for every Claude Code session, a
key login's too, from its first answer; after `/compact` it goes until the next
one. Saqlume keeps the last one across a restart, so an idle session still
shows it. A folder whose own settings name a status line uses that one instead,
and its sessions send no limits and no context. After an update, Claude Code's
row in Settings asks for **Repair** once, with the reason "limits are not read
from the status line": that press puts saqlume's command in.

Codex has no such line: after each answer it writes its limits into the
conversation's file under `~/.codex/sessions`, and saqlume reads from those
files of running Codex sessions the five-hour and weekly limits and how full
the context is. The limits stand after the Claude logins, after Codex's sign
and without a login's name, as `7d 34%` on a plan with a week alone; the
colours, the fading and the hover are the same as for Claude, and a right-click
on the bar hides them apart from Claude's. saqlume keeps them across a restart.

Sessions say the numbers only while they work, so saqlume also asks for them
itself: for each login of **Settings → Launch** that is not hidden, and for
Codex. While the window is in sight, it starts your own `claude` and `codex`
for a second or two at launch, once in 14 minutes, right after a limit resets,
and when you come back to the window more than five minutes after the last
asking. The program asks its server under its own login, as its `/usage` does;
saqlume neither reads nor keeps the login, starts no conversation and spends
none of the limits. A window that is minimized or wholly covered asks nothing;
on Linux that takes GTK 3.24.41 or newer, an older one does not tell saqlume.
The exception is a login whose limits one of saqlume's sessions waits for to go
on: it is asked for once in five minutes, in sight or not and shown in the bar
or not. With all of Claude's or Codex's limits hidden from the bar, saqlume
does not ask for them either, and **Ask Claude and Codex for the limits** in
**Settings → Launch** turns it off. A question that brings no numbers, as
without a network, changes nothing and is asked again later, after longer and
longer waits.

Only the asking brings a model's own weekly limit: it stands in the bar from
75%, as `Fable 82%`, and on the card always. The card also says what is left of
your credits and how many times Codex lets you reset a limit, when the server
names them. Numbers not confirmed for over an hour are faded, those not
confirmed for over a day are not shown, and what only the asking brings goes
after an hour.

The card says as well where each limit goes at the average pace of its window
so far: `runs out ~tomorrow`, or `~70% used by reset` when it lasts. For a
limit that is 75% used and runs out before its reset, the bar says it too:
`7d 80%, until ~Fri`, the soonest one of each login. It is a rough guess: it
does not see a rush of work coming, and it says nothing for the first hour of
the five and the first day of the week. Where the bar is short of room, the
forecasts give way before any login does. **Limit forecast** in the menu of a
right click on the bar takes them off it, and the card keeps them.

saqlume also calls you about the limits: when one is 90% used and again when it
is used up, as in "c1: the weekly limit is 91% used, resets tomorrow at 14:00".
It says once when a weekly limit has reset, a model's own or one reset ahead of
time included; about the five hours only if you had used them up. The call is a
banner and, with a chat linked, a Telegram message; a limit running out also
stands among the alerts until it resets. With the window closed, Telegram says
it at once and the banner waits for the window. **Settings → Alerts** moves the
first mark to 95%, or to 80% with one more at 95%, or turns the calls off.

For Claude Code and Codex saqlume also hooks the end of a turn: a session that
has not passed its suggestions to `set_summary` since your last message is sent
back once to pass them, and then ends its turn as before.

A session with work of its own going on, a build or a check, says there too
what it waits for. Waiting for its own, its row reads **waits for its own** and
calls you only if the time it set itself has passed; waiting for you, it calls
at once, whatever still runs under it, and the banner carries its words. Its
card says what it waits for, and so does the end of its Conversation, after its
state. A session that ends a turn on work of its own and does not say is asked
once. Sessions open since before the update say nothing of it until they are
started again.

**Settings → Agent hooks** reads each agent's configuration and says what
stands there: not installed, installed, or installed but needing a hand — with
the reason beside it. What is wrong with the hook bridge is said once above the
rows, with a **Repair** of its own beside it: it is one file for every agent,
and one press republishes it for all of them. The buttons on the rows follow
what was found for that agent: **Install** where nothing of saqlume's stands,
**Repair** where something does but not as it should, **Remove** to take
saqlume's entries back out. The row of Claude Code or Codex when its program is
not on this Mac says so instead, with **Remove** if hooks stand: they start
working once the agent is installed.

Installing writes saqlume's entries into `~/.claude/settings.json`, the Codex
configuration and `~/.gemini/config/hooks.json`, and turns Codex's hooks on
where its configuration has them off. Entries that are not saqlume's are left
exactly as they were, and the file as it stood before saqlume first changed it
is kept as a backup.

The same **Install** adds saqlume's MCP server, `saqlume-mcp`, to Codex and to
Claude Code, and **Remove** takes it out with the hooks. The server is
published beside the hook bridge, in
`~/Library/Application Support/Saqlume/bin/`. For Codex saqlume writes a
`[mcp_servers.saqlume]` table into `~/.codex/config.toml`; for Claude Code the
window runs `claude mcp add-json --scope user saqlume …` and `claude mcp
remove --scope user saqlume`, and saqlume only reads `~/.claude.json`. agy gets
no server. A server named `saqlume` that is not saqlume's is left as it
stands, and the row says so. saqlume writes no permission rules for the
server's tools: whether an agent may use them without asking you is your
choice, made in the agent.

On a new installation saqlume adds the server to Claude Code by itself, once,
with the same command: when the window first opens, or before the first session
you start if Claude Code came later. If you take it out, it stays out.

## saqlume's sessions

A session saqlume started, with **New session** in the window, is one of
saqlume's own. Any other session on this Mac is not, until you make it one:
**Make it saqlume's** on its row does that, and opens a background job of
Claude Code in saqlume's console. It is for good: the panel has no way back.
Only you can press it; an agent cannot make a session saqlume's, its own
included. A session started by one of
saqlume's own, such as a `claude -p` or `codex exec` it runs for an errand, is
saqlume's too. A session stays saqlume's across restarts of saqlume and of the
agent; saqlume forgets it once its row has been gone for 30 days.

A session is saqlume's in saqlume's own terminal, so two kinds can become one:
a background job of Claude Code that no other terminal shows, and a Codex
session that runs in a terminal of saqlume's window or that no window shows. On
any other row **Make it saqlume's** is dead, and its tooltip says what to do
first: close the job in the other terminal, send the session to the background,
or start Codex in a terminal of saqlume, or continue it there with
`codex resume`. A press on the row of a Codex conversation that is not
saqlume's and that no window shows asks first, then opens it in a new terminal
of saqlume, and that makes it saqlume's. A press on the row of a job that is
not saqlume's and that no terminal shows asks first too, since saqlume can show
it only in its own console and that makes it saqlume's. A press on a row of
saqlume's opens its job in saqlume's console, not in another terminal; a Codex
conversation of saqlume's that another program's terminal shows goes on in a
terminal of saqlume, with `codex resume`. A console that shows a job that is
not saqlume's closes, and the job runs on.

A row that is not saqlume's is hatched, in the panel and in the window, and
sits at the bottom of its section, under saqlume's own. Claude Code's list of
conversations (`claude agents`) is not a session: its row is hatched while it
runs in a terminal where no saqlume console runs, and it stands under saqlume's
own sessions.

Only saqlume's sessions get the requests below and the five tools of the MCP
server that act on the window. Every Claude Code session starts the server. A
session that is not saqlume's gets from it only the phone lease (see **Phone
lease** below), the tracker's twenty-six tools (`describe_tracker`, which reads
the project's task tracker, and the twenty-five that write to it, see **Task
tracker** above), `describe_queues`, `set_queue`, `set_landing` and
`show_queue` (see **Project queues** below), `set_summary`, its goal, step and
suggestions, and `ready_to_end`, its word that it has wrapped up, and the
agent's `/mcp` there shows thirty-five tools. To one of saqlume's own it gives
a few lines of instructions and forty-three tools: `capture_screen`,
`describe_app`, `run_in_app`, `describe_run`, `stop_run` and `describe_load`
(see **Heavy runs** below), `describe_settings` and `set_setting` (see
**Settings you ask for** below), the three of the lease, the four of the
queues, the twenty-six of the tracker, `set_summary` and `ready_to_end`. A
session you make saqlume's while it runs is told that its list of tools
changed; an agent that does not follow such a change sees the tools once its
session restarts.

Every session of Claude Code and Codex can read this README through the server,
by topics and in the window's language. Ask a session of saqlume's "what can
you do?", and it tells of itself and of saqlume in one answer; ask any session
how something in saqlume works, and it answers from here. A session that is not
saqlume's speaks of saqlume only when you ask about it. Claude Code reads the
help as a resource of the server, `saqlume://help`, and does not ask your
permission for that; in Codex it is one more tool, `describe_help`, marked as
one that only reads.

Codex starts the server for each conversation it loads and does not say which
one until a tool is called. So in Codex every conversation gets the
instructions and the tools, and one of the five window tools that is called
from a conversation that is not saqlume's answers `foreign_session`. A
conversation you make saqlume's while it runs can use the tools at once.

An error that passes by itself may cut a turn of one of saqlume's sessions
short. Once the error is over, the session goes on by itself: saqlume writes to
it in its own name, as in "Saqlume: the limit has reset. Go on from where you
stopped." It does so:

- after a usage limit, once the limit has reset, sooner or later than it said,
  or once you put the session under a login that has room;
- after a lost connection, a server that failed or a sleep of the Mac in the
  middle of an answer, once the server answers again;
- after "overloaded", in a minute, then in three and in ten;
- after "Login reached its time limit" in a Claude Code that has only just
  started, within a minute.

Claude Code may tell a session that the limit is reached before it cuts the
turn off, and the session then wraps up with no error. It goes on after the
reset all the same, if it has work left that needs nothing of you. saqlume asks
it about that once; if it says that it is done or waits for your answer, it
calls you and is not told to go on. A session that gives no answer goes on.

Until then its row says what it waits for, as in **will go on automatically
once the limits reset**, and does not call you. An unloaded session is brought
back for it. What the window shows does not change, and a prompt you have begun
is left alone: the session goes on once the prompt is empty. Several sessions
under one login go on one by one, 20 seconds apart. With the window closed they
wait for it to open.

The wait ends when you write to the session yourself, unload it or close the
terminal its Codex runs in. After three tries in a row that end in an error
with no work done, the session calls you; a limit that still holds does not
count. An error that does not pass by itself calls at once, as before. So does
any error of a session in another program's terminal: saqlume cannot write to
it there. Runs of routines go by their own rules. **Go on after errors** in
**Settings → Conversation** turns all this off; you can also ask a session to
do it.

## Phone lease

One test phone is shared by every session on this Mac, and two sessions that
install onto it at once spoil each other's run. saqlume keeps a lease on each
phone for this, in its own database, and it asks nothing of any other tool.
Three MCP tools work it, for every session, saqlume's or not:

- `take_device` takes the phone, or says who has it. `for` sets the time
  (`90m`, `8h`; four hours by default, 24 at most), `apps` lists the app ids
  the holder is working on, `wait` (any duration, like `30m`) puts the session
  in the queue. The place stays until the phone comes to the session, the
  session ends or gives the place up with `drop_device`, however long the
  leases ahead of it run; a session of saqlume's that its agent unloaded for
  idling has not ended. Taking a phone you hold starts its time anew. While
  another session waits for it, only a call with `for` extends the lease, and
  by an hour at most in all, at once or in parts: `extend_until` in the answer
  says how far. So a session need not take more time than its next step wants.
  When someone else has the phone, the answer lists the other running devices
  of its kind in `others` (simulators for a simulator, emulators for an
  emulator), each free or with its holder and how many wait for it. A session
  that holds something else already is told so in `you_hold` and asked to give
  back what it does not use. A simulator or an emulator that is shut down has
  to be started before it can be leased, and the answer says so. `device` can
  be left out when exactly one phone is connected; a phone is known by whatever
  name adb or Xcode gives it.
- `drop_device` gives the phone back. Given a phone the session waits for
  rather than holds, it takes the session's place in the queue instead
  (`unqueued`). An agent never ends another session's lease.
- `describe_devices` lists the phones saqlume knows with who holds each, until
  when, and the queue.

When a phone is given back, the first in the queue gets it for ten minutes,
enough to ask again. Asking again starts its full time, even with others
waiting; if it does not ask, the phone goes to the next. An unloaded session is
brought back for this by the window, out of sight, and has five minutes to be
back. With the window closed nobody can bring it back: the phone passes it by
and its place stands until the window is open again. A lease ends at its time,
or once its session has been gone for five minutes and has not come back; the
first five minutes after saqlume starts do not count. A session that goes on
under another id keeps its phones: Claude Code after `/clear` or `/resume`, and
a Codex window after `/new` or `/resume`, from the moment Codex names the new
thread. A Codex conversation left while its turn runs keeps its phones and its
tasks itself, in a row of its own, and the window's new one gets neither. A
Codex started with a server of its own (`--no-daemon`) hands nothing on: its
old thread's phones go five minutes later. A lease survives a restart of
saqlume and of the Mac. The queue survives a restart of saqlume: the sessions
that still run keep their places and their order and need not ask again. For
the first five minutes a phone that comes free may wait for the first in the
queue, until saqlume has found that session. If a lease or a place in the queue
could not be written down, the answer still says what was done and carries
`saved: false`: it holds until saqlume restarts. When the Mac sleeps past the
end of a lease, the phone goes to the first in the queue who was waiting when
the lease ended, as if the Mac had been awake.

A session that can work on any of several devices names them all: `take_device`
with `devices`, from 2 to 16 names, instead of `device`. It gets the first of
them that is free. When none is, `wait` puts it in the queue of each, and the
first that comes free is its own; the places it has at the others stop counting
at once and go when it asks again. If you take that device for yourself, the
session goes on waiting for the rest. A device that is not connected, or a
simulator or an emulator that is shut down, may be named too: its queue passes
the session by until the device is there. When none of the named is connected
or running and nobody holds one, there is nothing to wait for, and the answer
says to connect or start one. While the session waits, the answers say in
`any_of` how things stand at each. `drop_device` with `devices` gives back, or
stops waiting for, each one named.

A running Android emulator is leased the same way. It is named by its port,
`emulator-5554`, or by its AVD name, `Pixel_4`, and the lease is kept under the
AVD name: it stays with that emulator when it starts again on another port, and
an emulator that has not yet told its AVD name cannot be taken. In the
**Devices** block an emulator's row has a sign of its own and the AVD name with
spaces, `Pixel 4`. A press on the row brings the emulator's window to the
front; an emulator started with `-no-window` has none, and its row takes no
press. A closed emulator keeps a dimmed row while it is leased, so the lease
can still be seen and released, and the triangle in its card starts it again
with its window. The pin in an emulator's card keeps that row without a lease,
for an emulator you start from the panel now and then; take the pin out and the
closed emulator's row goes.

An iOS simulator is leased the same way. It is named by its UDID, or by its
name when no other simulator or iPhone goes by that name, and the lease is kept
under the UDID. A booted simulator has a row in the **Devices** block with the
emulator's sign, and a press on the row brings Simulator to the front. A
stopped simulator keeps a dimmed row while it is leased or pinned, and the
triangle in its card boots it and opens it in Simulator. In a command, `booted`
means the one booted simulator; with several booted, name the UDID: the guard
then lets `booted` through only for an install or uninstall that no one else's
lease stands in the way of.

**Install** also adds a guard to the hooks of Claude Code and Codex. Before a
Bash command that touches a phone (`adb install`, `adb shell`, `flutter run`,
`devicectl device …`, `xcrun simctl …`, `xcodebuild -destination`,
`gradlew connected…`) it asks saqlume whether this session holds that phone.
With the guard on, a session takes the phone first: without a lease such a
command is refused with the reason, even on a free phone. Only a command that
installs or removes an app goes through without one, and on a phone another
session holds only when the holder named other apps with `apps`. A target
saqlume cannot lease, such as a name no phone goes by, is not guarded, and
while monitoring is off every command goes through. A session with no
`take_device` to call — Claude Code without saqlume's MCP server, or Codex
while `~/.codex/config.toml` lists no `saqlume` server — uses a free phone
without a lease, and is told to ask you for one another session holds. The
guard reads the command only inside the hook program; the command line, paths
and arguments are not sent to saqlume or written to any log. If saqlume does
not answer within a second or so, the command runs. The guard sees commands,
not scripts that run them, and it is not a lock. The guard in Codex has not yet
been checked on a live session. agy gets neither the guard nor the tools.

In the **Devices** block a held phone has a padlock and the time the lease ends
at its row, and its card says who holds it, for which apps, who waits, and that
the session has ended if it has. **Take** on a free phone leases it to you for
four hours; **Release** ends your own lease, or that of a session that has
ended. When an
agent session holds the phone and its row is in the panel, the card puts the
sign of the session's program before its name, and the name is a link: a press
does what a press on the row does, it opens the session's console or raises its
terminal. A held phone the block has no other row for, such as an Android phone
off its cable or an iPhone the block was told to forget, keeps a dimmed row
under its serial or UDID while the lease lasts, so the lease can still be
released. The time the lease ends comes with its day when that is not today.

A phone a live agent session holds is taken back three ways, from its card here
or in the block **Device queues** (below). **Take now** ends the session's
lease at once and leases the phone to you for four hours, past the queue. **Ask
to hand it over, take it in 5 min** and **Ask to hand it over, next in line in
5 min** give the session five minutes to finish: its lease now ends five
minutes from now, or sooner if it gives the phone back, and then the phone is
yours, or goes to the first in the queue, or is free if nobody waits. Meanwhile
the card says to whom the phone goes and by when, and **Take now** stays in it.
The session is told that the phone was taken or is wanted back, and by when:
saqlume's session opens as a press on its row opens it, and the words are typed
into it and sent as your prompt. Where saqlume cannot type it, the guard hands
the note to the session before its next Bash command instead, and that is all a
session that is not saqlume's gets; either way the session hears it once. A
session in the queue gets such a note when the phone is its for ten minutes. If
its turn is over, saqlume types the note into its console instead, even while a
job or subagents of the session still run, and a session of Claude Code with no
console in saqlume gets one opened out of sight. If the session is at work,
asks you something or has your draft in its prompt, the note waits for that to
be over. The session hears of the phone once. A hand-over under way is
forgotten when saqlume restarts; the shortened lease stays, and while others
wait the session cannot take it past that end.

The card also lists, under **Without a lease**, the last five installs and
uninstalls the guard let through on that phone for an agent session that did
not hold it: the time, the command (`adb install`, `flutter install`, …), the
app and the session. It means the guard let the command through, not that the
app was installed: the command may have failed. Installs from Android Studio,
Xcode or a terminal with no agent in it are not seen. saqlume keeps the last 30
for each phone, for seven days.

## What loads the machine

The **Load** block, at the top of the **Queues** tab, shows everything saqlume
runs that takes the processor and the memory, for every project at once. Its
heading says how many cores and how much memory are taken on the whole machine,
and the bar under it how the cores are shared: saqlume's part, everything
else's, free.

Each session has a row with its cores and memory, the busiest on top. It counts
all that the session started and the simulator or emulator it holds, whoever
turned that on. The mark before the row unfolds it: the heavy run by its name,
the device, the programs. Quiet sessions share one row, **9 more sessions**,
which unfolds too. Simulators and emulators nobody holds, what closed sessions
left running, build daemons several sessions use, the commands of routines,
your terminals and saqlume itself have rows of their own. The last row,
**outside saqlume**, is the rest of the machine in one sum; a session that is
not saqlume's is in it. A number that cannot be told is a dash, not a zero.

The card of a row has what can be done with it. A session, a run, a program or
a routine's command can be stopped, after a question; a background session of
Claude Code and a conversation of codex are ended in **Agents**. A device can
be asked for, taken, or turned off. Before it turns a simulator or an emulator
off, saqlume says who holds it, until when, what runs the session has going and
who gets it next; the session is told that you turned it off and not to turn it
on again without your word. A phone is never turned off. Where there is no
button, the card says why. The button in the heading holds the queue of heavy
runs. A click on a session's name opens it. While the pointer is on the block,
the rows stay where they are and only the numbers change.

## Heavy runs

Two sessions that each start a full test suite or a full build at once slow
each other and the rest of the Mac. saqlume keeps a queue of heavy runs for
this, with two places until you ask for another number. A run takes a place
through the wrapper `saqlume-run`, which saqlume puts at
`~/Library/Application Support/Saqlume/bin/saqlume-run`:
`saqlume-run --label <name> -- <command>` waits while every place is taken,
then runs the command. saqlume's sessions, in Claude Code and in Codex, are
told to start their full suites, model checks and full builds this way, and
`describe_load` tells such a session who holds the places and who waits, so
that it can tell you whom it waits behind. A Claude Code session that is not
saqlume's is not told. Codex tells the rule and `describe_load` to every
conversation, so one that is not saqlume's hears them too, and `describe_load`
tells it that its runs go at once. Either way, the runs of a session that is
not saqlume's go at once.

A command in a sandbox that keeps it off saqlume's socket, as Codex's default
`workspace-write` sandbox does, runs at once and says so in one line on stderr,
`saqlume-run: not queued (…): running at once`, with the setting that lets it
queue. saqlume does not change your sandbox: whether to open it to the socket
is yours to decide.

- **Codex, wide.** The sandbox gets all network, not only the socket. In
  `~/.codex/config.toml`:

  ```toml
  [sandbox_workspace_write]
  network_access = true
  ```

- **Codex, narrow, experimental.** The network is on, but Codex's proxy narrows
  it to a list that holds only saqlume's socket, its full path under your home:

  ```toml
  [sandbox_workspace_write]
  network_access = true

  [features.network_proxy]
  enabled = true

  [features.network_proxy.unix_sockets]
  "/Users/<you>/Library/Application Support/Saqlume/run/helper.sock" = "allow"
  ```

- **Claude Code with its Bash sandbox.** Add the socket's path to
  `sandbox.network.allowUnixSockets` in Claude Code's settings.

To check, ask the session's agent to run `"$SAQLUME_RUN_BIN" -- true`, or the
wrapper by its path where the variable is not set. No `not queued` line means
the sandbox lets the run through to the socket.

A script of your own project can stand in the queue too. In the Claude Code
sessions saqlume starts and in the terminals of its window, `SAQLUME_RUN_BIN`
names the wrapper, and a script that takes the command to run as its arguments
hands it to the queue with this line:

```
[ -x "${SAQLUME_RUN_BIN:-}" ] && exec "$SAQLUME_RUN_BIN" -- "$@"
```

Where the variable is not set, the line does nothing and the script goes on as
usual. Whether a run waits is the wrapper's to decide: one you start by hand,
outside saqlume's sessions, goes at once, and one inside a run that already
holds a place takes no second place.

A session that forgets the queue is reminded of it. When a command of one of
saqlume's own sessions, in Claude Code or Codex, would start a heavy run past
the queue, saqlume does not let it start and tells the session how to run it
through the queue; the session repeats the command so by itself. Whole test
suites and application builds of tools it knows, such as `flutter test`,
`npm test` or `xcodebuild test`, count as heavy until saqlume has measured
them: one that is over in the queue in less than two minutes goes freely from
then on, and any other command noticed heavy past the queue is refused the next
time. What is measured in one worktree of a project holds for all of them. A
test run whose files come from a substitution, as in
`flutter test $(cat list)`, is refused as well: with an empty list it would run
the whole suite. One test, an analyzer and a formatter are never refused, nor
is a command you type yourself with `!`. A session that is sure its run is
light adds the comment `# saqlume: light` at the end of the command and goes at
once. While monitoring is off or the helper does not answer, nothing is
refused. saqlume keeps no text of the commands, only their fingerprints.

saqlume also notices a heavy run of one of its own sessions that goes past the
queue: started without the wrapper, kept off the socket by a sandbox, or gone
at once because the helper did not answer. When such a command asks for more
than three quarters of a place's share of cores for two minutes, the Runs block
shows it under "outside the queue" with its reason, its session, the command
and the cores it uses, and the session is left one note about it, which it
reads with its next command. The note tells it to let the run finish, or to
stop it if it is not the run the session meant. What it asks for counts, not
what it gets: on a busy machine a full test suite may be left a core or two,
and it is heavy all the same. saqlume neither stops such a run nor lowers its
priority; it can be stopped in the Processes block or by stopping the session.
Beside a run that holds a place, the block shows the cores its whole tree uses.
A Gradle build often runs in a daemon left from the build before. While the
daemon works for a command, its cores, and those of the Kotlin daemon it calls,
count as the command's.

**A place held for nothing.** A run can keep its place long after its heavy
part is over: it waits for an emulator, or it hangs. When a run of one of
saqlume's own sessions has held a place for half an hour, asks for next to no
processor for the last ten minutes, and another run waits that would take the
place, saqlume tells the session, once for each place. A session at work is
left a note, which it reads with its next command; when its turn is over,
saqlume types the words into its console. They name the command, how long it
has held the place and how many wait, and tell the session to stop the run if
it does not need it. saqlume stops nothing itself, and you are not called. It
sees only the run's own processes: a run that works in Docker or on another
machine looks idle to it, and the words say so. The time the Mac slept does not
count. A codex conversation with no terminal in saqlume's window, and on Linux
a Claude Code session in an ordinary terminal, hear of it only in their next
turn.

**How many go at once.** Two, until you say otherwise. Tell one of saqlume's
sessions "let three heavy runs go at once", and it changes the number; if a run
is waiting, it starts right away. Each run is given an equal share of the Mac's
cores and of half its memory, so with more runs each one has less. It reads the
share from `SAQLUME_RUN_CPUS` and `SAQLUME_RUN_MEMORY_MB` and has to keep to it
itself: saqlume does not hold it to that. A run under way keeps the share it
began with, and its card in the Runs block says which. A smaller number stops
nothing: the runs under way finish, and the next one starts once fewer go than
you allow. The number is one of saqlume's settings, see **Settings you ask
for** below.

**When the Mac is busy, or free.** That number is the usual one. While
something else keeps the Mac busy, such as an emulator, a simulator or another
program, saqlume holds a free place back: with over half the cores taken for
the last three minutes, or memory running out, the next run starts only once no
other run is at work. The Runs block says so over the runs that wait, with how
many cores are taken, and a waiting session reads the same. While at least a
third of the cores and enough memory have been free for three minutes, one more
run may start beyond the usual number; it is marked "extra" and gets no more
cores than are free. Tell a session how many may go beyond, "never" included.
An emulator counts as something else even when a run started it.

**Changing the order.** Runs wait in the order they came. To let one go sooner
or later, point at its row under "waiting" in the Runs block and press **Up in
the queue** or **Down in the queue** on its card. The card stays where it is
while the row moves, so you can press again without looking for the button. A
run changes places only with runs of its own kind: an idle run never passes an
ordinary one. The order survives a restart of saqlume, and whoever comes later
stands behind it.

**While you are away.** A heavy run that can wait, such as the full check of
models at night, should neither take the Mac from under you nor keep your own
runs waiting. Two things serve any project for this. A routine with **Only when
you're away from the Mac** ticked starts only while you are away: the screen is
locked, your user is not the one at the console, the lid is closed with no
external display, or there has been no input for longer than the Mac's own idle
time, the shorter of display sleep and the screen saver. With both set to never
in macOS idle time does not count, and the first three signs are left. A sign
the system does not answer about does not count either: in doubt you are here.
That you are back saqlume sees at its next reading, with no delay. It also
waits while the Mac is on battery or hot. A run that is due shows **AWAITING
IDLE** and when it came due. While such a run goes or waits on the mains and
cool, saqlume keeps the Mac from idle sleep in the modes that keep it awake for
agents. Second, a run can stand in the queue as idle:
`saqlume-run --class idle -- <command>`, or `SAQLUME_RUN_CLASS=idle`. An idle
run waits behind every other run, and when another run waits with no place
free, the idle one is paused and gives its place up. The Runs block tags it
"idle", lists idle runs that wait under their own line and says "making room"
beside one that cannot be paused and is stopped instead. A routine's command
stands in the queue only when its heavy steps call `saqlume-run` themselves;
then it stands by its key, `@check-mail`, its away runs are idle and **Run
now** is not.

What a run does when you come back while it goes is your choice, in
**Settings** under **Runs for when you're away, once you're back**, and a
task's own settings can say otherwise:

- **Go on**: at full speed, as without you.
- **Lower the priority**, unless you pick another: the run gives way to your
  work, goes slower and speeds up once you leave.
- **Pause**: it stands until you leave.
- **Ask**: a notification with **Lower the priority** and **Pause**. Until you
  answer, the run goes on.

A new run does not start while you are at the Mac. On battery every run meant
for your absence pauses, and a hot Mac pauses it too, unless you are at the Mac
and chose that it goes on. It goes on by itself once the reason is gone.

**Pausing a run.** A paused run stands where it was: its processes are frozen,
its place goes to the next run, and it goes on from the same point, so no work
is lost. Its memory stays taken, and the run's card says how much. A daemon
that lives apart from the run, such as Gradle's or Kotlin's, is not frozen and
finishes the build it began. You can pause an idle run and a routine's command
by hand, with the button on its row in the **Runs** block or on its card, and a
task's run in its tab as well; other runs have only **Stop**. Paused runs stand
under "paused" with the reason and how long, and **Go on** puts one back in the
queue, before runs that came after it. The time a run stands, or goes at a
lowered priority, does not count towards its limit. A run meant for your
absence that cannot be frozen is stopped instead, says "interrupted" in its
last run and waits for the next time you are away. A routine's run you stop,
whole or a step it then fails with, says "you stopped it" and calls nobody. A
routine's command, paused or not, outlives a restart of the helper: the new
helper takes the run up, and the run's log says so. A restart of the Mac, or
removing saqlume, stops it. The log also says when the run gave its place up,
waited for one and went on. An agent's session is never paused.

## Project queues

Some commands of a project must not run at the same time: merges into one
branch, say, or everything that starts the same test server. A project can have
queues of its own for this. A queue has a name, a number of places, from 1 to
16, which is how many commands run in it at once, and a purpose, one line that
tells the sessions what it is for. A project has no queues until you want one.

A queue is made only when you allow it. Ask a session for it, "make a queue
landing, one place, for merges into main", or let a session propose one: its
proposal stands in the **Queues** tab with **Decline** and **Allow**, and an
answer in words does as well. saqlume checks that the words the session quotes
are yours, and that they name the queue or answer that very proposal; otherwise
nothing is made. Changing the places or the purpose and removing the queue go
the same way, and only while nobody stands in it.

What the queues are, their names, places and purposes and the rule of merges,
stands in the project's `.saqlume/queues.json`, with the rest of what saqlume
keeps for the project. What you allowed stays with saqlume on this Mac: a file
that came with a repository allows nothing by itself. You may change the file
by hand. saqlume then puts the change to you in the **Queues** tab, as
**changed in .saqlume/queues.json** in place of a session's name, and until you
press **Allow** a command that asks for a place in that queue is turned away;
one that runs goes on. Declined, the change is not asked of again till the file
says something else, and a file put back as it was needs no press. A session
never puts it back over your change by itself: it asks you, as for any other.

The **Queues** tab of the right panel (⌃⌘U) shows the queues of the project
whose console is in the centre, each a block of its own under the heading
**Queues** with the project's name: what the queue is for, how many of its
places are taken, which commands hold them and which wait, each with its
session or **terminal**. The button in a queue's heading holds it: commands
that run finish, new ones get no place until you let it go. A command that runs
can be stopped from its row, one that waits is moved up or down from its card.
The card beside a queue's heading says when and by which words of yours it was
allowed, and removes the queue once it is empty. While a project has no queues,
the block says so.

A click on a queue's heading folds it down to its name and count. Drag a
heading to put the queue over or under another of the project; the circle in
the heading's card gives the queue a colour, and the bent arrow there takes it
away. Each project keeps the order, the colours and the folds of its queues.
Until you move one, the merges come first and the other queues after them by
name. Once you have moved one, a new queue comes last.

The queues of the whole Mac stand over the project's, whatever project is in
the centre: **Runs** and **Device queues**. **Runs** is always there and says
so when no heavy run goes or waits; **Device queues** comes only while a phone,
an emulator or a simulator is held, or while one that is not connected or not
running is waited for. **Device queues** gives each held device a section with
who holds it, in which project and until when, whether it is being handed over,
and who waits for it in order. A press on a session opens it; the card beside a
row says until when each one waits and has the buttons of the phone's card in
**Devices**. A session that waits for any of several devices stands under each
of them with the words “any of 2”, and the card names them. A device that is
waited for but is not connected or not running has a section too, which says so
in place of the holder. Any other device nobody holds is not there: take it for
yourself in **Devices**. Under them comes **Queues elsewhere**, if you have
allowed one to be shown (below).

A command stands in a queue through the same wrapper as a heavy run:

```
"$SAQLUME_RUN_BIN" --queue landing --label "merge #12" -- scripts/land.sh
```

It waits for its turn, says on stderr whom it waits behind, runs, and exits
with the command's own code. Every worktree of the project shares the queue,
and no other project does. It works from any session, saqlume's or not, and
from a terminal, where the variable may not be set and the wrapper goes by its
path. A command that stands in a queue and calls the same queue inside goes on
in the place it has.

Unlike a heavy run, a command in a project's queue never goes past it. When its
place cannot be taken, the wrapper does not start the command, says why in a
line `saqlume-run: refused: …` and exits with code 75. So it does when the
project has no such queue, and when waiting would never end because two
commands wait for each other's queues. When the helper does not answer, the
command waits a minute for it and then takes a place without it: no more
commands than places run at once even then, only the order is not kept.

saqlume tells the sessions in Claude Code and Codex which queues their project
has and how to stand in one, with each message you send them. `describe_queues`
shows a session who holds the places, who waits, and your words that allowed
each queue. A project's queue is not the queue of heavy runs: a full test suite
inside it still takes a place there,
`… --queue landing -- "$SAQLUME_RUN_BIN" -- <command>`. While a run or a
routine's command stands in a project's queue, saqlume does not pause it, so
that the queue does not stop with it.

A session of saqlume's whose command has held a place in a queue for half an
hour while others wait is told so once, as with a heavy run (**A place held for
nothing**, above). How much processor the command asks for does not matter
here; the time it waits for a place in another queue does not count. A command
that may wait for you, one that asks before it restarts something, says so with
`--waits owner` after the queue's name, and its session is not told. With
`--waits none` a command says that it waits for no other queue and ends by
itself: while the helper does not answer, commands that hold a place in another
queue can then wait behind it instead of being refused.

### Queues kept elsewhere

A program of yours may keep a queue saqlume knows nothing of: one that sends
builds to another computer, say. If a command can print the state of that
queue, saqlume shows it in the block **Queues elsewhere** of the **Queues**
tab: what runs, what waits and in which order, and which session sent it.
saqlume only looks: to stop or move a job, use the program itself.

Ask a session for it: "show the queue of my build server, the command is
`builds list --json`". Its request stands in the block with the whole command,
and only your press on **Allow** counts, not an answer in words, because
saqlume will run that command by itself. It runs in your home folder with the
`PATH` your terminal has, about every ten seconds and only while the place of
the block is on show: with another tab open, the panel folded or the window
covered, nothing is run. The queue stays in the block when it is empty. The
card of its heading shows the command and has the button that takes the queue
off.

While you have no such queue, the last row of the **Queues** tab, **Show
another program's queue…**, writes the request for you: a click puts it into
the prompt of the session you have open, and you add which program it is and
send it. For one more queue, point at the heading of **Queues elsewhere** and
choose **Show one more queue…**.

The command prints one JSON object:

```json
{"saqlume_queue": 1,
 "running": [{"id": "82", "title": "make test", "place": "mac2",
              "sent": "2026-12-29T09:02:11Z", "folder": "~/app",
              "session": {"agent": "claude", "id": "7f65f2e6-b31f-4487-9984-b45400ddb252", "name": "app-12"}}],
 "waiting": [{"id": "83", "title": "make bench", "place": null}],
 "places": [{"name": "mac", "busy": false}, {"name": "mac2", "busy": true}],
 "more_waiting": false}
```

- `saqlume_queue`, `running` and `waiting` are required, and so are `id` and
  `title` of a job, `name` and `busy` of a place, `agent` and `id` of a
  session. An `id` is a string, even when it is a number. Leave out whatever
  else you do not know; a key saqlume does not know is passed over.
- `waiting` goes in the order the jobs will run. If jobs you cannot list may
  stand before them, say `"more_waiting": true`, and they are shown without
  numbers. If a later one may go first, say `"in_order": false`: they are shown
  without numbers too, but as the whole list.
- `place` is where a job runs or asks to run; `null` means that any place will
  do. `places` tells which are taken, so that one taken by a job you cannot
  name is seen too.
- `sent` is the time the job was sent, with its time zone. `folder` is the
  folder it was sent from.
- `session` is the session that sent it: `claude` or `codex`, the id the agent
  gives the session, and its name then. saqlume finds the session in the panel
  by the id, and a press on the job opens it.

Up to 200 jobs and 32 places are shown. The command has 20 seconds and 256 KiB
for its answer. If it ends with code 75, the queue cannot be reached for now
and this will pass: the block says since when there is no connection and keeps
the last jobs, pale. Any other code but 0 is an error, and the block shows the
last line of stderr. So end with 75 when there is no network, and with another
code when a key is refused or a setting is wrong.

A whole script for a queue that is a folder of files. Save it, say as
`~/queue.py`; the command is then `python3 ~/queue.py`:

```python
#!/usr/bin/env python3
# The queue of a folder: run/ holds the jobs that run, wait/ those that wait,
# a file per job, its name the job's number and its first line the command.
import datetime, json, pathlib, sys

ROOT = pathlib.Path.home() / "jobs"

def jobs(folder):
    found = []
    for file in sorted((ROOT / folder).iterdir(), key=lambda file: file.stat().st_mtime):
        sent = datetime.datetime.fromtimestamp(file.stat().st_mtime).astimezone()
        title = (file.read_text().splitlines() or [""])[0]
        found.append({"id": file.name, "title": title or file.name, "sent": sent.isoformat()})
    return found

if not ROOT.exists():
    print("the disk with the jobs is not connected", file=sys.stderr)
    sys.exit(75)
print(json.dumps({"saqlume_queue": 1, "running": jobs("run"), "waiting": jobs("wait")}))
```

### Landing branches

Merging branches needs no queue of your own: allow landings once, and a session
lands a branch with one command. Ask a session for it, naming the branch that
is landed into by default, whether a branch is rebased or merged, and a quick
check if the project has one. Its proposal stands in the **Queues** tab with
these values. Since saqlume will run the check by itself, only an answer given
after the proposal counts, by the button or in words.

```
"$SAQLUME_RUN_BIN" --land login-code
"$SAQLUME_RUN_BIN" --land tax-rates --into epic/checkout --by merge
```

With no branch named, the one of the current folder is landed. The command
waits for its turn, takes in what is new in the target branch, runs the check
on the result in the branch's own worktree and moves the target forward to the
very commit that was checked. A failed check or a conflict leaves the target
branch as it was, and the session is told what to mend. A conflict is undone in
the branch as well; after a failed check the branch keeps what it took in. In
the end the session reads which files both sides changed, and whether the
agents' rules, `AGENTS.md` and the like, have changed.

Each target branch has a queue of its own, which comes when somebody lands into
it and goes when it is empty. A branch that stands in line to be landed takes
nothing in until it has landed. The tab shows the default branch always and the
others while somebody lands into them. The card of the default branch removes
landings once nobody stands in any of these queues.

A rebase gives the branch new commits: the old ones stay only in git's reflog.
So saqlume does not rebase the default branch, nor a branch with merge commits
of its own, whose fixes made by hand a rebase would drop; such a branch is
landed with `--by merge`. Nor does it start while the branch has uncommitted
changes, or put a file in the place of one git does not track, an ignored one
too. The command exits with 0 when the branch is in, 2 when it cannot be
landed as it is, 9 on a conflict, 10 when the check fails and 75 when it got no
place. The check has no time limit: stop a hung one from its row.

The check is told what is landed: `SAQLUME_LANDING_BRANCH` and
`SAQLUME_LANDING_INTO` are the two branches, `SAQLUME_LANDING_FROM` is the
target's commit before the landing, `SAQLUME_LANDING_TO` the commit being
checked, and `SAQLUME_LANDING_BASE` the commit the branch had left the target
at. So a check can look at the branch's own changes alone, `FROM` to `TO`, or
name what came with the target, `BASE` to `FROM`: the last lines of a check
that passed are shown to the session.

A command of yours that needs a branch to stand still while it runs, a build of
`main`, say, takes that branch's place with `--queue @main -- <command>`.

## Settings you ask for

You need not look for a setting: tell one of saqlume's sessions, in Claude Code
or in Codex, what should be otherwise. It finds the setting by its description,
changes it and tells you what it was, what it is now and what that does. The
change applies at once. This works for how many heavy runs go at once, for what
a routine's run does once you are back, for sleep, Telegram, the language, the
theme, the check for updates, whether a session goes on by itself after an
error, the length of the panel's list of processes and how readily each
incident calls. All but the first you can change in the window too.

The look and the ways of the window are asked for in the same manner: the font
of the consoles and its weights, the signs of the sessions, what the status bar
shows and in what order, the rows of the **Charts** block, how long a message
waits before it is sent, the editor files open in, the journal of your actions
and the check of the limits. So are:

- the size of the window's text, from 11 to 18 points, usually 13: the rows,
  the signs, the menus and the dialogs go with it, while the consoles,
  **Conversation** and the pages of tasks keep the size of the consoles' font;
- how close the rows stand: tight, usual or roomy;
- what a session opens on, its console or its **Conversation**. One you
  switched yourself stays as you left it;
- how tasks are drawn at first, in full, compact or in a line, apart for a
  **Conversation** with tasks alone, for one with an epic, for **In Progress**
  and for an epic's tab. A view you pressed yourself stays;
- the colours of blocks, of the sections of the **Agents** block and of a
  project's queues, the same you pick in their menus: "make the notes section
  green";
- the logins of Claude whose limits the status bar leaves out. With more than
  one login, the menu of a right click on the bar has an eye beside each.

A font or an editor this computer does not have is refused, with the names of
those it has. What you press in the window goes to the same file, and with the
helper stopped the window works by your settings all the same and writes them
down once it is back.

The times and shares saqlume itself goes by, and this text names, are settings
too: what is written here is what they are until you ask for another. Among
them are:

- heavy runs: how much of the memory they share, from what load and after how
  long a command counts as heavy, when a place is held for nothing;
- phones: how long a lease lasts, at most and when none is said, and the time
  to finish when a phone is asked for;
- routines: the shortest interval, the limit of a run, how many runs and logs
  are kept;
- the tracker: how much time **Continue** adds, how long a reviewer may take;
- sessions: how long a silent one is remembered, when it is reminded of its
  line;
- sleep: the charge the lid is let go at and the one it is held at again;
- how often the machine is looked at, and how long the measurements and the
  incidents are kept;
- the window: the size of the consoles' font, which the Conversation, the
  tracker and documents follow, how long a tooltip and a card wait, how narrow
  and wide the sides and the window may be, how much of the terminal, of the
  lists and of the drafts is kept, how many consoles stay open, how long a time
  the charts show, up to a week;
- agents: how many requests may wait for you, how many commands and pictures
  are kept.

The shortcuts of the window's menu are settings as well: for a new session and
a new terminal, the pages, the tabs of the right panel, the terminal,
**Conversation** and the project's folder. Say "open the terminal on ⇧⌘K", or
"no shortcut for the alerts"; the menu and the tooltips show the new one at
once. On a Mac a shortcut has ⌘ and a letter, a digit or an F key, on Linux
Ctrl and Shift. One that copies, pastes, quits or belongs to the system is
refused. When another action has it, the session says which, and can swap the
two.

A shorter time to keep something deletes what is older for good, so the session
first tells you what will go. When you raise the charge the lid is let go at
above what the battery has now, a shut Mac that is not charging goes to sleep
two minutes later, and the notification comes first.

Some settings go together. Name one, and saqlume works out the other, and the
session tells you what it was and what it became. Say "let the lid go at 30%",
and the lid is held again from 35%; say "a phone for an hour at the longest",
and the usual lease shortens to an hour too. Name both, and both are as you
said.

When an alert comes is a matter of numbers as well. **Low**, **Medium** and
**High** in **Settings → Alerts** are ready sets of them, and you can name your
own instead: "tell me when the processor is above 60%", "wait 15 minutes before
you call a process stuck", "tell me about the disk under 50 GB". The rule then
stands at **Own numbers** in the settings, with everything it goes by under its
description, and the explanation of an alert says the same. The number you did
not name is worked out or stays as it was. The disk is judged by gigabytes and
by percent, whichever comes first; name one, and the session turns the other
off and tells you so. A critical alert still comes when it did, though never
before the usual one. Choosing **Low**, **Medium** or **High** again takes your
numbers back. **Off** keeps them, and **Own numbers** in the same list turns
the rule on with them.

Four settings change only at your press: whether agents may run commands,
whether they may take pictures, monitoring, and how long the buttons of a
plaque wait before they take a press. A session can ask for one of them.
saqlume then shows a plaque that says which session asks and why, what the
setting is now, what it will be and what that leads to. Until you press
**Change**, the setting stays as it is; after **Keep as is** the session is
refused the same request until you write to it. The session does not wait: it
goes on working and is told your answer. The plaque is the one described in
**Agent requests** below. Monitoring a session can only ask to turn off; you
turn it back on in **Settings → Monitoring**.

A session changes a setting only on your words. It quotes them, and saqlume
checks that you wrote them to this session, or in the feed of the task it
holds, and that the setting has not changed since; otherwise nothing changes.
Ask a session what was changed lately, and it says when, by which session and
on what words of yours, and what you chose not to change.

What you changed is in `~/Library/Application Support/Saqlume/settings.conf`,
one setting on a line; what is not there is at its default:

```
runs.at_once = 3
```

You can edit the file yourself, and saqlume takes the change within seconds.
Remove a line to go back to the default. When a line is wrong, a notification
names it and says what the setting may be; the value from before stays in
force, and the other lines work as usual. A line for one of the four settings
above changes nothing by itself: the same plaque asks you, and **Keep as is**
puts the old value back into the file. A line that turns monitoring on does
nothing, and the notification says so.

The sessions of Claude Code and Codex cannot edit this file. An edit of it, or
a command that would write it, is refused, and the session is told to change
the setting as described above, where your words and the value are checked;
reading and copying the file go through. The same holds for saqlume's own
record beside it, `state.json`, and for the journal of changes,
`settings-changes.jsonl`. This keeps a session from a mistake and is not a
lock: a script in a file of its own is not looked into. The guard is a part of
the hooks, and saqlume adds it to those it has already installed. In Codex, the
hook you have already trusted judges commands; for edits made with its own tool
Codex asks you to look at a new hook once, in `/hooks`, and until then they go
through. agy has no such guard.

## Agent requests

An agent running in the background — a Claude Code background session, say —
cannot do some of what a terminal you opened can: macOS gives it no screen
recording, no control of other apps and no local network. saqlume lends one
of its own sessions two things, and only these. A session that is not
saqlume's is refused both.

**A picture of the screen.** On macOS 14 or newer an agent can ask for a
picture of the main display, the one with the menu bar, or of one app's window,
to see how a change it made looks. It names the app, and part of the window's
title when the app has several windows; it is given no list of your windows and
cannot ask for a part of the screen. saqlume takes the picture with its own
Screen Recording permission, which you grant in **System Settings → Privacy &
Security → Screen & System Audio Recording**. **Settings → Agent requests →
Screen pictures** says whether saqlume has it, and its **Grant** button opens
that pane; saqlume sees the grant once you quit and reopen it. Without it an
agent's request asks you nothing: the plaque says the permission is missing,
and its **Open Settings** opens the same pane. The pictures stay on this Mac,
the newest 20 of them, in `~/Library/Application Support/Saqlume/captures/`,
but they show whatever was on the screen or in the window.

**Settings → Agent requests → Screen pictures** chooses: **Ask each time**,
the default, **Always allow** or **Always deny**. Under **Ask each time** the plaque
described below asks you for every picture, naming the session and what it
wants pictured: the screen, or the app and its window's title. **Allow**
answers for that one picture. **Allow this session** answers for every
picture the session asks for until it ends or you choose **Always deny**.
**Remember the answer for all sessions** makes the answer the setting. The plaque is not in the picture: it is taken
once the plaque has left the screen. The agent waits for your answer for up to
two minutes, unless you asked for another wait; then it is told you have not
answered yet, the plaque goes, and its next request asks again. A program outside every session, such as your
terminal or a script of yours, is refused pictures.

**A command run as saqlume.** An agent can ask saqlume to run a command for
it. The window starts the command, so it has what macOS has allowed saqlume —
above all the local network, which a background session is denied: a series
of measurements on a phone over Wi-Fi, for one. Only a process inside one of
saqlume's sessions may ask, and only while monitoring is on (**Settings →
Monitoring**): with monitoring off saqlume does not keep its list of sessions
up to date, so every caller counts as a program outside every session. Such a
program is refused both a picture and a command.

The first time a session asks, a plaque asks you. It names the session, its
folder and the command, and quotes the agent's own reason. **Deny** or
**Allow** answers for this session until it ends; tick **Remember the answer
for all sessions** first, and the answer becomes the setting for every
session. Neither button is the default, and the plaque never takes your
focus, so a key you were typing elsewhere cannot answer it, and its buttons
answer only after it has stood for a moment, so a click meant for what was
beneath it does not either. The command is shown whole: a long one scrolls,
and you can select it. A press elsewhere on the plaque, off the buttons, the
tick and the command, opens the session, where the agent has written what it
is about to run and why. While the window is open the plaque stands at the top
of its centre; while it is hidden, in the top right corner of the screen,
where a command too long to show has no **Allow**: open the window to read
it and answer there.

**Settings → Agent requests → Commands from agents** chooses: **Ask for each
session**, as above, **Always allow** or **Always deny**. An agent can only ask
you to change this choice or the one for pictures (see **Settings you ask for**
above); saqlume refuses one that tries to turn monitoring back on or to make a
session saqlume's: only you do that, in the settings and on the rows. It knows
the agent by the session the asking process runs in, so this guards against a
careless agent, not a determined one: a program that left its session, or that
edits saqlume's own files directly, is not stopped. The **Run journal** under
it lists the last 50 commands: which session asked, what, when, and how it
ended. Their output is kept with them, in
`~/Library/Application Support/Saqlume/runs/`. A command runs in the folder the
agent named, without a shell, with the `PATH` of your login shell. If saqlume
quits while a command runs, the journal marks it lost: nothing is left to say
how it ended. saqlume does not stop its commands when it quits, so a lost
command may still be running; nothing watches it any more, and you have to stop
it yourself.

**When macOS asks in saqlume's name.** A command an agent runs can make macOS
ask one of its privacy questions, such as “saqlume” would like to access data
from other apps, in saqlume's name rather than the agent's. That happens when
the agent, or the Claude Code daemon that runs background sessions, was started
from one of saqlume's consoles: macOS counts what it runs as saqlume's, as it
counts what a terminal runs as the terminal's. Beside the question saqlume
shows its plaque, as for an agent's request: at the top of the window, or in
the top right corner of the screen while the window is hidden. The plaque says
what macOS asks for, the command, such as `rm -rf ~/Library/Containers/…` (a
very long one is cut short), and whose session runs it; a press on the plaque
opens the session. A command in no agent session gets a plaque too, with no
session on it. The plaque asks nothing: it goes once macOS's question is
answered, and **Got it** puts it away sooner. The answer is yours: **Don't
Allow** refuses the command, which then fails with “Operation not permitted”;
**Allow** lets that one command through, and the next one asks again. **Full
Disk Access** for saqlume, in **System Settings → Privacy & Security**, ends
the questions, and every agent session then has that access too. saqlume learns
of a question and of its answer from the system log, which macOS opens to
administrators only: on another account there is no plaque.

## Privacy

saqlume reads the transcripts of Claude Code and Codex on this Mac, and takes
from them only what it needs for the Conversation, the sessions' names and
states, the usage figures and, for Claude Code, the check that it answered what
you wrote in the middle of its turn. It keeps no transcripts. Of a process it
watches it keeps the identity, the executable path, the working directory's
last component, and its resource use, not its environment or its full command
line. What you and an agent said, and the commands you ran, it keeps as told
here. What follows stays on this Mac, out of the diagnostics export, the log
you save from **Help** and Telegram:

- each session's goal, step and suggestions, which the agent writes itself, and
  when you last wrote to it, in `summaries.json`; a session that has said
  nothing for three days is forgotten;
- the Conversation: each session's prompts, the agent's answers and its goal
  and steps, in `conversations/`, a file a session. `/clear` erases it, and one
  nobody adds to goes after three days. Leaving the agent keeps it, since a
  resumed session goes on with the same conversation;
- the changes of your tasks and sessions, in `changes/`: the contents of the
  files they edited. A session's go with its Conversation; a task's stay after
  the task is closed;
- the run journal of [agent requests](#agent-requests) keeps each of the last
  50 commands an agent asked saqlume to run: the command and its folder, the
  agent's reason, the command's output, and the name and folder of the session
  that asked;
- the newest 20 pictures show whatever the screen or the window showed, other
  apps and a console's text included;
- the journal of settings, `settings-changes.jsonl`, keeps the words of yours a
  session changed a setting on, up to 500 characters, and the session's name;
- the project's history, in `history/`, keeps the commands you ran in the
  terminals under the conversations, as ⌘↑ shows them;
- where you allowed a queue, or landings, in words, saqlume keeps your whole
  message and the session's name in `queues/` until you take them away; the
  project's other sessions can read up to 2,000 characters of it through
  `describe_queues`;
- the sessions that wait to go on after an error are in `resumes.json`: which
  one, since when, after what kind of error and under which login, without the
  error's words, until the session goes on;
- the action log keeps each suggestion you pressed, its text and the session's
  name with it, as described next.

Other things leave this Mac once you connect a place for them: a remote for the
project's `.saqlume`, or Telegram. The tracker there holds your requests, what
you write to the session working on a task, in its console too, what the agents
write there, signed with the session's name, and the pictures; once the folder
has a remote, saving it sends all that there, with the routines, the queues'
descriptions and your files in it (**Saving .saqlume**, above). Telegram, once
you turn it on, gets the alerts, which may name a session, and the news of your
limits; its bot answers your commands with the agents' folder names and states.
And when a commit's card stays open over a repository on GitHub or GitLab,
saqlume asks that site which pull requests the commit is in, and while a task's
link to a pull or merge request is on the screen, it asks the site of the link
how that request is. Both go with the login of your `gh` or `glab` if you have
one, and the login goes to its own site alone. The second can be turned off:
**State of PRs and MRs** in Settings.

The check for new versions asks GitHub too, once a day if you allowed it and
whenever you press **Check now**. GitHub sees that saqlume asks, the number of
your version and your network address, and nothing else about you or your Mac:
no account, no cookies, not even the language of the system. When it last asked
and what it found stay on this Mac, in `updates.json`.

While a session waits for a lost connection, saqlume asks `api.anthropic.com`
for Claude Code or `chatgpt.com` for Codex whether the server answers: a few
times in the first minute, then once a minute. The request carries no login, no
cookies and nothing of the conversation; the server sees your network address.

**The action log.** What you press and open in the window goes into a file, so
that you or a session can look up later what came before a bug, and whether a
message was typed or pressed:

```text
~/Library/Application Support/Saqlume/actions/actions.jsonl
```

Each line is one action: a button, a menu item, a key the window takes for
itself, a switch of tab or session, something dragged, a prompt sent, a setting
changed, the window minimized or hidden. It says when, in UTC, what and where
in the window, over which session, task or file, and what the window showed at
that moment. A session goes by its id and a task by its number; of a file only
its usual extension is kept, such as `md` or `dart`.

These never go there:

- what you type into a console, a prompt, a search or any other field, not even
  that you typed it;
- anything from a file, a conversation or the clipboard: a paste or a prompt
  sent leaves only the fact of it;
- the names of sessions, tasks, projects, folders and files, and any address.

One kind of line has words in it: a press on a session's suggestion keeps the
suggestion's text and the session's name. It also says whether you pressed the
suggestion to send it or only to put it into the prompt, and where, on the
**Terminal** strip or in the Conversation, and whether it was the session's or
the window's own after an error.

A line tells of the press, not of what came of it: a question you called off
was still asked, and Codex with a list open over its prompt does not take a
suggestion. What saqlume does by itself, such as bringing your tabs back at
launch, is not in the log. A full file, 1 MB, becomes `actions.jsonl.1`, and
four such older files are kept, 5 MB in all. saqlume sends the log nowhere;
**Help → Save Log…** puts its lines into the file you save, without the
suggestions' texts and the sessions' names. The log is on from the start, and
**Settings → Action log** turns it off. Nothing is written from then on, and
what is there stays until you delete the `actions` folder.

The session name shown on a row is the one you gave the session in the agent
itself. For Claude Code it is read from the session file the agent keeps beside
the transcript; for Codex, from the name its own index holds for the thread the
session shows. Since Codex 0.157.1 a session hands its threads to a shared
server and holds none itself; saqlume then finds the thread from the session's
events, the thread locks the server holds, and three columns of Codex's table
of threads: identifier, directory and origin. saqlume keeps the name in several
places. An incident about one session names it, and the name goes with the
incident into the history and Telegram. The run journal names the session that
asked for a command, the journal of settings the one that changed a setting,
the action log the one whose suggestion you pressed, the database the one that
started a process still running, and all four stay on this Mac.

From a session's environment saqlume reads a few variables, to tell sessions
and logins apart. The login word beside a Claude Code session is the last part
of a directory named there, and it is stored with that login's limits.

The plaque about a question macOS asks in saqlume's name
([Agent requests](#agent-requests)) shows the command line of the command that
made it ask. The helper reads it while the question is on the screen and hands
it to the window, which shows it on the plaque until the question is answered.
saqlume does not store it.

The question of permission at the end of the Conversation shows the tool's
name and one line of what it is about to do: a command, a path, an address
without its query. The helper takes it from the agent's hook, never the
contents of a file or an edit, and masks what looks like a token or
a password in it; it goes to the window while the session waits, and
nowhere else. saqlume does not store it. The answers under it are Claude
Code's own suggestions: the window sends back only the number of the one you
clicked, and a rule you keep is written by Claude Code.

When saqlume asks for the limits, it is `claude` and `codex` that go to their
servers, under their own logins; saqlume does not read a login's token. It
keeps only the figures, by login, with the models' names and the currency that
come with them. Claude Code gets a settings folder of its own for this, one a
login, in `limit-polls/`: there it writes its own file, with your account's
name and email in it, as in `~/.claude.json`. saqlume does not read those out,
show them or send them anywhere, and deletes a folder not used for 30 days.

Everything saqlume keeps is in one place, apart from what it keeps for a
project (in the project's `.saqlume/`), the cache and the log of what went
wrong in the app ([Reporting a problem](#reporting-a-problem)):

```text
~/Library/Application Support/Saqlume/
```

The directory is yours alone (`0700`), and so is the socket the app talks to
the helper through (`0600`). The helper checks the identity of whoever connects
to it. The Telegram token and the control binding live in the Keychain, not in
that directory and not in the database. The window keeps its own memory in the
app's preferences: its layout, the logins you start sessions with, and the
folders you last started them in, each with its login. **Move data and caches
to the Trash**, when you remove saqlume, forgets them as well, and takes the
log too; the trackers stay in your projects. The cache is in
`~/Library/Caches/com.saqlume.Saqlume.helper/`: copies of archived tasks, logs
of routines and copies of projects cloned for reviews.

**Settings → Diagnostics → Preview export** shows every file and every field an
export would contain before anything is written, and the export only proceeds
for the exact preview you approved.

## Reporting a problem

When something in the window goes wrong, saqlume writes the error and the
place in its code where it happened to a log on this Mac:

```text
~/Library/Logs/Saqlume/
```

The log keeps the last week of launches, 50 MB at most. Each line is an error
with its stack trace, or a moment that places it: the app starting, the helper
connecting or going away. An error of macOS, such as a helper that would not
register, has the system's error number instead of a stack trace. The log holds
no prompts, responses or terminal output, and your home folder is written as
`~`.

To send it, choose **Help → Save Log…**. saqlume saves every launch it kept
into one file, `saqlume-log-<date>.jsonl.gz`, and shows it in the Finder. The
file also carries the helper's own log, what happened and when without names or
folders, the [action log](#privacy) without the suggestions' texts and the
sessions' names, and macOS's reports from the last week if saqlume, its helper
or its hook crashed, your home folder written as `~` there too. **Help → Show
Log in Finder** opens the folder itself.

Report the problem in
[saqlume's issues on GitHub](https://github.com/vi-k/saqlume-mirror/issues):
say what you were doing and what happened. Everyone can read what you write
and attach there. The log helps, but you do not have to attach it. The text of
an error can hold the name of a project or a file, so look through the log
first; it is text compressed with gzip:

```bash
gunzip -c saqlume-log-<date>.jsonl.gz | less
```

## Telegram

Telegram sends rule alerts and says when a limit of Claude or Codex is running
out and when it resets; of the five-hour one's reset it tells only if you had
used it up. It is entirely optional. macOS notifications separately tell you
when an agent is waiting for you, and say the same about the limits.

1. Create a bot with [@BotFather](https://t.me/botfather) and copy its token.
2. **Settings → Telegram → Save token**. The token goes to the Keychain. Then
   turn on **Send notifications to Telegram** there.
3. **Link a chat**, then send the command it shows to your bot, in a private
   chat with it: groups do not work.

Only the chat you linked can command saqlume, and every message it receives is
checked against that binding. Notifications are short: what fired, on what, and
when. A stop still has to be confirmed. With no network, or while Telegram is
down, alerts wait and go out in order once it answers again. At most a hundred
wait; past that the oldest incident is dropped with every message about it.

## Language

saqlume speaks English and Russian — the window and the bot alike. Its hooks
speak to agent sessions in the same language, the guard's refusals included.
**Settings → Language** chooses; **System** follows this Mac.

## Removing saqlume

**Settings → Remove saqlume → Remove saqlume from this Mac** first shows what
it is about to do and asks whether the recorded data should go too. Once you
confirm, in this order: saqlume's entries come back out of the agents' hook
configuration and the Telegram token and binding out of the Keychain, the
helper is told to stop, and only once the socket has gone quiet — the answer
arrives before the process is actually gone — is the helper unregistered. Then
the data, the log and the caches go to the Trash, only if you asked for it, and
last of all `saqlume.app` itself. Open terminals close, and saqlume quits.
saqlume's Claude Code theme, `saqlume.json`, leaves Claude Code's `themes`
folder right after the hooks; your own themes there stay. If the file will not
go, the removal does not stop: saqlume names it, and you can delete it
yourself.

The removal goes through the helper: only a running one says what it set up
and takes it away. With the helper unregistered (**Unregister helper**), the
button first asks whether to register it for the time being; once it answers,
the removal goes as above. If it does not come up — macOS waits for you in
Login Items, or it did not start — nothing is taken away, and the notice says
what to do. Cancelling the second dialog, the one with the list, leaves the
helper registered: **Unregister helper** takes it off again.

It is recoverable on purpose: the app and the data go to the Trash rather than
being deleted, so you can put them back until you empty it. What the window
remembers in the app's preferences does not come back once you move the data.

If something would not go — a hook in a file saqlume cannot change, a cache
folder — a window lists it before saqlume quits. macOS may also refuse to move
the app: saqlume then says so and shows it in the Finder, for you to drag to
the Trash. Do not open it before that: it would register the helper again. An
app opened from the disk image cannot move itself: eject the image, and drag
the copy to the Trash if you made one.
