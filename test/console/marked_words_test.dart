import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart'
    show consoleTextStyle, consoleTheme;
import 'package:saqlume/console/marked_words.dart';
import 'package:saqlume/console/session_words.dart' show HeldTasks;
import 'package:saqlume/console/words_selection.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show MdPaint;
import 'package:saqlume/markdown/md_grid_view.dart' show MdTaskFolder;

/// A message read as markdown on a line of its own, as the Conversation's
/// header draws an entry gone up (`ConversationPins`): its marks and inks,
/// and what its links and paths open. The session's summary drew it till
/// task 614.
void main() {
  late Directory root;
  late String project;
  late List<Uri> opened;
  late ConsoleLinks links;

  setUp(() {
    opened = [];
    root = Directory.systemTemp.createTempSync('marked_words_test');
    project = '${root.resolveSymbolicLinksSync()}/saqlume';
    Directory(project).createSync();
    links = ConsoleLinks(
      opener: _Opener(opened),
      home: root.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  /// [words] of a session in [project], [width] wide.
  Future<void> say(
    WidgetTester tester,
    String words, {
    HeldTasks? held,
    double width = 700,
  }) async {
    final text = markedWords(unpasted(words), markedWide);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(brightness: Brightness.dark),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: ChosenWords(
                selection: null,
                said: words,
                child: MarkedLinks(
                  text: text,
                  links: links,
                  folder: project,
                  held: held,
                  builder: (pointed) => Text.rich(
                    markedSpan(
                      text,
                      consoleTextStyle.toTextStyle(),
                      MdPaint(Brightness.dark, claudeLinks: true),
                      pointed: pointed,
                    ),
                    key: const ValueKey('marked'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// The span drawn.
  InlineSpan marked(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('marked'))).textSpan!;

  TextSpan span(WidgetTester tester, String words) {
    TextSpan? found;
    marked(tester).visitChildren((child) {
      if (child is TextSpan && child.text?.contains(words) == true) {
        found = child;
      }
      return found == null;
    });
    expect(found, isNotNull, reason: words);
    return found!;
  }

  /// «прогоняй тексты сводки через markdown как в файлах» (the owner,
  /// 2026-11-11): the marks gone, what they mark in the file view's ink.
  testWidgets('the words are read as markdown, as a file is read', (
    tester,
  ) async {
    await say(tester, 'fixing **the** `field` *now*');
    expect(marked(tester).toPlainText(), 'fixing the field now');
    expect(span(tester, 'the').style?.fontWeight, consoleTextStyle.boldWeight);
    expect(
      span(tester, 'field').style?.color,
      MdPaint(Brightness.dark).code.color,
    );
    expect(span(tester, 'now').style?.fontStyle, FontStyle.italic);

    await say(tester, '# The field\n\n- reads **marks**');
    expect(marked(tester).toPlainText(), contains('The field'));
    expect(marked(tester).toPlainText(), contains('reads marks'));
    expect(marked(tester).toPlainText(), isNot(matches('[#*]')));
  });

  // It was all in code's one colour: the owner's task 28, 2026-12-15.
  testWidgets("code has its tones' colours", (tester) async {
    await say(tester, "why?\n```dart\nfinal x = f('a');\n```");
    final console = consoleTheme(Brightness.dark);
    expect(span(tester, 'final').style?.color, console.brightBlue);
    expect(span(tester, "'a'").style?.color, console.red);
    expect(span(tester, 'x =').style?.color, console.foreground);
  });

  /// «почему я вижу в промпте строку <pasted_content>? что это такое?»
  /// (the owner, 2026-11-11): Claude Code hands a pasted text on between
  /// two lines of its own tags. A table stays as written: «тогда таблицы
  /// тоже не рисуй. пусть будет как в claude».
  test("a pasted table stays as written, without the paste's tags", () {
    final said = markedWords(
      unpasted(
        'проверка:\n\n<pasted_content id="25f1">\n'
        '| Вид | Кадр |\n|-----|------|\n| текст | 124 мс |\n'
        '</pasted_content id="25f1">',
      ),
      markedWide,
    );
    expect(
      onOneLine(said).text,
      'проверка: / | Вид | Кадр | / |-----|------| / | текст | 124 мс |',
    );
    // A line that only names the tag keeps it.
    expect(unpasted('the <pasted_content> tags'), 'the <pasted_content> tags');
  });

  /// «в многострочных промптах, если они сокращаются - склеивай строки
  /// предварительно в одну строку через /» (the owner, 2026-11-28).
  test('put on one line, its lines and paragraphs stand a / apart', () {
    String one(String words) => onOneLine(markedWords(words, markedWide)).text;
    expect(one('один\nдва\nтри'), 'один / два / три');
    expect(one('а\nб\n\nв'), 'а / б / в');
    expect(one('**а**\n\n---\n\nб'), 'а / б', reason: 'no rule');
  });

  /// Half a line: «исключение: в сводке везде отступы между абзацами в 0.5
  /// от высоты строки» (the owner, 2026-11-16).
  testWidgets('paragraphs stand apart by half a line', (tester) async {
    Future<double> height(String words) async {
      await say(tester, words);
      return tester.getSize(find.byKey(const ValueKey('marked'))).height;
    }

    final one = await height('один');
    final two = await height('один\nдва');
    final apart = await height('один\n\nдва');
    expect(
      apart - two,
      moreOrLessEquals((two - one) * paragraphGap, epsilon: 1),
    );
  });

  /// «в пикере в шапке беседы команда /handoff некорректно перенеслась»
  /// (the owner's task 257). The words before it grow a letter at a time,
  /// so that the `/` comes to every column of the line once.
  testWidgets('a command is never wrapped after its slash', (tester) async {
    var wrapped = 0;
    for (var letters = 0; letters < 40; letters++) {
      await say(tester, '${'к' * letters} и /handoff потом', width: 300);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const ValueKey('marked')),
          matching: find.byType(RichText),
        ),
      );
      final text = paragraph.text.toPlainText();
      final command = RegExp('/\u2060?handoff').firstMatch(text)!;
      double top(int unit) => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: unit, extentOffset: unit + 1),
          )
          .first
          .top;
      if (top(command.start) > top(0)) wrapped++;
      expect(top(command.end - 1), top(command.start), reason: '$letters');
    }
    expect(wrapped, greaterThan(0), reason: 'it wraps before it');
  });

  // «в сводке ссылки не работают» (the owner, 2026-11-13): a link in the
  // lines opens with a Command-click, as History's do. Under the
  // mouse it is underlined, as in the console, and Command puts a hand over
  // it: «как консоль».
  testWidgets('a link in a line opens with a Command-click', (tester) async {
    await say(
      tester,
      'see [the docs](https://a.b/docs) and `code`, read https://c.d/ask now',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    MouseCursor? cursor() =>
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
    TextSpan? span(String words) {
      TextSpan? found;
      marked(tester).visitChildren((child) {
        if (child is TextSpan && child.text == words) found = child;
        return found == null;
      });
      return found;
    }

    // The middle of [words] on the screen.
    Offset middleOf(String words) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const ValueKey('marked')),
          matching: find.byType(RichText),
        ),
      );
      final start = paragraph.text.toPlainText().indexOf(words);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + words.length),
      );
      return paragraph.localToGlobal(boxes.first.toRect().center);
    }

    expect(
      marked(tester).toPlainText(),
      'see the docs and code, read https://c.d/ask now',
    );
    await mouse.addPointer(location: middleOf('code'));
    await tester.pump();
    expect(
      span('the docs')?.style?.decoration,
      isNot(TextDecoration.underline),
    );
    await mouse.moveTo(middleOf('the docs'));
    await tester.pump();
    expect(
      span('the docs')?.style?.decoration,
      TextDecoration.underline,
      reason: 'under the mouse, no Command',
    );
    expect(cursor(), isNot(SystemMouseCursors.click));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(span('the docs')?.style?.decoration, TextDecoration.underline);
    expect(cursor(), SystemMouseCursors.click);

    await mouse.down(middleOf('the docs'));
    await mouse.up();
    await tester.pump();
    expect(opened, [Uri.parse('https://a.b/docs')]);

    await mouse.moveTo(middleOf('code'));
    await tester.pump();
    expect(
      span('the docs')?.style?.decoration,
      isNot(TextDecoration.underline),
    );
    expect(cursor(), isNot(SystemMouseCursors.click));

    // An address written bare.
    await mouse.moveTo(middleOf('c.d/ask'));
    await tester.pump();
    expect(
      span('https://c.d/ask')?.style?.decoration,
      TextDecoration.underline,
    );
    await mouse.down(middleOf('c.d/ask'));
    await mouse.up();
    await tester.pump();
    expect(opened.last, Uri.parse('https://c.d/ask'));

    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(
      span('https://c.d/ask')?.style?.decoration,
      TextDecoration.underline,
    );
    expect(cursor(), isNot(SystemMouseCursors.click));

    // Without Command a press opens nothing.
    await mouse.down(middleOf('the docs'));
    await mouse.up();
    await tester.pump();
    expect(opened, hasLength(2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // A path in backticks with a space before its first dot, which the
  // pattern does not take (the owner, 2026-11-24): the field shows it
  // without its backticks, and code's ink says where it begins and ends.
  testWidgets('a path with spaces in backticks opens whole from the field', (
    tester,
  ) async {
    File('$project/deck/Нужны ли ИИ.html').createSync(recursive: true);
    await say(tester, 'собрал `deck/Нужны ли ИИ.html` к докладу');
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('marked')),
        matching: find.byType(RichText),
      ),
    );
    final start = paragraph.text.toPlainText().indexOf(' ли ') + 1;
    final at = paragraph.localToGlobal(
      paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + 2),
          )
          .first
          .toRect()
          .center,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: at);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await mouse.down(at);
    await mouse.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();

    expect(opened, [Uri.file('$project/deck/Нужны ли ИИ.html')]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Task 226: a session names a file `put_file` laid in its task by its
  // name alone, as History's page reads it (task 86): from the folders of
  // the tasks it holds before its own, a path with folders from its own
  // first. In the field it was read from the session's folder alone, and
  // the task's `requirements.md` did not open.
  group("a task's file named alone", () {
    late String task;
    late String other;
    late _Folders held;

    setUp(() {
      task = '${root.resolveSymbolicLinksSync()}/tracker/226-task';
      other = '${root.resolveSymbolicLinksSync()}/tracker/86-other';
      for (final name in [
        '$task/requirements.md',
        '$task/REVIEWREADME',
        '$task/plan.md',
        '$task/review-1.md',
        '$task/docs/plan.md',
        '$other/review-1.md',
        '$project/docs/plan.md',
        '$project/notes.md',
        '$task/notes.md',
      ]) {
        File(name).createSync(recursive: true);
      }
      held = _Folders([
        (number: 226, folder: task),
        (number: 86, folder: other),
      ]);
    });

    /// The middle of [words] on the screen.
    Offset middleOf(WidgetTester tester, String words) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const ValueKey('marked')),
          matching: find.byType(RichText),
        ),
      );
      final start = paragraph.text.toPlainText().indexOf(words);
      expect(start, isNot(-1), reason: words);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + words.length),
      );
      return paragraph.localToGlobal(boxes.first.toRect().center);
    }

    Future<void> commandClick(WidgetTester tester, Offset at) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await mouse.down(at);
      await mouse.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      await mouse.removePointer();
    }

    Future<void> said(WidgetTester tester, String words) =>
        say(tester, words, held: held);

    /// The archived tasks' snapshots still coming: [folders], the held
    /// folders once they come.
    Completer<void> coming() {
      final gate = Completer<void>();
      held
        ..folders = []
        ..pending = gate.future;
      return gate;
    }

    void came(Completer<void> gate, List<MdTaskFolder> folders) {
      held
        ..folders = folders
        ..pending = null;
      gate.complete();
    }

    // The review of task 226, round 1, finding 2: a link's address, as
    // History's page reads it (the second review of task 182), waits for
    // the snapshots still coming before it is read from the session's
    // folder.
    testWidgets("a link waits for the snapshots before the session's file", (
      tester,
    ) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. [план](notes.md)');
      await commandClick(tester, middleOf(tester, 'план'));
      final early = opened.toList();
      came(gate, folders);
      await tester.pumpAndSettle();

      expect(early, isEmpty, reason: 'the archive is coming');
      expect(opened, [Uri.file('$task/notes.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a link opens the file of a snapshot that came", (
      tester,
    ) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. [план](plan.md)');
      await commandClick(tester, middleOf(tester, 'план'));
      came(gate, folders);
      await tester.pumpAndSettle();

      expect(opened, [Uri.file('$task/plan.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The same review, finding 3: words in backticks with no extension are
    // a link only once a task's folder has them, as History's page waits
    // for them (`_codeComingAt`).
    testWidgets('a name with no extension waits for the snapshots', (
      tester,
    ) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. `REVIEWREADME`');
      await commandClick(tester, middleOf(tester, 'REVIEWREADME'));
      came(gate, folders);
      await tester.pumpAndSettle();

      expect(opened, [Uri.file('$task/REVIEWREADME')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 226, round 2, finding 1: a link to a file's name
    // and its line is no scheme, and it was read from the session's folder.
    testWidgets("a link to a name and line opens the task's file there", (
      tester,
    ) async {
      File('$project/requirements.md').createSync();
      final tabs = <(String, int?)>[];
      links.tab = (path, {line, at, from}) {
        tabs.add((path, line));
        return true;
      };
      await said(tester, 'см. [план](requirements.md:12)');
      await commandClick(tester, middleOf(tester, 'план'));

      expect(tabs, [('$task/requirements.md', 12)]);
      expect(opened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a name alone opens the held task's file", (tester) async {
      await said(
        tester,
        'записал requirements.md, `REVIEWREADME` и [план](plan.md)',
      );

      await commandClick(tester, middleOf(tester, 'requirements'));
      await commandClick(tester, middleOf(tester, 'REVIEWREADME'));
      await commandClick(tester, middleOf(tester, 'план'));

      expect(opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('$task/REVIEWREADME'),
        Uri.file('$task/plan.md'),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("the task's name before the session's, a path with folders "
        "the session's", (tester) async {
      await said(tester, 'см. notes.md и docs/plan.md');

      await commandClick(tester, middleOf(tester, 'notes'));
      await commandClick(tester, middleOf(tester, 'plan'));

      expect(opened, [
        Uri.file('$task/notes.md'),
        Uri.file('$project/docs/plan.md'),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a name in no task and not in the folder opens nothing', (
      tester,
    ) async {
      await said(tester, 'нет `NOWHERE` и nowhere.md');

      await commandClick(tester, middleOf(tester, 'NOWHERE'));
      await commandClick(tester, middleOf(tester, 'nowhere'));

      expect(opened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a name two tasks have offers a menu of the tasks', (
      tester,
    ) async {
      await said(tester, 'ревью в review-1.md');

      await commandClick(tester, middleOf(tester, 'review-1'));
      expect(opened, isEmpty);
      expect(find.text('#226 review-1.md'), findsOneWidget);
      await tester.tap(find.text('#86 review-1.md'));
      await tester.pumpAndSettle();

      expect(opened, [Uri.file('$other/review-1.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // Task 310: the right button reads a name as the Command-click does,
    // and as History's page offers it (task 86, proposal 3): the task's
    // file, a task each when two have the name. It offered no file there.
    Future<void> rightClick(WidgetTester tester, Offset at) async {
      await tester.tapAt(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String item) async {
      await tester.tap(find.text(item));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    testWidgets("the right button offers the held task's file", (tester) async {
      File('$project/requirements.md').createSync();
      await said(tester, 'записал requirements.md и `REVIEWREADME` тут');

      await rightClick(tester, middleOf(tester, 'requirements'));
      // The press is the file menu's: the selection's own stood over it.
      expect(find.text('Select All'), findsNothing);
      await choose(tester, 'Open in Code Editor');
      await rightClick(tester, middleOf(tester, 'REVIEWREADME'));
      await choose(tester, 'Open in Code Editor');

      expect(opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('$task/REVIEWREADME'),
      ]);

      // Off a name, the selection's menu, as before.
      await rightClick(tester, middleOf(tester, 'тут'));
      expect(find.text('Select All'), findsOneWidget);
      expect(find.text('Open in Code Editor'), findsNothing);

      // The review of task 310, round 1, finding 2: the file's menu over
      // the selection's open, and both stood.
      await rightClick(tester, middleOf(tester, 'requirements'));
      expect(find.text('Open in Code Editor'), findsOneWidget);
      expect(find.text('Select All'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The same review, finding 1: a name the project's search finds nothing
    // for, its press taken by the file's menu, left no menu at all.
    testWidgets("a name nothing is found for, the selection's menu", (
      tester,
    ) async {
      final asked = <String>[];
      links = ConsoleLinks(
        opener: _Opener(opened),
        home: root.path,
        hostNames: const {},
        note: (_) {},
        beep: () {},
        find: (root, tail) async {
          asked.add(tail);
          return const [];
        },
      );
      await said(tester, 'удалил stale.md тут');

      await rightClick(tester, middleOf(tester, 'stale'));

      expect(asked, ['stale.md']);
      expect(find.text('Select All'), findsOneWidget);
      expect(find.text('Open in Code Editor'), findsNothing);
      await choose(tester, 'Select All');
      expect(find.text('Select All'), findsNothing, reason: 'closed');

      // A press elsewhere, or Escape, closes it.
      await rightClick(tester, middleOf(tester, 'stale'));
      expect(find.text('Copy'), findsOneWidget, reason: 'all chosen');
      await tester.tapAt(Offset.zero, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      await rightClick(tester, middleOf(tester, 'stale'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the right button on a name two tasks have offers a task '
        'each', (tester) async {
      await said(tester, 'ревью в review-1.md');

      await rightClick(tester, middleOf(tester, 'review-1'));
      final first = find.text('#226 review-1.md');
      final second = find.text('#86 review-1.md');
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(tester.getRect(first).top, lessThan(tester.getRect(second).top));
      expect(find.text('Open in Code Editor'), findsNothing);
      await tester.tap(second);
      await tester.pumpAndSettle();
      await choose(tester, 'Open in Code Editor');

      expect(opened, [Uri.file('$other/review-1.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the right button waits for the snapshots', (tester) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. `REVIEWREADME`');
      await tester.tapAt(
        middleOf(tester, 'REVIEWREADME'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Open in Code Editor'), findsNothing);
      came(gate, folders);
      await tester.pumpAndSettle();
      await choose(tester, 'Open in Code Editor');

      expect(opened, [Uri.file('$task/REVIEWREADME')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });
}

/// The folders of the tasks a session holds, and no tasks to draw.
final class _Folders extends ChangeNotifier implements HeldTasks {
  _Folders(this.folders);

  @override
  List<MdTaskFolder> folders;

  @override
  Future<void>? get foldersPending => pending;

  /// The snapshots of tasks held before still coming
  /// ([HeldTasks.foldersPending]).
  Future<void>? pending;

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) =>
      const SizedBox.shrink();

  @override
  String get said => '';
}

final class _Opener implements LinkOpener {
  _Opener(this.opened);

  final List<Uri> opened;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
}
