import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_link.dart';

/// A link as the console hands it over, made what it opens: the cases of
/// `ConsoleLinkAddressTests` and the opener's case of `ConsoleLinkTests` from
/// `macos/RunnerTests/ConsoleTests.swift`, and SwiftTerm's own cases of
/// Ghostty's pattern for paths in plain text.
void main() {
  const files = {
    '/work/app/docs/handoff.md',
    '/work/app/lib/main.dart',
    '/work/app/my notes.md',
    '/work/readme.md',
    '/home/notes.md',
    '/etc/hosts',
    '/work/app/odd:7',
    '/work/app/100%.md',
    '/home/app/docs/plan.md',
    '/work/app/.claude/worktrees/w/.git',
    '/work/app/.claude/worktrees/w/lib/main.dart',
    '/work/app/docs/design.md',
    '/work/app/.saqlume/tracker/98-task/requirements.md',
    '/work/app/.saqlume/tracker/207-epic/160-task/requirements.md',
  };
  const gits = {
    '/work/app/.claude/worktrees/w/.git':
        'gitdir: /work/app/.git/worktrees/w\n',
  };
  const thisMac = {'studio.local', 'studio'};

  /// What [link] opens, as a path for a file and whole for an address.
  String? target(String link, {String? folder = '/work/app'}) {
    final uri = consoleLinkTarget(
      link,
      folder: folder,
      home: '/home',
      hostNames: thisMac,
      exists: files.contains,
      read: (path) => gits[path],
    );
    if (uri == null) return null;
    return uri.isScheme('file') ? uri.toFilePath() : '$uri';
  }

  group('the address of a link', () {
    test('an address with a scheme is opened as it is', () {
      expect(target('https://example.com/TT-1'), 'https://example.com/TT-1');
      expect(target('mailto:owner@example.com'), 'mailto:owner@example.com');
    });

    test("a relative path is the file in the conversation's folder", () {
      expect(target('docs/handoff.md'), '/work/app/docs/handoff.md');
      expect(target('./lib/main.dart'), '/work/app/lib/main.dart');
      expect(target('../readme.md'), '/work/readme.md');
      expect(target('my%20notes.md'), '/work/app/my notes.md');
    });

    // The helper writes the session's folder with the owner's home `~`.
    test("a relative path is read from a folder written from home", () {
      expect(target('docs/plan.md', folder: '~/app'), '/home/app/docs/plan.md');
    });

    // The owner on 2026-11-12: «из истории сейчас не получилось открыть
    // файл: сессия kj, файл docs/records/2026-11/…-design.md» — the
    // session worked in a worktree, the file was in the main checkout.
    test('a path not in a worktree is read from its main checkout', () {
      const worktree = '/work/app/.claude/worktrees/w';
      expect(
        target('docs/design.md', folder: worktree),
        '/work/app/docs/design.md',
      );
      expect(
        target('lib/main.dart', folder: worktree),
        '$worktree/lib/main.dart',
        reason: "the worktree's own first",
      );
      expect(target('docs/none.md', folder: worktree), isNull);
      expect(
        target('design.md', folder: '$worktree/docs'),
        '/work/app/docs/design.md',
        reason: 'from the same folder of the main checkout',
      );
    });

    // The owner's task 86: a session names a file of its task's folder,
    // which git does not keep: the worktree it works in has no `.saqlume`.
    // The paths as sessions wrote them: whole, as `put_file` answers, and
    // from the project's folder.
    test("a task's file is read from the tracker of the main checkout", () {
      const worktree = '/work/app/.claude/worktrees/w';
      const task =
          '/work/app/.saqlume/tracker/207-epic/160-task/requirements.md';
      expect(target(task, folder: worktree), task);
      expect(
        target('.saqlume/tracker/98-task/requirements.md', folder: worktree),
        '/work/app/.saqlume/tracker/98-task/requirements.md',
      );
      expect(
        target(
          '.saqlume/tracker/207-epic/160-task/requirements.md',
          folder: worktree,
        ),
        task,
      );
      // The page takes both for links in plain text, and the stop after
      // the path, which the target lets go.
      for (final (path, whole) in [
        (task, task),
        (
          '.saqlume/tracker/98-task/requirements.md',
          '/work/app/.saqlume/tracker/98-task/requirements.md',
        ),
      ]) {
        final line = 'Требования: $path.';
        final link = implicitLinkAt(line, line.indexOf('requirements'));
        expect(link?.text, '$path.');
        expect(target(link!.text, folder: worktree), whole);
      }
    });

    test('a path from the root or from home needs no folder', () {
      expect(target('/etc/hosts', folder: null), '/etc/hosts');
      expect(target('~/notes.md', folder: null), '/home/notes.md');
      expect(
        target('docs/handoff.md', folder: null),
        isNull,
        reason: 'a relative path read from nowhere',
      );
    });

    test('a line after the name is let go', () {
      for (final link in [
        'lib/main.dart:12',
        'lib/main.dart:12:5',
        'lib/main.dart:12-20',
        'lib/main.dart#L12',
        '/work/app/lib/main.dart:3',
        'main.dart:12',
      ]) {
        final expected = link == 'main.dart:12'
            ? null
            : '/work/app/lib/main.dart';
        expect(target(link), expected, reason: link);
      }
      expect(
        target('./odd:7'),
        '/work/app/odd:7',
        reason: 'a file named so is taken whole',
      );
    });

    /// Claude Code ends a sentence right after a path in backticks, and the
    /// console shows no backticks: `docs/handoff.md`. reads `docs/handoff.md.`
    test('a stop or a comma after the name is let go', () {
      for (final (link, file) in [
        ('docs/handoff.md.', '/work/app/docs/handoff.md'),
        ('docs/handoff.md,', '/work/app/docs/handoff.md'),
        ('docs/handoff.md...', '/work/app/docs/handoff.md'),
        ('lib/main.dart:12.', '/work/app/lib/main.dart'),
        ('/work/app/lib/main.dart.', '/work/app/lib/main.dart'),
      ]) {
        expect(target(link), file, reason: link);
      }
      expect(target('docs/nowhere.md.'), isNull);
    });

    /// A dot before the colon is a file's name, not a scheme.
    test('a name with a dot is a file and its line', () {
      expect(
        target('handoff.md:3', folder: '/work/app/docs'),
        '/work/app/docs/handoff.md',
      );
    });

    test('a file address of this machine is its file', () {
      expect(
        target('file:///work/app/docs/handoff.md'),
        '/work/app/docs/handoff.md',
      );
      expect(target('file://localhost/etc/hosts'), '/etc/hosts');
      expect(target('file://elsewhere.example/etc/hosts'), isNull);
    });

    /// The Mac's names come from the case here, not from the machine it runs
    /// on; the long name, the short one and either in capitals.
    test('a file address names this Mac by any of its names', () {
      expect(target('file://studio.local/etc/hosts'), '/etc/hosts');
      expect(target('file://studio/etc/hosts'), '/etc/hosts');
      expect(target('file://Studio.Local/etc/hosts'), '/etc/hosts');
      expect(target('file:///work/app/my%20notes.md'), '/work/app/my notes.md');
    });

    test('a percent that stands for nothing is taken as written', () {
      expect(target('100%.md'), '/work/app/100%.md');
      expect(target('docs/%zz.md'), isNull);
    });

    test('nothing for a path that names no file', () {
      expect(target('docs/nowhere.md'), isNull);
      expect(target('/nowhere/at/all.md'), isNull);
      expect(target(''), isNull);
    });
  });

  group('the console opens a link', () {
    late Directory folder;
    late List<String> notes;
    late List<Uri> opened;
    late int beeps;
    late ConsoleLinks links;

    setUp(() {
      folder = Directory.systemTemp.createTempSync('saqlume-console-links');
      addTearDown(() => folder.deleteSync(recursive: true));
      File('${folder.path}/docs/handoff.md').createSync(recursive: true);
      notes = [];
      opened = [];
      beeps = 0;
      links = ConsoleLinks(
        opener: _Opener(opened),
        home: folder.path,
        hostNames: const {},
        note: notes.add,
        beep: () => beeps += 1,
      );
    });

    /// A path the console found in the text is the conversation's file, and
    /// a path that names none opens nothing.
    test(
      "the console opens a path as the file in the conversation's folder",
      () async {
        expect(
          await links.open('docs/handoff.md:12', folder: folder.path),
          ConsoleLinkKind.file,
        );
        expect(
          await links.open('docs/nowhere.md', folder: folder.path),
          ConsoleLinkKind.noFile,
        );
        expect(
          await links.open('https://example.com/TT-1', folder: folder.path),
          ConsoleLinkKind.address,
        );

        expect(opened, [
          Uri.file('${folder.path}/docs/handoff.md'),
          Uri.parse('https://example.com/TT-1'),
        ]);
        expect(beeps, 1, reason: 'the no for the path that names nothing');
      },
    );

    test('the journal is told the kind of link and never its text', () async {
      await links.open('docs/handoff.md:12', folder: folder.path);
      await links.open('docs/nowhere.md', folder: folder.path);
      await links.open('https://example.com/TT-1', folder: folder.path);

      expect(notes, [
        'console link: file',
        'console link: no file',
        'console link: address',
      ]);
    });
  });

  /// `docs/records/2026-10-24-open-in-editor-design.md`: the editor opens
  /// the file at the line the link names after it.
  group('the line a link names', () {
    ({int line, int? column})? at(String text) =>
        consoleLinkLine(text, '/work/app/lib/main.dart');

    test('a line, a column, a range of lines', () {
      expect(at('lib/main.dart:12'), (line: 12, column: null));
      expect(at('lib/main.dart:12:5'), (line: 12, column: 5));
      expect(at('lib/main.dart:12-20'), (line: 12, column: null));
      expect(at('lib/main.dart:12.'), (line: 12, column: null));
      expect(at(' lib/main.dart:12 '), (line: 12, column: null));
    });

    test("an address's line", () {
      expect(at('file:///work/app/lib/main.dart#L12'), (
        line: 12,
        column: null,
      ));
      expect(at('file:///work/app/lib/main.dart#L12C5'), (line: 12, column: 5));
      expect(at('file:///work/app/lib/main.dart#L12-L20'), (
        line: 12,
        column: null,
      ));
    });

    test('no line, line naught, or a name that ends like one', () {
      expect(at('lib/main.dart'), isNull);
      expect(at('lib/main.dart:0'), isNull);
      expect(consoleLinkLine('odd:7', '/work/app/odd:7'), isNull);
    });
  });

  /// Task 406: the place a link names after the file's name.
  group('the place a link names', () {
    String? at(String text) =>
        consoleLinkPlace(text, '/work/app/docs/details.html');

    test('parameters, a section, both, as written', () {
      expect(at('docs/details.html#errors'), '#errors');
      expect(at('docs/details.html?lang=ru'), '?lang=ru');
      expect(at('docs/details.html?lang=ru#errors'), '?lang=ru#errors');
      expect(at('docs/details.html#%D1%80'), '#%D1%80');
      expect(at(' docs/details.html#errors. '), '#errors');
      expect(at('docs/details.html#L12'), '#L12');
    });

    test("an address's query and fragment", () {
      expect(at('file:///work/app/docs/details.html?a=1&b=2#x'), '?a=1&b=2#x');
      expect(at('file:///work/app/docs/details.html'), isNull);
      expect(at('https://example.com/a?b=c'), isNull);
    });

    // The review of task 406, round 1, finding 2: a place's `..` and `//`
    // are its own, not folders: the link opens its own file, not a
    // neighbour the folded path names; a folder's `#` still opens.
    test("a place's `..` keeps its file", () {
      final room = Directory.systemTemp.createTempSync('saqlume-place-dots');
      addTearDown(() => room.deleteSync(recursive: true));
      final p = room.resolveSymbolicLinksSync();
      File('$p/deck.html').createSync();
      File('$p/other.html').createSync();
      File('$p/a#b/notes.md').createSync(recursive: true);
      String? opened(String text) => consoleLinkTarget(
        text,
        home: '/home',
        hostNames: const {},
        exists: (path) => File(path).existsSync(),
      )?.toFilePath();
      expect(opened('$p/deck.html?p=a/../other.html'), '$p/deck.html');
      expect(opened('$p/deck.html?u=x//y'), '$p/deck.html');
      expect(opened('$p/a#b/notes.md'), '$p/a#b/notes.md');
      expect(opened('$p/a#b/../other.html'), '$p/other.html');
      // Round 2, finding 2: a name written `%20` is read decoded before a
      // folded place is: its own file, not the neighbour.
      File('$p/My deck.html').createSync();
      expect(opened('$p/My%20deck.html?p=a/../other.html'), '$p/My deck.html');
    });

    // The review of task 440, finding 1: the name of a file with `#` or `?`
    // in it, written `%23`, before a place or a line.
    test('a name with an encoded `#` or `?` keeps its place', () {
      const names = {'/w/a#b.html', '/w/a?b.html', '/w/a#b.md', '/w/a'};
      String? opened(String text) => consoleLinkTarget(
        text,
        folder: '/w',
        home: '/home',
        hostNames: const {},
        exists: names.contains,
      )?.toFilePath();
      for (final (text, path, place) in [
        ('a%23b.html#end', '/w/a#b.html', '#end'),
        ('a%3Fb.html?lang=ru#3', '/w/a?b.html', '?lang=ru#3'),
        ('a%23b.md:12', '/w/a#b.md', null),
        ('a%23b.html', '/w/a#b.html', null),
        ('a#b.html', '/w/a#b.html', null),
        ('a#end', '/w/a', '#end'),
      ]) {
        expect(opened(text), path, reason: text);
        expect(consoleLinkPlace(text, path), place, reason: text);
      }
    });

    test('no place, an empty one, or a name that ends like one', () {
      expect(at('docs/details.html'), isNull);
      expect(at('docs/details.html#'), isNull);
      expect(consoleLinkPlace('a#b.md', '/work/a#b.md'), isNull);
      expect(consoleLinkPlace('a%23b.md', '/work/a#b.md'), isNull);
    });
  });

  /// The owner's word of 2026-10-24: a text file inside the conversation's
  /// folder goes to the editor, one outside asks, the rest is the system's.
  group('a text file goes to the code editor', () {
    late Directory room;
    late String folder;
    late String outside;
    late List<Uri> opened;
    late ConsoleLinks links;

    setUp(() {
      room = Directory.systemTemp.createTempSync('saqlume-console-editor');
      addTearDown(() => room.deleteSync(recursive: true));
      folder = '${room.path}/app';
      File('$folder/lib/main.dart').createSync(recursive: true);
      outside = '${room.path}/notes.md';
      File(outside).createSync();
      opened = [];
      links = ConsoleLinks(
        opener: _Opener(opened),
        home: room.path,
        hostNames: const {},
        note: (_) {},
        beep: () {},
      );
    });

    test('inside the folder, at its line, with no question', () async {
      final editor = links.editor = _Editor();

      final kind = await links.open('lib/main.dart:12:5', folder: folder);

      expect(kind, ConsoleLinkKind.file);
      expect(editor.edited, [('$folder/lib/main.dart', 12, 5)]);
      expect(editor.asked, isEmpty);
      expect(opened, isEmpty);
    });

    test('a folder from home is the same folder', () async {
      final editor = links.editor = _Editor();

      await links.open('$folder/lib/main.dart', folder: '~/app');

      expect(editor.edited, [('$folder/lib/main.dart', null, null)]);
      expect(editor.asked, isEmpty);
    });

    test('outside it, as the owner answers', () async {
      final yes = links.editor = _Editor(answer: true);
      await links.open('$outside:3', folder: folder);
      expect(yes.asked, [outside]);
      expect(yes.edited, [(outside, 3, null)]);

      final system = links.editor = _Editor(answer: false);
      await links.open(outside, folder: folder);
      expect(system.edited, isEmpty);
      expect(opened, [Uri.file(outside)]);

      final aside = links.editor = _Editor();
      await links.open(outside, folder: folder);
      expect(aside.asked, [outside]);
      expect(aside.edited, isEmpty);
      expect(opened, hasLength(1), reason: 'put aside, nothing opens');
    });

    /// «при нажатии в консоли на папку хочу Cmd-click, чтобы папка
    /// открывалась в Finder», the owner on 2026-11-09.
    test('a folder is the system\'s, and the editor is not asked', () async {
      final editor = links.editor = _Editor(text: true);
      Directory('$folder/site.html').createSync();

      final kind = await links.open('lib/', folder: folder);
      await links.open('site.html', folder: folder);

      expect(kind, ConsoleLinkKind.file);
      expect(editor.asked, isEmpty);
      expect(editor.edited, isEmpty);
      expect(opened, [
        Uri.file('$folder/lib'),
        Uri.file('$folder/site.html'),
      ], reason: 'a folder named as a page is no page');
    });

    test('what the editor does not take is the system\'s', () async {
      final editor = links.editor = _Editor(text: false);

      await links.open('lib/main.dart:12', folder: folder);
      await links.open('https://example.com', folder: folder);

      expect(editor.asked, isEmpty);
      expect(editor.edited, isEmpty);
      expect(opened, [
        Uri.file('$folder/lib/main.dart'),
        Uri.parse('https://example.com'),
      ]);
    });
  });

  /// «да, html и svg браузером», the owner on 2026-11-05: a preview opened
  /// in the code editor. SVG went back to the system the same day: «надо
  /// убрать для svg поиск браузера и открывать системой».
  group('a page goes to the browser', () {
    late Directory room;
    late String folder;
    late List<Uri> opened;
    late List<String> browsed;
    late List<String?> places;
    late int beeps;

    ConsoleLinks linksWith({required bool browserTakes}) => ConsoleLinks(
      opener: _Opener(opened),
      home: room.path,
      hostNames: const {},
      note: (_) {},
      beep: () => beeps += 1,
      browse: (path, {at}) async {
        browsed.add(path);
        places.add(at);
        return browserTakes;
      },
    )..editor = _Editor();

    setUp(() {
      room = Directory.systemTemp.createTempSync('saqlume-console-pages');
      addTearDown(() => room.deleteSync(recursive: true));
      folder = '${room.path}/app';
      for (final name in ['preview.html', 'logo.SVG', 'old.htm', 'notes.md']) {
        File('$folder/wip/$name').createSync(recursive: true);
      }
      opened = [];
      beeps = 0;
      browsed = [];
      places = [];
    });

    test('HTML opens in the browser, not the code editor', () async {
      final links = linksWith(browserTakes: true);
      final editor = links.editor! as _Editor;

      for (final name in ['preview.html', 'old.htm']) {
        expect(
          await links.open('wip/$name', folder: folder),
          ConsoleLinkKind.file,
        );
      }
      await links.open('wip/notes.md', folder: folder);

      expect(browsed, ['$folder/wip/preview.html', '$folder/wip/old.htm']);
      expect(editor.edited, [('$folder/wip/notes.md', null, null)]);
      expect(opened, isEmpty);
    });

    test('a page the browser did not take is the system\'s', () async {
      final links = linksWith(browserTakes: false);

      await links.open('wip/preview.html', folder: folder);

      expect(browsed, ['$folder/wip/preview.html']);
      expect(opened, [Uri.file('$folder/wip/preview.html')]);
      expect((links.editor! as _Editor).edited, isEmpty);
    });

    /// Task 440: on Linux without Qt WebEngine no tab takes a page, and the
    /// browser opens it at the place its link names, as a tab does.
    test(
      'a link to a place in a page brings the place to the browser',
      () async {
        final links = linksWith(browserTakes: true);

        await links.open('wip/preview.html#errors', folder: folder);
        await links.open('wip/preview.html?lang=ru#L12', folder: folder);
        await links.open('wip/preview.html', folder: folder);
        await links.openFromPage(
          Uri.parse('file://$folder/wip/preview.html?t=10:30#top'),
        );
        await links.openFromPage(
          Uri.parse('file://$folder/wip/preview.html#L12'),
        );
        await links.browseFile('$folder/wip/preview.html', at: '#end');

        expect(browsed, List.filled(6, '$folder/wip/preview.html'));
        expect(places, [
          '#errors',
          '?lang=ru#L12',
          null,
          '?t=10:30#top',
          '#L12',
          '#end',
        ]);
        expect(opened, isEmpty);
      },
    );

    /// The host calls an SVG a picture, not text: the editor does not take
    /// it, and the system opens it with what it chose for it.
    test(
      'an SVG is not looked up a browser for: the system opens it',
      () async {
        final links = linksWith(browserTakes: true)
          ..editor = _Editor(text: false);

        await links.open('wip/logo.SVG', folder: folder);

        expect(browsed, isEmpty);
        expect(opened, [Uri.file('$folder/wip/logo.SVG')]);
      },
    );

    /// Task 394: on macOS a tab shows a page in the system's `WKWebView`;
    /// elsewhere, as above, the browser does.
    group('on macOS', () {
      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
      });

      test('a page goes to a tab of the window', () async {
        final tabbed = <String>[];
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) {
            tabbed.add(path);
            return true;
          };

        await links.open('wip/preview.html', folder: folder);
        await links.open('wip/old.htm', folder: folder);

        expect(tabbed, ['$folder/wip/preview.html', '$folder/wip/old.htm']);
        expect(browsed, isEmpty);
        expect(opened, isEmpty);
      });

      /// Task 647: a file opened from a task's page remembers the task.
      test('a tab is opened from the item whose page has the link', () async {
        final asked = <(String, int?, String?)>[];
        final links = linksWith(browserTakes: true);
        final ofTask = links.askedFrom('tracker:/p#7');
        expect(ofTask.tab, isNull);
        // Set after: the window sets it once it is up.
        links.tab = (path, {line, at, from}) {
          asked.add((path, line, from));
          return true;
        };

        await ofTask.open('wip/preview.html', folder: folder);
        ofTask.openInTab('/x/notes.md', line: 3);
        await links.open('wip/preview.html', folder: folder);

        expect(asked, [
          ('$folder/wip/preview.html', null, 'tracker:/p#7'),
          ('/x/notes.md', 3, 'tracker:/p#7'),
          ('$folder/wip/preview.html', null, null),
        ]);
      });

      test('a page no tab takes goes to the browser', () async {
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) => false;

        await links.open('wip/preview.html', folder: folder);

        expect(browsed, ['$folder/wip/preview.html']);
      });

      test('a page pressed in the Explorer is a tab too', () async {
        final previewed = <String>[];
        final links = linksWith(browserTakes: true)
          ..preview = (path, {required keep, changes = false}) {
            previewed.add(path);
            return true;
          };

        await links.openFromTree('$folder/wip/preview.html', keep: false);

        expect(previewed, ['$folder/wip/preview.html']);
        expect(browsed, isEmpty);
      });

      /// «Open in Browser» of a page's tab: the browser, the system when it
      /// did not take it, the beep when the page is gone.
      test("a page's tab opens it in the browser", () async {
        final browser = linksWith(browserTakes: true);
        await browser.browseFile('$folder/wip/preview.html');
        expect(browsed, ['$folder/wip/preview.html']);
        expect(opened, isEmpty);

        final none = linksWith(browserTakes: false);
        await none.browseFile('$folder/wip/preview.html');
        expect(opened, [Uri.file('$folder/wip/preview.html')]);

        await none.browseFile('$folder/wip/gone.html');
        expect(browsed, hasLength(2), reason: 'a page gone is asked of none');
      });

      /// A link out of a page in a tab: as a Command-click opens it.
      test('a page\'s link to a file opens as a Command-click', () async {
        final tabbed = <String>[];
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) {
            tabbed.add(path);
            return true;
          };

        await links.openFromPage(Uri.file('$folder/wip/preview.html'));
        await links.openFromPage(
          Uri.parse('file://$folder/wip/notes.md?x=1#top'),
        );

        expect(tabbed, ['$folder/wip/preview.html', '$folder/wip/notes.md']);
        expect(opened, isEmpty);
      });

      /// Task 406: a link to a place in another file brings its place to
      /// the tab, the parameters and the section as the address writes
      /// them.
      test("a page's link to a place in a file brings the place", () async {
        final tabbed = <(String, int?, String?)>[];
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) {
            tabbed.add((path, line, at));
            return true;
          };

        await links.openFromPage(
          Uri.parse('file://$folder/wip/preview.html#errors'),
        );
        await links.openFromPage(
          Uri.parse('file://$folder/wip/preview.html?lang=ru#%D1%80'),
        );
        await links.openFromPage(Uri.parse('file://$folder/wip/notes.md?x=1'));
        await links.openFromPage(Uri.file('$folder/wip/notes.md'));

        expect(tabbed, [
          ('$folder/wip/preview.html', null, '#errors'),
          ('$folder/wip/preview.html', null, '?lang=ru#%D1%80'),
          ('$folder/wip/notes.md', null, '?x=1'),
          ('$folder/wip/notes.md', null, null),
        ]);
      });

      /// Task 406, offer 4 (the owner: fix it here): a page's link to a
      /// line of a file, `notes.md#L12` or `notes.md:12`, opens that line,
      /// as a Command-click does; a page's own `#L12` stays its section.
      test("a page's link to a line of a file brings the line", () async {
        final tabbed = <(String, int?, String?)>[];
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) {
            tabbed.add((path, line, at));
            return true;
          };

        await links.openFromPage(Uri.file('$folder/wip/notes.md:12'));
        await links.openFromPage(Uri.file('$folder/wip/notes.md:12:5'));
        await links.openFromPage(Uri.parse('file://$folder/wip/notes.md#L7'));
        await links.openFromPage(
          Uri.parse('file://$folder/wip/notes.md?t=10:30'),
        );
        await links.openFromPage(
          Uri.parse('file://$folder/wip/preview.html#L12'),
        );
        // Round 2, finding 3: a line after parameters, as a Command-click
        // reads it.
        await links.openFromPage(
          Uri.parse('file://$folder/wip/notes.md?view=1#L12'),
        );

        expect(tabbed, [
          ('$folder/wip/notes.md', 12, null),
          ('$folder/wip/notes.md', 12, null),
          ('$folder/wip/notes.md', 7, null),
          ('$folder/wip/notes.md', null, '?t=10:30'),
          ('$folder/wip/preview.html', null, '#L12'),
          ('$folder/wip/notes.md', 12, null),
        ]);
      });

      /// Task 406: a Command-click brings the place too; a page's
      /// parameters and section are never its lines (the review of its
      /// design, finding 5), a Markdown file's `#L12` and `:12` are.
      test('a Command-click brings the place or the line', () async {
        final tabbed = <(String, int?, String?)>[];
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) {
            tabbed.add((path, line, at));
            return true;
          };

        for (final text in [
          'wip/preview.html#errors.',
          'wip/preview.html?time=10:30',
          'wip/preview.html?lang=ru#L12',
          'wip/preview.html:12',
          'wip/notes.md#раздел',
          'wip/notes.md#L12',
          'wip/notes.md:12',
          'file://$folder/wip/preview.html?a=1#b',
        ]) {
          await links.open(text, folder: folder);
        }

        expect(tabbed, [
          ('$folder/wip/preview.html', null, '#errors'),
          ('$folder/wip/preview.html', null, '?time=10:30'),
          ('$folder/wip/preview.html', null, '?lang=ru#L12'),
          ('$folder/wip/preview.html', 12, null),
          ('$folder/wip/notes.md', null, '#раздел'),
          ('$folder/wip/notes.md', 12, null),
          ('$folder/wip/notes.md', 12, null),
          ('$folder/wip/preview.html', null, '?a=1#b'),
        ]);
      });

      /// As a Command-click on a path that is nowhere: the beep, and no
      /// tab of nothing (task 394, review).
      test('a page\'s link to a file that is gone opens nothing', () async {
        final tabbed = <String>[];
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) {
            tabbed.add(path);
            return true;
          };

        for (final name in ['gone.html', 'gone.md', 'gone.dart']) {
          final before = beeps;
          await links.openFromPage(Uri.file('$folder/wip/$name'));
          expect(beeps, before + 1, reason: name);
        }

        expect(tabbed, isEmpty);
        expect(browsed, isEmpty);
        expect(opened, isEmpty);
        expect((links.editor! as _Editor).edited, isEmpty);
      });

      test('a page\'s link to a site or mail is the system\'s', () async {
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) => true;

        await links.openFromPage(Uri.parse('https://example.com/a?b=c'));
        await links.openFromPage(Uri.parse('mailto:a@b.c'));

        expect(opened, [
          Uri.parse('https://example.com/a?b=c'),
          Uri.parse('mailto:a@b.c'),
        ]);
        expect(browsed, isEmpty);
      });

      test('a page\'s link to a file no tab shows goes on as a '
          'Command-click\'s', () async {
        final links = linksWith(browserTakes: true)
          ..tab = (path, {line, at, from}) => false;

        await links.openFromPage(Uri.file('$folder/wip/preview.html'));
        await links.openFromPage(Uri.file('$folder/wip/notes.md'));

        expect(browsed, ['$folder/wip/preview.html']);
        expect((links.editor! as _Editor).edited, [
          ('$folder/wip/notes.md', null, null),
        ]);
      });

      test('an SVG is still the system\'s', () async {
        final links = linksWith(browserTakes: true)
          ..editor = _Editor(text: false)
          ..tab = (path, {line, at, from}) => true;

        expect(consoleLinkInTab('/a/b.svg'), isFalse);
        await links.open('wip/logo.SVG', folder: folder);

        expect(browsed, isEmpty);
        expect(opened, [Uri.file('$folder/wip/logo.SVG')]);
      });

      test('a page is a tab page by its extension', () {
        for (final path in ['/a/b.html', '/a/b.HTM', '/a/b.xhtml']) {
          expect(consoleLinkIsTabPage(path), isTrue, reason: path);
          expect(consoleLinkInTab(path), isTrue, reason: path);
        }
      });
    });

    test('elsewhere a page is no tab of the window', () {
      for (final platform in [TargetPlatform.linux, TargetPlatform.windows]) {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        expect(consoleLinkIsTabPage('/a/b.html'), isFalse, reason: '$platform');
        expect(consoleLinkInTab('/a/b.html'), isFalse, reason: '$platform');
      }
    });

    test('a page is HTML by its extension, in any case', () {
      for (final path in ['/a/b.html', '/a/b.HTM', '/a/b.xhtml']) {
        expect(consoleLinkIsPage(path), isTrue, reason: path);
      }
      for (final path in [
        '/a/b.svg',
        '/a/b.md',
        '/a/html',
        '/a/.html',
        '/a.html/b',
        '',
      ]) {
        expect(consoleLinkIsPage(path), isFalse, reason: path);
      }
    });
  });

  group('the terminal shows its folder in the Finder', () {
    test('a folder that is there is opened as a folder', () async {
      final folder = Directory.systemTemp.createTempSync('saqlume-reveal');
      addTearDown(() => folder.deleteSync(recursive: true));
      final opened = <Uri>[];
      var beeps = 0;
      final links = ConsoleLinks(
        opener: _Opener(opened),
        home: folder.path,
        hostNames: const {},
        note: (_) {},
        beep: () => beeps += 1,
      );

      await links.reveal(folder.path);
      await links.reveal('${folder.path}/gone');
      await links.reveal(null);

      expect(opened, [Uri.directory(folder.path)]);
      expect(beeps, 2, reason: 'the no for a folder gone and one not known');
    });
  });

  test('a task file opens with the system, not the code editor', () async {
    final folder = Directory.systemTemp.createTempSync('saqlume-file-open');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/TODO.md')..createSync();
    final opened = <Uri>[];
    var beeps = 0;
    final links = ConsoleLinks(
      opener: _Opener(opened),
      home: folder.path,
      hostNames: const {},
      note: (_) {},
      beep: () => beeps += 1,
    );
    final editor = links.editor = _Editor(text: true);

    await links.openFile(file.path);
    await links.openFile('${folder.path}/gone.md');

    expect(opened, [Uri.file(file.path)]);
    expect(editor.edited, isEmpty);
    expect(beeps, 1, reason: 'the no for a file gone');
  });

  test('a task file or a folder the system did not open gives the no, '
      'and the journal says so without the path', () async {
    final folder = Directory.systemTemp.createTempSync('saqlume-file-unopened');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/TODO.md')..createSync();
    final opened = <Uri>[];
    final notes = <String>[];
    var beeps = 0;
    final links = ConsoleLinks(
      opener: _Opener(opened, opens: false),
      home: folder.path,
      hostNames: const {},
      note: notes.add,
      beep: () => beeps += 1,
    );

    await links.openFile(file.path);
    await links.reveal(folder.path);

    expect(opened, [Uri.file(file.path), Uri.directory(folder.path)]);
    expect(beeps, 2);
    expect(notes, hasLength(2));
    expect(notes.where((line) => line.contains(folder.path)), isEmpty);
  });

  /// `docs/backlog.md`, To Do: «„Показать в Finder“ открывает папку,
  /// а не выделяет файл».
  test('«Show in Finder» selects the file in its folder, '
      'and a file gone, or not shown, gives the no', () async {
    final folder = Directory.systemTemp.createTempSync('saqlume-file-select');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/TODO.md')..createSync();
    final selected = <String>[];
    final notes = <String>[];
    var beeps = 0;
    ConsoleLinks links({bool opens = true}) => ConsoleLinks(
      opener: _Opener([], opens: opens, selected: selected),
      home: folder.path,
      hostNames: const {},
      note: notes.add,
      beep: () => beeps += 1,
    );

    await links().revealFile(file.path);
    expect(selected, [file.path]);
    expect(beeps, 0);

    await links().revealFile('${folder.path}/gone.md');
    expect(selected, [file.path], reason: 'a file gone is not asked');
    expect(beeps, 1);

    await links(opens: false).revealFile(file.path);
    expect(beeps, 2);
    expect(notes, hasLength(1));
    expect(notes.where((line) => line.contains(folder.path)), isEmpty);
  });

  // The owner's question of 2026-11-11, «можем сделать правой кнопкой на
  // файлах открывать меню: открыть во вкладке, открыть в редакторе, показать
  // в Finder?».
  test('the right button finds the file or folder a link names, '
      'never an address', () {
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      exists: (path) => const {
        '/Users/owner/work/docs',
        '/Users/owner/work/docs/a.md',
      }.contains(path),
      isFolder: (path) => path == '/Users/owner/work/docs',
    );

    expect(links.fileAt('docs/a.md:3', folder: '/Users/owner/work'), (
      path: '/Users/owner/work/docs/a.md',
      folder: false,
      tab: true,
      place: (line: 3, column: null),
    ));
    expect(links.fileAt('docs', folder: '/Users/owner/work'), (
      path: '/Users/owner/work/docs',
      folder: true,
      tab: false,
      place: null,
    ));
    expect(links.fileAt('https://example.com/a.md'), isNull);
    expect(links.fileAt('gone.md', folder: '/Users/owner/work'), isNull);
  });

  // The owner's question of 2026-11-11, «в файлах документации файлы часто
  // записаны без пути. мы может искать такие файлы в проекте и предлагать
  // открыть их?», and «надо и там, и там … искать только при нажатии».
  group('a name without its folder', () {
    final asked = <(String, String)>[];
    late ConsoleLinks links;

    setUp(() {
      asked.clear();
      links = ConsoleLinks(
        opener: _Opener([]),
        home: '/Users/owner',
        hostNames: const {},
        note: (_) {},
        exists: (path) => const {
          '/Users/owner/work/.git',
          '/Users/owner/work/docs',
          '/Users/owner/work/docs/here.md',
        }.contains(path),
        find: (root, tail) async {
          asked.add((root, tail));
          return ['$root/lib/markdown/$tail', '$root/test/$tail'];
        },
      );
    });

    // The review of task 406, round 2, finding 1: a name with a place the
    // path would fold, `#/` or `?url=https://x/`, is looked for by its name.
    test("a name with a place the path would fold is looked for", () {
      const folder = '/Users/owner/work/docs';
      expect(links.searchedName('deck.html#/', folder: folder), 'deck.html');
      expect(
        links.searchedName('deck.html?url=https://x/', folder: folder),
        'deck.html',
      );
      expect(
        links.searchedName('deck.html#intro', folder: folder),
        'deck.html',
      );
    });

    test('is looked for when it names nothing where it is read from', () {
      const folder = '/Users/owner/work/docs';
      expect(links.searchable('md_view.dart', folder: folder), isTrue);
      expect(links.searchable('md_view.dart:12.', folder: folder), isTrue);
      expect(links.searchable('markdown/md_view.dart', folder: folder), isTrue);
      expect(links.searchable('here.md', folder: folder), isFalse);
      expect(links.searchable('/abs/gone.md', folder: folder), isFalse);
      expect(links.searchable('~/gone.md', folder: folder), isFalse);
      expect(links.searchable('https://a.org/x.md', folder: folder), isFalse);
      expect(links.searchable('../x.md', folder: folder), isFalse);
      expect(links.searchable('words', folder: folder), isFalse);
      expect(
        links.searchable('низ-те\u0308мная.png', folder: folder),
        isTrue,
        reason: '`ls` writes `ё` as `е` and a mark',
      );
      expect(links.searchable('\u0308x.png', folder: folder), isFalse);
      expect(links.searchable('md_view.dart'), isFalse, reason: 'no folder');
      expect(
        links.searchable('md_view.dart', folder: '/Users/owner'),
        isFalse,
        reason: 'no project',
      );
    });

    // The owner on 2026-11-18: a session in `~/development/ai-first-talk`,
    // no checkout, named `post1-ru.png`, which lay in `channel/`, and the
    // right button showed no menu at all. Outside git the session's folder
    // is the project; the home folder, and what is above it, is none.
    test('outside git is looked for in the folder it is read from', () async {
      const folder = '/Users/owner/talk';
      expect(links.searchable('post1-ru.png', folder: folder), isTrue);
      expect(links.searchable('post1-ru.png', folder: '$folder/'), isTrue);
      expect(links.searchable('post1-ru.png', folder: '~/talk'), isTrue);
      expect(links.searchable('post1-ru.png', folder: '/Users'), isFalse);
      expect(links.searchable('post1-ru.png', folder: '/'), isFalse);
      expect(links.searchable('post1-ru.png', folder: '~'), isFalse);

      final found = await links.search('post1-ru.png', folder: '~/talk');
      expect(asked, [(folder, 'post1-ru.png')]);
      expect(found!.root, folder);
    });

    test('is found in its project, and opens with its line', () async {
      final found = await links.search(
        'md_view.dart:12.',
        folder: '/Users/owner/work/docs',
      );
      expect(asked, [('/Users/owner/work', 'md_view.dart')]);
      expect(found!.root, '/Users/owner/work');
      expect(found.files.map((file) => file.path), [
        '/Users/owner/work/lib/markdown/md_view.dart',
        '/Users/owner/work/test/md_view.dart',
      ]);
      // A code file is the tabs' (the owner, 2026-11-22).
      expect(found.files.first.tab, isTrue);
      expect(
        found.opens(found.files.first),
        '/Users/owner/work/lib/markdown/md_view.dart:12.',
      );
    });
  });

  // «сессия hisbible-aver предлагает посмотреть файл Авер_usfm.zip. но я не
  // могу его открыть», then «да, пусть ищет и в основной копии» (the owner,
  // 2026-11-16): the file lay in an ignored folder of the main checkout.
  test('a name a worktree has nothing of is looked for in its main '
      'checkout', () async {
    const worktree = '/Users/owner/work/.claude/worktrees/w';
    final asked = <String>[];
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      exists: const {'$worktree/.git', '/Users/owner/work/.git'}.contains,
      read: (path) => path == '$worktree/.git'
          ? 'gitdir: /Users/owner/work/.git/worktrees/w\n'
          : null,
      find: (root, tail) async {
        asked.add(root);
        return root == '/Users/owner/work'
            ? ['$root/aver-sources/build/$tail']
            : const [];
      },
    );
    final found = await links.search('Авер_usfm.zip', folder: worktree);
    expect(asked, [worktree, '/Users/owner/work']);
    expect(found!.root, '/Users/owner/work');
    expect(found.files.map((file) => file.path), [
      '/Users/owner/work/aver-sources/build/Авер_usfm.zip',
    ]);
    expect(found.named(found.files.single), 'aver-sources/build/Авер_usfm.zip');

    // Found in the worktree, the main checkout is not asked.
    asked.clear();
    final own = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      exists: const {'$worktree/.git'}.contains,
      read: (path) => path == '$worktree/.git'
          ? 'gitdir: /Users/owner/work/.git/worktrees/w\n'
          : null,
      find: (root, tail) async {
        asked.add(root);
        return ['$root/lib/$tail'];
      },
    );
    expect((await own.search('x.dart', folder: worktree))!.root, worktree);
    expect(asked, [worktree]);
  });

  // The History page reads its links from the session's folder as the
  // helper writes it, from home and maybe a worktree's; a bare name there
  // opens as it does in the console (`bareNameWordAt`).
  test("a bare name in a worktree's folder from home opens its main file", () {
    const worktree = '/Users/owner/work/.claude/worktrees/w';
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      exists: const {
        '$worktree/.git',
        '/Users/owner/work/docs/design.md',
      }.contains,
      read: (path) => path == '$worktree/.git'
          ? 'gitdir: /Users/owner/work/.git/worktrees/w\n'
          : null,
    );
    const folder = '~/work/.claude/worktrees/w/docs';
    const line = 'Записал в design.md, см. там';

    final word = lineLinkAt(
      links,
      line,
      line.indexOf('design') + 1,
      folder: folder,
    );
    expect(word, 'design.md');
    expect(
      links.target(word!, folder: folder),
      Uri.file('/Users/owner/work/docs/design.md'),
    );
  });

  /// The owner on 2026-11-24: a path in backticks with spaces in it,
  /// `deck/local/Нужны ли программисты, если есть ИИ.html`, did not open.
  /// The pattern takes no path with a space before its first dot; the
  /// backticks say where the name begins and ends.
  group('a name in backticks', () {
    const name = 'deck/local/Нужны ли программисты, если есть ИИ.html';
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/home',
      hostNames: const {},
      note: (_) {},
      exists: const {
        '/work/deck/local/$name',
        '/work/$name',
        '/work/a b.md',
      }.contains,
    );
    String? at(String line, String word, {int into = 1}) =>
        lineLinkAt(links, line, line.indexOf(word) + into, folder: '/work');

    test('opens whole from any of its words, and from its backticks', () {
      const line = 'Готово: колода собрана в один файл `$name`.';

      for (final word in ['deck', 'Нужны', 'если', 'ИИ', 'html']) {
        expect(at(line, word), name, reason: word);
      }
      expect(at(line, '`', into: 0), name, reason: 'the opening backtick');
      expect(at(line, 'Готово'), isNull);
    });

    test('a doubled fence and the spaces inside it are the markdown\'s', () {
      expect(at('см. `` a b.md `` и всё', 'b.md'), 'a b.md');
    });

    test('a name in backticks that names nothing leaves it to the pattern', () {
      const line = 'запусти `cd deck && python3 gen.py` из корня';

      expect(at(line, 'python3'), isNot(contains('cd deck')));
    });

    test('backticks with no pair are no name', () {
      expect(at('a `b and $name', 'если'), isNot(name));
    });
  });

  /// The owner on 2026-12-23: a path in backticks opened, and the same one
  /// whole, a line of a code block, did not: `—` ended it for the pattern.
  group('a path with spaces and no backticks', () {
    const picture = 'HisBible — как обновить перевод.jpg';
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      exists: const {
        '/',
        '/Users/owner',
        '/Users',
        '/Users/owner/Downloads',
        '/Users/owner/Downloads/$picture',
        '/work/deck',
        '/work/docs/a b.md',
        '/work/docs/Book Copy',
        '/work/docs/Book Copy (1)',
        '/work/docs/Book(1).md',
        '/work/My Files',
        '/work/My Files/Report.jpg',
        '/work/Files',
        '/work/Files/Report.jpg',
        '/work/deck/Нужны ли, если есть ИИ.html',
        '/work/deck/a.md',
        '/work/deck/Что? Где.md',
        '/work/docs',
        '/work/docs/b.md',
        '/work',
        '/work/Мои колоды',
        '/work/Мои колоды/первая.html',
      }.contains,
    );
    String? at(String line, String word) =>
        lineLinkAt(links, line, line.indexOf(word), folder: '/work');

    test('opens from any of its words, whole or from home', () {
      for (final path in [
        '/Users/owner/Downloads/$picture',
        '~/Downloads/$picture',
      ]) {
        for (final word in ['Downloads', 'HisBible', '—', 'как', 'jpg']) {
          expect(at(path, word), path, reason: '$path at $word');
        }
      }
    });

    test('opens in a command, in its output and in a sentence', () {
      const path = '/Users/owner/Downloads/$picture';
      for (final line in [
        'open -R "$path"',
        '-rw-r--r--@ 1 owner  staff  545808 Dec 23 13:56 $path',
        'картинка лежит в $path, её можно отправлять',
        'картинка (в $path) готова',
        '$path: 1440x2304',
        'из docs/b.md и deck/a.md вышла $path.',
      ]) {
        for (final word in ['Downloads', 'обновить']) {
          final found = at(line, word);
          expect(found, startsWith(path), reason: line);
          expect(
            links.target(found!, folder: '/work'),
            Uri.file(path),
            reason: line,
          );
        }
      }
    });

    test('opens from the folder of the conversation, at its line too', () {
      const name = 'deck/Нужны ли, если есть ИИ.html';

      expect(at('см. $name:12 и дальше', 'если'), '$name:12');
      expect(at('см. deck/Что? Где.md', 'Где'), 'deck/Что? Где.md');
    });

    test('a folder with spaces, and a place with a slash in it', () {
      expect(
        at('в /work/Мои колоды/первая.html лежит', 'первая'),
        '/work/Мои колоды/первая.html',
      );
      expect(
        at('см. deck/Нужны ли, если есть ИИ.html?p=a/b тут', 'если'),
        'deck/Нужны ли, если есть ИИ.html?p=a/b',
      );
    });

    // The review of 2026-12-23: the place cut off a link took what followed
    // it for its own.
    test('a link after another with no space is itself', () {
      expect(at('deck/a.md#L12,docs/b.md', 'b.md'), 'docs/b.md');
      expect(
        at('deck/a.md#L12,https://example.com/', 'example'),
        'https://example.com/',
      );
    });

    test('its line and its place come with it, no mark after them', () {
      expect(at('docs/a b.md#L12: ошибка', 'b.md'), 'docs/a b.md#L12');
      expect(at('docs/a b.md#L12: ошибка', 'L12'), 'docs/a b.md#L12');
      expect(at('docs/a b.md:12:5: ошибка', 'b.md'), 'docs/a b.md:12:5');
      expect(at('docs/a b.md:12:import', 'b.md'), 'docs/a b.md:12');
      expect(at('docs/a b.md, docs/b.md', 'a b'), 'docs/a b.md');
    });

    test('a folder with a space before the first slash', () {
      for (final word in ['My', 'Files', 'Report']) {
        expect(
          at('см. My Files/Report.jpg', word),
          'My Files/Report.jpg',
          reason: word,
        );
      }
    });

    test('after a key and its mark', () {
      const path = '/Users/owner/Downloads/$picture';
      expect(at('output=$path', 'перевод'), path);
      expect(at('output:$path', 'перевод'), path);
      expect(at('of=docs/a b.md', 'b.md'), 'docs/a b.md');
    });

    test('a name that ends in a bracket is not the shorter one', () {
      const name = 'docs/Book Copy (1)';
      expect(at('см. $name', 'Book'), name);
      expect(at('см. $name', '1)'), name);
      expect(at('(см. docs/Book Copy)', 'Book'), 'docs/Book Copy');
    });

    // The second round of the review of 2026-12-23.
    test('a path with %20 and brackets opens', () {
      const name = 'docs/Book%20Copy%20(1)';
      expect(at(name, 'Copy'), name);
      expect(
        links.target(name, folder: '/work'),
        Uri.file('/work/docs/Book Copy (1)'),
      );
    });

    test("an address keeps the path in it", () {
      const address = 'https://example.org/?file=docs/Book(1).md';
      expect(at(address, 'Book'), address);
      expect(at('file=docs/Book(1).md', 'Book'), 'docs/Book(1).md');
    });

    test("a page's parameters come whole", () {
      const page = 'deck/Нужны ли, если есть ИИ.html';
      for (final place in ['?tags=a,b', '?q=Wow!', '?t=10:30']) {
        expect(at('$page$place', 'если'), '$page$place');
        expect(at('$page$place и', 'если'), '$page$place');
      }
      expect(at('$page?tags=a,b', 'b'), '$page?tags=a,b');
      expect(at('$page?t=1,docs/b.md', 'если'), '$page?t=1');
      expect(at('$page?t=1, там', 'если'), '$page?t=1');
    });

    test('the line opens it after a bracket, and before a colon', () {
      for (final place in [':12', '#L12']) {
        const name = 'docs/Book Copy (1)';
        expect(at('$name$place', '12'), '$name$place');
      }
      expect(at('docs/a b.md#L12:import', 'b.md'), 'docs/a b.md#L12');
    });

    test('a folder of the longest name there is', () {
      final path = '${'x' * 255}/a b.md';
      final long = ConsoleLinks(
        opener: _Opener([]),
        home: '/Users/owner',
        hostNames: const {},
        note: (_) {},
        exists: {'/work/${'x' * 255}', '/work/$path'}.contains,
      );
      expect(lineLinkAt(long, path, path.length - 1, folder: '/work'), path);
    });

    // Seven seconds on the owner's disk before the search had its bounds.
    test('a long line full of paths asks the disk little', () {
      var asked = 0;
      final counted = ConsoleLinks(
        opener: _Opener([]),
        home: '/Users/owner',
        hostNames: const {},
        note: (_) {},
        exists: (path) {
          asked++;
          return const {
            '/work/docs',
            '/work/lib',
            '/work/lib/main.dart',
            '/Users/owner',
          }.contains(path);
        },
      );
      for (final words in [
        'смотри docs/a и lib/b, ~/x или нет',
        'lib/main.dart#L12,',
      ]) {
        final line = List.filled(120, words).join(' ');
        asked = 0;
        expect(
          spacedPathAt(counted, line, line.length ~/ 2, folder: '/work'),
          isNull,
        );
        expect(asked, lessThan(1000), reason: words);
      }
    });

    test('the words after a path are not its own', () {
      for (final (line, word) in [
        ('~/Downloads и ещё', 'ещё'),
        ('видел deck/a.md? да, видел', 'да'),
        ('cat deck/a.md # всё целиком', 'целиком'),
        ('docs/a b.md#L12 готово', 'готово'),
        ('docs/a b.md#L12\u00a0готово', 'готово'),
        ('deck/a.md#L12\u00a0готово', 'готово'),
        ('│deck/a.md#L12│готово│', 'готово'),
        ('да / нет', 'нет'),
        ('https://a.b/c и ещё', 'ещё'),
      ]) {
        expect(
          spacedPathAt(links, line, line.indexOf(word), folder: '/work'),
          isNull,
          reason: line,
        );
        // What the pattern gives is for the no: it names nothing.
        final found = at(line, word);
        expect(
          found == null ? null : links.target(found, folder: '/work'),
          isNull,
          reason: line,
        );
      }
      expect(at('deck/a.md docs/b.md', 'docs'), 'docs/b.md');
    });
  });

  test('«Open in Tab» gives a tab the file, and the no when none takes it', () {
    var beeps = 0;
    final tabs = <String>[];
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      beep: () => beeps++,
    );
    links.openInTab('/Users/owner/a.md');
    expect(beeps, 1, reason: 'no window yet');
    links.tab = (path, {line, at, from}) {
      tabs.add(path);
      return true;
    };
    links.openInTab('/Users/owner/a.md');
    expect(tabs, ['/Users/owner/a.md']);
    expect(beeps, 1);
  });

  test('a path is there when anything at all is at it', () {
    final room = Directory.systemTemp.createTempSync('saqlume-path-exists');
    addTearDown(() => room.deleteSync(recursive: true));
    final file = File('${room.path}/file')..createSync();
    Link('${room.path}/link').createSync(file.path);
    Link('${room.path}/dangling').createSync('${room.path}/gone');

    expect(pathExists(file.path), isTrue);
    expect(pathExists(room.path), isTrue);
    expect(pathExists('${room.path}/link'), isTrue);
    expect(pathExists('${room.path}/dangling'), isFalse);
    expect(pathExists('${room.path}/gone'), isFalse);
  });

  test("this Mac's names are its host name and the part before the dot", () {
    final own = Platform.localHostname.toLowerCase();

    expect(thisMacNames(), contains(own));
    expect(thisMacNames(), contains(own.split('.').first));
    expect(thisMacNames().every((name) => name == name.toLowerCase()), isTrue);
  });

  group('a path in plain text', () {
    /// SwiftTerm's own way to ask: the expected text's first occurrence, hit
    /// one character in.
    void expectLink(String input, String expected) {
      final start = input.indexOf(expected);
      expect(start, isNot(-1), reason: 'expected text in $input');
      final hit = start + (expected.length > 1 ? 1 : 0);
      expect(implicitLinkAt(input, hit)?.text, expected, reason: input);
    }

    test('Ghostty-style implicit positive cases', () {
      const cases = [
        ('hello https://example.com world', 'https://example.com'),
        ('https://example.com/foo(bar) more', 'https://example.com/foo(bar)'),
        (
          'https://example.com/foo(bar)baz more',
          'https://example.com/foo(bar)baz',
        ),
        ('Link inside (https://example.com) parens', 'https://example.com'),
        ('Link period https://example.com. More text.', 'https://example.com'),
        (
          'Link trailing comma https://example.com, more text.',
          'https://example.com',
        ),
        (
          'Link in double quotes "https://example.com" and more',
          'https://example.com',
        ),
        (
          "Link in single quotes 'https://example.com' and more",
          'https://example.com',
        ),
        (
          'some file with https://google.com https://duckduckgo.com links.',
          'https://google.com',
        ),
        (
          'and links in it. links https://yahoo.com mailto:test@example.com ssh://1.2.3.4',
          'https://yahoo.com',
        ),
        (
          'also match http://example.com non-secure links',
          'http://example.com',
        ),
        ('match tel://+12123456789 phone numbers', 'tel://+12123456789'),
        ('match tel:+18005551234 tel links', 'tel:+18005551234'),
        (
          'match with query url https://example.com?query=1&other=2 and more text.',
          'https://example.com?query=1&other=2',
        ),
        (
          'url with dashes [mode 2027](https://github.com/contour-terminal/terminal-unicode-core) for better unicode support',
          'https://github.com/contour-terminal/terminal-unicode-core',
        ),
        ('dot.http://example.com', 'http://example.com'),
        (
          'weird characters https://example.com/~user/?query=1&other=2#hash and more',
          'https://example.com/~user/?query=1&other=2#hash',
        ),
        (
          'square brackets https://example.com/[foo] and more',
          'https://example.com/[foo]',
        ),
        (
          '[13]:TooManyStatements: TempFile#assign_temp_file_to_entity has approx 7 statements [https://example.com/docs/Too-Many-Statements.md]',
          'https://example.com/docs/Too-Many-Statements.md',
        ),
        ('match ftp://example.com ftp links', 'ftp://example.com'),
        ('match file://example.com file links', 'file://example.com'),
        ('match ssh://example.com ssh links', 'ssh://example.com'),
        ('match git://example.com git links', 'git://example.com'),
        ('/tmp/test.txt http://www.google.com', '/tmp/test.txt'),
        (
          'match news:comp.infosystems.www.servers.unix news links',
          'news:comp.infosystems.www.servers.unix',
        ),
        (
          'Serving HTTP on :: port 8000 (http://[::]:8000/)',
          'http://[::]:8000/',
        ),
        (
          'IPv6 address https://[2001:db8::1]:8080/path',
          'https://[2001:db8::1]:8080/path',
        ),
        (
          'IPv6 address https://[2001:db8::1]:8080(foo)',
          'https://[2001:db8::1]:8080',
        ),
        ('../example.py', '../example.py'),
        ('../example.py ', '../example.py '),
        ('first time ../example.py contributor ', '../example.py'),
        ('src/config/url.zig', 'src/config/url.zig'),
        ('app/folder/file.rb:1', 'app/folder/file.rb:1'),
        ('lib/ghostty/terminal.zig:42:10', 'lib/ghostty/terminal.zig:42:10'),
        ('~/foo/bar.txt', '~/foo/bar.txt'),
        (r'$HOME/src/config/url.zig', r'$HOME/src/config/url.zig'),
        (r'foo/$BAR/baz', r'foo/$BAR/baz'),
        (r'.foo/bar/$VAR', r'.foo/bar/$VAR'),
        ('.config/ghostty/config', '.config/ghostty/config'),
        (
          'loaded from .local/share/ghostty/state.db now',
          '.local/share/ghostty/state.db',
        ),
        (
          '  - shared/src/foo/SomeItem.m:12, shared/src/',
          'shared/src/foo/SomeItem.m:12',
        ),
        ('foo.local/share', 'foo.local/share'),
        ('2024/report.txt', '2024/report.txt'),
        ('./spaces-end.   ', './spaces-end.   '),
        ('./space middle', './space middle'),
      ];

      for (final (input, expected) in cases) {
        expectLink(input, expected);
      }
    });

    test('scheme URL with long trailing punctuation', () {
      const url = 'https://example.com/a/b/c';

      expectLink(url + '.' * 20, url);
    });

    test('Ghostty-style implicit no-match cases', () {
      for (final input in [
        'example.com',
        'www.example.com',
        'input/output',
        'foo/bar',
        r'$10/bar',
        r'$10/$20',
        r'$10/bar.txt',
        'foo/bar,baz.txt',
        r'foo$BAR/baz.txt',
        'foo~/bar.txt',
        '// foo bar',
        '//foo',
      ]) {
        for (var index = 0; index < max<int>(1, input.length); index++) {
          expect(
            implicitLinkAt(input, index),
            isNull,
            reason: '$input @$index',
          );
        }
      }
    });

    /// ICU's `\w` has every script's letters, and Dart's has only ASCII: the
    /// owner's notes are in Russian.
    test('a path in Cyrillic is one link', () {
      expectLink('см. docs/заметки/план.md и дальше', 'docs/заметки/план.md');
      expectLink('открыт ~/Документы/отчёт.txt', '~/Документы/отчёт.txt');
    });

    /// The project's records were named `2026-10-17[2]-….md` till
    /// 2026-10-30, and one did not open — the owner on 2026-10-17. A number
    /// in brackets inside a name is the name's; brackets at its edges are
    /// the text's.
    test('a number in brackets inside a name is part of it', () {
      const name = 'docs/records/2026-10-17[2]-one-window-step-2-report.md';
      const line = 'отчёт `$name` готов';

      expect(implicitLinkAt(line, line.indexOf('docs'))?.text, name);
      expect(implicitLinkAt(line, line.indexOf('[2]') + 1)?.text, name);
      expect(implicitLinkAt(line, line.indexOf('report'))?.text, name);
      expectLink(
        '/Users/me/notes/2026-10-16[1]-plan.md:12',
        '/Users/me/notes/2026-10-16[1]-plan.md:12',
      );
      expectLink('see notes/plan.md[1] below', 'notes/plan.md');
      expectLink('[docs/plan.md](docs/plan.md)', 'docs/plan.md');
      expect(
        consoleLinkTarget(
          name,
          folder: '/p',
          home: '/Users/me',
          hostNames: const {},
          exists: (path) => path == '/p/$name',
        ),
        Uri.file('/p/$name'),
      );
    });

    test('the link says where it starts and ends in the line', () {
      const line = 'see lib/main.dart:12 now';

      expect(implicitLinkAt(line, 4), (
        start: 4,
        end: 20,
        text: 'lib/main.dart:12',
      ));
      expect(implicitLinkAt(line, 19)?.text, 'lib/main.dart:12');
      expect(implicitLinkAt(line, 20), isNull, reason: 'the space after it');
      expect(implicitLinkAt(line, 2), isNull, reason: 'the word before it');
    });

    test('a link is cut at its spaces past the click, longest first', () {
      expect(spaceCutsAt('~/development/my here now', 3), [
        '~/development/my here now',
        '~/development/my here',
        '~/development/my',
      ]);
      expect(spaceCutsAt('~/development/my here now', 18), [
        '~/development/my here now',
        '~/development/my here',
      ], reason: 'the click on «here» stays in what is kept');
      expect(spaceCutsAt('~/a/b  ', 1), ['~/a/b  ', '~/a/b']);
    });

    test('a word with a slash is found where the pattern finds none', () {
      const line = 'see docs/ and lib/console, (scripts/x) and/or `tool/`';

      expect(implicitLinkAt(line, 5), isNull);
      expect(slashWordAt(line, 5), 'docs/');
      expect(slashWordAt(line, line.indexOf('console')), 'lib/console');
      expect(slashWordAt(line, line.indexOf('scripts')), 'scripts/x');
      expect(slashWordAt(line, line.indexOf('tool')), 'tool/');
      expect(slashWordAt(line, line.indexOf('and/')), 'and/or');
      expect(slashWordAt(line, 1), isNull, reason: 'no slash in «see»');
      expect(slashWordAt(line, 3), isNull, reason: 'a space');
    });
  });

  /// Codex wraps its text itself, after a hyphen, and the owner's preview
  /// opened from neither half (2026-11-05).
  group('a name its program broke over its lines', () {
    const head = '• Собрал пробу (.git/wip/2026-11-05-human-motion-';
    const tail = '  preview.html) с замедлением';
    const whole = '.git/wip/2026-11-05-human-motion-preview.html';

    test('a click on either half is the whole name', () {
      final lines = [head, tail];

      expect(hardWrappedLinksAt(lines, 0, head.indexOf('.git')), [whole]);
      expect(hardWrappedLinksAt(lines, 0, head.length - 1), [whole]);
      expect(hardWrappedLinksAt(lines, 1, tail.indexOf('preview')), [whole]);
      expect(hardWrappedLinksAt(lines, 1, tail.indexOf(')') - 1), [whole]);
    });

    test('the indent of a list item is let go, and three lines join', () {
      final lines = [
        '  - отчёт docs/records/2026-11-05-console-',
        '    link-hard-wrap-',
        '    report.md готов',
      ];
      const name = 'docs/records/2026-11-05-console-link-hard-wrap-report.md';

      for (final (row, at) in [(0, 15), (1, 6), (2, 5)]) {
        expect(hardWrappedLinksAt(lines, row, at).first, name, reason: '$row');
      }
    });

    test('lines further than its reach are not joined', () {
      final lines = ['./b-', 'c-', 'd-', 'e.md'];

      expect(hardWrappedLinksAt(lines, 0, 2, reach: 2).first, './b-c-d-');
      expect(hardWrappedLinksAt(lines, 0, 2, reach: 3).first, './b-c-d-e.md');
    });

    test('a blank line ends the search', () {
      expect(hardWrappedLinksAt([head, '   ', tail], 0, 20), isEmpty);
      expect(hardWrappedLinksAt([head, '', tail], 2, 4), isEmpty);
    });

    test('no name is joined after a slash', () {
      expect(hardWrappedLinksAt(['docs/', '  handoff.md'], 0, 1), isEmpty);
      expect(hardWrappedLinksAt(['docs/', '  handoff.md'], 1, 3), isEmpty);
    });

    test('a click off the name, or on the spaces of a break, is on none', () {
      final lines = [head, tail];

      expect(hardWrappedLinksAt(lines, 0, head.indexOf('пробу')), isEmpty);
      expect(hardWrappedLinksAt(lines, 1, 0), isEmpty);
      expect(
        hardWrappedLinksAt(lines, 1, tail.indexOf('замедлением')),
        isEmpty,
      );
      expect(hardWrappedLinksAt(['   ', tail], 0, 1), isEmpty);
    });
  });

  /// The window's own view of a markdown file: «я хочу, чтобы saqlume сам мог
  /// открывать md без сторонних инструментов. только чтение» (the owner,
  /// 2026-11-10).
  group('a markdown file', () {
    late Directory room;
    late String folder;
    late List<Uri> opened;
    late List<String> tabbed;
    late ConsoleLinks links;

    setUp(() {
      room = Directory.systemTemp.createTempSync('saqlume-console-markdown');
      addTearDown(() => room.deleteSync(recursive: true));
      folder = '${room.path}/app';
      File('$folder/docs/a.md').createSync(recursive: true);
      File('$folder/lib/main.dart').createSync(recursive: true);
      opened = [];
      tabbed = [];
      links = ConsoleLinks(
        opener: _Opener(opened),
        home: room.path,
        hostNames: const {},
        note: (_) {},
        beep: () {},
      )..editor = _Editor();
    });

    test('goes to the tab when the window takes it', () async {
      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        return true;
      };
      final lines = <int?>[];
      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        lines.add(line);
        return true;
      };
      final kind = await links.open('docs/a.md:3', folder: folder);
      expect(kind, ConsoleLinkKind.file);
      expect(tabbed, ['$folder/docs/a.md']);
      await links.open('docs/a.md', folder: folder);
      await links.open('docs/a.md#L12', folder: folder);
      expect(lines, [3, null, 12], reason: 'at the line the link names');
      expect((links.editor! as _Editor).edited, isEmpty);
      expect(opened, isEmpty);
    });

    test('goes the old way when no tab takes it', () async {
      await links.open('docs/a.md', folder: folder);
      links.tab = (path, {line, at, from}) => false;
      await links.open('docs/a.md', folder: folder);
      expect((links.editor! as _Editor).edited, [
        ('$folder/docs/a.md', null, null),
        ('$folder/docs/a.md', null, null),
      ]);
    });

    test('a folder named x.md is a folder', () async {
      Directory('$folder/notes.md').createSync();
      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        return true;
      };
      await links.open('notes.md', folder: folder);
      expect(tabbed, isEmpty);
      expect(opened, [Uri.file('$folder/notes.md')]);
    });

    test('another file is not asked of the tabs', () async {
      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        return true;
      };
      File('$folder/lib/table.csv').createSync();
      await links.open('lib/table.csv', folder: folder);
      expect(tabbed, isEmpty);
      expect((links.editor! as _Editor).edited, [
        ('$folder/lib/table.csv', null, null),
      ]);
    });

    test('a picture goes to the tab, another kind the old way', () async {
      File('$folder/shot.png').createSync();
      File('$folder/shot.heic').createSync();
      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        return true;
      };
      await links.open('shot.png', folder: folder);
      await links.open('shot.heic', folder: folder);
      expect(tabbed, ['$folder/shot.png']);
      expect((links.editor! as _Editor).edited, [
        ('$folder/shot.heic', null, null),
      ]);
      expect(links.fileAt('shot.png', folder: folder)?.tab, isTrue);
    });

    // The owner on 2026-11-21: «можем текстовые файлы (txt) тоже
    // открывать у себя?», and of the kinds, «txt и log».
    test('a plain text file goes to the tab, not the editor', () async {
      File('$folder/notes.txt').createSync();
      File('$folder/run.log').createSync();
      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        return true;
      };
      await links.open('notes.txt', folder: folder);
      await links.open('run.log', folder: folder);
      expect(tabbed, ['$folder/notes.txt', '$folder/run.log']);
      expect((links.editor! as _Editor).edited, isEmpty);
      expect(links.fileAt('notes.txt', folder: folder)?.tab, isTrue);
    });

    // The owner on 2026-11-22, of a code file's Command-click: «1 по
    // умолчанию у нас».
    test('a code file goes to the tab, not the editor', () async {
      File('$folder/main.dart').createSync();
      File('$folder/Dockerfile').createSync();
      links.tab = (path, {line, at, from}) {
        tabbed.add('$path:$line');
        return true;
      };
      await links.open('main.dart:12', folder: folder);
      await links.open('Dockerfile', folder: folder);
      expect(tabbed, ['$folder/main.dart:12', '$folder/Dockerfile:null']);
      expect((links.editor! as _Editor).edited, isEmpty);
      expect(links.fileAt('main.dart', folder: folder)?.tab, isTrue);
      expect(consoleLinkIsPlain('/x/a.dart'), isTrue);
      expect(consoleLinkIsCode('/x/a.txt'), isFalse);
      expect(consoleLinkIsCode('/x/a.html'), isFalse);
      expect(consoleLinkInTab('/x/a.plist'), isFalse);
    });

    test('a plain text file is told by its name, in any case', () {
      for (final name in [
        'a.txt',
        'B.TXT',
        'c.log',
        'D.Log',
        'saqlume.log.1',
        'saqlume.log.12',
      ]) {
        expect(consoleLinkIsText('/x/$name'), isTrue, reason: name);
        expect(consoleLinkInTab('/x/$name'), isTrue, reason: name);
      }
      expect(consoleLinkIsText('/x/a.text'), isFalse);
      expect(consoleLinkIsText('/x/.txt'), isFalse);
      expect(consoleLinkIsText('/x.txt/y'), isFalse);
      expect(consoleLinkIsText('/x/a.md'), isFalse);
      expect(consoleLinkIsText('/x/a.1'), isFalse);
      expect(consoleLinkIsText('/x/.log.1'), isFalse);
      expect(consoleLinkIsText('/x/a.log.1x'), isFalse);
      expect(consoleLinkInTab('/x/a.csv'), isFalse);
    });

    test('a picture is told by its name, in any case', () {
      for (final name in ['a.png', 'B.JPG', 'c.jpeg', 'd.gif', 'e.webp']) {
        expect(consoleLinkIsImage('/x/$name'), isTrue, reason: name);
        expect(consoleLinkInTab('/x/$name'), isTrue, reason: name);
      }
      expect(consoleLinkIsImage('/x/f.bmp'), isTrue);
      expect(consoleLinkIsImage('/x/g.heic'), isFalse);
      expect(consoleLinkIsImage('/x/h.svg'), isFalse);
      expect(consoleLinkIsImage('/x/.png'), isFalse);
      expect(consoleLinkIsImage('/x.png/y'), isFalse);
      expect(consoleLinkInTab('/x/a.md'), isTrue);
      expect(consoleLinkInTab('/x/a.csv'), isFalse);
    });

    test('is told by its name, in any case', () {
      expect(consoleLinkIsMarkdown('/a/B.MD'), isTrue);
      expect(consoleLinkIsMarkdown('/a/b.markdown'), isTrue);
      expect(consoleLinkIsMarkdown('/a/b.mdx'), isFalse);
      expect(consoleLinkIsMarkdown('/a.md/b'), isFalse);
    });

    test('editFile goes to the code editor, else the system', () async {
      await links.editFile('$folder/docs/a.md');
      expect((links.editor! as _Editor).edited, [
        ('$folder/docs/a.md', null, null),
      ]);
      expect(opened, isEmpty);
      links.editor = _Editor(text: false);
      await links.editFile('$folder/docs/a.md');
      expect(opened, [Uri.file('$folder/docs/a.md')]);
    });

    /// The workflow's files are looked at in a tab, not the code editor:
    /// «почему открываем файлы настроек во внешнем редакторе, если можем
    /// открывать для просмотра у себя?» (the owner, 2026-12-03, task 77).
    test('viewFile goes to a tab when the window takes it, else to the '
        'system, never the code editor', () async {
      final a = '$folder/docs/a.md';
      expect(await links.viewFile(a), isFalse, reason: 'no window yet');
      expect(opened, [Uri.file(a)]);

      links.tab = (path, {line, at, from}) {
        tabbed.add(path);
        return true;
      };
      expect(await links.viewFile(a), isTrue);
      expect(tabbed, [a]);

      // What no tab shows goes to the system as before.
      final csv = File('$folder/data.csv')..createSync();
      expect(await links.viewFile(csv.path), isFalse);
      // Nor is a file gone given to a tab.
      expect(await links.viewFile('$folder/gone.md'), isFalse);
      expect(tabbed, [a]);
      expect(opened, [Uri.file(a), Uri.file(csv.path)]);
      expect((links.editor! as _Editor).edited, isEmpty);
    });

    test('lineLinkAt finds a path in a line', () {
      const line = 'см. docs/a.md, там';
      expect(
        lineLinkAt(links, line, line.indexOf('a.md'), folder: folder),
        'docs/a.md',
      );
      expect(lineLinkAt(links, line, 1, folder: folder), isNull);
    });
  });

  // The owner on 2026-11-22: «добавь ещё копирование относительного пути»,
  // and «относительно папки проекта, а не относительно worktree».
  test("a relative path is read from the project's folder", () {
    const main = '/Users/owner/work';
    const worktree = '$main/.claude/worktrees/w';
    const away = '/Users/owner/elsewhere/w';
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/Users/owner',
      hostNames: const {},
      note: (_) {},
      exists: const {'$main/.git', '$worktree/.git', '$away/.git'}.contains,
      read: (path) => switch (path) {
        '$worktree/.git' => 'gitdir: $main/.git/worktrees/w\n',
        '$away/.git' => 'gitdir: $main/.git/worktrees/away\n',
        _ => null,
      },
    );
    expect(links.relativePath('$main/docs/a.md'), 'docs/a.md');
    expect(
      links.relativePath('$worktree/docs/a.md'),
      '.claude/worktrees/w/docs/a.md',
    );
    // A worktree outside the project's folder: from its own root.
    expect(links.relativePath('$away/docs/a.md'), 'docs/a.md');
    expect(links.relativePath(main), isNull, reason: 'the root itself');
    expect(links.relativePath('/Users/owner/notes/a.md'), isNull);
  });

  test('the home folder is written ~', () {
    const home = '/Users/owner';
    expect(homeAsTilde('$home/work/a.md', home), '~/work/a.md');
    expect(homeAsTilde(home, home), '~');
    expect(homeAsTilde('/Users/owner2/a.md', home), '/Users/owner2/a.md');
    expect(homeAsTilde('/tmp/a.md', home), '/tmp/a.md');
  });

  // The owner on 2026-11-30, of `linkedin.txt` written under
  // `channel/posts/2026-12-01-verify-3/` with four more in the project:
  // «пусть меню ставит первым файл из папки, упомянутой в ответе выше».
  group('the files found, by a folder named above', () {
    const home = '/Users/owner';
    const root = '$home/pk';
    ConsoleFile file(String path) =>
        (path: '$root/$path', folder: false, tab: true, place: null);
    final found = [
      file('channel/posts/2026-11-18-start/linkedin.txt'),
      file('channel/posts/2026-11-22-meetup/linkedin.txt'),
      file('channel/posts/2026-12-01-verify-3/linkedin.txt'),
    ];
    List<String> order(String above) => [
      for (final f in consoleFilesNamedAbove(found, above, home: home))
        f.path.substring(root.length + 1).split('/')[2],
    ];

    test('the folder written over the names comes first', () {
      expect(
        order(
          'Всё лежит в `channel/posts/2026-12-01-verify-3/`:\n'
          '- `',
        ),
        ['2026-12-01-verify-3', '2026-11-18-start', '2026-11-22-meetup'],
      );
    });

    test('from any folder over it, from home, or whole', () {
      for (final named in [
        'posts/2026-11-22-meetup/',
        '~/pk/channel/posts/2026-11-22-meetup',
        '$root/channel/posts/2026-11-22-meetup/.',
        '(channel/posts/2026-11-22-meetup)',
      ]) {
        expect(order('see $named and '), [
          '2026-11-22-meetup',
          '2026-11-18-start',
          '2026-12-01-verify-3',
        ], reason: named);
      }
    });

    test("a file named there names its folder; a folder's slash, itself", () {
      expect(order('`posts/2026-11-22-meetup/linkedin.png`, and '), [
        '2026-11-22-meetup',
        '2026-11-18-start',
        '2026-12-01-verify-3',
      ]);
      // A folder written with its slash names no folder over it: `x/` in a
      // post is not the post's folder.
      expect(order('in `channel/posts/2026-11-22-meetup/x/`:'), [
        '2026-11-18-start',
        '2026-11-22-meetup',
        '2026-12-01-verify-3',
      ]);
    });

    test('the folder named last, nearest the name, comes first', () {
      expect(
        order(
          'first `channel/posts/2026-11-18-start/`, '
          'then `channel/posts/2026-12-01-verify-3/`:',
        ),
        ['2026-12-01-verify-3', '2026-11-18-start', '2026-11-22-meetup'],
      );
    });

    test('nothing named keeps the order as found', () {
      expect(
        identical(consoleFilesNamedAbove(found, '', home: home), found),
        isTrue,
      );
      expect(
        identical(
          consoleFilesNamedAbove(found, 'see `docs/plan.md` and /', home: home),
          found,
        ),
        isTrue,
      );
    });
  });

  // `open -R`, run by the window, answered 0 and left the Finder behind it:
  // the owner, 2026-12-13, «меню есть, жму «Показать в Finder» — ничего».
  // The host's Finder brings it to the front.
  test("the system's opener selects a file by the host's Finder", () async {
    final asked = <String>[];
    var answer = true;
    final opener = SystemLinkOpener(
      finder: (path) async {
        asked.add(path);
        return answer;
      },
    );

    expect(await opener.select('/p/docs/diagram.html'), isTrue);
    answer = false;
    expect(await opener.select('/p/docs/gone.html'), isFalse);
    expect(asked, ['/p/docs/diagram.html', '/p/docs/gone.html']);
  });
}

final class _Opener implements LinkOpener {
  _Opener(this.opened, {this.opens = true, List<String>? selected})
    : selected = selected ?? [];

  final List<Uri> opened;

  /// The files asked to be selected in the Finder, in order.
  final List<String> selected;

  /// What `/usr/bin/open` answers: false for a file no program takes, or an
  /// `open` that is not there.
  final bool opens;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return opens;
  }

  @override
  Future<bool> select(String path) async {
    selected.add(path);
    return opens;
  }
}

/// The window's code editor, as a case has it.
final class _Editor implements ConsoleFileEditor {
  _Editor({this.text = true, this.answer});

  /// Whether the Mac has an editor and the file is text.
  final bool text;
  final bool? answer;
  final edited = <(String, int?, int?)>[];
  final asked = <String>[];

  @override
  Future<bool> takes(String path) async => text;

  @override
  Future<void> edit(String path, {int? line, int? column}) async =>
      edited.add((path, line, column));

  @override
  Future<bool?> askOutside(String path) async {
    asked.add(path);
    return answer;
  }
}
