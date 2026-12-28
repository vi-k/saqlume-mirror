import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm2/xterm.dart' show TerminalStyle;

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/blocks/agents_block.dart' show markLamp;
import '../panel/compact_block.dart' show hereGround, panelRule;
import 'console_font.dart';
import 'console_palette.dart';
import 'project_history.dart';

/// Where the history list stands by [anchor] — the row of the bottom
/// terminal's cursor — in an [area] whose top left is (0, 0): over the
/// anchor when [up], the list opened with Command-Up, and under it with
/// Command-Down, cut to the room there and scrolled if it must; on the other
/// side only when its own holds less than [least] — or than the whole list,
/// when that is shorter — and the other is larger. From the anchor's left
/// edge, as big as [wanted] or the room, and [margin] off the area's edges
/// and the anchor's sides.
///
/// The owner's words of 2026-10-23: «Cmd-вверх - вверху, Cmd-вниз - внизу.
/// но если не помещается, то размещать с другой стороны», and then «если
/// пользователь нажимает Cmd-вверх, то постараться наверху и разместить, даже
/// если для этого придётся скроллить список. исключение - когда высоты совсем
/// мало». Before them the larger room alone said where, whichever arrow
/// opened the list.
({Rect rect, bool upward}) placeHistory({
  required Rect anchor,
  required Size area,
  required Size wanted,
  required bool up,
  double? least,
  double margin = 0,
}) {
  final above = math.max(0.0, anchor.top - margin);
  final below = math.max(0.0, area.height - margin - anchor.bottom);
  final (own, other) = up ? (above, below) : (below, above);
  final enough = least ?? HistoryList.leastHeight(consoleTextStyle);
  final upward = own >= math.min(wanted.height, enough) || own >= other
      ? up
      : !up;
  final height = math.min(wanted.height, upward ? above : below);
  final left = (math.max(anchor.left, 0.0) + margin).clamp(0.0, area.width);
  final right = (math.min(anchor.right, area.width) - margin).clamp(
    left,
    area.width,
  );
  return (
    rect: Rect.fromLTWH(
      left,
      upward ? anchor.top - height : anchor.bottom,
      math.min(wanted.width, right - left),
      height,
    ),
    upward: upward,
  );
}

/// How long ago [at] was, the list's way: «now» under a minute, then
/// minutes, hours and days, each in the language's shortest word. A moment
/// ahead of [now] is now.
String historyAge(DateTime at, DateTime now, AppLocalizations words) {
  final ago = now.difference(at);
  if (ago.inMinutes < 1) return words.historyNow;
  if (ago.inHours < 1) return words.historyMinutes(ago.inMinutes);
  if (ago.inDays < 1) return words.historyHours(ago.inHours);
  return words.historyDays(ago.inDays);
}

/// The commands of a project's terminals, each once by its last run, the
/// freshest at the edge the list grew from, by the anchor; the arrow on the
/// far edge says which way the older go.
///
/// The filter is [filter], the bottom terminal's input under Command-Up: its
/// keys go to the shell and never reach the list, but ↑, ↓, Return and
/// Escape are [HistoryListState.takeKey]'s, and the bottom terminal hands
/// them over.
///
/// A command of several lines is unavailable unless [canPasteLines]: without
/// bracketed paste its first line would run.
final class HistoryList extends StatefulWidget {
  const HistoryList({
    super.key,
    required this.project,
    required this.entries,
    required this.filter,
    required this.upward,
    required this.canPasteLines,
    required this.onChoose,
    required this.onClose,
    this.now = DateTime.now,
  });

  static double rowHeight(TerminalStyle font) =>
      22 +
      ((font.fontSize - consoleTextStyle.fontSize) * font.height)
          .roundToDouble();

  /// The least room the list takes on the side its arrow points to rather
  /// than go to the other: its title and three commands, in its border.
  static double leastHeight(TerminalStyle font) =>
      _titleHeight + _ruleHeight + 3 * rowHeight(font) + 2;

  /// The title's band.
  static const _titleHeight = 24.0;

  /// The rule between the title and the commands.
  static const _ruleHeight = 1.0;

  /// The longest commands measured for the width: the rest are shorter in
  /// characters, and in the console's face that is shorter on the screen.
  static const _measured = 32;

  /// How big the list would be to show [entries] whole, by the owner's word
  /// of 2026-10-21, «размер окна истории хочу, чтобы подстраивался под
  /// размер текста»: as wide as its widest command with its age or its
  /// title, and a row for every command — before the room cuts it.
  ///
  /// By every command rather than by those the filter leaves, so that the
  /// list stands still while the owner types. [base] is the text style the
  /// list's own text grows from, the theme's body.
  static Size sizeFor({
    required List<HistoryEntry> entries,
    required String project,
    required AppLocalizations words,
    required DateTime now,
    required TextStyle base,
    TerminalStyle font = consoleTextStyle,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    double width(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final rows = latestFirst(entries);
    final longest = [for (final entry in rows) _shownCommand(entry.command)]
      ..sort((a, b) => b.length.compareTo(a.length));
    var command = 0.0;
    for (final text in longest.take(_measured)) {
      command = math.max(command, width(text, _commandStyle(font)));
    }
    var age = 0.0;
    for (final text in {
      for (final entry in rows)
        if (entry.at case final at?) historyAge(at, now, words),
    }) {
      age = math.max(age, width(text, _ageStyle) + 8);
    }
    final inner = [
      command + age + 16,
      width(words.historyTitle(project), _smallStyle) +
          16 +
          width('↑ ${words.historyOlder}', _smallStyle) +
          16,
      width(
            rows.isEmpty ? words.historyEmpty : words.historyNoMatch,
            _smallStyle,
          ) +
          16,
    ].reduce(math.max);
    return Size(
      // The border, a pixel each side.
      (inner + 2).ceilToDouble(),
      math.max(rows.length, 1) * rowHeight(font) + _titleHeight + _ruleHeight + 2,
    );
  }

  static const _smallStyle = TextStyle(fontSize: 12);
  static const _ageStyle = TextStyle(fontSize: 11);

  /// The commands in the consoles' font, a point smaller.
  static TextStyle _commandStyle(TerminalStyle font) =>
      font.toTextStyle().copyWith(fontSize: font.fontSize - 1);

  /// A command on one row: its line breaks as ⏎.
  static String _shownCommand(String command) => command.replaceAll('\n', '⏎');

  /// The name of the project's folder, for the title.
  final String project;

  /// As the book reads them, the oldest first.
  final List<HistoryEntry> entries;

  /// The bottom terminal's input.
  final ValueListenable<String> filter;

  /// Grown up from its anchor: the freshest at the bottom.
  final bool upward;
  final bool canPasteLines;
  final ValueChanged<String> onChoose;
  final VoidCallback onClose;
  final DateTime Function() now;

  @override
  State<HistoryList> createState() => HistoryListState();
}

final class HistoryListState extends State<HistoryList> {
  final _scroll = ScrollController();

  /// What the filter leaves, the freshest first.
  var _shown = const <HistoryEntry>[];

  /// The choice, counted from the freshest.
  var _index = 0;

  /// The command the choice stands on; none in an empty list.
  String? get selected => _shown.isEmpty ? null : _shown[_index].command;

  String get _filter => widget.filter.value;

  @override
  void initState() {
    super.initState();
    _refilter();
    widget.filter.addListener(_filtered);
  }

  @override
  void didUpdateWidget(HistoryList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.filter, widget.filter)) {
      oldWidget.filter.removeListener(_filtered);
      widget.filter.addListener(_filtered);
    }
    if (!identical(oldWidget.entries, widget.entries) ||
        !identical(oldWidget.filter, widget.filter)) {
      _refilter();
    }
  }

  @override
  void dispose() {
    widget.filter.removeListener(_filtered);
    _scroll.dispose();
    super.dispose();
  }

  void _filtered() => setState(_refilter);

  /// A filter changed starts again at the freshest, as a search does.
  void _refilter() {
    _shown = latestFirst(widget.entries, filter: _filter);
    _index = 0;
    _reveal();
  }

  void _move(int by) {
    if (_shown.isEmpty) return;
    setState(() => _index = (_index + by).clamp(0, _shown.length - 1));
    _reveal();
  }

  /// ↑ and ↓ move the choice the way they point, with Command too: the
  /// Command-Up that opened the list, pressed again, is ↑. Return takes it,
  /// Escape closes the list. Their releases are the list's too; any other key is
  /// not.
  KeyEventResult takeKey(KeyEvent event) {
    final key = event.logicalKey;
    final mine =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.escape;
    if (!mine) return KeyEventResult.ignored;
    if (event is KeyUpEvent) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.arrowUp) {
      _move(widget.upward ? 1 : -1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _move(widget.upward ? -1 : 1);
    } else if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) widget.onClose();
    } else if (event is KeyDownEvent) {
      _choose(_index);
    }
    return KeyEventResult.handled;
  }

  bool _available(HistoryEntry entry) =>
      widget.canPasteLines || !entry.command.contains('\n');

  void _choose(int index) {
    if (index >= _shown.length) return;
    final entry = _shown[index];
    if (!_available(entry)) return;
    act(const Act(OwnerAction.consolePress, what: ActOf.history));
    widget.onChoose(entry.command);
  }

  /// The choice in sight, after the frame that lays the rows out.
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final row = HistoryList.rowHeight(ConsoleFont.of(context));
      final from = _index * row;
      final to = from + row;
      if (from < position.pixels) {
        _scroll.jumpTo(from);
      } else if (to > position.pixels + position.viewportDimension) {
        _scroll.jumpTo(to - position.viewportDimension);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final colours = Theme.of(context).colorScheme;
    final small = HistoryList._smallStyle.copyWith(
      color: colours.onSurfaceVariant,
    );
    final upward = widget.upward;
    return Material(
      color: colours.surfaceContainerHigh,
      elevation: 6,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: colours.outlineVariant),
      ),
      // From the anchor out: the commands, the title.
      child: Column(
        verticalDirection: upward
            ? VerticalDirection.up
            : VerticalDirection.down,
        children: [
          Expanded(
            child: _shown.isEmpty
                ? Center(
                    child: Text(
                      widget.entries.isEmpty
                          ? words.historyEmpty
                          : words.historyNoMatch,
                      style: small,
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    reverse: upward,
                    itemExtent: HistoryList.rowHeight(
                      ConsoleFont.of(context),
                    ),
                    itemCount: _shown.length,
                    itemBuilder: (context, index) =>
                        _row(context, words, index),
                  ),
          ),
          // Under the title, wherever the list grows: the colour of the rule
          // in a panel card, by the owner's word of 2026-10-21, «поставь
          // разделительную полосу под заголовком. цвет, как в карточках».
          Container(
            key: const Key('history-rule'),
            height: HistoryList._ruleHeight,
            color: panelRule(Theme.of(context)),
          ),
          Container(
            height: HistoryList._titleHeight,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    words.historyTitle(widget.project),
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 16),
                // A character, not a glyph: the app wears none of
                // Material's (docs/icons.md).
                Text(
                  '${upward ? '↑' : '↓'} ${words.historyOlder}',
                  key: const Key('history-older'),
                  style: small,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, AppLocalizations words, int index) {
    final theme = Theme.of(context);
    final colours = theme.colorScheme;
    final entry = _shown[index];
    final available = _available(entry);
    final at = entry.at;
    final base = HistoryList._commandStyle(ConsoleFont.of(context)).copyWith(
      color: available ? colours.onSurface : colours.onSurface.withAlpha(97),
    );
    return InkWell(
      key: ValueKey('history:${entry.command}'),
      onTap: available ? () => _choose(index) : null,
      child: Container(
        // The blue of the agent the owner is working in, by his word of
        // 2026-10-20: «для выделения агентов мы используем синий цвет, пусть
        // здесь будет также».
        color: index == _index ? hereGround(theme) : null,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                _marked(entry.command, base, theme.brightness),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (at != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  historyAge(at, widget.now(), words),
                  key: const Key('history-age'),
                  style: HistoryList._ageStyle.copyWith(
                    color: colours.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// [command] on one row, its line breaks as ⏎, with every place the filter
  /// matches on a block of the robot lamp's yellow, in dark letters.
  ///
  /// Bold went unseen in the console's face: the owner's word of 2026-10-20,
  /// «выделение набранного фильтра жирным не видно. давай сделаем выделение
  /// цветовым блоком». Yellow, not the blue of the chosen row, so that a
  /// match stays a match on it.
  TextSpan _marked(String command, TextStyle style, Brightness ground) {
    final shown = HistoryList._shownCommand(command);
    final needle = _filter.toLowerCase();
    if (needle.isEmpty) return TextSpan(text: shown, style: style);
    final haystack = shown.toLowerCase();
    final spans = <TextSpan>[];
    var from = 0;
    while (true) {
      final at = haystack.indexOf(needle, from);
      if (at < 0) break;
      if (at > from) spans.add(TextSpan(text: shown.substring(from, at)));
      spans.add(
        TextSpan(
          text: shown.substring(at, at + needle.length),
          style: TextStyle(
            backgroundColor: markLamp(ground),
            color: const Color(0xFF1A1A1A),
          ),
        ),
      );
      from = at + needle.length;
    }
    if (from < shown.length) spans.add(TextSpan(text: shown.substring(from)));
    return TextSpan(style: style, children: spans);
  }
}
