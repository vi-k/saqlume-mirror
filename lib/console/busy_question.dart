import '../l10n/app_localizations.dart';

/// What runs in the bottom terminals, a point per program: an agent running
/// two programs is two points.
List<({String agent, String program})> busyPairs(
  List<({String agent, List<String> programs})> busy,
) => [
  for (final (:agent, :programs) in busy)
    for (final program in programs) (agent: agent, program: program),
];

/// `format — flutter, docs — npm`: the pairs in the consoles' order.
String busyList(List<({String agent, String program})> pairs) =>
    pairs.map((pair) => '${pair.agent} — ${pair.program}').join(', ');

/// What the questions over running commands say: one command, or more.
/// Two messages rather than a plural on the count: Russian's «one» takes 21
/// and 31 as well, and Flutter's `=1` is that same «one».
String busyMessage(
  AppLocalizations words,
  List<({String agent, String program})> pairs,
) => pairs.length == 1
    ? words.quitBusyOne(busyList(pairs))
    : words.quitBusyMany(busyList(pairs));

/// The question Cmd-Q asks over running commands, in the owner's words, for
/// the host to show: `{title, message, cancel, quit}`; null when nothing
/// runs and nothing is [unsent], and the quit asks nothing. [unsent]: the
/// codex windows whose composer holds words codex did not hand over, by
/// name.
Map<String, String>? quitQuestion(
  AppLocalizations words,
  List<({String agent, String program})> pairs, {
  List<String> unsent = const [],
}) {
  if (pairs.isEmpty && unsent.isEmpty) return null;
  return {
    'title': words.quitBusyTitle,
    'message': [
      if (pairs.isNotEmpty) busyMessage(words, pairs),
      if (unsent.isNotEmpty) words.quitUnsent(unsent.join(', ')),
    ].join(' '),
    'cancel': words.quitBusyCancel,
    'quit': words.quitBusyQuit,
  };
}
