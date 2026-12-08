import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/check_cache.sh` splits the code into the parts `scripts/check.sh`
/// checks, so that a run of the same code skips what passed before. These
/// cases stand a repository of their own with one file of each kind and ask
/// which parts a change touches: a TLA+ model belongs to a part only when that
/// part's code names its folder on a line that is not a `//` comment, so a
/// change to a model nobody reads checks nothing, and one to a model a test
/// reads checks that test.
///
/// The models here are made up: a real model's name in these strings would
/// make this file its reader in the real tree.
void main() {
  final script = File('scripts/check_cache.sh').absolute.path;
  late Directory root;

  void write(String path, String text) {
    File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  Future<void> git(List<String> arguments) async {
    final result = await Process.run(
      'git',
      arguments,
      workingDirectory: root.path,
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  /// The fingerprints of the parts, by name, of the working tree as it is;
  /// `path` goes first in PATH, and `locale` is LC_ALL.
  Future<Map<String, String>> fingerprints({
    String? path,
    String? locale,
  }) async {
    final result = await Process.run(
      'bash',
      [
        '-c',
        r'''
        set -u
        source "$1"
        check_fingerprints
        printf '%s|%s|%s\n' "${CHECK_FINGERPRINT_swift}" "${CHECK_FINGERPRINT_dart}" "${CHECK_FINGERPRINT_app}"
      ''',
        'bash',
        script,
      ],
      workingDirectory: root.path,
      environment: {
        if (path != null) 'PATH': '$path:${Platform.environment['PATH']}',
        'LC_ALL': ?locale,
      },
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final [swift, dart, app] = (result.stdout as String).trim().split('|');

    return {'swift': swift, 'dart': dart, 'app': app};
  }

  /// The parts whose fingerprint `change` moves.
  Future<Set<String>> partsMovedBy(
    void Function() change, {
    String? locale,
  }) async {
    final before = await fingerprints(locale: locale);
    change();
    final after = await fingerprints(locale: locale);
    for (final fingerprint in [...before.values, ...after.values]) {
      expect(fingerprint, hasLength(40));
    }

    return {
      for (final part in before.keys)
        if (before[part] != after[part]) part,
    };
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('check-cache-');
    addTearDown(() => root.deleteSync(recursive: true));
    write('native/Sources/Core.swift', '// core\n');
    // alpha: named by a Swift test and a Dart test, as the lease model is.
    write(
      'native/Tests/TraceTests.swift',
      'let traces = root.appendingPathComponent("tool/alpha_model/traces.jsonl")\n',
    );
    write(
      'test/grammar_test.dart',
      "final text = File('tool/alpha_model/\$name.tla');\n",
    );
    write('tool/alpha_model/MC.tla', '---- MODULE MC ----\n');
    write('tool/alpha_model/traces.jsonl', '{}\n');
    // beta: named only where nothing reads it.
    write('lib/main.dart', '// main\n');
    write(
      'lib/console.dart',
      '// no word of it (tool/beta_model, world x)\n'
          '/// read as "tool/beta_model/MC.tla" by its check\n'
          "const old = 'tool/beta_model_old/MC.tla';\n",
    );
    write('.gitignore', '/tool/beta_model/build/\n');
    write('docs/notes.md', 'see `tool/beta_model/MC.tla`\n');
    write('tool/beta_model/MC.tla', '---- MODULE MC ----\n');
    write('tool/beta_model/check.sh', '#!/bin/bash\n');
    // An unread model naming a read one adds no reader to it.
    write('tool/beta_model/notes.sh', 'gamma="tool/gamma_model/MC.tla"\n');
    // gamma: named by Swift code alone, in a path built around it.
    write(
      'native/Sources/Paths.swift',
      r'let model = "\(root)/tool/gamma_model/MC.tla"'
          '\n',
    );
    write('tool/gamma_model/MC.tla', '---- MODULE MC ----\n');
    write('tool/icon_catalog_test.dart', '// icons\n');
    // Nothing committed: the fingerprints read the working tree, and a commit
    // would answer to the owner's hooks and signing.
    await git(['init', '-q']);
  });

  /// A folder holding a git that fails at the first call naming `command`,
  /// after the first 200 bytes of what it would have said.
  Future<String> failingGit(String command) async {
    final git = (await Process.run('which', ['git'])).stdout.toString().trim();
    final bin = Directory('${root.path}/.bin')..createSync();
    final failed = '${root.path}/.failed';
    // Fails once, so a later call of the same command still answers.
    final fake = File('${bin.path}/git')
      ..writeAsStringSync(
        '#!/bin/bash\n'
        'for argument in "\$@"; do\n'
        '  if [[ "\$argument" == $command && ! -e "$failed" ]]; then\n'
        '    touch "$failed"\n'
        '    "$git" "\$@" | head -c 200\n'
        '    exit 128\n'
        '  fi\n'
        'done\n'
        'exec "$git" "\$@"\n',
      );
    await Process.run('chmod', ['+x', fake.path]);

    return bin.path;
  }

  test('a model no code names moves no part', () async {
    expect(
      await partsMovedBy(() {
        write('tool/beta_model/MC.tla', '---- MODULE MC ---- \\* edited\n');
        write('tool/beta_model/check.sh', '#!/bin/bash\n# edited\n');
      }),
      <String>{},
    );
  });

  test('a model a Swift test and a Dart test name moves all parts', () async {
    expect(
      await partsMovedBy(
        () => write('tool/alpha_model/traces.jsonl', '{"edited": true}\n'),
      ),
      {'swift', 'dart', 'app'},
    );
    expect(
      await partsMovedBy(
        () => write('tool/alpha_model/MC.tla', '---- MODULE MC ---- \\* x\n'),
      ),
      {'swift', 'dart', 'app'},
    );
  });

  test('a model only Swift code names moves swift and app', () async {
    expect(
      await partsMovedBy(
        () => write('tool/gamma_model/MC.tla', '---- MODULE MC ---- \\* x\n'),
      ),
      {'swift', 'app'},
    );
  });

  test('a model counts once code names it, uncommitted too', () async {
    write('lib/reader.dart', "const model = './tool/beta_model/MC.tla';\n");

    expect(
      await partsMovedBy(
        () => write('tool/beta_model/MC.tla', '---- MODULE MC ---- \\* y\n'),
      ),
      {'dart', 'app'},
    );
  });

  test('the owner\'s git settings and odd file names hide no reader', () async {
    for (final (key, value) in [
      ('grep.lineNumber', 'true'),
      ('grep.column', 'true'),
      ('grep.fullName', 'true'),
      ('color.grep', 'always'),
      ('core.quotePath', 'true'),
    ]) {
      await git(['config', key, value]);
    }
    write(
      'native/Tests/Trace Ж:1.swift',
      'let model = "tool/delta_model/MC.tla"\n',
    );
    write('tool/delta_model/MC.tla', '---- MODULE MC ----\n');

    expect(
      await partsMovedBy(
        () => write('tool/delta_model/MC.tla', '---- MODULE MC ---- \\* x\n'),
      ),
      {'swift', 'app'},
    );
  });

  test('the rest of the code splits as before', () async {
    expect(
      await partsMovedBy(() => write('lib/main.dart', '// main, edited\n')),
      {'dart', 'app'},
    );
    expect(
      await partsMovedBy(
        () => write('native/Sources/Core.swift', '// core, edited\n'),
      ),
      {'swift', 'app'},
    );
    expect(
      await partsMovedBy(
        () => write('tool/icon_catalog_test.dart', '// icons, edited\n'),
      ),
      {'dart', 'app'},
    );
    expect(
      await partsMovedBy(() => write('docs/notes.md', 'notes, edited\n')),
      <String>{},
    );
  });

  test('lines starting with # or * are code', () async {
    write(
      'scripts/read.sh',
      'case "\$1" in\n  *) cat "tool/epsilon_model/value" ;;\nesac\n',
    );
    write(
      'native/Tests/ValueTests.swift',
      '#expect(read("tool/zeta_model/value") == "ONE")\n',
    );
    write('tool/epsilon_model/value', 'ONE\n');
    write('tool/zeta_model/value', 'ONE\n');

    expect(
      await partsMovedBy(() => write('tool/epsilon_model/value', 'TWO\n')),
      {'swift', 'dart', 'app'},
    );
    expect(await partsMovedBy(() => write('tool/zeta_model/value', 'TWO\n')), {
      'swift',
      'app',
    });
  });

  test('every model a line names counts', () async {
    write(
      'lib/models.dart',
      "const a = 'tool/eta_model/a', b = 'tool/theta_model/b';\n",
    );
    write('tool/eta_model/a', 'ONE\n');
    write('tool/theta_model/b', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/theta_model/b', 'TWO\n')), {
      'dart',
      'app',
    });
  });

  test('a model with a dash in its name counts by its readers', () async {
    write('native/Sources/Dash.swift', 'let p = "tool/dash-y_model/value"\n');
    write('tool/dash-y_model/value', 'ONE\n');

    expect(
      await partsMovedBy(() => write('tool/dash-y_model/value', 'TWO\n')),
      {'swift', 'app'},
    );
  });

  test('a model whose name the pattern cannot read counts for all', () async {
    write('tool/odd+name_model/value', 'ONE\n');

    expect(
      await partsMovedBy(() => write('tool/odd+name_model/value', 'TWO\n')),
      {'swift', 'dart', 'app'},
    );
  });

  test('a model with Dart code is the Dart side\'s, whole', () async {
    write('tool/beta_model/probe.dart', 'const int value = 1;\n');

    expect(
      await partsMovedBy(
        () => write('tool/beta_model/probe.dart', "const int value = 'bad';\n"),
      ),
      {'dart', 'app'},
    );
    expect(
      await partsMovedBy(
        () => write('tool/beta_model/MC.tla', '---- MODULE MC ---- \\* z\n'),
      ),
      {'dart', 'app'},
    );
  });

  test('a symbolic link reads every model', () async {
    Link('${root.path}/test/alias')
        .createSync('../tool/beta_model/MC.tla', recursive: true);

    expect(
      await partsMovedBy(
        () => write('tool/beta_model/MC.tla', '---- MODULE MC ---- \\* z\n'),
      ),
      {'dart', 'app'},
    );
  });

  for (final command in ['grep', 'ls-tree']) {
    test('git failing at its first $command leaves every fingerprint '
        'empty', () async {
      final bin = await failingGit(command);

      expect(await fingerprints(path: bin), {
        'swift': '',
        'dart': '',
        'app': '',
      });
      expect(File('${root.path}/.failed').existsSync(), isTrue);
    });
  }

  test('a second, listing-only search failing leaves every fingerprint '
      'empty', () async {
    // The first grep (lines) answers, the second (-l) fails.
    final git = (await Process.run('which', ['git'])).stdout.toString().trim();
    final bin = Directory('${root.path}/.bin')..createSync();
    File('${bin.path}/git').writeAsStringSync(
      '#!/bin/bash\n'
      'for argument in "\$@"; do\n'
      '  [[ "\$argument" == -l ]] && exit 128\n'
      'done\n'
      'exec "$git" "\$@"\n',
    );
    await Process.run('chmod', ['+x', '${bin.path}/git']);

    expect(await fingerprints(path: bin.path), {
      'swift': '',
      'dart': '',
      'app': '',
    });
  });

  test('an index git cannot read leaves every fingerprint empty', () async {
    await git(['add', '-A']);
    final index = File('${root.path}/.git/index');
    await Process.run('chmod', ['000', index.path]);
    addTearDown(() => Process.run('chmod', ['644', index.path]));

    expect(await fingerprints(), {'swift': '', 'dart': '', 'app': ''});
  });

  test('a same-sized edit in the second of a git add is seen', () async {
    write('lib/value.dart', '// BEFORE\n');
    final before = await fingerprints();
    // Start at the top of a second, so the write, the add and the edit share
    // it: the entry's time is then the edit's.
    final now = DateTime.now();
    await Future<void>.delayed(
      Duration(milliseconds: 1000 - now.millisecond + 20),
    );
    write('lib/value.dart', '// BEFORE\n');
    await git(['add', 'lib/value.dart']);
    write('lib/value.dart', '// CHANGE\n');
    await Future<void>.delayed(const Duration(milliseconds: 1100));

    final after = await fingerprints();
    expect(after['dart'], isNot(before['dart']));
    expect(after['dart'], hasLength(40));
  });

  test('no hook of the owner runs on the temporary index', () async {
    final hooks = Directory('${root.path}/.hooks')..createSync();
    File('${hooks.path}/post-index-change')
        .writeAsStringSync('#!/bin/bash\necho x >> index-audit.log\n');
    await Process.run('chmod', ['+x', '${hooks.path}/post-index-change']);
    await git(['config', 'core.hooksPath', hooks.path]);

    expect(
      await partsMovedBy(
        () => write('tool/beta_model/MC.tla', '---- MODULE MC ---- \\* h\n'),
      ),
      <String>{},
    );
  });

  test('a Swift reader of a model with Dart code moves every part', () async {
    write('tool/iota_model/value.dart', 'const value = 1;\n');
    write('tool/iota_model/rules.yaml', 'linter:\n');
    write('tool/iota_model/analysis_options.yaml', 'include: rules.yaml\n');
    write(
      'native/Sources/Iota.swift',
      'let p = "tool/iota_model/value.dart"\n',
    );

    for (final path in [
      'tool/iota_model/value.dart',
      'tool/iota_model/rules.yaml',
      'tool/iota_model/analysis_options.yaml',
    ]) {
      expect(await partsMovedBy(() => write(path, '# edited\n')), {
        'swift',
        'dart',
        'app',
      }, reason: path);
    }
  });

  test('a model with Dart code alone is the Dart side\'s', () async {
    write('tool/iota_model/rules.yaml', 'linter:\n');
    write('tool/iota_model/analysis_options.yaml', 'include: rules.yaml\n');

    expect(
      await partsMovedBy(
        () => write('tool/iota_model/rules.yaml', 'linter: {}\n'),
      ),
      {'dart', 'app'},
    );
  });

  test('a model read through another model is read', () async {
    write('scripts/use.sh', 'bash tool/kappa_model/read.sh\n');
    write('tool/kappa_model/read.sh', 'cat tool/lambda_model/value\n');
    write('tool/lambda_model/value', 'ONE\n');
    Link('${root.path}/tool/gamma_model/alias').createSync('../mu_model/value');
    write('tool/mu_model/value', 'ONE\n');

    expect(
      await partsMovedBy(() => write('tool/lambda_model/value', 'TWO\n')),
      {'swift', 'dart', 'app'},
    );
    expect(await partsMovedBy(() => write('tool/mu_model/value', 'TWO\n')), {
      'swift',
      'app',
    });
  });

  test('a model named right after a flag is read', () async {
    write('scripts/edit.sh', 'sed -ftool/nu_model/change.sed input\n');
    write('tool/nu_model/change.sed', 's/a/b/\n');

    expect(
      await partsMovedBy(() => write('tool/nu_model/change.sed', 's/a/c/\n')),
      {'swift', 'dart', 'app'},
    );
  });

  test('what the models share is read where code names it', () async {
    write('tool/tla/model_check.sh', 'TLC=1.7.4\n');
    expect(
      await partsMovedBy(() => write('tool/tla/model_check.sh', 'TLC=1.8\n')),
      <String>{},
    );
    write('test/model_test.dart', "final lib = 'tool/tla/model_check.sh';\n");
    expect(
      await partsMovedBy(() => write('tool/tla/model_check.sh', 'TLC=1.9\n')),
      {'dart', 'app'},
    );
  });

  test('a model whose name is a glob counts for all as itself', () async {
    write('tool/o[ab]_model/value', 'ONE\n');
    write('tool/oa_model/value', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/o[ab]_model/value', 'TWO\n')), {
      'swift',
      'dart',
      'app',
    });
    expect(
      await partsMovedBy(() => write('tool/oa_model/value', 'TWO\n')),
      <String>{},
    );
  });

  test('a binary file naming a model reads every model', () async {
    File('${root.path}/native/Inputs.plist')
      ..createSync(recursive: true)
      ..writeAsBytesSync([
        ...'bplist00'.codeUnits,
        0,
        1,
        ...'./tool/xi_model/value'.codeUnits,
        0,
      ]);
    write('tool/xi_model/value', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/xi_model/value', 'TWO\n')), {
      'swift',
      'app',
    });
  });

  test('a chain of models is followed to its end', () async {
    // The edges come in path order: aa → bb before zz → aa.
    write('native/Sources/Zeta.swift', 'let p = "tool/zz_model/run.sh"\n');
    write('tool/zz_model/run.sh', 'cat tool/aa_model/run.sh\n');
    write('tool/aa_model/run.sh', 'cat tool/bb_model/value\n');
    write('tool/bb_model/value', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/bb_model/value', 'TWO\n')), {
      'swift',
      'app',
    });
  });

  test('a Dart file of a model reads the models it names', () async {
    write('tool/pi_model/probe.dart', "const p = 'tool/rho_model/value';\n");
    write('tool/rho_model/value', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/rho_model/value', 'TWO\n')), {
      'dart',
      'app',
    });
  });

  test('a model with a pubspec alone is the Dart side\'s', () async {
    write('tool/sigma_model/pubspec.yaml', 'name: sigma\n');
    write('tool/sigma_model/MC.tla', '---- MODULE MC ----\n');

    expect(
      await partsMovedBy(
        () => write('tool/sigma_model/MC.tla', '---- MODULE MC ---- \\* x\n'),
      ),
      {'dart', 'app'},
    );
  });

  test('a byte UTF-8 has no letter for hides no reader', () async {
    File('${root.path}/native/read.sh')
      ..createSync(recursive: true)
      ..writeAsBytesSync([0xe9, ...' cat tool/tau_model/value\n'.codeUnits]);
    write('tool/tau_model/value', 'ONE\n');

    expect(
      await partsMovedBy(
        () => write('tool/tau_model/value', 'TWO\n'),
        locale: 'en_US.UTF-8',
      ),
      {'swift', 'app'},
    );
  });

  test('a NUL late in a text file hides no reader', () async {
    File('${root.path}/native/data.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync([
        ...List.filled(9000, 0x61),
        0x0a,
        0x78,
        0,
        ...' tool/upsilon_model/value\n'.codeUnits,
      ]);
    write('tool/upsilon_model/value', 'ONE\n');

    expect(
      await partsMovedBy(() => write('tool/upsilon_model/value', 'TWO\n')),
      {'swift', 'app'},
    );
  });

  test('a model that is a link to another reads it', () async {
    Link('${root.path}/tool/alias_model').createSync('phi_model');
    write('tool/phi_model/value', 'ONE\n');
    write('native/Sources/Alias.swift', 'let p = "tool/alias_model/value"\n');

    expect(await partsMovedBy(() => write('tool/phi_model/value', 'TWO\n')), {
      'swift',
      'app',
    });
  });

  test('a tab in a model\'s name keeps what its files read', () async {
    write('tool/odd\tname_model/run.sh', 'cat tool/chi_model/value\n');
    write('tool/chi_model/value', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/chi_model/value', 'TWO\n')), {
      'swift',
      'dart',
      'app',
    });
  });

  test('a path with a line break passes for no other path', () async {
    write('lib/notes\nnative/Input.bin', '// tool/psi_model/value\n');
    File('${root.path}/native/Input.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync([0, ...'tool/psi_model/value'.codeUnits, 0]);
    write('tool/psi_model/value', 'ONE\n');

    expect(await partsMovedBy(() => write('tool/psi_model/value', 'TWO\n')), {
      'swift',
      'app',
    });
  });
}
