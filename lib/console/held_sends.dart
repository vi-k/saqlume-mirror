import 'dart:async';

import 'package:clock/clock.dart' as time;
import 'package:flutter/foundation.dart';

import '../core/model/pending_picker.dart';

/// How long the window holds what the owner sent from a Conversation
/// before it goes: «окно держит отправленный промпт, пикер и ответ
/// на предложения около 3 секунд, esc в это время возвращает назад» (the
/// owner's task 258, 2026-12-14). Until the owner chooses another in
/// Settings: «сразу, через 1, 2, 3 сек» (task 317, `WindowLayout.sendDelay`).
const heldSendDelay = Duration(seconds: 3);

/// What the owner sent from a Conversation, held [HeldSends.delay] before
/// it goes, by the session's id (`AgentSession.id`): the window's one book,
/// for a held send outlives the field, the picker's card and the block of
/// offers it came from — they go with a change of session, and what was
/// sent goes at its time all the same (task 258, requirement 7).
final heldSends = HeldSends();

/// The place of a press of the owner's among all the window's, each greater
/// than the ones before it: what is sent a session coming up goes in the
/// order it was pressed, though a prompt is held [HeldSends.delay] first
/// (task 572). A count and no moment: two presses may share one.
int pressTurn() => ++_pressTurns;
var _pressTurns = 0;

/// What [HeldSend] holds.
enum HeldKind {
  /// A prompt of History's own field.
  prompt,

  /// The answer to a picker.
  picker,

  /// A decision on an offer of «Waiting for a decision».
  offer,
}

/// A send still in the book counts down or waits out a compaction.
enum HeldState { counting, waiting }

/// One send held: [go] gives it to whom it is for once its time comes,
/// [back] puts it back where it was sent from, as before the press. Each
/// is called once at most, and never both.
final class HeldSend {
  HeldSend({
    required this.kind,
    required this.go,
    required this.back,
    this.text = '',
    this.images = const [],
    this.drawing = false,
    this.picker,
    this.questions = const [],
    this.answers = const [],
    this.said = '',
    this.offer,
    this.busy,
    this.untyped,
  });

  final HeldKind kind;

  /// The moment of the press, the deadline and one third of the delay
  /// chosen then. Later changes to the setting leave all three alone.
  late final DateTime at;
  late final DateTime due;
  late final Duration step;

  /// Its place among the owner's presses ([pressTurn]).
  final turn = pressTurn();

  /// The digit while counting down. A frame may arrive just before the
  /// timer fires, or the clock may have moved back since the press.
  int digit(DateTime now) {
    if (step == Duration.zero) return 1;
    return (due.difference(now).inMicroseconds / step.inMicroseconds)
        .ceil()
        .clamp(1, 3);
  }

  final void Function() go;
  final void Function() back;

  /// A prompt's words and pictures, for the page; the pictures until
  /// [HeldSends.drawn] gives others.
  final String text;
  List<String> images;

  /// Whether the frames of its remarks are still being drawn on its
  /// pictures: it goes once they are ([HeldSends.drawn]), what was sent
  /// after it behind it (task 647).
  bool drawing;

  /// The picker answered, and what the page shows until the transcript
  /// brings it. A null answer leaves its question unanswered.
  final String? picker;
  final List<PickerQuestion> questions;
  final List<String?> answers;

  /// The decision on the page, in the language of the press.
  final String said;

  /// The offer decided, by its key (`SessionOfferKey`).
  final Object? offer;

  /// Whether whom it goes to still types another prompt, which this one
  /// would be refused beside (`ConsoleSession.typingWaits`) or joined to
  /// under one Return (codex's composer): prompts out of a compaction go
  /// one by one ([HeldSends.compacting]). None: never busy.
  final bool Function()? busy;

  /// Whether whom it was given to may still give it back: it types it, or
  /// keeps it for a question ([HeldSends.onTheWay]). None: never.
  final bool Function()? untyped;
}

/// A prompt [HeldSends] gave at its time: when, by the window's clock.
typedef GoneSend = ({HeldSend send, DateTime at});

/// See [heldSends].
final class HeldSends extends ChangeNotifier {
  HeldSends({this.delay = heldSendDelay, DateTime Function()? clock})
    : clock = clock ?? (() => time.clock.now());

  /// How long a send is held; [Duration.zero] gives it at once, unheld,
  /// but for a prompt in its session's compaction, which waits for it to
  /// end all the same (task 317, requirement 4). A change holds the sends
  /// after it: one held already goes at its time.
  Duration delay;

  final DateTime Function() clock;

  /// The sessions in the owner's compaction (`AgentSession.compactingSince`),
  /// as the window's last snapshot says: their agents drop what is typed
  /// meanwhile (the owner's task 318).
  var _compacting = const <String>{};

  /// The prompts whose time came in their session's compaction, the first
  /// sent first: they stay in the book until it ends ([compacting]).
  final _waiting = <HeldSend>{};

  /// The prompts whose time came while their pictures, or those of one sent
  /// before, were being drawn ([HeldSend.drawing]).
  final _late = <HeldSend>{};

  /// The pictures of [send] are drawn, [images]: it goes if its time came,
  /// and those behind it.
  void drawn(HeldSend send, List<String> images) {
    send
      ..images = images
      ..drawing = false;
    final session = _sessionOf(send);
    if (session == null) return;
    _goLate(session);
    notifyListeners();
  }

  /// Takes [send] back, whatever row holds it now: its pictures could not
  /// be drawn. False where it is held no more.
  bool giveBack(HeldSend send) => switch (_sessionOf(send)) {
    final session? => undo(session, send),
    null => false,
  };

  String? _sessionOf(HeldSend send) =>
      _held.entries.where((held) => held.value.contains(send)).firstOrNull?.key;

  /// Gives the sends of [session] whose time came and that wait for no
  /// picture now.
  void _goLate(String session) {
    for (final send in [...?_held[session]].where(_late.contains).toList()) {
      if (_waitsForPictures(session, send)) return;
      _late.remove(send);
      _due(session, send);
    }
  }

  /// Whether the pictures of [send], or of a prompt of [session] sent
  /// before it, are still being drawn.
  bool _waitsForPictures(String session, HeldSend send) {
    for (final held in _held[session] ?? const <HeldSend>[]) {
      if (held.drawing) return true;
      if (identical(held, send)) return false;
    }
    return false;
  }

  /// The prompts given, by session, the first first, for [goneKept]: one
  /// typed in a compaction the window had not heard of yet the agent
  /// dropped, and it goes again ([goneWithin]).
  final _gone = <String, List<GoneSend>>{};

  /// How long [_gone] keeps a prompt given.
  static const goneKept = Duration(minutes: 10);

  /// How often a prompt out of a compaction asks whether the one before it
  /// is typed ([HeldSend.busy]).
  static const pace = Duration(milliseconds: 200);

  /// The prompts given again after a compaction dropped them ([again]), by
  /// session, the first first, each after [_waiting]'s of its session.
  final _again = <String, List<HeldSend>>{};

  /// The wakes of [_paceOut], by session.
  final _pacing = <String, Timer>{};

  /// The last prompt [_paceOut] gave of each session, while it may still
  /// be typed.
  final _lastOut = <String, HeldSend>{};

  /// Says which sessions are in the owner's compaction now. The prompts of
  /// one whose compaction ended go in the order sent, one by one: each
  /// after the one before it is typed ([HeldSend.busy]); Claude Code's
  /// console refuses a prompt while another waits to be typed, and codex
  /// sends two pasted under one Return (the review of task 318, round 1,
  /// finding 1).
  void compacting(Set<String> sessions) {
    final ended = _compacting.difference(sessions);
    _compacting = Set.unmodifiable(sessions);
    for (final session in ended) {
      _paceOut(session);
    }
  }

  /// Whether the window's last snapshot says [session] is in the owner's
  /// compaction ([compacting]): a prompt its console kept for a question
  /// waits for it to end too (codex review of task 411, round 1, finding 1).
  ///
  /// [session] may be the row a session unloaded stood as when it was given
  /// the prompt: asked of the row it goes on as ([rename]; task 572).
  bool compactingNow(String session) => _compacting.contains(_now(session));

  /// Whether a prompt of [session] pressed before [turn], or any with none,
  /// is still held: what was pressed after it, and is held by nobody, waits
  /// for it to go or be taken back first (task 572). [session] as in
  /// [compactingNow], and as itself too: unloaded and coming up once more,
  /// it stands as the same row while [rename] still leads to the process it
  /// went on as the time before (the review of task 572, round 2, finding
  /// 3).
  bool heldBefore(String session, [int? turn]) => {session, _now(session)}.any(
    (row) =>
        _held[row]?.any(
          (send) =>
              send.kind == HeldKind.prompt &&
              (turn == null || send.turn < turn),
        ) ??
        false,
  );

  /// The row [session] goes on as now ([rename]).
  String _now(String session) {
    var now = session;
    while (_goesBy.containsKey(now)) {
      now = _goesBy[now]!;
    }
    return now;
  }

  /// The row each one renamed goes on as ([rename]).
  final _goesBy = <String, String>{};

  /// Gives [sends], which a compaction of [session] dropped, again, after
  /// what of [session] waits for it, one by one as [compacting] does.
  void again(String session, List<HeldSend> sends) {
    if (sends.isEmpty) return;
    (_again[session] ??= []).addAll(sends);
    _paceOut(session);
  }

  /// Gives the next prompt of [session] out of its compaction while whom
  /// it goes to is not busy, and wakes in [pace] while it is. After the
  /// last it wakes till that one is typed: a prompt due meanwhile goes
  /// after it, not beside it ([_due]; the review of task 318, round 3,
  /// finding 3).
  void _paceOut(String session) {
    _pacing.remove(session)?.cancel();
    while (!_compacting.contains(session)) {
      final HeldSend? entry = _held[session]
          ?.where(_waiting.contains)
          .firstOrNull;
      final again = _again[session];
      final next = entry ?? again?.firstOrNull;
      if (next == null) {
        _again.remove(session);
        if (_lastOut[session]?.busy?.call() ?? false) {
          _pacing[session] = Timer(pace, () => _paceOut(session));
        } else {
          _lastOut.remove(session);
        }
        return;
      }
      if (next.busy?.call() ?? false) {
        _pacing[session] = Timer(pace, () => _paceOut(session));
        return;
      }
      _lastOut[session] = next;
      if (entry != null) {
        _due(session, entry);
      } else {
        again!.removeAt(0);
        _given(session, next);
        _go(session, next);
        notifyListeners();
      }
    }
  }

  /// Whether a prompt of [session] waits for its compaction to end.
  bool waits(String session) => _held[session]?.any(_waiting.contains) ?? false;

  /// The prompts of [session] given from [from] to [to], both counted,
  /// the first first; forgotten, each is found once.
  List<GoneSend> goneWithin(String session, DateTime from, DateTime to) {
    _forgetOld();
    final gone = _gone[session];
    if (gone == null) return const [];
    final found = [
      for (final each in gone)
        if (!each.at.isBefore(from) && !each.at.isAfter(to)) each,
    ];
    gone.removeWhere(found.contains);
    if (gone.isEmpty) _gone.remove(session);
    return found;
  }

  /// Keeps [send], given now, among [_gone].
  void _given(String session, HeldSend send) {
    _forgetOld();
    (_gone[session] ??= []).add((send: send, at: clock()));
  }

  /// Lets go of the prompts given longer than [goneKept] ago.
  void _forgetOld() {
    final floor = clock().subtract(goneKept);
    for (final list in _gone.values) {
      list.removeWhere((each) => each.at.isBefore(floor));
    }
    _gone.removeWhere((_, list) => list.isEmpty);
  }

  /// Each session's sends held, the first sent first.
  final _held = <String, List<HeldSend>>{};
  final _timers = <HeldSend, Timer>{};

  /// The state of [send] while held, null once given or taken back.
  HeldState? stateOf(HeldSend send) {
    if (_waiting.contains(send)) return HeldState.waiting;
    return _timers.containsKey(send) || _late.contains(send)
        ? HeldState.counting
        : null;
  }

  /// Holds [send] of [session]: it goes [delay] from now, unless taken
  /// back first; with no [delay], now.
  void hold(String session, HeldSend send) {
    send.at = clock();
    send.due = send.at.add(delay);
    send.step = delay ~/ 3;
    (_held[session] ??= []).add(send);
    if (delay <= Duration.zero) {
      _due(session, send);
    } else {
      _timers[send] = Timer(delay, () => _due(session, send));
      notifyListeners();
    }
  }

  /// [send]'s time came: out of the book, then given. Told after the
  /// giving, the page sees the prompt sent where it saw it held, in one
  /// build.
  void _due(String session, HeldSend send) {
    _timers.remove(send);
    if (send.kind == HeldKind.prompt && _waitsForPictures(session, send)) {
      if (_late.add(send)) notifyListeners();
      return;
    }
    if (send.kind == HeldKind.prompt && _compacting.contains(session)) {
      if (_waiting.add(send)) notifyListeners();
      return;
    }
    // While the prompts out of a compaction still go one by one, one due
    // now goes after them, not beside the one typed (the review of task
    // 318, round 2, finding 1).
    if (send.kind == HeldKind.prompt &&
        !_waiting.contains(send) &&
        _pacing.containsKey(session)) {
      _waiting.add(send);
      notifyListeners();
      return;
    }
    if (!_drop(session, send)) return;
    try {
      if (send.kind == HeldKind.prompt) _given(session, send);
      if (send.kind == HeldKind.picker && send.due.isAfter(send.at)) {
        _forgetPickers();
        (_pickers[session] ??= []).add(send);
      }
      _go(session, send);
    } finally {
      notifyListeners();
    }
  }

  /// The prompts given and not typed yet ([HeldSend.untyped]), by session,
  /// and the wakes that ask of them again.
  final _untyped = <String, List<HeldSend>>{};
  final _asking = <String, Timer>{};

  /// Gives [send], and keeps it among [_untyped] while it is.
  void _go(String session, HeldSend send) {
    send.go();
    if (send.kind != HeldKind.prompt) return;
    if (!(send.untyped?.call() ?? false)) return;
    (_untyped[session] ??= []).add(send);
    _askAgain(session);
  }

  /// Asks of [session]'s [_untyped] every [pace] while it has any.
  void _askAgain(String session) {
    _asking[session]?.cancel();
    _asking[session] = Timer(pace, () {
      _asking.remove(session);
      final left = _untyped[session];
      if (left == null) return;
      final before = left.length;
      left.removeWhere((send) => !(send.untyped?.call() ?? false));
      final changed = left.length != before;
      if (left.isEmpty) {
        _untyped.remove(session);
      } else {
        _askAgain(session);
      }
      if (changed) notifyListeners();
    });
  }

  /// The prompts sent from [session]'s Conversation that its agent has not
  /// got yet, and that may come back into the field: counting down, waiting
  /// for a compaction, or given to the console and not typed (task 495).
  Iterable<HeldSend> onTheWay(String session) => [
    ...?_held[session]?.where((send) => send.kind == HeldKind.prompt),
    ...?_again[session],
    ...?_untyped[session],
  ];

  void _forgetUntyped() {
    for (final wake in _asking.values) {
      wake.cancel();
    }
    _asking.clear();
    _untyped.clear();
  }

  /// Takes [entry] out of [session]'s; false where it is not there.
  bool _drop(String session, HeldSend entry) {
    _waiting.remove(entry);
    _late.remove(entry);
    final held = _held[session];
    if (held == null || !held.remove(entry)) return false;
    if (held.isEmpty) _held.remove(session);
    return true;
  }

  /// Takes back the last send of [session] still held: it never goes, it
  /// is put back. False with none held.
  bool undoLast(String session) {
    final held = _held[session];
    if (held == null || held.isEmpty) return false;
    return undo(session, held.last);
  }

  /// Takes back [send] of [session], as [undoLast] the last; false where it
  /// is held no more.
  bool undo(String session, HeldSend send) {
    if (!_drop(session, send)) return false;
    _timers.remove(send)?.cancel();
    try {
      send.back();
      // What was sent after it waits for its pictures no more.
      _goLate(session);
    } finally {
      notifyListeners();
    }
    return true;
  }

  /// The sends held for [from] held for [to] from now on, each still due
  /// at its time, after [to]'s own: a launch's row became the helper's row
  /// of it, and Esc there takes them back (task 384).
  void rename(String from, String to) {
    if (from == to) return;
    // Never round: a row that comes back is itself again.
    _goesBy.remove(to);
    _goesBy[from] = to;
    if (_untyped.remove(from) case final untyped?) {
      _asking.remove(from)?.cancel();
      (_untyped[to] ??= []).addAll(untyped);
      _askAgain(to);
    }
    final held = _held.remove(from);
    if (held == null) return;
    (_held[to] ??= []).addAll(held);
    final now = clock();
    for (final send in held) {
      if (_timers.remove(send) case final timer?) {
        timer.cancel();
        final left = send.due.difference(now);
        _timers[send] = Timer(
          left.isNegative ? Duration.zero : left,
          () => _due(to, send),
        );
      }
    }
    notifyListeners();
  }

  /// Returns everything still held for [session]. Each prompt goes in
  /// front of the field's words, so the last goes back first (task 330).
  bool undoAll(String session) {
    if (!holds(session)) return false;
    _return([session]);
    return true;
  }

  /// Takes back every send held, the last of each session first: the
  /// window quits, and nothing goes after the owner asked it to (task 258,
  /// requirement 10). Prompts back into one field go in the order sent.
  void returnAll() {
    _forgetUntyped();
    // What a compaction dropped goes no more either.
    _again.clear();
    _lastOut.clear();
    for (final wake in _pacing.values) {
      wake.cancel();
    }
    _pacing.clear();
    if (_held.isEmpty) return;
    _return([..._held.keys]);
  }

  void _return(List<String> sessions) {
    final backs = <void Function()>[];
    for (final session in sessions) {
      for (final send in _held.remove(session)!.reversed) {
        _timers.remove(send)?.cancel();
        _waiting.remove(send);
        _late.remove(send);
        backs.add(send.back);
      }
    }
    try {
      for (final back in backs) {
        back();
      }
    } finally {
      notifyListeners();
    }
  }

  /// Answers that stood on the page while held stay there until the
  /// transcript catches up, even across a change of session (task 330).
  static const pickerKept = Duration(minutes: 1);
  final _pickers = <String, List<HeldSend>>{};

  void _forgetPickers() {
    if (_pickers.isEmpty) return;
    final floor = clock().subtract(pickerKept);
    for (final sends in _pickers.values) {
      sends.removeWhere((send) => !send.due.isAfter(floor));
    }
    _pickers.removeWhere((_, sends) => sends.isEmpty);
  }

  /// The sent answers still ahead of the transcript.
  Iterable<HeldSend> sentPickers(String session) {
    _forgetPickers();
    return _pickers[session] ?? const [];
  }

  /// The transcript brought an answered question of [session] at [at].
  void confirmPickers(String session, DateTime at) {
    _pickers[session]?.removeWhere((send) => at.isAfter(send.at));
  }

  /// The helper did not take the answers. Their card or the terminal's
  /// answer replaces them.
  void pickerFailed(String session, String picker) {
    final sends = _pickers[session];
    if (sends == null) return;
    sends.removeWhere((send) => send.picker == picker);
    if (sends.isEmpty) _pickers.remove(session);
    notifyListeners();
  }

  /// [session]'s sends held, the first sent first.
  List<HeldSend> of(String session) => [...?_held[session]];

  /// Whether anything of [session]'s is held.
  bool holds(String session) => _held[session]?.isNotEmpty ?? false;

  /// The held answer to the picker [picker] of [session], if any.
  HeldSend? pickerOf(String session, String picker) {
    for (final send in of(session)) {
      if (send.kind == HeldKind.picker && send.picker == picker) return send;
    }
    return null;
  }

  /// The held decision on the offer [offer] of [session], if any.
  HeldSend? offerOf(String session, Object offer) {
    for (final send in of(session)) {
      if (send.kind == HeldKind.offer && send.offer == offer) return send;
    }
    return null;
  }

  /// Everything held, as if nothing was sent: for a case that writes to
  /// the window's book.
  @visibleForTesting
  void forget() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _forgetUntyped();
    _held.clear();
    _pickers.clear();
    _waiting.clear();
    _late.clear();
    _gone.clear();
    _again.clear();
    _lastOut.clear();
    for (final wake in _pacing.values) {
      wake.cancel();
    }
    _pacing.clear();
    _goesBy.clear();
    _compacting = const {};
    notifyListeners();
  }
}
