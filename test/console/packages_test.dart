import 'dart:convert';
import 'dart:io';

import 'package:flutter_pty2/flutter_pty2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

// The console's two packages: xterm2 is the fork kept in this repository, with
// the Saqlume changes in it, and flutter_pty2 comes from pub.dev as it is.

void main() {
  test('xterm2 is the fork in packages/xterm2', () {
    // `flutter test` runs from the package root, where pub wrote this file.
    final config = jsonDecode(
      File('.dart_tool/package_config.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final packages = (config['packages']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final rootOf = {
      for (final package in packages) package['name']: package['rootUri'],
    };
    expect(rootOf['xterm2'], '../packages/xterm2');
    expect(rootOf['flutter_pty2'], endsWith('/flutter_pty2-2.0.0'));

    final terminal = Terminal();
    terminal.write('saqlume');
    expect(terminal.buffer.lines[0].getText(), 'saqlume');
  });

  test('flutter_pty2 is there beside it', () {
    const size = PtySize(columns: 80, rows: 24);
    size.validate();
    const PtyEnvironment.replace({'TERM': 'xterm-256color'}).validate();
    expect(size.columns, 80);
  });
}
