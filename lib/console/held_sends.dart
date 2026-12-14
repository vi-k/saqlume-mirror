import 'dart:async';

import 'package:flutter/foundation.dart';

/// How long the window holds what the owner sent from a Conversation
/// before it goes: «окно держит отправленный промпт, пикер и ответ
/// на предложения около 3 секунд, esc в это время возвращает назад» (the
/// owner's task 258, 2026-12-14). One number, no setting.
const heldSendDelay = Duration(seconds: 3);

/// What the owner sent from a Conversation, held [heldSendDelay] before it
/// goes, by the session's id (`AgentSession.id`): the window's one book,
/// for a held send outlives the field, the picker's card and the block of
/// offers it came from — they go with a change of session, and what was
/// sent goes at its time all the same (task 258, requirement 7).
final heldSends = HeldSends();

/// What [HeldSend] holds.
enum HeldKind {
  /// A prompt of History's own field.
  prompt,

  /// The answer to a picker.
  picker,

  /// A decision on an offer of «Waiting for a decision».
  offer,
}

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
    this.picker,
    this.offer,
  });

  final HeldKind kind;

  /// When it was sent: a prompt held stands on the page by it.
  final at = DateTime.now();

  final void Function() go;
  final void Function() back;

  /// A prompt's words and pictures, for the page.
  final String text;
  final List<String> images;

  /// The picker answered, by its id: its card, built again, stands quiet.
  final String? picker;

  /// The offer decided, by its key (`SessionOfferKey`).
  final Object? offer;
}

/// See [heldSends].
final class HeldSends extends ChangeNotifier {
  HeldSends({this.delay = heldSendDelay});

  final Duration delay;

  /// Each session's sends held, the first sent first, with their timers.
  final _held = <String, List<(HeldSend, Timer)>>{};

  /// Holds [send] of [session]: it goes [delay] from now, unless taken
  /// back first.
  void hold(String session, HeldSend send) {
    final held = _held.putIfAbsent(session, () => []);
    late final (HeldSend, Timer) entry;
    entry = (send, Timer(delay, () => _due(session, entry)));
    held.add(entry);
    notifyListeners();
  }

  /// [entry]'s time came: out of the book, then given. Told after the
  /// giving, the page sees the prompt sent where it saw it held, in one
  /// build.
  void _due(String session, (HeldSend, Timer) entry) {
    if (!_drop(session, entry)) return;
    try {
      entry.$1.go();
    } finally {
      notifyListeners();
    }
  }

  /// Takes [entry] out of [session]'s; false where it is not there.
  bool _drop(String session, (HeldSend, Timer) entry) {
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
    final entry = held.last;
    entry.$2.cancel();
    _drop(session, entry);
    try {
      entry.$1.back();
    } finally {
      notifyListeners();
    }
    return true;
  }

  /// Takes back every send held, the last of each session first: the
  /// window quits, and nothing goes after the owner asked it to (task 258,
  /// requirement 10). Prompts back into one field go in the order sent.
  void returnAll() {
    if (_held.isEmpty) return;
    final sessions = [..._held.keys];
    final backs = <void Function()>[];
    for (final session in sessions) {
      for (final (send, timer) in _held.remove(session)!.reversed) {
        timer.cancel();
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

  /// [session]'s sends held, the first sent first.
  List<HeldSend> of(String session) => [
    for (final (send, _) in _held[session] ?? const <(HeldSend, Timer)>[]) send,
  ];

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
    for (final held in _held.values) {
      for (final (_, timer) in held) {
        timer.cancel();
      }
    }
    _held.clear();
    notifyListeners();
  }
}
