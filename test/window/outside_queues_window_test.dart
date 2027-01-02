import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/outside_queue_command.dart';
import 'package:saqlume/app/outside_queues.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/panel/blocks/outside_queues_block.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/right_fold.dart';
import '../support/snapshot_fixtures.dart';
import '../support/where_it_stands.dart';
import '../support/window_app.dart';

/// When the window has the commands of other programs' queues asked (task
/// 604): only while the place of their block is on show, and none is left
/// behind by the end of the app.
void main() {
  late List<String> done;
  late OutsideQueues outside;
  late FakeNativeHost host;
  late _Asking asking;

  setUp(() {
    done = [];
    outside = OutsideQueues(
      start: (command) {
        done.add('ask $command');
        return asking = _Asking(() => done.add('stop $command'));
      },
    );
  });

  Future<WindowCase> open(
    WidgetTester tester,
    WindowLayout layout, {
    List<Map<String, Object?>> unloaded = const [],
  }) {
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    return openWindow(
      tester,
      FakeHelper(),
      outside: outside,
      layout: layout,
      snapshot: snapshotJson(
        outsideQueues: [outsideQueueJson()],
        unloadedSessions: unloaded,
      ),
    );
  }

  const asked = 'ask cluster list --json';
  const stopped = 'stop cluster list --json';
  final queuesOpen = WindowLayout.initial.shownTab(PanelTab.queues);

  testWidgets('not asked under another tab, asked once its own is shown', (
    tester,
  ) async {
    final opened = await open(
      tester,
      WindowLayout.initial.shownTab(PanelTab.health),
    );
    expect(done, isEmpty);
    opened.window.openTab(PanelTab.queues);
    await tester.pump();
    expect(done, [asked]);
    expect(find.byType(OutsideQueuesBlock), findsOneWidget);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets('not asked with the side folded', (tester) async {
    await open(tester, queuesOpen.foldedRight());
    expect(done, isEmpty);
  });

  testWidgets('asked on the left whatever tab is open', (tester) async {
    await open(
      tester,
      WindowLayout.initial
          .shownTab(PanelTab.health)
          .carriedToLeft(CompactBlockKind.outsideQueues)
          .foldedRight(),
    );
    expect(done, [asked]);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets('not asked while the window is out of sight', (tester) async {
    await open(tester, WindowLayout.initial.shownTab(PanelTab.health));
    await hostSays(tester, 'windowInSight', {'shown': false});
    await hostSays(tester, 'toggleTab', {'tab': 'queues'});
    await tester.pump();
    expect(done, isEmpty);
    await hostSays(tester, 'windowInSight', {'shown': true});
    await tester.pump();
    expect(done, [asked]);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets('a job of a conversation with no process is under its name', (
    tester,
  ) async {
    await open(
      tester,
      queuesOpen,
      unloaded: [unloadedSessionJson(name: 'mike', conversationId: 'conv-7')],
    );
    asking.answer('''
{"saqlume_queue": 1, "waiting": [], "running": [{"id": "9", "title": "make",
  "session": {"agent": "claude", "id": "conv-7", "name": "was"}}]}''');
    await tester.pump();
    await tester.pump();
    final job = find.byKey(const ValueKey('outside:cluster/job/9'));
    Finder says(String words) => find.descendant(
      of: job,
      matching: find.textContaining(words, findRichText: true),
    );
    expect(says('mike'), findsOneWidget);
    expect(says('was'), findsNothing);
    await hostAsks(tester, 'beforeQuit');
  });

  testWidgets('stopped by the quit', (tester) async {
    await open(tester, queuesOpen);
    expect(done, [asked]);
    await hostAsks(tester, 'beforeQuit');
    expect(done, [asked, stopped]);
  });

  testWidgets('stopped before the data goes, and asked again once it stayed', (
    tester,
  ) async {
    final opened = await open(tester, queuesOpen);
    host.fail('trashLocalData', PlatformException(code: 'trash_failed'));
    expect(
      await tester.runAsync(opened.controller.trashLocalDataAndQuit),
      isFalse,
    );
    await tester.pump();
    expect(done, [asked, stopped, asked]);
    await hostAsks(tester, 'beforeQuit');
  });
}

final class _Asking implements OutsideAsking {
  _Asking(this._stopped);

  final void Function() _stopped;
  final _said = Completer<OutsideSaid>();
  final _gone = Completer<void>();

  @override
  Future<OutsideSaid> get said => _said.future;

  @override
  Future<void> get gone => _gone.future;

  void answer(String output) {
    _said.complete(OutsideEnded(code: 0, output: output));
    _gone.complete();
  }

  @override
  Future<void> stop({Duration? within}) async {
    if (_gone.isCompleted) return;
    _stopped();
    _said.complete(const OutsideLate());
    _gone.complete();
  }
}
