import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/model/conversation.dart';
import '../core/model/picker_questions.dart';
import '../l10n/app_localizations.dart';
import '../markdown/md_doc.dart' show MdFrame, MdNumberLinks;
import '../markdown/md_glyphs.dart' show MdFrameInks, MdPaint, timeColour;
import 'console_link.dart';
import 'console_palette.dart';
import 'header_line.dart';
import 'marked_words.dart';
import 'quoting.dart';
import 'session_words.dart' show HeldTasks;
import 'words_selection.dart';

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
  prompt(most: 2),
  answer(most: 2);

  const ConversationPin({required this.most});

  /// How many of them a header keeps, the last ones: «в шапке оставляй не
  /// более одной Задачи и одного Сейчас» (the owner, 2026-11-26), «промптов
  /// и ответов максимум по два» (the owner, 2026-12-29).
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

/// A row of the header as it stands: a line, or as much of it as the entry
/// coming up leaves of it now.
typedef ConversationPinned = ({int row, double left});

/// What the header over the page holds, and how much the next entry has
/// pushed out of it, as a list's section headers stick: «у сливеров есть
/// возможность строку списка делать заголовком. вот это нужно» (the owner,
/// 2026-11-22). The header of the entry at the page's top, then each entry
/// below it taken in once its top is above the rows it keeps: there its own
/// row stands in its place.
///
/// The page's [count] entries are told by the header each has ([held]), its
/// rows a [line] tall each, and by their [top], in points from the page's
/// (null when not laid out); [lastAbove], the last entry whose top is above
/// a line of the page. [reach], how far down the page to look. [end], where
/// the page's words end, under which the agent's state stands: it pushes
/// all of the header out, the task too, as an entry with none over it.
({ConversationStuck stuck, List<ConversationPinned> rows}) conversationStuck({
  required int count,
  required ConversationStuck Function(int entry) held,
  required double? Function(int entry) top,
  required int? Function(double line) lastAbove,
  required double line,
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
    final then = next.rows.toSet();
    if (y < line * stuck.rows.where(then.contains).length - slack) {
      stuck = next;
      continue;
    }
    // Pushed from the lowest up, each row that is to go.
    var gone = line * stuck.rows.length - y;
    final rows = <ConversationPinned>[];
    for (final row in stuck.rows.reversed) {
      final give = then.contains(row) ? 0.0 : gone.clamp(0.0, line);
      gone -= give;
      rows.add((row: row, left: line - give));
    }
    // All of it gone: no rule of it is left either.
    if (rows.every((row) => row.left <= slack)) {
      return (stuck: ConversationStuck.none, rows: const []);
    }
    return (stuck: stuck, rows: rows.reversed.toList());
  }
  return (
    stuck: stuck,
    rows: [for (final row in stuck.rows) (row: row, left: line)],
  );
}

/// The words of a picker's [answers] as one message, each after its
/// question's name ([_nameOf]), marked as the helper marks them
/// ([pickerQuestionStart]): «краткий вопрос: ответ», the pairs apart by
/// «; » (the owner's task 209).
String conversationPicked(
  List<ConversationEntry> entries,
  List<int> answers,
) => [
  for (final index in answers)
    '${switch (index == 0 ? null : entries[index - 1]) {
      ConversationEntry(kind: ConversationEntryKind.question, :final text) => '$pickerQuestionStart${_nameOf(text)}:$pickerQuestionEnd ',
      _ => '',
    }}${entries[index].text}',
].join('; ');

/// What a picker's [question] is named by: its short name, or with none, as
/// all of codex's are, its own first line, a long one cut for the answer
/// after it to be seen on the header's one line.
String _nameOf(String question) {
  if (_name.firstMatch(question)?[1] case final name?) return name;
  final line = question.split('\n').first.trim().characters;
  return line.length <= _nameMost
      ? line.string
      : '${line.take(_nameMost - 1).string.trimRight()}…';
}

/// As much of a question with no short name as names it.
const _nameMost = 41;

/// A picker question's short name in bold, its first line.
final _name = RegExp(r'^\*\*(.+)\*\*(?=\n|$)');

/// The words of the header's rows on a page [width] wide, a line each,
/// whatever its entry says: «многострочные промпты всегда одной строкой:
/// соединяй их через / как в предыдущем варианте и обрезай» (the owner,
/// 2026-12-29). So how tall the header is is told with nothing laid out.
final class ConversationPinWords {
  ConversationPinWords({
    required this.entries,
    required this.sections,
    required this.numbers,
    required this.picture,
    required this.quiet,
    required this.time,
    required this.day,
    required this.locale,
    required this.style,
    required this.cell,
    required this.width,
    required this.most,
  });

  final List<ConversationEntry> entries;
  final ConversationSections sections;

  /// Which `#N` of its words is a link to its task, as on the page: «в сводке
  /// потерялись ссылки на задачи» (the owner, 2026-12-29).
  final MdNumberLinks? numbers;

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

  final _words = <int, MarkedWords>{};
  final _fits = <ConversationStuck, ConversationStuck>{};

  ConversationPin pinOf(int row) => ConversationPin.of(entries[row].kind)!;

  /// The words of [row], its lines and paragraphs on one ([onOneLine]).
  MarkedWords wordsOf(int row) => _words[row] ??= () {
    final entry = entries[row];
    final said = entry.text.trim().isEmpty && entry.pictures.isNotEmpty
        ? picture
        : switch (sections.runs[row]) {
            final answers? => conversationPicked(entries, answers),
            // The owner's own words, not those they quote (task 646).
            null when entry.kind == ConversationEntryKind.prompt =>
              withoutQuotes(entry.text),
            null => entry.text,
          };
    return onOneLine(
      markedWords(
        unpasted(said.length > _enough ? said.substring(0, _enough) : said),
        markedWide,
        numbers: numbers,
      ),
    );
  }();

  /// What [row] says of its time on the right: nothing on a page so narrow
  /// that its words would stand narrower than it.
  String timeOf(int row) {
    final said = time(entries[row].at);
    final taken = MdFrame.lead + MdFrame.beforeAside + 2 * said.length;
    return width < cell.width * taken ? '' : said;
  }

  /// [stuck] in no more than [most]: the earliest rows gone, the task the
  /// last of them. None where not a line fits.
  ConversationStuck fit(ConversationStuck stuck) => _fits[stuck] ??= () {
    if (_room == 0) return ConversationStuck.none;
    if (stuck.rows.length <= _room) return stuck;
    final rows = stuck.rows.toList();
    while (rows.length > _room) {
      rows.removeAt(
        math.max(
          0,
          rows.indexWhere((row) => pinOf(row) != ConversationPin.task),
        ),
      );
    }
    return ConversationStuck(rows);
  }();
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
    required this.ownsAddress,
    required this.onAddress,
    required this.ground,
    required this.rule,
    required this.selection,
    required this.onDown,
    required this.onMove,
    required this.onUp,
    required this.onCancel,
    this.hold,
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

  /// The links to the tasks and what opens them, the page's
  /// ([MarkedLinks.ownsAddress]).
  final bool Function(String address)? ownsAddress;
  final ValueChanged<String> onAddress;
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

  /// What a drag of the rule does; none, it is not taken hold of.
  final HeaderLineHold? hold;

  @override
  Widget build(BuildContext context) {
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
                minHeight: words.cell.height,
                maxHeight: words.cell.height,
                // One that goes slides up under the row over it.
                alignment: Alignment.bottomLeft,
                child: _row(pinned.row, ofKind, labels),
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
    final said = ChosenWords(
      key: const ValueKey('conversation-pins'),
      selection: selection,
      // Its words, not [words]: that is another with each entry the agent
      // adds, and the words chosen went though the header said the same.
      said: [
        for (final row in stuck.rows)
          '${words.pinOf(row).name} ${words.wordsOf(row).text}',
      ].join('\n'),
      child: column,
    );
    return Stack(
      children: [
        said,
        // Over the words and not among them: its drag chooses none.
        if (hold case final hold?)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: HeaderLineGrip.reach,
            child: HeaderLineGrip(
              key: const ValueKey('conversation-pins-grip'),
              hold: hold,
            ),
          ),
      ],
    );
  }

  Widget _row(
    int row,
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
    final said = words.wordsOf(row);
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
                    ownsAddress: ownsAddress,
                    onAddress: onAddress,
                    builder: (pointed) => Text.rich(
                      markedSpan(said, style, paint, pointed: pointed),
                      maxLines: 1,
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
