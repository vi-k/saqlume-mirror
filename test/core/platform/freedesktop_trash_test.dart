import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/freedesktop_trash.dart';

/// The freedesktop.org Trash, as Dolphin reads it (task 111).
void main() {
  late Directory root;
  late FreedesktopTrash trash;

  setUp(() {
    root = Directory.systemTemp.createTempSync('trash');
    trash = FreedesktopTrash(
      dataHome: '${root.path}/share',
      now: () => DateTime(2026, 12, 18, 9, 5, 7),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('a file goes under files with its info beside it', () {
    final file = File('${root.path}/my notes.txt')..writeAsStringSync('x');
    trash.move(file.path);

    expect(file.existsSync(), isFalse);
    expect(File('${trash.root}/files/my notes.txt').readAsStringSync(), 'x');
    expect(
      File('${trash.root}/info/my notes.txt.trashinfo').readAsStringSync(),
      '[Trash Info]\nPath=${Uri(path: file.path).path}\n'
      'DeletionDate=2026-12-18T09:05:07\n',
    );
    expect(Uri(path: file.path).path, contains('my%20notes.txt'));
  });

  test(
    'a % of the name stays the name: a%20b comes back as a%20b (task 111)',
    () {
      final file = File('${root.path}/a%20b.txt')..writeAsStringSync('x');
      trash.move(file.path);

      final info = File('${trash.root}/info/a%20b.txt.trashinfo')
          .readAsStringSync();
      final path = RegExp(r'Path=(.*)').firstMatch(info)![1]!;
      expect(Uri.decodeComponent(path), file.path);
    },
  );

  test('a second of the same name takes the next one; a folder goes whole', () {
    for (var i = 0; i < 2; i++) {
      final folder = Directory('${root.path}/a/.tracker')
        ..createSync(recursive: true);
      File('${folder.path}/t.md').writeAsStringSync('$i');
      trash.move(folder.path);
    }
    expect(File('${trash.root}/files/.tracker/t.md').readAsStringSync(), '0');
    expect(File('${trash.root}/files/.tracker.2/t.md').readAsStringSync(), '1');
    expect(
      File('${trash.root}/info/.tracker.2.trashinfo').existsSync(),
      isTrue,
    );
  });

  test('nothing there is refused and leaves no info behind', () {
    expect(
      () => trash.move('${root.path}/none'),
      throwsA(isA<FileSystemException>()),
    );
    expect(Directory('${trash.root}/info').existsSync(), isFalse);
  });
}
