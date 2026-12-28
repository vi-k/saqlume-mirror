import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_palette.dart' show consoleTextStyle, consoleTextStyleFor;
import 'package:saqlume/console/history_list.dart';
import 'package:saqlume/console/project_history.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:xterm2/xterm.dart' show TerminalStyle;

final _now = DateTime.utc(2026, 10, 20, 12);
final _words = lookupAppLocalizations(const Locale('en'));

/// Three commands, the oldest first, as the book reads them.
final _three = [
  HistoryEntry(
    command: 'git status',
    at: _now.subtract(const Duration(days: 3)),
  ),
  HistoryEntry(
    command: 'flutter test',
    at: _now.subtract(const Duration(hours: 1)),
  ),
  HistoryEntry(
    command: 'git log',
    at: _now.subtract(const Duration(minutes: 2)),
  ),
];

void main() {
  test('the list grows up from a strip at the bottom', () {
    final placed = placeHistory(
      anchor: const Rect.fromLTWH(0, 576, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(720, 300),
      up: true,
    );

    expect(placed.upward, isTrue);
    expect(placed.rect, const Rect.fromLTWH(0, 276, 720, 300));
  });

  /// The owner's word of 2026-10-23, «Cmd-вверх - вверху, Cmd-вниз -
  /// внизу. но если не помещается, то размещать с другой стороны».
  test('Command-Up puts the list over the line and Command-Down under it, '
      'whichever room is larger', () {
    const area = Size(720, 600);
    const wanted = Size(720, 150);

    final up = placeHistory(
      anchor: const Rect.fromLTWH(0, 150, 720, 24),
      area: area,
      wanted: wanted,
      up: true,
    );
    expect(up.upward, isTrue, reason: 'under it there is more room');
    expect(up.rect, const Rect.fromLTWH(0, 0, 720, 150));

    final down = placeHistory(
      anchor: const Rect.fromLTWH(0, 400, 720, 24),
      area: area,
      wanted: wanted,
      up: false,
    );
    expect(down.upward, isFalse, reason: 'over it there is more room');
    expect(down.rect, const Rect.fromLTWH(0, 424, 720, 150));
  });

  /// «постараться наверху и разместить, даже если для этого придётся
  /// скроллить список. исключение - когда высоты совсем мало».
  test('a list keeps to its side, cut to the room, while the room holds '
      'its title and three commands', () {
    final up = placeHistory(
      anchor: const Rect.fromLTWH(0, 100, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(720, 300),
      up: true,
    );
    expect(up.upward, isTrue, reason: 'cut and scrolled rather than moved');
    expect(up.rect, const Rect.fromLTWH(0, 0, 720, 100));

    final down = placeHistory(
      anchor: const Rect.fromLTWH(0, 400, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(720, 300),
      up: false,
    );
    expect(down.upward, isFalse);
    expect(down.rect, const Rect.fromLTWH(0, 424, 720, 176));
  });

  test('a side with less room than that gives the list to the other', () {
    final least = HistoryList.leastHeight(consoleTextStyle);
    final moved = placeHistory(
      anchor: Rect.fromLTWH(0, least - 1, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(720, 300),
      up: true,
    );
    expect(moved.upward, isFalse);
    expect(moved.rect, Rect.fromLTWH(0, least + 23, 720, 300));

    final short = placeHistory(
      anchor: const Rect.fromLTWH(0, 60, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(720, 50),
      up: true,
    );
    expect(short.upward, isTrue, reason: 'a short list that fits stays');
    expect(short.rect, const Rect.fromLTWH(0, 10, 720, 50));

    final cramped = placeHistory(
      anchor: const Rect.fromLTWH(0, 540, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(720, 300),
      up: false,
    );
    expect(cramped.upward, isTrue);
  });

  test('a list cramped on its side grows toward the larger room', () {
    final placed = placeHistory(
      anchor: const Rect.fromLTWH(40, 80, 400, 17),
      area: const Size(720, 600),
      wanted: const Size(900, 900),
      up: true,
    );

    expect(placed.upward, isFalse);
    expect(placed.rect, const Rect.fromLTRB(40, 97, 440, 600));
  });

  test('the list stays in the area and no higher than its room', () {
    final placed = placeHistory(
      anchor: const Rect.fromLTWH(600, 500, 300, 24),
      area: const Size(720, 600),
      wanted: const Size(900, 900),
      up: false,
    );

    expect(placed.upward, isTrue);
    expect(placed.rect, const Rect.fromLTRB(600, 0, 720, 500));
  });

  test('the list is as wide as its text, off the edges by the margin', () {
    final placed = placeHistory(
      anchor: const Rect.fromLTWH(0, 576, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(300, 200),
      up: true,
      margin: 8,
    );

    expect(placed.rect, const Rect.fromLTWH(8, 376, 300, 200));
  });

  test('a list wider or higher than the room keeps the margin', () {
    final placed = placeHistory(
      anchor: const Rect.fromLTWH(0, 576, 720, 24),
      area: const Size(720, 600),
      wanted: const Size(2000, 2000),
      up: true,
      margin: 8,
    );

    expect(placed.rect, const Rect.fromLTRB(8, 8, 712, 576));
  });

  group('the size by the text', () {
    Size size(List<HistoryEntry> entries) => HistoryList.sizeFor(
      entries: entries,
      project: 'saqlume',
      words: _words,
      now: _now,
      base: const TextStyle(),
    );

    test('a longer command makes the list wider', () {
      final short = size(_three);
      final long = size([
        ..._three,
        HistoryEntry(command: 'x' * 120, at: _now),
      ]);

      expect(long.width, greaterThan(short.width));
    });

    test('a short list is as wide as its title', () {
      final one = size([HistoryEntry(command: 'ls', at: _now)]);
      final two = size([HistoryEntry(command: 'pwd', at: _now)]);

      expect(one.width, two.width);
    });

    test('every command once is a row', () {
      final rows = size([..._three, _three.first]);

      // The title, its rule and the border.
      expect(rows.height, 3 * HistoryList.rowHeight(consoleTextStyle) + 24 + 1 + 2);
      expect(size(const []).height, HistoryList.rowHeight(consoleTextStyle) + 24 + 1 + 2);
    });
  });

  /// The consoles' font of the settings file (task 564).
  test('the rows and the width grow with the consoles\' font', () {
    final large = consoleTextStyleFor(null, size: 26);
    Size size(TerminalStyle font) => HistoryList.sizeFor(
      entries: [HistoryEntry(command: 'x' * 120, at: _now)],
      project: 'saqlume',
      words: _words,
      now: _now,
      base: const TextStyle(),
      font: font,
    );
    expect(HistoryList.rowHeight(consoleTextStyle), 22);
    expect(HistoryList.rowHeight(large), 38);
    expect(size(large).width, greaterThan(size(consoleTextStyle).width * 1.8));
  });

  test('ages read 2m, 1h, 3d', () {
    String age(Duration ago) => historyAge(_now.subtract(ago), _now, _words);

    expect(age(const Duration(seconds: 20)), 'now');
    expect(age(const Duration(minutes: 2)), '2m');
    expect(age(const Duration(minutes: 59)), '59m');
    expect(age(const Duration(hours: 1)), '1h');
    expect(age(const Duration(hours: 23)), '23h');
    expect(age(const Duration(days: 3)), '3d');
    expect(age(const Duration(seconds: -30)), 'now', reason: 'a clock behind');
  });

  testWidgets('the freshest stands at the anchor\'s edge', (tester) async {
    await _pump(tester, upward: true);
    expect(_top(tester, 'git log'), greaterThan(_top(tester, 'flutter test')));
    expect(
      _top(tester, 'flutter test'),
      greaterThan(_top(tester, 'git status')),
    );

    await _pump(tester, upward: false);
    expect(_top(tester, 'git log'), lessThan(_top(tester, 'flutter test')));
    expect(_top(tester, 'flutter test'), lessThan(_top(tester, 'git status')));
  });

  testWidgets('a rule parts the title from the commands, the colour of a '
      'card\'s', (tester) async {
    final rule = find.byKey(const Key('history-rule'));
    final title = find.byKey(const Key('history-older'));

    await _pump(tester, upward: true);
    expect(tester.getRect(rule).top, greaterThan(tester.getRect(title).bottom));
    expect(tester.getRect(rule).bottom, lessThan(_top(tester, 'git status')));
    expect(tester.getSize(rule).height, 1);
    final context = tester.element(rule);
    expect(tester.widget<Container>(rule).color, panelRule(Theme.of(context)));

    await _pump(tester, upward: false);
    expect(tester.getRect(rule).bottom, lessThan(tester.getRect(title).top));
    expect(tester.getRect(rule).top, greaterThan(_top(tester, 'git status')));
  });

  testWidgets('a command repeated stands once, at its last run', (
    tester,
  ) async {
    await _pump(
      tester,
      upward: false,
      entries: [
        ..._three,
        HistoryEntry(command: 'git status', at: _now),
      ],
    );

    expect(_rows(), findsNWidgets(3));
    expect(_top(tester, 'git status'), lessThan(_top(tester, 'git log')));
  });

  testWidgets('the arrow points to the older', (tester) async {
    await _pump(tester, upward: true);
    expect(_olderArrow(tester), '↑');
    expect(find.text('↑ ${_words.historyOlder}'), findsOneWidget);
    expect(find.text(_words.historyTitle('saqlume')), findsOneWidget);

    await _pump(tester, upward: false);
    expect(_olderArrow(tester), '↓');
  });

  testWidgets('a command without a moment shows no age', (tester) async {
    await _pump(
      tester,
      upward: true,
      entries: [
        const HistoryEntry(command: 'make'),
        HistoryEntry(
          command: 'git log',
          at: _now.subtract(const Duration(minutes: 2)),
        ),
      ],
    );

    expect(_inRow('git log', find.text('2m')), findsOneWidget);
    expect(_inRow('make', find.byKey(const Key('history-age'))), findsNothing);
  });

  testWidgets('arrows move, Return chooses, Escape closes', (tester) async {
    final chosen = <String>[];
    var closed = 0;
    await _pump(
      tester,
      upward: true,
      onChoose: chosen.add,
      onClose: () => closed++,
    );
    HistoryListState list() => tester.state(find.byType(HistoryList));
    expect(list().selected, 'git log', reason: 'the freshest');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(list().selected, 'flutter test', reason: 'up is older here');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(list().selected, 'git log');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(list().selected, 'git log', reason: 'nothing fresher');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(list().selected, 'git status', reason: 'nothing older');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(chosen, ['git status']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(closed, 1);

    await _pump(tester, upward: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(list().selected, 'flutter test', reason: 'down is older here');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(list().selected, 'git status');
  });

  testWidgets('a press on a row chooses it', (tester) async {
    final chosen = <String>[];
    await _pump(tester, upward: true, onChoose: chosen.add);

    await tester.tap(find.text('flutter test', findRichText: true));

    expect(chosen, ['flutter test']);
  });

  testWidgets('the filter marks what it matches', (tester) async {
    final input = ValueNotifier('GIT');
    addTearDown(input.dispose);
    await _pump(tester, upward: true, filter: input);

    expect(_rows(), findsNWidgets(2));
    expect(find.text('flutter test', findRichText: true), findsNothing);
    final spans = <InlineSpan>[];
    tester
        .widget<RichText>(_inRow('git log', find.byType(RichText)).first)
        .text
        .visitChildren((span) {
          spans.add(span);
          return true;
        });
    final marked = spans.whereType<TextSpan>().where(
      (span) => span.style?.backgroundColor != null,
    );
    expect(marked.map((span) => span.text), ['git']);
  });

  /// The chosen row wears the blue of the agent the owner is working in, by
  /// his word of 2026-10-20: «для выделения агентов мы используем синий цвет,
  /// пусть здесь будет также». The others wear nothing.
  testWidgets('the chosen row is on the blue of the chosen agent', (
    tester,
  ) async {
    await _pump(tester, upward: true);
    HistoryListState list() => tester.state(find.byType(HistoryList));
    Color? ground(String command) => tester
        .widget<Container>(_inRow(command, find.byType(Container)).first)
        .color;
    final theme = Theme.of(tester.element(find.byType(HistoryList)));

    expect(ground(list().selected!), hereGround(theme));
    for (final entry in _three) {
      if (entry.command == list().selected) continue;
      expect(ground(entry.command), isNull, reason: entry.command);
    }
  });

  testWidgets('the input narrows the list as it changes', (tester) async {
    final input = ValueNotifier('');
    addTearDown(input.dispose);
    await _pump(tester, upward: true, filter: input);
    expect(_rows(), findsNWidgets(3));

    input.value = 'test';
    await tester.pump();

    expect(_rows(), findsOneWidget);
    HistoryListState list() => tester.state(find.byType(HistoryList));
    expect(list().selected, 'flutter test');
  });

  testWidgets('a filter with no match says so', (tester) async {
    final input = ValueNotifier('zzz');
    addTearDown(input.dispose);
    await _pump(tester, upward: true, filter: input);
    expect(find.text(_words.historyNoMatch), findsOneWidget);

    await _pump(tester, upward: true, entries: const []);
    expect(find.text(_words.historyEmpty), findsOneWidget);
  });

  testWidgets('a command of many lines waits for bracketed paste', (
    tester,
  ) async {
    final chosen = <String>[];
    const lines = 'for f in *\ndo echo \$f\ndone';
    await _pump(
      tester,
      upward: true,
      entries: [const HistoryEntry(command: lines)],
      onChoose: chosen.add,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.tap(find.byKey(const ValueKey('history:$lines')));
    expect(chosen, isEmpty);

    await _pump(
      tester,
      upward: true,
      entries: [const HistoryEntry(command: lines)],
      onChoose: chosen.add,
      canPasteLines: true,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(chosen, [lines]);
  });
}

Future<void> _pump(
  WidgetTester tester, {
  required bool upward,
  List<HistoryEntry>? entries,
  ValueListenable<String>? filter,
  bool canPasteLines = false,
  ValueChanged<String>? onChoose,
  VoidCallback? onClose,
}) async {
  final list = GlobalKey<HistoryListState>();
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: Center(
          // The keys reach the list as the bottom terminal hands them over.
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, event) =>
                list.currentState?.takeKey(event) ?? KeyEventResult.ignored,
            child: SizedBox(
              width: 480,
              height: 300,
              child: HistoryList(
                // A new list for every pump: a case pumps both directions.
                key: list,
                project: 'saqlume',
                entries: entries ?? _three,
                filter: filter ?? ValueNotifier(''),
                upward: upward,
                canPasteLines: canPasteLines,
                now: () => _now,
                onChoose: onChoose ?? (_) {},
                onClose: onClose ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _rows() => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('history:'),
);

Finder _row(String command) => find.byKey(ValueKey('history:$command'));

Finder _inRow(String command, Finder what) =>
    find.descendant(of: _row(command), matching: what);

double _top(WidgetTester tester, String command) =>
    tester.getTopLeft(_row(command)).dy;

/// The arrow by «older»: a character of the text, as the app wears no glyph
/// of Material (docs/icons.md).
String _olderArrow(WidgetTester tester) {
  final older = find.byKey(const Key('history-older'));
  expect(find.descendant(of: older, matching: find.byType(Icon)), findsNothing);
  return tester.widget<Text>(older).data!.characters.first;
}
