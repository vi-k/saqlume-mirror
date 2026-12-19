import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/fallback_agents.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';

/// An entry as `claude agents --json --all` writes it, every field of the
/// design's list, with `waitingFor` carrying a string no result may hold.
Map<String, Object?> entry({
  Object? kind = 'background',
  Object? id = '975e0f1b',
  Object? cwd = '/Users/owner/work/panel',
  Object? name = 'kj',
  Object? state = 'blocked',
}) => {
  'cwd': cwd,
  'id': id,
  'kind': kind,
  'name': name,
  'pid': 4242,
  'sessionId': 'c0ffee00-0000-4000-8000-000000000001',
  'startedAt': '2026-10-17T08:00:00.000Z',
  'state': state,
  'status': 'idle',
  'waitingFor': _conversation,
};

/// What stands in `waitingFor`: the conversation's own text.
const _conversation = 'SAQLUME-CASE-CONVERSATION-TEXT';

List<FallbackAgent> parse(List<Object?> entries) =>
    parseFallbackAgents(jsonEncode(entries), home: '/Users/owner');

void main() {
  test('a background job becomes a row with its folder under ~', () {
    final agents = parse([entry()]);

    expect(agents, [
      const FallbackAgent(
        job: '975e0f1b',
        folder: '~/work/panel',
        name: 'kj',
        state: 'blocked',
      ),
    ]);
    final row = agents.single.asRow;
    expect(row.jobId, '975e0f1b');
    expect(row.vendor, AgentVendor.claude);
    expect(row.cwd, '~/work/panel');
    expect(row.cwdBasename, 'panel');
    expect(row.name, 'kj');
    expect(row.stateName, 'blocked');
    expect(row.tty, isNull);
    // A press on it opens its console: no terminal holds it.
    expect(hasNoConsole(row), isTrue);
  });

  /// `waitingFor` is the conversation's text, and the app reads none.
  test('the conversation\'s text reaches no field of the result', () {
    final agent = parse([entry()]).single;
    final row = agent.asRow;

    expect([
      agent.job,
      agent.folder,
      agent.name,
      agent.state,
      row.id,
      row.stateName,
      row.cwd,
      row.cwdBasename,
      row.name,
    ], everyElement(isNot(contains(_conversation))));
  });

  /// Review focus of the step 2 plan: the id goes on `claude attach`'s
  /// command line when the row is pressed.
  test('an entry whose job id has the wrong shape is dropped', () {
    final agents = parse([
      for (final wrong in <Object?>[
        '975E0F1B',
        '975e0f1',
        '975e0f1b0',
        '975e0f1b\n',
        '../../etc',
        '975e0f1b; rm -rf ~',
        '',
        42,
        null,
      ])
        entry(id: wrong),
      entry(id: 'aaaa0001', name: 'right'),
    ]);

    expect(agents.map((agent) => agent.job), ['aaaa0001']);
  });

  /// An interactive session is a terminal's, and its row is the helper's.
  test('only background entries become rows', () {
    final agents = parse([
      entry(kind: 'interactive', id: 'aaaa0001'),
      entry(kind: 'Background', id: 'aaaa0002'),
      entry(kind: null, id: 'aaaa0003'),
      entry(id: 'aaaa0004'),
    ]);

    expect(agents.map((agent) => agent.job), ['aaaa0004']);
  });

  test('output that is not a list of entries is nothing', () {
    for (final output in [
      '',
      'claude: command not found',
      '{"id": "975e0f1b"}',
      '[1, "975e0f1b", null, []]',
    ]) {
      expect(
        parseFallbackAgents(output, home: '/Users/owner'),
        isEmpty,
        reason: output,
      );
    }
  });

  test('a folder that is not a path drops the entry; a name or a word that '
      'is not one is left out', () {
    final agents = parse([
      entry(id: 'aaaa0001', cwd: 'work/panel'),
      entry(id: 'aaaa0002', cwd: '/Users/owner/work\npanel'),
      entry(id: 'aaaa0003', cwd: null),
      entry(id: 'aaaa0004', cwd: '/Users/other/panel', name: 'a\x1b[2Jb'),
      entry(id: 'aaaa0005', cwd: '~/work', name: '', state: 'Working!'),
      entry(id: 'aaaa0006', cwd: '/Users/owner', name: 42, state: 7),
    ]);

    expect(agents, [
      const FallbackAgent(
        job: 'aaaa0004',
        folder: '/Users/other/panel',
        state: 'blocked',
      ),
      const FallbackAgent(job: 'aaaa0005', folder: '~/work', state: ''),
      const FallbackAgent(job: 'aaaa0006', folder: '~', state: ''),
    ]);
  });

  group('the asking', () {
    String answer(List<Map<String, Object?>> entries) => jsonEncode(entries);

    test('asks at once and every five seconds while resumed, and keeps its '
        'rows while paused', () {
      fakeAsync((time) {
        var asked = 0;
        final fallback = FallbackAgents(
          home: '/Users/owner',
          ask: () async {
            asked += 1;
            return answer([entry()]);
          },
        );
        var told = 0;
        fallback.addListener(() => told += 1);

        fallback.resume();
        time.flushMicrotasks();
        expect(asked, 1);
        expect(fallback.agents.single.job, '975e0f1b');
        expect(told, 1);

        time.elapse(const Duration(seconds: 10));
        expect(asked, 3);
        // The same answer is no news.
        expect(told, 1);

        fallback.pause();
        time.elapse(const Duration(seconds: 30));
        expect(asked, 3);
        expect(fallback.agents, hasLength(1));

        fallback.dispose();
        expect(time.pendingTimers, isEmpty);
      });
    });

    test('retires for good, and a late answer is dropped', () {
      fakeAsync((time) {
        final answers = <Completer<String?>>[];
        final fallback = FallbackAgents(
          home: '/Users/owner',
          ask: () {
            answers.add(Completer());
            return answers.last.future;
          },
        );
        fallback.resume();
        time.flushMicrotasks();
        answers.single.complete(answer([entry()]));
        time.elapse(const Duration(seconds: 5));
        expect(fallback.agents, hasLength(1));
        expect(answers, hasLength(2));

        fallback.retire();
        answers.last.complete(answer([entry(), entry(id: 'aaaa0001')]));
        fallback.resume();
        time.elapse(const Duration(seconds: 30));

        expect(fallback.isRetired, isTrue);
        expect(fallback.agents, isEmpty);
        expect(answers, hasLength(2));
        expect(time.pendingTimers, isEmpty);
        fallback.dispose();
      });
    });

    test('asks one question at a time, and a failed one keeps the rows', () {
      fakeAsync((time) {
        final answers = <Completer<String?>>[];
        final fallback = FallbackAgents(
          home: '/Users/owner',
          ask: () {
            answers.add(Completer());
            return answers.last.future;
          },
        );
        fallback.resume();
        time.flushMicrotasks();
        answers.single.complete(answer([entry()]));
        time.elapse(const Duration(seconds: 5));

        // An answer slower than the beat: no second question meanwhile.
        time.elapse(const Duration(seconds: 12));
        expect(answers, hasLength(2));
        answers.last.complete(null);
        time.elapse(const Duration(seconds: 5));
        expect(answers, hasLength(3));
        answers.last.completeError(const ProcessException('claude', []));
        time.flushMicrotasks();

        expect(fallback.agents.single.job, '975e0f1b');
        fallback.dispose();
        expect(time.pendingTimers, isEmpty);
      });
    });
  });

  group('claude agents', () {
    late Directory home;

    setUp(() {
      home = Directory.systemTemp.createTempSync('saqlume-fallback-');
      addTearDown(() => home.deleteSync(recursive: true));
    });

    /// A `claude` of the case's own: a shell script that says what it was
    /// given.
    String claude(String body) {
      final script = File('${home.path}/claude')
        ..writeAsStringSync('#!/bin/sh\n$body\n');
      Process.runSync('/bin/chmod', ['755', script.path]);
      return script.path;
    }

    test('is asked by its path, in the home, with the console\'s environment '
        'alone', () async {
      final path = claude(
        r'printf "%s|%s|%s|%s" "$*" "$(/bin/pwd -P)" "$SAQLUME_CASE" '
        r'"${FLUTTER_TEST-unset}"',
      );

      final output = await askClaudeAgents(
        claude: () async => path,
        environment: const {'SAQLUME_CASE': 'console', 'PATH': '/usr/bin:/bin'},
        home: home.path,
        // The case is of the path and the environment, not of patience:
        // beside other sessions' builds the script took longer than the
        // five seconds a real claude is given (tasks 178 and 180).
        patience: const Duration(seconds: 60),
      );

      expect(
        output,
        'agents --json --all|${home.resolveSymbolicLinksSync()}|console|unset',
      );
    });

    test('no claude, a failure and a hang are nothing', () async {
      const environment = {'PATH': '/usr/bin:/bin'};
      expect(
        await askClaudeAgents(
          claude: () async => null,
          environment: environment,
          home: home.path,
        ),
        isNull,
      );
      expect(
        await askClaudeAgents(
          claude: () async => '${home.path}/missing',
          environment: environment,
          home: home.path,
        ),
        isNull,
      );
      final failing = claude('echo "[]"; exit 3');
      expect(
        await askClaudeAgents(
          claude: () async => failing,
          environment: environment,
          home: home.path,
        ),
        isNull,
      );
      final hanging = claude('exec /bin/sleep 30');
      final watch = Stopwatch()..start();
      expect(
        await askClaudeAgents(
          claude: () async => hanging,
          environment: environment,
          home: home.path,
          patience: const Duration(milliseconds: 200),
        ),
        isNull,
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  test('Linux builds none and asks claude nothing: its jobs would come '
      'past the helper\'s own rows (task 111)', () {
    var asked = 0;
    Future<String?> ask() async {
      asked++;
      return '[]';
    }

    expect(
      fallbackAgentsOn(PlacesSystem.linux, ask: ask, home: '/home/a'),
      isNull,
    );
    final mac = fallbackAgentsOn(PlacesSystem.macos, ask: ask, home: '/u/a');
    expect(mac, isNotNull);
    mac!.dispose();
    expect(asked, 0);
  });
}
