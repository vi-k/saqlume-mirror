import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// `Snapshot.onTerminals`: a terminal closed is the next one's by the same
/// name, and the rows of the one before are no rows of it (task 528).
void main() {
  Snapshot said() => Snapshot.fromJson(
    snapshotJson(
      agents: [
        agentSessionJson(id: 'ours', tty: 'ttys010', ttyLeader: 10),
        agentSessionJson(id: 'before', tty: 'ttys010', ttyLeader: 9),
        agentSessionJson(id: 'elsewhere', tty: 'ttys011', ttyLeader: 11),
        agentSessionJson(id: 'untold', tty: 'ttys010'),
        agentSessionJson(id: 'nowhere'),
      ],
      viewers: [
        viewerSessionJson(name: 'list', tty: 'ttys010', ttyLeader: 10),
        viewerSessionJson(name: 'list before', tty: 'ttys010', ttyLeader: 9),
        viewerSessionJson(name: 'list elsewhere', tty: 'ttys011', ttyLeader: 11),
        viewerSessionJson(name: 'list untold', tty: 'ttys010'),
      ],
    ),
  );

  test('a row of before a terminal was opened is in no terminal', () {
    final rows = said().onTerminals(const {'ttys010': 10});
    expect(
      {for (final row in rows.agents) row.id: (row.tty, row.ttyLeader)},
      {
        'ours': ('ttys010', 10),
        'before': (null, null),
        'elsewhere': ('ttys011', 11),
        'untold': ('ttys010', null),
        'nowhere': (null, null),
      },
    );
    expect(
      [for (final viewer in rows.viewers) viewer.name],
      ['list', 'list elsewhere', 'list untold'],
    );
  });

  test('a snapshot with nobody of before is itself', () {
    final snapshot = said();
    expect(snapshot.onTerminals(const {}), same(snapshot));
    expect(snapshot.onTerminals(const {'ttys099': 1}), same(snapshot));
  });

  // A field left out of the copy would go back to its default for the
  // moments a terminal changes hands, and nothing would say so.
  test('the copy carries every field of the snapshot', () {
    final source = File('lib/core/model/snapshot.dart').readAsStringSync();
    final start = source.indexOf('  const Snapshot({');
    final fields = RegExp(r'this\.(\w+)')
        .allMatches(source.substring(start, source.indexOf('});', start)));
    final copy = source.indexOf('    return Snapshot(');
    final body = source.substring(copy, source.indexOf('\n    );', copy));
    expect(fields, hasLength(greaterThan(20)));
    for (final field in fields) {
      expect(body, contains('      ${field[1]}: '));
    }
  });
}
