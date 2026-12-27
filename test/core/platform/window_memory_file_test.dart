import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';

/// What the window remembers on Linux, one file written one write at a
/// time (task 111, design §3).
void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('memory'));
  tearDown(() => root.deleteSync(recursive: true));

  test('quick changes end with the latest of every key on the disk', () async {
    final memory = WindowMemoryFile('${root.path}/saqlume/window.json');
    final writes = [
      memory.set(WindowMemoryFile.layout, 'one'),
      memory.set(WindowMemoryFile.theme, 'dark'),
      memory.set(WindowMemoryFile.layout, 'two'),
      memory.set(WindowMemoryFile.size, {'width': 1200, 'height': 760}),
    ];
    await Future.wait(writes);

    final json = jsonDecode(File(memory.path).readAsStringSync());
    expect(json, {
      'windowLayout': 'two',
      'theme': 'dark',
      'windowSize': {'width': 1200, 'height': 760},
    });
    expect(
      root.listSync(recursive: true).whereType<File>().map((f) => f.path),
      [memory.path],
      reason: 'no staged file stays',
    );

    final again = WindowMemoryFile(memory.path);
    expect(again.string(WindowMemoryFile.layout), 'two');
    expect(again.flag(WindowMemoryFile.madeUpCharts), isFalse);
  });

  test('a file that is not the window\'s reads as nothing remembered', () {
    final file = File('${root.path}/window.json')..writeAsStringSync('[1, 2');
    expect(WindowMemoryFile(file.path).string(WindowMemoryFile.layout), isNull);
    file.writeAsStringSync('[1, 2]');
    expect(WindowMemoryFile(file.path).string(WindowMemoryFile.layout), isNull);
  });

  /// Empty and not read are not the same: the settings file would take the
  /// defaults of an unread memory for the owner's choice (task 561).
  test('a file the disk does not give is not written over', () async {
    final file = File('${root.path}/window.json')
      ..writeAsStringSync('{"windowLayout": "kept"}');
    Process.runSync('chmod', ['000', file.path]);
    final memory = WindowMemoryFile(file.path);
    expect(
      () => memory.kept(WindowMemoryFile.layout),
      throwsA(isA<FileSystemException>()),
    );
    await memory.set(WindowMemoryFile.theme, 'dark');
    expect(memory.string(WindowMemoryFile.theme), 'dark');
    Process.runSync('chmod', ['600', file.path]);
    expect(file.readAsStringSync(), '{"windowLayout": "kept"}');
    expect(WindowMemoryFile(file.path).kept(WindowMemoryFile.layout), 'kept');

    final none = WindowMemoryFile('${root.path}/none.json');
    expect(none.kept(WindowMemoryFile.layout), isNull);
    file.writeAsStringSync('[1, 2');
    expect(WindowMemoryFile(file.path).kept(WindowMemoryFile.layout), isNull);
  });

  test('the size reads back whole, or not at all', () async {
    final path = '${root.path}/window.json';
    await WindowMemoryFile(path)
        .set(WindowMemoryFile.size, {'width': 1200, 'height': 760.5});
    expect(WindowMemoryFile(path).windowSize, (width: 1200.0, height: 760.5));
    for (final odd in [
      {'width': 1200},
      {'width': 100, 'height': 700},
      {'width': '1200', 'height': 700},
      'big',
    ]) {
      await WindowMemoryFile(path).set(WindowMemoryFile.size, odd);
      expect(WindowMemoryFile(path).windowSize, isNull, reason: '$odd');
    }
  });

  test('the file lies under XDG_CONFIG_HOME, or ~/.config', () {
    expect(
      WindowMemoryFile.of({'HOME': '/home/a'}).path,
      '/home/a/.config/saqlume/window.json',
    );
    expect(
      WindowMemoryFile.of({'HOME': '/home/a', 'XDG_CONFIG_HOME': '/c'}).path,
      '/c/saqlume/window.json',
    );
  });
}
