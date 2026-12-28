import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/shared/anchored_card.dart';

void main() {
  const card = ValueKey('the-card');
  const region = ValueKey('the-region');

  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(790, 590));
    addTearDown(mouse.removePointer);
    return mouse;
  }

  // Task 322: a card left where the words were once the list moved them
  // would stand over other words.
  testWidgets('a scroll of the list closes the card', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              const SizedBox(height: 300),
              AnchoredCard(
                of: 'words',
                region: region,
                card: (_) => const SizedBox(key: card, height: 40),
                child: const SizedBox(
                  key: ValueKey('words'),
                  width: 100,
                  height: 20,
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(find.byKey(const ValueKey('words'))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(card), findsOneWidget);

    scroll.jumpTo(50);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(card), findsNothing);
  });

  testWidgets('pointer.card_wait and pointer.card_linger hold the card as '
      'long as they say', (tester) async {
    const words = ValueKey('words');
    await tester.pumpWidget(
      WindowValuesScope(
        values: WindowValues.fromJson({
          'pointer.card_wait': 1000,
          'pointer.card_linger': 800,
        })!,
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: AnchoredCard(
                of: 'words',
                region: region,
                card: (_) => const SizedBox(key: card, height: 40),
                child: const SizedBox(key: words, width: 100, height: 20),
              ),
            ),
          ),
        ),
      ),
    );
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(find.byKey(words)));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byKey(card), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(card), findsOneWidget);
    await pointer.moveTo(const Offset(790, 590));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(card), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byKey(card), findsNothing);
  });

  // Task 483: the list of the changes is at the window's right edge, and a
  // card over its rows hid the ones beside.
  for (final (where, alignment) in [
    ('right of its anchor', Alignment.centerLeft),
    ('left of it at the right edge', Alignment.centerRight),
  ]) {
    testWidgets('a card beside stands $where', (tester) async {
      const words = ValueKey('words');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: alignment,
              child: AnchoredCard(
                of: 'words',
                region: region,
                beside: true,
                card: (_) => const SizedBox(key: card, width: 300, height: 40),
                child: const SizedBox(key: words, width: 100, height: 20),
              ),
            ),
          ),
        ),
      );
      final pointer = await mouse(tester);
      await pointer.moveTo(tester.getCenter(find.byKey(words)));
      await tester.pump(const Duration(milliseconds: 300));
      final anchor = tester.getRect(find.byKey(words));
      final shown = tester.getRect(find.byKey(card));
      if (alignment == Alignment.centerLeft) {
        expect(shown.left, greaterThanOrEqualTo(anchor.right));
      } else {
        expect(shown.right, lessThanOrEqualTo(anchor.left));
      }
    });
  }

  // Task 322: the stage's card over the plate under the pointer, its
  // neighbour's at once, with no new wait.
  testWidgets('the card stands over its anchor and follows it at once', (
    tester,
  ) async {
    final plates = [GlobalKey(), GlobalKey()];
    final under = ValueNotifier<int>(0);
    addTearDown(under.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: AnchoredCard(
              of: 'strip',
              region: region,
              anchor: () => plates[under.value],
              refresh: under,
              card: (_) => Text('card ${under.value}', key: card),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, plate) in plates.indexed)
                    MouseRegion(
                      onEnter: (_) => under.value = i,
                      child: SizedBox(key: plate, width: 100, height: 20),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(find.byKey(plates[0])));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(card), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('card 0'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(card)).dx,
      tester.getTopLeft(find.byKey(plates[0])).dx,
    );

    await pointer.moveTo(tester.getCenter(find.byKey(plates[1])));
    await tester.pump();
    expect(find.text('card 1'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(card)).dx,
      tester.getTopLeft(find.byKey(plates[1])).dx,
    );
    expect(
      tester.getBottomLeft(find.byKey(card)).dy,
      tester.getTopLeft(find.byKey(plates[1])).dy,
    );

    // Off both, it closes.
    await pointer.moveTo(const Offset(790, 10));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(card), findsNothing);
  });
}
