import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/launch/launching_row.dart';

const home = '/Users/owner';

LaunchingSession launching({
  String id = 'launch:1',
  String folder = '$home/work/panel',
  String name = 'panel',
  String storage = '$home/.claude-auth-2',
  String? job,
  String? sectionId,
  bool shown = false,
  bool seen = false,
}) => LaunchingSession(
  id: id,
  folder: folder,
  name: name,
  storage: storage,
  job: job,
  sectionId: sectionId,
  shown: shown,
  seen: seen,
  startedAt: DateTime.utc(2026, 10, 18, 0, 30),
);

AgentSession helperRow({
  String id = 'session-9',
  String? job = 'ab12cd34',
  String cwd = '~/work/panel',
  ViewerSession? viewer,
}) => AgentSession(
  id: id,
  vendor: AgentVendor.claude,
  state: AgentSessionState.working,
  stateName: 'working',
  cwdBasename: 'panel',
  cwd: cwd,
  jobId: job,
  viewer: viewer,
);

void main() {
  /// Section 2 of `docs/records/2026-10-18-launching-row-design.md`.
  test('a launch stands as a row of its folder, by the helper\'s spelling', () {
    final row = launching(job: 'ab12cd34').asRow(home: home);

    expect(row.id, 'launch:1');
    expect(row.state, AgentSessionState.launching);
    expect(row.vendor, AgentVendor.claude);
    expect(row.startedBy, AgentSessionOrigin.owner);
    expect(row.name, 'panel');
    expect(row.cwd, '~/work/panel');
    expect(row.cwdBasename, 'panel');
    expect(row.accountSlot, 'c2');
    expect(row.jobId, 'ab12cd34');
    expect(row.startedAt, DateTime.utc(2026, 10, 18, 0, 30));
  });

  test('a launch under the shared login has no word', () {
    expect(launching(storage: '').asRow(home: home).accountSlot, isNull);
  });

  test('the helper\'s rows come first, and a launch after them', () {
    final rows = withLaunching(
      [helperRow(job: 'ffff0000')],
      [launching()],
      home: home,
    );

    expect([for (final row in rows) row.id], ['session-9', 'launch:1']);
  });

  test('a launch gives way to the helper\'s row of its job', () {
    final rows = withLaunching(
      [helperRow()],
      [launching(job: 'ab12cd34')],
      home: home,
    );

    expect([for (final row in rows) row.id], ['session-9']);
  });

  /// Once shown, the session is the helper's: a snapshot that loses its row
  /// a while, as a helper starting again does, does not bring the launch back.
  test('a launch the helper has shown stands as no row again', () {
    final rows = withLaunching(
      const [],
      [launching(job: 'ab12cd34', seen: true)],
      home: home,
    );

    expect(rows, isEmpty);
  });

  /// A codex launch has no job: the helper's row of codex's window on its
  /// terminal takes its place, and no row of a conversation there does.
  test('a codex launch gives way to the helper\'s row on its terminal', () {
    const tty = '/dev/ttys021';
    final codex = LaunchingSession(
      id: 'launch:t1',
      folder: '$home/work/panel',
      name: 'panel',
      vendor: AgentVendor.codex,
      tty: tty,
      sectionId: 'sec-1',
    );
    AgentSession codexRow({String? thread, String? on = tty}) => AgentSession(
      id: thread == null ? 'process-codex-1' : 'thread-codex-1',
      vendor: AgentVendor.codex,
      state: AgentSessionState.waitingInput,
      stateName: 'waitingInput',
      cwdBasename: 'panel',
      cwd: '~/work/panel',
      tty: on,
      threadId: thread,
    );

    final alone = withLaunching(const [], [codex], home: home).single;
    expect(alone.vendor, AgentVendor.codex);
    expect(alone.tty, tty);
    expect(alone.state, AgentSessionState.launching);
    expect(
      [
        for (final row in withLaunching(
          [codexRow(on: '/dev/ttys004'), codexRow(thread: 'abc')],
          [codex],
          home: home,
        ))
          row.id,
      ],
      ['process-codex-1', 'thread-codex-1', 'launch:t1'],
    );
    expect(
      [
        for (final row in withLaunching([codexRow()], [codex], home: home))
          row.id,
      ],
      ['process-codex-1'],
    );
    expect(launchingPlacements(const {}, [codexRow()], [codex]), {
      'process-codex-1': 'sec-1',
    });
  });

  /// A viewer showing the job is a tab, not the session.
  test('a viewer of the job does not take the launch\'s place', () {
    final viewer = ViewerSession(
      id: 'viewer-1',
      vendor: AgentVendor.claude,
      name: 'claude',
      pid: 40,
      startedAt: DateTime.utc(2026, 10, 18),
      tty: '/dev/ttys004',
      cwd: '~',
      cwdBasename: '~',
      inConversation: false,
    );
    final rows = withLaunching(
      [helperRow(id: 'viewer-1', viewer: viewer)],
      [launching(job: 'ab12cd34')],
      home: home,
    );

    expect([for (final row in rows) row.id], ['viewer-1', 'launch:1']);
  });

  /// Section 2: the owner's section from the first second, and the helper's
  /// row of the job held there until the settings say it is.
  group('the section of a launch', () {
    test('holds the launch while the helper has no row', () {
      expect(
        launchingPlacements({'other': 'sec-2'}, [helperRow(job: 'ffff0000')], [
          launching(sectionId: 'sec-1'),
        ]),
        {'other': 'sec-2', 'launch:1': 'sec-1'},
      );
    });

    test('holds the helper\'s row of the job until the settings place it', () {
      expect(
        launchingPlacements(
          const {},
          [helperRow()],
          [launching(job: 'ab12cd34', sectionId: 'sec-1')],
        ),
        {'session-9': 'sec-1'},
      );
    });

    test('gives way to what the settings say of the row', () {
      expect(
        launchingPlacements({'session-9': 'sec-3'}, [helperRow()], [
          launching(job: 'ab12cd34', sectionId: 'sec-1'),
        ]),
        {'session-9': 'sec-3'},
      );
    });

    test('holds no row of a launch the helper has shown', () {
      expect(
        launchingPlacements(const {}, const [], [
          launching(job: 'ab12cd34', sectionId: 'sec-1', seen: true),
        ]),
        isEmpty,
      );
    });

    test('is nothing for a launch with no section', () {
      final settings = {'other': 'sec-2'};

      expect(
        launchingPlacements(settings, [helperRow()], [launching()]),
        same(settings),
      );
    });
  });

  test('the row in front of the owner is the shown launch with no job', () {
    expect(
      shownLaunchRow([
        launching(id: 'launch:1'),
        launching(id: 'launch:2', shown: true),
      ]),
      'launch:2',
    );
    expect(shownLaunchRow([launching(shown: true, job: 'ab12cd34')]), isNull);
  });
}
