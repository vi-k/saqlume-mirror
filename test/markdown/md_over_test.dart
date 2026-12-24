import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_layout.dart';
import 'package:saqlume/markdown/md_over.dart';

import 'md_grid_helpers.dart';

/// A markdown file's source, with a table, code and lines that wrap.
final _markdown = [
  '# Заголовок',
  '',
  'Слова этой строки длиннее вида, и она переносится не один раз подряд.',
  '',
  '| a | b |',
  '|---|---|',
  '| 1 | два |',
  '',
  '```dart',
  'final list = [1, 2, 3].map((value) => value * 2).toList(growable: false);',
  '',
  '```',
  '- пункт',
  '  и его продолжение на другой строке, тоже длинное, тоже с переносом',
  '',
  '',
  'Конец',
].join('\n');

final _docs = <String, MdDoc>{
  'a markdown file': MdDoc.parse(_markdown),
  'a text file': MdDoc.plain(_markdown),
  'a code file': MdDoc.plain(_markdown, language: 'dart'),
};

/// Rooms of 0 to 3 lines under some lines of [doc].
Map<int, int> _roomsOf(MdDoc doc, Random random) => {
  for (var line = 0; line < doc.sourceLines.length; line++)
    if (random.nextInt(3) == 0) line: random.nextInt(4),
};

void main() {
  for (final MapEntry(key: name, value: doc) in _docs.entries) {
    group('$name with rooms under its lines', () {
      test('draws the lines it draws without them, the rooms between', () {
        final random = Random(5);
        for (var turn = 0; turn < 40; turn++) {
          final columns = 8 + random.nextInt(60);
          final rooms = _roomsOf(doc, random);
          final bare = MdLayout(doc, look: MdLook.source, columns: columns);
          final whole = MdLayout(
            doc,
            look: MdLook.source,
            columns: columns,
            rooms: rooms,
          );
          final lazy = MdLayout(
            doc,
            look: MdLook.source,
            columns: columns,
            rooms: rooms,
            atLeast: 3,
          );
          while (!lazy.complete) {
            lazy.countMore(Duration.zero);
          }
          expect(lazy.lineCount, whole.lineCount);
          expect(
            whole.lineCount,
            bare.lineCount + rooms.values.fold(0, (sum, room) => sum + room),
          );

          // Where each of the bare lines went.
          final where = <int>[];
          final kept = <int, int>{};
          for (var i = 0; i < whole.lineCount; i++) {
            final line = whole.line(i);
            expect(lazy.line(i).text, line.text);
            if (line.room) {
              expect(line.text, isEmpty);
              final source = whole.sourceLineOf(i);
              kept[source] = (kept[source] ?? 0) + 1;
              expect(whole.roomOf(source), i - kept[source]! + 1);
              continue;
            }
            final was = bare.line(where.length);
            expect(line.text, was.text);
            expect(line.sources, was.sources);
            expect(line.continues, was.continues);
            expect(whole.sourceLineOf(i), bare.sourceLineOf(where.length));
            where.add(i);
          }
          expect(where, hasLength(bare.lineCount));
          expect(kept, {
            for (final MapEntry(:key, :value) in rooms.entries)
              if (value > 0) key: value,
          });

          for (var at = 0; at < doc.text.length; at++) {
            final place = bare.placeOf(at);
            final moved = whole.placeOf(at);
            expect(moved?.unit, place?.unit);
            expect(moved?.line, place == null ? null : where[place.line]);
          }
        }
      });

      test('is copied without them', () {
        final random = Random(9);
        final bare = MdLayout(doc, look: MdLook.source, columns: 24);
        for (var turn = 0; turn < 60; turn++) {
          final whole = MdLayout(
            doc,
            look: MdLook.source,
            columns: 24,
            rooms: _roomsOf(doc, random),
          );
          final selection = MdSelection(
            random.nextInt(doc.text.length),
            random.nextInt(doc.text.length),
          );
          expect(mdCopyShown(whole, selection), mdCopyShown(bare, selection));
          expect(
            mdCopyMarkdown(whole, selection),
            mdCopyMarkdown(bare, selection),
          );
        }
      });
    });
  }

  group('what stands over the text', () {
    late MdOver over;
    late List<int?> told;
    var presses = 0;
    final field = TextEditingController();

    Future<void> show(WidgetTester tester, {bool pump = false}) =>
        tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 500,
                  height: 300,
                  child: MdGridView(
                    text: [for (var i = 0; i < 200; i++) 'line $i'].join('\n'),
                    look: MdLook.source,
                    plain: true,
                    language: 'dart',
                    links: ConsoleLinks(
                      opener: _Opener(),
                      home: '/tmp',
                      hostNames: const {},
                      note: (_) {},
                      beep: () {},
                    ),
                    over: (context, space) => over,
                    onLine: told.add,
                  ),
                ),
              ),
            ),
          ),
        );

    setUp(() {
      told = [];
      presses = 0;
      field.clear();
      over = const MdOver();
    });

    MdOverItem button(int line) => MdOverItem(
      line: line,
      spot: MdOverSpot.room,
      key: ValueKey(line),
      child: GestureDetector(
        key: const Key('room'),
        behavior: HitTestBehavior.opaque,
        onTap: () => presses++,
      ),
    );

    RenderMdGrid grid(WidgetTester tester) =>
        mdGridUnder(tester, find.byType(MdGridView));

    testWidgets('stands under its line and goes with it', (tester) async {
      over = MdOver(rooms: const {4: 3}, items: [button(4)]);
      await show(tester);
      final cell = grid(tester).cellSize.height;
      final room = find.byKey(const Key('room'));
      expect(tester.getRect(room).top, 5 * cell);
      expect(tester.getRect(room).height, 3 * cell);
      expect(grid(tester).drawn.sublist(4, 9), [
        'line 4',
        '',
        '',
        '',
        'line 5',
      ]);
      expect(grid(tester).numbers[5], isEmpty);

      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      view.scrollTo(2 * cell);
      await tester.pump();
      expect(tester.getRect(room).top, 3 * cell);

      await tester.tap(room);
      expect(presses, 1);
      expect(view.selectedLines, isNull);

      // Far out of sight it takes no press.
      view.scrollTo(40 * cell);
      await tester.pump();
      expect(room.hitTestable(), findsNothing);
    });

    testWidgets('leaves the line at the top where it is', (tester) async {
      await show(tester);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      view.scrollTo(20 * grid(tester).cellSize.height);
      await tester.pump();
      expect(grid(tester).drawn.first, 'line 20');

      over = MdOver(rooms: const {3: 5, 25: 2}, items: [button(3)]);
      await show(tester);
      expect(grid(tester).drawn.first, 'line 20');
      expect(grid(tester).drawn[6], isEmpty);

      over = const MdOver();
      await show(tester);
      expect(grid(tester).drawn.first, 'line 20');
      expect(grid(tester).drawn[6], 'line 26');
    });

    testWidgets('tells the line under the pointer, and none on a room', (
      tester,
    ) async {
      over = MdOver(rooms: const {1: 2}, items: [button(1)]);
      await show(tester);
      final cell = grid(tester).cellSize.height;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(2, 0.5 * cell));
      await mouse.moveTo(Offset(3, 1.5 * cell));
      await mouse.moveTo(Offset(60, 2.5 * cell));
      await mouse.moveTo(Offset(60, 4.5 * cell));
      expect(told, [0, 1, null, 2]);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      expect(view.sourceLineNear(Offset(60, 3.5 * cell)), 1);
      expect(view.sourceLineNear(const Offset(60, -40)), 0);
      await mouse.removePointer();
    });

    testWidgets('a field over it has the keys the text scrolls by', (
      tester,
    ) async {
      over = MdOver(
        rooms: const {0: 3},
        items: [
          MdOverItem(
            line: 0,
            spot: MdOverSpot.room,
            child: TextField(controller: field, maxLines: null),
          ),
        ],
      );
      await show(tester);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isTrue);
      final before = grid(tester).viewTop;
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pump();
      expect(grid(tester).viewTop, before);
    });

    testWidgets('a line under the edge is brought into sight whole', (
      tester,
    ) async {
      await show(tester);
      final cell = grid(tester).cellSize.height;
      final last = (300 / cell).floor() - 1;
      over = MdOver(rooms: {last: 4}, items: [button(last)]);
      await show(tester);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      view.showLine(last);
      await tester.pump();
      await tester.pump();
      final room = tester.getRect(find.byKey(const Key('room')));
      expect(room.bottom, moreOrLessEquals(300, epsilon: 0.01));

      view.showLine(150, lead: 3);
      await tester.pump();
      await tester.pump();
      expect(grid(tester).drawn[3], 'line 150');
    });
  });
}

class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async {
    return true;
  }

  @override
  Future<bool> select(String path) async {
    return true;
  }
}
