import 'package:saqlume/core/model/agent_session.dart' show SessionEnding;
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_sessions.dart';

/// A console of the window as the tracker sees one: what it was given.
final class FakeSessionInput implements TrackerSessionInput {
  FakeSessionInput({
    this.askingOwner = false,
    this.ready = true,
    this.puts = true,
    this.canEnd = true,
    this.atWork = false,
    this.readyToEndAt,
  });

  /// Whether the window ever types into it.
  @override
  bool types = true;

  @override
  bool canEnd;

  @override
  bool atWork;

  /// Whether a new turn may be started in it; by itself what its other
  /// marks say, as with nothing going under its turn.
  bool? rests;

  @override
  bool get resting =>
      rests ??
      !(atWork || askingOwner || asksInstead || compacting || drafting);

  /// How many times [end] was called.
  var ended = 0;

  @override
  void end() => ended++;

  @override
  DateTime? readyToEndAt;

  @override
  DateTime? heardAt;

  /// How many times [remove] was called.
  var removed = 0;

  /// Whether [remove] takes it, as Claude Code does but for a worktree
  /// with work on no remote.
  var removes = true;

  @override
  Future<bool> remove() async {
    removed++;
    return removes;
  }

  @override
  SessionEnding? ending;

  @override
  bool askingOwner;

  /// Whether its console shows a question of its agent's where its input
  /// line was (task 411).
  @override
  var asksInstead = false;

  /// Whether its row says the owner's compaction goes (codex review of
  /// task 411, round 1, finding 1).
  @override
  var compacting = false;

  /// Whether the owner's words stand in its prompt.
  @override
  var drafting = false;

  /// Whether the owner's words for it stand anywhere the window keeps
  /// them; its prompt's ([drafting]) count too.
  var historyWords = false;

  /// Whether the answer to a question of its agent's is held on its way.
  var answerHeld = false;

  @override
  bool get ownerWords => unsentMessage || answerHeld;

  @override
  bool get unsentMessage => drafting || historyWords;

  @override
  var listOrMessage = false;

  @override
  bool ready;

  /// Whether [put] takes words: codex's composer shown and empty.
  bool puts;

  final sent = <String>[];
  final putIn = <String>[];
  var opened = 0;

  @override
  void open() => opened++;

  /// What each text [send] took is to call when given up on later.
  final drops = <void Function()?>[];

  /// Whether [send] takes a text: one that takes none keeps the book
  /// trying, its words on their way, till its patience is over.
  bool takes = true;

  /// How many times [send] was called.
  var tries = 0;

  /// What each text [send] took is to call once it went with Enter.
  final sends = <void Function()?>[];

  @override
  bool send(
    String text, {
    void Function()? onDropped,
    void Function()? onSent,
  }) {
    tries++;
    if (!takes) return false;
    sent.add(text);
    drops.add(onDropped);
    sends.add(onSent);
    return true;
  }

  /// Whether a text [send] took has not gone yet, as a console whose
  /// viewer has not raised its prompt or taken the Enter; set by the case.
  @override
  bool typing = false;

  /// Every text [send] took goes with Enter, as a console's does.
  void sendAll() {
    typing = false;
    for (final sent in sends) {
      sent?.call();
    }
    sends.clear();
    drops.clear();
  }

  /// Gives up on every text [send] took, as a console whose viewer never
  /// raised its prompt does.
  void dropAll() {
    typing = false;
    for (final drop in drops) {
      drop?.call();
    }
    drops.clear();
    sends.clear();
  }

  @override
  bool put(String text) {
    if (!puts) return false;
    putIn.add(text);
    return true;
  }
}

/// The window's sessions for a case: [inputs] by holder, the holders in
/// [live] and those of [inputs] live, each named by its id. What the window
/// was told was not typed goes to [missed]. A holder is named by its id
/// unless [names] says otherwise; its row on the panel is the one [rows]
/// gives it, and a press on a row goes to [opened]. A console is waited for
/// a few milliseconds.
///
/// A holder's process has the console [byProcess] gives it; without
/// [byProcessOnly], one it gives none has the holder's, and lives as the
/// holder does, as the window reads a process with no row: gone, the holder
/// being the session under its id. With it, a process with no console that
/// does not live either: the holder's own process, whatever the id shows.
///
/// A holder in [asleep] sleeps (task 277): live, with no console unless
/// [inputs] gives it one, its ▶ a press on its row. One the tracker ended
/// for good goes to [finished], its pid after it when known. The console of
/// a live holder is brought up by [raise].
TrackerSessions fakeSessions({
  Map<String, FakeSessionInput> inputs = const {},
  Map<(String, int), FakeSessionInput> byProcess = const {},
  bool byProcessOnly = false,
  Set<String> live = const {},
  Set<String> asleep = const {},
  List<NewSessionStart>? started,
  List<String>? missed,
  Map<String, String> names = const {},
  Map<String, String> rows = const {},
  Map<(String, int), String> processRows = const {},
  Map<String, int> holderPids = const {},
  List<String>? opened,
  List<String>? finished,
  void Function()? Function(String holder)? raise,
}) => TrackerSessions(
  console: (holder) => inputs[holder],
  // The console of a holder's process by its pid, as the window finds its
  // row; a process with no console is by the holder.
  processConsole: (holder, process) =>
      byProcess[(holder, process.pid)] ??
      (byProcessOnly ? null : inputs[holder]),
  processLive: (holder, process) =>
      byProcess.containsKey((holder, process.pid)) ||
      !byProcessOnly &&
          (live.contains(holder) ||
              asleep.contains(holder) ||
              inputs.containsKey(holder)),
  live: (holder) =>
      live.contains(holder) ||
      asleep.contains(holder) ||
      inputs.containsKey(holder),
  asleep: (holder, process) => asleep.contains(holder),
  name: (holder) => names[holder] ?? holder.split(' ').last,
  rowId: (holder) => rows[holder],
  processRowId: (holder, process) =>
      processRows[(holder, process.pid)] ??
      (byProcessOnly ? null : rows[holder]),
  holderProcess: (holder) => switch (holderPids[holder]) {
    final pid? => TrackerProcess(pid: pid, startTime: 1),
    null => null,
  },
  finished: (holder, process) =>
      finished?.add(process == null ? holder : '$holder ${process.pid}'),
  raise: (holder, process) => raise?.call(holder),
  raisePatience: const Duration(milliseconds: 40),
  open: (rowId) => opened?.add(rowId),
  start: (start) => started?.add(start),
  missed: (line) => missed?.add(line),
  typingPatience: const Duration(milliseconds: 20),
  typingPause: const Duration(milliseconds: 2),
  waitRenewal: const Duration(milliseconds: 6),
);
