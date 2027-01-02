import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/commit_pulls.dart';
import 'package:saqlume/project/host_asks.dart';
import 'package:saqlume/project/host_tokens.dart';
import 'package:saqlume/project/worktree_list.dart';

import '../support/host_doubles.dart';

/// Requests whose host answers what [get] does, asked with the login
/// [gitHub].
CommitPulls pullsOf({
  required FutureOr<Object?> Function(Uri uri, Map<String, String> headers) get,
  String? gitHub,
}) => CommitPulls(
  asks: HostAsks(
    send: (uri, headers, _) async =>
        hostSaid(jsonEncode(await get(uri, headers))),
    tokens: HostTokens(run: (ToolsDouble()..gitHub = gitHub).run),
  ),
);

void main() {
  const gitHub = (host: RepoHost.gitHub, url: 'https://github.com/o/r');
  const gitLab = (
    host: RepoHost.gitLab,
    url: 'https://gitlab.example.com:8443/group/sub/project',
  );

  Map<String, Object?> githubPull(
    int number, {
    String state = 'open',
    String? mergedAt,
    bool draft = false,
  }) => {
    'number': number,
    'title': 'pull $number',
    'html_url': 'https://github.com/o/r/pull/$number',
    'state': state,
    'merged_at': mergedAt,
    'draft': draft,
  };

  test('GitHub is asked for the pulls of the commit, with the token', () async {
    final asked = <(String, Map<String, String>)>[];
    final pulls = pullsOf(
      get: (uri, headers) async {
        asked.add(('$uri', headers));
        return [githubPull(7)];
      },
      gitHub: 'secret',
    );
    await pulls.ask(gitHub, 'f0');
    expect(
      asked.single.$1,
      'https://api.github.com/repos/o/r/commits/f0/pulls',
    );
    expect(asked.single.$2['Authorization'], 'Bearer secret');
    expect(pulls.of(gitHub, 'f0').value, [
      (
        number: 7,
        title: 'pull 7',
        url: 'https://github.com/o/r/pull/7',
        state: PullState.open,
      ),
    ]);
  });

  test('GitLab is asked by the project path, port and subgroups kept, '
      'with no token where glab has none', () async {
    final asked = <(String, Map<String, String>)>[];
    final pulls = pullsOf(
      get: (uri, headers) async {
        asked.add(('$uri', headers));
        return [
          {
            'iid': 3,
            'title': 'the merge',
            'web_url': '${gitLab.url}/-/merge_requests/3',
            'state': 'merged',
          },
        ];
      },
    );
    await pulls.ask(gitLab, 'f0');
    expect(
      asked.single.$1,
      'https://gitlab.example.com:8443/api/v4/projects/'
      'group%2Fsub%2Fproject/repository/commits/f0/merge_requests',
    );
    expect(asked.single.$2.containsKey('Authorization'), isFalse);
    expect(pulls.of(gitLab, 'f0').value?.single.state, PullState.merged);
    expect(pulls.of(gitLab, 'f0').value?.single.number, 3);
  });

  test('the merged request is the one shown; the states read', () {
    expect(gitHubPull(githubPull(1, draft: true))?.state, PullState.draft);
    expect(gitHubPull(githubPull(1, state: 'closed'))?.state, PullState.closed);
    expect(
      gitHubPull(githubPull(1, state: 'closed', mergedAt: 'x'))?.state,
      PullState.merged,
    );
    expect(
      gitLabMerge({
        'iid': 1,
        'title': 't',
        'web_url': 'u',
        'state': 'opened',
        'draft': true,
      })?.state,
      PullState.draft,
    );
    expect(gitHubPull({'number': 'one'}), isNull);
  });

  test('all of them: merged, open, draft, closed, each in the order '
      'the host gave', () async {
    final pulls = pullsOf(
      get: (_, _) async => [
        githubPull(1, state: 'closed'),
        githubPull(2),
        githubPull(3, draft: true),
        githubPull(4, state: 'closed', mergedAt: '2026-11-09T00:00:00Z'),
        githubPull(5),
        githubPull(6, state: 'closed'),
      ],
    );
    await pulls.ask(gitHub, 'f0');
    expect(
      [for (final pull in pulls.of(gitHub, 'f0').value!) pull.number],
      [4, 2, 5, 3, 1, 6],
    );
  });

  test('an answer that is no list is a failure, not none', () async {
    final pulls = pullsOf(get: (_, _) async => {'message': 'Not Found'});
    await pulls.ask(gitHub, 'f0');
    expect(pulls.of(gitHub, 'f0').value, isNull);
  });

  test('one ask at a time; any answer kept five minutes, then asked '
      'again with the last one still shown', () {
    fakeAsync((async) {
      withClock(async.getClock(DateTime(2026, 11, 9)), () {
        final asked = <String>[];
        var answer = <Object?>[githubPull(7)];
        var fails = false;
        final pulls = pullsOf(
          get: (uri, _) async {
            asked.add(uri.pathSegments[4]);
            await Future<void>.delayed(const Duration(seconds: 1));
            if (fails) throw StateError('offline');
            return answer;
          },
        );
        unawaited(pulls.ask(gitHub, 'found'));
        unawaited(pulls.ask(gitHub, 'found'));
        async.elapse(const Duration(seconds: 2));
        expect(asked, ['found']);
        expect(pulls.knows(gitHub, 'found'), isTrue);

        answer = [];
        unawaited(pulls.ask(gitHub, 'none'));
        async.elapse(const Duration(seconds: 2));
        expect(pulls.of(gitHub, 'none').value, isEmpty);

        fails = true;
        unawaited(pulls.ask(gitHub, 'failed'));
        async.elapse(const Duration(seconds: 2));
        expect(pulls.of(gitHub, 'failed').value, isNull);
        expect(asked, ['found', 'none', 'failed']);

        // Within five minutes nothing is asked again, whatever the answer.
        async.elapse(const Duration(minutes: 4));
        for (final hash in ['found', 'none', 'failed']) {
          expect(pulls.knows(gitHub, hash), isTrue);
          unawaited(pulls.ask(gitHub, hash));
        }
        async.elapse(const Duration(seconds: 2));
        expect(asked, hasLength(3));

        // Past them, every one is asked again; the one found stays shown
        // until the new answer comes, and the new answer replaces it.
        async.elapse(const Duration(minutes: 1));
        for (final hash in ['found', 'none', 'failed']) {
          expect(pulls.knows(gitHub, hash), isFalse);
        }
        fails = false;
        answer = [githubPull(7), githubPull(8)];
        unawaited(pulls.ask(gitHub, 'found'));
        async.elapse(const Duration(milliseconds: 500));
        expect(pulls.of(gitHub, 'found').value?.single.number, 7);
        async.elapse(const Duration(seconds: 1));
        expect(
          [for (final pull in pulls.of(gitHub, 'found').value!) pull.number],
          [7, 8],
        );
      });
    });
  });

  test('the login is asked for once a host, and a tool that fails is '
      'none', () async {
    var asked = 0;
    final seen = <String?>[];
    final pulls = CommitPulls(
      asks: HostAsks(
        send: (_, headers, _) async {
          seen.add(headers['Authorization']);
          return hostSaid('[]');
        },
        tokens: HostTokens(
          run: (_, _, {input}) {
            asked++;
            throw StateError('no gh');
          },
        ),
      ),
    );
    await pulls.ask(gitHub, 'a');
    await pulls.ask(gitHub, 'b');
    expect(asked, 1);
    expect(seen, [null, null]);
  });

  test('a login refused is read anew and tried once more', () {
    fakeAsync((async) {
      withClock(async.getClock(DateTime(2027)), () {
        final host = HostDouble((_, _) async => hostSaid('[]'))
          ..tools.gitHub = 'old';
        final pulls = CommitPulls(asks: host.asks);
        unawaited(pulls.ask(gitHub, 'a'));
        async.elapse(const Duration(minutes: 2));
        host.tools.gitHub = 'new';
        host.answer = (_, _) async => hostSaid(
          '[]',
          code: host.asked.last.headers['Authorization'] == 'Bearer new'
              ? 200
              : 401,
        );
        unawaited(pulls.ask(gitHub, 'b'));
        async.flushMicrotasks();
        expect(pulls.of(gitHub, 'b').value, isEmpty);
        expect(host.asked, hasLength(3));
      });
    });
  });

  test('a token glab gives for any server goes to none', () async {
    final host = HostDouble((_, _) async => hostSaid('[]'))
      ..tools.common = 'glpat-COMMON';
    await CommitPulls(asks: host.asks).ask(gitLab, 'a');
    expect(host.asked.single.headers.containsKey('Authorization'), isFalse);
  });
}
