import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/rate_limits.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The limits of each login as the snapshot carries them. A helper that
/// predates them sends none, and an entry this build cannot read costs that
/// entry only.
void main() {
  Map<String, Object?> window(Object? percentage, [String? resetsAt]) => {
    'used_percentage': percentage,
    'resets_at': ?resetsAt,
  };

  test('a snapshot without limits reads as none', () {
    expect(Snapshot.fromJson(snapshotJson()).rateLimits, isEmpty);
  });

  test('an entry is read window by window', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson(
        rateLimits: [
          {
            'account_slot': 'c1',
            'five_hour': window(32, '2026-12-03T18:00:00Z'),
            'received_at': '2026-12-03T13:00:00Z',
          },
          {'received_at': '2026-12-03T13:00:01Z'},
        ],
      ),
    );

    expect(snapshot.rateLimits, hasLength(2));
    final first = snapshot.rateLimits.first;
    expect(first.accountSlot, 'c1');
    expect(first.windows, {
      RateLimitWindowKind.fiveHour: RateLimitWindow(
        usedPercentage: 32,
        resetsAt: DateTime.utc(2026, 12, 3, 18),
      ),
    });
    expect(first.receivedAt, DateTime.utc(2026, 12, 3, 13));
    // The shared login, with no window the helper heard.
    expect(snapshot.rateLimits.last.accountSlot, isNull);
    expect(snapshot.rateLimits.last.windows, isEmpty);
  });

  test('a window without its reset is left out, not the entry', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson(
        rateLimits: [
          {
            'account_slot': 'c1',
            'five_hour': window(32.5),
            'seven_day': window(10, '2026-12-08T00:00:00Z'),
            'received_at': '2026-12-03T13:00:00Z',
          },
        ],
      ),
    );

    expect(snapshot.rateLimits.single.windows.keys, [
      RateLimitWindowKind.sevenDay,
    ]);
  });

  test('an entry this build cannot read is left out of the snapshot', () {
    final snapshot = Snapshot.fromJson(
      snapshotJson(
        rateLimits: [
          'not an object',
          {'account_slot': 'c1'},
          {'account_slot': 7, 'received_at': '2026-12-03T13:00:00Z'},
          {
            'account_slot': 'c2',
            'seven_day': window(10, '2026-12-08T00:00:00Z'),
            'received_at': '2026-12-03T13:00:00Z',
          },
        ],
      ),
    );

    expect(snapshot.rateLimits.map((entry) => entry.accountSlot), ['c2']);
  });
}
