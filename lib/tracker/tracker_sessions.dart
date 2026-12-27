/// What the tracker knows of the sessions that hold its tasks and epics, as
/// the window tells it: whose console is in the window, who is live, and how
/// a session is started for an item. See «▶ в окне» and «Доставка» of
/// `docs/records/2026-11-21-tracker-sessions-design.md`.
library;

import '../core/model/agent_session.dart' show SessionEnding;
import '../launch/new_session_rules.dart';
import 'tracker_model.dart';

/// The console or the codex terminal of the session [holder] names
/// (`claude <id>` | `codex <thread>`) when the window has one; else null.
typedef TrackerConsole = TrackerSessionInput? Function(String holder);

/// The console of the session [holder] names when it runs in [process]
/// (`TrackerSessions.consoleOf`).
typedef TrackerProcessConsole = TrackerSessionInput? Function(
  String holder,
  TrackerProcess process,
);

/// The way into a holder's session the window has: Claude Code's console on
/// its job, or the terminal codex runs in.
abstract interface class TrackerSessionInput {
  /// The session's row waits for the owner's answer in it
  /// (`waitingPermission`): a dialog of permission or a question with
  /// choices, which words typed with Enter would answer for the owner.
  bool get askingOwner;

  /// Whether the session's console shows a question of its agent's where
  /// its input line was, one no hook names: Claude Code's question as it
  /// resumes a long conversation, a menu of its own. Words decided for it
  /// wait for its prompt, as they do while it is [askingOwner] (task 411).
  bool get asksInstead;

  /// Whether the session's row says the owner's compaction goes
  /// (`AgentSession.compactingSince`): its agent drops what is typed
  /// meanwhile, so words kept for a question wait for it to end too (codex
  /// review of task 411, round 1, finding 1).
  bool get compacting;

  /// Whether [send] would take words now: a console of Claude Code that is
  /// open, has none waiting to be typed and no words of the owner's in its
  /// prompt (task 180), codex with its composer shown and empty. False for
  /// a session the window can show and not type into.
  bool get ready;

  /// Whether the window ever types into the session: not into Claude Code in
  /// a terminal of the owner's, nor into a conversation of codex's server
  /// no terminal shows. Those hear by the helper's note.
  bool get types;

  /// Whether the owner's own words stand in the session's prompt: words
  /// typed or put there would be glued to them, so none are, not even
  /// after [TrackerSessions.typingPatience], and the word goes as a note
  /// at once (task 180).
  bool get drafting;

  /// Whether the owner's words for the session stand anywhere the window
  /// keeps them: its prompt ([drafting]), the field of its History
  /// (`conversationPromptDrafts`), a send of History's still held
  /// (`heldSends`). A periodic run's session that has them is the owner's,
  /// and is not removed (task 391).
  bool get ownerWords;

  /// Whether [ownerWords] hold a message to the session, not only the
  /// answer to its own question, held those seconds too: a session is not
  /// ended with a message left in it (tasks 530 and 583).
  bool get unsentMessage;

  /// Whether codex shows a numbered entry where its composer was: a list of
  /// its own, or the owner's words that open with a number, which its screen
  /// does not tell apart. False for Claude Code.
  bool get listOrMessage;

  /// Shows the session in the centre, on its Conversation where it has one
  /// (task 157).
  void open();

  /// Types [text] into the session and sends it; false when it did not take
  /// it, as codex with no composer on its screen. Words it took and sends
  /// later, as Claude Code's console does and codex's composer with the
  /// Return after the paste, call [onSent] once they went with Enter, or
  /// [onDropped] if they never go: given up on, cleared, another
  /// conversation shown, the owner typing into the prompt, a list of
  /// codex's over its composer, the console let go of (tasks 178, 180 and
  /// 277). One that types at once calls neither: [typing] is false right
  /// after.
  bool send(String text, {void Function()? onDropped, void Function()? onSent});

  /// Whether the last text [send] took has not gone yet, and its
  /// `onSent` or `onDropped` is still to come: Claude Code's console
  /// waiting for its viewer's prompt or for the Enter after the paste,
  /// codex's composer for the Return after it.
  /// False once it went or was dropped, and for an input that types at
  /// once.
  bool get typing;

  /// Puts [text] into the session's prompt with no Enter, for the owner to
  /// send, where that takes nothing of the owner's: codex's composer shown
  /// and empty. False where it would not, Claude Code's console always.
  bool put(String text);

  /// Whether the window can end the session ([end]): Claude Code's job,
  /// codex in a terminal the window opened for it. Not a conversation of
  /// codex's server no terminal shows: codex unloads that itself.
  bool get canEnd;

  /// Whether an [end] now would cut something short: a turn going, the
  /// owner asked, a job under the turn, words still to be typed.
  bool get atWork;

  /// Whether a new turn may be started in the session: its turn is over —
  /// a job or subagents may still go under it, unlike with [atWork] — the
  /// owner is not asked, no question of its agent's stands, and nothing is
  /// drafted or compacted (task 468). Whether its console takes the words
  /// is [ready]'s to say.
  bool get resting;

  /// Ends the session and keeps its conversation: Claude Code's job is
  /// unloaded (`claude stop`), codex's terminal closed. A turn going is
  /// cut off, as the red stop square of a row cuts it.
  void end();

  /// When the session said, by Saqlume's `ready_to_end`, that it has
  /// wrapped up and may be ended; null when it has not since the owner's
  /// last message to it.
  DateTime? get readyToEndAt;

  /// When the helper last heard the session's hooks, as of the snapshot its
  /// row is from; null when it never has. A row heard before
  /// [readyToEndAt] is of the turn before the word: the snapshot the word
  /// goes out in carries the row the helper last looked at.
  DateTime? get heardAt;

  /// Ends the session for good where the window can: Claude Code's job is
  /// removed (`claude rm`), as «Удалить» on its row removes it. A job
  /// Claude Code keeps — a worktree with work on no remote — is unloaded
  /// instead, and the window hears what it said. Codex's terminal is
  /// closed, as [end] closes it: its conversation stays in codex's own
  /// history. False when it was not removed, unloaded instead among them.
  Future<bool> remove();

  /// Why the session is ending, as the helper marks it; null when it is not
  /// (task 530).
  SessionEnding? get ending;
}

/// What the window tells the tracker of its sessions; the window's own is
/// built where it knows its consoles.
final class TrackerSessions {
  const TrackerSessions({
    required this.console,
    required this.live,
    required this.name,
    required this.start,
    required this.missed,
    this.rowId = _noRow,
    this.open = _noOpen,
    this.asleep = _awake,
    this.finished = _noEnd,
    this.raise = _noRaise,
    this.processConsole,
    this.processLive,
    this.processRowId,
    this.holderProcess,
    this.raisePatience = const Duration(seconds: 15),
    this.typingPatience = const Duration(seconds: 10),
    this.typingPause = const Duration(milliseconds: 250),
    this.waitRenewal = const Duration(seconds: 10),
  });

  final TrackerConsole console;

  /// Brings up unseen the console of a live session of Claude Code's the
  /// window has none of, and holds it till what it answers is called; null
  /// for any other (task 530). It takes words within [raisePatience], less
  /// than the helper holds them for.
  final void Function()? Function(String holder, TrackerProcess? process) raise;
  final Duration raisePatience;

  /// The console of the row of a process, whatever conversation it shows
  /// now: two rows of one conversation are two processes, and the holder is
  /// the one the helper names (task 179). Without it, [console] by the
  /// holder alone.
  final TrackerProcessConsole? processConsole;

  /// Whether the row of [process] is among the sessions the helper sees,
  /// whatever conversation it shows now (task 179). Without it, [live] by
  /// the holder alone.
  final bool Function(String holder, TrackerProcess process)? processLive;

  /// Whether [holder] running in [process] lives ([processLive]): another
  /// row of the same conversation is another process, and does not make it
  /// live. [live] by the holder when the process is not known.
  bool liveOf(String holder, TrackerProcess? process) {
    final byProcess = processLive;
    if (process == null || byProcess == null) return live(holder);
    return byProcess(holder, process);
  }

  /// The id of the panel's row of [process], whatever conversation it
  /// shows now (task 179). Without it, [rowId] by the holder alone.
  final String? Function(String holder, TrackerProcess process)? processRowId;

  /// The process of the panel's row of [holder], to the millisecond the
  /// row keeps (`TrackerProcess.ofRow`), or null (task 179).
  final TrackerProcess? Function(String holder)? holderProcess;

  /// [holderProcess] of [holder], or null without it.
  TrackerProcess? processOf(String holder) => holderProcess?.call(holder);

  /// The id of the panel's row of [holder] running in [process]
  /// ([processRowId]), or of [holder] alone when the process is not known:
  /// another row of the same conversation is another process.
  String? rowIdOf(String holder, TrackerProcess? process) {
    final byProcess = processRowId;
    if (process == null || byProcess == null) return rowId(holder);
    return byProcess(holder, process);
  }

  /// The console of [holder] running in [process] ([processConsole]), or of
  /// [holder] alone when the process is not known.
  TrackerSessionInput? consoleOf(String holder, TrackerProcess? process) {
    final byProcess = processConsole;
    if (process == null || byProcess == null) return console(holder);
    return byProcess(holder, process);
  }

  /// Says that words the helper was told were typed were not, as [line]
  /// names them: the window sounds the alert and writes [line] to its log.
  /// The owner's words stay in the feed; no note tells the session of them.
  /// Events of the stages are left to the helper's note ([line] says so).
  final void Function(String line) missed;

  /// How long words decided for a console wait for it to take them, asked
  /// again every [typingPause]: as long as a console waits for its viewer
  /// to take a text (`ConsoleSession.type`).
  final Duration typingPatience;
  final Duration typingPause;

  /// How often the helper is asked to hold the note of words a little
  /// longer while they wait for a console asking a question
  /// (`tracker_events_wait`, task 411): well inside its patience.
  final Duration waitRenewal;

  /// Whether the session [holder] names is one the helper sees, as the
  /// helper judges a holder live: its row is in the snapshot, or it sleeps
  /// ([asleep]).
  final bool Function(String holder) live;

  /// The name the panel shows for the session [holder] names, or null.
  final String? Function(String holder) name;

  /// The id of the panel's row of the session [holder] names, or null: the
  /// row's section gives the name its colour, as everywhere the window names
  /// a session (`sessionNameColour`).
  final String? Function(String holder) rowId;

  static String? _noRow(String holder) => null;

  /// Brings up what a press on the panel's row [rowId] brings up, as the name
  /// of a session in a card does (`sessionNameSpan`).
  final void Function(String rowId) open;

  static void _noOpen(String rowId) {}

  /// Whether the session [holder] names, running in [process] when known,
  /// sleeps: nothing of it runs, and the panel stands the grey row of its
  /// conversation, unloaded and Saqlume's own (task 277). It is [live] for
  /// the tracker and has no console: its ▶ opens its row ([rowIdOf]) as a
  /// press on the row does, which brings it back, and the window wakes it
  /// itself for the notes it is owed (`SleeperWaker`).
  final bool Function(String holder, TrackerProcess? process) asleep;

  static bool _awake(String holder, TrackerProcess? process) => false;

  /// Says that the tracker ends the session [holder] names, running in
  /// [process] when known, for good: it is unloaded or its terminal closed
  /// with nobody to come back to, and what it queued for goes to others
  /// (task 480).
  final void Function(String holder, TrackerProcess? process) finished;

  static void _noEnd(String holder, TrackerProcess? process) {}

  static void Function()? _noRaise(String holder, TrackerProcess? process) =>
      null;

  /// Starts a new session as the panel's «+» does.
  final void Function(NewSessionStart start) start;
}

/// The vendor and the id of a holder (`claude <id>` | `codex <thread>`), or
/// null for a value of another shape.
({String vendor, String id})? trackerHolderOf(String holder) {
  final space = holder.indexOf(' ');
  if (space <= 0 || space == holder.length - 1) return null;
  final vendor = holder.substring(0, space);
  if (vendor != 'claude' && vendor != 'codex') return null;
  return (vendor: vendor, id: holder.substring(space + 1).trim());
}

/// Whether the session that heard the owner's acceptance of [item] lives,
/// as [sessions] judge it: [TrackerItem.heard], else its holder, as a helper
/// from before `heard` told it, each by its process when known (task 179).
/// None is none live. Taken as live while the window has no sessions to
/// ask, as before it knew of them.
bool trackerHeardLive(TrackerItem item, TrackerSessions? sessions) {
  if (sessions == null) return true;
  final heard = item.heard;
  if (heard != null) return sessions.liveOf(heard, item.heardProcess);
  final holder = item.session;
  return holder != null && sessions.liveOf(holder, item.sessionProcess);
}

/// Who is to hear of a change of item [number] of [list]: its holder when
/// [live]; for a task of an epic whose holder is gone or none, the epic's
/// live lead; else nobody. The rule the helper's notes follow too
/// (`trackerRecipient` of `LiveHelperDaemon+Tracker.swift`).
String? trackerRecipient(
  TrackerList list,
  int number,
  bool Function(String holder) live,
) {
  String? holderOf(TrackerItem? item) => switch (item?.session) {
    final session? when live(session) => session,
    _ => null,
  };
  final item = _itemOf(list, number);
  if (item == null) return null;
  if (holderOf(item) case final holder?) return holder;
  final epic = item.epic;
  if (item.isEpic || epic == null) return null;
  return holderOf(_itemOf(list, epic));
}

/// The process [holder], the one [trackerRecipient] names for item
/// [number] of [list], runs in, as the item or its epic says; null when
/// the list does not know it.
TrackerProcess? trackerRecipientProcess(
  TrackerList list,
  int number,
  String holder,
) {
  final item = _itemOf(list, number);
  if (item == null) return null;
  if (item.session == holder) return item.sessionProcess;
  final epic = item.epic;
  if (epic == null) return null;
  final lead = _itemOf(list, epic);
  return lead?.session == holder ? lead?.sessionProcess : null;
}

TrackerItem? _itemOf(TrackerList list, int number) {
  for (final item in list.items) {
    if (item.number == number) return item;
  }
  return null;
}
