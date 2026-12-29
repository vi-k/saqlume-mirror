import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model/conversation.dart';
import '../core/model/picker_questions.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdFrame;
import '../markdown/md_glyphs.dart' show MdFrameInks, MdPaint, timeColour;
import 'console_link.dart';
import 'console_palette.dart';
import 'marked_words.dart';
import 'session_words.dart' show HeldTasks;
import 'words_selection.dart';

/// How many lines the prompts of a header take at most, all of them
/// together: «в сумме в шапке не должно быть более трёх строк промпта» (the
/// owner, 2026-11-26).
const conversationPromptLines = 3;

/// How many lines each of [prompts], a header's in the order they came,
/// takes there: a line each, and the lines left over to the latest as far as
/// it needs them ([lines]), then to the one before it, and so on up:
/// «логика сворачивания - как в сводке» (the owner, 2026-11-26). No more
/// than [most] in all, a line each at least.
Map<int, int> conversationPromptShare(
  List<int> prompts,
  int Function(int prompt) lines, {
  int most = conversationPromptLines,
}) {
  var spare = math.max(0, most - prompts.length);
  final share = <int, int>{};
  for (final prompt in prompts.reversed) {
    final more = math.max(0, math.min(spare, lines(prompt) - 1));
    share[prompt] = 1 + more;
    spare -= more;
  }
  return share;
}

/// What the header over the Conversation's page holds: the places of its
/// entries in the conversation, a row each, in the order they came.
@immutable
final class ConversationStuck {
  const ConversationStuck([this.rows = const []]);

  static const none = ConversationStuck();

  final List<int> rows;

  bool get isEmpty => rows.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is ConversationStuck && listEquals(other.rows, rows);

  @override
  int get hashCode => Object.hashAll(rows);

  @override
  String toString() => 'ConversationStuck($rows)';
}

/// The kinds of the header's rows: the agent's words are one, whichever
/// way it said them.
enum ConversationPin {
  task(most: 1),
  step(most: 1),
  prompt(most: 3),
  answer(most: 3);

  const ConversationPin({required this.most});

  /// How many of them a header keeps, the last ones: «в шапке оставляй не
  /// более одной Задачи и одного Сейчас», «не более 3-х на каждый тип» (the
  /// owner, 2026-11-26).
  final int most;

  /// The row an entry of [kind] has; null for one that never sticks.
  static ConversationPin? of(ConversationEntryKind kind) => switch (kind) {
    ConversationEntryKind.task => task,
    ConversationEntryKind.now => step,
    ConversationEntryKind.prompt => prompt,
    ConversationEntryKind.answer ||
    ConversationEntryKind.interim ||
    ConversationEntryKind.message => answer,
    ConversationEntryKind.aside ||
    ConversationEntryKind.question ||
    ConversationEntryKind.unanswered ||
    ConversationEntryKind.suggestions ||
    ConversationEntryKind.failure ||
    ConversationEntryKind.cut ||
    ConversationEntryKind.permission ||
    ConversationEntryKind.permissionAnswers ||
    ConversationEntryKind.decision => null,
  };
}

/// The header each entry of a conversation has over it, read through it in
/// its order: «шапка собирает всё до первого промпта, пришедшего после
/// ответа, и в том порядке, в котором они приходили» (the owner,
/// 2026-11-26). A prompt said after an answer, or after an error that ended
/// the turn, starts the header anew; the task in force stays in it. A task
/// takes the one before it and its step out, and the first prompt after a
/// task the prompts before it.
final class ConversationSections {
  ConversationSections._(this._at, this.runs);

  static final empty = ConversationSections._(const [], const {});

  /// [answered] tells a picker's answer by its place: the answers of one
  /// picker, each under its question, are one row, the first one's.
  factory ConversationSections.of(
    List<ConversationEntry> entries, {
    required bool Function(int index) answered,
  }) {
    final at = <ConversationStuck>[];
    final runs = <int, List<int>>{};
    var held = const <int>[];
    int? task;
    var spoke = false, tasked = false;
    int? run;
    for (final (index, entry) in entries.indexed) {
      final pin = ConversationPin.of(entry.kind);
      final picked = pin == ConversationPin.prompt && answered(index);
      final same = run != null && entries[run].at == entry.at;
      if (picked && same) {
        runs[run]!.add(index);
      } else if (pin == ConversationPin.prompt) {
        if (picked || !entry.notInTheHeader) {
          run = picked ? index : null;
          if (picked) runs[index] = [index];
          if (spoke) {
            held = [?task];
          } else if (tasked) {
            held = [
              for (final row in held)
                if (ConversationPin.of(entries[row].kind) !=
                    ConversationPin.prompt)
                  row,
            ];
          }
          spoke = tasked = false;
          held = _with(held, index, pin!, entries);
        }
      } else if (pin != null) {
        if (pin == ConversationPin.answer) spoke = true;
        if (pin == ConversationPin.task) {
          task = index;
          tasked = true;
        }
        held = _with(held, index, pin, entries);
      } else if (entry.kind
          case ConversationEntryKind.failure || ConversationEntryKind.cut) {
        spoke = true;
      }
      final last = at.lastOrNull;
      // One object for a run of the same.
      at.add(
        last != null && listEquals(last.rows, held)
            ? last
            : ConversationStuck(held),
      );
    }
    return ConversationSections._(at, runs);
  }

  /// [held] with [index], of [pin], the earliest of its kind gone once
  /// there are more than it may have; a task's step goes with it.
  static List<int> _with(
    List<int> held,
    int index,
    ConversationPin pin,
    List<ConversationEntry> entries,
  ) {
    ConversationPin? of(int row) => ConversationPin.of(entries[row].kind);
    final same = [
      for (final row in held)
        if (of(row) == pin) row,
    ];
    final leaving = same.take(math.max(0, same.length - pin.most + 1)).toSet();
    return [
      for (final row in held)
        if (!leaving.contains(row) &&
            !(pin == ConversationPin.task && of(row) == ConversationPin.step))
          row,
      index,
    ];
  }

  final List<ConversationStuck> _at;

  /// The answers of each picker, by the place of the first of them.
  final Map<int, List<int>> runs;

  /// The header at the entry [whole] places into the conversation.
  ConversationStuck at(int whole) =>
      whole >= 0 && whole < _at.length ? _at[whole] : ConversationStuck.none;
}

/// The key of the header's row of [pin], the [index]th of its kind in it.
ValueKey<String> conversationPinKey(ConversationPin pin, int index) =>
    ValueKey('conversation-pin-${pin.name}-$index');

/// The header as it stands: its rows, each as tall as it stands whole
/// ([ConversationPinned.tall]) and as much of it as the entry coming up
/// leaves of it now.
typedef ConversationPinned = ({int row, double tall, double left, bool goes});

/// What the header over the page holds, and how much the next entry has
/// pushed out of it, as a list's section headers stick: «у сливеров есть
/// возможность строку списка делать заголовком. вот это нужно» (the owner,
/// 2026-11-22). The header of the entry at the page's top, then each entry
/// below it taken in once its top is above the rows it keeps: there its own
/// row stands in its place.
///
/// The page's [count] entries are told by the header each has ([held]), as
/// tall as [heights] say, and by their [top], in points from the page's
/// (null when not laid out); [lastAbove], the last entry whose top is above
/// a line of the page. [reach], how far down the page to look. [end], where
/// the page's words end, under which the agent's state stands: it pushes
/// all of the header out, the task too, as an entry with none over it.
({ConversationStuck stuck, List<ConversationPinned> rows}) conversationStuck({
  required int count,
  required ConversationStuck Function(int entry) held,
  required double? Function(int entry) top,
  required int? Function(double line) lastAbove,
  required Map<int, double> Function(ConversationStuck stuck) heights,
  required double reach,
  double? end,
}) {
  // A line just at another stands at it, not above.
  const slack = 0.5;
  final first = count == 0 ? null : lastAbove(-slack);
  var stuck = first == null ? ConversationStuck.none : held(first);
  for (var entry = (first ?? -1) + 1; entry <= count; entry++) {
    final y = entry < count ? top(entry) : end;
    if (y == null || y > reach) break;
    final next = entry < count ? held(entry) : ConversationStuck.none;
    if (next == stuck) continue;
    final now = heights(stuck), then = heights(next);
    var kept = 0.0;
    for (final row in stuck.rows) {
      kept += math.min(now[row]!, then[row] ?? 0);
    }
    if (y < kept - slack) {
      stuck = next;
      continue;
    }
    // Pushed from the lowest up, each as far as it is to go.
    var gone = now.values.fold(0.0, (sum, tall) => sum + tall) - y;
    final rows = <ConversationPinned>[];
    for (final row in stuck.rows.reversed) {
      final tall = now[row]!;
      final goes = !then.containsKey(row);
      final give = math.max(
        0.0,
        math.min(gone, tall - math.min(tall, then[row] ?? 0)),
      );
      gone -= give;
      rows.add((row: row, tall: tall, left: tall - give, goes: goes));
    }
    // All of it gone: no rule of it is left either.
    if (rows.every((row) => row.left <= slack)) {
      return (stuck: ConversationStuck.none, rows: const []);
    }
    return (stuck: stuck, rows: rows.reversed.toList());
  }
  return (
    stuck: stuck,
    rows: [
      for (final MapEntry(key: row, value: tall) in heights(stuck).entries)
        (row: row, tall: tall, left: tall, goes: false),
    ],
  );
}

/// The words of a picker's [answers] as one message, each after its
/// question's short name, marked as the helper marks them
/// ([pickerQuestionStart]): «краткий вопрос: ответ», the pairs apart by
/// «; » (the owner's task 209).
String conversationPicked(
  List<ConversationEntry> entries,
  List<int> answers,
) => [
  for (final index in answers)
    '${switch (index == 0 ? null : _name.firstMatch(entries[index - 1].text)) {
      final name? when entries[index - 1].kind == ConversationEntryKind.question => '$pickerQuestionStart${name[1]}:$pickerQuestionEnd ',
      _ => '',
    }}${entries[index].text}',
].join('; ');

/// A picker question's short name in bold, its first line.
final _name = RegExp(r'^\*\*(.+)\*\*(?=\n|$)');

/// The words of the header's rows as they stand [width] wide: how many
/// lines each takes, and so how tall the header is, told with nothing laid
/// out on the screen.
final class ConversationPinWords {
  ConversationPinWords({
    required this.entries,
    required this.sections,
    required this.picture,
    required this.quiet,
    required this.time,
    required this.day,
    required this.locale,
    required this.style,
    required this.scaler,
    required this.cell,
    required this.width,
    required this.most,
  });

  final List<ConversationEntry> entries;
  final ConversationSections sections;

  /// What a prompt of pictures alone says.
  final String picture;

  /// Whether [entries]' one is a prompt the session has not taken yet,
  /// quiet as on the page.
  final bool Function(ConversationEntry entry) quiet;
  final String Function(DateTime at) time;

  /// The day [time] tells, yesterday's «вчера».
  final DateTime day;

  /// The language of its words.
  final String locale;
  final TextStyle style;
  final TextScaler scaler;
  final Size cell;
  final double width;

  /// The most of the page the header takes, its rule with it: its earliest
  /// rows go first, the task last.
  final double most;

  /// How many lines of it fit in [most].
  late final _room = math.max(
    0,
    ((most - ConversationPins.ruleHeight) / cell.height + 1e-6).floor(),
  );

  /// As much of an entry as the widest header could show.
  static const _enough = 2000;

  final _written = <int, MarkedWords>{};
  final _glued = <int, MarkedWords>{};
  final _lines = <int, int>{};
  final _heights = <ConversationStuck, Map<int, double>>{};
  final _fits = <ConversationStuck, ConversationStuck>{};

  ConversationPin pinOf(int row) => ConversationPin.of(entries[row].kind)!;

  MarkedWords _marked(int row) => _written[row] ??= () {
    final entry = entries[row];
    final said = entry.text.trim().isEmpty && entry.pictures.isNotEmpty
        ? picture
        : switch (sections.runs[row]) {
            final answers? => conversationPicked(entries, answers),
            null => entry.text,
          };
    return markedWords(
      unpasted(said.length > _enough ? said.substring(0, _enough) : said),
      markedWide,
    );
  }();

  MarkedWords _one(int row) => _glued[row] ??= onOneLine(_marked(row));

  int _countOf(int row, MarkedWords words) {
    final painter = TextPainter(
      text: TextSpan(text: words.text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: conversationPromptLines + 1,
    )..layout(maxWidth: wordsWidth(row));
    final lines = painter.computeLineMetrics().length;
    painter.dispose();
    return math.max(1, lines);
  }

  /// What [row] says of its time on the right: nothing on a page so narrow
  /// that its words would stand narrower than it.
  String timeOf(int row) {
    final said = time(entries[row].at);
    final taken = MdFrame.lead + MdFrame.beforeAside + 2 * said.length;
    return width < cell.width * taken ? '' : said;
  }

  /// How wide the words of [row] stand between its mark and its time.
  double wordsWidth(int row) => math.max(
    cell.width,
    width -
        cell.width * (MdFrame.lead + MdFrame.beforeAside + timeOf(row).length),
  );

  /// [stuck] in no more than [most]: the earliest rows gone, and once the
  /// task and the latest are left, the prompts in fewer lines
  /// ([shareOf]). None where not a line fits.
  ConversationStuck fit(ConversationStuck stuck) => _fits[stuck] ??= () {
    if (_room == 0) return ConversationStuck.none;
    var rows = stuck.rows;
    bool over() {
      final prompts = _promptsOf(rows);
      return _share(prompts, conversationPromptLines).values.fold(
            rows.length - prompts.length,
            (sum, lines) => sum + lines,
          ) >
          _room;
    }

    while (rows.isNotEmpty && over()) {
      final gone = rows.indexWhere((row) => pinOf(row) != ConversationPin.task);
      if (gone < 0 || gone == rows.length - 1 && rows.length <= _room) break;
      rows = rows.toList()..removeAt(gone);
    }
    return rows.length == stuck.rows.length ? stuck : ConversationStuck(rows);
  }();

  /// How tall each row of [stuck] stands.
  Map<int, double> heights(ConversationStuck stuck) => _heights[stuck] ??= () {
    final share = shareOf(stuck);
    return {for (final row in stuck.rows) row: (share[row] ?? 1) * cell.height};
  }();

  /// How many lines each prompt of [stuck] takes, with the room the other
  /// rows leave them.
  Map<int, int> shareOf(ConversationStuck stuck) {
    final prompts = _promptsOf(stuck.rows);
    return _share(prompts, _roomOf(stuck, prompts));
  }

  Map<int, int> _share(List<int> prompts, int most) => conversationPromptShare(
    prompts,
    (row) => _asWritten(prompts, most)
        ? _writtenLines[row]!
        : _lines[row] ??= _countOf(row, _one(row)),
    most: most,
  );

  /// The lines the [prompts] of [stuck] have among them.
  int _roomOf(ConversationStuck stuck, List<int> prompts) => math.min(
    conversationPromptLines,
    _room - (stuck.rows.length - prompts.length),
  );

  List<int> _promptsOf(List<int> rows) => [
    for (final row in rows)
      if (pinOf(row) == ConversationPin.prompt) row,
  ];

  final _writtenLines = <int, int>{};

  /// Whether [prompts] stand whole as they were written in [most] lines: else
  /// each goes on one line, for its first line not to be all there is of it.
  bool _asWritten(List<int> prompts, int most) {
    var lines = 0;
    for (final row in prompts) {
      lines += _writtenLines[row] ??= _countOf(row, _marked(row));
    }
    return lines <= most;
  }

  /// The words [row] of [stuck] shows.
  MarkedWords wordsOf(ConversationStuck stuck, int row) {
    if (pinOf(row) != ConversationPin.prompt) return _one(row);
    final prompts = _promptsOf(stuck.rows);
    return _asWritten(prompts, _roomOf(stuck, prompts))
        ? _marked(row)
        : _one(row);
  }
}

/// The header over the top of the Conversation's page: [rows], each drawn as
/// the page draws its entry, on the ground of the plates over it, and a rule
/// under the lowest.
final class ConversationPins extends StatelessWidget {
  const ConversationPins({
    super.key,
    required this.stuck,
    required this.rows,
    required this.words,
    required this.paint,
    required this.inks,
    required this.links,
    required this.folder,
    required this.held,
    required this.ground,
    required this.rule,
    required this.selection,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
  });

  /// How thick the rule under the header stands.
  static const ruleHeight = 1.0;

  final ConversationStuck stuck;
  final List<ConversationPinned> rows;
  final ConversationPinWords words;
  final MdPaint paint;
  final MdFrameInks inks;
  final ConsoleLinks links;
  final String? folder;
  final HeldTasks? held;
  final Color ground;
  final Color rule;

  /// Where the words chosen in the header go, its console's.
  final WordsSelection? selection;

  /// A press on the header, told as it goes: its holder brings the entry of
  /// the row it was let go on, unless it chose words.
  final ValueChanged<PointerDownEvent> onDown;
  final ValueChanged<PointerMoveEvent> onMove;
  final void Function(int row, PointerUpEvent event) onUp;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final share = words.shareOf(stuck);
    final ofKind = <ConversationPin, int>{};
    final labels = AppLocalizations.of(context)!;
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final pinned in rows)
          SizedBox(
            height: pinned.left,
            child: ClipRect(
              child: OverflowBox(
                // As wide as its words were counted: narrowed with another
                // conversation, the page is laid out once before them.
                minWidth: words.width,
                maxWidth: words.width,
                minHeight: pinned.tall,
                maxHeight: pinned.tall,
                // One that goes slides up under the row over it; one that
                // gives lines up to the next prompt keeps its first.
                alignment: pinned.goes
                    ? Alignment.bottomLeft
                    : Alignment.topLeft,
                child: _row(pinned.row, share[pinned.row] ?? 1, ofKind, labels),
              ),
            ),
          ),
        ColoredBox(
          key: const ValueKey('conversation-pins-rule'),
          color: rule,
          child: const SizedBox(height: ruleHeight),
        ),
      ],
    );
    return ChosenWords(
      key: const ValueKey('conversation-pins'),
      selection: selection,
      said: (stuck, words),
      child: column,
    );
  }

  Widget _row(
    int row,
    int lines,
    Map<ConversationPin, int> ofKind,
    AppLocalizations labels,
  ) {
    final pin = words.pinOf(row);
    final index = ofKind[pin] = (ofKind[pin] ?? -1) + 1;
    final console = consoleTheme(paint.brightness);
    final (mark, label, colour) = switch (pin) {
      ConversationPin.task => ('◆', labels.sessionWordsOverall, inks.task),
      ConversationPin.step => ('◇', labels.sessionWordsNow, inks.step),
      ConversationPin.prompt => (
        '❯',
        labels.sessionWordsAsk,
        words.quiet(words.entries[row])
            ? timeColour(paint.brightness, inks.said)
            : inks.said,
      ),
      ConversationPin.answer => (
        '⏺',
        labels.sessionWordsAnswer,
        console.foreground,
      ),
    };
    final style = words.style.copyWith(color: colour);
    final strut = StrutStyle.fromTextStyle(style, forceStrutHeight: true);
    final said = words.wordsOf(stuck, row);
    final time = words.timeOf(row);
    return Listener(
      key: conversationPinKey(pin, index),
      behavior: HitTestBehavior.opaque,
      onPointerDown: onDown,
      onPointerMove: onMove,
      onPointerUp: (event) => onUp(row, event),
      onPointerCancel: (_) => onCancel(),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: ColoredBox(
          color: ground,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: words.cell.width * MdFrame.lead,
                child: SelectionContainer.disabled(
                  child: Text(
                    mark,
                    semanticsLabel: label,
                    maxLines: 1,
                    softWrap: false,
                    strutStyle: strut,
                    style: signStyle(mark, style, paint),
                  ),
                ),
              ),
              Expanded(
                // The hand over the words too, where the selection has its
                // own cursor.
                child: DefaultSelectionStyle.merge(
                  mouseCursor: SystemMouseCursors.click,
                  child: MarkedLinks(
                    text: said,
                    links: links,
                    folder: folder,
                    held: held,
                    builder: (pointed) => Text.rich(
                      markedSpan(said, style, paint, pointed: pointed),
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      strutStyle: strut,
                      style: style,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(
                  left: words.cell.width * MdFrame.beforeAside,
                ),
                // Its characters' own room, not the paragraph's, which is
                // rounded up: over the page's times to the point.
                child: SizedBox(
                  width: words.cell.width * time.length,
                  child: SelectionContainer.disabled(
                    child: Text(
                      time,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                      strutStyle: strut,
                      style: style.copyWith(
                        color: pin == ConversationPin.answer
                            ? paint.marker.color
                            : timeColour(paint.brightness, colour),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
