import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/window/agent_versions.dart';

/// What the case's script answers, and what it was asked.
class FakeScript {
  String summary = '';
  int exitCode = 0;
  final asked = <List<String>>[];

  Future<ProcessResult> call(String executable, List<String> arguments) async {
    asked.add([executable, ...arguments]);
    return ProcessResult(0, exitCode, summary, '');
  }
}

void main() {
  test('the summary reads a line a version, in bytes, and skips the rest', () {
    expect(
      parseFreeVersions(
        'claude 2.1.318 312108\n'
        'codex-server 0.166.0 400\n'
        'Свободные старые версии:\n'
        'claude 2.1.317 many\n'
        '\n',
      ),
      const [
        FreeVersion(product: 'claude', version: '2.1.318', bytes: 319598592),
        FreeVersion(product: 'codex-server', version: '0.166.0', bytes: 409600),
      ],
    );
  });

  test('asks the bundle\'s script for its summary and says what it found, '
      'once', () async {
    final script = FakeScript()..summary = 'claude 2.1.318 312108\n';
    final versions = AgentVersions(
      script: '/Apps/saqlume.app/Contents/Resources/agent-versions.sh',
      run: script.call,
    );
    addTearDown(versions.dispose);
    var told = 0;
    versions.addListener(() => told++);

    await versions.refresh();
    await versions.refresh();

    expect(script.asked.first, [
      '/bin/bash',
      '/Apps/saqlume.app/Contents/Resources/agent-versions.sh',
      '--summary',
    ]);
    expect(versions.free.single.version, '2.1.318');
    expect(versions.bytes, 312108 * 1024);
    expect(told, 1, reason: 'the same answer twice is one change');
  });

  test('a script that fails says nothing is free', () async {
    final script = FakeScript()..summary = 'claude 2.1.318 312108\n';
    final versions = AgentVersions(script: '/s.sh', run: script.call);
    addTearDown(versions.dispose);
    await versions.refresh();

    script.exitCode = 2;
    await versions.refresh();

    expect(versions.free, isEmpty);
  });

  test('asks every ten minutes, and every fifteen seconds for five minutes '
      'after the script ran in a terminal', () {
    fakeAsync((async) {
      final script = FakeScript();
      final versions = AgentVersions(script: '/s.sh', run: script.call)
        ..start();
      async.flushMicrotasks();
      expect(script.asked, hasLength(1));

      async.elapse(const Duration(minutes: 10));
      expect(script.asked, hasLength(2));

      versions.lookSoon();
      async.elapse(const Duration(seconds: 15));
      expect(script.asked, hasLength(3));
      async.elapse(const Duration(minutes: 5));
      final afterSoon = script.asked.length;
      // Twenty in the five minutes, from 0:15 to 5:00 after the word.
      expect(afterSoon, 2 + 20);
      async.elapse(const Duration(minutes: 4));
      expect(script.asked, hasLength(afterSoon), reason: 'the burst is over');
      versions.dispose();
    });
  });
}
