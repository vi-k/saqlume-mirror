import 'dart:io';
import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/todo/todo_book.dart';
import 'package:saqlume/todo/todo_rows.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/list_memory.dart';
import '../support/todo_io.dart';

/// Where each letter of [text] stands on the screen, laid out in [box]: a
/// shown text or a field, its selection drawn tight to the letters.
List<List<Rect>> _letters(String text, RenderBox box) {
  List<TextBox> boxesOf(TextSelection selection) => switch (box) {
    RenderParagraph() => box.getBoxesForSelection(selection),
    RenderEditable() => box.getBoxesForSelection(selection),
    _ => throw ArgumentError.value(box, 'box'),
  };
  return [
    for (var i = 0; i < text.length; i++)
      if (text[i] != '\n')
        [
          for (final letter in boxesOf(
            TextSelection(baseOffset: i, extentOffset: i + 1),
          ))
            letter.toRect().shift(box.localToGlobal(Offset.zero)),
        ],
  ];
}

/// The field under [key], drawing its selection tight to the letters
/// rather than over the room between the lines.
RenderEditable _tight(WidgetTester tester, Key key) =>
    tester.state<EditableTextState>(_text(key)).renderEditable
      ..selectionHeightStyle = BoxHeightStyle.tight
      ..selectionWidthStyle = BoxWidthStyle.tight;

/// The text of the field under [key].
Finder _text(Key key) =>
    find.descendant(of: find.byKey(key), matching: find.byType(EditableText));

/// A field opening on a row moves nothing: the rows in a list scrolled to
/// put the row at its top edge stay, and the text stands where it stood.
/// The owner's word of 2026-10-30: «сейчас при нажатии на заголовок весь
/// текст резко смещается вниз».
void main() {
  late Directory root;
  late String file;
  late TodoBook book;
  late WindowController window;
  late ScrollController scroll;

  setUp(() {
    root = Directory.systemTemp.createTempSync('todo_rows_still_test');
    file = '${root.resolveSymbolicLinksSync()}/TODO.md';
    book = TodoBook(settle: const Duration(hours: 1));
    window = WindowController(memory: ListMemory());
    scroll = ScrollController();
  });

  tearDown(() {
    scroll.dispose();
    window.dispose();
    root.deleteSync(recursive: true);
  });

  /// The rows of a file holding [text] in a list [width] wide and 120
  /// high, scrolled by [by].
  Future<void> shown(
    WidgetTester tester,
    String text,
    double by, {
    double width = 300,
  }) async {
    File(file).writeAsStringSync(text);
    final document = (await tester.runAsync(() async => book.open(file)))!;
    await settleTodoIo(tester, () => document.state is TodoReady);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 120,
              child: SingleChildScrollView(
                controller: scroll,
                child: TodoRows(document: document, window: window),
              ),
            ),
          ),
        ),
      ),
    );
    scroll.jumpTo(by);
    await tester.pump();
  }

  final tasks = [for (var i = 0; i < 12; i++) '- [ ] task $i'].join('\n');

  for (final by in [0.0, 55.0]) {
    testWidgets('the words open where they stood, scrolled by $by', (
      tester,
    ) async {
      await shown(tester, tasks, by);
      final words = tester.getTopLeft(find.text('task 3'));
      final below = tester.getTopLeft(find.text('task 4'));

      await tester.tap(find.byKey(const Key('todo-item-3')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('todo-edit')), findsOneWidget);
      expect(scroll.offset, by, reason: 'the list does not scroll');
      expect(tester.getTopLeft(_text(const Key('todo-edit'))).dy, words.dy);
      expect(tester.getTopLeft(find.text('task 4')), below);
      await closeTodoBook(tester, book);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  testWidgets('the comment opens where it stood, the list kept', (
    tester,
  ) async {
    await shown(tester, '- [ ] a\n\n  why\n$tasks', 15);
    final note = tester.getTopLeft(find.text('why'));

    await tester.tap(find.text('why'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('todo-note-edit')), findsOneWidget);
    expect(scroll.offset, 15);
    expect(tester.getTopLeft(_text(const Key('todo-note-edit'))).dy, note.dy);
    await closeTodoBook(tester, book);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// The owner's word of 2026-10-30, of a paragraph's first line standing
  /// apart from its second: «расстояние как между абзацами, но это всё один
  /// абзац».
  testWidgets('the room between paragraphs is all over the paragraph', (
    tester,
  ) async {
    const first = 'one';
    const second =
        'two three four five six seven eight nine ten eleven twelve '
        'thirteen fourteen fifteen sixteen';
    await shown(tester, '- [ ] a\n\n  $first\n\n  $second\n', 0);
    final view = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const Key('todo-note-0')),
        matching: find.byType(RichText),
      ),
    );
    final tops = <double>{
      for (var i = 0; i < first.length + 1 + second.length; i++)
        if (i != first.length)
          ...view
              .getBoxesForSelection(
                TextSelection(baseOffset: i, extentOffset: i + 1),
              )
              .map((box) => box.top),
    }.toList()..sort();
    expect(tops.length, greaterThan(3), reason: 'the second one wraps');
    final pitch = tops[3] - tops[2];
    expect(
      tops[2] - tops[1],
      moreOrLessEquals(pitch, epsilon: 0.1),
      reason: 'the first line of a paragraph as close to its second',
    );
    expect(
      tops[1] - tops[0],
      moreOrLessEquals(pitch + 4, epsilon: 0.1),
      reason: 'the paragraph a little apart',
    );
    await closeTodoBook(tester, book);
  });

  /// The owner's word of 2026-10-30: «при нажатии на комментарий, когда
  /// входим в режим редактирования, текст комментария переформатируется
  /// заново - строки переносятся иначе, чем в режим просмотра».
  const paragraphs = [
    'one two three four five six seven eight nine ten eleven twelve',
    'thirteen fourteen fifteen sixteen seventeen eighteen nineteen',
    'twenty twentyone twentytwo twentythree twentyfour twentyfive',
  ];
  final written = paragraphs.join('\n');
  for (final width in [240.0, 260.0, 280.0, 300.0, 320.0]) {
    testWidgets('the comment\'s field lays each letter where it was shown, '
        '$width wide', (tester) async {
      await shown(
        tester,
        '- [ ] a\n\n  ${paragraphs.join('\n\n  ')}\n',
        0,
        width: width,
      );
      final view = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('todo-note-0')),
          matching: find.byType(RichText),
        ),
      );

      final shownLetters = _letters(written, view);
      expect(
        {for (final rects in shownLetters) ...rects.map((r) => r.top)}.length,
        greaterThan(3),
        reason: 'the comment wraps',
      );
      await tester.tapAt(
        tester.getTopLeft(find.byKey(const Key('todo-note-0'))) +
            const Offset(2, 2),
      );
      await tester.pumpAndSettle();
      final field = _tight(tester, const Key('todo-note-edit'));

      expect(_letters(written, field), shownLetters);
      await closeTodoBook(tester, book);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  /// The owner's word of 2026-10-30: «текст заголовка должен показываться
  /// полностью».
  const long =
      'one two three four five six seven eight nine ten eleven twelve '
      'thirteen fourteen';
  for (final width in [200.0, 240.0, 300.0]) {
    testWidgets('long words stand whole, and their field lays each letter '
        'where it was shown, $width wide', (tester) async {
      await shown(tester, '- [ ] $long\n- [ ] b\n', 0, width: width);
      final view = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const Key('todo-item-0')),
          matching: find.byType(RichText),
        ),
      );
      expect(view.didExceedMaxLines, isFalse);
      final shownLetters = _letters(long, view);
      final lines = {
        for (final rects in shownLetters) ...rects.map((r) => r.top),
      };
      expect(lines.length, greaterThan(1), reason: 'the words wrap');
      expect(
        tester.getTopLeft(find.text('b')).dy,
        greaterThan(view.localToGlobal(Offset(0, view.size.height)).dy - 1),
        reason: 'the next row under them',
      );

      await tester.tap(find.byKey(const Key('todo-item-0')));
      await tester.pumpAndSettle();

      expect(
        _letters(long, _tight(tester, const Key('todo-edit'))),
        shownLetters,
      );
      await closeTodoBook(tester, book);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
