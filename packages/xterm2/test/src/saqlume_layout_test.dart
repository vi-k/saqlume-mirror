import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

// Saqlume: F14. A resize of the view that ends the program's synchronized
// output (mode 2026) mid-frame, as Claude Code's console met it on
// 2026-11-15: the terminal told the view of it inside the view's own layout.

void main() {
  testWidgets(
    'a view resized under synchronized output lays out once, with no error',
    (tester) async {
      final terminal = Terminal();
      Widget at(double width) => MaterialApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: 200,
                child: TerminalView(terminal),
              ),
            ),
          );
      await tester.pumpWidget(at(400));
      final before = terminal.viewWidth;
      terminal.write('\x1b[?2026hhalf a frame');
      expect(terminal.synchronizedUpdateMode, isTrue);

      await tester.pumpWidget(at(300));

      expect(tester.takeException(), isNull);
      expect(terminal.viewWidth, lessThan(before));
      expect(terminal.synchronizedUpdateMode, isFalse);
      expect(
        tester.binding.hasScheduledFrame,
        isFalse,
        reason: 'the layout that resized it was the one it needed',
      );
    },
  );
}
