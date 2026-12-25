import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/launch_memory.dart';
import 'package:saqlume/launch/launching_row.dart';
import 'package:saqlume/launch/new_session_dialog.dart';
import 'package:saqlume/launch/new_session_flow.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/tracker/tracker_model.dart';

import '../support/fake_launch_store.dart';

const _home = '/Users/owner';
const _c1 = LaunchLogin(directory: '$_home/.claude-auth-1');
const _c2 = LaunchLogin(directory: '$_home/.claude-auth-2');

/// A row of Claude Code the owner started, in [cwd] as the helper writes it.
AgentSession _row(
  String cwd, {
  String id = 'session-1',
  String? name,
  String? slot,
  AgentVendor vendor = AgentVendor.claude,
}) => AgentSession(
  id: id,
  vendor: vendor,
  state: AgentSessionState.working,
  stateName: 'working',
  cwdBasename: cwd.split('/').last,
  cwd: cwd,
  name: name,
  accountSlot: slot,
);

/// One flow over a memory of its own: what the picker and the dialog were
/// asked, and what was launched.
final class _Case {
  _Case({
    List<LaunchLogin> logins = const [_c1, _c2, LaunchLogin.shared],
    List<LaunchRecord> launches = const [],
    AgentVendor lastAgent = AgentVendor.claude,
    this.agents = const [AgentVendor.claude],
    this._onDisk,
    this._mains = const {},
    this._marks = const {},
    this._trust = const {},
  }) : store = FakeLaunchStore(
         LaunchMemory(
           seeded: true,
           logins: logins,
           launches: launches,
           lastAgent: lastAgent,
         ).encode(),
       );

  /// The agents found on the Mac.
  List<AgentVendor> agents;

  final FakeLaunchStore store;

  /// The folders on the disk; null: every one.
  final Set<String>? _onDisk;

  /// The folders in linked worktrees, from the root, to the same folders
  /// in their main checkouts.
  final Map<String, String> _mains;

  /// The files and folders inside folders that say a project's is there:
  /// `.git`, `pubspec.yaml`.
  final Set<String> _marks;

  /// What Claude Code's file says of a folder: missing — nothing.
  final Map<String, bool> _trust;

  /// The folders asked about Claude Code's trust.
  final trustAsked = <String>[];

  /// Whether writing Claude Code's trust works: once it does, its file
  /// says the folder is trusted.
  bool trustWrites = true;

  /// The folders whose trust was written, asked or not.
  final trustWritten = <String>[];

  late final controller = LaunchController(
    store: store,
    home: _home,
    listHome: () async => const [],
    folderExists: (folder) => _onDisk?.contains(folder) ?? true,
    mainFolderOf: (folder) => _mains[folder],
    pathExists: _marks.contains,
    agents: () async => agents,
    claudeTrust: (folder) async {
      trustAsked.add(folder);
      return trustWrites && trustWritten.contains(folder)
          ? true
          : _trust[folder];
    },
    trustClaude: (folder) async {
      trustWritten.add(folder);
      return trustWrites;
    },
  );

  /// Where each picker was asked to start, and whether with hidden files.
  final picks = <({bool hidden, String? startingAt})>[];
  final asks = <NewSessionAsk>[];
  final launched = <NewSessionLaunch>[];
  List<AgentSession> rows = const [];

  /// What the picker answers: the folder the owner chose, null for «Cancel».
  Future<String?> Function() pick = () async => '$_home/work/panel';

  /// What the dialog answers: by default «Start» with what it offered.
  Future<NewSessionChoice?> Function(NewSessionAsk ask) answer = (ask) async =>
      NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
        mode: ask.mode,
      );

  /// What the project of a folder calls its sessions (task 496).
  Future<String?> Function(String folder) base = (folder) async => null;

  late final flow = NewSessionFlow(
    sessionBase: (folder) => base(folder),
    launches: controller,
    chooseFolder: ({required hidden, startingAt}) {
      picks.add((hidden: hidden, startingAt: startingAt));
      return pick();
    },
    ask: (ask) {
      asks.add(ask);
      return answer(ask);
    },
    rows: () => rows,
    launch: launched.add,
  );

  Future<_Case> load() async {
    await controller.load();
    return this;
  }
}

void main() {
  group('Claude Code\'s trust in the folder', () {
    test('a folder it does not trust is told to the dialog', () async {
      final it = await _Case(trust: const {'$_home/work/panel': false}).load();
      await it.flow.start(const NewSessionAtHome());

      expect(it.trustAsked, ['$_home/work/panel']);
      expect(it.asks.single.untrusted, isTrue);
      expect(it.launched, hasLength(1));
    });

    test('the dialog\'s «Trust this folder» writes the trust of the folder, '
        'and answers once the file read anew says it', () async {
      final it = await _Case(trust: const {'$_home/work/panel': false}).load();
      it.answer = (ask) async {
        expect(await ask.trust!(), isTrue);
        return null;
      };
      await it.flow.start(const NewSessionAtHome());

      expect(it.trustWritten, ['$_home/work/panel']);
      expect(it.trustAsked, ['$_home/work/panel', '$_home/work/panel']);
    });

    test(
      'a write that fails, or a file that still says no, is no trust',
      () async {
        final it = await _Case(trust: const {'$_home/work/panel': false})
            .load();
        it.trustWrites = false;
        it.answer = (ask) async {
          expect(await ask.trust!(), isFalse);
          return null;
        };
        await it.flow.start(const NewSessionAtHome());
        expect(it.trustWritten, ['$_home/work/panel']);

        final unread = await _Case(trust: const {'$_home/work/panel': false})
            .load();
        final controller = LaunchController(
          store: unread.store,
          home: _home,
          listHome: () async => const [],
          claudeTrust: (folder) async => false,
          trustClaude: (folder) async => true,
        );
        expect(await controller.trustClaude('$_home/work/panel'), isFalse);
      },
    );

    // Claude Code keeps no trust of the home: no press makes it last.
    test('the home is told untrusted, with nothing to press', () async {
      final it = await _Case(trust: const {_home: false}).load();
      it.pick = () async => _home;
      await it.flow.start(const NewSessionAtHome());

      expect(it.asks.single.untrusted, isTrue);
      expect(it.asks.single.trust, isNull);
      expect(await it.controller.trustClaude(_home), isFalse);
      expect(it.trustWritten, isEmpty);
    });

    test('the home written with a slash at its end is the home', () async {
      final it = await _Case(trust: const {'$_home/': false}).load();
      it.pick = () async => '$_home/';
      await it.flow.start(const NewSessionAtHome());

      expect(it.asks.single.untrusted, isTrue);
      expect(it.asks.single.trust, isNull);
      expect(await it.controller.trustClaude('$_home/'), isFalse);
      expect(it.trustWritten, isEmpty);
    });

    test('a folder trusted, or one its file says nothing of, is not', () async {
      final trusted = await _Case(trust: const {'$_home/work/panel': true})
          .load();
      await trusted.flow.start(const NewSessionAtHome());
      expect(trusted.asks.single.untrusted, isFalse);
      expect(trusted.asks.single.trust, isNull);

      final unknown = await _Case().load();
      await unknown.flow.start(const NewSessionAtHome());
      expect(unknown.asks.single.untrusted, isFalse);
    });

    test('without claude on the Mac nothing is told', () async {
      final it = await _Case(
        agents: const [AgentVendor.codex],
        trust: const {'$_home/work/panel': false},
      ).load();
      it.answer = (ask) async => NewSessionChoice(
        agent: AgentVendor.codex,
        login: null,
        name: ask.name,
      );
      await it.flow.start(const NewSessionAtHome());

      expect(it.asks.single.untrusted, isFalse);
    });
  });

  group('a start from the tracker', () {
    const epic = NewSessionForTracker(
      folder: '$_home/work/panel',
      name: 'Payments',
      prompt: 'Lead epic 3',
      mode: TrackerMode.interactive,
      title: 'Payments',
      kind: TrackerCycleKind.epic,
    );

    test('asks no folder, offers the name and the mode, and carries the '
        'prompt and the mode chosen', () async {
      final it = await _Case().load();
      it.answer = (ask) async => NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
        mode: TrackerMode.auto,
      );
      await it.flow.start(epic);

      expect(it.picks, isEmpty);
      final ask = it.asks.single;
      expect(ask.folder, '~/work/panel');
      expect(ask.name, 'Payments');
      expect(ask.mode, TrackerMode.interactive);
      expect(ask.subject, 'Payments');
      expect(ask.kind, TrackerCycleKind.epic);
      final launch = it.launched.single;
      expect(launch.folder, '$_home/work/panel');
      expect(launch.name, 'Payments');
      expect(launch.prompt, 'Lead epic 3');
      expect(launch.mode, TrackerMode.auto);
      expect(launch.sectionId, isNull);
    });

    test('a task offers its mode too, as it is now, and gives back the '
        'one chosen', () async {
      final it = await _Case().load();
      it.answer = (ask) async => NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
        mode: TrackerMode.auto,
      );
      await it.flow.start(
        const NewSessionForTracker(
          folder: '$_home/work/panel',
          name: 'Fix it',
          prompt: 'Do task 4',
          title: 'Fix it',
          mode: TrackerMode.interactive,
        ),
      );

      expect(it.asks.single.mode, TrackerMode.interactive);
      expect(it.asks.single.kind, TrackerCycleKind.task);
      expect(it.launched.single.mode, TrackerMode.auto);
      expect(it.launched.single.prompt, 'Do task 4');
    });

    test('a release says it is one to the dialog', () async {
      final it = await _Case().load();
      it.answer = (ask) async => NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
      );
      await it.flow.start(
        const NewSessionForTracker(
          folder: '$_home/work/panel',
          name: 'panel#9',
          prompt: 'Lead release 9',
          title: '0.6',
          mode: TrackerMode.interactive,
          kind: TrackerCycleKind.release,
        ),
      );

      expect(it.asks.single.kind, TrackerCycleKind.release);
      expect(it.asks.single.subject, '0.6');
      expect(it.launched.single.prompt, 'Lead release 9');
    });

    test('a title with line breaks and edge spaces is a name the dialog '
        'can start with', () async {
      final it = await _Case().load();
      await it.flow.start(
        const NewSessionForTracker(
          folder: '$_home/work/panel',
          name: ' Fix\n  the\tform ',
          prompt: 'p',
          title: ' Fix\n  the\tform ',
          mode: TrackerMode.interactive,
        ),
      );

      expect(it.asks.single.name, 'Fix the form');
    });

    test('a mode chosen other than the item\'s is written before the '
        'launch, and a refused one launches nothing', () async {
      final it = await _Case().load();
      it.answer = (ask) async => NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
        mode: TrackerMode.auto,
      );
      final written = <(TrackerMode, int)>[];
      var refuse = false;
      NewSessionForTracker writing(TrackerMode now) => NewSessionForTracker(
        folder: '$_home/work/panel',
        name: 'Payments',
        prompt: 'Lead epic 3',
        mode: now,
        title: 'Payments',
        kind: TrackerCycleKind.epic,
        onChosen: (mode) async {
          written.add((mode, it.launched.length));
          return !refuse;
        },
      );

      await it.flow.start(writing(TrackerMode.interactive));
      expect(written, [(TrackerMode.auto, 0)], reason: 'before the launch');
      expect(it.launched, hasLength(1));

      await it.flow.start(writing(TrackerMode.auto));
      expect(written, hasLength(1), reason: 'the same mode is not written');
      expect(it.launched, hasLength(2));

      refuse = true;
      await it.flow.start(writing(TrackerMode.interactive));
      expect(written, hasLength(2));
      expect(it.launched, hasLength(2), reason: 'the helper refused');
    });

    // Task 157: a deferred task goes back in the plan once «Start» is
    // pressed, before its mode and the launch; refused, nothing starts.
    test('what comes before the launch comes after «Start», and a refusal '
        'launches nothing', () async {
      final it = await _Case().load();
      final before = <int>[];
      var refuse = false;
      NewSessionForTracker putting() => NewSessionForTracker(
        folder: '$_home/work/panel',
        name: 'Pay',
        prompt: 'Do task 5',
        mode: TrackerMode.interactive,
        title: 'Pay',
        beforeLaunch: () async {
          before.add(it.launched.length);
          return !refuse;
        },
      );

      it.answer = (ask) async => null;
      await it.flow.start(putting());
      expect(before, isEmpty, reason: 'cancelled');

      it.answer = (ask) async => NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
      );
      await it.flow.start(putting());
      expect(before, [0], reason: 'before the launch');
      expect(it.launched, hasLength(1));

      refuse = true;
      await it.flow.start(putting());
      expect(before, hasLength(2));
      expect(it.launched, hasLength(1), reason: 'the helper refused');
    });

    test('a launch made is told to the tracker once it is made; one '
        'cancelled or refused is not', () async {
      final it = await _Case().load();
      final told = <int>[];
      var refuse = false;
      NewSessionForTracker telling() => NewSessionForTracker(
        folder: '$_home/work/panel',
        name: 'Payments',
        prompt: 'Lead epic 3',
        mode: TrackerMode.interactive,
        title: 'Payments',
        kind: TrackerCycleKind.epic,
        onChosen: (_) async => !refuse,
        onLaunched: () => told.add(it.launched.length),
      );

      await it.flow.start(telling());
      expect(told, [1], reason: 'after the launch');

      it.answer = (ask) async => null;
      await it.flow.start(telling());
      expect(told, hasLength(1), reason: 'cancelled');

      it.answer = (ask) async => NewSessionChoice(
        login: ask.preselected ?? ask.logins.first,
        name: ask.name,
        mode: TrackerMode.auto,
      );
      refuse = true;
      await it.flow.start(telling());
      expect(told, hasLength(1), reason: 'the mode was refused');
    });

    test(
      'a project folder that is gone starts as «+» over the agents',
      () async {
        final it = await _Case(onDisk: {'$_home/work/other'}).load();
        var written = false;
        await it.flow.start(
          NewSessionForTracker(
            folder: '$_home/work/panel',
            name: 'Payments',
            prompt: 'Lead epic 3',
            mode: TrackerMode.interactive,
            title: 'Payments',
            kind: TrackerCycleKind.epic,
            onChosen: (_) async => written = true,
          ),
        );

        expect(it.picks.single.startingAt, _home);
        expect(it.asks.single.mode, isNull);
        final launch = it.launched.single;
        expect(launch.folder, '$_home/work/panel', reason: 'the picker\'s');
        expect(launch.prompt, isNull);
        expect(launch.mode, isNull);
        expect(written, isFalse);
      },
    );

    test('a launch without a prompt says none', () async {
      final it = await _Case().load();
      await it.flow.start(const NewSessionInFolder('~/work/panel'));

      expect(it.launched.single.prompt, isNull);
      expect(it.launched.single.mode, isNull);
    });
  });

  /// The owner's word of 2026-10-22: «надо будет при создании новой сессии
  /// дать выбор: claude / codex (только те, что есть на машине)».
  group('the agent', () {
    test('is asked only when both are found', () async {
      final one = await _Case().load();
      await one.flow.start(const NewSessionAtHome());
      expect(one.asks.single.agents, isEmpty);
      expect(one.asks.single.agent, AgentVendor.claude);

      final both = await _Case(
        agents: const [AgentVendor.claude, AgentVendor.codex],
      ).load();
      await both.flow.start(const NewSessionAtHome());
      expect(both.asks.single.agents, [AgentVendor.claude, AgentVendor.codex]);
      expect(both.asks.single.agent, AgentVendor.claude);
    });

    test('is codex alone when only codex is found', () async {
      final it = await _Case(agents: const [AgentVendor.codex]).load();
      it.answer = (ask) async =>
          NewSessionChoice(agent: ask.agent, login: null, name: ask.name);

      await it.flow.start(const NewSessionAtHome());

      expect(it.asks.single.agents, isEmpty);
      expect(it.asks.single.agent, AgentVendor.codex);
      expect(it.launched.single.agent, AgentVendor.codex);
      expect(it.launched.single.login, isNull);
    });

    test('starts as the one launched last, while it is found', () async {
      final it = await _Case(
        lastAgent: AgentVendor.codex,
        agents: const [AgentVendor.claude, AgentVendor.codex],
      ).load();
      await it.flow.start(const NewSessionAtHome());
      expect(it.asks.single.agent, AgentVendor.codex);

      final gone = await _Case(lastAgent: AgentVendor.codex).load();
      await gone.flow.start(const NewSessionAtHome());
      expect(gone.asks.single.agent, AgentVendor.claude);
    });

    /// The owner's word of 2026-10-26, 10:47: «пусть «+» на ряду берёт
    /// программу самого ряда».
    test("«+» on a row starts as the row's agent", () async {
      final it = await _Case(
        agents: const [AgentVendor.claude, AgentVendor.codex],
      ).load();

      await it.flow.start(
        NewSessionLike(_row('~/work/panel', vendor: AgentVendor.codex)),
      );

      expect(it.picks, isEmpty);
      expect(it.asks.single.agent, AgentVendor.codex);
      // Codex has no login of its own to take: the dialog offers the logins
      // in case the owner turns to Claude Code.
      expect(it.asks.single.logins, [_c1, _c2, LaunchLogin.shared]);
    });

    /// A name codex's conversation already has is taken as much as Claude
    /// Code's.
    test("the name counts codex's sessions of the folder", () async {
      final it = await _Case().load()
        ..rows = [
          _row('~/work/panel', name: 'panel', vendor: AgentVendor.codex),
        ];

      await it.flow.start(const NewSessionAtHome());

      expect(it.asks.single.name, 'panel-2');
    });
  });

  group('the picker opens', () {
    /// Section 2 of the design: «+» over the agents and ⌘N.
    test('at the home for a start at the home', () async {
      final it = await _Case().load();

      await it.flow.start(const NewSessionAtHome());

      expect(it.picks, [(hidden: false, startingAt: _home)]);
      expect(it.launched.single.folder, '$_home/work/panel');
    });

    /// A folder heading, a section of the owner's and a recent folder of the
    /// «File» menu: the folder as rows write it, or from the root.
    test('at the folder of a start in a folder', () async {
      final it = await _Case().load();

      await it.flow.start(const NewSessionInFolder('~/work/kokjai'));
      await it.flow.start(const NewSessionInFolder('$_home/work/saqlume'));

      expect(it.picks, [
        (hidden: false, startingAt: '$_home/work/kokjai'),
        (hidden: false, startingAt: '$_home/work/saqlume'),
      ]);
    });

    /// Review focus 2: a recent folder of the menu, a section's folder, a
    /// sample's folder — gone from the disk, the picker starts at the home.
    test('at the home when the folder it would start at is gone', () async {
      final it = await _Case(onDisk: {'$_home/work/panel'}).load();

      await it.flow.start(const NewSessionInFolder('$_home/work/gone'));
      await it.flow.start(
        const NewSessionInFolder('~/work/gone', sectionId: 'sec-1'),
      );
      await it.flow.start(NewSessionLike(_row('~/work/gone', slot: 'c1')));

      expect(it.picks, [
        for (var turn = 0; turn < 3; turn++) (hidden: false, startingAt: _home),
      ]);
      // The sample's login is the gone folder's: the folder picked has its
      // own rule.
      expect(it.asks.last.logins, [_c1, _c2, LaunchLogin.shared]);
      expect(it.asks.last.preselected, isNull);
    });
  });

  /// The owner on 2026-11-22 (TODO.md): «при создании сессии из раздела,
  /// если это папка проекта, не предлагать выбор папки», and «если можем
  /// определить — не показываем папку. если не можем — показываем».
  group("a section's or a recent folder", () {
    test("that is a project's is the session's, with no picker", () async {
      final it = await _Case(marks: {'$_home/work/panel/.git'}).load();

      await it.flow.start(
        const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
      );

      expect(it.picks, isEmpty);
      expect(it.asks.single.folder, '~/work/panel');
      expect(it.launched.single.folder, '$_home/work/panel');
      expect(it.launched.single.sectionId, 'sec-1');
    });

    test('that is not known for a project opens the picker there', () async {
      final it = await _Case(marks: {'$_home/work/.git'}).load();

      await it.flow.start(const NewSessionInFolder('~/work/panel'));

      expect(it.picks, [(hidden: false, startingAt: '$_home/work/panel')]);
    });

    test('that is gone opens the picker at the home', () async {
      final it = await _Case(
        onDisk: {_home},
        marks: {'$_home/work/panel/.git'},
      ).load();

      await it.flow.start(const NewSessionInFolder('~/work/panel'));

      expect(it.picks, [(hidden: false, startingAt: _home)]);
    });

    /// «хочу и в меню Файл» (the owner, 2026-11-22): a recent folder of
    /// the menu, from the root.
    test("a recent folder of the menu that is a project's asks none", () async {
      final it = await _Case(marks: {'$_home/work/panel/.git'}).load();

      await it.flow.start(const NewSessionInFolder('$_home/work/panel'));

      expect(it.picks, isEmpty);
      expect(it.launched.single.folder, '$_home/work/panel');
    });
  });

  test('a cancelled picker opens no dialog and launches nothing', () async {
    final it = await _Case().load();
    it.pick = () async => null;

    await it.flow.start(const NewSessionAtHome());

    expect(it.picks, hasLength(1));
    expect(it.asks, isEmpty);
    expect(it.launched, isEmpty);
    expect(it.flow.busy, isFalse);
  });

  test('a cancelled dialog launches nothing', () async {
    final it = await _Case().load();
    it.answer = (_) async => null;

    await it.flow.start(const NewSessionAtHome());

    expect(it.asks, hasLength(1));
    expect(it.launched, isEmpty);
    expect(it.controller.memory.launches, isEmpty);
  });

  /// Section 3 of the design: the folder as a line from the home, the
  /// logins shown, none chosen when the folder has no rule for one, and the
  /// folder's name selected.
  test('the dialog is asked about the folder picked', () async {
    final it = await _Case().load();

    await it.flow.start(const NewSessionAtHome());

    final ask = it.asks.single;
    expect(ask.folder, '~/work/panel');
    expect(ask.logins, [_c1, _c2, LaunchLogin.shared]);
    expect(ask.preselected, isNull);
    expect(ask.name, 'panel');
  });

  /// Section 6: the choice is launched as it was made, the dialog's name and
  /// login, the folder from the root.
  test('the choice is launched in the folder picked', () async {
    final it = await _Case().load();
    it.answer = (_) async => const NewSessionChoice(login: _c2, name: 'my one');

    await it.flow.start(const NewSessionAtHome());

    final launch = it.launched.single;
    expect(launch.folder, '$_home/work/panel');
    expect(launch.login, _c2);
    expect(launch.name, 'my one');
    expect(launch.sectionId, isNull);
  });

  /// Decision 10: a section of the owner's goes with the launch, and the
  /// window places the session once the helper sees it.
  test('a section of the owner\'s rides with the launch', () async {
    final it = await _Case().load();

    await it.flow.start(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );

    expect(it.launched.single.sectionId, 'sec-1');
  });

  /// The helper places a session only in the folder of the section: a folder
  /// the owner went to in the picker asks nothing of it.
  test('a section is not asked for when another folder is picked', () async {
    final it = await _Case().load();
    it.pick = () async => '$_home/work/panel/native';

    await it.flow.start(
      const NewSessionInFolder('~/work/panel', sectionId: 'sec-1'),
    );

    expect(it.launched.single.folder, '$_home/work/panel/native');
    expect(it.launched.single.sectionId, isNull);
  });

  /// Section 4: the login and the name are the folder's the owner went to in
  /// the picker, not the one it opened at.
  test('the login and the name follow the folder picked', () async {
    final it = await _Case().load();
    it.rows = [
      _row('~/work/saqlume', name: 'saqlume', slot: 'c1'),
      _row('~/work/kokjai', id: 'session-2', name: 'kokjai', slot: 'c2'),
    ];
    it.pick = () async => '$_home/work/kokjai';

    await it.flow.start(const NewSessionInFolder('~/work/saqlume'));

    final ask = it.asks.single;
    expect(ask.folder, '~/work/kokjai');
    expect(ask.preselected, _c2);
    expect(ask.name, 'kokjai-2');
  });

  test(
    'the name is the project\'s own for its sessions, where it has one',
    () async {
      final it = await _Case().load();
      it.rows = [_row('~/work/tez-taxi-monorepo', name: 'tez', slot: 'c1')];
      final asked = <String>[];
      it.pick = () async => '$_home/work/tez-taxi-monorepo';
      it.base = (folder) async {
        asked.add(folder);
        return 'tez';
      };

      await it.flow.start(const NewSessionInFolder('~/work/saqlume'));

      expect(asked, ['$_home/work/tez-taxi-monorepo']);
      expect(it.asks.single.name, 'tez-2');
    },
  );

  /// Section 4 and decision 4: one login shown, no row of logins and that
  /// login chosen.
  test('one login shown is chosen and no row is offered', () async {
    final it = await _Case(
      logins: [_c1, _c2.hiding(true), LaunchLogin.shared.hiding(true)],
    ).load();
    it.rows = [_row('~/work/panel', slot: 'c2')];

    await it.flow.start(const NewSessionAtHome());

    expect(it.asks.single.logins, isEmpty);
    expect(it.asks.single.preselected, _c1);
    expect(it.launched.single.login, _c1);
  });

  group('«+» on a session', () {
    /// Section 2: no picker; the sample's folder and its login, chosen in
    /// the row of logins — the owner's word of 2026-10-28, «при создании
    /// этой сессии не было выбора акаунта. нужно!»; the name is the
    /// folder's, not the session's.
    test('asks no folder and chooses the sample\'s login', () async {
      final it = await _Case().load();
      final sample = _row('~/work/saqlume/native', name: 'kj', slot: 'c2');
      it.rows = [sample];

      await it.flow.start(NewSessionLike(sample));

      expect(it.picks, isEmpty);
      final ask = it.asks.single;
      expect(ask.folder, '~/work/saqlume/native');
      expect(ask.logins, [_c1, _c2, LaunchLogin.shared]);
      expect(ask.preselected, _c2);
      expect(ask.name, 'native');
      expect(it.launched.single.folder, '$_home/work/saqlume/native');
      expect(it.launched.single.login, _c2);
    });

    /// The owner's word of 2026-11-15: «при создании новой сессии по кнопке
    /// у сессии предлагай основную папку, а не worktree, в которой сейчас
    /// работает сессия».
    test('in a worktree offers the main checkout\'s folder', () async {
      const worktree = '$_home/work/saqlume/.claude/worktrees/kj/native';
      final it = await _Case(
        mains: const {worktree: '$_home/work/saqlume/native'},
      ).load();
      final sample = _row(
        '~/work/saqlume/.claude/worktrees/kj/native',
        name: 'kj',
        slot: 'c2',
      );
      it.rows = [sample];

      await it.flow.start(NewSessionLike(sample));

      expect(it.picks, isEmpty);
      final ask = it.asks.single;
      expect(ask.folder, '~/work/saqlume/native');
      expect(ask.preselected, _c2);
      expect(ask.name, 'native');
      expect(it.launched.single.folder, '$_home/work/saqlume/native');
    });

    /// A folder the worktree alone has stays the sample's.
    test('in a worktree keeps its folder the main checkout lacks', () async {
      const worktree = '$_home/work/saqlume/.claude/worktrees/kj/fresh';
      final it = await _Case(
        onDisk: const {worktree},
        mains: const {worktree: '$_home/work/saqlume/fresh'},
      ).load();

      await it.flow.start(
        NewSessionLike(_row('~/work/saqlume/.claude/worktrees/kj/fresh')),
      );

      expect(it.picks, isEmpty);
      expect(it.launched.single.folder, worktree);
    });

    /// Section 3: a hidden login the sample signs in with is still its
    /// login, offered where the list has it.
    test('takes a hidden login of the sample\'s', () async {
      final it = await _Case(
        logins: [_c1, _c2.hiding(true), LaunchLogin.shared],
      ).load();

      await it.flow.start(NewSessionLike(_row('~/work/panel', slot: 'c2')));

      expect(it.asks.single.logins, [
        _c1,
        _c2.hiding(true),
        LaunchLogin.shared,
      ]);
      expect(it.asks.single.preselected, _c2.hiding(true));
    });

    /// With the sample's login the only one to offer there is nothing to
    /// choose: no row.
    test('offers no row with no other login', () async {
      final it = await _Case(
        logins: [_c1.hiding(true), _c2, LaunchLogin.shared.hiding(true)],
      ).load();

      await it.flow.start(NewSessionLike(_row('~/work/panel', slot: 'c2')));

      expect(it.asks.single.logins, isEmpty);
      expect(it.asks.single.preselected, _c2);
      expect(it.launched.single.login, _c2);
    });

    /// Section 3: a word no login on the list has. Launched quietly under
    /// another login it would not be the sample's: the row is shown, and
    /// nothing is chosen.
    test('with a word no login has offers the row and chooses none', () async {
      final it = await _Case().load();

      await it.flow.start(NewSessionLike(_row('~/work/panel', slot: 'gone')));

      expect(it.picks, isEmpty);
      expect(it.asks.single.logins, [_c1, _c2, LaunchLogin.shared]);
      expect(it.asks.single.preselected, isNull);
    });
  });

  /// Section 3 of `2026-10-18-launching-row-design.md`: the helper has
  /// not seen the first launch yet, and its row of a launch holds the name.
  test('a launch\'s row holds its name', () async {
    final it = await _Case().load();
    it.rows = const [
      LaunchingSession(
        id: 'launch:1',
        folder: '$_home/work/panel',
        name: 'panel',
      ),
    ].map((launch) => launch.asRow(home: _home)).toList();

    await it.flow.start(const NewSessionInFolder('~/work/panel'));

    expect(it.asks.single.name, 'panel-2');
  });

  /// Section 3: the flow keeps no names of its own. A session deleted, or a
  /// launch that failed, leaves its name free — the owner's word of
  /// 2026-10-18: «предложил создать solo-3, а не solo-2. solo-2 сейчас нет».
  test('a name nothing holds any more is free', () async {
    final it = await _Case().load();

    await it.flow.start(const NewSessionAtHome());
    await it.flow.start(const NewSessionAtHome());

    expect([for (final ask in it.asks) ask.name], ['panel', 'panel']);
  });

  group('one at a time', () {
    /// Review focus 3: a second «+» or ⌘N while the picker is open does
    /// nothing: AppKit would stack a second panel on the first.
    test('a second start while the picker is open opens no picker', () async {
      final it = await _Case().load();
      final picked = Completer<String?>();
      it.pick = () => picked.future;

      final first = it.flow.start(const NewSessionAtHome());
      expect(it.flow.busy, isTrue);
      await it.flow.start(const NewSessionInFolder('~/work/kokjai'));
      await it.flow.start(NewSessionLike(_row('~/work/panel')));

      expect(it.picks, hasLength(1));
      expect(it.asks, isEmpty);
      picked.complete('$_home/work/panel');
      await first;
      expect(it.launched, hasLength(1));
      expect(it.flow.busy, isFalse);
    });

    test('a second start while the dialog is open opens nothing', () async {
      final it = await _Case().load();
      final answered = Completer<NewSessionChoice?>();
      it.answer = (_) => answered.future;

      final first = it.flow.start(NewSessionLike(_row('~/work/panel')));
      await pumpEventQueue();
      expect(it.asks, hasLength(1));
      await it.flow.start(const NewSessionAtHome());

      expect(it.picks, isEmpty);
      expect(it.asks, hasLength(1));
      answered.complete(null);
      await first;
      expect(it.flow.busy, isFalse);

      await it.flow.start(const NewSessionAtHome());
      expect(it.picks, hasLength(1));
    });

    /// A picker the host could not open ends the turn too: the next press
    /// must not find the flow still taken.
    test('a picker that failed lets the next start through', () async {
      final it = await _Case().load();
      it.pick = () async => throw StateError('no panel');

      await expectLater(
        it.flow.start(const NewSessionAtHome()),
        throwsStateError,
      );

      expect(it.flow.busy, isFalse);
      it.pick = () async => null;
      await it.flow.start(const NewSessionAtHome());
      expect(it.picks, hasLength(2));
    });
  });
}
