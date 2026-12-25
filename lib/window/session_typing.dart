import 'dart:async';

import '../tracker/tracker_sessions.dart';
import 'sleeper_waker.dart' show SleeperWake;

/// The session [free] gives once its console takes words, asked again every
/// [pause]; null when it did not within [patience], when [free] gives none
/// any more — the session gone, at work or with the owner — or when the
/// console [held] for it cannot come.
Future<TrackerSessionInput?> sessionPrompt(
  TrackerSessionInput? Function() free, {
  required SleeperWake? held,
  required Duration patience,
  required Duration pause,
}) async {
  var waited = Duration.zero;
  while (true) {
    final input = free();
    if (input == null || input.ready) return input;
    if (held?.failure != null || waited >= patience) return null;
    await Future<void>.delayed(pause);
    waited += pause;
  }
}

/// Types [text] into [input]; whether it went with Enter, known once it did
/// or was dropped.
Future<bool> typedInto(TrackerSessionInput input, String text) {
  final went = Completer<bool>();
  void over(bool sent) {
    if (!went.isCompleted) went.complete(sent);
  }

  final took = input.send(
    text,
    onDropped: () => over(false),
    onSent: () => over(true),
  );
  if (!took) {
    over(false);
  } else if (!input.typing) {
    // An input that types at once calls neither.
    over(true);
  }
  return went.future;
}
