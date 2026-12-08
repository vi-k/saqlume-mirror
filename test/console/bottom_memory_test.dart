import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/bottom_memory.dart';

/// The host's defaults, as one string.
final class _Store implements BottomStore {
  _Store([this.text]);

  String? text;
  var reads = 0;
  final writes = <String>[];
  Object? readFails;

  @override
  Future<String?> read() async {
    reads++;
    if (readFails case final failure?) throw failure;
    return text;
  }

  @override
  Future<void> write(String memory) async {
    writes.add(memory);
    text = memory;
  }
}

String _job(int n) => n.toRadixString(16).padLeft(8, '0');

final _start = DateTime.utc(2026, 10, 20, 9);

void main() {
  test('a job never seen is closed at a third', () async {
    final memory = await BottomMemory.load(_Store(), jobExists: (_) => true);

    expect(memory.of(_job(1)), const BottomPlace(open: false, share: 1 / 3));
  });

  test('a remembered job comes back after load closed, at its share', () async {
    final store = _Store();
    final first = await BottomMemory.load(store, jobExists: (_) => true);

    first.remember(_job(1), open: true, share: 0.5);
    await pumpEventQueue();
    final second = await BottomMemory.load(store, jobExists: (_) => true);

    expect(second.of(_job(1)), const BottomPlace(open: false, share: 0.5));
    final written = jsonDecode(store.writes.last) as Map<String, Object?>;
    final jobs = written['jobs']! as Map<String, Object?>;
    expect(jobs[_job(1)], containsPair('open', true));
    expect(jobs[_job(1)], containsPair('share', 0.5));
    expect(jobs[_job(1)], contains('at'));
  });

  // «терминал тоже переведи на строки» (the owner, 2026-12-02).
  test(
    'its rows are kept, written and read back; none, at its share',
    () async {
      final store = _Store();
      final first = await BottomMemory.load(store, jobExists: (_) => true);

      first.remember(_job(1), open: true, share: 0.4, lines: 12);
      first.remember(_job(2), share: 0.3);
      await pumpEventQueue();
      final second = await BottomMemory.load(store, jobExists: (_) => true);

      expect(
        second.of(_job(1)),
        const BottomPlace(open: false, share: 0.4, lines: 12),
      );
      expect(second.of(_job(2)).lines, isNull);
      final written = jsonDecode(store.writes.last) as Map<String, Object?>;
      final jobs = written['jobs']! as Map<String, Object?>;
      expect(jobs[_job(1)], containsPair('lines', 12));
      expect(jobs[_job(2)], isNot(contains('lines')));

      // In rows of 17 under 340: twelve of them, whatever its share.
      final place = second.of(_job(1));
      expect(place.shareIn(340, 17), closeTo((12 * 17 + 0.01) / 340, 1e-9));
      // No higher than a terminal goes.
      expect(place.shareIn(100, 17), BottomMemory.mostShare);
      expect(second.of(_job(2)).shareIn(340, 17), 0.3);
    },
  );

  test('rows that are no count in the store are none', () async {
    final at = _start.toIso8601String();
    final store = _Store(
      jsonEncode({
        'jobs': {
          _job(1): {'open': true, 'share': 0.4, 'lines': 0, 'at': at},
          _job(2): {'open': true, 'share': 0.4, 'lines': '9', 'at': at},
          _job(3): {'open': true, 'share': 0.4, 'lines': 2.5, 'at': at},
        },
      }),
    );
    final memory = await BottomMemory.load(store, jobExists: (_) => true);

    for (final job in [_job(1), _job(2), _job(3)]) {
      expect(memory.of(job), const BottomPlace(open: false, share: 0.4));
    }
  });

  test('what is not said is kept', () async {
    final memory = await BottomMemory.load(_Store(), jobExists: (_) => true);

    memory.remember(_job(1), share: 0.6);
    expect(memory.of(_job(1)), const BottomPlace(open: false, share: 0.6));
    memory.remember(_job(1), open: true);
    expect(memory.of(_job(1)), const BottomPlace(open: true, share: 0.6));
  });

  test('share is held between 0.15 and 0.85', () async {
    final memory = await BottomMemory.load(_Store(), jobExists: (_) => true);

    memory.remember(_job(1), share: 0.01);
    expect(memory.of(_job(1)).share, 0.15);
    memory.remember(_job(1), share: 0.99);
    expect(memory.of(_job(1)).share, 0.85);
  });

  test('a share out of bounds in the store is held too', () async {
    final store = _Store(
      jsonEncode({
        'jobs': {
          _job(1): {'open': true, 'share': 3, 'at': _start.toIso8601String()},
        },
      }),
    );
    final memory = await BottomMemory.load(store, jobExists: (_) => true);

    expect(memory.of(_job(1)), const BottomPlace(open: false, share: 0.85));
  });

  test('the oldest past two hundred are forgotten', () async {
    var now = _start;
    final store = _Store();
    final memory = await BottomMemory.load(
      store,
      jobExists: (_) => true,
      clock: () => now,
    );

    for (var n = 0; n <= BottomMemory.keptJobs; n++) {
      now = now.add(const Duration(minutes: 1));
      memory.remember(_job(n), open: true);
    }
    await pumpEventQueue();

    expect(memory.of(_job(0)).open, isFalse);
    expect(memory.of(_job(1)).open, isTrue);
    expect(memory.of(_job(BottomMemory.keptJobs)).open, isTrue);
    final jobs =
        (jsonDecode(store.writes.last) as Map<String, Object?>)['jobs']!
            as Map<String, Object?>;
    expect(jobs, hasLength(BottomMemory.keptJobs));
    expect(jobs, isNot(contains(_job(0))));
  });

  test('jobs Claude Code no longer keeps are dropped on load', () async {
    final store = _Store(
      jsonEncode({
        'jobs': {
          for (final n in [1, 2])
            _job(n): {
              'open': true,
              'share': 0.5,
              'at': _start.toIso8601String(),
            },
        },
      }),
    );

    final memory = await BottomMemory.load(
      store,
      jobExists: (job) => job == _job(1),
    );

    expect(memory.of(_job(1)).share, 0.5);
    expect(memory.of(_job(2)).share, BottomMemory.defaultShare);
  });

  test('a terminal of the window codex was in comes back while the window '
      'keeps it', () async {
    final at = _start.toIso8601String();
    final store = _Store(
      jsonEncode({
        'jobs': {
          't0000aaaa': {'open': true, 'share': 0.5, 'todo': true, 'at': at},
          't0000bbbb': {'open': true, 'share': 0.5, 'at': at},
        },
      }),
    );

    final memory = await BottomMemory.load(
      store,
      jobExists: (job) => job == 't0000aaaa',
    );

    expect(memory.of('t0000aaaa'), const BottomPlace(open: false, share: 0.5));
    expect(memory.of('t0000bbbb').share, BottomMemory.defaultShare);
  });

  test('a memory that does not read is an empty one', () async {
    for (final text in [null, '', 'garbage', '[]', '{"jobs": 5}']) {
      final memory = await BottomMemory.load(
        _Store(text),
        jobExists: (_) => true,
      );
      expect(memory.of(_job(1)), const BottomPlace(open: false, share: 1 / 3));
    }
    final failing = _Store()..readFails = Exception('no host');
    final memory = await BottomMemory.load(failing, jobExists: (_) => true);
    expect(memory.of(_job(1)).open, isFalse);
  });

  test('an entry of another shape or name is dropped', () async {
    final at = _start.toIso8601String();
    final store = _Store(
      jsonEncode({
        'jobs': {
          _job(1): {'open': 'yes', 'share': 0.6, 'at': at},
          _job(2): {'open': true, 'share': '0.6', 'at': at},
          _job(3): {'open': true, 'share': 0.6, 'at': 'then'},
          '../../etc': {'open': true, 'share': 0.6, 'at': at},
          _job(4): {'open': true, 'share': 0.6, 'at': at},
        },
      }),
    );
    final asked = <String>[];

    final memory = await BottomMemory.load(
      store,
      jobExists: (job) {
        asked.add(job);
        return true;
      },
    );

    for (final n in [1, 2, 3]) {
      expect(
        memory.of(_job(n)).share,
        BottomMemory.defaultShare,
        reason: _job(n),
      );
    }
    expect(memory.of(_job(4)).share, 0.6);
    expect(asked, isNot(contains('../../etc')));
  });

  test('a change is heard by the views', () async {
    final memory = await BottomMemory.load(_Store(), jobExists: (_) => true);
    var heard = 0;
    memory.addListener(() => heard++);

    memory.remember(_job(1), open: true);

    expect(heard, 1);
  });

  test('a store that does not write keeps the memory of this run', () async {
    final store = _FailingWrites();
    final memory = await BottomMemory.load(store, jobExists: (_) => true);

    memory.remember(_job(1), open: true);
    await pumpEventQueue();

    expect(memory.of(_job(1)).open, isTrue);
  });

  test(
    'the todo of a build with the console\'s panel is written no more',
    () async {
      final store = _Store(
        jsonEncode({
          'jobs': {
            _job(1): {
              'open': true,
              'share': 0.5,
              'todo': true,
              'at': _start.toIso8601String(),
            },
          },
        }),
      );
      final memory = await BottomMemory.load(store, jobExists: (_) => true);

      memory.remember(_job(1), open: true);
      await pumpEventQueue();

      expect(memory.of(_job(1)), const BottomPlace(open: true, share: 0.5));
      final written = jsonDecode(store.writes.single) as Map;
      expect((written['jobs'] as Map)[_job(1)], isNot(contains('todo')));
    },
  );
}

final class _FailingWrites implements BottomStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String memory) async => throw Exception('refused');
}
