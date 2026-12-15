import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/highlight/code_tones.dart';
import 'package:saqlume/highlight/prism.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_glyphs.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';

void main() {
  const dart = "```dart\nvar s = 'a'; // c\n```";

  PrismToken token(String type, [List<String> alias = const []]) =>
      PrismToken(type, '', alias, 0);

  test('a tone is the innermost token\'s that has one, its alias first', () {
    expect(codeToneOf([token('keyword')]), CodeTone.keyword);
    expect(
      codeToneOf([token('string-literal'), token('string')]),
      CodeTone.string,
    );
    expect(
      codeToneOf([token('string'), token('interpolation'), token('keyword')]),
      CodeTone.keyword,
    );
    expect(
      codeToneOf([token('tag'), token('punctuation')]),
      CodeTone.none,
      reason: 'a bracket of a tag is not the tag\'s',
    );
    expect(
      codeToneOf([token('string'), token('interpolation')]),
      CodeTone.string,
    );
    expect(
      codeToneOf([
        token('variable', ['class-name']),
      ]),
      CodeTone.type,
    );
    expect(codeToneOf([token('variable')]), CodeTone.none);
  });

  test('a fence names its language by its first word, in any case', () {
    String language(String text) => mdFenceLanguage(MdDoc.parse(text), 0);
    expect(language('```dart title="x"\na\n```'), 'dart');
    expect(language('~~~ Python\na\n~~~'), 'Python');
    expect(language('```js{1,3}\na\n```'), 'js');
    expect(language('```\na\n```'), '');
    expect(codeGrammar('Python'), same(codeGrammar('py')));
    expect(codeGrammar('zsh'), same(codeGrammar('bash')));
    expect(codeGrammar('brainfuck'), isNull);
    expect(codeGrammar(''), isNull);
  });

  test('a bash string takes in the strings in its \$(...) and \${...}', () {
    // Prism's own pattern ends the first string at the second quote, and
    // every string after it in the file turns inside out.
    const code =
        r'HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"'
        '\n'
        r'cd "${HERE}"'
        '\n'
        r'echo "$(( (1 + 2) * 3 ))" "${a:-${b:-"c"}}" x';
    final tones = codeTones(code, codeGrammar('bash')!);
    final quotes = [
      for (var i = 0; i < code.length; i++)
        if (code[i] == '"') tones[i],
    ];
    expect(quotes, everyElement(CodeTone.string));
    for (final (word, tone) in [
      ('pwd', CodeTone.type),
      ('cd "', CodeTone.type),
      ('echo', CodeTone.type),
      (' x', CodeTone.none),
      ('x', CodeTone.none),
    ]) {
      expect(tones[code.indexOf(word)], tone, reason: word);
    }
  });

  test('a code block\'s runs are cut where its tones change', () {
    final doc = MdDoc.parse(dart);
    final runs = mdRuns(doc, 0);
    expect(runs.map((run) => run.text).join(), "var s = 'a'; // c");
    int toneOf(String word) =>
        MdInk.toneOf(runs.firstWhere((run) => run.text.contains(word)).ink);
    expect(toneOf('var'), CodeTone.keyword);
    expect(toneOf("'a'"), CodeTone.string);
    expect(toneOf('// c'), CodeTone.comment);
    expect(toneOf('='), CodeTone.plain);
    for (final run in runs) {
      expect(run.ink & MdInk.codeBlock, MdInk.codeBlock);
      for (var i = 0; i < run.text.length; i++) {
        expect(dart[run.sources[i]], run.text[i]);
      }
    }
  });

  test('code of no language Prism knows, or too long, keeps its colour', () {
    for (final text in [
      "```\nvar s = 'a';\n```",
      "```brainfuck\nvar s = 'a';\n```",
      "```dart\n${'var s = 1;\n' * (mdLongestToned ~/ 11 + 1)}```",
    ]) {
      final runs = mdRuns(MdDoc.parse(text), 0);
      expect(runs, hasLength(1), reason: text.substring(0, 12));
      expect(MdInk.toneOf(runs.single.ink), CodeTone.none);
    }
  });

  test('both looks draw a block\'s lines in its tones', () {
    const text = "- a\n\n  ```dart\n  var x = 1;\n  // y\n  ```";
    for (final look in MdLook.values) {
      final layout = MdLayout(MdDoc.parse(text), look: look, columns: 80);
      final lines = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)];
      int toneAt(String word) {
        final line = lines.firstWhere((line) => line.text.contains(word));
        return MdInk.toneOf(line.inks[line.text.indexOf(word)]);
      }

      expect(toneAt('var'), CodeTone.keyword, reason: '$look');
      expect(toneAt('1'), CodeTone.number, reason: '$look');
      expect(toneAt('// y'), CodeTone.comment, reason: '$look');
      expect(toneAt('x'), CodeTone.plain, reason: '$look');
      if (look == MdLook.source) {
        expect(toneAt('```dart'), CodeTone.none, reason: 'the fence');
      }
    }
  });

  // The owner's task 28, 2026-12-15: «как в ответах Claude». Claude Code
  // 2.1.347 writes its answers' code in these of the console's colours.
  test('a tone is drawn in the colour Claude Code\'s answers have it in', () {
    for (final brightness in Brightness.values) {
      final paint = MdPaint(brightness);
      final glyphs = MdGlyphs(paint, TextScaler.noScaling);
      addTearDown(glyphs.dispose);
      final theme = consoleTheme(brightness);
      for (final (tone, colour) in [
        (
          CodeTone.keyword,
          brightness == Brightness.dark ? theme.brightBlue : theme.blue,
        ),
        (CodeTone.string, theme.red),
        (CodeTone.deleted, theme.red),
        (CodeTone.number, theme.green),
        (CodeTone.comment, theme.green),
        (CodeTone.inserted, theme.green),
        (CodeTone.type, theme.cyan),
        (CodeTone.function, theme.yellow),
        (CodeTone.meta, theme.brightBlack),
        (CodeTone.plain, theme.foreground),
        (CodeTone.none, paint.code.color),
      ]) {
        expect(
          glyphs.styleOf(MdInk.codeBlock | tone << MdInk.toneShift).color,
          colour,
          reason: '$brightness, tone $tone',
        );
      }
    }
  });

  test('a word has the tone Claude Code gives it, whatever Prism calls it', () {
    for (final (language, code, words) in [
      (
        'dart',
        '@override\nvoid f() => g(null, true);',
        [
          ('@override', CodeTone.meta),
          ('void', CodeTone.keyword),
          ('g(', CodeTone.function),
          ('null', CodeTone.keyword),
          ('true', CodeTone.keyword),
        ],
      ),
      (
        'json',
        '{"a": "b", "c": null}',
        [
          ('"a"', CodeTone.type),
          ('"b"', CodeTone.string),
          ('null', CodeTone.keyword),
        ],
      ),
      (
        'yaml',
        'on: true\nvalue: null\nsize: 6 # six',
        [
          ('on', CodeTone.type),
          ('true', CodeTone.keyword),
          ('null', CodeTone.keyword),
          ('6', CodeTone.number),
          ('# six', CodeTone.comment),
        ],
      ),
      (
        'html',
        '<a href="x">',
        [
          ('<', CodeTone.none),
          ('a ', CodeTone.keyword),
          ('href', CodeTone.type),
          ('x', CodeTone.string),
        ],
      ),
      (
        'css',
        '@media print { .row { width: 1px !important; } }',
        [
          ('@media', CodeTone.keyword),
          ('.row', CodeTone.none),
          ('!important', CodeTone.meta),
        ],
      ),
      (
        'diff',
        '- old\n+ new',
        [('old', CodeTone.deleted), ('new', CodeTone.inserted)],
      ),
      ('bash', '#!/bin/bash\nls', [('#!', CodeTone.meta)]),
      ('js', '#!/usr/bin/env node\nf();', [('#!', CodeTone.meta)]),
      (
        'ts',
        '@Component({a: 1})\nclass A {}',
        [
          ('@', CodeTone.meta),
          ('Component', CodeTone.meta),
          ('class', CodeTone.keyword),
        ],
      ),
      (
        'python',
        '@app.route\ndef f(): return None',
        [
          ('@', CodeTone.meta),
          ('.', CodeTone.meta),
          ('f(', CodeTone.function),
          ('None', CodeTone.keyword),
        ],
      ),
      (
        'swift',
        'outer: while x != nil { break outer }',
        [
          ('outer:', CodeTone.none),
          ('while', CodeTone.keyword),
          ('nil', CodeTone.keyword),
        ],
      ),
      (
        'php',
        '<?php\nreturn null + MAX;',
        [('null', CodeTone.keyword), ('MAX', CodeTone.none)],
      ),
      ('c', 'int *p = NULL;', [('NULL', CodeTone.keyword)]),
      ('markdown', '# Title\n\nwords', [('Title', CodeTone.none)]),
      (
        'python',
        '#!/usr/bin/env python3\n# a note',
        [('#!', CodeTone.meta), ('# a', CodeTone.comment)],
      ),
      ('ruby', '#!/usr/bin/env ruby\nputs 1', [('#!', CodeTone.meta)]),
      (
        'csharp',
        '[Obsolete("old", 2)]\nclass A {}',
        [
          ('Obsolete', CodeTone.meta),
          ('"old"', CodeTone.string),
          ('2', CodeTone.number),
          ('A ', CodeTone.type),
        ],
      ),
      (
        'php',
        '<?php\n#[Route("/x")]\nclass A {}',
        [('Route', CodeTone.meta), ('"/x"', CodeTone.string)],
      ),
    ]) {
      final tones = codeTones(code, codeGrammar(language)!);
      for (final (word, tone) in words) {
        expect(tones[code.indexOf(word)], tone, reason: '$language: $word');
      }
    }
  });

  test('the owner\'s words keep the tones of their code; quiet ones and '
      'another session\'s do not', () {
    // History's orange, apart from the text's colour.
    const orange = Color(0xFFE8833A);
    const inks = (
      said: orange,
      saidGround: orange,
      task: orange,
      taskGround: orange,
      step: orange,
      stepGround: orange,
      question: orange,
      asking: orange,
    );
    for (final brightness in Brightness.values) {
      final paint = MdPaint(brightness, frameInks: inks);
      final glyphs = MdGlyphs(paint, TextScaler.noScaling);
      addTearDown(glyphs.dispose);
      const string = MdInk.codeBlock | CodeTone.string << MdInk.toneShift;
      const plain = MdInk.codeBlock | CodeTone.plain << MdInk.toneShift;
      Color? colour(int ink) => glyphs.styleOf(ink).color;
      expect(colour(MdInk.said | string), consoleTheme(brightness).red);
      expect(colour(MdInk.said | plain), consoleTheme(brightness).foreground);
      expect(colour(MdInk.said | MdInk.codeBlock), paint.said);
      expect(
        colour(MdInk.said | MdInk.quiet | string),
        timeColour(brightness, paint.said),
      );
      expect(colour(MdInk.otherSession | string), paint.otherSession);
    }
  });

  // The owner, 2026-11-30: «сделай и подсветку json для saqlume.log».
  test('a journal of JSON objects, one a line, is told by its lines', () {
    const line = '{"component":"mcp","level":"info","pid":7}';
    expect(codeLanguageOfText('$line\n$line\n'), 'json');
    expect(codeLanguageOfText(line), 'json', reason: 'its only line');
    expect(
      codeLanguageOfText('$line\n\n$line\n{"half":'),
      'json',
      reason: 'a line still being written',
    );
    expect(codeLanguageOfText('$line\n00:01 +1: passed\n'), isNull);
    expect(codeLanguageOfText('$line\n{not json}\n'), isNull);
    expect(codeLanguageOfText('[1, 2]\n'), isNull, reason: 'not an object');
    expect(codeLanguageOfText('{"half":'), isNull);
    expect(codeLanguageOfText(''), isNull);
    expect(codeLanguageOfText('\n\n'), isNull);
  });

  test('a code file is told by its name, in any case', () {
    expect(codeLanguageOfPath('/p/lib/main.dart'), 'dart');
    expect(codeLanguageOfPath('/p/App.SWIFT'), 'swift');
    expect(codeLanguageOfPath('/p/build.gradle'), 'groovy');
    expect(codeLanguageOfPath('/p/Dockerfile'), 'docker');
    expect(codeLanguageOfPath('/p/ios/Podfile'), 'ruby');
    expect(codeLanguageOfPath('/p/pubspec.yaml'), 'yaml');
    for (final path in [
      '/p/a.md',
      '/p/a.txt',
      '/p/index.html',
      '/p/icon.svg',
      '/p/Info.plist',
      '/p/.dart',
      '/p.dart/README',
      '/p/a',
    ]) {
      expect(codeLanguageOfPath(path), isNull, reason: path);
    }
    for (final language in {
      for (final path in ['a.dart', 'a.kt', 'a.h', 'a.zsh', 'a.xml']) path,
    }.map(codeLanguageOfPath)) {
      expect(codeGrammar(language!), isNotNull, reason: language);
    }
  });

  test('a .cfg is TLC\'s beside a .tla of any name, and not code '
      'elsewhere', () {
    final root = Directory.systemTemp.createTempSync('cfg');
    addTearDown(() => root.deleteSync(recursive: true));
    final model = Directory('${root.path}/model')..createSync();
    File('${model.path}/MC.TLA').writeAsStringSync('');
    final python = Directory('${root.path}/python')..createSync();
    File('${python.path}/setup.py').writeAsStringSync('');

    expect(codeLanguageOfPath('${model.path}/coverage.cfg'), 'tlc');
    expect(codeGrammar(codeLanguageOfPath('${model.path}/MC.cfg')!), isNotNull);
    expect(codeLanguageOfPath('${python.path}/setup.cfg'), isNull);
    expect(codeLanguageOfPath('${root.path}/gone/a.cfg'), isNull);
    expect(codeLanguageOfPath('tool/lease_model/trace.cfg'), 'tlc');
  });

  test('every extension names a language with a grammar', () {
    for (final name in [
      'a.dart',
      'a.swift',
      'a.kt',
      'a.kts',
      'a.java',
      'a.groovy',
      'a.gradle',
      'a.m',
      'a.mm',
      'a.c',
      'a.h',
      'a.cpp',
      'a.cc',
      'a.cxx',
      'a.hpp',
      'a.hh',
      'a.cs',
      'a.go',
      'a.rs',
      'a.py',
      'a.pyw',
      'a.rb',
      'a.podspec',
      'a.gemspec',
      'a.php',
      'a.js',
      'a.mjs',
      'a.cjs',
      'a.ts',
      'a.mts',
      'a.cts',
      'a.jsx',
      'a.tsx',
      'a.json',
      'a.jsonc',
      'a.arb',
      'a.json5',
      'a.yaml',
      'a.yml',
      'a.toml',
      'a.ini',
      'a.sh',
      'a.bash',
      'a.zsh',
      'a.ps1',
      'a.psm1',
      'a.bat',
      'a.cmd',
      'a.sql',
      'a.xml',
      'a.css',
      'a.scss',
      'a.diff',
      'a.patch',
      'a.mk',
      'a.lua',
      'a.graphql',
      'a.gql',
      'a.proto',
      'a.dfy',
      'a.tla',
      'Dockerfile',
      'Makefile',
      'GNUmakefile',
      'Gemfile',
      'Podfile',
      'Rakefile',
      'Fastfile',
      'Appfile',
    ]) {
      final language = codeLanguageOfPath('/p/$name');
      expect(language, isNotNull, reason: name);
      expect(codeGrammar(language!), isNotNull, reason: name);
    }
  });

  test('tones are cut away from the window, as here', () async {
    const code = "var s = 'a'; // c\n";
    expect(
      await codeTonesAway(code, 'dart'),
      codeTones(code, codeGrammar('dart')!),
    );
  });

  test('no tones past the limits: time, length, language', () async {
    final code = 'var s = 1;\n' * 2000;
    expect(await codeTonesAway(code, 'dart', limit: Duration.zero), isNull);
    expect(await codeTonesAway('a' * (codeLongestToned + 1), 'dart'), isNull);
    expect(await codeTonesAway(code, 'brainfuck'), isNull);
  });

  test('a code file draws in its tones, sideways as one', () {
    final text = 'var a = 1;\n// ${'x' * 100}\n\tb();';
    final tones = codeTones(text, codeGrammar('dart')!);
    final layout = MdLayout(
      MdDoc.plain(text, language: 'dart', tones: tones),
      look: MdLook.source,
      columns: 40,
    );
    expect(
      [for (var i = 0; i < layout.lineCount; i++) layout.line(i).text],
      ['var a = 1;', '// ${'x' * 100}', '    b();'],
      reason: 'a line not wrapped, a tab to its stop',
    );
    expect(MdInk.toneOf(layout.line(0).inks[0]), CodeTone.keyword);
    expect(MdInk.toneOf(layout.line(0).inks[3]), CodeTone.none);
    expect(MdInk.toneOf(layout.line(1).inks[50]), CodeTone.comment);
    expect(MdInk.toneOf(layout.line(2).inks[4]), CodeTone.function);
    expect(layout.line(0).inks[0] & MdInk.codeBlock, 0, reason: 'plain ink');
    for (var node = 0; node < 3; node++) {
      expect(layout.sideways(node), isTrue, reason: '$node');
      expect(layout.sidewaysKey(node), 0, reason: '$node');
    }
    expect(layout.widest, 103);

    final plain = MdLayout(
      MdDoc.plain(text, language: 'dart'),
      look: MdLook.source,
      columns: 40,
    );
    expect(plain.line(0).inks.toSet(), {0}, reason: 'no tones yet');
    final short = MdLayout(
      MdDoc.plain('a\nb', language: 'dart'),
      look: MdLook.source,
      columns: 40,
    );
    expect(short.sideways(0), isFalse);
    final notCode = MdLayout(
      MdDoc.plain('a\n${'y' * 100}'),
      look: MdLook.source,
      columns: 40,
    );
    expect(notCode.sidewaysKey(1), 1);
    expect(MdDoc.plain('ab', tones: Uint8List(1)).tones, isNull);
  });
}
