import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_caret.dart';
import 'package:saqlume/console/console_palette.dart';

/// The console's cursor on a field of the console's grid: «можем мы сделать
/// курсор как в консоли - серым немигающим прямоугольником? везде, где у нас
/// используется консольный внешний вид» (the owner, 2026-12-01, task 50).
void main() {
  // The test font draws every letter as a square of the font's size, so
  // the field is a grid of 10 by 10 cells.
  const size = 10.0;
  // No spacing from the theme, as the console's style has none.
  const style = TextStyle(
    fontSize: size,
    letterSpacing: 0,
    color: Color(0xFFBBBEBF),
  );
  const strut = StrutStyle(fontSize: size, height: 1, forceStrutHeight: true);
  const ground = Color(0xFF1E1E1E);
  const hintStyle = TextStyle(
    fontSize: size,
    letterSpacing: 0,
    color: Color(0xFF777777),
  );
  final cursor = consoleTheme(Brightness.dark).cursor;

  late TextEditingController words;
  late FocusNode focus;
  setUp(() {
    words = TextEditingController();
    focus = FocusNode();
  });
  tearDown(() {
    words.dispose();
    focus.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    String text = '',
    int? maxLines = 1,
    bool readOnly = false,
  }) async {
    words.text = text;
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeDarkTheme,
        home: Material(
          color: ground,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              child: ConsoleCaret(
                focusNode: focus,
                ground: ground,
                hint: 'Hint',
                hintStyle: hintStyle,
                field: TextField(
                  controller: words,
                  focusNode: focus,
                  readOnly: readOnly,
                  showCursor: false,
                  maxLines: maxLines,
                  minLines: maxLines == null ? 3 : null,
                  style: style,
                  strutStyle: strut,
                  decoration: const InputDecoration.collapsed(
                    hintText: 'Hint',
                    hintStyle: hintStyle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  RenderEditable editableOf(WidgetTester tester) =>
      tester.state<EditableTextState>(find.byType(EditableText)).renderEditable;

  ConsoleCaretPainter painterOf(WidgetTester tester) =>
      editableOf(tester).foregroundPainter! as ConsoleCaretPainter;

  Future<void> place(WidgetTester tester, int at, [int? end]) async {
    words.selection = TextSelection(baseOffset: at, extentOffset: end ?? at);
    await tester.pump();
  }

  testWidgets('a block a cell wide over the letter, in the ground colour', (
    tester,
  ) async {
    await pump(tester, text: 'abc');
    focus.requestFocus();
    await tester.pumpAndSettle();
    await place(tester, 1);

    final editable = editableOf(tester);
    final block = painterOf(tester).blockOf(editable)!;
    expect(block.rect, const Rect.fromLTWH(size, 0, size, size));
    expect(block.letter!.$1, 'b');
    expect(
      editable,
      paints
        ..rect(rect: block.rect, color: cursor)
        ..paragraph(offset: block.rect.topLeft),
    );
  });

  testWidgets('it does not blink: nothing wakes the window for it', (
    tester,
  ) async {
    await pump(tester, text: 'abc');
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(painterOf(tester).blockOf(editableOf(tester)), isNotNull);

    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(painterOf(tester).blockOf(editableOf(tester)), isNotNull);
  });

  testWidgets('after the last letter a cell past it, with no letter', (
    tester,
  ) async {
    await pump(tester, text: 'ab\ncd', maxLines: null);
    focus.requestFocus();
    await tester.pumpAndSettle();

    await place(tester, 2);
    var block = painterOf(tester).blockOf(editableOf(tester))!;
    expect(block.rect, const Rect.fromLTWH(2 * size, 0, size, size));
    expect(block.letter, isNull);

    await place(tester, 5);
    block = painterOf(tester).blockOf(editableOf(tester))!;
    expect(block.rect, const Rect.fromLTWH(2 * size, size, size, size));

    await place(tester, 3);
    block = painterOf(tester).blockOf(editableOf(tester))!;
    expect(block.rect, const Rect.fromLTWH(0, size, size, size));
    expect(block.letter!.$1, 'c');
  });

  testWidgets('an empty field has it on the first letter of its hint', (
    tester,
  ) async {
    await pump(tester);
    focus.requestFocus();
    await tester.pumpAndSettle();

    final block = painterOf(tester).blockOf(editableOf(tester))!;
    expect(block.rect, const Rect.fromLTWH(0, 0, size, size));
    expect(block.letter, ('H', hintStyle));
  });

  testWidgets('no block without the focus, over a selection or read-only', (
    tester,
  ) async {
    await pump(tester, text: 'abc');
    await tester.pumpAndSettle();
    // The painter is there before the field is first focused.
    expect(painterOf(tester).blockOf(editableOf(tester)), isNull);

    focus.requestFocus();
    await tester.pumpAndSettle();
    await place(tester, 0, 2);
    expect(painterOf(tester).blockOf(editableOf(tester)), isNull);

    await pump(tester, text: 'abc', readOnly: true);
    focus.requestFocus();
    await tester.pumpAndSettle();
    await place(tester, 1);
    expect(painterOf(tester).blockOf(editableOf(tester)), isNull);
  });

  testWidgets('a scrolled field has it on the cursor\'s row in sight', (
    tester,
  ) async {
    await pump(tester, maxLines: 3);
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'a\nb\nc\nd\ne');
    await tester.pumpAndSettle();

    final editable = editableOf(tester);
    expect(editable.offset.pixels, 2 * size);
    final block = painterOf(tester).blockOf(editable)!;
    expect(block.rect, const Rect.fromLTWH(size, 2 * size, size, size));
  });

  testWidgets('a wide letter is covered whole', (tester) async {
    await pump(tester, text: 'a界b');
    focus.requestFocus();
    await tester.pumpAndSettle();
    await place(tester, 1);

    final block = painterOf(tester).blockOf(editableOf(tester))!;
    final box = editableOf(
      tester,
    ).getBoxesForSelection(const TextSelection(baseOffset: 1, extentOffset: 2));
    expect(block.rect.left, box.single.left);
    expect(block.rect.right, box.single.right);
    expect(block.letter!.$1, '界');
  });
}
