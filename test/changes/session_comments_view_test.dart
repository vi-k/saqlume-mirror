import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/line_comments_book.dart';
import 'package:saqlume/changes/line_drafts.dart';
import 'package:saqlume/changes/line_place.dart';
import 'package:saqlume/changes/lost_comments.dart';
import 'package:saqlume/changes/picture_view.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/changes/task_changes_book.dart';
import 'package:saqlume/changes/task_changes_view.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/task_changes_fakes.dart';

void main() {
  late FakeChanges helper;
  late FakeLineComments tracker;
  late LineDrafts drafts;
  late TaskChangesBook book;
  late LineCommentsBook comments;
  final grid = find.byType(MdGridView);
  final plus = find.byKey(const ValueKey('comment-plus'));

  final place = LinePlace(
    file: 'a.dart',
    now: (blob: 'a2', from: 2, to: 2),
    code: const ['+two'],
    at: edgeTime(1),
  );

  setUp(() {
    helper = FakeChanges();
    final summary = summaryJson();
    final stretches = summary['stretches']! as List<Object?>;
    helper.summary = {
      ...summary,
      'record': 'k3f9x2ab',
      'project': '/project',
      'stretches': [
        for (final (index, stretch) in stretches.indexed)
          {
            ...stretch! as Map<String, Object?>,
            'kind': index == 0 ? 'task' : 'message',
            if (index == 0) 'tasks': [13] else 'said': 'do $index',
          },
      ],
      'totals': [summary['total']],
    };
    tracker = FakeLineComments(helper);
    final file = changedFile('a.dart', old: 'a1', now: 'a2', added: 1);
    for (final range in ['1-2', '2-3', '3-null', '1-null']) {
      helper.rows[range] = [file];
    }
    helper.texts
      ..['a1'] = utf8.encode('one\nthree\n')
      ..['a2'] = utf8.encode('one\ntwo\nthree\n');
  });

  Future<void> show(WidgetTester tester, {VoidCallback? before}) async {
    tester.view
      ..physicalSize = const Size(1000, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    drafts = LineDrafts(null);
    book = helper.book(of: const ChangesOfSession('claude-s1'));
    comments = tracker.book(book, drafts);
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
    await tester.pumpAndSettle();
  }

  void write(String text) {
    final id = drafts.begin(place: place).id;
    drafts
      ..type(id, text)
      ..accept(id);
  }

  Future<void> openSend(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey('comments-send-open')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  for (final (to, says) in [
    (LineCommentsTo.noteAtWork, 'The session reads them as it works'),
    (
      LineCommentsTo.noteWhenWritten,
      'The session reads them when you write to it',
    ),
    (
      LineCommentsTo.nobody,
      'The session is not running: there is no one to send to',
    ),
  ]) {
    testWidgets('before they go the owner is told whom they reach: '
        '${to.name}', (tester) async {
      tracker.reader = (
        to: to,
        working: to == LineCommentsTo.noteAtWork,
        stage: null,
        stages: const [],
      );
      await show(tester, before: () => write('Why two?'));
      await openSend(tester);
      expect(find.text(says), findsOneWidget);
      final goes = to != LineCommentsTo.nobody;
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('comments-send-now')),
            )
            .enabled,
        goes,
      );
      expect(await comments.send(), goes);
      expect(drafts.ready, hasLength(goes ? 0 : 1));
    });
  }

  testWidgets('one the session has not got says so, one it got waits for its '
      'answer', (tester) async {
    tracker.send(place);
    final packet =
        (tracker.sent['packets']! as List<Object?>).single!
            as Map<String, Object?>;
    await show(tester);
    Finder said(String text) => find.textContaining(text, findRichText: true);
    expect(said('Not there yet'), findsOneWidget);
    expect(said('not answered'), findsOneWidget, reason: 'the count alone');

    Future<void> now(Map<String, Object> more, {bool working = false}) async {
      packet.addAll(more);
      tracker.reader = (
        to: LineCommentsTo.noteAtWork,
        working: working,
        stage: null,
        stages: const [],
      );
      helper.moved();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    await now({'notice': 'Saqlume: 1 comment.'}, working: true);
    expect(said('Not there yet: the session reads it as it'), findsOneWidget);
    await now({});
    expect(said('Not there yet: the session reads it when'), findsOneWidget);
    await now({'delivered': 1});
    expect(said('Not there yet'), findsNothing);
    expect(said('not answered'), findsNWidgets(2));
  });

  testWidgets('the time a task was held takes no comment of the '
      "session's", (tester) async {
    await show(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    Future<void> over() async {
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      final render = mdGridUnder(tester, grid);
      await mouse.moveTo(
        render.localToGlobal(Offset(render.size.width / 2, 20)),
      );
      await tester.pumpAndSettle();
    }

    book.choose(const ChangesStretches(2, 2));
    await tester.pumpAndSettle();
    await over();
    expect(plus.hitTestable(), findsOneWidget);
    expect(comments.adds, isTrue);

    book.choose(const ChangesStretches(1, 1));
    await tester.pumpAndSettle();
    await over();
    expect(plus.hitTestable(), findsNothing);
    expect(comments.adds, isFalse);
    comments.writeOnFile();
    expect(drafts.all, isEmpty);
  });

  testWidgets('a packet asked for before its comments are known is shown '
      'once they are', (tester) async {
    tracker
      ..send(place)
      ..send(place, number: 2, packet: 2, text: 'And that?');
    await show(tester, before: () => comments.showPacket(2));
    expect(find.byKey(const ValueKey('comment-c2')), findsOneWidget);
    expect(comments.at, 'c2');
  });

  testWidgets('the comments never sent are read, copied all at once, and '
      'deleted', (tester) async {
    drafts = LineDrafts(null);
    addTearDown(drafts.dispose);
    write('Why two?');
    write('And this?');
    final id = drafts.begin(place: place).id;
    drafts
      ..type(id, 'half a word')
      ..words = 'To all.';
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final answers = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: dashboardLightTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                answers.add(await showLostComments(context, [drafts])),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Comments not sent: 4'), findsOneWidget);
    expect(find.text('a.dart, line 2'), findsNWidgets(3));
    await tester.tap(find.byKey(const ValueKey('lost-comments-copy')));
    await tester.pumpAndSettle();
    expect(
      copied,
      'a.dart, line 2\nWhy two?\n\na.dart, line 2\nAnd this?\n\n'
      'a.dart, line 2\nhalf a word\n\nTo all.',
    );
    expect(drafts.ready, hasLength(2));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lost-comments-delete')));
    await tester.pumpAndSettle();
    expect(answers, [false, true]);
    expect(drafts.written, isEmpty);
  });
}

final class _NoOpener implements LinkOpener {
  const _NoOpener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
