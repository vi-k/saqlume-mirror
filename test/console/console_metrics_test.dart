import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:xterm2/xterm.dart';

void main() {
  // Within the 800×600 test surface, which a larger box would be cut to.
  for (final size in const [Size(720, 600), Size(797, 457), Size(333, 211)]) {
    testWidgets('the grid of $size is the one TerminalView lays out', (
      tester,
    ) async {
      final terminal = Terminal();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: size,
              child: TerminalView(
                terminal,
                theme: consoleTheme(Brightness.light),
                textStyle: consoleTextStyle,
              ),
            ),
          ),
        ),
      );

      final grid = consoleGrid(size);
      expect(
        (grid.columns, grid.rows),
        (terminal.viewWidth, terminal.viewHeight),
      );
      expect(
        (terminal.viewWidth, terminal.viewHeight),
        isNot((80, 24)),
        reason: 'the view laid the terminal out, not left it as it was made',
      );
    });
  }

  test('a size with no room for a cell still holds one', () {
    final grid = consoleGrid(const Size(3, 2));

    expect((grid.columns, grid.rows), (1, 1));
  });
}
