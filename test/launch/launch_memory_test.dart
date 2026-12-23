import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';

const home = '/Users/owner';
const first = LaunchLogin(directory: '$home/.claude-auth-1');
const second = LaunchLogin(directory: '$home/.claude-auth-2');
const work = LaunchLogin(directory: '$home/.claude-work');

DateTime at(int hour, [int minute = 0]) =>
    DateTime.utc(2026, 10, 17, hour, minute);

LaunchRecord launch(String folder, int hour, [LaunchLogin login = first]) =>
    LaunchRecord(folder: folder, at: at(hour), login: login.key);

List<String> recent({
  List<LaunchRecord> launches = const [],
  Set<String>? gone,
  int limit = 10,
}) => recentFolders(
  launches: launches,
  exists: (folder) => !(gone ?? const {}).contains(folder),
  limit: limit,
);

void main() {
  group('the memory', () {
    test('has the limits asked for unless told not to, through every '
        'change', () {
      const memory = LaunchMemory(seeded: true);
      expect(memory.pollLimits, isTrue);
      expect(memory.toJson(), isNot(contains('poll_limits')));

      final off = memory
          .pollingLimits(false)
          .withLogins([first, LaunchLogin.shared])
          .launched('$home/p', first, at(10))
          .launchedCodex('$home/q', at(11));
      expect(off.pollLimits, isFalse);
      final read = LaunchMemory.decode(off.encode());
      expect(read.pollLimits, isFalse);
      expect(read.logins, hasLength(2));
      expect(read.pollingLimits(true).pollLimits, isTrue);
    });

    test('comes back as it was written', () {
      final memory = LaunchMemory(
        seeded: true,
        logins: [first, second.hiding(true), LaunchLogin.shared],
        launches: [
          launch('$home/p', 10),
          launch('$home/q', 9, LaunchLogin.shared),
        ],
        lastLogin: first.key,
      );

      expect(jsonDecode(memory.encode()), {
        'seeded': true,
        'logins': [
          {'directory': '$home/.claude-auth-1', 'hidden': false},
          {'directory': '$home/.claude-auth-2', 'hidden': true},
          {'directory': null, 'hidden': false},
        ],
        'launches': [
          {
            'folder': '$home/p',
            'at': '2026-10-17T10:00:00.000Z',
            'login': '$home/.claude-auth-1',
          },
          {'folder': '$home/q', 'at': '2026-10-17T09:00:00.000Z', 'login': ''},
        ],
        'last_login': '$home/.claude-auth-1',
      });

      final read = LaunchMemory.decode(memory.encode());
      expect(read.seeded, isTrue);
      expect(read.logins, memory.logins);
      expect(read.launches, memory.launches);
      expect(read.lastLogin, memory.lastLogin);
    });

    test('is empty and unseeded when there is nothing this build reads', () {
      for (final text in [
        null,
        '',
        'not json {',
        '[]',
        '"memory"',
        '{}',
        '{"seeded": "yes", "logins": [], "launches": []}',
        '{"seeded": true, "logins": {}, "launches": []}',
        '{"seeded": true, "logins": [], "launches": null}',
      ]) {
        final memory = LaunchMemory.decode(text);
        expect(memory.seeded, isFalse, reason: '$text');
        expect(memory.logins, isEmpty, reason: '$text');
        expect(memory.launches, isEmpty, reason: '$text');
        expect(memory.lastLogin, isNull, reason: '$text');
      }
    });

    /// A record someone else wrote, or an older build, costs that record and
    /// nothing else.
    test('drops a record of another shape and keeps the good ones', () {
      final memory = LaunchMemory.decode(
        jsonEncode({
          'seeded': true,
          'logins': [
            {'directory': '$home/.claude-auth-1', 'hidden': false},
            {'directory': 'relative/.claude-auth-3', 'hidden': false},
            {'directory': '$home/.claude-auth-\u{7}', 'hidden': false},
            {'directory': 5, 'hidden': false},
            {'directory': '$home/.claude-auth-2'},
            'login',
            {'directory': '$home/.claude-auth-1', 'hidden': true},
            {'directory': '$home/other/.claude-auth-1', 'hidden': false},
            {'directory': '$home/.claude-work', 'hidden': true},
            {'directory': null, 'hidden': false},
          ],
          'launches': [
            {
              'folder': '$home/p',
              'at': '2026-10-17T10:00:00.000Z',
              'login': '$home/.claude-auth-1',
            },
            {'folder': 'p', 'at': '2026-10-17T09:00:00.000Z', 'login': ''},
            {'folder': '$home/q', 'at': 'yesterday', 'login': ''},
            {'folder': '$home/r', 'at': '2026-10-17T08:00:00.000Z', 'login': 5},
            {
              'folder': '$home/p',
              'at': '2026-10-17T07:00:00.000Z',
              'login': '',
            },
            7,
            {
              'folder': '$home/s',
              'at': '2026-10-17T06:00:00.000Z',
              'login': '',
            },
          ],
          'last_login': 5,
        }),
      );

      expect(memory.seeded, isTrue);
      expect(memory.logins, [first, work.hiding(true), LaunchLogin.shared]);
      expect(memory.launches, [
        launch('$home/p', 10),
        launch('$home/s', 6, LaunchLogin.shared),
      ]);
      expect(memory.lastLogin, isNull);
    });

    /// The shared login cannot be removed, and the page needs one login to
    /// show; a memory that says otherwise was not written by this app.
    test('once seeded, always has the shared login and one shown', () {
      String seeded(List<Object?> logins) =>
          jsonEncode({'seeded': true, 'logins': logins, 'launches': []});

      expect(
        LaunchMemory.decode(
          seeded([
            {'directory': '$home/.claude-auth-1', 'hidden': false},
          ]),
        ).logins,
        [first, LaunchLogin.shared],
      );
      expect(
        LaunchMemory.decode(
          seeded([
            {'directory': null, 'hidden': true},
            {'directory': '$home/.claude-auth-1', 'hidden': true},
          ]),
        ).logins,
        [LaunchLogin.shared, first.hiding(true)],
      );
      expect(LaunchMemory.decode(seeded([])).logins, [LaunchLogin.shared]);
    });

    test('takes new logins, and is seeded when it is told so', () {
      const memory = LaunchMemory();

      final seeded = memory.withLogins([
        first,
        LaunchLogin.shared,
      ], seeded: true);
      expect(seeded.seeded, isTrue);
      expect(seeded.logins, [first, LaunchLogin.shared]);
      expect(seeded.withLogins([LaunchLogin.shared]).seeded, isTrue);
      expect(memory.withLogins([first]).seeded, isFalse);
    });
  });

  group('a launch', () {
    test('puts its folder first and its login last chosen', () {
      final memory = LaunchMemory(
        seeded: true,
        logins: const [first, second, LaunchLogin.shared],
        launches: [launch('$home/q', 9)],
        lastLogin: first.key,
      );

      final launched = memory.launched(
        '$home/p',
        second,
        DateTime.utc(2026, 10, 17, 11),
      );

      expect(launched.launches, [
        launch('$home/p', 11, second),
        launch('$home/q', 9),
      ]);
      expect(launched.lastLogin, second.key);
      expect(launched.logins, memory.logins);
      expect(launched.seeded, isTrue);
    });

    test('moves a folder launched again to the top, once', () {
      final memory = LaunchMemory(
        launches: [launch('$home/q', 9), launch('$home/p', 8)],
      );

      final launched = memory.launched('$home/p', first, at(10));

      expect(launched.launches, [launch('$home/p', 10), launch('$home/q', 9)]);
    });

    test('keeps the ten newest', () {
      var memory = const LaunchMemory();
      for (var hour = 1; hour <= 11; hour++) {
        memory = memory.launched('$home/p$hour', first, at(hour));
      }

      expect(LaunchMemory.keptLaunches, 10);
      expect(
        [for (final launch in memory.launches) launch.folder],
        [for (var hour = 11; hour >= 2; hour--) '$home/p$hour'],
      );
    });

    /// The clock gives local time; the memory keeps the moment.
    test('keeps the moment, whatever zone it was told in', () {
      final local = DateTime(2026, 10, 17, 15);

      final launched = const LaunchMemory().launched('$home/p', first, local);

      expect(launched.launches.single.at.isUtc, isTrue);
      expect(launched.launches.single.at.isAtSameMomentAs(local), isTrue);
      expect(
        LaunchMemory.decode(launched.encode()).launches,
        launched.launches,
      );
    });
  });

  group('a launch of codex', () {
    /// Codex has no logins: the folder keeps the login Claude Code last
    /// launched there with, and the last login stays.
    test("puts its folder first with the folder's login", () {
      final memory = LaunchMemory(
        seeded: true,
        logins: const [first, second, LaunchLogin.shared],
        launches: [launch('$home/q', 9), launch('$home/p', 8, second)],
        lastLogin: first.key,
      );

      final launched = memory.launchedCodex('$home/p', at(10));

      expect(launched.launches, [
        launch('$home/p', 10, second),
        launch('$home/q', 9),
      ]);
      expect(launched.lastLogin, first.key);
      expect(launched.lastAgent, AgentVendor.codex);
      expect(
        launched.launched('$home/q', first, at(11)).lastAgent,
        (AgentVendor.claude),
      );
    });

    test('in a new folder has no login, and comes back so', () {
      final launched = const LaunchMemory(seeded: true)
          .launchedCodex('$home/p', at(10));

      expect(launched.launches.single.login, isNull);
      final back = LaunchMemory.decode(launched.encode());
      expect(back.launches, launched.launches);
      expect(back.lastAgent, AgentVendor.codex);
    });

    /// A memory written before codex, or by a build that knows an agent
    /// this one does not launch, starts as Claude Code.
    test('is forgotten for an agent this build does not launch', () {
      LaunchMemory decoded(Object? agent) => LaunchMemory.decode(
        jsonEncode({
          'seeded': true,
          'logins': const [],
          'launches': const [],
          'last_agent': ?agent,
        }),
      );

      expect(decoded(null).lastAgent, AgentVendor.claude);
      expect(decoded('agy').lastAgent, AgentVendor.claude);
      expect(decoded(7).lastAgent, AgentVendor.claude);
      expect(decoded('codex').lastAgent, AgentVendor.codex);
      expect(
        jsonDecode(const LaunchMemory().encode()),
        isNot(contains('last_agent')),
      );
    });
  });

  group('the recent folders', () {
    test('are the folders launched in, newest first', () {
      expect(
        recent(
          launches: [
            launch('$home/a', 10),
            launch('$home/c', 8),
            launch('$home/d', 11),
          ],
        ),
        ['$home/d', '$home/a', '$home/c'],
      );
    });

    test('name a folder once, at its latest time', () {
      expect(
        recent(
          launches: [
            launch('$home/a', 8),
            launch('$home/b', 9),
            launch('$home/a', 10),
          ],
        ),
        ['$home/a', '$home/b'],
      );
    });

    test('leave out the folders that are gone', () {
      expect(
        recent(
          launches: [
            launch('$home/a', 10),
            launch('$home/b', 9),
            launch('$home/c', 8),
          ],
          gone: {'$home/a', '$home/c'},
        ),
        ['$home/b'],
      );
    });

    test('are ten at most', () {
      final launches = [
        for (var hour = 1; hour <= 12; hour++) launch('$home/p$hour', hour),
      ];

      expect(recent(launches: launches), [
        for (var hour = 12; hour >= 3; hour--) '$home/p$hour',
      ]);
      expect(recent(launches: launches, limit: 2), ['$home/p12', '$home/p11']);
    });

    test('ask the disk about the folders they give and no others', () {
      final asked = <String>[];

      final folders = recentFolders(
        launches: [
          for (var hour = 1; hour <= 10; hour++) launch('$home/p$hour', hour),
          launch('$home/p10', 0),
        ],
        exists: (folder) {
          asked.add(folder);
          return folder != '$home/p9';
        },
        limit: 3,
      );

      expect(folders, ['$home/p10', '$home/p8', '$home/p7']);
      expect(asked, ['$home/p10', '$home/p9', '$home/p8', '$home/p7']);
    });
  });
}
