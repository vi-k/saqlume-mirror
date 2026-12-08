import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/job_login.dart';

void main() {
  late Directory home;

  setUp(() {
    home = Directory.systemTemp.createTempSync('saqlume-job-login-');
  });

  tearDown(() => home.deleteSync(recursive: true));

  File state(String job, String text) {
    final file = File('${home.path}/.claude/jobs/$job/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    Process.runSync('/bin/chmod', ['600', file.path]);
    return file;
  }

  Map<String, Object?> read(File file) =>
      jsonDecode(file.readAsStringSync()) as Map<String, Object?>;

  Future<JobLoginChange> change(String job, String storage) =>
      changeJobLogin(job, storage: storage, home: home.path);

  const kept = {
    'state': 'stopped',
    'name': 'enarche',
    'respawnFlags': ['--name=enarche'],
    'providerEnv': {
      'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/Users/o/.claude-auth-1',
      'ANTHROPIC_BASE_URL': 'https://example.invalid',
    },
    'sessionId': '8886f7ab-0000-4000-8000-000000000000',
    'cwd': '/work/app',
  };

  test('the login is the one variable that changes', () async {
    final file = state('8886f7ab', jsonEncode(kept));

    expect(
      await change('8886f7ab', '/Users/o/.claude-auth-2'),
      isA<JobLoginChanged>(),
    );

    final after = read(file);
    expect(after['providerEnv'], {
      'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/Users/o/.claude-auth-2',
      'ANTHROPIC_BASE_URL': 'https://example.invalid',
    });
    expect({...after}..remove('providerEnv'), {...kept}..remove('providerEnv'));
    expect(after.keys, kept.keys, reason: 'in the order Claude Code wrote');
  });

  /// Empty rather than taken out: an empty value pins the shared login, and
  /// with none the job would sign in with whatever the daemon carries.
  test('the shared login is an empty value', () async {
    final file = state('8886f7ab', jsonEncode(kept));

    await change('8886f7ab', '');

    expect(
      (read(file)['providerEnv']! as Map)['CLAUDE_SECURESTORAGE_CONFIG_DIR'],
      '',
    );
  });

  test('a job that saved no login gets one', () async {
    final file = state('8886f7ab', '{"state": "done"}');

    await change('8886f7ab', '/Users/o/.claude-auth-3');

    expect(read(file), {
      'state': 'done',
      'providerEnv': {
        'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/Users/o/.claude-auth-3',
      },
    });
  });

  test(
    'the file stays readable by the owner only, with nothing beside it',
    () async {
      final file = state('8886f7ab', jsonEncode(kept));

      await change('8886f7ab', '/Users/o/.claude-auth-2');

      expect(file.statSync().mode & 0x1ff, 0x180, reason: '0600');
      expect(
        file.parent.listSync().map((entry) => entry.uri.pathSegments.last),
        ['state.json'],
      );
    },
  );

  test('a file of another shape is left as it was', () async {
    for (final text in [
      'not json',
      '["a list"]',
      '{"providerEnv": "a word"}',
      '{"providerEnv": {"CLAUDE_CONFIG_DIR": 1}}',
      '{"pad": "${'x' * (256 * 1024)}"}',
    ]) {
      final file = state('8886f7ab', text);

      expect(
        await change('8886f7ab', '/Users/o/.claude-auth-2'),
        const JobLoginNotChanged(JobLoginTrouble.unreadable),
        reason: text.length > 60 ? 'too large' : text,
      );
      expect(file.readAsStringSync(), text);
      expect(file.parent.listSync(), hasLength(1));
    }
  });

  test('a folder it cannot write in leaves the file as it was', () async {
    final file = state('8886f7ab', jsonEncode(kept));
    Process.runSync('/bin/chmod', ['500', file.parent.path]);
    addTearDown(() => Process.runSync('/bin/chmod', ['700', file.parent.path]));

    expect(
      await change('8886f7ab', '/Users/o/.claude-auth-2'),
      const JobLoginNotChanged(JobLoginTrouble.notWritten),
    );
    expect(read(file), kept);
  });

  test('a job Claude Code no longer keeps is not made again', () async {
    expect(
      await change('8886f7ab', '/Users/o/.claude-auth-2'),
      const JobLoginNotChanged(JobLoginTrouble.gone),
    );
    expect(
      Directory('${home.path}/.claude/jobs/8886f7ab').existsSync(),
      isFalse,
    );
  });

  /// No path is made of a word that is not a job's.
  test('a word that is not a job is not asked about', () async {
    File('${home.path}/etc/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');

    expect(
      await change('../../etc', '/Users/o/.claude-auth-2'),
      const JobLoginNotChanged(JobLoginTrouble.notAJob),
    );
    expect(File('${home.path}/etc/state.json').readAsStringSync(), '{}');
  });

  test('a login that is not a path is refused', () async {
    final file = state('8886f7ab', jsonEncode(kept));

    expect(() => change('8886f7ab', 'claude-auth-2'), throwsArgumentError);
    expect(read(file), kept);
  });
}
