import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/panel/block_arrangement.dart';
import 'package:saqlume/window/panel_tab.dart';
import 'package:saqlume/window/tab_blocks.dart';

List<String> ids(List<CompactBlockChoice> rows) => [
  for (final row in rows) row.id,
];

void main() {
  /// The chart rows anchor above the charts block and the block above the
  /// agents, so an arrangement written before the block existed gains it in one
  /// place and keeps everything the owner had put in his own order.
  test(
    'upgrade replaces old charts with six rows and the block that holds them',
    () {
      final rows = arrangedRows(const [
        CompactBlockChoice(id: 'alerts', shown: false),
        CompactBlockChoice(id: 'memory', shown: false),
        CompactBlockChoice(id: 'agents', shown: false),
        CompactBlockChoice(id: 'overview', shown: true),
        CompactBlockChoice(id: 'machine', shown: false),
      ]);
      expect(ids(rows), [
        'alerts',
        'charts1',
        'charts2',
        'charts3',
        'charts4',
        'charts5',
        'charts6',
        'charts',
        'agents',
        'processes',
        'devices',
        'trackerBacklog',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerRoutine',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
        'trackerRoutineManual',
        'trackerRoutineOnce',
        'trackerRoutineArchive',
        'queues',
        'deviceQueues',
        'outsideQueues',
        'machineLoad',
        'trackerRoutineEvent',
      ]);
      expect(ids(arrangedChartRows(rows)), [
        'charts1',
        'charts2',
        'charts3',
        'charts4',
        'charts5',
        'charts6',
      ]);
      expect(arrangedChartRows(rows).map((r) => r.shown), [
        true,
        true,
        true,
        false,
        false,
        false,
      ]);
      expect(
        rows
            .where((r) => r.id == 'alerts' || r.id == 'agents')
            .every((r) => !r.shown),
        isTrue,
      );
      // The blocks he sees, chart rows left out: they are the charts block's
      // contents rather than blocks of their own.
      expect(ids(arrangedBlockRows(rows).where((r) => r.shown).toList()), [
        'charts',
        'processes',
        'devices',
        'trackerBacklog',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerRoutine',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
        'trackerRoutineManual',
        'trackerRoutineOnce',
        'trackerRoutineArchive',
        'queues',
        'deviceQueues',
        'outsideQueues',
        'machineLoad',
        'trackerRoutineEvent',
      ]);
      expect(arrangedRows(rows), rows);
    },
  );

  test(
    'new installation has the three agreed pairs and three disabled rows',
    () {
      final rows = arrangedChartRows(null);
      expect(rows.map((r) => r.toJson()), [
        {
          'id': 'charts1',
          'shown': true,
          'charts': {'left': 'processor', 'right': 'memory'},
        },
        {
          'id': 'charts2',
          'shown': true,
          'charts': {'left': 'network', 'right': 'swap'},
        },
        {
          'id': 'charts3',
          'shown': true,
          'charts': {'left': 'lid', 'right': 'thermal'},
        },
        for (var i = 4; i <= 6; i++)
          {
            'id': 'charts$i',
            'shown': false,
            'charts': {'left': null, 'right': null},
          },
      ]);
    },
  );

  test('moving a whole row preserves slots visibility and unknown choices', () {
    final original = arrangedRows([
      CompactBlockChoice.fromJson({
        'id': 'charts5',
        'shown': false,
        'charts': {'left': 'future_chart', 'right': 'processor'},
      })!,
      const CompactBlockChoice(id: 'agents', shown: true),
    ]);
    final from = original.indexWhere((r) => r.id == 'charts5');
    final moved = moveCompactBlock(original, from, original.length - 1);
    expect(moved.last, original[from]);
    final saved = writtenArrangement([
      ...original,
      const CompactBlockChoice(id: 'future_block', shown: false),
      const CompactBlockChoice(id: 'processor', shown: false),
    ], moved);
    final decoded = [
      for (final row in saved) CompactBlockChoice.fromJson(row.toJson())!,
    ];
    expect(arrangedRows(decoded), moved);
    expect(decoded.last.id, 'future_block');
    expect(ids(decoded), isNot(contains('processor')));
    expect(moved.last.toJson()['charts'], {
      'left': 'future_chart',
      'right': 'processor',
    });
    expect(moveCompactBlock(moved, moved.length - 1, from), original);
  });

  // «чтобы у каждого проекта было своё состояние блоков ToDo, Git и
  // Explorer» (the owner, 2026-12-25, task 521).
  test('the blocks of a project are those of its five tabs', () {
    // The runs and the devices are the whole machine's (task 547).
    const machineQueues = {
      CompactBlockKind.machineLoad,
      CompactBlockKind.loadDesk,
      CompactBlockKind.deviceQueues,
      CompactBlockKind.outsideQueues,
    };
    expect(
      CompactBlockKind.values.where(blockOfProject).toSet(),
      {
        for (final tab in [
          PanelTab.tracker,
          PanelTab.routines,
          PanelTab.queues,
          PanelTab.source,
          PanelTab.explorer,
        ])
          ...?initialTabBlocks[tab],
      }..removeAll(machineQueues),
    );
  });

  // «основную ветку помести свёрнутой наверх» (the owner, 2026-11-29):
  // folded until opened, while nothing in the settings says otherwise.
  test('the main checkout\'s files stand folded until opened', () {
    const main = CompactBlockKind.mainFiles;
    const files = CompactBlockKind.files;
    expect(blockFolded(const [], main), isTrue);
    expect(blockFolded(const [], files), isFalse);
    final [opened] = blockFoldsAsked(main, folded: false);
    expect(opened, (name: 'block:mainFiles.open', folded: true));
    expect(blockFolded([opened.name], main), isFalse);
    expect(blockFoldsAsked(main, folded: true).single.folded, isFalse);
    expect(blockFoldsAsked(files, folded: true), [
      (name: 'block:files', folded: true),
    ]);
    expect(blockFolded(['block:files'], files), isTrue);
  });

  // A build before task 393 kept the routines' block as the periodic
  // tasks': its place, hidden or shown, and its fold stay the owner's, and
  // are written under its own name from then on.
  test('the routines block is read under the name a build before wrote', () {
    const routine = CompactBlockKind.trackerRoutine;
    expect(compactBlockNamed('trackerPeriodic'), routine);
    expect(compactBlockNamed('trackerRoutine'), routine);
    expect(compactBlockNamed('trackerPeriodics'), isNull);

    const before = [
      CompactBlockChoice(id: 'trackerPeriodic', shown: false),
      CompactBlockChoice(id: 'trackerBacklog', shown: true),
    ];
    final rows = arrangedRows(before);
    final ids = [for (final row in rows) row.id];
    expect(ids.indexOf('trackerRoutine'), 0, reason: 'its place is kept');
    expect(rows.first.shown, isFalse, reason: 'and so is its hiding');
    expect(ids, isNot(contains('trackerPeriodic')));
    expect(
      [for (final row in writtenArrangement(before, rows)) row.id],
      isNot(contains('trackerPeriodic')),
      reason: 'known now, it is not kept as a block of a later build',
    );

    expect(blockFolded(const ['block:trackerPeriodic'], routine), isTrue);
    expect(blockFolded(const ['block:trackerRoutine'], routine), isTrue);
    expect(blockFolded(const [], routine), isFalse);
    // Opened or folded, the fold of the build before is let go: kept, it
    // would fold the block again.
    for (final folded in [false, true]) {
      expect(blockFoldsAsked(routine, folded: folded), [
        (name: 'block:trackerRoutine', folded: folded),
        (name: 'block:trackerPeriodic', folded: false),
      ]);
    }
  });

  // A build before task 584 kept the Backlog as To Do.
  test('the Backlog is read under the name To Do a build before wrote', () {
    const backlog = CompactBlockKind.trackerBacklog;
    expect(compactBlockNamed('todo'), backlog);
    expect(compactBlockNamed('trackerBacklog'), backlog);

    const before = [
      CompactBlockChoice(id: 'todo', shown: false),
      CompactBlockChoice(id: 'git', shown: true),
    ];
    final rows = arrangedRows(before);
    expect(rows.first.id, 'trackerBacklog', reason: 'its place is kept');
    expect(rows.first.shown, isFalse, reason: 'and so is its hiding');
    expect([
      for (final row in writtenArrangement(before, rows)) row.id,
    ], isNot(contains('todo')));

    expect(blockFolded(const ['block:todo'], backlog), isTrue);
    expect(blockFolded(const ['block:trackerBacklog'], backlog), isTrue);
    for (final folded in [false, true]) {
      expect(blockFoldsAsked(backlog, folded: folded), [
        (name: 'block:trackerBacklog', folded: folded),
        (name: 'block:todo', folded: false),
      ]);
    }
  });
}
