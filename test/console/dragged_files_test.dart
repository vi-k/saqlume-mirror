import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_file_drop.dart';
import 'package:saqlume/console/dragged_files.dart';
import 'package:saqlume/window/file_drop.dart';

void main() {
  test('a path in the folder goes from it, one out of it whole, the shell '
      'reading each as one word, a space after the last', () {
    expect(
      droppedPaths([
        '/work/app/lib/main.dart',
        '/work/app/my notes.md',
        '/other/x.txt',
      ], folder: '/work/app'),
      r'lib/main.dart my\ notes.md /other/x.txt ',
    );
    // The folder itself and a neighbour named after it go whole.
    expect(
      droppedPaths(['/work/app', '/work/apple/x'], folder: '/work/app/'),
      '/work/app /work/apple/x ',
    );
    expect(droppedPaths(['/a/b'], folder: null), '/a/b ');
  });

  testWidgets('a console takes files from the Finder as it takes rows', (
    tester,
  ) async {
    final pasted = <String>[];
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ConsoleFileDrop(
          folder: () => '/work/app',
          onPaste: pasted.add,
          child: const SizedBox.expand(),
        ),
      ),
    );
    expect(FileDrop.drop(['/work/app/a.md'], const Offset(10, 10)), isTrue);
    expect(pasted, ['a.md ']);
  });
}
