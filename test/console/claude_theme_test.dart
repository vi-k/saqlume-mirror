import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/claude_theme.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/markdown/md_glyphs.dart';

void main() {
  test('the dark theme builds on the colour-blind dark one, in the window\'s '
      'colours', () {
    final theme = claudeTheme(Brightness.dark);

    expect(jsonDecode(theme.json), {
      'name': 'Saqlume',
      'base': 'dark-daltonized',
      'overrides': {
        'text': 'rgb(187,190,191)',
        'inactive': 'rgb(110,110,110)',
        'userMessageBackground': 'rgb(55,55,55)',
        'selectionBg': 'rgb(38,79,120)',
      },
    });
    expect(theme.json, endsWith('}\n'));
    expect(theme.code, const Color(0xFF99CCFF));
  });

  test('the light theme builds on the colour-blind light one', () {
    final theme = claudeTheme(Brightness.light);

    expect(jsonDecode(theme.json), {
      'name': 'Saqlume',
      'base': 'light-daltonized',
      'overrides': {
        'text': 'rgb(32,32,32)',
        'inactive': 'rgb(102,102,102)',
        'userMessageBackground': 'rgb(240,240,240)',
        'selectionBg': 'rgb(180,213,255)',
      },
    });
    expect(theme.code, const Color(0xFF3366FF));
  });

  // One source: what the theme sets is what the window draws the same
  // things in.
  test('the window draws in the colours the theme sets', () {
    for (final brightness in Brightness.values) {
      final theme = claudeTheme(brightness);
      final paint = MdPaint(brightness);
      expect(paint.marker.color, theme.inactive, reason: '$brightness');
      expect(paint.code.color, theme.code, reason: '$brightness');
      expect(theme.overrides, {
        'text': consoleTheme(brightness).foreground,
        'inactive': theme.inactive,
        'userMessageBackground': promptGround(brightness),
        'selectionBg': consoleTheme(brightness).selection,
      }, reason: '$brightness');
    }
  });

  test('the configuration folder is CLAUDE_CONFIG_DIR, else ~/.claude', () {
    expect(claudeConfigDir(const {}, home: '/Users/o'), '/Users/o/.claude');
    expect(
      claudeConfigDir(const {'CLAUDE_CONFIG_DIR': '/Users/o/.cc'}, home: '/x'),
      '/Users/o/.cc',
    );
    for (final odd in ['', 'cc', '~/.cc']) {
      expect(
        claudeConfigDir({'CLAUDE_CONFIG_DIR': odd}, home: '/Users/o'),
        '/Users/o/.claude',
        reason: odd,
      );
    }
  });

  group('writing', () {
    late Directory root;
    final journal = <String>[];

    setUp(() {
      root = Directory.systemTemp.createTempSync('claude_theme_test');
      journal.clear();
    });
    tearDown(() => root.deleteSync(recursive: true));

    String themeIn(String config) =>
        File(claudeThemePath(config)).readAsStringSync();

    test('one theme, in a themes folder made for it, and nothing else', () {
      final config = '${root.path}/.claude';

      expect(
        writeClaudeTheme(config, Brightness.dark, note: journal.add),
        isTrue,
      );

      expect(claudeThemeSelector, 'custom:saqlume');
      expect(claudeThemePath(config), '$config/themes/saqlume.json');
      expect(
        Directory('$config/themes')
            .listSync()
            .map((entry) => entry.uri.pathSegments.last),
        ['saqlume.json'],
      );
      expect(themeIn(config), claudeTheme(Brightness.dark).json);
      expect(journal, isEmpty);
    });

    test('a file that holds the theme is left alone, another is written '
        'over, and the user\'s own themes stay', () {
      final file = File(claudeThemePath(root.path))
        ..createSync(recursive: true)
        ..writeAsStringSync(claudeTheme(Brightness.light).json);
      final stamp = DateTime(2020);
      file.setLastModifiedSync(stamp);
      final own = File('${root.path}/themes/mine.json')
        ..writeAsStringSync('{}');

      expect(
        writeClaudeTheme(root.path, Brightness.light, note: journal.add),
        isTrue,
      );
      expect(file.lastModifiedSync(), stamp);

      expect(
        writeClaudeTheme(root.path, Brightness.dark, note: journal.add),
        isTrue,
      );
      expect(themeIn(root.path), claudeTheme(Brightness.dark).json);
      expect(own.readAsStringSync(), '{}');
      expect(
        Directory('${root.path}/themes').listSync(),
        hasLength(2),
        reason: 'no draft left',
      );
    });

    test('a folder it cannot write in says why and throws nothing', () {
      // A file where the folder should be.
      File('${root.path}/themes').writeAsStringSync('');

      expect(
        writeClaudeTheme(root.path, Brightness.dark, note: journal.add),
        isFalse,
      );
      expect(journal.single, startsWith('console: Claude Code theme not '));
    });
  });

  // The owner's word of 2026-11-13: «Пусть идущие сессии меняют тему вместе
  // с окном». A session watches its theme's file and draws itself anew.
  group('the keeper', () {
    late Directory root;
    late Brightness shown;
    final journal = <String>[];

    setUp(() {
      root = Directory.systemTemp.createTempSync('claude_keeper');
      shown = Brightness.dark;
      journal.clear();
    });
    tearDown(() => root.deleteSync(recursive: true));

    ClaudeThemeKeeper newKeeper() => ClaudeThemeKeeper(
      configDir: root.path,
      brightness: () => shown,
      note: journal.add,
    );

    String theme() => File(claudeThemePath(root.path)).readAsStringSync();

    test('writes nothing before a launch has put the theme in place', () {
      final keeper = newKeeper();

      keeper.follow();
      shown = Brightness.light;
      keeper.follow();

      expect(File(claudeThemePath(root.path)).existsSync(), isFalse);
    });

    test('a launch puts the theme in the brightness it starts in, and asks '
        'for it', () {
      expect(newKeeper().install(Brightness.light), 'custom:saqlume');
      expect(theme(), claudeTheme(Brightness.light).json);
    });

    test('turns the theme with the window, both ways, and only on a '
        'change', () {
      final keeper = newKeeper()..install(Brightness.dark);
      final file = File(claudeThemePath(root.path));

      shown = Brightness.light;
      keeper.follow();
      expect(theme(), claudeTheme(Brightness.light).json);

      // The same brightness again: the file is not even looked at.
      final stamp = DateTime(2020);
      file.setLastModifiedSync(stamp);
      keeper.follow();
      expect(file.lastModifiedSync(), stamp);

      shown = Brightness.dark;
      keeper.didChangePlatformBrightness();
      expect(theme(), claudeTheme(Brightness.dark).json);
    });

    test('a window started anew takes up the file an earlier one put in '
        'place', () {
      newKeeper().install(Brightness.dark);

      shown = Brightness.light;
      newKeeper().follow();

      expect(theme(), claudeTheme(Brightness.light).json);
    });

    test('a theme it could not write leaves the launch in the user\'s own', () {
      File('${root.path}/themes').writeAsStringSync('');

      expect(newKeeper().install(Brightness.dark), isNull);
      expect(journal, hasLength(1));
    });
  });

  group('the shelf', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('claude_shelf'));
    tearDown(() => root.deleteSync(recursive: true));

    test('names the theme on the disk, under ~ in the home', () {
      final config = '${root.path}/.claude';
      final shelf = ClaudeThemeShelf(config, home: root.path);
      expect(shelf.present, isEmpty);

      writeClaudeTheme(config, Brightness.dark, note: (_) {});

      expect(shelf.present, ['$config/themes/saqlume.json']);
      expect(shelf.present.map(shelf.shown), ['~/.claude/themes/saqlume.json']);
      expect(
        ClaudeThemeShelf(config, home: '/elsewhere').shown(shelf.present.first),
        shelf.present.first,
      );
    });

    test('takes its theme away and leaves the user\'s own', () {
      writeClaudeTheme(root.path, Brightness.dark, note: (_) {});
      final own = File('${root.path}/themes/mine.json')
        ..writeAsStringSync('{}');
      final shelf = ClaudeThemeShelf(root.path, home: '/Users/o');

      expect(shelf.remove(), isEmpty);

      expect(shelf.present, isEmpty);
      expect(own.existsSync(), isTrue);
      expect(shelf.remove(), isEmpty, reason: 'nothing left to take');
    });

    test('says a theme it could not take away', () {
      writeClaudeTheme(root.path, Brightness.dark, note: (_) {});
      final themes = Directory('${root.path}/themes');
      // A folder that will not let a file go.
      Process.runSync('chmod', ['a-w', themes.path]);
      addTearDown(() => Process.runSync('chmod', ['u+w', themes.path]));
      final shelf = ClaudeThemeShelf(root.path, home: '/Users/o');

      expect(shelf.remove(), shelf.present);
      expect(shelf.present, hasLength(1));
    });
  });
}
