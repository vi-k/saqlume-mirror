import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/window/stop_switcher.dart';

/// Control-Tab's list (task 166).
void main() {
  // The review of task 166: a project named longer than the window ran the
  // row off the card, «A RenderFlex overflowed by 2280 pixels».
  testWidgets('a project named longer than the window ends in an ellipsis, '
      'the name keeping its room', (tester) async {
    final long = 'W' * 240;
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        home: Scaffold(
          body: StopSwitcher(
            rows: [
              (
                stop: 'a',
                sign: const SizedBox(),
                name: 'saqlume#166',
                colour: null,
                tab: null,
                where: long,
              ),
            ],
            at: 0,
            onPick: (_) {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final name = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(StopSwitcher),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == 'saqlume#166',
        ),
      ),
    );
    expect(name.didExceedMaxLines, isFalse);
    final where = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(StopSwitcher),
        matching: find.byWidgetPredicate(
          (widget) => widget is RichText && widget.text.toPlainText() == long,
        ),
      ),
    );
    expect(where.didExceedMaxLines, isTrue);
  });

  // The second review of task 166: the name and the project took even
  // halves, and a long name beside a short project was cut with room to
  // spare.
  testWidgets('a name and a project that fit are both whole', (tester) async {
    const name = 'saqlume-epic#186 owner words delivery round';
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        home: Scaffold(
          body: StopSwitcher(
            rows: [
              (
                stop: 'a',
                sign: const SizedBox(),
                name: name,
                colour: null,
                tab: null,
                where: 'pr',
              ),
            ],
            at: 0,
            onPick: (_) {},
          ),
        ),
      ),
    );
    for (final text in [name, 'pr']) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(StopSwitcher),
          matching: find.byWidgetPredicate(
            (widget) => widget is RichText && widget.text.toPlainText() == text,
          ),
        ),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: text);
    }
  });

  // The review of task 293: one text of the name and the tab cut the tab
  // first, and two tabs of one place under a long name read the same.
  testWidgets('under a name longer than the window each tab keeps its name', (
    tester,
  ) async {
    final long = 'W' * 240;
    RenderParagraph paragraph(String text) =>
        tester.renderObject<RenderParagraph>(
          find
              .descendant(
                of: find.byType(StopSwitcher),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is RichText && widget.text.toPlainText() == text,
                ),
              )
              .first,
        );
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        home: Scaffold(
          body: StopSwitcher(
            rows: [
              for (final file in ['notes.md', 'plan.md'])
                (
                  stop: file,
                  sign: const SizedBox(),
                  name: long,
                  colour: null,
                  tab: file,
                  where: 'saqlume',
                ),
            ],
            at: 0,
            onPick: (_) {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    for (final file in ['notes.md', 'plan.md']) {
      expect(paragraph(': $file').didExceedMaxLines, isFalse, reason: file);
    }
    expect(paragraph(long).didExceedMaxLines, isTrue);
  });
}
