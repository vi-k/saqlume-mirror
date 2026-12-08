import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/panel/block_menu.dart';
import 'package:saqlume/panel/compact_block.dart';

void main() {
  // The owner on 2026-11-30: «разделительную полосу в меню файла не видно.
  // обычно она у нас другого цвета. чтобы такое не повторялось, сделай это
  // единым решением для всего приложения».
  for (final (name, theme) in [
    ('light', saqlumeTheme),
    ('dark', saqlumeDarkTheme),
  ]) {
    testWidgets('a Divider that names no colour is the menus\' rule ($name)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Material(child: Column(children: [Divider()])),
        ),
      );
      final line =
          tester
                  .widget<Container>(
                    find.descendant(
                      of: find.byType(Divider),
                      matching: find.byType(Container),
                    ),
                  )
                  .decoration!
              as BoxDecoration;
      final side = (line.border! as Border).bottom;
      expect(side.color, panelRule(theme));
      expect(side.width, 1);
      expect(tester.getSize(find.byType(Divider)).height, 9);
      final menuRule = panelMenuDivider(theme) as Divider;
      expect(menuRule.color, side.color);
    });
  }
}
