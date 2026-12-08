import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/window/edit_menu.dart';

/// «Edit» in the menu bar does what its key does wherever the focus is. In a
/// text field that is the field's own editing; the console's is in
/// console_view_test.dart.
void main() {
  testWidgets('in a text field each item is the field\'s own', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.setData' =>
          clipboard = (call.arguments as Map)['text'] as String?,
        'Clipboard.getData' => <String, Object?>{'text': clipboard},
        'Clipboard.hasStrings' => <String, Object?>{'value': clipboard != null},
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final field = TextEditingController(text: 'a name');
    addTearDown(field.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(child: TextField(controller: field, autofocus: true)),
      ),
    );
    await tester.pump();

    expect(editFromMenu('selectAll'), isTrue);
    await tester.pump();
    expect(
      field.selection,
      const TextSelection(baseOffset: 0, extentOffset: 6),
    );

    expect(editFromMenu('copy'), isTrue);
    await tester.pump();
    expect(clipboard, 'a name');

    expect(editFromMenu('cut'), isTrue);
    await tester.pumpAndSettle();
    expect(field.text, isEmpty);

    expect(editFromMenu('paste'), isTrue);
    await tester.pumpAndSettle();
    expect(field.text, 'a name');
  });

  testWidgets('with nothing to answer it, an item does nothing', (
    tester,
  ) async {
    expect(editFromMenu('copy'), isFalse, reason: 'no focus at all');

    await tester.pumpWidget(
      const MaterialApp(home: Material(child: TextField(autofocus: true))),
    );
    await tester.pump();
    expect(
      editFromMenu('telescope'),
      isFalse,
      reason: 'a name this build lacks',
    );
    expect(editFromMenu('find'), isFalse, reason: 'nothing here finds');
    expect(editFromMenu('findNext'), isFalse, reason: 'nothing here finds');
  });
}
