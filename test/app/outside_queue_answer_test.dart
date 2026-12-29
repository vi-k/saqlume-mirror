import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/outside_queue_answer.dart';

void main() {
  /// As `cluster list --json` printed it on 2026-12-29.
  const whole = '''
{"saqlume_queue": 1,
 "places": [{"name": "mac", "busy": true}, {"name": "mac2", "busy": true}],
 "running": [
  {"id": "90", "title": "another's", "place": "mac"},
  {"id": "98", "title": "sleep 12", "place": "mac2",
   "sent": "2026-12-29T05:32:15Z", "folder": "/Users/me/p",
   "session": {"agent": "claude", "id": "7f65", "name": "sq#604"}}],
 "waiting": [{"id": "99", "title": "a\\nb", "place": null}, {"id": "100", "title": "c"}],
 "more_waiting": false}''';

  Map<String, Object?> least() => {
    'saqlume_queue': 1,
    'running': <Object?>[],
    'waiting': <Object?>[],
  };
  OutsideAnswer read(Map<String, Object?> json) =>
      OutsideAnswer.read(jsonEncode(json));

  test('a whole answer', () {
    final answer = OutsideAnswer.read(whole);
    expect(answer.running.map((job) => job.id), ['90', '98']);
    final job = answer.running.last;
    expect(job.sent, DateTime.utc(2026, 12, 29, 5, 32, 15));
    expect((job.folder, job.place), ('/Users/me/p', 'mac2'));
    expect(
      (job.session?.agent, job.session?.id, job.session?.name),
      ('claude', '7f65', 'sq#604'),
    );
    expect(answer.waiting.map((job) => job.title), ['a␊b', 'c']);
    expect(answer.waiting.map((job) => job.anyPlace), [true, false]);
    expect(
      (answer.empty, answer.cut, answer.moreWaiting),
      (false, false, false),
    );
    expect(answer.takenUnnamed, isEmpty);
  });

  test('the least there may be, and a key of a later day', () {
    expect(read(least()).empty, isTrue);
    expect(read({...least(), 'later': 3, 'places': null}).empty, isTrue);
    expect(read({...least(), 'more_waiting': true}).empty, isFalse);
  });

  test('the waiting are numbered where their order is told and whole', () {
    for (final (said, numbered) in [
      (<String, Object?>{}, true),
      ({'in_order': true}, true),
      ({'in_order': false}, false),
      ({'more_waiting': true}, false),
      ({'more_waiting': true, 'in_order': true}, false),
    ]) {
      expect(read({...least(), ...said}).numbered, numbered, reason: '$said');
    }
    expect(read({...least(), 'in_order': false}).empty, isTrue);
  });

  test('a place taken by nobody knows what', () {
    final answer = read({
      ...least(),
      'places': [
        {'name': 'mac', 'busy': true},
        {'name': 'mac2', 'busy': false},
      ],
    });
    expect(answer.empty, isTrue);
    expect(answer.takenUnnamed, ['mac']);
  });

  test('more than is shown is cut and said', () {
    List<Object?> jobs(int count, String title) => [
      for (var at = 0; at < count; at++) {'id': '$at', 'title': title},
    ];
    final answer = read({
      ...least(),
      'running': jobs(150, 'r' * 600),
      'waiting': jobs(150, 'w'),
    });
    expect((answer.running.length, answer.waiting.length), (150, 50));
    expect(answer.cut, isTrue);
    expect((answer.runningInAll, answer.waitingInAll), (150, 150));
    expect(answer.running.first.title, '${'r' * 500}…');
  });

  test('what is hidden in the words is shown', () {
    final answer = read({
      ...least(),
      'running': [
        {'id': '1', 'title': 'a\u202Eb', 'place': 'm\u200B'},
      ],
    });
    expect(answer.running.single.title, r'a\u{202E}b');
    expect(answer.running.single.place, r'm\u{200B}');
  });

  Map<String, Object?> job(Map<String, Object?> more) => {
    ...least(),
    'running': [
      {'id': '1', 'title': 't'},
      {'id': '2', 'title': 't', ...more},
    ],
  };
  for (final (json, path, need) in [
    ({...least(), 'saqlume_queue': 2}, 'saqlume_queue', OutsideNeed.version),
    (<String, Object?>{'running': 1}, 'saqlume_queue', OutsideNeed.version),
    ({...least(), 'running': null}, 'running', OutsideNeed.list),
    ({...least(), 'waiting': 'x'}, 'waiting', OutsideNeed.list),
    ({...least(), 'places': 'x'}, 'places', OutsideNeed.list),
    ({...least(), 'more_waiting': 1}, 'more_waiting', OutsideNeed.flag),
    ({...least(), 'in_order': 'no'}, 'in_order', OutsideNeed.flag),
    (
      {
        ...least(),
        'places': [
          {'name': 'm'},
        ],
      },
      'places[0].busy',
      OutsideNeed.flag,
    ),
    (
      {
        ...least(),
        'waiting': ['x'],
      },
      'waiting[0]',
      OutsideNeed.object,
    ),
    (job({'title': 3}), 'running[1].title', OutsideNeed.text),
    (job({'title': ' '}), 'running[1].title', OutsideNeed.text),
    (job({'id': null}), 'running[1].id', OutsideNeed.text),
    (job({'place': 4}), 'running[1].place', OutsideNeed.text),
    (job({'folder': 4}), 'running[1].folder', OutsideNeed.text),
    (job({'sent': 'today'}), 'running[1].sent', OutsideNeed.time),
    (job({'sent': '2026-12-29T05:32:15'}), 'running[1].sent', OutsideNeed.time),
    (job({'session': 'x'}), 'running[1].session', OutsideNeed.object),
    (
      job({
        'session': {'agent': 'claude'},
      }),
      'running[1].session.id',
      OutsideNeed.text,
    ),
  ]) {
    test('$path is told: ${need.name}', () {
      expect(() => read(json), throwsA(OutsideShapeFault(path, need)));
    });
  }

  test('what is not JSON is told by its line', () {
    expect(
      () => OutsideAnswer.read('{"a": 1,\n oops}'),
      throwsA(const OutsideShapeFault.notJson(2)),
    );
    expect(
      () => OutsideAnswer.read(''),
      throwsA(const OutsideShapeFault.notJson(1)),
    );
    expect(
      () => OutsideAnswer.read('[]'),
      throwsA(const OutsideShapeFault('', OutsideNeed.object)),
    );
  });
}
