import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/model/settings.dart';
import '../../core/model/window_values.dart';
import 'screen_capture.dart';

/// Who asks for a picture of the screen, as the helper names it: a session
/// the owner made Saqlume's, or a program in no session at all. The helper
/// refuses a foreign session before the window hears of it.
sealed class CaptureCaller {
  const CaptureCaller();

  /// Reads the `caller` of the window call `capture`. A helper of a build
  /// before own sessions sends none, and it had checked nobody: the caller
  /// is then a program outside every session, as such a helper treated all.
  factory CaptureCaller.fromCall(Object? caller) => switch (caller) {
    null || {'standing': 'outside'} => const CaptureOutsider(),
    {'standing': 'own', 'session': {'id': final String id}} &&
        final Map<String, Object?> map =>
      CaptureSession.fromWire(id, map['session']! as Map<String, Object?>),
    final other => throw FormatException('a capture by $other'),
  };

  /// What the owner's answer is kept under while it is awaited: one ask per
  /// caller, however many times it repeats itself.
  String get key;
}

final class CaptureSession extends CaptureCaller {
  const CaptureSession({required this.id, this.name, this.cwd, this.vendor});

  factory CaptureSession.fromWire(String id, Map<String, Object?> session) =>
      CaptureSession(
        id: id,
        name: session['name'] is String ? session['name']! as String : null,
        cwd: session['cwd'] is String ? session['cwd']! as String : null,
        vendor: session['vendor'] is String
            ? session['vendor']! as String
            : null,
      );

  /// `AgentSession.id`, as the snapshot carries it.
  final String id;
  final String? name;

  /// `~/…`, as the snapshot writes folders.
  final String? cwd;
  final String? vendor;

  @override
  String get key => 'session:$id';
}

final class CaptureOutsider extends CaptureCaller {
  const CaptureOutsider();

  @override
  String get key => 'outside';
}

/// What became of an ask: the owner allowed it, refused it, or said nothing
/// for the whole of [CaptureBook.wait].
enum CaptureAnswer { allowed, denied, unanswered }

/// One picture waiting for the owner's word, or one the owner is told
/// cannot be taken ([recordingMissing]).
final class CaptureAsk {
  const CaptureAsk({
    required this.caller,
    required this.subject,
    required this.askedAt,
    this.recordingMissing = false,
  });

  final CaptureCaller caller;

  /// The screen, or the window found for the call: what the plaque names.
  final CaptureSubject subject;
  final DateTime askedAt;

  /// Saqlume has no right to record the screen: the plaque says so and leads
  /// to System Settings, and nobody waits for its answer.
  final bool recordingMissing;

  String get key => caller.key;
}

/// The pictures agents asked for under «ask», waiting for the owner.
///
/// Unlike a run, a capture is waited for: the agent wants the picture, not a
/// run id to ask about later, and the helper gives this call [wait] and
/// a little more. An ask the owner has not answered in [wait] ends as
/// [CaptureAnswer.unanswered], the plaque goes, and the agent hears
/// `awaiting_owner`; its next call asks again.
///
/// An answer covers one picture: an allowed ask is gone once answered, and
/// the next call from the same caller waits again — unless the owner allowed
/// the session itself ([settle] `forSession`): its pictures are then taken
/// unasked until it ends or the setting turns to «always deny». A caller that asks again
/// for the same picture while its ask waits is the same ask — one plaque, one
/// answer for both. One that asks for another picture ends the earlier ask
/// unanswered and waits itself: the owner allows what the plaque names.
/// Nothing here is kept on disk; a restart forgets what waited, and the
/// helper's call has ended by then, and forgets the sessions allowed.
final class CaptureBook extends ChangeNotifier {
  CaptureBook({DateTime Function()? now, this._values = WindowValues.defaults})
    : _now = now ?? DateTime.now;

  /// The window's numbers in force, asked each time.
  final WindowValues Function() _values;

  /// How long the owner is waited for. The helper waits for the
  /// window five seconds longer, so «not yet» reaches the agent rather than a timeout.
  Duration get wait => _values().time(WindowNumber.pictureWait);

  final DateTime Function() _now;

  /// In the order asked: a map keeps its keys in the order they came.
  final Map<String, _Waiting> _waiting = {};

  /// `CaptureSession.id`s the owner allowed for as long as they live.
  final Set<String> _allowedSessions = {};

  /// The asks waiting for the owner, oldest first.
  List<CaptureAsk> get pending => [
    for (final waiting in _waiting.values) waiting.ask,
  ];

  Future<CaptureAnswer> ask(CaptureCaller caller, CaptureSubject subject) {
    if (caller case CaptureSession(:final id)
        when _allowedSessions.contains(id)) {
      return Future.value(CaptureAnswer.allowed);
    }
    return _place(
      CaptureAsk(caller: caller, subject: subject, askedAt: _now().toUtc()),
    );
  }

  /// Puts on the plaque that [caller]'s picture cannot be taken: Saqlume has
  /// no right to record the screen. The agent has heard so already; the owner
  /// reads it here, for as long as an ask would wait, and the plaque leads to
  /// System Settings. A session allowed is told too: the right is the
  /// system's, not the owner's word.
  void tellRecordingMissing(CaptureCaller caller, CaptureSubject subject) {
    unawaited(
      _place(
        CaptureAsk(
          caller: caller,
          subject: subject,
          askedAt: _now().toUtc(),
          recordingMissing: true,
        ),
      ),
    );
  }

  /// One ask per caller: the same one again is the one waiting, another ends
  /// it unanswered and waits itself.
  Future<CaptureAnswer> _place(CaptureAsk ask) {
    final known = _waiting[ask.key];
    if (known != null) {
      if (known.ask.recordingMissing == ask.recordingMissing &&
          _samePicture(known.ask.subject, ask.subject)) {
        return known.answer.future;
      }
      _end(ask.key, CaptureAnswer.unanswered);
    }
    final waiting = _Waiting(ask);
    waiting.deadline = Timer(
      wait,
      () => _end(ask.key, CaptureAnswer.unanswered),
    );
    _waiting[ask.key] = waiting;
    notifyListeners();
    return waiting.answer.future;
  }

  /// The owner's answer to the ask kept under [key]; one that has ended is
  /// answered by nobody. Allowed [forSession], it also covers the asking
  /// session's next pictures; a program outside sessions has none to cover.
  void settle(String key, {required bool allow, bool forSession = false}) {
    if (allow && forSession) {
      // A plaque saying the right is missing allowed nothing.
      if (_waiting[key]?.ask case CaptureAsk(
        recordingMissing: false,
        caller: CaptureSession(:final id),
      )) {
        _allowedSessions.add(id);
      }
    }
    _end(key, allow ? CaptureAnswer.allowed : CaptureAnswer.denied);
  }

  /// The owner's setting, as the snapshot carries it: under «always allow»
  /// or «always deny» every ask still waiting is decided by it, as the runs
  /// are ([RunBook.followPolicy]). «Always deny» also takes back the sessions
  /// allowed: back at «ask», they are asked again.
  void followPolicy(AgentRunPolicy policy) {
    if (policy == AgentRunPolicy.deny) _allowedSessions.clear();
    final answer = switch (policy) {
      AgentRunPolicy.ask => null,
      AgentRunPolicy.allow => CaptureAnswer.allowed,
      AgentRunPolicy.deny => CaptureAnswer.denied,
    };
    if (answer == null) return;
    for (final key in [..._waiting.keys]) {
      _end(key, answer);
    }
  }

  /// Ends the asks of the sessions no longer in [liveSessionIds]: the plaque
  /// would ask about a session that has gone. A session allowed is let go
  /// with it.
  void sessionsLeft(Set<String> liveSessionIds) {
    _allowedSessions.retainWhere(liveSessionIds.contains);
    for (final waiting in [..._waiting.values]) {
      if (waiting.ask.caller case CaptureSession(:final id)
          when !liveSessionIds.contains(id)) {
        _end(waiting.ask.key, CaptureAnswer.unanswered);
      }
    }
  }

  /// The screen again, or the same window, whatever its title says now.
  static bool _samePicture(CaptureSubject asked, CaptureSubject again) =>
      switch ((asked, again)) {
        (ScreenSubject(), ScreenSubject()) => true,
        (WindowSubject(id: final was), WindowSubject(id: final now)) =>
          was == now,
        (
          SoughtWindow(app: final app, title: final title),
          SoughtWindow(app: final appNow, title: final titleNow),
        ) =>
          app == appNow && title == titleNow,
        _ => false,
      };

  void _end(String key, CaptureAnswer answer) {
    final waiting = _waiting.remove(key);
    if (waiting == null) return;
    waiting.deadline?.cancel();
    waiting.answer.complete(answer);
    notifyListeners();
  }

  @override
  void dispose() {
    for (final waiting in _waiting.values) {
      waiting.deadline?.cancel();
      waiting.answer.complete(CaptureAnswer.unanswered);
    }
    _waiting.clear();
    super.dispose();
  }
}

final class _Waiting {
  _Waiting(this.ask);

  final CaptureAsk ask;
  final answer = Completer<CaptureAnswer>();
  Timer? deadline;
}
