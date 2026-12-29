import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/app_scope.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_scope.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';

/// What wakes a widget that selects of the trackers' book: what it chose,
/// whichever of the two told of it, and nothing else (#615).
void main() {
  const project = '/Users/owner/dev/app';
  const other = '/Users/owner/dev/other';
  late FakeHelper helper;
  late AppController controller;
  late TrackerBook book;
  late Set<String> live;
  late Map<String, int> revisions;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    live = {'claude a'};
    revisions = {project: 1, other: 1};
    helper.replyBy(
      'tracker_list',
      (payload) => {
        'project': payload['project'],
        'exists': true,
        'revision': revisions[payload['project']],
        'items': <Object?>[],
        'aliases': <String, Object?>{},
        'notes': null,
      },
    );
  });

  Map<String, Object?> snapshot() => snapshotJson()
    ..['trackers'] = [
      for (final MapEntry(:key, :value) in revisions.entries)
        {'project': key, 'revision': value},
    ];

  Future<void> show(WidgetTester tester, Widget child) async {
    controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    book = TrackerBook(controller)..sessions = fakeSessions(live: live);
    addTearDown(book.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppScope.over(
          controller,
          builder: (_) => TrackerScope.over(book, builder: (_) => child),
        ),
      ),
    );
    await controller.start();
    await tester.pumpAndSettle();
    helper.publish(snapshot());
    await tester.runAsync(() async {
      await book.watch(project);
      await book.watch(other);
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
  }

  Future<void> moves(WidgetTester tester, String of) async {
    revisions[of] = revisions[of]! + 1;
    await tester.runAsync(() async {
      helper.publish(snapshot());
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
  }

  testWidgets('its own tracker builds it, another one does not', (
    tester,
  ) async {
    final built = <int?>[];
    await show(
      tester,
      TrackerSelector(
        select: (_, book) => book?.list(project)?.revision,
        builder: (_, revision) {
          built.add(revision);
          return const SizedBox();
        },
      ),
    );
    built.clear();
    await moves(tester, other);
    expect(book.list(other)?.revision, 2, reason: 'the book has spoken');
    expect(built, isEmpty);
    await moves(tester, project);
    expect(built, [2]);
  });

  testWidgets('a session that ended builds it with no word of the book', (
    tester,
  ) async {
    final built = <bool>[];
    await show(
      tester,
      TrackerSelector(
        select: (_, book) => book!.sessions!.liveOf('claude a', null),
        builder: (_, lives) {
          built.add(lives);
          return const SizedBox();
        },
      ),
    );
    built.clear();
    var spoke = 0;
    void count() => spoke++;
    book.addListener(count);
    live.clear();
    helper.publish(snapshotJson()..['trackers'] = snapshot()['trackers']);
    await tester.pumpAndSettle();
    book.removeListener(count);
    expect(built, [false]);
    expect(spoke, 0, reason: 'the controller alone told of it');
  });

  testWidgets('with no book it is built with none', (tester) async {
    controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final built = <TrackerBook?>[];
    await tester.pumpWidget(
      AppScope.over(
        controller,
        builder: (_) => TrackerScope.over(
          null,
          builder: (_) => TrackerSelector(
            select: (_, book) => book,
            builder: (_, book) {
              built.add(book);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(built, [null]);
  });
}
