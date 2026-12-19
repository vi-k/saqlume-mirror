import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/agent-versions.sh` on a home of the case's own, with Claude Code
/// laid out as 2.1.349 lays itself out: `versions/2.1.349` a link to
/// `versions/bundles/2.1.349@<hash>/claude.app/Contents/MacOS/claude`.
///
/// Before it knew that layout the script took `bundles` for an old version,
/// free whenever no session ran from it, and offered to delete it — the
/// active version with it.
void main() {
  const bundle = '2.1.349@be07cd5420f5.3aeb3169';
  late Directory home;

  String versions() => '${home.path}/.local/share/claude/versions';

  void binary(String path) => File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(List.filled(64 * 1024, 1));

  void activate(String version) {
    final link = Link('${home.path}/.local/bin/claude');
    if (link.existsSync()) link.deleteSync();
    link.createSync('${versions()}/$version', recursive: true);
  }

  ProcessResult run(List<String> arguments) => Process.runSync(
    '/bin/bash',
    ['${Directory.current.path}/scripts/agent-versions.sh', ...arguments],
    environment: {
      'HOME': home.path,
      // No npm and no codex: the script asks no registry and offers no update.
      'PATH': '/usr/bin:/bin:/usr/sbin:/sbin',
      'LANG': 'en_US.UTF-8',
    },
    includeParentEnvironment: false,
  );

  List<String> summary() {
    final result = run(['--summary']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return [
      for (final line in '${result.stdout}'.split('\n'))
        if (line.trim().isNotEmpty) line,
    ];
  }

  setUp(() {
    home = Directory.systemTemp.createTempSync('agent-versions-');
    addTearDown(() => home.deleteSync(recursive: true));
    binary('${versions()}/2.1.348');
    binary('${versions()}/bundles/$bundle/claude.app/Contents/MacOS/claude');
    Link('${versions()}/2.1.349')
        .createSync('bundles/$bundle/claude.app/Contents/MacOS/claude');
  });

  test(
    'the bundles folder is no version, and the active bundle is not free',
    () {
      activate('2.1.349');

      final lines = summary();

      expect(lines, hasLength(1), reason: '$lines');
      expect(lines.single, startsWith('claude 2.1.348 '));
      expect(lines.join('\n'), isNot(contains('bundles')));
    },
  );

  test(
    'an old bundled version is free by its link, with its bundle\'s size',
    () {
      activate('2.1.348');

      final lines = summary();

      expect(lines, hasLength(1), reason: '$lines');
      final [product, version, kilobytes] = lines.single.split(' ');
      expect(product, 'claude');
      expect(version, '2.1.349');
      expect(int.parse(kilobytes), greaterThanOrEqualTo(64));
    },
  );

  test('deleting an old bundled version takes its link and its bundle, '
      'and nothing else', () {
    activate('2.1.348');

    final result = run(['--yes']);

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(
      Link('${versions()}/2.1.349').existsSync(),
      isFalse,
      reason: '${result.stdout}',
    );
    expect(Directory('${versions()}/bundles/$bundle').existsSync(), isFalse);
    expect(File('${versions()}/2.1.348').existsSync(), isTrue);
    expect(Directory('${versions()}/bundles').existsSync(), isTrue);
  });

  test('the active bundled version is never deleted', () {
    activate('2.1.349');

    final result = run(['--yes']);

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(
      File('${versions()}/bundles/$bundle/claude.app/Contents/MacOS/claude')
          .existsSync(),
      isTrue,
      reason: '${result.stdout}',
    );
    expect(Link('${versions()}/2.1.349').existsSync(), isTrue);
    expect(File('${versions()}/2.1.348').existsSync(), isFalse);
  });

  // Its alias and options before it: the guard looked for `codex exec` at
  // the start alone (review of task 111, finding 10).
  for (final (form, args) in [
    ('from the Linux package too (task 111)', 'exec'),
    ('as e, with options before it', '-m gpt-6.3-astra e'),
    // Past the 90 characters of the line the report shows (round 2).
    (
      'after options longer than the line shown',
      '-c model_reasoning_effort=high '
          '-c sandbox_workspace_write.network_access=true '
          '--add-dir /home/o/.pub-cache exec',
    ),
  ]) {
    test(
      'an update of the Codex window waits for a codex exec run $form',
      () async {
        final bin = Directory('${home.path}/bin')..createSync();
        void tool(String name, String body) {
          final file = File('${bin.path}/$name')
            ..writeAsStringSync('#!/bin/sh\n$body\n');
          Process.runSync('chmod', ['755', file.path]);
        }

        tool('codex', 'echo codex-cli 0.199.0');
        tool('npm', 'echo 0.200.0');
        final package =
            '${home.path}/.npm-global/lib/node_modules/@openai/codex/'
            'node_modules/@openai/codex-linux-x64/vendor/'
            'x86_64-unknown-linux-musl/bin/codex';
        final exec = await Process.start('/bin/bash', [
          '-c',
          'exec -a "$package $args" sleep 30',
        ]);
        addTearDown(exec.kill);
        // Until the process shows the package's path.
        for (var turn = 0; turn < 50; turn++) {
          final found = Process.runSync('pgrep', ['-f', 'codex-linux-x64']);
          if ('${found.stdout}'.contains('${exec.pid}')) break;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        final result = Process.runSync(
          '/bin/bash',
          [
            '${Directory.current.path}/scripts/agent-versions.sh',
            '--report',
            '--lang=en',
          ],
          environment: {
            'HOME': home.path,
            'PATH': '${bin.path}:/usr/bin:/bin:/usr/sbin:/sbin',
            'LANG': 'en_US.UTF-8',
          },
          includeParentEnvironment: false,
        );

        final out = '${result.stdout}${result.stderr}';
        // Another codex exec of this machine may be listed beside it.
        expect(out, contains(RegExp('PID ${exec.pid} .* codex ')), reason: out);
        expect(
          out,
          contains(
            RegExp(
              r'codex exec is running \(PID[ 0-9]* '
              '${exec.pid}',
            ),
          ),
          reason: out,
        );
      },
    );
  }
}
