import 'package:flutter/foundation.dart';

import '../ipc/protocol_codec.dart';
import 'codex_question.dart';
import 'context_window.dart';
import 'conversation.dart';
import 'pending_picker.dart';

enum AgentVendor { codex, claude, agy }

/// The vendors whose hooks this build installs, for the moment the helper has
/// not named any of its own — it has not answered yet, or it is an older one
/// that does not know the question.
const hookInstallingVendors = [
  AgentVendor.codex,
  AgentVendor.claude,
  AgentVendor.agy,
];

/// What the helper believes an agent session is doing.
///
/// The states divide by where they come from, and the division is the reason the
/// dashboard can be honest about its own certainty: a hook reported the first
/// group, and the helper inferred the second one from processor use alone.
/// Where the state on screen came from, in the order the helper believes them.
enum AgentStateSource {
  /// The agent reported it through a hook, with a time on the event.
  hook,

  /// The agent published it in its own session file.
  agentFile,

  /// Read from processor use, because neither of the two said anything.
  process,
}

/// Who started a session: the owner at a terminal, or a program through the
/// agent's own SDK.
///
/// The plugin that keeps the owner's memory runs sessions of its own, and they
/// showed up in the panel beside his work. Only the helper can tell them apart —
/// it reads the agent's own word about itself — so the panel is told rather than
/// guessing.
enum AgentSessionOrigin { owner, program }

/// Whether the owner has seen that a session is waiting for him.
///
/// A property of the episode of waiting, not of the session: born [unseen] when
/// the agent stops, [seen] by the owner's hand, gone the moment the agent moves
/// again. The helper keeps it, because both windows read it and neither could
/// tell the other.
enum SessionAttention { unseen, seen }

/// Where the model on a session's card came from.
///
/// `reported` is the run's own word: named in its last hook that named one
/// (task 329), or on its command line. `configured` is
/// the vendor's setting, which is the weaker of the two: a model chosen inside a
/// session changes what that session asks and leaves the file alone. The card
/// says which it is holding rather than passing both off as one fact.
enum ModelSource { reported, configured }

enum AgentSessionState {
  working,
  waitingPermission,
  waitingInput,
  runningSubagents,

  /// The turn is over and a job the agent started is still running under it.
  /// The agent is doing nothing; whether the next move is the owner's or the
  /// job's is not knowable from here, which is why the row asks rather than
  /// tells.
  backgroundJob,
  activeInferred,
  idleInferred,
  ended,
  possiblyStuck,

  /// A conversation Claude Code keeps without a process: its supervisor took
  /// the process away, and the conversation goes on when the owner comes back
  /// to it. Never a word the helper sends about a session — such a row comes
  /// from [UnloadedSession], a list of its own. See [UnloadedSession.asRow].
  unloaded,

  /// A tab that shows the conversations Claude Code runs in the background
  /// and holds none of its own, while it stands in its list or in
  /// a conversation nobody can name. Never a word the helper sends about
  /// a session either — such a row comes from [ViewerSession]. See
  /// [ViewerSession.asRow].
  viewer,

  /// A session the owner launched from this window that the helper has not
  /// shown yet. Never a word the helper sends about a session — such a row
  /// comes from a launch of the window's. See `LaunchingSession.asRow`.
  launching,

  /// A word from a later build. Never sent by the helper this one ships with;
  /// only read.
  unknown;

  /// Whether the agent itself said so through a hook. The alternative is not a
  /// worse answer, only an unconfirmed one, and the dashboard says which it has.
  bool get isReported =>
      this != AgentSessionState.activeInferred &&
      this != AgentSessionState.idleInferred;
}

/// What tells one session apart from another in a list of them.
///
/// The id is the session, and today that is identity enough: the helper builds it
/// from the process, so no two rows of one snapshot can carry it. That was not
/// always so — a subprocess of an agent taken for an agent of its own bound to
/// the hook events of the session whose child it is, and two rows arrived under
/// one name — and this is what stood between the owner and a block that had gone
/// dark instead of showing him his agents.
///
/// It stays for the same reason it was written: what the panel owes the owner is
/// the list it was given, drawn. Two siblings under one key take the whole block
/// down with «Duplicate keys found», and a block that is gone says less than a
/// row that is wrong. Which of two such rows would be the real session is not a
/// question this side can answer, and it is not asked here.
List<String> distinctSessionIdentities(List<AgentSession> sessions) {
  final seen = <String, int>{};
  final identities = <String>[];
  for (final session in sessions) {
    final identity = '${session.id}-${session.pid}';
    final repeat = seen.update(
      identity,
      (count) => count + 1,
      ifAbsent: () => 0,
    );
    identities.add(repeat == 0 ? identity : '$identity#$repeat');
  }
  return identities;
}

class AgentSession {
  const AgentSession({
    required this.id,
    required this.vendor,
    required this.state,
    required this.stateName,
    required this.cwdBasename,
    this.cwd,
    this.project,
    this.startedAt,
    this.conversationStartedAt,
    this.conversationId,
    this.name,
    this.stateSource,
    this.lastHookEventAt,
    this.pid,
    this.cpuCores,
    this.memoryBytes,
    this.processCount,
    this.startedBy = AgentSessionOrigin.owner,
    this.waitingSince,
    this.workingSince,
    this.backgroundSince,
    this.jobHeldSince,
    this.stateSince,
    this.askingSince,
    this.askedMidTurnSince,
    this.askedMidTurnText,
    this.jobAsksOutLoud = false,
    this.turnFailure,
    this.permissionAsk,
    this.compactingSince,
    this.agentCompactingSince,
    this.lastCompaction,
    this.own,
    this.reviewing = false,
    this.waiting,
    this.attention,
    this.model,
    this.modelSource,
    this.accountSlot,
    this.cliVersion,
    this.parentName,
    this.parentPath,
    this.parentPlugin,
    this.parentSessionName,
    this.parentSessionId,
    this.tty,
    this.ttyLeader,
    this.ancestorTty,
    this.jobId,
    this.threadId,
    this.previousThreadId,
    this.forgottenName,
    this.jobDetail,
    this.summary,
    this.conversation,
    this.changes,
    this.picker,
    this.consoleQuestions = const [],
    this.codexQuestions = const [],
    this.contextWindow,
    this.unloaded,
    this.viewer,
  });

  /// What names this session for as long as it exists.
  ///
  /// It answers for the **process**, not for what the agent calls itself, and it
  /// is what every action the owner takes on a row is addressed by: stop
  /// watching it, mark its wait seen, open it. It used to be the agent's own
  /// name and moved under a live session whenever a hook bound, which aimed all
  /// three at a name the session had just stopped wearing.
  final String id;
  final AgentVendor vendor;
  final AgentSessionState state;

  /// Kept as it came. A state this build has no word for still has to be shown
  /// as something, and what it came as is the only true thing left about it.
  final String stateName;
  final String cwdBasename;

  /// Where the agent works, whole, with the owner's home already written `~` by
  /// the helper. A helper from before this field simply does not send it, and
  /// the card then says what it always said — the last component.
  final String? cwd;

  /// The main checkout of the repository [cwd] is a worktree of, written as
  /// [cwd] is, and nothing when the session works in its checkout, outside
  /// git, or under a helper too old to say. The owner's sections of that
  /// folder are this session's too: his word of 2026-10-21, «сейчас TT-2740
  /// работает в worktree и из-за этого не получает ярлыки».
  final String? project;

  /// When the session's root process started, when the helper says so.
  ///
  /// A helper from before this field simply does not send it, and a card
  /// without a duration is better than a snapshot this build refuses to read.
  final DateTime? startedAt;

  /// When the session's conversation began, when the helper knows: a resumed
  /// session's began before its process. The owner's word of 2026-11-07,
  /// «нужно и время от начала беседы».
  final DateTime? conversationStartedAt;

  /// The conversation's own id, the one its agent names it by: Claude Code's
  /// session, codex's thread. The card shows it, «id сессии добавь, чтобы оно
  /// было во всех сессиях» (the owner, 2026-11-09). Nothing from a helper
  /// that does not know it, or is too old to say.
  final String? conversationId;

  /// The id of the conversation the row stands for, a process runs it or
  /// not: [conversationId], or the unloaded conversation's own.
  String? get knownConversationId => conversationId ?? unloaded?.conversationId;

  /// What the owner called this session, when the agent publishes a name.
  final String? name;

  /// Where [state] came from, when the helper says. An older helper does not,
  /// and then the state value is read for it.
  final AgentStateSource? stateSource;

  /// The root process, as `ps` and a terminal multiplexer name it.
  final int? pid;

  /// What the whole tree is using as of this snapshot — fully busy cores,
  /// resident bytes, and how many processes are in it.
  ///
  /// Cores rather than a share of the machine: the rule that judges a tree is
  /// stated in cores, and `top` says what a process holds the same way. The panel
  /// was the only place dividing by the core count, and it made its own numbers
  /// incomparable with everything else the owner looks at.
  final double? cpuCores;
  final int? memoryBytes;
  final int? processCount;

  /// Who started the session. A helper from before this field simply does not
  /// send it, and everything it does send was the owner's own work by the only
  /// definition that build had.
  final AgentSessionOrigin startedBy;

  /// When the current episode of waiting for the owner began. Nothing while the
  /// agent is not waiting, and nothing from a helper too old to say.
  final DateTime? waitingSince;

  /// When the current stretch of work began. Nothing while the agent is not
  /// working — a session that only looks busy included — and nothing from a
  /// helper too old to say. The mirror of [waitingSince]: not since the session
  /// started, since the turn did.
  final DateTime? workingSince;

  /// When the job the agent left behind began holding this session, and nothing
  /// while it holds none or from a helper too old to say. The third of the
  /// clocks, read the way the other two are.
  final DateTime? backgroundSince;

  /// How old the job holding this session is. [backgroundSince] answers how
  /// long the owner has been away from a session nobody is driving, so his
  /// coming restarts it; this one answers how long the job has held, and only
  /// the end of the episode moves it. Nothing from a helper too old to say.
  final DateTime? jobHeldSince;

  /// When the session came to the state it is in, whatever the state: the
  /// clock for a row none of those above is about — a session asleep at its
  /// prompt. Nothing when nobody can say, which is a session the helper found
  /// already asleep, and nothing from a helper too old to say.
  final DateTime? stateSince;

  /// Since when the agent has had a question on its screen — a picker, a
  /// permission, a plan to approve, a dialog — by its own session file,
  /// whatever [state] says: the file's word for them all reads as
  /// [AgentSessionState.waitingInput] when it decides the state, and comes
  /// up to a cycle of five seconds before a hook's
  /// [AgentSessionState.waitingPermission].
  /// Nothing while there is none, for an agent that keeps no such file
  /// (Claude Code does), and from a helper too old to say.
  final DateTime? askingSince;

  /// Since when the agent has asked the owner a question he has not
  /// answered while its work goes on: codex mid-turn (task 403), or Claude
  /// Code at its turn's end with a subagent or a shell out (task 434).
  /// Nothing else, and nothing from a helper too old to say.
  final DateTime? askedMidTurnSince;

  /// The first line of the last such question, the banner's words; nothing
  /// while there is none.
  final String? askedMidTurnText;

  /// Whether that job has held long enough for the helper to call him out loud.
  /// False while it has not, and false from a helper too old to call.
  final bool jobAsksOutLoud;

  /// The kind of the API error that ended the turn this session waits at, as
  /// the agent spelled it (`server_error`, `rate_limit`, ...): Claude Code's
  /// `StopFailure`. Nothing while it waits after a turn that ended as turns
  /// do, while it does not wait, and from a helper too old to say.
  final String? turnFailure;

  /// The question of permission the session waits on, while the helper
  /// says it stands: the row waits for permission by its hooks' word and
  /// the bridge named the tool. Shown at the end of its Conversation
  /// (`ConversationEntryKind.permission`); nothing from a helper too old
  /// to say. The owner's task 195.
  final PermissionAsk? permissionAsk;

  /// When the owner's compaction (`/compact`) began, while it goes on by
  /// the hooks' word: the agent drops what is typed meanwhile, and the
  /// Conversation holds a prompt until it ends (the owner's task 318).
  /// Nothing for the agent's own, and from a helper too old to say.
  final DateTime? compactingSince;

  /// When the agent's own compaction began, while no other word of the
  /// session came since: the Conversation says it over its field and holds
  /// nothing, the agent queues what is typed meanwhile. «показывать, промпт
  /// не держать» (the owner on task 318, 2026-12-14). Nothing from a helper
  /// too old to say.
  final DateTime? agentCompactingSince;

  /// The owner's last compaction of the session that ended: a prompt the
  /// window typed in meanwhile, which the agent dropped, goes again.
  final CompactionSpan? lastCompaction;

  /// Whether the session is Saqlume's: launched from its window, made its own
  /// by the owner, or a child of one of those. The helper decides it every
  /// cycle and serves agent routes to these alone. Nothing where nobody said:
  /// a helper from before own sessions, a launch the helper has not shown,
  /// a row of Claude Code's own list. Such a row is neither hatched nor
  /// offered the button. See
  /// `docs/records/2026-10-19-own-sessions-design.md`.
  final bool? own;

  /// Whether the app runs the review of a task this session holds (task
  /// 390): it ended its turn on `start_review`, and what it waits for is the
  /// review, not the owner. It is not waiting for them, and its state says
  /// the review goes on. The helper marks it as it publishes the snapshot.
  final bool reviewing;

  /// What the session says it waits for (`waiting` of its `set_summary`,
  /// task 529), while the helper holds it true. A word beside the state, not
  /// in place of it.
  final SessionWaiting? waiting;

  /// Whether the session waits for something of its own rather than for the
  /// owner: it is not calling, but for a limit it set and overran
  /// ([isWaitOverdue]).
  bool get waitsOwn => switch (waiting) {
    final said? => said.isOwn && !said.carried,
    null => false,
  };

  /// Whether what it waits for has not come by the limit it set: a call of
  /// its own, under the wait's beginning.
  bool get isWaitOverdue => waitsOwn && waiting!.overdue;

  /// Whether the owner has seen this episode. Nothing while the agent is
  /// neither waiting nor holding a job that has asked for him. See
  /// [SessionAttention].
  final SessionAttention? attention;

  /// Which model this session runs, and which of the two answers it is. Both or
  /// neither, and nothing at all from a helper too old to say. See [ModelSource].
  final String? model;
  final ModelSource? modelSource;

  /// Which of Claude Code's logins this session signs in with, in the word the
  /// owner's alias gives it — `c1` — and nothing for the shared login, for any
  /// other vendor, or from a helper too old to say.
  ///
  /// The owner keeps one login per alias and moves a project between them when
  /// a limit runs out, and `/status` inside the session names whichever login
  /// wrote the shared configuration last. The helper reads the word from the
  /// environment the process was started with, which is what the session
  /// actually signs in with.
  final String? accountSlot;

  /// The version of the agent's program the session's process runs, as the
  /// path of its executable names it (`2.1.312`). For an unloaded
  /// conversation of Claude Code, the one that last ran it. Nothing where the
  /// path names none, or from a helper too old to say. The owner's question
  /// of 2026-10-28, «можно показывать в карточке, на какой версии cli
  /// работает сессия?».
  final String? cliVersion;

  /// The program that started this session and where that program lives, for a
  /// session the owner did not start himself. The path is what makes the name
  /// worth reading: `bun` says nothing, and the script it was handed names the
  /// plugin.
  final String? parentName;
  final String? parentPath;

  /// The plugin of Claude Code that program is, by the plugin's own name
  /// (`claude-mem`), and nothing when it is no plugin. The word the row leads
  /// with: the owner took a plugin's sessions for Claude's own work, by his
  /// word of 2026-10-19, and the path says whose they are only to whoever
  /// opens the card.
  final String? parentPlugin;

  /// The name of the session this one was started from, and nothing when no
  /// ancestor of it is a session.
  ///
  /// The word on that session's own row, so the card and the row say one name.
  /// No identifier beside it, unlike the session a process came out of: that
  /// one can be gone while its orphan is still running, and this one cannot —
  /// the helper found it in the process table of the same cycle.
  final String? parentSessionName;

  /// Which session that is, and nothing when there is no parent or when the
  /// helper is too old to say.
  ///
  /// The name answers whose work this is; this answers which row to stand
  /// beside, and only an identifier can — two sessions of one project wear one
  /// word. The same identifier every action on a row is addressed by. See
  /// `docs/records/2026-09-14-a-family-of-sessions-holds-together-design.md`.
  final String? parentSessionId;

  /// The terminal the session is shown in, as `ps` names it (`ttys041`), and
  /// nothing for a session without one or from a helper too old to say. Which
  /// window shows it is the host's to find out; the panel only asks.
  final String? tty;

  /// The process the terminal [tty] names was opened with: the leader of its
  /// session. Nothing with no terminal or from a helper too old to say. See
  /// [Snapshot.onTerminals].
  final int? ttyLeader;

  /// When an event of this session's hooks last reached the helper, and nothing
  /// when none ever has or when the helper is too old to say.
  ///
  /// [stateSource] says which source won; this says whether the first of them
  /// is still speaking at all. A row drawn from a hook that went silent long
  /// ago is a row about to be wrong, and nothing else on the wire tells that.
  final DateTime? lastHookEventAt;

  /// The terminal of the nearest ancestor that has one, and nothing when this
  /// session has its own or when no ancestor has one either.
  ///
  /// A session started by another session gets no terminal of its own, and its
  /// work goes on in the tab of the one that started it. Beside [tty] rather
  /// than instead of it: [tty] answers «this session's terminal», which is a
  /// different question and is asked elsewhere. See
  /// `docs/records/2026-09-09-session-parent-navigation-design.md`.
  final String? ancestorTty;

  /// Where a click on this row can reach the work: its own terminal, or the one
  /// it was started from. Nothing when neither exists, and then a click on the
  /// row has nowhere to go and does nothing at all.
  String? get reachableTty => tty ?? ancestorTty;

  /// The background job of Claude Code this row is, by its directory: the
  /// eight hexadecimal digits `claude attach` takes. Nothing on any other row.
  ///
  /// What a press opens the conversation by in the app's own console, when no
  /// terminal shows it. A live fact, like the terminal, and never stored. See
  /// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
  final String? jobId;

  /// The thread of codex's shared server this row is, when no window shows
  /// it — the row stands for the thread alone, with no process of its own
  /// ([isThreadRow]) — or the thread a codex window's row shows. Nothing on
  /// any other row.
  ///
  /// What a press opens a thread's own row by in a terminal of the window:
  /// `codex resume` with this. A live fact, like [jobId], and never stored.
  /// See `docs/records/2026-10-22-codex-background-thread-design.md`.
  final String? threadId;

  /// Whether this row is a codex thread no window shows: no process, only
  /// the thread its shared server holds, gone on in the background.
  bool get isThreadRow => threadId != null && pid == null;

  /// The thread a codex window's row still holds its leases and tasks
  /// under, when it is not the one the row shows: the thread the window
  /// left by `/new` or `/resume`, until the helper hands what it held on to
  /// the new one. Nothing on any other row. What the row's holdings are
  /// found by in the trackers, and its phones' notes (task 308).
  final String? previousThreadId;

  /// The name the owner gave this job's conversation and Claude Code did not
  /// keep: a `/rename` typed in a window before the conversation went to the
  /// background, which Claude Code 2.1.302 writes into the transcript alone.
  /// [name] is then the job's digits, and this is what the row goes by.
  /// Nothing when Claude Code kept the name, or from a helper too old to say.
  ///
  /// On a codex window's row, the name «New Session» asked for and the
  /// window could not type: the window's word, not the helper's
  /// ([withForgottenName]).
  final String? forgottenName;

  /// What this row's background job says it is doing: the step under way
  /// while a turn runs, and the session's own line about where it stands when
  /// the turn ends. One line; nothing for a row that is no job's, or from a
  /// helper too old to say. Shown in full in the card, never on the row.
  final String? jobDetail;

  /// What the session said about its own work through Saqlume's MCP tool
  /// `set_summary`, and nothing from one that never said.
  final SessionSummary? summary;

  /// Why the session is ending, and when it said it may be: its summary's
  /// words, or the unloaded conversation's own (task 530).
  SessionEnding? get ending => summary?.ending ?? unloaded?.ending;
  DateTime? get readyToEndAt => summary?.readyToEndAt ?? unloaded?.readyToEndAt;

  /// Which conversation of the session's own history this row is, and how
  /// long it is; nothing before its first message, or from a helper too old
  /// to keep them. See [ConversationMark].
  final ConversationMark? conversation;

  /// Grows with every boundary of what the helper keeps of what the session
  /// changed (task 453), and as the session goes to another copy: the
  /// window asks for it again then. Nothing before the first, and from a
  /// helper too old to keep any.
  final int? changes;

  /// What the helper's store calls the changes of this session, or null for
  /// one that has none of its own: agy tells nothing of its turns, and what
  /// another session's work changed is that one's.
  String? get changesKey => switch ((vendor, conversation?.key)) {
    (AgentVendor.claude || AgentVendor.codex, final key?)
        when parentSessionId == null && key.contains(':') =>
      key.replaceFirst(':', '-'),
    _ => null,
  };

  /// The picker the session waits on while Saqlume's picker guard holds
  /// it, shown and answered at the foot of its conversation; nothing when
  /// it waits on none, or the guard is not installed. See [PendingPicker].
  final PendingPicker? picker;

  /// The questions of a picker the session waits on in its console alone:
  /// none of Saqlume's guards holds it, so the window shows them and the
  /// owner answers in the console (task 481). Only of a background job of
  /// Claude Code, whose file names them; empty otherwise, and from a helper
  /// too old to say. The file says neither a question's header nor whether
  /// it takes several options.
  final List<PickerQuestion> consoleQuestions;

  /// The questions codex asked while its turn goes on, those still open, the
  /// earliest first: each asking apart, as it is answered
  /// ([CodexQuestion]). Empty for the other agents, and from a helper too
  /// old to say.
  final List<CodexQuestion> codexQuestions;

  /// How full the session's context is, as its Claude Code status line or
  /// its codex thread's file last said; nothing before its first answer,
  /// from agy, or from a helper too old to say. See [ContextWindow].
  final ContextWindow? contextWindow;

  /// This session with [forgottenName] said by the window rather than the
  /// helper: a codex launch it could not name. Every other field as it was.
  AgentSession withForgottenName(String name) => _with(
    forgottenName: name,
    accountSlot: accountSlot,
    attention: attention,
    own: own,
    unloaded: unloaded,
  );

  /// This session under the login [slot] the owner picked in its card, until
  /// the helper says the same. Its unloaded conversation, if it is one, comes
  /// back under it too. Every other field as it was.
  AgentSession withAccountSlot(String? slot) => _with(
    forgottenName: forgottenName,
    accountSlot: slot,
    attention: attention,
    own: own,
    unloaded: unloaded?.withAccountSlot(slot),
  );

  /// This session seen by the owner, who pressed «Видел» on its row, until
  /// the helper says the same. Every other field as it was.
  AgentSession seen() => _with(
    forgottenName: forgottenName,
    accountSlot: accountSlot,
    attention: SessionAttention.seen,
    own: own,
    unloaded: unloaded,
  );

  /// This session in no terminal: see [Snapshot.onTerminals].
  AgentSession withoutTty() => _with(
    forgottenName: forgottenName,
    accountSlot: accountSlot,
    attention: attention,
    own: own,
    unloaded: unloaded,
    inTerminal: false,
  );

  /// This session made Saqlume's, or foreign, by the owner's press, until the
  /// helper says the same. Its unloaded conversation, if it is one, too.
  /// Every other field as it was.
  AgentSession withOwn(bool own) => _with(
    forgottenName: forgottenName,
    accountSlot: accountSlot,
    attention: attention,
    own: own,
    unloaded: unloaded?.withOwn(own),
  );

  /// The row this session leaves once its process is stopped, until the
  /// helper says so: its conversation unloaded at [at], a job's or a codex
  /// thread's. Nothing for a session with no conversation to come back to.
  AgentSession? stoppedAt(DateTime at) => jobId == null && threadId == null
      ? null
      : UnloadedSession(
          id: id,
          vendor: vendor,
          jobId: jobId,
          threadId: threadId,
          conversationId: vendor == AgentVendor.claude ? conversationId : null,
          cwd: cwd ?? cwdBasename,
          cwdBasename: cwdBasename,
          project: project,
          name: name,
          unloadedAt: at,
          accountSlot: accountSlot,
          forgottenName: forgottenName,
          cliVersion: cliVersion,
          own: own,
        ).asRow;

  /// This session without what the helper measures afresh in nearly every
  /// snapshot: its share of a core, its memory, the count of its processes,
  /// the moment of its last hook and how full its context is. Two snapshots of a session that did
  /// nothing new compare equal this way, and a widget that keys on it is
  /// not built again for a new reading: what shows those values reads them
  /// itself.
  AgentSession get unmeasured => _with(
    forgottenName: forgottenName,
    accountSlot: accountSlot,
    attention: attention,
    own: own,
    unloaded: unloaded,
    measured: false,
  );

  AgentSession _with({
    required String? forgottenName,
    required String? accountSlot,
    required SessionAttention? attention,
    required bool? own,
    required UnloadedSession? unloaded,
    bool measured = true,
    bool inTerminal = true,
  }) => AgentSession(
    id: id,
    vendor: vendor,
    state: state,
    stateName: stateName,
    cwdBasename: cwdBasename,
    cwd: cwd,
    project: project,
    startedAt: startedAt,
    conversationStartedAt: conversationStartedAt,
    conversationId: conversationId,
    name: name,
    stateSource: stateSource,
    lastHookEventAt: measured ? lastHookEventAt : null,
    pid: pid,
    cpuCores: measured ? cpuCores : null,
    memoryBytes: measured ? memoryBytes : null,
    processCount: measured ? processCount : null,
    startedBy: startedBy,
    waitingSince: waitingSince,
    workingSince: workingSince,
    backgroundSince: backgroundSince,
    jobHeldSince: jobHeldSince,
    stateSince: stateSince,
    askingSince: askingSince,
    askedMidTurnSince: askedMidTurnSince,
    askedMidTurnText: askedMidTurnText,
    jobAsksOutLoud: jobAsksOutLoud,
    turnFailure: turnFailure,
    permissionAsk: permissionAsk,
    compactingSince: compactingSince,
    agentCompactingSince: agentCompactingSince,
    lastCompaction: lastCompaction,
    own: own,
    reviewing: reviewing,
    waiting: waiting,
    attention: attention,
    model: model,
    modelSource: modelSource,
    accountSlot: accountSlot,
    cliVersion: cliVersion,
    parentName: parentName,
    parentPath: parentPath,
    parentPlugin: parentPlugin,
    parentSessionName: parentSessionName,
    parentSessionId: parentSessionId,
    tty: inTerminal ? tty : null,
    ttyLeader: inTerminal ? ttyLeader : null,
    ancestorTty: ancestorTty,
    jobId: jobId,
    threadId: threadId,
    previousThreadId: previousThreadId,
    forgottenName: forgottenName,
    jobDetail: jobDetail,
    summary: summary,
    conversation: conversation,
    changes: changes,
    picker: picker,
    consoleQuestions: consoleQuestions,
    codexQuestions: codexQuestions,
    contextWindow: measured ? contextWindow : null,
    unloaded: unloaded,
    viewer: viewer,
  );

  /// What gives the session back [forgottenName] when typed in it: Claude
  /// Code's own command, not a word of the app's, so it is not translated.
  String? get renameCommand => switch (forgottenName) {
    final name? => '/rename $name',
    null => null,
  };

  /// What wakes this job's conversation again once it is unloaded: Claude
  /// Code's own command, by the alias of the login it saved. Nothing for
  /// a session that is not a job.
  String? get attachCommand => switch (jobId) {
    final job? => '${_claudeProgram(accountSlot)} attach $job',
    null => null,
  };

  /// The conversation this row stands for when it is not a process at all,
  /// and nothing on a row that is one. See [UnloadedSession].
  final UnloadedSession? unloaded;

  /// The tab this row stands for when it shows conversations rather than
  /// holding one, and nothing on a row that is a session. See
  /// [ViewerSession].
  final ViewerSession? viewer;

  /// Whether the agent has stopped and the next move is the owner's.
  bool get isWaitingForOwner =>
      !reviewing &&
      !waitsOwn &&
      (state == AgentSessionState.waitingInput ||
          state == AgentSessionState.waitingPermission);

  factory AgentSession.fromJson(Map<String, Object?> json) => AgentSession(
    id: requiredString(json, 'id'),
    vendor: agentVendorFromJson(requiredString(json, 'vendor')),
    state: _state(requiredString(json, 'state')),
    stateName: requiredString(json, 'state'),
    cwdBasename: requiredString(json, 'cwd_basename'),
    cwd: optionalString(json, 'cwd'),
    project: optionalString(json, 'project'),
    startedAt: json['started_at'] == null
        ? null
        : requiredDateTime(json, 'started_at'),
    conversationStartedAt: json['conversation_started_at'] == null
        ? null
        : requiredDateTime(json, 'conversation_started_at'),
    conversationId: optionalString(json, 'conversation_id'),
    name: json['name'] == null ? null : requiredString(json, 'name'),
    stateSource: _stateSource(json['state_source']),
    lastHookEventAt: json['last_hook_event_at'] == null
        ? null
        : requiredDateTime(json, 'last_hook_event_at'),
    pid: json['pid'] == null ? null : requiredInt(json, 'pid'),
    cpuCores: json['cpu_cores'] == null
        ? null
        : requiredDouble(json, 'cpu_cores'),
    memoryBytes: json['memory_bytes'] == null
        ? null
        : requiredByteCount(json, 'memory_bytes'),
    processCount: json['process_count'] == null
        ? null
        : requiredInt(json, 'process_count'),
    startedBy: _origin(json['started_by']),
    waitingSince: json['waiting_since'] == null
        ? null
        : requiredDateTime(json, 'waiting_since'),
    workingSince: json['working_since'] == null
        ? null
        : requiredDateTime(json, 'working_since'),
    backgroundSince: json['background_since'] == null
        ? null
        : requiredDateTime(json, 'background_since'),
    jobHeldSince: json['job_held_since'] == null
        ? null
        : requiredDateTime(json, 'job_held_since'),
    stateSince: json['state_since'] == null
        ? null
        : requiredDateTime(json, 'state_since'),
    askingSince: json['asking_since'] == null
        ? null
        : requiredDateTime(json, 'asking_since'),
    askedMidTurnSince: json['asked_mid_turn_since'] == null
        ? null
        : requiredDateTime(json, 'asked_mid_turn_since'),
    askedMidTurnText: optionalString(json, 'asked_mid_turn_text'),
    jobAsksOutLoud: json['job_asks_out_loud'] == true,
    turnFailure: optionalString(json, 'turn_failure'),
    permissionAsk: PermissionAsk.fromJson(json['permission_ask']),
    compactingSince: json['compacting_since'] == null
        ? null
        : requiredDateTime(json, 'compacting_since'),
    agentCompactingSince: json['agent_compacting_since'] == null
        ? null
        : requiredDateTime(json, 'agent_compacting_since'),
    lastCompaction: CompactionSpan.fromJson(json['last_compaction']),
    own: json['own'] is bool ? json['own']! as bool : null,
    reviewing: json['reviewing'] == true,
    waiting: SessionWaiting.fromJson(json['waiting']),
    attention: _attention(json['attention']),
    model: optionalString(json, 'model'),
    modelSource: _modelSource(json['model_source']),
    accountSlot: optionalString(json, 'account_slot'),
    cliVersion: optionalString(json, 'cli_version'),
    parentName: optionalString(json, 'parent_name'),
    parentPath: optionalString(json, 'parent_path'),
    parentPlugin: optionalString(json, 'parent_plugin'),
    parentSessionName: optionalString(json, 'parent_session_name'),
    parentSessionId: optionalString(json, 'parent_session_id'),
    tty: json['tty'] == null ? null : requiredString(json, 'tty'),
    ttyLeader: json['tty_leader'] == null
        ? null
        : requiredInt(json, 'tty_leader'),
    ancestorTty: json['ancestor_tty'] == null
        ? null
        : requiredString(json, 'ancestor_tty'),
    jobId: json['job_id'] == null ? null : requiredString(json, 'job_id'),
    threadId: optionalString(json, 'thread_id'),
    previousThreadId: optionalString(json, 'previous_thread_id'),
    forgottenName: optionalString(json, 'forgotten_name'),
    jobDetail: optionalString(json, 'job_detail'),
    summary: switch (json['summary']) {
      final Map<String, Object?> summary => SessionSummary.fromJson(summary),
      _ => null,
    },
    conversation: ConversationMark.fromJson(json['conversation']),
    changes: json['changes'] == null ? null : requiredInt(json, 'changes'),
    picker: PendingPicker.fromJson(json['picker']),
    consoleQuestions: PickerQuestion.listFromJson(json['console_questions']),
    codexQuestions: CodexQuestion.listFromJson(json['codex_questions']),
    contextWindow: ContextWindow.fromJson(json['context_window']),
  );

  @override
  bool operator ==(Object other) =>
      other is AgentSession &&
      other.id == id &&
      other.vendor == vendor &&
      other.state == state &&
      other.stateName == stateName &&
      other.cwdBasename == cwdBasename &&
      other.cwd == cwd &&
      other.project == project &&
      other.startedAt == startedAt &&
      other.conversationStartedAt == conversationStartedAt &&
      other.conversationId == conversationId &&
      other.name == name &&
      other.stateSource == stateSource &&
      other.lastHookEventAt == lastHookEventAt &&
      other.pid == pid &&
      other.cpuCores == cpuCores &&
      other.memoryBytes == memoryBytes &&
      other.processCount == processCount &&
      other.startedBy == startedBy &&
      other.waitingSince == waitingSince &&
      other.workingSince == workingSince &&
      other.backgroundSince == backgroundSince &&
      other.jobHeldSince == jobHeldSince &&
      other.stateSince == stateSince &&
      other.askingSince == askingSince &&
      other.askedMidTurnSince == askedMidTurnSince &&
      other.askedMidTurnText == askedMidTurnText &&
      other.jobAsksOutLoud == jobAsksOutLoud &&
      other.turnFailure == turnFailure &&
      other.permissionAsk == permissionAsk &&
      other.compactingSince == compactingSince &&
      other.agentCompactingSince == agentCompactingSince &&
      other.lastCompaction == lastCompaction &&
      other.own == own &&
      other.reviewing == reviewing &&
      other.waiting == waiting &&
      other.attention == attention &&
      other.model == model &&
      other.modelSource == modelSource &&
      other.accountSlot == accountSlot &&
      other.cliVersion == cliVersion &&
      other.parentName == parentName &&
      other.parentPath == parentPath &&
      other.parentPlugin == parentPlugin &&
      other.parentSessionName == parentSessionName &&
      other.parentSessionId == parentSessionId &&
      other.tty == tty &&
      other.ttyLeader == ttyLeader &&
      other.ancestorTty == ancestorTty &&
      other.jobId == jobId &&
      other.threadId == threadId &&
      other.previousThreadId == previousThreadId &&
      other.forgottenName == forgottenName &&
      other.jobDetail == jobDetail &&
      other.summary == summary &&
      other.conversation == conversation &&
      other.picker == picker &&
      listEquals(other.consoleQuestions, consoleQuestions) &&
      listEquals(other.codexQuestions, codexQuestions) &&
      other.changes == changes &&
      other.contextWindow == contextWindow &&
      other.unloaded == unloaded &&
      other.viewer == viewer;

  @override
  int get hashCode => Object.hashAll([
    id,
    vendor,
    state,
    stateName,
    cwdBasename,
    cwd,
    project,
    startedAt,
    conversationStartedAt,
    conversationId,
    name,
    stateSource,
    lastHookEventAt,
    pid,
    cpuCores,
    memoryBytes,
    processCount,
    startedBy,
    waitingSince,
    workingSince,
    backgroundSince,
    jobHeldSince,
    stateSince,
    askingSince,
    askedMidTurnSince,
    askedMidTurnText,
    jobAsksOutLoud,
    turnFailure,
    permissionAsk,
    compactingSince,
    agentCompactingSince,
    lastCompaction,
    own,
    reviewing,
    waiting,
    attention,
    model,
    modelSource,
    accountSlot,
    cliVersion,
    parentName,
    parentPath,
    parentPlugin,
    parentSessionName,
    parentSessionId,
    tty,
    ttyLeader,
    ancestorTty,
    jobId,
    threadId,
    previousThreadId,
    forgottenName,
    jobDetail,
    summary,
    conversation,
    changes,
    picker,
    Object.hashAll(consoleQuestions),
    Object.hashAll(codexQuestions),
    contextWindow,
    unloaded,
    viewer,
  ]);
}

/// One compaction of a session, from its start to the word that ended it,
/// as the helper says the owner's last (`CompactionSpan` in the native
/// core).
@immutable
final class CompactionSpan {
  const CompactionSpan({required this.startedAt, required this.endedAt});

  final DateTime startedAt;
  final DateTime endedAt;

  /// The span the helper sent, or nothing when it is not whole.
  static CompactionSpan? fromJson(Object? json) => switch (json) {
    {'started_at': final String started, 'ended_at': final String ended}
        when DateTime.tryParse(started) != null &&
            DateTime.tryParse(ended) != null =>
      CompactionSpan(
        startedAt: DateTime.parse(started),
        endedAt: DateTime.parse(ended),
      ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is CompactionSpan &&
      other.startedAt == startedAt &&
      other.endedAt == endedAt;

  @override
  int get hashCode => Object.hash(startedAt, endedAt);
}

/// What a session says it waits for: the owner, or something of its own
/// (task 529).
final class SessionWaiting {
  const SessionWaiting({
    required this.isOwn,
    this.what,
    required this.since,
    this.until,
    this.overdue = false,
    this.carried = false,
  });

  /// Whether it waits for something of its own; else for the owner.
  final bool isOwn;

  /// Its own words of what. None while [carried].
  final String? what;

  /// When the wait began, which names it: it calls once.
  final DateTime since;

  /// When it is to call if what it waits for has not come, and none when it
  /// set no limit.
  final DateTime? until;

  /// Whether [until] has passed with the wait still on.
  final bool overdue;

  /// A turn the owner did not start goes on, and may end in the same wait:
  /// the row says the work, and its banner stays.
  final bool carried;

  /// The wait the helper sent, or nothing when it is not whole or waits for
  /// whom this build does not know.
  static SessionWaiting? fromJson(Object? json) => switch (json) {
    {'for': final String whom && ('own' || 'owner'), 'since': final String at}
        when DateTime.tryParse(at) != null =>
      SessionWaiting(
        isOwn: whom == 'own',
        what: switch (json['what']) {
          final String what when what.trim().isNotEmpty => what,
          _ => null,
        },
        since: DateTime.parse(at),
        until: switch (json['until']) {
          final String until => DateTime.tryParse(until),
          _ => null,
        },
        overdue: json['overdue'] == true,
        carried: json['carried'] == true,
      ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is SessionWaiting &&
      other.isOwn == isOwn &&
      other.what == what &&
      other.since == since &&
      other.until == until &&
      other.overdue == overdue &&
      other.carried == carried;

  @override
  int get hashCode => Object.hash(isOwn, what, since, until, overdue, carried);
}

/// The question of permission a session waits on, as the helper says it
/// (`PermissionAsk` in the native core): the tool, one line of what it is
/// about to do, cut and its secrets masked by the bridge, and when the agent
/// asked. While Saqlume's guard holds it, its number ([id]) and the answers
/// the window may give ([options]): «список с ответом из Беседы, как у
/// пикера» (the owner on the trial of task 195, 2026-12-09). See
/// `docs/records/2026-12-09-permission-ask-design.md`.
@immutable
final class PermissionAsk {
  const PermissionAsk({
    required this.tool,
    this.what,
    required this.at,
    this.id,
    this.sessionId,
    this.options,
  });

  /// The tool's name, as the agent spelled it: `Bash`, `mcp__srv__tool`.
  final String tool;

  /// What the tool is about to do; nothing where the bridge knew none of
  /// its input's keys.
  final String? what;

  final DateTime at;

  /// The question's number, which the window's answer names
  /// (`answer_permission`): only while the guard holds it, with [options].
  final String? id;

  /// The session that asked, as its agent names it, which the window's
  /// answer names too: only with [id].
  final String? sessionId;

  /// The answers the window may give, in their order: yes first, no last.
  /// None while the question is only shown — Codex's, a tool the window
  /// does not answer, a line not shown whole, a helper too old.
  final List<PermissionOption>? options;

  /// The question the helper sent, or nothing when it is not whole. Its
  /// answers, when they are not whole, are none: the question is shown.
  static PermissionAsk? fromJson(Object? json) => switch (json) {
    {'tool': final String tool, 'at': final String at}
        when tool.isNotEmpty &&
            DateTime.tryParse(at) != null &&
            (json['what'] == null || json['what'] is String) =>
      PermissionAsk(
        tool: tool,
        what: json['what'] as String?,
        at: DateTime.parse(at),
        id: _offered(json)?.id,
        sessionId: _offered(json)?.session,
        options: _offered(json) == null
            ? null
            : PermissionOption.listFromJson(json['options']),
      ),
    _ => null,
  };

  /// The question's number and its session when its answers come whole
  /// with them.
  static ({String id, String session})? _offered(Map<Object?, Object?> json) =>
      switch (json) {
        {'id': final String id, 'session_id': final String session}
            when id.isNotEmpty &&
                session.isNotEmpty &&
                PermissionOption.listFromJson(json['options']) != null =>
          (id: id, session: session),
        _ => null,
      };

  /// This question without its answers: what a press on one of them stays
  /// with after the helper lets them go (`PermissionPresses`).
  PermissionAsk get bare => PermissionAsk(tool: tool, what: what, at: at);

  @override
  bool operator ==(Object other) =>
      other is PermissionAsk &&
      other.tool == tool &&
      other.what == what &&
      other.at == at &&
      other.id == id &&
      other.sessionId == sessionId &&
      listEquals(other.options, options);

  @override
  int get hashCode => Object.hash(
    tool,
    what,
    at,
    id,
    sessionId,
    options == null ? null : Object.hashAll(options!),
  );

  @override
  String toString() =>
      'PermissionAsk($tool, $what, $at, $id, $sessionId, $options)';
}

/// What an answer to a question of permission does
/// ([PermissionOption.kind]), as the guard offers it.
enum PermissionOptionKind {
  /// «Да»: the call allowed, once.
  allow,

  /// «Да, и больше не спрашивать: `rtk git *`»: a rule of Claude Code's own.
  rule,

  /// «Да, и открыть доступ к каталогу: `~/other`».
  directory,

  /// «Да, и принимать правки до конца сессии».
  acceptEdits,

  /// «Да, и разрешить чтение до конца сессии: `//tmp/**`».
  read,

  /// «Нет»: denied, and the turn stopped, as «No» in the terminal.
  deny;

  static PermissionOptionKind? fromWire(Object? value) => switch (value) {
    'allow' => allow,
    'rule' => rule,
    'directory' => directory,
    'accept_edits' => acceptEdits,
    'read' => read,
    'deny' => deny,
    _ => null,
  };
}

/// One answer the window may give to a question of permission: its kind,
/// and what it allows, shown whole, where the kind says what.
@immutable
final class PermissionOption {
  const PermissionOption(this.kind, [this.text]);

  final PermissionOptionKind kind;
  final String? text;

  /// The answers the helper sent, or nothing when any of them is not
  /// whole: a number pressed must mean what the guard offered.
  static List<PermissionOption>? listFromJson(Object? json) {
    if (json is! List || json.length < 2) return null;
    final options = <PermissionOption>[];
    for (final each in json) {
      if (each is! Map) return null;
      final kind = PermissionOptionKind.fromWire(each['kind']);
      final text = each['text'];
      if (kind == null || (text != null && text is! String)) return null;
      options.add(PermissionOption(kind, text as String?));
    }
    return List.unmodifiable(options);
  }

  @override
  bool operator ==(Object other) =>
      other is PermissionOption && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => 'PermissionOption(${kind.name}, $text)';
}

/// What a session says about its own work, in its own words, for the owner:
/// what it works on as a whole, the owner's latest message to it, what it
/// does now, what the agent answered since that message, and when it last
/// said any of them. The helper keeps it by session (`SessionSummary` in the
/// native core).
class SessionSummary {
  const SessionSummary({
    this.overall,
    this.now,
    this.ask,
    this.askBefore,
    this.askBeforeAt = const [],
    this.answers = const [],
    this.suggestions = const [],
    this.recommended = const [],
    this.drafts = const [],
    required this.at,
    this.overallAt,
    this.nowAt,
    this.askAt,
    this.suggestionsAt,
    this.readyToEndAt,
    this.ending,
  });

  factory SessionSummary.fromJson(Map<String, Object?> json) => SessionSummary(
    overall: optionalString(json, 'overall'),
    now: optionalString(json, 'now'),
    ask: optionalString(json, 'ask'),
    askBefore: optionalString(json, 'ask_before'),
    askBeforeAt: switch (json['ask_before_at']) {
      final List<Object?> times => [
        for (final (index, _) in times.indexed)
          requiredDateTime({'at': times[index]}, 'at'),
      ],
      _ => const [],
    },
    answers: switch (json['answers']) {
      final List<Object?> answers => [
        for (final answer in answers)
          SessionAnswer.fromJson(answer! as Map<String, Object?>),
      ],
      _ => const [],
    },
    suggestions: switch (json['suggestions']) {
      final List<Object?> suggestions => [
        for (final suggestion in suggestions) suggestion! as String,
      ],
      _ => const [],
    },
    recommended: switch (json['recommended']) {
      final List<Object?> recommended => [
        for (final way in recommended) way! as String,
      ],
      _ => const [],
    },
    drafts: switch (json['drafts']) {
      final List<Object?> drafts => [for (final way in drafts) way! as String],
      _ => const [],
    },
    at: requiredDateTime(json, 'at'),
    overallAt: json['overall_at'] == null
        ? null
        : requiredDateTime(json, 'overall_at'),
    nowAt: json['now_at'] == null ? null : requiredDateTime(json, 'now_at'),
    askAt: json['ask_at'] == null ? null : requiredDateTime(json, 'ask_at'),
    suggestionsAt: json['suggestions_at'] == null
        ? null
        : requiredDateTime(json, 'suggestions_at'),
    readyToEndAt: json['ready_to_end_at'] == null
        ? null
        : requiredDateTime(json, 'ready_to_end_at'),
    ending: SessionEnding.fromJson(json['ending']),
  );

  /// What the session works on as a whole.
  final String? overall;

  /// What it does right now.
  final String? now;

  /// The owner's latest message to the session, which its hook brings: the
  /// owner's words of 2026-11-06, «добавь его в сводку», then «да, делай
  /// через хуки». The helper keeps it only in its summary book.
  final String? ask;

  /// The owner's messages before [ask] in the same turn, apart by
  /// [askSeparator], the oldest first: apart from the latest, so the field
  /// shows the latest from its start, «последний промпт всегда показывай с
  /// начала, если не вмещается, обрезай с конца. если перед ним есть
  /// другие, то показывай от предыдущих, сколько влезет» (the owner,
  /// 2026-11-10). Read them one by one through [asksBefore].
  final String? askBefore;

  /// What stands between two of [askBefore]'s messages: the record
  /// separator, the helper's `SessionSummary.askSeparator`. «промпты между
  /// собой фоном не объединяй. пусть будет видно, что это разные промпты»
  /// (the owner, 2026-11-11).
  static const askSeparator = '\u001E';

  /// When each of [askBefore]'s messages was said, the oldest first: «у
  /// промптов - время у каждого» (the owner in TODO.md, 2026-11-13). Fewer
  /// than the messages, or none, in a book kept before them: they belong to
  /// the latest of the messages, as the helper keeps them.
  final List<DateTime> askBeforeAt;

  /// [askBefore] message by message, the oldest first. A book glued before
  /// 2026-11-11, by paragraphs, gives one.
  List<String> get asksBefore => [
    for (final (message, _) in asksBeforeAt) message,
  ];

  /// [asksBefore], each with its time from [askBeforeAt]; none for the
  /// oldest ones a book kept no time for.
  List<(String, DateTime?)> get asksBeforeAt {
    final messages = (askBefore ?? '').split(askSeparator);
    final missing = messages.length - askBeforeAt.length;
    return [
      for (final (index, message) in messages.indexed)
        if (message.trim().isNotEmpty)
          (message, index < missing ? null : askBeforeAt[index - missing]),
    ];
  }

  /// What the agent said at the end of each of its turns since the owner's
  /// last message, from its `Stop` hook, the oldest first: «был вопрос, как
  /// найти ответ, который убежал» (the owner, 2026-11-09). His next message
  /// clears them.
  final List<SessionAnswer> answers;

  /// What the session offers the owner to say next, a few ways, each one
  /// line in his words: «сделать свои promptSuggestion через set_summary»,
  /// «можно предложить несколько вариантов» (the owner, 2026-11-12). A click
  /// sends one to the session, a Command-click puts it into the session's
  /// prompt for him to finish, «чтобы дописал». His next message clears them.
  final List<String> suggestions;

  /// The ways of [suggestions] the session recommends: «агент сам отмечает
  /// рекомендуемые. при показе их добавлять в начало звездочку» (the owner
  /// in TODO.md, 2026-11-13). A mark, not an order: the field keeps the
  /// order of [suggestions], «пусть решение о порядке принимает агент».
  final List<String> recommended;

  /// The ways of [suggestions] the owner has to correct or fill in before
  /// they go: «в подсказках добавь возможность агенту сообщить, что промпт
  /// требует исправления пользователем. такой промпт при нажатии
  /// не отправляется сразу, действует всегда как Cmd-click» (the owner in
  /// TODO.md, 2026-11-13). A click puts one into the prompt, never sends it.
  final List<String> drafts;

  final DateTime at;

  /// When each line was said, for the column of times on the field's right:
  /// the owner's word of 2026-11-06, «время сообщений! добавь отдельной
  /// колонкой справа». A summary kept before them has none, and its lines go
  /// by [at].
  final DateTime? overallAt;
  final DateTime? nowAt;
  final DateTime? askAt;
  final DateTime? suggestionsAt;

  /// When the session said, by Saqlume's `ready_to_end`, that it has
  /// wrapped up and may be ended; null when it has not since the owner's
  /// last message to it. With [ending] it is a word on the turn it was said
  /// in: a turn begun since takes it back.
  final DateTime? readyToEndAt;

  /// Why the session is ending, if it is (task 530).
  final SessionEnding? ending;

  @override
  bool operator ==(Object other) =>
      other is SessionSummary &&
      other.overall == overall &&
      other.now == now &&
      other.ask == ask &&
      other.askBefore == askBefore &&
      _same(other.askBeforeAt, askBeforeAt) &&
      other.at == at &&
      other.overallAt == overallAt &&
      other.nowAt == nowAt &&
      other.askAt == askAt &&
      other.suggestionsAt == suggestionsAt &&
      other.readyToEndAt == readyToEndAt &&
      other.ending == ending &&
      _same(other.suggestions, suggestions) &&
      _same(other.recommended, recommended) &&
      _same(other.drafts, drafts) &&
      other.answers.length == answers.length &&
      [
        for (final (index, answer) in answers.indexed)
          other.answers[index] == answer,
      ].every((same) => same);

  @override
  int get hashCode => Object.hash(
    overall,
    now,
    ask,
    askBefore,
    Object.hashAll(askBeforeAt),
    Object.hashAll(answers),
    Object.hashAll(suggestions),
    Object.hashAll(recommended),
    Object.hashAll(drafts),
    at,
    overallAt,
    nowAt,
    askAt,
    suggestionsAt,
    readyToEndAt,
    ending,
  );

  static bool _same<T>(List<T> one, List<T> other) =>
      one.length == other.length &&
      [for (final (index, line) in one.indexed) other[index] == line]
          .every((same) => same);
}

/// Why a session is ending (task 530), as the helper keeps it
/// (`SessionEnding` in the native core): the last open item it held is
/// closed, the owner ends it from the epic's ⋯, or it offered its end with
/// no open work ([item] null then, task 583).
class SessionEnding {
  const SessionEnding({required this.outcome, required this.at, this.item});

  /// Null for none, and for one of a helper this build cannot read: the
  /// owner is not asked on words not understood.
  static SessionEnding? fromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final outcome = json['outcome'];
    final at = switch (json['at']) {
      final String at => DateTime.tryParse(at),
      _ => null,
    };
    if (outcome is! String || at == null) return null;
    final item = switch (json) {
      {
        'project': final String project,
        'kind': final String kind,
        'number': final int number,
        'title': final String title,
      } =>
        (project: project, kind: kind, number: number, title: title),
      _ => null,
    };
    if (item == null && outcome != _offered) return null;
    return SessionEnding(outcome: outcome, at: at, item: item);
  }

  static const _offered = 'offered';

  /// The item whose end it is: the main checkout its tracker is of, `task`,
  /// `epic` or `release`, its number and title. Null for an end the session
  /// offered.
  final ({String project, String kind, int number, String title})? item;

  /// `done`, `dropped`, `offered`, or `asked`: the owner ends an epic's
  /// lead, whatever it still holds.
  final String outcome;
  final DateTime at;

  bool get asked => outcome == 'asked';

  /// The number of the item it finished; null for a session that offered its
  /// end, and for a lead the owner ends, which finished none.
  int? get finishedNumber => asked ? null : item?.number;

  @override
  bool operator ==(Object other) =>
      other is SessionEnding &&
      other.item == item &&
      other.outcome == outcome &&
      other.at == at;

  @override
  int get hashCode => Object.hash(item, outcome, at);
}

/// One answer of the agent: what it said at the end of a turn, and when.
class SessionAnswer {
  const SessionAnswer({required this.text, required this.at});

  factory SessionAnswer.fromJson(Map<String, Object?> json) => SessionAnswer(
    text: requiredString(json, 'text'),
    at: requiredDateTime(json, 'at'),
  );

  final String text;
  final DateTime at;

  @override
  bool operator ==(Object other) =>
      other is SessionAnswer && other.text == text && other.at == at;

  @override
  int get hashCode => Object.hash(text, at);
}

/// A conversation Claude Code keeps as a background job after its supervisor
/// took the process away: what `claude agents --all` lists beyond the live
/// ones. The conversation goes on when the owner comes back to it, so it
/// stays a row of the block — quiet, in the folder it works in.
///
/// A list of its own on the wire rather than a session with nothing in it: a
/// session row is a process, and this has no process, load, start or tree.
/// See `docs/records/2026-10-15-every-claude-background-session-in-the-panel-design.md`.
///
/// And a codex thread the panel showed as a row, after codex's server let it
/// go: the same conversation without a process, brought back by `codex
/// resume`. The owner's word of 2026-10-23, 00:44: «она должна остаться серым
/// выгруженным рядом как у Claude».
class UnloadedSession {
  const UnloadedSession({
    required this.id,
    required this.vendor,
    this.jobId,
    this.threadId,
    this.conversationId,
    required this.cwd,
    required this.cwdBasename,
    this.project,
    this.name,
    this.jobState,
    this.unloadedAt,
    this.accountSlot,
    this.forgottenName,
    this.cliVersion,
    this.own,
    this.conversation,
    this.changes,
    this.ending,
    this.readyToEndAt,
  });

  /// Held by the job or the thread rather than by a process, so a place or
  /// a silence the owner gave the row stays with it for as long as the
  /// conversation is there.
  final String id;
  final AgentVendor vendor;

  /// The job's directory, the name `claude attach` takes. Nothing for a
  /// codex thread.
  final String? jobId;

  /// The codex thread, the name `codex resume` takes. Nothing for a job of
  /// Claude Code. With no process, it makes the row a thread row
  /// ([AgentSession.isThreadRow]): its bin is `codex delete`, its press
  /// `codex resume`.
  final String? threadId;

  /// The conversation Claude Code's job goes on with, as a tracker names
  /// the session holding a task (`claude <id>`): what the unloaded
  /// conversation holds is found by it ([trackerHolderRows]). Nothing for a
  /// codex thread, which goes by [threadId], and from a helper too old to
  /// say. Not the row's [AgentSession.conversationId], which names a
  /// process's conversation.
  final String? conversationId;

  /// Where the conversation works, with the owner's home written `~` by the
  /// helper, as a session row's is.
  final String cwd;
  final String cwdBasename;

  /// The main checkout of the repository [cwd] is a worktree of, as
  /// [AgentSession.project] is.
  final String? project;
  final String? name;

  /// Claude Code's word about the turn, as its own file spells it: `done`,
  /// `blocked`, `failed`, `working`. A word this build does not know is left
  /// unsaid by the card.
  final String? jobState;

  /// When Claude Code last wrote the job's file, which for a job without a
  /// process is when it was unloaded. Nothing when the file did not say.
  final DateTime? unloadedAt;

  /// The login the conversation goes on with when it is brought back, in the
  /// word a session row says for it (`c1`): the one the job saved. Nothing
  /// when it saved none, or from a helper too old to read it.
  final String? accountSlot;

  /// The name the owner gave the conversation and Claude Code did not keep,
  /// as [AgentSession.forgottenName] is.
  final String? forgottenName;

  /// The Claude Code that last ran the job, as its file names it. Nothing for
  /// a codex thread.
  final String? cliVersion;

  /// Whether the job is Saqlume's, as [AgentSession.own] is. Nothing from a
  /// helper too old to say, and a press on the row asks then as it asks of a
  /// foreign one: woken in the console unasked, the job comes back foreign.
  final bool? own;

  /// Which conversation of the session's own history this is, as
  /// [AgentSession.conversation] is: History shows it while the job sleeps
  /// and while Claude Code wakes it, before a process names it. «нужна
  /// быстрая загрузка беседы, хотя бы последних строк, чтобы сразу показать
  /// на экране при возобновлении сессии» (the owner, 2026-11-27). Nothing
  /// before its first message, and from a helper too old to say.
  final ConversationMark? conversation;

  /// How what the helper keeps of what the session changed grew, as
  /// [AgentSession.changes] is.
  final int? changes;

  /// As a session row's summary says them ([SessionSummary.ending]): one
  /// unloaded after it finished waits for the owner to read its answer.
  final SessionEnding? ending;
  final DateTime? readyToEndAt;

  /// This conversation going on under the login [slot], as
  /// [AgentSession.withAccountSlot] has it. Every other field as it was.
  UnloadedSession withAccountSlot(String? slot) =>
      _with(accountSlot: slot, own: own);

  /// This conversation made Saqlume's, or foreign, as
  /// [AgentSession.withOwn] has it. Every other field as it was.
  UnloadedSession withOwn(bool own) =>
      _with(accountSlot: accountSlot, own: own);

  UnloadedSession _with({required String? accountSlot, required bool? own}) =>
      UnloadedSession(
        id: id,
        vendor: vendor,
        jobId: jobId,
        threadId: threadId,
        conversationId: conversationId,
        cwd: cwd,
        cwdBasename: cwdBasename,
        project: project,
        name: name,
        jobState: jobState,
        unloadedAt: unloadedAt,
        accountSlot: accountSlot,
        forgottenName: forgottenName,
        cliVersion: cliVersion,
        own: own,
        conversation: conversation,
        changes: changes,
        ending: ending,
        readyToEndAt: readyToEndAt,
      );

  /// The row it stands as in the block of agents, beside the rows that are
  /// processes: no pid, no load, no terminal, and a state of its own.
  AgentSession get asRow => AgentSession(
    id: id,
    vendor: vendor,
    state: AgentSessionState.unloaded,
    stateName: 'unloaded',
    cwdBasename: cwdBasename,
    cwd: cwd,
    project: project,
    name: name,
    accountSlot: accountSlot,
    jobId: jobId,
    threadId: threadId,
    forgottenName: forgottenName,
    cliVersion: cliVersion,
    own: own,
    conversation: conversation,
    changes: changes,
    unloaded: this,
  );

  factory UnloadedSession.fromJson(Map<String, Object?> json) =>
      UnloadedSession(
        id: requiredString(json, 'id'),
        vendor: agentVendorFromJson(requiredString(json, 'vendor')),
        jobId: optionalString(json, 'job_id'),
        threadId: optionalString(json, 'thread_id'),
        conversationId: optionalString(json, 'conversation_id'),
        cwd: requiredString(json, 'cwd'),
        cwdBasename: requiredString(json, 'cwd_basename'),
        project: optionalString(json, 'project'),
        name: optionalString(json, 'name'),
        jobState: optionalString(json, 'job_state'),
        unloadedAt: json['unloaded_at'] == null
            ? null
            : requiredDateTime(json, 'unloaded_at'),
        accountSlot: optionalString(json, 'account_slot'),
        forgottenName: optionalString(json, 'forgotten_name'),
        cliVersion: optionalString(json, 'cli_version'),
        own: json['own'] is bool ? json['own']! as bool : null,
        conversation: ConversationMark.fromJson(json['conversation']),
        changes: json['changes'] == null ? null : requiredInt(json, 'changes'),
        ending: SessionEnding.fromJson(json['ending']),
        readyToEndAt: json['ready_to_end_at'] == null
            ? null
            : requiredDateTime(json, 'ready_to_end_at'),
      );

  @override
  bool operator ==(Object other) =>
      other is UnloadedSession &&
      other.id == id &&
      other.vendor == vendor &&
      other.jobId == jobId &&
      other.threadId == threadId &&
      other.conversationId == conversationId &&
      other.cwd == cwd &&
      other.cwdBasename == cwdBasename &&
      other.project == project &&
      other.name == name &&
      other.jobState == jobState &&
      other.unloadedAt == unloadedAt &&
      other.accountSlot == accountSlot &&
      other.forgottenName == forgottenName &&
      other.cliVersion == cliVersion &&
      other.own == own &&
      other.conversation == conversation &&
      other.changes == changes &&
      other.ending == ending &&
      other.readyToEndAt == readyToEndAt;

  @override
  int get hashCode => Object.hash(
    id,
    vendor,
    jobId,
    threadId,
    conversationId,
    cwd,
    cwdBasename,
    project,
    name,
    jobState,
    unloadedAt,
    accountSlot,
    forgottenName,
    cliVersion,
    own,
    conversation,
    changes,
    ending,
    readyToEndAt,
  );
}

/// A tab that shows the conversations Claude Code's supervisor runs and
/// holds none of its own: `claude agents`, `claude attach`, or a window that
/// sent its conversation to the background. A row while it stands in its
/// list, or in a conversation its trace did not name; in one it named, its
/// tab is that conversation's.
///
/// A row the owner works in, and nothing to call them from: no state, no
/// load, nothing to stop, no section or silence of its own. The owner's
/// choice of 2026-10-15, option 1 of point 2 in
/// `docs/records/2026-10-15-what-a-claude-viewer-shows-design.md`.
class ViewerSession {
  const ViewerSession({
    required this.id,
    required this.vendor,
    required this.name,
    required this.pid,
    required this.startedAt,
    required this.tty,
    this.ttyLeader,
    required this.cwd,
    required this.cwdBasename,
    required this.inConversation,
    this.stopped = false,
    this.accountSlot,
  });

  /// Held by the process, as a session row's is.
  final String id;
  final AgentVendor vendor;

  /// `claude agents`, `claude attach` or `codex agents`, as the tab was
  /// started.
  final String name;
  final int pid;
  final DateTime startedAt;

  /// The terminal the viewer runs in, which a press on the row goes to.
  final String tty;

  /// The leader of the session [tty] belongs to ([AgentSession.ttyLeader]).
  final int? ttyLeader;

  /// Where the viewer was started, with the owner's home written `~` by the
  /// helper, as a session row's is.
  final String cwd;
  final String cwdBasename;

  /// Whether the viewer is in a conversation nobody can name, rather than in
  /// its list.
  final bool inConversation;

  /// Stopped, as Ctrl+Z in its tab stops it: the tab shows a shell, and what
  /// the viewer showed waits for `fg`. The helper sees the state and not the
  /// signal, so `kill -STOP` reads the same.
  final bool stopped;

  /// The login it was started with, in the word a session row says it in
  /// (`c2`); null for the default one. The owner's word of 2026-10-21, «да,
  /// напиши на ряду».
  final String? accountSlot;

  /// The row it stands as in the block of agents: its own tab, and nothing
  /// that a session's row has beyond it.
  AgentSession get asRow => AgentSession(
    id: id,
    vendor: vendor,
    state: AgentSessionState.viewer,
    stateName: 'viewer',
    cwdBasename: cwdBasename,
    cwd: cwd,
    startedAt: startedAt,
    name: name,
    pid: pid,
    tty: tty,
    ttyLeader: ttyLeader,
    accountSlot: accountSlot,
    viewer: this,
  );

  factory ViewerSession.fromJson(Map<String, Object?> json) => ViewerSession(
    id: requiredString(json, 'id'),
    vendor: agentVendorFromJson(requiredString(json, 'vendor')),
    name: requiredString(json, 'name'),
    pid: requiredInt(json, 'pid'),
    startedAt: requiredDateTime(json, 'started_at'),
    tty: requiredString(json, 'tty'),
    ttyLeader: json['tty_leader'] == null
        ? null
        : requiredInt(json, 'tty_leader'),
    cwd: requiredString(json, 'cwd'),
    cwdBasename: requiredString(json, 'cwd_basename'),
    inConversation: json['in_conversation'] == true,
    stopped: json['stopped'] == true,
    accountSlot: optionalString(json, 'account_slot'),
  );

  @override
  bool operator ==(Object other) =>
      other is ViewerSession &&
      other.id == id &&
      other.vendor == vendor &&
      other.name == name &&
      other.pid == pid &&
      other.startedAt == startedAt &&
      other.tty == tty &&
      other.ttyLeader == ttyLeader &&
      other.cwd == cwd &&
      other.cwdBasename == cwdBasename &&
      other.inConversation == inConversation &&
      other.stopped == stopped &&
      other.accountSlot == accountSlot;

  @override
  int get hashCode => Object.hash(
    id,
    vendor,
    name,
    pid,
    startedAt,
    tty,
    ttyLeader,
    cwd,
    cwdBasename,
    inConversation,
    stopped,
    accountSlot,
  );
}

/// Absent is «not waiting», which is what every session was before the helper
/// could say. A word this build has never seen is a protocol fault rather than
/// an episode to guess about: both halves ship in one bundle.
SessionAttention? _attention(Object? value) {
  if (value == null) return null;
  if (value is! String) throw invalidProtocolMessage();
  return switch (value) {
    'unseen' => SessionAttention.unseen,
    'seen' => SessionAttention.seen,
    _ => throw invalidProtocolMessage(),
  };
}

AgentVendor agentVendorFromJson(String vendor) => switch (vendor) {
  'codex' => AgentVendor.codex,
  'claude' => AgentVendor.claude,
  'agy' => AgentVendor.agy,
  _ => throw invalidProtocolMessage(),
};

String agentVendorToJson(AgentVendor vendor) => switch (vendor) {
  AgentVendor.codex => 'codex',
  AgentVendor.claude => 'claude',
  AgentVendor.agy => 'agy',
};

AgentStateSource? _stateSource(Object? value) {
  if (value == null) return null;
  if (value is! String) throw invalidProtocolMessage();
  return switch (value) {
    'hook' => AgentStateSource.hook,
    'agentFile' => AgentStateSource.agentFile,
    'process' => AgentStateSource.process,
    _ => throw invalidProtocolMessage(),
  };
}

/// Absent is absent: a helper too old to say, or a session with nothing to say.
/// A word this build has never seen is a protocol fault rather than a source to
/// guess at, by the rule the rest of this file follows.
ModelSource? _modelSource(Object? value) {
  if (value == null) return null;
  if (value is! String) throw invalidProtocolMessage();
  return switch (value) {
    'reported' => ModelSource.reported,
    'configured' => ModelSource.configured,
    _ => throw invalidProtocolMessage(),
  };
}

/// Absent means the owner's, because that is what every session was before the
/// helper could tell. A word this build has never seen is a protocol fault
/// rather than a session to guess about: both halves ship in one bundle, and a
/// vocabulary kept in two places is exactly what drifts silently.
AgentSessionOrigin _origin(Object? value) {
  if (value == null) return AgentSessionOrigin.owner;
  if (value is! String) throw invalidProtocolMessage();
  return switch (value) {
    'owner' => AgentSessionOrigin.owner,
    'program' => AgentSessionOrigin.program,
    _ => throw invalidProtocolMessage(),
  };
}

/// The helper sends the Swift case names, so they are spelled here exactly as
/// they travel rather than in the shape a Dart enum would suggest.
AgentSessionState _state(String state) => switch (state) {
  'working' => AgentSessionState.working,
  'waitingPermission' => AgentSessionState.waitingPermission,
  'waitingInput' => AgentSessionState.waitingInput,
  'runningSubagents' => AgentSessionState.runningSubagents,
  'activeInferred' => AgentSessionState.activeInferred,
  'idleInferred' => AgentSessionState.idleInferred,
  'backgroundJob' => AgentSessionState.backgroundJob,
  'ended' => AgentSessionState.ended,
  'possiblyStuck' => AgentSessionState.possiblyStuck,
  // A word from a later helper, read rather than refused. It used to throw, and
  // that took the whole snapshot down with it — every row, every chart, the
  // lot — over one word in one field. The two halves usually ship in one
  // bundle, but not always: the helper is registered out of the bundle and
  // outlives the app that put it there, so a helper newer than the panel is a
  // thing that happens on this machine. The row then shows the word as it came,
  // the way a rule this build cannot name is shown.
  _ => AgentSessionState.unknown,
};

/// What the owner types to run Claude Code under [accountSlot]: the alias of
/// that login, and `claude` for the shared one.
String _claudeProgram(String? accountSlot) => accountSlot ?? 'claude';
