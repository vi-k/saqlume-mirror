import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/tracker/tracker_plate_turns.dart';

void main() {
  // What stands on a plate is read under a key of its item's own: one item on
  // two plates at once, the one waiting and the one come, would be an error.
  testWidgets('items come, go and move while their plates wait to turn', (
    tester,
  ) async {
    final turns = TrackerPlateTurns();
    final keys = [for (var n = 0; n < 301; n++) GlobalKey()];
    Future<void> show(HeldView view, List<int> items) => tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          child: Wrap(
            children: [
              for (final (order, n) in items.indexed)
                TrackerPlateTurn(
                  key: ValueKey(n),
                  turns: turns,
                  order: order,
                  view: view,
                  child: SizedBox(
                    key: keys[n],
                    width: double.infinity,
                    height: 24,
                    child: Text('$n ${view.name}'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    int drawn(HeldView view) =>
        find.textContaining(' ${view.name}').evaluate().length;

    final items = [for (var n = 0; n < 300; n++) n];
    await show(HeldView.compact, items);
    await show(HeldView.full, items);
    expect(find.text('0 full'), findsOneWidget);
    expect(drawn(HeldView.compact), greaterThan(200));

    // One gone from the top, one new there, and the last moved up.
    final others = [300, 299, ...items.sublist(1, 299)];
    await show(HeldView.full, others);
    expect(drawn(HeldView.compact), greaterThan(100));

    // Turned back half way: those that waited are as they should be.
    await show(HeldView.compact, others);
    await tester.pumpAndSettle();
    expect(drawn(HeldView.compact), 300);

    await show(HeldView.line, others);
    await tester.pumpAndSettle();
    expect(drawn(HeldView.line), 300);

    // The board gone with plates still waiting.
    await show(HeldView.full, others);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
