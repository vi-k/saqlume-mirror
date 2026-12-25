import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';
import 'package:saqlume/launch/new_session_rules.dart';

const home = '/Users/owner';
const c1 = LaunchLogin(directory: '$home/.claude-auth-1');
const c2 = LaunchLogin(directory: '$home/.claude-auth-2');
const c3 = LaunchLogin(directory: '$home/.claude-auth-3', hidden: true);

/// A seeded memory: c1, c2, hidden c3 and the shared login, unless told
/// [logins]; [launches] newest first.
LaunchMemory memoryOf({
  List<LaunchLogin> logins = const [c1, c2, c3, LaunchLogin.shared],
  List<LaunchRecord> launches = const [],
}) => LaunchMemory(seeded: true, logins: logins, launches: launches);

LaunchRecord launch(String folder, LaunchLogin login) => LaunchRecord(
  folder: folder,
  at: DateTime.utc(2026, 10, 17, 9),
  login: login.key,
);

/// A row of the panel as the helper sends one: its folder with the home
/// written `~`, its login by word.
AgentSession row(
  String? cwd, {
  String id = 'claude-1',
  String? slot,
  String? name,
  AgentVendor vendor = AgentVendor.claude,
  AgentSessionOrigin startedBy = AgentSessionOrigin.owner,
  String? jobId,
}) => AgentSession(
  id: id,
  vendor: vendor,
  state: AgentSessionState.working,
  stateName: 'working',
  cwdBasename: cwd?.split('/').last ?? '',
  cwd: cwd,
  name: name,
  startedBy: startedBy,
  accountSlot: slot,
  jobId: jobId,
);

/// The row of a tab showing Claude Code's conversations, in [cwd].
AgentSession viewer(String cwd, {String id = 'viewer-1'}) => ViewerSession(
  id: id,
  vendor: AgentVendor.claude,
  name: 'claude attach',
  pid: 4242,
  startedAt: DateTime.utc(2026, 10, 17, 9),
  tty: 'ttys010',
  cwd: cwd,
  cwdBasename: cwd.split('/').last,
  inConversation: true,
).asRow;

List<String> ids(List<AgentSession> rows) => [for (final row in rows) row.id];

void main() {
  group('a folder from the root', () {
    test("reads a row's ~ as the home and a path from the root as it is", () {
      expect(absoluteFolder('~', home: home), home);
      expect(absoluteFolder('~/work/p', home: home), '$home/work/p');
      expect(absoluteFolder('/opt/p', home: home), '/opt/p');
      expect(absoluteFolder('/', home: home), '/');
    });

    test('is nothing for a folder in no shape a launch starts in', () {
      expect(absoluteFolder(null, home: home), isNull);
      expect(absoluteFolder('p', home: home), isNull);
      expect(absoluteFolder('~other/p', home: home), isNull);
      expect(absoluteFolder('', home: home), isNull);
    });
  });

  /// Decision 2: the rows a folder's login and names are counted from.
  group('the sessions of a folder', () {
    test("are the owner's rows of Claude Code in it or inside it", () {
      final rows = [
        row('~/work/saqlume', id: 'here'),
        row('~/work/saqlume/native', id: 'inside'),
        row('~/work/saqlume-old', id: 'beside'),
        row('~/work', id: 'above'),
        row(null, id: 'nowhere'),
        row('~/work/saqlume', id: 'codex', vendor: AgentVendor.codex),
        row(
          '~/work/saqlume',
          id: 'program',
          startedBy: AgentSessionOrigin.program,
        ),
        viewer('~/work/saqlume'),
      ];

      expect(ids(sessionsOfFolder(rows, '$home/work/saqlume', home: home)), [
        'here',
        'inside',
      ]);
    });

    /// It is in the panel, with its name and its login.
    test('take a conversation kept without a process', () {
      const unloaded = UnloadedSession(
        id: 'unloaded-1',
        vendor: AgentVendor.claude,
        jobId: 'ab12cd34',
        cwd: '~/work/saqlume',
        cwdBasename: 'saqlume',
        name: 'saqlume',
        accountSlot: 'c2',
      );

      expect(
        ids(
          sessionsOfFolder([unloaded.asRow], '$home/work/saqlume', home: home),
        ),
        ['unloaded-1'],
      );
    });

    test('of the root are every row with a folder', () {
      final rows = [
        row('~/p', id: 'home'),
        row('/opt/p', id: 'opt'),
        row(null, id: 'nowhere'),
      ];

      expect(ids(sessionsOfFolder(rows, '/', home: home)), ['home', 'opt']);
    });
  });

  /// Decisions 3 and 5.
  group('the login of a row', () {
    test('is the login of the list with its word, hidden too', () {
      expect(loginOfRow(memoryOf(), row('~/p', slot: 'c2')), c2);
      expect(loginOfRow(memoryOf(), row('~/p', slot: 'c3')), c3);
    });

    test('is the shared login for a row without a word', () {
      expect(loginOfRow(memoryOf(), row('~/p')), LaunchLogin.shared);
    });

    test('is none for a word the list does not have', () {
      expect(loginOfRow(memoryOf(), row('~/p', slot: 'c9')), isNull);
      expect(
        loginOfRow(memoryOf(logins: const [c1]), row('~/p')),
        isNull,
        reason: 'no shared login on the list',
      );
    });
  });

  /// Decision 4 and line 5 of the review focus.
  group('the login chosen beforehand', () {
    const folder = '$home/work/saqlume';

    LaunchLogin? chosen(
      List<AgentSession> sessions, {
      List<LaunchLogin> logins = const [c1, c2, c3, LaunchLogin.shared],
      List<LaunchRecord> launches = const [],
    }) => preselectedLogin(
      memoryOf(logins: logins, launches: launches),
      folder,
      sessions,
    );

    test("is the one login shown, whatever the folder's sessions use", () {
      const logins = [c1, c3, LaunchLogin(hidden: true)];

      expect(chosen(const [], logins: logins), c1);
      expect(
        chosen([
          row('~/work/saqlume', slot: 'c3'),
          row('~/work/saqlume', id: 'shared'),
        ], logins: logins),
        c1,
      );
      expect(chosen([row('~/work/saqlume', slot: 'c9')], logins: logins), c1);
    });

    test("is the one login the folder's sessions use", () {
      expect(
        chosen([
          row('~/work/saqlume', slot: 'c2'),
          row('~/work/saqlume/native', id: 'native', slot: 'c2'),
        ]),
        c2,
      );
      expect(chosen([row('~/work/saqlume')]), LaunchLogin.shared);
    });

    test('is none when the sessions use two logins', () {
      expect(
        chosen([
          row('~/work/saqlume', slot: 'c1'),
          row('~/work/saqlume', id: 'shared'),
        ]),
        isNull,
      );
      expect(
        chosen([
          row('~/work/saqlume', slot: 'c1'),
          row('~/work/saqlume', id: 'unknown', slot: 'c9'),
        ]),
        isNull,
      );
    });

    test('is none when the sessions use a hidden login', () {
      expect(chosen([row('~/work/saqlume', slot: 'c3')]), isNull);
      expect(
        chosen([
          row('~/work/saqlume', slot: 'c1'),
          row('~/work/saqlume', id: 'hidden', slot: 'c3'),
        ]),
        isNull,
      );
    });

    test('is none when the sessions use a word the list does not have', () {
      expect(chosen([row('~/work/saqlume', slot: 'c9')]), isNull);
    });

    test(
      "is the login of the folder's last launch when it has no sessions",
      () {
        final launches = [
          launch('$home/work', c1),
          launch(folder, c2),
          launch('$home/work/kokjai', c3),
        ];

        expect(chosen(const [], launches: launches), c2);
        expect(
          chosen(const [], launches: [launch('$home/work/kokjai', c1)]),
          isNull,
          reason: 'never launched here',
        );
        expect(
          chosen(const [], launches: [launch(folder, c3)]),
          isNull,
          reason: 'launched under a hidden login',
        );
        expect(
          chosen(
            const [],
            logins: const [c2, LaunchLogin.shared],
            launches: [launch(folder, c1)],
          ),
          isNull,
          reason: 'launched under a login since removed',
        );
      },
    );
  });

  /// Decision 6 and line 1 of the review focus.
  group('the name a session starts with', () {
    test("is the folder's last part", () {
      expect(defaultSessionName('$home/work/saqlume', const []), 'saqlume');
      expect(defaultSessionName('$home/work/saqlume/', const []), 'saqlume');
    });

    test('takes the first number free', () {
      expect(defaultSessionName('$home/p', const ['p']), 'p-2');
      expect(defaultSessionName('$home/p', const ['p', 'p-2', 'p-3']), 'p-4');
      expect(defaultSessionName('$home/p', const ['p', 'p-3']), 'p-2');
      expect(defaultSessionName('$home/p', const ['p-2']), 'p');
      expect(defaultSessionName('$home/p', const ['p'], base: 'tez'), 'tez');
      expect(
        defaultSessionName('$home/p', const ['tez', 'tez-2'], base: 'tez'),
        'tez-3',
      );
    });

    test('takes a name only as it is written', () {
      expect(defaultSessionName('$home/p', const ['P', 'p ', ' p']), 'p');
    });

    test('keeps spaces, Cyrillic and a leading dash, and is / at the root', () {
      expect(defaultSessionName('$home/My Projects', const []), 'My Projects');
      expect(
        defaultSessionName('$home/проекты', const ['проекты']),
        'проекты-2',
      );
      expect(defaultSessionName('$home/-draft', const []), '-draft');
      expect(defaultSessionName('/', const []), '/');
      expect(defaultSessionName('/', const ['/']), '/-2');
    });
  });

  /// Decision 14.
  group('the folder «Add login…» starts in', () {
    test('is the home for the logins of the home', () {
      expect(
        loginStartFolder(const [c1, c2, LaunchLogin.shared], home: home),
        home,
      );
    });

    test('is the deepest folder the logins share', () {
      const a = LaunchLogin(directory: '$home/logins/a/.claude-a');
      const b = LaunchLogin(directory: '$home/logins/b/.claude-b');
      const hidden = LaunchLogin(
        directory: '$home/logins/a/.claude-c',
        hidden: true,
      );

      expect(loginStartFolder(const [a, b], home: home), '$home/logins');
      expect(loginStartFolder(const [a], home: home), '$home/logins/a');
      expect(loginStartFolder(const [a, hidden], home: home), '$home/logins/a');
    });

    test('is the home when no login has a folder', () {
      expect(loginStartFolder(const [LaunchLogin.shared], home: home), home);
      expect(loginStartFolder(const [], home: home), home);
    });

    test('is the home when what the logins share is not inside it', () {
      const elsewhere = LaunchLogin(directory: '/Volumes/x/.claude-x');
      const opt = LaunchLogin(directory: '/opt/logins/.claude-o');
      const neighbour = LaunchLogin(directory: '/Users/owner2/.claude-n');

      expect(loginStartFolder(const [c1, elsewhere], home: home), home);
      expect(loginStartFolder(const [opt], home: home), home);
      expect(loginStartFolder(const [neighbour], home: home), home);
    });
  });

  group('the row of a launched job', () {
    test("is the job's own row, not a viewer's", () {
      final shown = AgentSession(
        id: 'viewer-1',
        vendor: AgentVendor.claude,
        state: AgentSessionState.viewer,
        stateName: 'viewer',
        cwdBasename: '~',
        cwd: '~',
        jobId: 'ab12cd34',
        viewer: viewer('~').viewer,
      );
      final rows = [
        shown,
        row('~/p', id: 'other', jobId: 'cd34ab12'),
        row('~/p', id: 'job', jobId: 'ab12cd34'),
      ];

      expect(launchedRow(rows, 'ab12cd34'), 'job');
    });

    test('is none before the helper shows it', () {
      expect(launchedRow([row('~/p', jobId: 'cd34ab12')], 'ab12cd34'), isNull);
      expect(launchedRow(const [], 'ab12cd34'), isNull);
    });
  });

  /// Decision 13.
  group('the titles of the recent folders', () {
    test('are their names, and paths from ~ where two share a name', () {
      expect(
        recentFolderTitles(const [
          '$home/a/app',
          '$home/notes',
          '$home/b/app',
          '/opt/app',
          '/',
        ], home: home),
        [
          (path: '$home/a/app', title: '~/a/app'),
          (path: '$home/notes', title: 'notes'),
          (path: '$home/b/app', title: '~/b/app'),
          (path: '/opt/app', title: '/opt/app'),
          (path: '/', title: '/'),
        ],
      );
    });
  });

  group('the logins a conversation is switched to', () {
    const shown = [c1, c2, LaunchLogin.shared];

    AgentSession unloaded({
      String? slot = 'c1',
      bool? own = true,
      AgentVendor vendor = AgentVendor.claude,
      String? jobId = 'ab12cd34',
      String? threadId,
    }) => UnloadedSession(
      id: 'unloaded-1',
      vendor: vendor,
      jobId: jobId,
      threadId: threadId,
      cwd: '~/work/saqlume',
      cwdBasename: 'saqlume',
      accountSlot: slot,
      own: own,
    ).asRow;

    AgentSession live({
      AgentSessionState state = AgentSessionState.waitingInput,
      bool? own = true,
      String? jobId = 'ab12cd34',
    }) => AgentSession(
      id: 'claude-1',
      vendor: AgentVendor.claude,
      state: state,
      stateName: state.name,
      cwdBasename: 'saqlume',
      cwd: '~/work/saqlume',
      accountSlot: 'c1',
      jobId: jobId,
      own: own,
    );

    test('are every shown login but its own, in their order', () {
      expect(loginsToSwitchTo(unloaded(), shown), [c2, LaunchLogin.shared]);
      expect(loginsToSwitchTo(unloaded(slot: 'c2'), shown), [
        c1,
        LaunchLogin.shared,
      ]);
      expect(loginsToSwitchTo(unloaded(slot: null), shown), [
        c1,
        c2,
      ], reason: 'no word is the shared login');
      expect(
        loginsToSwitchTo(unloaded(slot: 'c9'), shown),
        shown,
        reason: 'a login the list does not have is none of them',
      );
    });

    test('are none when there is no other', () {
      expect(loginsToSwitchTo(unloaded(), const [c1]), isEmpty);
      expect(loginsToSwitchTo(unloaded(), const []), isEmpty);
    });

    test('leave out a login with no word', () {
      const unnamed = LaunchLogin(directory: '/');
      expect(loginsToSwitchTo(unloaded(), const [unnamed, c2]), [c2]);
    });

    /// The owner's word of 2026-10-23: Saqlume's only.
    test('are none for a row that is not its own job', () {
      expect(loginsToSwitchTo(unloaded(own: false), shown), isEmpty);
      expect(
        loginsToSwitchTo(unloaded(own: null), shown),
        isEmpty,
        reason: 'a helper too old to say',
      );
      expect(
        loginsToSwitchTo(
          unloaded(
            vendor: AgentVendor.codex,
            jobId: null,
            threadId: '019a0000-0000-7000-8000-000000000000',
          ),
          shown,
        ),
        isEmpty,
      );
      expect(
        loginsToSwitchTo(live(jobId: null), shown),
        isEmpty,
        reason: 'a session in a terminal has no job file to write',
      );
    });

    /// The owner's word of 2026-10-28: «надо сделать переключение акаунта
    /// для ожидающей сессии».
    test('are offered to its own job with a process too', () {
      expect(loginsToSwitchTo(live(), shown), [c2, LaunchLogin.shared]);
      expect(loginsToSwitchTo(live(state: AgentSessionState.working), shown), [
        c2,
        LaunchLogin.shared,
      ], reason: 'at work the button stands, dead');
      expect(loginsToSwitchTo(live(own: false), shown), isEmpty);
    });

    /// «у работающих кнопка неактивная»: only a session that waits for the
    /// owner — its turn over, or asking a permission, which the owner's
    /// choice of 2026-10-30 lets cut off after a question.
    test('take a press while it waits for the owner, or unloaded', () {
      expect(switchesLoginNow(unloaded()), isTrue);
      for (final state in AgentSessionState.values) {
        expect(
          switchesLoginNow(live(state: state)),
          state == AgentSessionState.waitingInput ||
              state == AgentSessionState.idleInferred ||
              state == AgentSessionState.waitingPermission,
          reason: state.name,
        );
      }
    });
  });

  // The owner on 2026-11-22: «если можем определить — не показываем папку.
  // если не можем — показываем».
  group("a project's folder", () {
    bool project(String folder, Set<String> there) =>
        isProjectFolder(folder, home: home, exists: there.contains);

    test('is said by a checkout, a tracker or a build file in it', () {
      expect(project('$home/work/p', {'$home/work/p/.git'}), isTrue);
      expect(project('$home/work/p', {'$home/work/p/.tracker'}), isTrue);
      expect(project('$home/work/p', {'$home/work/p/pubspec.yaml'}), isTrue);
      expect(project('$home/work/p', {'$home/work/p/package.json'}), isTrue);
      expect(project('/opt/p', {'/opt/p/Cargo.toml'}), isTrue);
    });

    test('is not a folder of projects, nor one inside a project', () {
      expect(project('$home/work', {'$home/work/p/.git'}), isFalse);
      expect(project('$home/work/p/lib', {'$home/work/p/.git'}), isFalse);
      expect(
        project('$home/work', {'$home/work/CLAUDE.md', '$home/work/AGENTS.md'}),
        isFalse,
        reason: 'they are put over projects too',
      );
    });

    test('is never the home, the root or a folder above the home', () {
      expect(project(home, {'$home/.git', '$home/package.json'}), isFalse);
      expect(project('/', {'/.git'}), isFalse);
      expect(project('/Users', {'/Users/.git'}), isFalse);
    });
  });
}
