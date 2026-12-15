import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_dialog.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';

import '../support/selected_words.dart';

/// How big a dialog gets, held to what the owner asked for.
///
/// The insets were set for the narrow panel. In the one window a dialog with a
/// paragraph in it spread to the edges of a 1400-point window and nearly to its
/// bottom, and the owner called them «very long». A dialog is now as wide as a
/// line that reads comfortably, and a body taller than that scrolls.
void main() {
  /// [paragraphs] long paragraphs and [lines] short lines in a dialog over a
  /// window of [window], opened with [theme].
  Future<void> open(
    WidgetTester tester, {
    required Size window,
    required ThemeData theme,
    int paragraphs = 1,
    int lines = 0,
    VoidCallback? onCancel,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AppDialog(
                  title: 'Stop the session?',
                  actions: [
                    TextButton(
                      onPressed: onCancel ?? () {},
                      child: const Text('Cancel'),
                    ),
                  ],
                  children: [
                    for (var index = 0; index < paragraphs; index += 1)
                      Text('The session has three processes. ' * 30),
                    for (var index = 0; index < lines; index += 1)
                      Text('line $index'),
                  ],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Size surface(WidgetTester tester) => tester.getSize(
    find
        .descendant(of: find.byType(Dialog), matching: find.byType(Material))
        .first,
  );

  for (final (name, theme) in [
    ('panel', saqlumeTheme),
    ('desktop', dashboardLightTheme),
  ]) {
    testWidgets('a paragraph does not stretch a $name dialog across the '
        'window', (tester) async {
      await open(tester, window: const Size(1400, 900), theme: theme);

      expect(surface(tester).width, AppDialog.maxWidth);
    });

    testWidgets('a long $name dialog stops short of the window and scrolls', (
      tester,
    ) async {
      await open(
        tester,
        window: const Size(1400, 900),
        theme: theme,
        paragraphs: 3,
        lines: 40,
      );

      expect(surface(tester).height, AppDialog.maxHeight);
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scroll.position.maxScrollExtent, greaterThan(0));
    });
  }

  /// The task of 2026-11-06, «добавь выделение текста во всех диалоговых
  /// окнах»: one drag selects from the title into the body, as in the
  /// panel's cards, and the buttons stay out of it and still press.
  for (final (name, theme, window) in [
    ('panel', saqlumeTheme, const Size(280, 620)),
    ('desktop', dashboardLightTheme, const Size(1400, 900)),
  ]) {
    testWidgets('a drag selects a $name dialog from its title into its body', (
      tester,
    ) async {
      var cancelled = 0;
      await open(
        tester,
        window: window,
        theme: theme,
        lines: 1,
        onCancel: () => cancelled += 1,
      );
      RenderParagraph paragraph(String text) =>
          tester.renderObject<RenderParagraph>(
            find
                .descendant(
                  of: find.text(text),
                  matching: find.byType(RichText),
                )
                .first,
          );
      final title = paragraph('Stop the session?');
      final body = paragraph('line 0');
      final cancel = paragraph('Cancel');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      final from = tester.getTopLeft(find.text('Stop the session?'));
      final to = tester.getBottomRight(find.text('line 0'));
      await mouse.down(from + const Offset(1, 2));
      await tester.pump();
      await mouse.moveTo(to - const Offset(1, 2));
      await tester.pump();
      await mouse.up();
      await tester.pump();

      expect(title.selections, isNotEmpty);
      expect(body.selections, isNotEmpty);
      expect(cancel.selections, isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(cancelled, 1);
    });
  }

  /// Task 363: the title ran on into the body, and the lines of the body,
  /// which scrolls, into one another.
  testWidgets('a dialog is copied as it stands, a line each', (tester) async {
    await open(
      tester,
      window: const Size(1400, 900),
      theme: dashboardLightTheme,
      paragraphs: 0,
      lines: 3,
    );
    expect(
      await copiedWhole(tester, find.text('line 0')),
      'Stop the session?\nline 0\nline 1\nline 2',
    );
    final from = tester.getTopLeft(find.text('Stop the session?'));
    final to = tester.getTopRight(find.text('line 1'));
    for (final (from, to) in [
      (from + const Offset(1, 2), to + const Offset(-1, 5)),
      (to + const Offset(-1, 5), from + const Offset(1, 2)),
    ]) {
      expect(
        await copiedByDrag(tester, find.text('line 0'), from: from, to: to),
        'Stop the session?\nline 0\nline 1',
      );
    }
  });

  testWidgets('in the narrow panel a dialog still takes the panel', (
    tester,
  ) async {
    await open(tester, window: const Size(280, 620), theme: saqlumeTheme);

    expect(surface(tester).width, 260);
  });
}
