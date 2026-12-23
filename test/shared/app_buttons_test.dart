import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/shared/app_buttons.dart';
import 'package:saqlume/shared/button_shape.dart';

void main() {
  Widget app(Widget child) => MaterialApp(
    home: Material(child: Center(child: child)),
  );

  /// The app's own buttons keep the corners of a small button, the ink and
  /// the ground under the pointer alike (task 271).
  testWidgets('a small button and its ground have small corners', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HoverGround(
              child: BlockAction(
                act: null,
                icon: Icons.close,
                tooltip: 'close',
                onPressed: () {},
              ),
            ),
            SmallButton(
              act: null,
              key: const ValueKey('small'),
              size: const Size(16, 18),
              tooltip: 'open',
              onPressed: () {},
              child: const SizedBox(),
            ),
          ],
        ),
      ),
    );
    for (final button in [
      find.byType(BlockAction),
      find.byKey(const ValueKey('small')),
    ]) {
      final ink = find.descendant(of: button, matching: find.byType(InkWell));
      expect(
        tester.widget<InkWell>(ink).borderRadius,
        smallButtonCorners,
        reason: '$button',
      );
    }
    final ground = find.descendant(
      of: find.byType(HoverGround),
      matching: find.byType(DecoratedBox),
    );
    expect(
      (tester.widget<DecoratedBox>(ground.first).decoration as BoxDecoration)
          .borderRadius,
      smallButtonCorners,
    );
    expect(tester.getSize(find.byType(BlockAction)), BlockAction.size);
    expect(
      tester.getSize(find.byKey(const ValueKey('small'))),
      const Size(16, 18),
    );
  });

  testWidgets('a control with a count is as wide as the two, as tall as any', (
    tester,
  ) async {
    var pressed = 0;
    await tester.pumpWidget(
      app(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BlockAction.sign(
              act: null,
              sign: const SizedBox(width: 12, height: 12),
              tooltip: 'filter',
              count: 12,
              onPressed: () => pressed++,
            ),
          ],
        ),
      ),
    );
    final size = tester.getSize(find.byType(BlockAction));
    expect(size.height, BlockAction.size.height);
    expect(size.width, greaterThan(BlockAction.size.width));
    await tester.tap(find.text('12'));
    expect(pressed, 1);
  });

  testWidgets('a plain press takes a press with the hand over it', (
    tester,
  ) async {
    var pressed = 0;
    Future<void> pump(VoidCallback? onPressed) => tester.pumpWidget(
      app(
        PlainPress(
          act: null,
          key: const ValueKey('press'),
          onPressed: onPressed,
          child: const SizedBox(width: 20, height: 20),
        ),
      ),
    );
    MouseCursor cursor() =>
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1)!;

    await pump(() => pressed++);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    // The whole box, not only what is drawn in it.
    await mouse.addPointer(
      location:
          tester.getTopLeft(find.byKey(const ValueKey('press'))) +
          const Offset(1, 1),
    );
    await tester.pump();
    expect(cursor(), SystemMouseCursors.click);
    await tester.tapAt(
      tester.getTopLeft(find.byKey(const ValueKey('press'))) +
          const Offset(1, 1),
    );
    expect(pressed, 1);

    await pump(null);
    expect(cursor(), SystemMouseCursors.basic);
  });
}
