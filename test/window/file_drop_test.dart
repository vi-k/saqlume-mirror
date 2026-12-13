import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/window/file_drop.dart';

void main() {
  // Task 282: the centre's IndexedStack keeps History laid out under a
  // task's tab, and its prompt, the smaller zone, took the file let go over
  // the comment.
  testWidgets('a zone hidden in an IndexedStack takes no files', (
    tester,
  ) async {
    final shown = <List<String>>[];
    final hidden = <List<String>>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: IndexedStack(
          index: 0,
          children: [
            FileDrop(onDrop: shown.add, child: const SizedBox.expand()),
            Align(
              alignment: Alignment.topLeft,
              child: FileDrop(
                onDrop: hidden.add,
                child: const SizedBox(width: 100, height: 100),
              ),
            ),
          ],
        ),
      ),
    );

    expect(FileDrop.drop(['/a.png'], const Offset(10, 10)), isTrue);
    expect(hidden, isEmpty);
    expect(shown, [
      ['/a.png'],
    ]);
  });
}
