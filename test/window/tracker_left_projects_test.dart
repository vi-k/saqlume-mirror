import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/window/tracker_held_tabs.dart';
import 'package:saqlume/window/window_controller.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_consoles.dart';

/// «в Беседе выполненные … безграничны по времени» (the owner, 2026-12-26,
/// task 567): a project where a session holds nothing any more, and no
/// session works, is read after a restart, or what it closed there would be
/// missing from its Conversation with no word of it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String project;
  setUp(() {
    final root = Directory.systemTemp.createTempSync('saqlume-left');
    addTearDown(() => root.deleteSync(recursive: true));
    project = '${root.resolveSymbolicLinksSync()}/site';
    Directory('$project/.git').createSync(recursive: true);
    Directory('$project/.saqlume/tracker').createSync(recursive: true);
  });

  /// The projects the window of [layout] asks the trackers of, and the
  /// layout it leaves; the page of [opened] open in it.
  Future<({List<String> asked, WindowLayout left})> run(
    WindowLayout layout, {
    String? opened,
    bool unloaded = false,
  }) async {
    final helper = FakeHelper()
      ..replyBy(
        'tracker_list',
        (payload) => {
          'project': payload['project'],
          'exists': true,
          'revision': 1,
          'items': [
            for (final (number, by) in [(7, 'claude conv-it'), (8, null)])
              {
                'number': number,
                'folder': '$number-item',
                'is_epic': false,
                'title': 'Item $number',
                'status': 'done',
                'order': number,
                'closed': '2026-12-01T10:00:00+05:00',
                'held_by': ?by,
              },
          ],
          'aliases': <String, Object?>{},
          'notes': null,
        },
      );
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      ticker: noTicker,
    );
    final book = TrackerBook(controller);
    final window = WindowController(memory: ListMemory(), layout: layout);
    await controller.start();
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            id: 'it',
            vendor: 'claude',
            jobId: '975e0f1b',
            conversationId: 'conv-it',
          ),
          agentSessionJson(id: 'other', jobId: 'aaaaaaaa'),
        ],
        unloadedSessions: [if (unloaded) unloadedSessionJson(cwd: project)],
      ),
    );
    await pumpEventQueue();
    final tabs = TrackerHeldTabs(
      book: book,
      window: window,
      controller: controller,
      consoles: windowConsoles().conductor,
    );
    if (opened != null) await book.watch(opened);
    await pumpEventQueue();
    final asked = [
      for (final request in helper.requests)
        if (request.type == 'tracker_list') '${request.payload['project']}',
    ];
    final left = window.layout;
    tabs.dispose();
    book.dispose();
    window.dispose();
    controller.dispose();
    return (asked: asked, left: left);
  }

  const key = 'job:975e0f1b';

  test('the project of an item let go is read after a restart', () async {
    final before = WindowController(memory: ListMemory())
      ..holdTrackerTabs({
        key: [trackerTabPath(project, const TrackerNumber(7))],
      })
      ..holdTrackerTabs(const {});
    final kept = before.layout.encode();
    before.dispose();

    expect((await run(WindowLayout.decode(kept)!)).asked, contains(project));
    expect((await run(WindowLayout.initial)).asked, isNot(contains(project)));
  });

  // The review of task 567: what a session closed before the window kept
  // such projects went again with each restart.
  test('so is one where the tracker names it at a close, once seen', () async {
    final seen = await run(WindowLayout.initial, opened: project);
    expect(seen.left.sessionPanes.keys, [key]);
    expect(seen.left.sessionPanes[key]!.leftProjects, {project});
    final next = await run(WindowLayout.decode(seen.left.encode())!);
    expect(next.asked, contains(project));
  });

  // Its edit of a periodic task waits for the owner, held or not, and its
  // row says so before the project is opened (task 643).
  test('so is the project of an unloaded session that held nothing', () async {
    expect(
      (await run(WindowLayout.initial, unloaded: true)).asked,
      contains(project),
    );
  });
}
