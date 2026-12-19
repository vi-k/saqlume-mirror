import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/editor_links.dart';

/// The addresses of the code editors, the same as `CodeEditors.address` in
/// macos/Runner/CodeEditors.swift builds them: these are the cases of
/// `NativeControlChannelTests` (task 111).
void main() {
  String? address(
    String scheme,
    String path, {
    int? line,
    int? column,
    bool folder = false,
  }) => EditorLinks.address(
    scheme: scheme,
    path: path,
    line: line,
    column: column,
    isFolder: (_) => folder,
  )?.toString();

  test('the address names the file and its line', () {
    expect(
      address('vscode', '/Users/u/saqlume/lib/main.dart', line: 12, column: 1),
      'vscode://file/Users/u/saqlume/lib/main.dart:12:1',
    );
    expect(
      address('cursor', '/Users/u/saqlume'),
      'cursor://file/Users/u/saqlume',
    );
    expect(
      address('vscode', '/Users/u/main.dart', line: 7),
      'vscode://file/Users/u/main.dart:7',
    );
  });

  test('a % of the name stays the name: a%20b is not a b (task 111)', () {
    expect(
      address('vscode', '/Users/u/a%20b.txt', line: 2),
      'vscode://file/Users/u/a%2520b.txt:2',
    );
    expect(
      address('vscode', '/Users/u/a b.txt'),
      'vscode://file/Users/u/a%20b.txt',
    );
    expect(
      address('vscode', '/Users/u/%41.txt'),
      'vscode://file/Users/u/%2541.txt',
    );
  });

  test('a folder asks for a window of its own, a file does not', () {
    expect(
      address('cursor', '/Users/u/saqlume', folder: true),
      'cursor://file/Users/u/saqlume?windowId=_blank',
    );
    expect(
      address('vscode', '/Users/u/saqlume/lib/main.dart'),
      'vscode://file/Users/u/saqlume/lib/main.dart',
    );
    expect(
      address('vscode', '/Users/u/saqlume', line: 3, folder: true),
      'vscode://file/Users/u/saqlume:3',
    );
  });

  test('Zed is asked for no window', () {
    expect(
      address('zed', '/Users/u/saqlume', folder: true),
      'zed://file/Users/u/saqlume',
    );
    expect(
      address('zed', '/Users/u/saqlume/lib/main.dart', line: 12, column: 1),
      'zed://file/Users/u/saqlume/lib/main.dart:12:1',
    );
    expect(
      address('zed', '/Users/u/мой проект', folder: true),
      'zed://file/Users/u/%D0%BC%D0%BE%D0%B9%20%D0%BF%D1%80%D0%BE%D0%B5%D0%BA%D1%82',
    );
  });

  test('a space or a letter outside ASCII is escaped', () {
    expect(
      address('vscode', '/Users/u/мой проект/a.dart', line: 3),
      'vscode://file/Users/u/%D0%BC%D0%BE%D0%B9%20%D0%BF%D1%80%D0%BE%D0%B5%D0%BA%D1%82/a.dart:3',
    );
  });

  test('no address for what is not a place in a file', () {
    expect(address('file', '/etc/hosts'), isNull);
    expect(address('vscode', 'lib/main.dart'), isNull);
    expect(address('vscode', '/a.dart', line: 0), isNull);
    expect(address('vscode', '/a.dart', line: 3, column: 0), isNull);
  });
}
