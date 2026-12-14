import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/panel/block_arrangement.dart';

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
        'todo',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerPeriodic',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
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
        'todo',
        'worktrees',
        'changes',
        'git',
        'files',
        'openFiles',
        'mainFiles',
        'trackerWorking',
        'trackerPeriodic',
        'trackerReleases',
        'trackerDeferred',
        'trackerArchive',
        'loadDesk',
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

  // «основную ветку помести свёрнутой наверх» (the owner, 2026-11-29):
  // folded until opened, while nothing in the settings says otherwise.
  test('the main checkout\'s files stand folded until opened', () {
    const main = CompactBlockKind.mainFiles;
    const files = CompactBlockKind.files;
    expect(blockFolded(const [], main), isTrue);
    expect(blockFolded(const [], files), isFalse);
    final opened = blockFoldAsked(main, folded: false);
    expect(opened, (name: 'block:mainFiles.open', folded: true));
    expect(blockFolded([opened.name], main), isFalse);
    expect(blockFoldAsked(main, folded: true).folded, isFalse);
    expect(blockFoldAsked(files, folded: true), (
      name: 'block:files',
      folded: true,
    ));
    expect(blockFolded(['block:files'], files), isTrue);
  });
}
