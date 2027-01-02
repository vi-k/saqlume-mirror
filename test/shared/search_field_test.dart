import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/search_field.dart';

/// One search with a field on either side of the window (task 662).
void main() {
  testWidgets('words typed in one field stand in the other, and the one typed '
      'in keeps its caret', (tester) async {
    final words = ValueNotifier('');
    addTearDown(words.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: words,
            builder: (context, _) => Column(
              children: [
                for (final side in ['left', 'right'])
                  SearchField(
                    name: side,
                    style: null,
                    takesKeys: false,
                    initial: words.value,
                    onChanged: (typed) => words.value = typed,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    EditableText field(String side) => tester.widget(
      find.descendant(
        of: find.byKey(ValueKey('$side-field')),
        matching: find.byType(EditableText),
      ),
    );
    await tester.showKeyboard(find.byKey(const ValueKey('left-field')));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'crash',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(field('right').controller.text, 'crash');
    expect(field('left').controller.selection.baseOffset, 2);

    words.value = '';
    await tester.pump();
    expect(field('left').controller.text, '');
    expect(field('right').controller.text, '');
  });
}
