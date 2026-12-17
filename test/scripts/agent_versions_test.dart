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
}
