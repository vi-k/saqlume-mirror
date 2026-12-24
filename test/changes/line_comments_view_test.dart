import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/line_comments_book.dart';
import 'package:saqlume/changes/line_drafts.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/changes/picture_view.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/task_changes_fakes.dart';

final class _Kept implements LineDraftStore {
  Map<String, Object?>? json;

  @override
  Map<String, Object?>? read() => json;

  @override
  bool write(Map<String, Object?>? json) {
    this.json = json == null
        ? null
        : jsonDecode(jsonEncode(json)) as Map<String, Object?>;
    return true;
  }
}

void main() {
  late FakeChanges helper;
  late FakeLineComments tracker;
  late _Kept kept;
  late LineDrafts drafts;
  late TaskChangesBook book;
  late LineCommentsBook comments;
  final grid = find.byType(MdGridView);
  final plus = find.byKey(const ValueKey('comment-plus'));
  final field = find.byType(EditableText);

  setUp(() {
    helper = FakeChanges();
    tracker = FakeLineComments(helper);
    kept = _Kept();
    helper.rows['1-null'] = [
      changedFile('a.dart', old: 'a1', now: 'a2', added: 1, removed: 1),
      changedFile('b.dart', status: 'added', now: 'b1'),
      changedFile('c.bin', old: 'c1', now: 'c2'),
    ];
    helper.texts
      ..['a1'] = utf8.encode('one\ntwo\nthree\nfour\nfive\nsix\n')
      ..['a2'] = utf8.encode('one\ntwo\n3\nfour\nfive\nsix\n')
      ..['b1'] = utf8.encode('first\nsecond\n')
      ..['c1'] = [0, 1]
      ..['c2'] = [0, 2];
  });

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(1000, 600),
    VoidCallback? before,
    bool settles = true,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    drafts = LineDrafts(kept);
    book = helper.book();
    comments = tracker.book(book, drafts);
    // The last added goes first: the comments before what they read.
    addTearDown(drafts.dispose);
    addTearDown(book.dispose);
    addTearDown(comments.dispose);
    before?.call();
    await withClock(Clock.fixed(edgeTime(5)), () async {
      await tester.pumpWidget(
        MaterialApp(
          theme: dashboardLightTheme,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: TaskChangesView(
            book: book,
            comments: comments,
            links: ConsoleLinks(
              opener: const _NoOpener(),
              home: '/Users/ann',
              hostNames: const {},
              note: (_) {},
              beep: () {},
            ),
            stageName: (stage) => stage,
            onSpot: (_) {},
            side: ValueNotifier(320),
            onSide: (_) {},
            onSideEnd: () {},
            pictureView: ValueNotifier(PictureView.diff),
            onPictureView: (_) {},
          ),
        ),
      );
    });
    // A bar runs over what was known before, till the changes are.
    if (settles) return tester.pumpAndSettle().then((_) {});
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pumpAndSettle();
  }

  /// The middle of line [line] of the changes shown.
  Offset middle(WidgetTester tester, int line) {
    final render = mdGridUnder(tester, grid);
    final x = render.size.width / 2;
    for (var y = 1.0; y < render.size.height; y += 2) {
      if (render.sourceLineAt(Offset(x, y)) == line) {
        return render.localToGlobal(Offset(x, y + 4));
      }
    }
    throw StateError('line $line is not in sight');
  }

  late TestGesture mouse;
  Future<void> point(WidgetTester tester, int line) async {
    await mouse.moveTo(middle(tester, line));
    await settle(tester);
  }

  Future<void> withMouse(WidgetTester tester) async {
    mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
  }

  Future<void> write(WidgetTester tester, String words) async {
    await tester.enterText(field, words);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
  }

  testWidgets('the + beside the line under the pointer opens a field under '
      'it, Return saves, and the words stand there', (tester) async {
    await show(tester);
    await withMouse(tester);
    expect(mdGridDrawn(tester, grid), [
      'one',
      'two',
      'three',
      '3',
      'four',
      'five',
      'six',
    ]);
    expect(plus.hitTestable(), findsNothing);
    await point(tester, 3);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(field, findsOneWidget);
    expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
    expect(
      find.textContaining('line 3 · Return', findRichText: true),
      findsOneWidget,
    );

    await write(tester, 'Why a digit?');
    expect(field, findsNothing);
    expect(find.text('Why a digit?', findRichText: true), findsOneWidget);
    expect(find.text('Not sent', findRichText: true), findsOneWidget);
    final draft = drafts.ready.single;
    expect(draft.place!.now, (blob: 'a2', from: 3, to: 3));
    expect(draft.place!.from, 1);
    // Under the line, and over the next.
    final card = tester.getRect(find.byKey(ValueKey('comment-${draft.id}')));
    expect(card.top, greaterThan(middle(tester, 3).dy));
    expect(card.bottom, lessThan(middle(tester, 4).dy));
    // Its text is kept before the copy forgets it.
    expect(tracker.kept.single, ['a2']);
    expect(helper.askedRenames.last, isTrue);
  });

  testWidgets('a drag from the + takes the lines it goes over; Shift takes '
      'the lines up to another', (tester) async {
    await show(tester);
    await withMouse(tester);
    await point(tester, 4);
    await mouse.moveTo(tester.getCenter(plus));
    await tester.pump();
    await mouse.down(tester.getCenter(plus));
    await tester.pump();
    await mouse.moveTo(middle(tester, 5));
    await tester.pump();
    await mouse.up();
    await settle(tester);
    expect(comments.field!.place!.now, (blob: 'a2', from: 4, to: 5));

    await tester.enterText(field, 'both');
    await point(tester, 6);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    expect(comments.field!.place!.now, (blob: 'a2', from: 4, to: 6));
    expect(tester.widget<EditableText>(field).controller.text, 'both');
    expect(drafts.all, hasLength(1));
  });

  testWidgets('the field is in the face of the comments, and as high as its '
      'words, wherever they wrap', (tester) async {
    await show(tester);
    await withMouse(tester);
    await point(tester, 3);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await settle(tester);
    var most = 0.0, least = double.infinity;
    for (var length = 1; length < 300; length += 7) {
      await tester.enterText(field, 'Why so? ' * (length ~/ 8) + 'i' * 7);
      await settle(tester);
      final edit = tester.state<EditableTextState>(field).renderEditable;
      expect(edit.maxScrollExtent, 0, reason: 'of $length');
      final line = edit.preferredLineHeight;
      final words = edit.getMaxIntrinsicHeight(edit.size.width);
      expect(edit.size.height - words, lessThan(line / 2), reason: '$length');
      most = math.max(most, edit.size.height);
      least = math.min(least, edit.size.height);
    }
    expect(most, greaterThan(least * 1.8));
    final typed = tester.widget<EditableText>(field).style;
    await write(tester, 'Why a digit?');
    final said = tester
        .widget<RichText>(find.text('Why a digit?', findRichText: true))
        .text
        .style!;
    expect(typed.fontFamily, said.fontFamily);
    expect(typed.fontSize, said.fontSize);
  });

  testWidgets('Esc closes the field and loses no words: they are there again '
      'at the same line, after a restart too', (tester) async {
    await show(tester);
    await withMouse(tester);
    await point(tester, 1);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await settle(tester);
    await tester.enterText(field, 'half a th');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(field, findsNothing);
    expect(find.textContaining('half a th', findRichText: true), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await show(tester);
    await point(tester, 1);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(tester.widget<EditableText>(field).controller.text, 'half a th');
    // Another line's field closes it as Esc does.
    await point(tester, 5);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(tester.widget<EditableText>(field).controller.text, '');
    expect(drafts.all, hasLength(2));
  });

  testWidgets('C opens a field on the line under the pointer, types a letter '
      'in it, and Shift-Return breaks the line', (tester) async {
    await show(tester);
    await withMouse(tester);
    await tester.tapAt(middle(tester, 0), kind: PointerDeviceKind.mouse);
    await point(tester, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    expect(comments.field!.place!.now!.from, 2);
    await tester.enterText(field, 'a');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    expect(tester.widget<EditableText>(field).controller.text, 'a\n');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    expect(drafts.all, hasLength(1));
    // The keys are the tab's again once it closed.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(field, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    expect(field, findsOneWidget);
  });

  testWidgets('a file with no lines takes a comment on the whole of it, over '
      'its words', (tester) async {
    await show(tester);
    await tester.tap(find.byKey(const ValueKey('changes-file-c.bin')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('comments-on-file')));
    await settle(tester);
    expect(
      find.textContaining('the whole file', findRichText: true),
      findsOneWidget,
    );
    await write(tester, 'Where is it from?');
    expect(drafts.ready.single.place!.onLines, isFalse);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comments-strip')),
        matching: find.text('Where is it from?', findRichText: true),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a task that takes no more has no +, and its drafts can be '
      'copied', (tester) async {
    tracker.takes = false;
    kept.json = {
      'comments': [
        LineDraft(id: 'd1', place: _on(3), text: 'Too late').toJson(),
      ],
    };
    await show(tester);
    await withMouse(tester);
    await point(tester, 3);
    expect(plus, findsNothing);
    expect(find.byKey(const ValueKey('comments-on-file')), findsNothing);
    expect(find.text('Too late', findRichText: true), findsOneWidget);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.byKey(const ValueKey('comments-copy')));
    await tester.pump();
    expect(copied, 'a.dart, line 3\nToo late');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  testWidgets('a helper that knows of no comments is asked for none and '
      'shows no +', (tester) async {
    helper.summary.remove('line_comments');
    await show(tester);
    await withMouse(tester);
    await point(tester, 3);
    expect(plus, findsNothing);
    expect(helper.askedRenames, everyElement(isFalse));
    expect(tracker.kept, isEmpty);
  });

  testWidgets('what a session answered stands under the comment; one not '
      'answered says so; more words are added and it is closed', (
    tester,
  ) async {
    tracker
      ..send(_on(3), answer: (fixed: false, text: 'It is a count.'))
      ..send(_on(5), number: 2, text: 'And this?');
    await show(tester);
    Finder said(String words) => find.textContaining(words, findRichText: true);
    expect(said('Not done: It is a count.'), findsOneWidget);
    expect(said('not answered'), findsNWidgets(2));
    expect(find.text('Open 2 · not answered 1'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('comments-of-a.dart')),
        matching: find.text('2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('comment-more-1')));
    await settle(tester);
    await write(tester, 'Name it then.');
    expect(drafts.ready.single.comment, 1);
    expect(said('Name it then.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('comment-close-2')));
    await settle(tester);
    expect(tracker.closed, [(2, true)]);
  });

  testWidgets('a closed comment is a sign at the end of its line until it is '
      'pressed', (tester) async {
    tracker.send(_on(3), closed: true);
    await show(tester);
    expect(find.text('Why so?', findRichText: true), findsNothing);
    final sign = find.byKey(const ValueKey('comments-closed-c1'));
    await tester.tap(sign);
    await settle(tester);
    expect(find.text('Why so?', findRichText: true), findsOneWidget);
    await tester.tap(sign);
    await settle(tester);
    expect(find.text('Why so?', findRichText: true), findsNothing);
  });

  testWidgets('a comment whose line changed stands where it was with the '
      'line it was put on', (tester) async {
    helper.texts['a0'] = utf8.encode('one\ntwo\n33\nfour\nfive\nsix\n');
    tracker.send(_on(3, blob: 'a0', code: '+33'));
    await show(tester);
    expect(
      find.textContaining('the line has changed', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('+33', findRichText: true), findsOneWidget);
  });

  testWidgets('the arrows go from comment to comment over the files, and to '
      'one another part of the work has', (tester) async {
    helper.rows['2-3'] = [changedFile('d.dart', old: 'd1', now: 'd2')];
    helper.texts
      ..['d1'] = utf8.encode('was\n')
      ..['d2'] = utf8.encode('is\n');
    tracker
      ..send(_on(5))
      ..send(_on(2, file: 'b.dart', blob: 'b1', code: '+second'), number: 2)
      ..send(
        _on(1, file: 'd.dart', blob: 'd2', code: '+is', from: 2, to: 3),
        number: 3,
        text: 'Gone since',
      );
    await show(tester);
    final next = find.byKey(const ValueKey('comments-next'));
    Future<void> step() async {
      await tester.tap(next);
      await settle(tester);
    }

    await step();
    expect(comments.at, 'c1');
    expect(comments.aim, isNull);
    await step();
    expect(book.chosenFile, 'b.dart');
    expect(comments.at, 'c2');
    expect(comments.aim, isNull);
    await step();
    expect(book.chosenFile, 'd.dart');
    expect(book.choice.toString(), isNotEmpty);
    expect(find.text('Gone since', findRichText: true), findsOneWidget);
    expect(comments.aim, isNull);
    await step();
    expect(comments.at, 'c1');
    expect(book.chosenFile, 'a.dart');
  });

  testWidgets('words to a comment left by Esc are there again behind the same '
      'word', (tester) async {
    tracker.send(_on(3));
    await show(tester);
    final more = find.byKey(const ValueKey('comment-more-1'));
    await tester.tap(more);
    await settle(tester);
    expect(more, findsNothing);
    await tester.enterText(field, 'half a th');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(field, findsNothing);
    await tester.tap(more);
    await settle(tester);
    expect(tester.widget<EditableText>(field).controller.text, 'half a th');
    await write(tester, 'half a thought');
    // Kept, they are pressed themselves.
    expect(more, findsNothing);
    expect(drafts.ready.single.text, 'half a thought');
  });

  group('a comment whose file changed no more since', () {
    setUp(() {
      helper
        ..summary = {...summaryJson(boundaries: 6), 'line_comments': true}
        ..rows['1-6'] = [changedFile('d.dart', old: 'd1', now: 'd2')]
        ..rows['1-5'] = [changedFile('e.dart', old: 'd1', now: 'd2')]
        ..texts['d1'] = utf8.encode('was\n')
        ..texts['d2'] = utf8.encode('is\n');
    });

    testWidgets('is shown in the work up to when it was sent', (tester) async {
      tracker.send(_on(1, file: 'd.dart', blob: 'd2', code: '+is'), packet: 3);
      await show(tester);
      expect(book.choice, const ChangesWhole());
      await tester.tap(find.byKey(const ValueKey('comments-next')));
      await settle(tester);
      expect(book.choice, const ChangesStretches(1, 5));
      expect(book.chosenFile, 'd.dart');
      expect(find.text('Why so?', findRichText: true), findsOneWidget);
      expect(comments.aim, isNull);
    });

    testWidgets('and no state was kept then, in the work up to the next '
        'kept', (tester) async {
      tracker.send(_on(1, file: 'e.dart', blob: 'd2', code: '+is', at: 5));
      await show(tester);
      comments.show('c1');
      await settle(tester);
      expect(book.choice, const ChangesStretches(1, 4));
      expect(book.chosenFile, 'e.dart');
      expect(comments.aim, isNull);
    });

    testWidgets('and is in no part of the work, is not looked for forever', (
      tester,
    ) async {
      tracker.send(_on(1, file: 'gone.dart', blob: 'd2', code: '+is'));
      await show(tester);
      comments.show('c1');
      await settle(tester);
      expect(comments.aim, isNull);
      expect(book.choice, const ChangesWhole());
    });
  });

  testWidgets('a comment gone to before the changes are known is shown in its '
      'part of the work', (tester) async {
    helper
      ..rows['2-3'] = [changedFile('d.dart', old: 'd1', now: 'd2')]
      ..texts['d1'] = utf8.encode('was\n')
      ..texts['d2'] = utf8.encode('is\n')
      ..working = Completer();
    tracker.send(
      _on(1, file: 'd.dart', blob: 'd2', code: '+is', from: 2, to: 3),
    );
    await show(tester, before: () => comments.show('c1'));
    expect(book.changes, isNull);
    helper.working!.complete();
    await settle(tester);
    expect(book.choice, const ChangesStretches(2, 2));
    expect(book.chosenFile, 'd.dart');
    expect(comments.aim, isNull);
  });

  testWidgets('what was known before of the changes does not give a comment '
      'up', (tester) async {
    helper
      ..kept = {...summaryJson(boundaries: 1), 'line_comments': true}
      ..rows['2-3'] = [changedFile('d.dart', old: 'd1', now: 'd2')]
      ..texts['d1'] = utf8.encode('was\n')
      ..texts['d2'] = utf8.encode('is\n')
      ..working = Completer();
    tracker.send(
      _on(1, file: 'd.dart', blob: 'd2', code: '+is', from: 2, to: 3),
    );
    await show(tester, before: () => comments.show('c1'), settles: false);
    expect(book.isKept, isTrue);
    expect(comments.aim, 'c1');
    helper.working!.complete();
    await settle(tester);
    expect(book.choice, const ChangesStretches(2, 2));
    expect(book.chosenFile, 'd.dart');
    expect(comments.aim, isNull);
  });

  testWidgets('an earlier part of the work counts the comments it shows', (
    tester,
  ) async {
    helper
      ..rows['1-2'] = [
        changedFile('a.dart', old: 'a1', now: 'a0'),
        changedFile('b.dart', status: 'added', now: 'b0'),
        changedFile('d.dart', status: 'added', now: 'd0'),
      ]
      ..texts['a0'] = utf8.encode('one\ntwo\n33\nfour\nfive\nsix\n')
      ..texts['b0'] = utf8.encode('zero\nsecond\n')
      ..texts['d0'] = utf8.encode('is\n')
      ..texts['d2'] = utf8.encode('was\n');
    tracker
      // Its line is there already, and one's is not yet.
      ..send(_on(5, code: ' five'), text: 'Five?')
      ..send(_on(3), number: 2, text: 'Three?')
      ..send(_on(2, file: 'b.dart', blob: 'b1', code: '+second'), number: 3)
      ..send(_on(1, file: 'd.dart', blob: 'd2', code: '+was'), number: 4);
    await show(tester);
    book.choose(const ChangesStretches(1, 1));
    await settle(tester);
    expect(book.chosenFile, 'a.dart');
    expect(find.text('Five?', findRichText: true), findsOneWidget);
    expect(find.text('Three?', findRichText: true), findsNothing);
    expect(comments.perFile, {'a.dart': 1, 'b.dart': 1});
    book.open(book.files!.firstWhere((file) => file.path == 'b.dart'));
    await settle(tester);
    expect(find.text('Why so?', findRichText: true), findsOneWidget);
    expect(comments.perFile, {'a.dart': 1, 'b.dart': 1});
  });

  testWidgets('one of many over a file is brought into sight', (tester) async {
    for (var number = 1; number <= 12; number++) {
      tracker.send(
        LinePlace(file: 'c.bin', at: edgeTime(4), from: 1),
        number: number,
        text: 'Word $number',
      );
    }
    await show(tester);
    Future<void> goTo(int number) async {
      comments.show('c$number');
      await settle(tester);
      final strip = tester.getRect(
        find.byKey(const ValueKey('comments-strip')),
      );
      final card = tester.getRect(find.byKey(ValueKey('comment-c$number')));
      expect(card.top, greaterThanOrEqualTo(strip.top - 1));
      expect(card.bottom, lessThanOrEqualTo(strip.bottom + 1));
    }

    await goTo(12);
    await goTo(6);
    await goTo(1);
  });

  testWidgets('no + on the lines of a long file while its changes are found '
      'anew', (tester) async {
    String long(String first) =>
        [first, for (var i = 2; i <= 30000; i++) 'line $i', ''].join('\n');
    helper.texts
      ..['a1'] = utf8.encode(long('was'))
      ..['a2'] = utf8.encode(long('is'))
      ..['a3'] = utf8.encode(long('new\nis'));
    tracker.send(_on(1, code: '+is'));
    // What is read away from the window comes in real time.
    Future<void> away(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue);
      await settle(tester);
    }

    final card = find.byKey(const ValueKey('comment-c1'));
    await show(tester);
    await away(() => card.evaluate().isNotEmpty);
    await withMouse(tester);
    await point(tester, 3);
    expect(plus.hitTestable(), findsOneWidget);

    helper
      ..rows['1-null'] = [changedFile('a.dart', old: 'a1', now: 'a3')]
      ..moved();
    await tester.pump(const Duration(seconds: 10));
    await settle(tester);
    expect(book.shown!.file.now, 'a3');
    expect(plus.hitTestable(), findsNothing);
    expect(card, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await settle(tester);
    expect(field, findsNothing);

    await away(() => mdGridDrawn(tester, grid).contains('new'));
    await point(tester, 4);
    await tester.tap(plus, kind: PointerDeviceKind.mouse);
    await settle(tester);
    expect(comments.field!.place!.now!.blob, 'a3');
  });

  testWidgets('a refusal to close is said', (tester) async {
    tracker.send(_on(3));
    await show(tester);
    tracker.failure = StateError('the disk is full');
    await tester.tap(find.byKey(const ValueKey('comment-close-1')));
    await settle(tester);
    expect(find.textContaining('the disk is full'), findsOneWidget);
  });

  group('sending', () {
    final open = find.byKey(const ValueKey('comments-send-open'));
    final list = find.byKey(const ValueKey('comments-send'));
    final now = find.byKey(const ValueKey('comments-send-now'));

    /// Two comments written before the tab is opened.
    void written() {
      final before = LineDrafts(kept);
      for (final (line, text) in [(3, 'Why 3?'), (5, 'And five?')]) {
        final id = before.begin(place: _on(line, code: ' x')).id;
        before
          ..type(id, text)
          ..accept(id);
      }
      before
        ..save()
        ..dispose();
    }

    Future<void> press(WidgetTester tester, Finder what) async {
      await tester.tap(what);
      await settle(tester);
    }

    testWidgets('the list says each with its place, and sends them with the '
        'words to all', (tester) async {
      written();
      await show(tester);
      expect(list, findsNothing);
      await press(tester, find.text('Send 2'));
      expect(find.text('Send 2 comments'), findsOneWidget);
      expect(find.text('a.dart, line 3'), findsOneWidget);
      expect(
        find.descendant(of: list, matching: find.text('And five?')),
        findsOneWidget,
      );
      expect(find.text('The session hears of them at once'), findsOneWidget);
      expect(find.byKey(const ValueKey('comments-return')), findsNothing);
      final field = find.byKey(const ValueKey('comments-send-words'));
      await tester.enterText(field, 'In all of it.');
      // In the face of the comments over it, not in the console's.
      final said = tester
          .widget<Text>(
            find.descendant(of: list, matching: find.text('And five?')),
          )
          .style!;
      final typed = tester
          .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          )
          .style;
      expect(typed.fontFamily, said.fontFamily);
      expect(typed.fontSize, said.fontSize);
      await press(tester, now);
      expect(tracker.packs.single.words, 'In all of it.');
      expect(
        [for (final one in tracker.packs.single.comments) one.text],
        ['Why 3?', 'And five?'],
      );
      expect(list, findsNothing);
      expect(open, findsNothing);
      expect(drafts.all, isEmpty);
    });

    testWidgets('the count leaves those not sent to the button, past the '
        'arrows', (tester) async {
      written();
      tracker.send(_on(1));
      await show(tester);
      expect(find.text('Send 2'), findsOneWidget);
      expect(find.text('Open 1 · not answered 1'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('comments-next'))).right,
        lessThanOrEqualTo(tester.getRect(open).left),
      );
    });

    testWidgets('one deleted in the list does not go; with none left the '
        'list closes', (tester) async {
      written();
      await show(tester);
      final [first, second] = [for (final draft in drafts.all) draft.id];
      await press(tester, open);
      await press(tester, find.byKey(ValueKey('comments-send-remove-$first')));
      expect(find.text('Send 1 comment'), findsOneWidget);
      await press(tester, find.byKey(ValueKey('comments-send-remove-$second')));
      expect(list, findsNothing);
      expect(tracker.packs, isEmpty);
    });

    testWidgets('a press on one shows it; Esc and a press beside close the '
        'list, and its words stay', (tester) async {
      written();
      await show(tester);
      final second = drafts.all.last.id;
      await press(tester, open);
      await press(tester, find.byKey(ValueKey('comments-send-go-$second')));
      expect(list, findsNothing);
      expect(comments.at, second);

      await press(tester, open);
      await tester.enterText(
        find.byKey(const ValueKey('comments-send-words')),
        'Half a',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(list, findsNothing);
      await press(tester, open);
      expect(find.text('Half a'), findsOneWidget);
      await tester.tapAt(const Offset(900, 580));
      await settle(tester);
      expect(list, findsNothing);
      await press(tester, open);
      await press(tester, open);
      expect(list, findsNothing);
    });

    testWidgets('at a gate the list says what becomes of the task: a stage '
        'chosen sends nothing, and goes with them once they are sent', (
      tester,
    ) async {
      written();
      tracker.reader = (
        to: LineCommentsTo.next,
        working: false,
        stage: ('build', 'Build'),
        stages: const [('design', 'Design'), ('build', 'Build')],
      );
      await show(tester);
      await press(tester, open);
      expect(
        find.text('No live session: the next one reads them'),
        findsOneWidget,
      );
      Future<void> choose(String stage) async {
        await press(tester, find.byKey(const ValueKey('comments-return')));
        await press(tester, find.byKey(ValueKey('comments-return-$stage')));
      }

      final stays = find.text('The task stays at “Build”');
      expect(stays, findsOneWidget);
      await choose('design');
      expect(tracker.packs, isEmpty);
      expect(list, findsOneWidget);
      expect(find.textContaining('goes back to “Design”'), findsOneWidget);
      expect(find.text('Send and return'), findsOneWidget);
      await press(tester, find.byKey(const ValueKey('comments-no-return')));
      expect(stays, findsOneWidget);
      expect(find.text('Send and return'), findsNothing);

      // The list closed forgets the stage.
      await choose('design');
      await press(tester, open);
      await press(tester, open);
      expect(stays, findsOneWidget);

      await choose('build');
      expect(
        find.text('The task goes back to work at “Build”'),
        findsOneWidget,
      );
      await press(tester, now);
      expect(tracker.packs.single.returning, 'build');
      expect(list, findsNothing);
    });

    testWidgets('a refusal is said in the list and loses nothing', (
      tester,
    ) async {
      written();
      await show(tester);
      await press(tester, open);
      tracker.failure = StateError('the disk is full');
      await press(tester, now);
      expect(list, findsOneWidget);
      expect(find.textContaining('the disk is full'), findsWidgets);
      expect(drafts.ready, hasLength(2));
      tracker.failure = null;
      await press(tester, now);
      expect(list, findsNothing);
      expect(drafts.all, isEmpty);
    });

    testWidgets('of too many for one packet the first that fit are offered, '
        'then the rest', (tester) async {
      written();
      await show(tester);
      await press(tester, open);
      tracker.failure = const HelperProtocolException(
        'tracker_too_many_comments',
        'Too many: the first 1 fit. Send the rest after them.',
      );
      await press(tester, now);
      expect(find.text('Send 1 comment'), findsOneWidget);
      tracker.failure = null;
      await press(tester, now);
      expect(
        [for (final one in tracker.packs.single.comments) one.text],
        ['Why 3?'],
      );
      expect(find.text('Send 1'), findsOneWidget);
      await press(tester, open);
      expect(
        find.descendant(of: list, matching: find.text('And five?')),
        findsOneWidget,
      );
    });

    testWidgets('words to all too long hold the packet, and are said', (
      tester,
    ) async {
      written();
      await show(tester);
      await press(tester, open);
      await tester.enterText(
        find.byKey(const ValueKey('comments-send-words')),
        'x' * (LineDrafts.longestWords + 1),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('comments-send-note')), findsOneWidget);
      await press(tester, now);
      expect(tracker.packs, isEmpty);
    });

    testWidgets('a narrow tab has the same list', (tester) async {
      written();
      await show(tester, size: const Size(420, 400));
      await press(tester, open);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(list).width, 404);
      await press(tester, now);
      expect(tracker.packs, hasLength(1));
    });

    testWidgets('a task closed offers no sending', (tester) async {
      written();
      tracker.takes = false;
      await show(tester);
      expect(open, findsNothing);
    });
  });

  testWidgets('a comment asked for before the tab read them is shown once it '
      'has', (tester) async {
    tracker.send(_on(1, file: 'b.dart', blob: 'b1', code: '+first'));
    await show(tester, before: () => comments.show('c1'));
    expect(book.chosenFile, 'b.dart');
    expect(comments.at, 'c1');

    // Nor one sent since, whose word has not come; one that is not there
    // is looked for once.
    tracker.send(_on(3), number: 2);
    comments.show('c2');
    await settle(tester);
    expect(book.chosenFile, 'a.dart');
    expect(comments.at, 'c2');
    final reads = tracker.reads;
    comments.show('c9');
    await settle(tester);
    expect(tracker.reads, reads + 1);
    expect(comments.at, 'c2');
  });

  testWidgets('no + while the text scrolls, which builds nothing of it anew; '
      'once it stands the + is at the line come there', (tester) async {
    final lines = [for (var i = 1; i <= 200; i++) 'line $i'];
    helper.texts['a2'] = utf8.encode('${lines.join('\n')}\n');
    helper.texts['a1'] = utf8.encode('${lines.skip(1).join('\n')}\n');
    tracker.send(_on(60));
    await show(tester);
    await withMouse(tester);
    await point(tester, 20);
    final state = tester.state<MdGridViewState>(grid);
    state.scrollTo(40);
    await tester.pump(const Duration(milliseconds: 250));
    final before = tester.widget(grid), top = tester.getTopLeft(plus).dy;
    final line = mdGridUnder(tester, grid).cellSize.height;
    state.scrollTo(40 + 3 * line);
    await tester.pump();
    expect(tester.widget(grid), same(before));
    expect(plus.hitTestable(), findsNothing);
    // A wheel's next step comes before it stands.
    await tester.pump(const Duration(milliseconds: 150));
    state.scrollTo(40 + 6 * line);
    await tester.pump(const Duration(milliseconds: 150));
    expect(plus.hitTestable(), findsNothing);
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.widget(grid), same(before));
    expect(plus.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(plus).dy, moreOrLessEquals(top));
    // A drag from it holds it, though the text scrolls on.
    await mouse.moveTo(tester.getCenter(plus));
    await mouse.down(tester.getCenter(plus));
    await tester.pump();
    state.scrollTo(40 + 7 * line);
    await tester.pump();
    expect(plus.hitTestable(), findsOneWidget);
    await mouse.up();
    await settle(tester);
    expect(comments.field!.place!.now!.from, greaterThan(24));
  });

  testWidgets('no whole line is left empty under a comment', (tester) async {
    tracker.send(_on(3));
    await show(tester);
    final card = tester.getRect(find.byKey(const ValueKey('comment-c1')));
    final line = middle(tester, 6).dy - middle(tester, 5).dy;
    // The middle is said four points under the line's top.
    expect(middle(tester, 4).dy - 4 - card.bottom, lessThan(line));
  });

  testWidgets('in a narrow tab the comments are counted under the menus', (
    tester,
  ) async {
    tracker.send(_on(3));
    await show(tester, size: const Size(420, 600));
    expect(find.text('Open 1 · not answered 1'), findsOneWidget);
    expect(find.text('Why so?', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

LinePlace _on(
  int line, {
  String file = 'a.dart',
  String blob = 'a2',
  String code = '+3',
  int from = 1,
  int? to,
  int at = 4,
}) => LinePlace(
  file: file,
  now: (blob: blob, from: line, to: line),
  code: [code],
  at: edgeTime(at),
  from: from,
  to: to,
);

final class _NoOpener implements LinkOpener {
  const _NoOpener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
