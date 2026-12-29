import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/outside_queue_answer.dart';

/// The format and the command `README.md` gives for a queue kept elsewhere
/// (task 604), as they stand there and in its translation: read by the parser
/// the window reads with.
void main() {
  String block(String file, String heading, String language) {
    final text = File(file).readAsStringSync();
    final section = text.substring(text.indexOf('### $heading\n'));
    final from = section.indexOf('```$language\n') + language.length + 4;
    return section.substring(from, section.indexOf('\n```', from));
  }

  String english(String language) =>
      block('README.md', 'Queues kept elsewhere', language);

  test('the translation gives the same format and command', () {
    for (final language in ['json', 'python']) {
      expect(
        block('README.ru.md', 'Внешние очереди', language),
        english(language),
      );
    }
  });

  test('the format is what the window reads', () {
    final answer = OutsideAnswer.read(english('json'));
    final job = answer.running.single;
    expect((job.id, job.title, job.place), ('82', 'make test', 'mac2'));
    expect(job.sent, DateTime.utc(2026, 12, 29, 9, 2, 11));
    expect((job.session!.agent, job.session!.name), ('claude', 'app-12'));
    expect(answer.waiting.single.anyPlace, isTrue);
    expect(answer.places, hasLength(2));
    expect(answer.moreWaiting, isFalse);
  });

  test('the command prints it, and ends with 75 when there is no folder', () {
    final home = Directory.systemTemp.createTempSync('outside-readme');
    addTearDown(() => home.deleteSync(recursive: true));
    final script = File('${home.path}/queue.py')
      ..writeAsStringSync(english('python'));
    ProcessResult run() => Process.runSync(
      '/usr/bin/env',
      ['python3', script.path],
      environment: {'HOME': home.path},
      stdoutEncoding: utf8,
    );

    final away = run();
    expect(away.exitCode, 75);
    expect(away.stderr, contains('not connected'));

    for (final (name, folder, text, at) in [
      ('7', 'run', 'make test\n', 1),
      ('9', 'wait', 'make bench\nsecond line\n', 2),
      ('8', 'wait', '', 3),
    ]) {
      File('${home.path}/jobs/$folder/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync(text)
        ..setLastModifiedSync(DateTime.utc(2026, 12, 29, 9, at));
    }
    final said = run();
    expect(said.exitCode, 0, reason: '${said.stderr}');
    final answer = OutsideAnswer.read(said.stdout as String);
    expect(answer.running.single.title, 'make test');
    expect(answer.running.single.sent, DateTime.utc(2026, 12, 29, 9, 1));
    expect(
      [for (final job in answer.waiting) (job.id, job.title)],
      [('9', 'make bench'), ('8', '8')],
    );
  });
}
