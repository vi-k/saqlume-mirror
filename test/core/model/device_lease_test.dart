import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The phone leases as the snapshot carries them: who holds which phone until
/// when, what the holder declared it would touch, and who waits behind it.
/// See `docs/records/2026-11-04-device-lease-design.md`, «Панель».
void main() {
  Map<String, Object?> session({
    String vendor = 'codex',
    String? name = 'TT-2356 team_logger',
    String? cwd = '~/development/my/saqlume',
    String? rowId = 'codex-42-1755648000',
    bool live = true,
  }) => {
    'kind': 'session',
    'vendor': vendor,
    'name': ?name,
    'cwd': ?cwd,
    'row_id': ?rowId,
    'live': live,
  };

  Map<String, Object?> lease({
    String device = 'R5CX61HDS1H',
    String platform = 'android',
    Map<String, Object?>? holder,
    String until = '2026-08-20T04:00:00Z',
    List<Object?> apps = const ['com.example.app'],
    List<Object?> waiting = const [],
  }) => {
    'device': device,
    'platform': platform,
    'holder': holder ?? session(),
    'until': until,
    'apps': apps,
    'waiting': waiting,
  };

  Snapshot snapshotWith(List<Object?> leases) =>
      Snapshot.fromJson(snapshotJson()..['device_leases'] = leases);

  test('a session holds a phone under its name, folder and row', () {
    final read = DeviceLease.fromJson(lease());

    expect(read.device, 'R5CX61HDS1H');
    expect(read.platform, 'android');
    expect(read.until, DateTime.utc(2026, 8, 20, 4));
    expect(read.apps, ['com.example.app']);
    expect(read.waiting, isEmpty);
    final holder = read.holder as SessionHolder;
    expect(holder.vendor, 'codex');
    expect(holder.name, 'TT-2356 team_logger');
    expect(holder.cwd, '~/development/my/saqlume');
    expect(holder.rowId, 'codex-42-1755648000');
    expect(holder.live, isTrue);
    expect(read.title, isNull);
  });

  test('a lease names its phone as the helper last listed it', () {
    final read = DeviceLease.fromJson(lease()..['title'] = 'Galaxy A55 5G');

    expect(read.title, 'Galaxy A55 5G');
  });

  test('the owner holds a phone as himself and nobody else', () {
    final read = DeviceLease.fromJson(
      lease(
        device: '00008110-001600DE0E0B801E',
        platform: 'ios',
        holder: const {'kind': 'owner'},
        apps: const [],
      ),
    );

    expect(read.holder, isA<OwnerHolder>());
    expect(read.platform, 'ios');
    expect(read.apps, isEmpty);
  });

  /// A lease stands until it runs out even when the session that took it is
  /// gone; the helper then has no row, name or folder to give it.
  test('a session that ended still holds, and says it ended', () {
    final read = DeviceLease.fromJson(
      lease(
        holder: session(vendor: 'claude', name: null, cwd: null, rowId: null)
          ..['live'] = false,
      ),
    );

    final holder = read.holder as SessionHolder;
    expect(holder.vendor, 'claude');
    expect(holder.name, isNull);
    expect(holder.cwd, isNull);
    expect(holder.rowId, isNull);
    expect(holder.live, isFalse);
  });

  test('a hand-over under way says to whom and by when', () {
    final toOwner = DeviceLease.fromJson(
      lease()..['handover'] = {'to': 'owner', 'until': '2026-08-20T03:05:00Z'},
    );
    final toQueue = DeviceLease.fromJson(
      lease()..['handover'] = {'to': 'queue', 'until': '2026-08-20T03:05:00Z'},
    );

    expect(toOwner.handover?.to, HandoverTarget.owner);
    expect(toOwner.handover?.until, DateTime.utc(2026, 8, 20, 3, 5));
    expect(toQueue.handover?.to, HandoverTarget.queue);
    expect(DeviceLease.fromJson(lease()).handover, isNull);
  });

  /// A hand-over is the owner's own press, drawn on the lease: one this
  /// build cannot read leaves the lease drawn without it, not undrawn.
  /// Task 468.
  test('a phone given from the queue says it is not taken yet', () {
    final given = DeviceLease.fromJson(lease()..['claim'] = true);
    expect(given.claim, isTrue);
    expect(given, isNot(DeviceLease.fromJson(lease())));
    for (final other in [null, false, 'yes']) {
      final read = DeviceLease.fromJson(lease()..['claim'] = other);
      expect(read.claim, isFalse, reason: '$other');
    }
  });

  test('a hand-over that cannot be read leaves the lease standing', () {
    for (final handover in <Object?>[
      null,
      {'to': 'someone', 'until': '2026-08-20T03:05:00Z'},
      {'to': 'owner'},
      {'to': 'owner', 'until': 'soon'},
      'owner',
    ]) {
      final read = DeviceLease.fromJson(lease()..['handover'] = handover);
      expect(read.handover, isNull, reason: '$handover');
      expect(read.device, 'R5CX61HDS1H');
    }
  });

  test('the queue keeps its order and each waiter its term', () {
    final read = DeviceLease.fromJson(
      lease(
        waiting: [
          {
            'holder': session(vendor: 'claude', name: 'first'),
            'until': '2026-08-20T01:00:00Z',
          },
          {
            'holder': session(name: 'second', live: false),
            'until': '2026-08-20T00:30:00Z',
          },
        ],
      ),
    );

    expect(read.waiting.map((w) => (w.holder as SessionHolder).name), [
      'first',
      'second',
    ]);
    expect(read.waiting.first.until, DateTime.utc(2026, 8, 20, 1));
    expect((read.waiting.last.holder as SessionHolder).live, isFalse);
  });

  /// A newer helper may name a holder this build has no case for. The lease
  /// is then not drawn, rather than drawn as somebody it is not, and nothing
  /// else in the snapshot is lost over it.
  test('a waiter for any of several names them, in its order', () {
    Map<String, Object?> place(Object? among) => {
      'holder': session(),
      'until': '2026-08-20T01:00:00Z',
      'among': ?among,
    };
    List<String> among(Object? sent) =>
        DeviceLease.fromJson(lease(waiting: [place(sent)]))
            .waiting
            .single
            .among;

    expect(among(['bench', 'iPhone 17']), ['bench', 'iPhone 17']);
    expect(among(null), isEmpty, reason: 'one device, or an older helper');
    expect(among('bench'), isEmpty);
    expect(among(['bench', 7]), ['bench']);
  });

  group('the line for a device that is not there', () {
    Map<String, Object?> queue({
      String device = 'SEVENTEEN',
      Object? off = true,
      Object? waiting = const <Object?>[],
    }) => {
      'device': device,
      'title': 'iPhone 17',
      'platform': 'ios',
      'off': off,
      'waiting': waiting,
    };
    Map<String, DeviceQueue> read(Object? queues) =>
        Snapshot.fromJson(snapshotJson()..['device_queues'] = queues)
            .deviceQueues;

    test('is read by its device, with who waits', () {
      final read_ = read([
        queue(
          waiting: [
            {
              'holder': session(),
              'until': '2026-08-20T01:00:00Z',
              'among': ['bench', 'iPhone 17'],
            },
            {
              'holder': {'kind': 'nobody'},
              'until': '2026-08-20T01:00:00Z',
            },
          ],
        ),
        queue(device: 'PHONE', off: false),
      ]);
      expect(read_.keys, ['SEVENTEEN', 'PHONE']);
      final off = read_['SEVENTEEN']!;
      expect((off.title, off.platform, off.off), ('iPhone 17', 'ios', true));
      expect(off.waiting.single.among, ['bench', 'iPhone 17']);
      expect(read_['PHONE']!.off, isFalse);
    });

    test('that cannot be read is passed over, the rest stand', () {
      expect(
        read([
          queue(waiting: null),
          7,
          {'device': 'x'},
          queue(device: 'y'),
        ]).keys,
        ['y'],
      );
      expect(read('none'), isEmpty);
      expect(Snapshot.fromJson(snapshotJson()).deviceQueues, isEmpty);
    });
  });

  test('a holder of a kind this build cannot name is passed over', () {
    final snapshot = snapshotWith([
      lease(device: 'A', holder: const {'kind': 'robot'}),
      lease(device: 'B'),
    ]);

    expect(snapshot.deviceLeases.keys, ['B']);
  });

  test('a lease that cannot be read is passed over, the rest stand', () {
    final snapshot = snapshotWith([
      'R5CX61HDS1H',
      lease(device: 'A')..remove('until'),
      lease(device: 'B', until: 'tomorrow'),
      lease(device: 'C', apps: const [7]),
      lease(device: 'D', holder: session()..remove('live')),
      lease(device: 'E')..remove('device'),
      lease(device: 'F'),
    ]);

    expect(snapshot.deviceLeases.keys, ['F']);
  });

  /// A waiter is one place in the line, not the lease: one this build cannot
  /// name leaves the line one shorter, and the phone is still drawn as held.
  test('a waiter of a kind this build cannot name leaves the line', () {
    final read = DeviceLease.fromJson(
      lease(
        waiting: [
          {
            'holder': const {'kind': 'robot'},
            'until': '2026-08-20T01:00:00Z',
          },
          {'holder': session(name: 'kept'), 'until': '2026-08-20T01:00:00Z'},
        ],
      ),
    );

    expect(read.waiting.map((w) => (w.holder as SessionHolder).name), ['kept']);
  });

  /// And one of a kind it can name but cannot read — a session without its
  /// `live`, a term that is no time, an entry that is no object — goes the
  /// same way: the line is one shorter and the lease is still there.
  test('a broken waiter of a known kind leaves the line, not the lease', () {
    final read = DeviceLease.tryFromJson(
      lease(
        waiting: [
          {
            'holder': const {'kind': 'session', 'vendor': 'codex'},
            'until': '2026-08-20T01:00:00Z',
          },
          {'holder': session(name: 'late'), 'until': 'soon'},
          'not a waiter',
          {'holder': session(name: 'kept'), 'until': '2026-08-20T01:00:00Z'},
        ],
      ),
    );

    expect(read, isNotNull);
    expect(read!.holder, isA<SessionHolder>());
    expect(read.waiting.map((w) => (w.holder as SessionHolder).name), ['kept']);
  });

  test('the leases are found by the phone they are on', () {
    final snapshot = snapshotWith([
      lease(device: 'R5CX61HDS1H'),
      lease(
        device: '00008110-001600DE0E0B801E',
        platform: 'ios',
        holder: const {'kind': 'owner'},
      ),
    ]);

    expect(snapshot.deviceLeases['R5CX61HDS1H']!.holder, isA<SessionHolder>());
    expect(
      snapshot.deviceLeases['00008110-001600DE0E0B801E']!.holder,
      isA<OwnerHolder>(),
    );
    expect(() => snapshot.deviceLeases.clear(), throwsUnsupportedError);
    expect(
      () => snapshot.deviceLeases['R5CX61HDS1H']!.apps.clear(),
      throwsUnsupportedError,
    );
  });

  /// A helper older than the lease sends none, and every phone is free.
  test('a snapshot without leases has none', () {
    final before = Snapshot.fromJson(snapshotJson()..remove('device_leases'));
    final odd = Snapshot.fromJson(snapshotJson()..['device_leases'] = 'none');

    expect(before.deviceLeases, isEmpty);
    expect(odd.deviceLeases, isEmpty);
  });

  Map<String, Object?> entry({
    String device = 'R5CX61HDS1H',
    String at = '2026-08-20T00:10:00Z',
    String what = 'adb install',
    Object? app = 'com.other.app',
    Map<String, Object?>? holder,
  }) => {
    'device': device,
    'platform': 'android',
    'at': at,
    'what': what,
    'app': app,
    'holder': holder ?? session(),
  };

  Snapshot snapshotWithJournal(Object? journal) =>
      Snapshot.fromJson(snapshotJson()..['device_lease_journal'] = journal);

  test('a journal entry is read with its moment, command and holder', () {
    final read = DeviceLeaseJournalEntry.fromJson(entry());

    expect(read.device, 'R5CX61HDS1H');
    expect(read.platform, 'android');
    expect(read.at, DateTime.utc(2026, 8, 20, 0, 10));
    expect(read.what, 'adb install');
    expect(read.app, 'com.other.app');
    expect((read.holder as SessionHolder).name, 'TT-2356 team_logger');
  });

  test('a journal entry may name no application', () {
    final read = DeviceLeaseJournalEntry.fromJson(entry(app: null));

    expect(read.app, isNull);
  });

  test('a journal entry the owner made has the owner for a holder', () {
    final read = DeviceLeaseJournalEntry.fromJson(
      entry(holder: {'kind': 'owner'}),
    );

    expect(read.holder, isA<OwnerHolder>());
  });

  test('a journal entry that cannot be read is passed over', () {
    final snapshot = snapshotWithJournal([
      entry(what: 'first'),
      {'device': 'R5CX61HDS1H'},
      'nonsense',
      entry(at: 'yesterday'),
      entry(holder: {'kind': 'robot'}),
      entry(what: 'last'),
    ]);

    expect(snapshot.deviceLeaseJournal.map((e) => e.what), ['first', 'last']);
    expect(() => snapshot.deviceLeaseJournal.clear(), throwsUnsupportedError);
  });

  /// A helper older than the journal sends none.
  test('a snapshot without a journal has none', () {
    final before = Snapshot.fromJson(
      snapshotJson()..remove('device_lease_journal'),
    );

    expect(before.deviceLeaseJournal, isEmpty);
    expect(snapshotWithJournal('none').deviceLeaseJournal, isEmpty);
  });
}
