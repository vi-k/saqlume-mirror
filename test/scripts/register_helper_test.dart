import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/register-helper.py` against a Dart VM of the case's own: a small
/// program with an `AppController` like the window's, so that what the script
/// asks of the VM service is answered by the service and not by the case.
/// `ioreg`, which the script asks about the lid, is the case's own too: the
/// lid of the Mac the cases run on is none of their business.
void main() {
  late Directory root;

  void lid({required bool closed}) =>
      File('${root.path}/ioreg').writeAsStringSync('''
#!/bin/bash
echo '    "AppleClamshellState" = ${closed ? 'Yes' : 'No'}'
''');

  setUp(() {
    root = Directory.systemTemp.createTempSync('register-helper-');
    addTearDown(() => root.deleteSync(recursive: true));
    lid(closed: false);
    Process.runSync('chmod', ['+x', '${root.path}/ioreg']);
    File('${root.path}/app_controller.dart').writeAsStringSync(r'''
import 'dart:io';

class AppController {
  AppController(this.speaksToHost, this.name);
  final bool speaksToHost;
  final String name;
  bool _registeringHelper = false;
  Future<void> registerHelper() async {
    _registeringHelper = true;
    File('$name.called').writeAsStringSync('$_registeringHelper');
  }
}
''');
    File('${root.path}/main.dart').writeAsStringSync('''
import 'dart:async';
import 'app_controller.dart';

late List<AppController> held;
void main() {
  held = [AppController(false, 'panel'), AppController(true, 'window')];
  Timer.periodic(const Duration(seconds: 1), (_) => held.length);
  print('up');
}
''');
  });

  Future<File> window() async {
    final log = File('${root.path}/window.log');
    // An address of a window that is gone stands before the living one.
    log.writeAsStringSync('listening on http://127.0.0.1:1/gone=/\n');
    final app = await Process.start('dart', [
      '--enable-vm-service=0',
      '${root.path}/main.dart',
    ], workingDirectory: root.path);
    addTearDown(() async {
      app.kill();
      await app.exitCode;
    });
    final lines = app.stdout.transform(utf8.decoder);
    lines.listen((text) => log.writeAsStringSync(text, mode: FileMode.append));
    app.stderr.drain<void>().ignore();
    return log;
  }

  Future<ProcessResult> register(
    String log, {
    List<String> flags = const [],
    int ready = 20,
  }) => Process.run(
    'python3',
    ['scripts/register-helper.py', ...flags],
    environment: {
      'SAQLUME_APP_LOG': log,
      'SAQLUME_REGISTER_READY': '$ready',
      'SAQLUME_IOREG': '${root.path}/ioreg',
    },
  );

  test('the controller that speaks to the host is asked, once', () async {
    final log = await window();

    final check = await register(log.path, flags: ['--check']);
    expect(check.exitCode, 0, reason: '${check.stderr}');
    expect(File('${root.path}/window.called').existsSync(), isFalse);

    final result = await register(log.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(File('${root.path}/window.called').existsSync(), isTrue);
    expect(File('${root.path}/panel.called').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 2)));

  // A helper restarted with the lid closed drops the sleep hold.
  test('nothing is asked of the window while the lid is closed', () async {
    final log = await window();
    // The window can be asked: the lid alone is what stops the registration.
    final check = await register(log.path, flags: ['--check']);
    expect(check.exitCode, 0, reason: '${check.stderr}');

    lid(closed: true);
    for (final flags in [
      ['--check'],
      <String>[],
    ]) {
      final result = await register(log.path, flags: flags);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('the lid is closed'));
    }
    expect(File('${root.path}/window.called').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a window that cannot be asked is said to be so', () async {
    final result = await register(
      '${root.path}/none.log',
      flags: ['--check'],
      ready: 0,
    );
    expect(result.exitCode, 1);
    expect(result.stderr, contains('no app log to read the VM address from'));
  });
}
