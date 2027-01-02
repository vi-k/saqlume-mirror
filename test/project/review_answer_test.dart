import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/review_answer.dart';
import 'package:saqlume/project/review_link.dart';

import '../support/host_doubles.dart';

final ReviewLink _gitLab = reviewLink(
  Uri.parse('https://gitlab.com/group/project/-/merge_requests/7'),
)!;
final ReviewLink _gitHub = reviewLink(
  Uri.parse('https://github.com/owner/repo/pull/7'),
)!;

/// As gitlab.com answered of a merge request of `gitlab-org/cli`,
/// 2027-01-02.
Map<String, Object?> _merge([Map<String, Object?> other = const {}]) => {
  'title': 'fix(docs): remove index',
  'state': 'opened',
  'draft': false,
  'conflicts': false,
  'detailedMergeStatus': 'MERGEABLE',
  'approved': true,
  'approvalsRequired': 0,
  'approvalsLeft': 0,
  'approvedBy': {'nodes': <Object?>[]},
  'headPipeline': {'status': 'SUCCESS'},
  'resolvableDiscussionsCount': 0,
  'resolvedDiscussionsCount': 0,
  ...other,
};

Map<String, Object?> _pull([Map<String, Object?> other = const {}]) => {
  'title': 'a pull',
  'state': 'OPEN',
  'isDraft': false,
  'mergeable': 'MERGEABLE',
  'reviewDecision': null,
  'latestOpinionatedReviews': {'nodes': <Object?>[]},
  'reviewThreads': {'nodes': <Object?>[]},
  'commits': {'nodes': <Object?>[]},
  ...other,
};

Map<String, Object?> _rollup(
  String state, {
  Map<String, int> runs = const {},
  Map<String, int> statuses = const {},
}) => {
  'commits': {
    'nodes': [
      {
        'commit': {
          'statusCheckRollup': {
            'state': state,
            'contexts': {
              'checkRunCountsByState': [
                for (final MapEntry(:key, :value) in runs.entries)
                  {'state': key, 'count': value},
              ],
              'statusContextCountsByState': [
                for (final MapEntry(:key, :value) in statuses.entries)
                  {'state': key, 'count': value},
              ],
            },
          },
        },
      },
    ],
  },
};

void main() {
  ReviewSign signOf(ReviewState state) => reviewSign(state);

  group('the sign is the weightiest word', () {
    test('of a merge request', () {
      final by = {
        'nodes': [
          {'id': 1},
        ],
      };
      for (final (other, sign) in <(Map<String, Object?>, ReviewSign)>[
        ({'state': 'merged', 'conflicts': true}, ReviewSign.merged),
        ({'state': 'closed', 'draft': true}, ReviewSign.closed),
        (
          {
            'draft': true,
            'headPipeline': {'status': 'FAILED'},
          },
          ReviewSign.draft,
        ),
        ({'conflicts': true, 'approvedBy': by}, ReviewSign.broken),
        (
          {
            'headPipeline': {'status': 'FAILED'},
            'approvedBy': by,
          },
          ReviewSign.broken,
        ),
        (
          {
            'headPipeline': {'status': 'RUNNING'},
            'approvedBy': by,
          },
          ReviewSign.running,
        ),
        ({'approvedBy': by}, ReviewSign.approved),
        ({'approvedBy': by, 'headPipeline': null}, ReviewSign.approved),
        ({}, ReviewSign.passed),
        ({'headPipeline': null}, ReviewSign.open),
        (
          {
            'headPipeline': {'status': 'CANCELED'},
          },
          ReviewSign.open,
        ),
        (
          {
            'headPipeline': {'status': 'SKIPPED'},
          },
          ReviewSign.open,
        ),
        (
          {
            'headPipeline': {'status': 'MANUAL'},
          },
          ReviewSign.open,
        ),
      ]) {
        expect(signOf(gitLabReview(_merge(other))), sign, reason: '$other');
      }
    });

    test('of a pull request', () {
      final by = {
        'nodes': [
          {'state': 'APPROVED'},
          {'state': 'CHANGES_REQUESTED'},
        ],
      };
      for (final (other, sign) in <(Map<String, Object?>, ReviewSign)>[
        ({'state': 'MERGED'}, ReviewSign.merged),
        ({'state': 'CLOSED'}, ReviewSign.closed),
        ({'isDraft': true}, ReviewSign.draft),
        ({'mergeable': 'CONFLICTING'}, ReviewSign.broken),
        (_rollup('FAILURE', runs: {'FAILURE': 1}), ReviewSign.broken),
        (_rollup('ERROR', statuses: {'ERROR': 1}), ReviewSign.broken),
        (
          _rollup('PENDING', runs: {'IN_PROGRESS': 1, 'SUCCESS': 4}),
          ReviewSign.running,
        ),
        ({'latestOpinionatedReviews': by}, ReviewSign.approved),
        (
          {'latestOpinionatedReviews': by, 'reviewDecision': 'REVIEW_REQUIRED'},
          ReviewSign.open,
        ),
        (_rollup('SUCCESS'), ReviewSign.passed),
        ({}, ReviewSign.open),
      ]) {
        expect(signOf(gitHubReview(_pull(other))), sign, reason: '$other');
      }
    });
  });

  test('a cancelled check is no failed one, whatever GitHub calls them '
      'together', () {
    final state = gitHubReview(
      _pull(_rollup('FAILURE', runs: {'CANCELLED': 1, 'SUCCESS': 3})),
    );
    expect(state.ci, ReviewCi.cancelled);
    expect(signOf(state), ReviewSign.open);
  });

  test('approvals: of how many, and none of a request that needs none', () {
    final none = gitLabReview(_merge());
    expect((none.approved, none.approvalsNeeded), (false, null));
    final half = gitLabReview(
      _merge({
        'approvalsRequired': 2,
        'approvalsLeft': 1,
        'approved': false,
        'approvedBy': {
          'nodes': [
            {'id': 1},
          ],
        },
      }),
    );
    expect(
      (half.approved, half.approvedBy, half.approvalsNeeded),
      (false, 1, 2),
    );
  });

  test('the conflict still worked out is said so, and asked of soon', () {
    for (final state in [
      gitLabReview(_merge({'detailedMergeStatus': 'CHECKING'})),
      gitHubReview(_pull({'mergeable': 'UNKNOWN'})),
      gitHubOpenReview({'state': 'open', 'mergeable': null}),
    ]) {
      expect(state.conflict, ReviewConflict.checking);
      expect(state.moves, isTrue);
    }
  });

  test('a word this build does not know is said as it is, not as failed', () {
    final state = gitLabReview(
      _merge({
        'headPipeline': {'status': 'PONDERING'},
      }),
    );
    expect((state.ci, state.ciWord), (ReviewCi.other, 'pondering'));
  });

  test('threads not resolved are counted', () {
    expect(
      gitLabReview(
        _merge({
          'resolvableDiscussionsCount': 5,
          'resolvedDiscussionsCount': 3,
        }),
      ).threads,
      2,
    );
    expect(
      gitHubReview(
        _pull({
          'reviewThreads': {
            'nodes': [
              {'isResolved': false},
              {'isResolved': true},
            ],
          },
        }),
      ).threads,
      1,
    );
  });

  group('GitHub without a login', () {
    Map<String, Object?> run(String status, [String? conclusion]) => {
      'status': status,
      'conclusion': conclusion,
    };
    ReviewState read(
      List<Map<String, Object?>> runs, {
      int? total,
      Map<String, Object?>? status,
    }) => gitHubOpenReview(
      {'state': 'open', 'mergeable': true, 'title': 't'},
      runs: {'total_count': total ?? runs.length, 'check_runs': runs},
      status: status ?? {'state': 'pending', 'total_count': 0},
    );

    test('a CI that writes statuses alone counts', () {
      final state = read(
        [run('completed', 'success')],
        status: {'state': 'failure', 'total_count': 1},
      );
      expect(state.ci, ReviewCi.failed);
      expect(
        read([], status: {'state': 'success', 'total_count': 2}).ci,
        ReviewCi.passed,
      );
    });

    test('no status at all is not one going', () {
      expect(read([run('completed', 'success')]).ci, ReviewCi.passed);
      expect(read([]).ci, ReviewCi.none);
    });

    test('a part of the checks is no pass', () {
      final state = read([run('completed', 'success')], total: 1170);
      expect(state.ci, ReviewCi.none);
      expect(state.checksSeen, (seen: 1, of: 1170));
      final failed = read([run('completed', 'failure')], total: 1170);
      expect((failed.ci, failed.checksSeen), (ReviewCi.failed, null));
    });
  });

  group('asked', () {
    Future<ReviewRefused> refusal(HostDouble host, ReviewLink link) async {
      try {
        await askReview(host.asks, link);
      } on ReviewRefused catch (error) {
        return error;
      }
      fail('it answered');
    }

    test('GitLab gets one question with the login of its server', () async {
      final host = HostDouble(
        (_, _) async => hostSaid(
          jsonEncode({
            'data': {
              'project': {'mergeRequest': _merge()},
            },
          }),
        ),
      )..tools.logins['gitlab.com'] = 'glpat-FAKE';
      final state = await askReview(host.asks, _gitLab);
      expect(state.signedIn, isTrue);
      final (:uri, :headers, :body) = host.asked.single;
      expect('$uri', 'https://gitlab.com/api/graphql');
      expect(headers['Authorization'], 'Bearer glpat-FAKE');
      expect((jsonDecode(body!) as Map)['variables'], {
        'project': 'group/project',
        'number': '7',
      });
      expect(body, isNot(contains('mutation')));
    });

    test('an older GitLab is asked without the fields it does not '
        'know', () async {
      final host = HostDouble(
        (_, body) async => hostSaid(
          body!.contains('approvedBy')
              ? jsonEncode({
                  'errors': [
                    {
                      'message': "Field 'approvalsLeft' doesn't exist on type",
                      'extensions': {'code': 'undefinedField'},
                    },
                  ],
                })
              : jsonEncode({
                  'data': {
                    'project': {
                      'mergeRequest': {
                        'title': 't',
                        'state': 'opened',
                        'draft': false,
                        'conflicts': false,
                        'headPipeline': {'status': 'SUCCESS'},
                      },
                    },
                  },
                }),
        ),
      );
      final state = await askReview(host.asks, _gitLab);
      expect(state.ci, ReviewCi.passed);
      expect((state.approvedBy, state.threads), (null, null));
    });

    test('a server of the owner\'s own is not asked without a login', () async {
      final host = HostDouble((_, _) async => hostSaid('{}'));
      final link = reviewLink(
        Uri.parse('https://git.example.com/a/b/-/merge_requests/1'),
      )!;
      expect((await refusal(host, link)).trouble, ReviewTrouble.noLogin);
      expect(host.asked, isEmpty);
    });

    test('GitHub with a login gets one question, without one three', () async {
      final host = HostDouble(
        (uri, body) async => hostSaid(
          body != null
              ? jsonEncode({
                  'data': {
                    'repository': {'pullRequest': _pull()},
                  },
                })
              : uri.path.endsWith('/check-runs')
              ? '{"total_count": 1, "check_runs": '
                    '[{"status": "completed", "conclusion": "success"}]}'
              : uri.path.endsWith('/status')
              ? '{"state": "failure", "total_count": 1}'
              : '{"state": "open", "title": "t", "mergeable": true, '
                    '"head": {"sha": "abcdef1234"}}',
        ),
      )..tools.gitHub = 'gho_FAKE';
      await askReview(host.asks, _gitHub);
      expect('${host.asked.single.uri}', 'https://api.github.com/graphql');

      final stranger = HostDouble(host.answer);
      final state = await askReview(stranger.asks, _gitHub);
      expect(state.ci, ReviewCi.failed);
      expect(state.signedIn, isFalse);
      expect(
        [for (final ask in stranger.asked) ask.uri.path],
        [
          '/repos/owner/repo/pulls/7',
          '/repos/owner/repo/commits/abcdef1234/check-runs',
          '/repos/owner/repo/commits/abcdef1234/status',
        ],
      );
      expect(
        stranger.asked.every((ask) => ask.headers['Authorization'] == null),
        isTrue,
      );
    });

    test('a refused login, a request not shown, a limit', () async {
      Future<ReviewRefused> refused(
        ReviewLink link,
        int code, {
        String body = '{}',
        Map<String, String> headers = const {},
        bool signedIn = true,
      }) {
        final host = HostDouble(
          (_, _) async => hostSaid(body, code: code, headers: headers),
        );
        if (signedIn) {
          host.tools
            ..gitHub = 'gho_FAKE'
            ..logins['gitlab.com'] = 'glpat-FAKE';
        }
        return refusal(host, link);
      }

      final now = DateTime(2027, 1, 2, 15);
      await withClock(Clock.fixed(now), () async {
        expect(
          (await refused(_gitLab, 401)).trouble,
          ReviewTrouble.loginRefused,
        );
        expect(
          (await refused(
            _gitLab,
            200,
            body: '{"data": {"project": null}}',
          )).trouble,
          ReviewTrouble.noAccess,
        );
        expect(
          (await refused(
            _gitLab,
            200,
            body: '{"data": {"project": null}}',
            signedIn: false,
          )).trouble,
          ReviewTrouble.noLogin,
        );
        expect(
          (await refused(_gitHub, 404, signedIn: false)).trouble,
          ReviewTrouble.noLogin,
        );
        final wait = await refused(
          _gitLab,
          429,
          headers: {'retry-after': '90'},
        );
        expect(wait.trouble, ReviewTrouble.limited);
        expect(wait.until, now.add(const Duration(seconds: 90)));
        final reset = now.add(const Duration(minutes: 20));
        final spent = {
          'x-ratelimit-remaining': '0',
          'x-ratelimit-reset': '${reset.millisecondsSinceEpoch ~/ 1000}',
        };
        // GitHub's GraphQL says it with a 200.
        final said = await refused(
          _gitHub,
          200,
          body: '{"errors": [{"type": "RATE_LIMITED"}]}',
          headers: spent,
        );
        expect((said.trouble, said.until), (ReviewTrouble.limited, reset));
        final open = await refused(
          _gitHub,
          403,
          headers: spent,
          signedIn: false,
        );
        expect((open.trouble, open.until), (ReviewTrouble.limited, reset));
      });
    });
  });
}
