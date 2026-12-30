import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/project_queue.dart';
import 'package:saqlume/core/model/snapshot.dart';

import '../../support/snapshot_fixtures.dart';

/// The projects' queues and what sessions ask about them as the window reads
/// them (task 544): softly, as the desk of the heavy runs.
void main() {
  Snapshot read({List<Object?>? queues, List<Object?>? proposals}) =>
      Snapshot.fromJson(
        snapshotJson(queues: queues, queueProposals: proposals),
      );

  test('a helper that shows no queues is told from one that has none', () {
    expect(read().queues, isNull);
    expect(read(queues: []).queues, isEmpty);
    expect(read().queueProposals, isEmpty);
  });

  test('a queue is read with its desk and what allowed it', () {
    final queue = read(
      queues: [
        queueJson(
          held: true,
          waiting: [
            {
              'token': 'w1',
              'position': 1,
              'cwd': '/p/app',
              'label': 'land.sh',
              'command': ['scripts/land.sh'],
              'since': fixedCapturedAt,
            },
          ],
        ),
      ],
    ).queues!.single;
    expect(queue.project, '/p/app');
    expect(queue.name, 'landing');
    expect(queue.purpose, 'Вливание в main, по одному');
    expect(queue.allowed.words, 'да, заводи');
    expect(queue.allowed.sessionName, 'app-12');
    expect(queue.desk.held, isTrue);
    expect(queue.desk.waiting.single.label, 'land.sh');
    expect(queue.busy, isTrue);
  });

  test('one allowed by a press has no words, and an empty one is not busy', () {
    final queue = read(queues: [queueJson(words: null, sessionName: null)])
        .queues!
        .single;
    expect(queue.allowed.words, isNull);
    expect(queue.allowed.sessionName, isNull);
    expect(queue.busy, isFalse);
  });

  test('a place taken past the helper makes a queue busy', () {
    final queue = read(
      queues: [
        queueJson(
          outside: [
            {'place': 1},
          ],
        ),
      ],
    ).queues!.single;
    expect(queue.busy, isTrue);
  });

  test('a queue that cannot be read is left out, the rest stand', () {
    final got = read(
      queues: [
        queueJson(name: 'one')..remove('purpose'),
        queueJson(name: 'two')..remove('desk'),
        7,
        queueJson(name: 'three'),
      ],
    ).queues!;
    expect(got.map((queue) => queue.name), ['three']);
  });

  test('equal queues are equal, others are not', () {
    ProjectQueue one(Map<String, Object?> json) =>
        ProjectQueue.tryFromJson(json)!;
    expect(one(queueJson()), one(queueJson()));
    expect(one(queueJson()).hashCode, one(queueJson()).hashCode);
    for (final other in [
      queueJson(project: '/p/other'),
      queueJson(name: 'other'),
      queueJson(purpose: 'other'),
      queueJson(words: null),
      queueJson(held: true),
    ]) {
      expect(one(queueJson()), isNot(one(other)));
    }
    expect(queueId('/p/app', 'a'), isNot(queueId('/p/ap', 'pa')));
  });

  test('a proposal is read with what the queue was', () {
    final asked = read(
      proposals: [
        queueProposalJson(
          kind: 'change',
          places: 2,
          placesWas: 1,
          purposeWas: 'Вливание',
          session: 'claude-1',
        ),
        queueProposalJson(
          id: 'ask-2',
          kind: 'remove',
          places: null,
          purpose: null,
          placesWas: 1,
          purposeWas: 'Вливание',
          sessionName: null,
          foreign: true,
        ),
      ],
    ).queueProposals;
    expect(asked.first.kind, QueueProposalKind.change);
    expect(asked.first.places, 2);
    expect(asked.first.placesWas, 1);
    expect(asked.first.purposeWas, 'Вливание');
    expect(asked.first.session, 'claude-1');
    expect(asked.first.foreign, isFalse);
    expect(asked.last.kind, QueueProposalKind.remove);
    expect(asked.last.places, isNull);
    expect(asked.last.foreign, isTrue);
  });

  test('a proposal of the project\'s file is not one of a session', () {
    final asked = read(
      proposals: [
        queueProposalJson(sessionName: null, fromFile: true),
        queueProposalJson(sessionName: null),
      ],
    ).queueProposals;
    expect([for (final one in asked) one.fromFile], [true, false]);
    expect(asked.first, isNot(asked.last));
  });

  test('a proposal that does not say what it would do is not shown', () {
    final asked = read(
      proposals: [
        queueProposalJson(kind: 'rename'),
        queueProposalJson(places: null),
        queueProposalJson(purpose: null),
        queueProposalJson()..remove('id'),
        queueProposalJson(id: 'good'),
      ],
    ).queueProposals;
    expect(asked.map((proposal) => proposal.id), ['good']);
  });

  group('landings', () {
    test('stand in the queues of branches, one of which says how', () {
      final queues = read(
        queues: [
          queueJson(name: '@main', landing: landingJson()),
          queueJson(name: '@epic/checkout'),
          queueJson(name: 'server'),
        ],
      ).queues!;
      expect(queues.map((queue) => queue.branch), [
        'main',
        'epic/checkout',
        null,
      ]);
      expect(queues.map((queue) => queue.title), [
        'main',
        'epic/checkout',
        'server',
      ]);
      expect(
        queues.first.landing,
        const LandingRule(
          into: 'main',
          by: LandingWay.rebase,
          check: 'scripts/quick_check.sh',
        ),
      );
      expect(queues[1].landing, isNull);
      expect(queues.first.withDesk(queues.last.desk).landing, isNotNull);
    });

    test('of a way this build does not know are not shown as others', () {
      final all = read(
        queues: [
          queueJson(
            name: '@main',
            landing: landingJson(by: 'squash'),
          ),
          queueJson(name: '@dev'),
        ],
        proposals: [
          queueProposalJson(
            name: '@',
            places: null,
            purpose: null,
            landing: landingJson(by: 'squash'),
          ),
        ],
      );
      expect(all.queues!.map((queue) => queue.name), ['@dev']);
      expect(all.queueProposals, isEmpty);
    });

    test('go first: the default branch, the others by name, then the rest', () {
      final queues = read(
        queues: [
          queueJson(name: 'server'),
          queueJson(name: '@zeta'),
          queueJson(name: 'deploy'),
          queueJson(name: '@alpha'),
          queueJson(name: '@main', landing: landingJson()),
          queueJson(name: '@main', project: '/p/other'),
        ],
      ).queues;
      expect(queuesInOrder(queues, '/p/app').map((queue) => queue.name), [
        '@main',
        '@alpha',
        '@zeta',
        'server',
        'deploy',
      ]);
      expect(queuesInOrder(null, '/p/app'), isEmpty);
    });

    test('stand as the owner left them, those he never saw last', () {
      final queues = read(
        queues: [
          for (final name in ['server', '@zeta', 'deploy', '@alpha'])
            queueJson(name: name),
        ],
      ).queues;
      List<String> of(List<String> kept) => [
        for (final queue in queuesInOrder(queues, '/p/app', kept: kept))
          queue.name,
      ];
      expect(of(['deploy', 'gone', '@zeta']), [
        'deploy',
        '@zeta',
        '@alpha',
        'server',
      ]);
      expect(of(const []), ['@alpha', '@zeta', 'server', 'deploy']);
    });

    test('are proposed with neither places nor purpose', () {
      final asked = read(
        proposals: [
          queueProposalJson(
            kind: 'change',
            name: '@',
            places: null,
            purpose: null,
            landing: landingJson(by: 'merge', check: null),
            landingWas: landingJson(),
          ),
          // It does not say how they would go.
          queueProposalJson(id: 'ask-2', name: '@'),
          queueProposalJson(
            id: 'ask-3',
            kind: 'remove',
            name: '@',
            places: null,
            purpose: null,
            landingWas: landingJson(),
          ),
        ],
      ).queueProposals;
      expect(asked.map((proposal) => proposal.id), ['ask-1', 'ask-3']);
      expect(
        asked.first.landing,
        const LandingRule(into: 'main', by: LandingWay.merge),
      );
      expect(asked.first.landingWas!.check, 'scripts/quick_check.sh');
      expect(asked.every((proposal) => proposal.ofLandings), isTrue);
    });

    test('that differ are not equal', () {
      ProjectQueue one(Map<String, Object?>? landing) =>
          ProjectQueue.tryFromJson(queueJson(name: '@main', landing: landing))!;
      expect(one(landingJson()), one(landingJson()));
      for (final other in [
        null,
        landingJson(into: 'dev'),
        landingJson(by: 'merge'),
        landingJson(check: null),
      ]) {
        expect(one(landingJson()), isNot(one(other)));
      }
    });
  });

  group('the order after one is carried', () {
    List<String>? moved(
      String name,
      String beside, {
      bool before = false,
      List<String> kept = const [],
      List<String> shown = const ['a', 'b', 'c'],
    }) => queueOrderMoved(
      kept: kept,
      shown: shown,
      moved: name,
      beside: beside,
      before: before,
    );

    test('has it over the other or under it', () {
      expect(moved('a', 'c'), ['b', 'c', 'a']);
      expect(moved('c', 'a', before: true), ['c', 'a', 'b']);
      expect(moved('a', 'b'), ['b', 'a', 'c']);
    });

    test('is none where it would stand as it stood', () {
      expect(moved('a', 'a'), isNull);
      expect(moved('a', 'b', before: true), isNull);
      expect(moved('b', 'a'), isNull);
      expect(moved('gone', 'a'), isNull);
      expect(moved('a', 'gone'), isNull);
    });

    test('keeps those not here now after the one they stood after', () {
      expect(moved('c', 'a', before: true, kept: ['a', 'x', 'y', 'b', 'c']), [
        'c',
        'a',
        'x',
        'y',
        'b',
      ]);
      expect(moved('a', 'c', kept: ['x', 'a', 'b', 'c']), ['x', 'b', 'c', 'a']);
    });
  });
}
