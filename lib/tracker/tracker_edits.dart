import 'dart:convert';
import 'dart:math' as math;

import '../app/formatting.dart' show formatDuration;
import '../console/session_words.dart' show recommendedSign;
import '../l10n/app_localizations.dart';
import '../markdown/md_text.dart' show mdColumns;
import 'tracker_model.dart';
import 'tracker_offers.dart' show trackerOfferPressGap;
import 'tracker_page.dart' show TrackerRequestLine, TrackerRequestLineFate;
import 'tracker_routine_words.dart' show routineOnlyAwayWords, routineRuleWords;

/// One value an edit changes: the task's before and the edit's, none for
/// no value.
typedef TrackerEditChange = ({String? was, String? now});

/// The settings an edit may change, in the order its note says them: every
/// key of the helper's (`RoutineEdits.keys`), or an edit of one has no card.
const trackerEditKeys = [
  'rule',
  'zone',
  'runner',
  'command',
  'agent',
  'login',
  'model',
  'limit',
  'when',
  'on_return',
  'place',
];

/// A session's edit of a periodic task as its note in the feed says it
/// (task 334): `edit <N> by <session>: <reason>`, then `session:`,
/// `recommend:`, `verdict:`, `base:`, `title:`, a `set <key>:` line for
/// each setting it changes, `script:` and `text:` with the line diff of
/// the text, as a session's edit of a request writes it. Values are JSON
/// strings or `null`, with ` → ` between.
final class TrackerRoutineEdit {
  const TrackerRoutineEdit({
    required this.number,
    required this.by,
    required this.reason,
    required this.base,
    this.session,
    this.recommend,
    this.recommendReason,
    this.verdict,
    this.title,
    this.settings = const {},
    this.script,
    this.text,
  });

  final int number;
  final String by;

  /// `claude <id>`: the session the owner's decision is told.
  final String? session;
  final String reason;
  final TrackerEditDecision? recommend;
  final String? recommendReason;
  final String? verdict;

  /// The print of the task it was written over.
  final String base;
  final TrackerEditChange? title;

  /// By header key, in [trackerEditKeys]' order.
  final Map<String, TrackerEditChange> settings;

  /// The file in the task's folder that holds the script it proposes.
  final String? script;

  /// The lines of the task's text before and after, none when the text
  /// stays.
  final List<TrackerRequestLine>? text;

  /// Whether it changes what a run executes, or where (task 522): only the
  /// owner's Allow in the task's tab accepts it (the owner's answer to
  /// question 1 of task 334). The helper asks the same of an edit
  /// (`RoutineEdit.touchesCommand`), and refuses one sent without the Allow.
  bool get touchesCommand =>
      settings.containsKey('runner') ||
      settings.containsKey('command') ||
      settings.containsKey('place') ||
      script != null;
}

final _editHead = RegExp(r'^edit ([1-9][0-9]{0,8}) by (.+?): (.*)$');

/// The edit note [text] makes; none for any other entry's words.
TrackerRoutineEdit? trackerRoutineEditOf(String text) {
  final lines = text.replaceAll('\r', '').split('\n');
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  if (lines.isEmpty) return null;
  final head = _editHead.firstMatch(lines.first);
  if (head == null) return null;
  var at = 1;
  String? take(String prefix) {
    if (at >= lines.length || !lines[at].startsWith(prefix)) return null;
    return lines[at++].substring(prefix.length).trim();
  }

  final session = take('session: ');
  TrackerEditDecision? recommend;
  String? recommendReason;
  if (take('recommend: ') case final said?) {
    final colon = said.indexOf(':');
    recommend = TrackerEditDecision.fromWire(
      (colon < 0 ? said : said.substring(0, colon)).trim(),
    );
    final reason = colon < 0 ? '' : said.substring(colon + 1).trim();
    if (recommend != null && reason.isNotEmpty) recommendReason = reason;
  }
  final verdict = take('verdict: ');
  final base = take('base: ');
  if (base == null || base.isEmpty) return null;
  TrackerEditChange? title;
  if (take('title: ') case final said?) {
    title = trackerEditChangeOf(said);
    if (title == null) return null;
  }
  final settings = <String, TrackerEditChange>{};
  while (at < lines.length && lines[at].startsWith('set ')) {
    final rest = lines[at].substring(4);
    final colon = rest.indexOf(': ');
    if (colon < 0) return null;
    final key = rest.substring(0, colon);
    final change = trackerEditChangeOf(rest.substring(colon + 2));
    if (!trackerEditKeys.contains(key) || change == null) return null;
    settings[key] = change;
    at++;
  }
  final script = take('script: ');
  List<TrackerRequestLine>? body;
  if (at < lines.length && lines[at] == 'text:') {
    at++;
    String after(String line) => line.length > 2 ? line.substring(2) : '';
    body = [];
    for (; at < lines.length; at++) {
      final line = lines[at];
      if (line.isEmpty) {
        body.add((fate: TrackerRequestLineFate.kept, text: ''));
      } else if (line == '-' || line.startsWith('- ')) {
        body.add((fate: TrackerRequestLineFate.gone, text: after(line)));
      } else if (line == '+' || line.startsWith('+ ')) {
        body.add((fate: TrackerRequestLineFate.came, text: after(line)));
      } else if (line.startsWith('  ')) {
        body.add((fate: TrackerRequestLineFate.kept, text: after(line)));
      } else {
        return null;
      }
    }
  }
  if (at < lines.length) return null;
  return TrackerRoutineEdit(
    number: int.parse(head[1]!),
    by: head[2]!,
    reason: head[3]!,
    session: session == null || session.isEmpty ? null : session,
    recommend: recommend,
    recommendReason: recommendReason,
    verdict: verdict == null || verdict.isEmpty ? null : verdict,
    base: base,
    title: title,
    settings: Map.unmodifiable({
      for (final key in trackerEditKeys) key: ?settings[key],
    }),
    script: script == null || script.isEmpty ? null : script,
    text: body == null ? null : List.unmodifiable(body),
  );
}

/// The change [said] writes: two JSON strings or `null`, ` → ` between;
/// none for anything else. A JSON string ends at its first unescaped
/// quote, so an arrow inside a command reads back whole.
TrackerEditChange? trackerEditChangeOf(String said) {
  final first = _jsonValue(said, 0);
  if (first == null) return null;
  const arrow = ' → ';
  if (!said.startsWith(arrow, first.end)) return null;
  final second = _jsonValue(said, first.end + arrow.length);
  if (second == null || second.end != said.length) return null;
  return (was: first.value, now: second.value);
}

({String? value, int end})? _jsonValue(String text, int start) {
  if (text.startsWith('null', start)) return (value: null, end: start + 4);
  if (start >= text.length || text[start] != '"') return null;
  var escaped = false;
  for (var i = start + 1; i < text.length; i++) {
    final char = text[i];
    if (escaped) {
      escaped = false;
    } else if (char == r'\') {
      escaped = true;
    } else if (char == '"') {
      try {
        final value = jsonDecode(text.substring(start, i + 1));
        return value is String ? (value: value, end: i + 1) : null;
      } on FormatException {
        return null;
      }
    }
  }
  return null;
}

/// How an edit ended, as its note in the feed says it: its state, and for
/// a session's decision on the owner's words, the session and the quote.
typedef TrackerEditEnd = ({
  int edit,
  TrackerOfferState state,
  String? by,
  String? quote,
});

final _editEnd = RegExp(
  r'^edit ([1-9][0-9]{0,8}) (?:decided by the owner: (accepted|rejected)'
  r"|decided by (.+?) on the owner's word: (accepted|rejected)"
  r'|replaced by edit [1-9][0-9]{0,8}|lapsed: closed)$',
);

/// The end note [text] makes; none for any other entry's words.
TrackerEditEnd? trackerEditEndOf(String text) {
  final lines = text.replaceAll('\r', '').trim().split('\n');
  final head = _editEnd.firstMatch(lines.first);
  if (head == null) return null;
  final word = head[2] ?? head[4];
  final state = switch (word) {
    'accepted' => TrackerOfferState.accepted,
    'rejected' => TrackerOfferState.rejected,
    _ =>
      lines.first.contains(' replaced by ')
          ? TrackerOfferState.replaced
          : TrackerOfferState.lapsed,
  };
  final quote = lines.skip(1).join('\n').trim();
  return (
    edit: int.parse(head[1]!),
    state: state,
    by: head[3],
    quote: head[3] == null || quote.isEmpty ? null : quote,
  );
}

/// How the edits of [task]'s feed ended, by edit: the last end of each.
Map<int, TrackerEditEnd> trackerEditEndsOf(TrackerTask task) => {
  for (final end in [
    for (final entry in task.entries)
      if (entry.author == 'note') ?trackerEditEndOf(entry.text),
  ])
    end.edit: end,
};

/// Where edit [number] of [item] stands: as [TrackerItem.offers] says it;
/// with none said, as the archive's feed has it, by its [ends] (review of
/// the design, finding 10); waiting with neither.
TrackerOfferState trackerEditStateOf(
  TrackerItem item,
  int number,
  Map<int, TrackerEditEnd> ends,
) => item.offerState(number) ?? ends[number]?.state ?? TrackerOfferState.edit;

/// A press under a session's edit of a periodic task (task 334): its
/// decision, or [open], which opens the task's tab, where an edit of the
/// runner, the command or the script is accepted with the owner's Allow.
enum TrackerEditPress {
  accept,
  reject,
  open;

  /// The decision it sends; none for [open].
  TrackerEditDecision? get decision => switch (this) {
    accept => TrackerEditDecision.accept,
    reject => TrackerEditDecision.reject,
    open => null,
  };
}

/// The words of [press] under an edit.
String trackerEditPressWords(AppLocalizations words, TrackerEditPress press) =>
    switch (press) {
      TrackerEditPress.accept => words.trackerEditAccept,
      TrackerEditPress.reject => words.trackerEditReject,
      TrackerEditPress.open => words.trackerEditOpenTab,
    };

/// The presses under an open edit, [columns] cells wide, each where it
/// stands, as [trackerOfferPresses] lays an offer's: «Accept» and «Reject»,
/// the one the judge recommends after [recommendedSign]. A [stale] edit has
/// «Reject» alone, for accepting it would take back what changed since;
/// with [opensInstead], «Open the task» stands in place of «Accept»: a
/// Conversation does not accept an edit of the command (review of the
/// design, finding 9). [edit] unread, «Open the task» alone.
({
  List<({TrackerEditPress press, String label, int column, int line})> presses,
  int lines,
})
trackerEditPresses(
  AppLocalizations words,
  TrackerRoutineEdit? edit, {
  required bool stale,
  required int columns,
  bool opensInstead = false,
}) {
  final shown = edit == null
      ? const [TrackerEditPress.open]
      : [
          if (!stale)
            opensInstead ? TrackerEditPress.open : TrackerEditPress.accept,
          TrackerEditPress.reject,
        ];
  final presses =
      <({TrackerEditPress press, String label, int column, int line})>[];
  var column = 0;
  var line = 0;
  for (final press in shown) {
    final said = trackerEditPressWords(words, press);
    final recommended =
        press.decision != null && edit?.recommend == press.decision;
    final label = recommended ? '$recommendedSign $said' : said;
    final width = mdColumns(label);
    if (column > 0 && column + width > columns) {
      line++;
      column = 0;
    }
    presses.add((press: press, label: label, column: column, line: line));
    column += width + trackerOfferPressGap;
  }
  return (presses: presses, lines: line + 1);
}

/// The tip over [press] when the judge of [edit] recommends it, with its
/// reason when there is one; none for any other press.
String? trackerEditPressTip(
  AppLocalizations words,
  TrackerEditPress press,
  TrackerRoutineEdit? edit,
) {
  if (edit == null || press.decision == null) return null;
  if (edit.recommend != press.decision) return null;
  return switch (edit.recommendReason) {
    final reason? => words.trackerOfferJudgeTip(reason),
    null => words.trackerOfferJudgeTipBare,
  };
}

/// The value [said] of setting [key] as the owner reads it: none for no
/// value, a runner by its choice's words, a limit of whole minutes in
/// minutes, the condition, the way of a return and the place of a command as
/// the settings have them.
String trackerEditValue(AppLocalizations words, String key, String? said) =>
    switch ((key, said)) {
      // None is the background, a place of its own (task 522).
      ('place', final place) => words.trackerRoutinePlace(
        RoutinePlace.fromWire(place).name,
      ),
      (_, null || '') => words.trackerEditNoValue,
      ('runner', final runner?) => words.trackerRoutineRunnerChoice(runner),
      // As the task's bar says them (the trial of task 334).
      ('rule', final rule?) => routineRuleWords(words, rule),
      ('when', 'away') => routineOnlyAwayWords(words),
      ('on_return', final way?) => words.awayReturnName(way),
      ('limit', final limit?) => switch (int.tryParse(limit)) {
        final seconds? when seconds > 0 => formatDuration(
          words,
          Duration(seconds: seconds),
        ),
        _ => limit,
      },
      (_, final said?) => said,
    };

/// What [edit] changes, in short, for its tab under a Conversation's
/// prompt (task 334): a line for each value, `Name: was → now`, the
/// script's file, and the lines of the text it removes and adds in a
/// fence, `- ` and `+ ` before them.
String trackerEditSummary(AppLocalizations words, TrackerRoutineEdit edit) {
  String plain(String said) =>
      said.replaceAllMapped(RegExp(r'[\\`*_\[\]<>#|~]'), (m) => '\\${m[0]}');
  String change(String key, TrackerEditChange change) =>
      '${plain(words.trackerEditSettingName(key))}: '
      '${plain(trackerEditValue(words, key, change.was))} → '
      '${plain(trackerEditValue(words, key, change.now))}';
  final lines = [
    if (edit.title case final title?) change('title', title),
    for (final MapEntry(:key, :value) in edit.settings.entries)
      change(key, value),
    if (edit.script case final script?) plain(words.trackerEditScript(script)),
  ];
  // A fence in a line would close the one it stands in.
  final text = [
    for (final line in edit.text ?? const <TrackerRequestLine>[])
      if (line.fate != TrackerRequestLineFate.kept)
        '${line.fate == TrackerRequestLineFate.gone ? '-' : '+'} '
            '${line.text.replaceAll('```', '`​``')}',
  ];
  return [
    if (lines.isNotEmpty) lines.join('  \n'),
    if (text.isNotEmpty)
      '${plain(words.trackerEditText)}\n\n```\n${text.join('\n')}\n```',
  ].join('\n\n');
}

/// [now] line by line against [was], by their longest common run of
/// lines: each line kept, gone or come, in their order, gone before come
/// where they change. For the script the owner allows, read against the
/// run.sh of now.
List<TrackerRequestLine> trackerLineDiff(String was, String now) {
  final a = was.isEmpty ? const <String>[] : was.split('\n');
  final b = now.isEmpty ? const <String>[] : now.split('\n');
  // The file's last line end is no line of its own.
  if (a.isNotEmpty && a.last.isEmpty) a.removeLast();
  if (b.isNotEmpty && b.last.isEmpty) b.removeLast();
  final width = b.length + 1;
  // `common[i * width + j]`: the longest common run of a[i..] and b[j..].
  final common = List<int>.filled((a.length + 1) * width, 0);
  for (var i = a.length - 1; i >= 0; i--) {
    for (var j = b.length - 1; j >= 0; j--) {
      common[i * width + j] = a[i] == b[j]
          ? common[(i + 1) * width + j + 1] + 1
          : math.max(common[(i + 1) * width + j], common[i * width + j + 1]);
    }
  }
  final lines = <TrackerRequestLine>[];
  var i = 0, j = 0;
  while (i < a.length || j < b.length) {
    if (i < a.length && j < b.length && a[i] == b[j]) {
      lines.add((fate: TrackerRequestLineFate.kept, text: a[i]));
      i++;
      j++;
    } else if (j >= b.length ||
        (i < a.length &&
            common[(i + 1) * width + j] >= common[i * width + j + 1])) {
      lines.add((fate: TrackerRequestLineFate.gone, text: a[i]));
      i++;
    } else {
      lines.add((fate: TrackerRequestLineFate.came, text: b[j]));
      j++;
    }
  }
  return lines;
}
