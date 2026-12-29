import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SelectedContent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/held_plates.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/tracker/tracker_model.dart';

const _tickets = TrackerTypeFieldDecl(
  key: 'tickets',
  name: 'Tickets',
  kind: TrackerFieldKind.text,
  important: true,
  links: [(pattern: 'TT-{n}', address: 'https://jira.example/TT-{n}')],
);
const _mr = TrackerTypeFieldDecl(
  key: 'mr',
  name: 'MR',
  kind: TrackerFieldKind.text,
  important: true,
);

/// The links of the important fields on a task's plate (task 602), with
/// what stands round them: a choice of words, a cut, a field that fills.
void main() {
  late List<Uri> pages;
  late int opened;
  late String? chosen;

  setUp(() {
    pages = [];
    opened = 0;
    chosen = null;
  });

  final stages = GlobalKey();

  Future<void> show(
    WidgetTester tester,
    List<TrackerFieldWords> fields, {
    double width = 600,
    HeldView view = HeldView.compact,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Material(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: SelectionArea(
              onSelectionChanged: (SelectedContent? content) =>
                  chosen = content?.plainText,
              child: HeldTaskPlate((
                task: (
                  kind: HeldKind.task,
                  type: null,
                  workflow: null,
                  number: 13,
                  ref: '#13',
                  fields: fields,
                  title: 'The feed',
                  state: 'in progress',
                  pill: (_) => const SizedBox.shrink(),
                  lineState: (_) => const SizedBox.shrink(),
                  calling: false,
                  plainWork: true,
                  block: CompactBlockKind.trackerWorking,
                  open: () => opened++,
                  onAddress: pages.add,
                  routine: false,
                  routineKind: RoutineKind.periodic,
                  stages: null,
                  progress: null,
                ),
                stages: stages,
              ), view: view),
            ),
          ),
        ),
      ),
    ),
  );

  final words = find.byKey(const ValueKey('held-13'));

  /// Where the characters from [start] to [end] of the plate's words stand.
  Rect at(WidgetTester tester, int start, int end) {
    final text = tester.renderObject<RenderParagraph>(
      find.descendant(of: words, matching: find.byType(RichText)),
    );
    final box = text
        .getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
        )
        .first
        .toRect();
    return box.shift(text.localToGlobal(Offset.zero));
  }

  /// Whether a link of the plate's words is drawn as under the pointer.
  bool underlined(WidgetTester tester) {
    var found = false;
    tester.widget<Text>(words).textSpan!.visitChildren((span) {
      found |= span.style?.decoration == TextDecoration.underline;
      return !found;
    });
    return found;
  }

  for (final view in const [HeldView.full, HeldView.compact]) {
    testWidgets('the words chosen across a link stay as the pointer passes '
        'over it, ${view.name}', (tester) async {
      await show(tester, [(field: _tickets, text: 'TT-3279')], view: view);
      final link = at(tester, 0, 7);
      final mouse = await tester.startGesture(
        link.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(link.center);
      await tester.pump();
      await mouse.moveTo(at(tester, 8, 16).centerRight);
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      expect(chosen, 'TT-3279 The feed');
      expect(pages, isEmpty, reason: 'drawn across, not pressed');

      for (final place in [link.center, const Offset(300, 300)]) {
        await mouse.moveTo(place);
        // As the very next frame draws them, before anything after it puts
        // the choice back: laid out anew, the words lose it for that frame.
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: words, matching: find.byType(RichText)),
        );
        List<TextSelection>? drawn;
        tester.binding.addPostFrameCallback((_) => drawn = text.selections);
        await tester.pump();
        expect(underlined(tester), place == link.center);
        expect(drawn, [const TextSelection(baseOffset: 0, extentOffset: 16)]);
      }
    });
  }

  testWidgets('of a number cut short, what is seen opens it whole', (
    tester,
  ) async {
    await show(tester, [(field: _tickets, text: 'TT-3279')], width: 130);
    final text = tester.renderObject<RenderParagraph>(
      find.descendant(of: words, matching: find.byType(RichText)),
    );
    expect(
      text.size.width,
      lessThan(7 * HeldMeasures.titleSize),
      reason: 'cut: the test font is as wide as it is high',
    );
    await tester.tapAt(tester.getRect(words).centerLeft + const Offset(4, 0));
    await tester.pump();
    expect(pages, [Uri.parse('https://jira.example/TT-3279')]);
    expect(opened, 0);
  });

  testWidgets('a field filled under a press begun, which cuts the line, '
      'leaves the press', (tester) async {
    await show(tester, [(field: _tickets, text: 'TT-3279')], width: 420);
    final tip = find.byTooltip(
      '#13 TT-3279 !2409, !2410, !2411, !2412 The feed',
    );
    expect(
      find.ancestor(of: words, matching: find.byType(Tooltip)),
      findsNothing,
    );
    final press = await tester.startGesture(
      at(tester, 0, 7).center,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await show(tester, [
      (field: _tickets, text: 'TT-3279'),
      (field: _mr, text: '!2409, !2410, !2411, !2412'),
    ], width: 420);
    expect(tip, findsOneWidget, reason: 'cut now');
    await press.up();
    await tester.pump();
    expect(pages, [Uri.parse('https://jira.example/TT-3279')]);
    expect(opened, 0);
  });

  testWidgets('a number written into the field before the one pressed leaves '
      'the press', (tester) async {
    await show(tester, [(field: _tickets, text: 'TT-3279')]);
    final press = await tester.startGesture(
      at(tester, 0, 7).center,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await show(tester, [(field: _tickets, text: 'TT-3278, TT-3279')]);
    await press.up();
    await tester.pump();
    expect(pages, [Uri.parse('https://jira.example/TT-3279')]);
    expect(opened, 0);
  });
}
