import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';

import 'host_asks.dart';
import 'review_link.dart';
import 'worktree_list.dart';

/// Where a request stands.
enum ReviewStage { open, draft, merged, closed }

/// What the checks of a request's last commit came to: [none] has begun,
/// [manual] waits for a hand, [other] is a word this build does not know
/// ([ReviewState.ciWord]).
enum ReviewCi {
  none,
  running,
  passed,
  failed,
  cancelled,
  skipped,
  manual,
  other,
}

/// Whether the request merges: [checking] while the site works it out.
enum ReviewConflict { unknown, checking, none, conflict }

/// What GitHub or GitLab says of a request (task 645).
final class ReviewState {
  const ReviewState({
    required this.title,
    required this.stage,
    this.ci = ReviewCi.none,
    this.ciWord,
    this.checksSeen,
    this.approved = false,
    this.approvedBy,
    this.approvalsNeeded,
    this.changesAsked = false,
    this.conflict = ReviewConflict.unknown,
    this.threads,
    this.signedIn = true,
  });

  final String title;
  final ReviewStage stage;
  final ReviewCi ci;

  /// The site's own word of [ReviewCi.other].
  final String? ciWord;

  /// How many of the checks the answer held, where it held not all of them
  /// and none that failed: neither passed nor failed can be said.
  final ({int seen, int of})? checksSeen;

  /// Whether the request has the approvals it needs, or one where the site
  /// does not say how many.
  final bool approved;

  /// How many approved it; null where the site did not say.
  final int? approvedBy;

  /// How many have to; null where the site does not say, or needs none.
  final int? approvalsNeeded;
  final bool changesAsked;
  final ReviewConflict conflict;

  /// The threads not resolved yet; null where the site did not say.
  final int? threads;

  /// Whether the site was asked with the owner's login.
  final bool signedIn;

  /// Whether the next ask comes soon: what the site says now is on its way
  /// to something else.
  bool get moves =>
      (stage == ReviewStage.open || stage == ReviewStage.draft) &&
      (ci == ReviewCi.running || conflict == ReviewConflict.checking);

  /// Whether the request is over: asked of by its card alone.
  bool get over => stage == ReviewStage.merged || stage == ReviewStage.closed;
}

/// The one sign of a request, the weightiest first.
enum ReviewSign {
  merged,
  closed,
  draft,
  broken,
  running,
  approved,
  passed,
  open,
}

/// The sign of [state]: merged; closed; a draft; a conflict or failed
/// checks, both the author's to mend; checks going; approved; checks passed;
/// open.
ReviewSign reviewSign(ReviewState state) => switch (state) {
  ReviewState(stage: ReviewStage.merged) => ReviewSign.merged,
  ReviewState(stage: ReviewStage.closed) => ReviewSign.closed,
  ReviewState(stage: ReviewStage.draft) => ReviewSign.draft,
  ReviewState(conflict: ReviewConflict.conflict) ||
  ReviewState(ci: ReviewCi.failed) => ReviewSign.broken,
  ReviewState(ci: ReviewCi.running) => ReviewSign.running,
  ReviewState(approved: true) => ReviewSign.approved,
  ReviewState(ci: ReviewCi.passed) => ReviewSign.passed,
  _ => ReviewSign.open,
};

/// Why a request has no state.
enum ReviewTrouble {
  /// The owner's tool has no login for the server.
  noLogin,

  /// The server refused the login.
  loginRefused,

  /// The server shows no such request to this login.
  noAccess,

  /// The server asked to wait.
  limited,

  /// No answer came.
  noAnswer,
}

/// An ask that brought no state: [trouble], and until when the server is to
/// be left alone, where it said so.
final class ReviewRefused implements Exception {
  const ReviewRefused(this.trouble, {this.until});
  final ReviewTrouble trouble;
  final DateTime? until;

  @override
  String toString() => 'ReviewRefused(${trouble.name})';
}

/// Asks the site of [link] for its state by [asks]; throws [ReviewRefused],
/// or whatever kept the answer away. A server of the owner's own is not asked
/// without a login.
Future<ReviewState> askReview(HostAsks asks, ReviewLink link) async {
  final token = await asks.tokens.of(link.host, link.server);
  if (asks.tokens.refused(link.host, link.server)) {
    throw const ReviewRefused(ReviewTrouble.loginRefused);
  }
  return switch (link.host) {
    RepoHost.gitHub when token == null => _gitHubOpen(asks, link),
    RepoHost.gitHub => _gitHub(asks, link),
    RepoHost.gitLab when token == null && link.server != 'gitlab.com' =>
      throw const ReviewRefused(ReviewTrouble.noLogin),
    RepoHost.gitLab => _gitLab(asks, link),
  };
}

// GitLab ------------------------------------------------------------------

/// The fields an older server may not know are in [more] alone.
String _gitLabQuery({required bool more}) =>
    'query(\$project: ID!, \$number: String!) { '
    'project(fullPath: \$project) { mergeRequest(iid: \$number) { '
    'title state draft conflicts headPipeline { status } '
    '${more ? 'detailedMergeStatus approved approvalsRequired approvalsLeft '
              'approvedBy(first: 100) { nodes { id } } '
              'resolvableDiscussionsCount resolvedDiscussionsCount ' : ''}'
    '} } }';

Future<ReviewState> _gitLab(HostAsks asks, ReviewLink link) async {
  Future<({Map<String, Object?> body, bool signedIn})> ask(bool more) => _graph(
    asks,
    link,
    Uri.parse('https://${link.server}/api/graphql'),
    _gitLabQuery(more: more),
    {'project': link.project, 'number': '${link.number}'},
  );
  var (:body, :signedIn) = await ask(true);
  if (_unknownField(body)) (:body, :signedIn) = await ask(false);
  final request = switch (body['data']) {
    {'project': {'mergeRequest': final Map<String, Object?> request}} =>
      request,
    _ => throw ReviewRefused(
      signedIn ? ReviewTrouble.noAccess : ReviewTrouble.noLogin,
    ),
  };
  return gitLabReview(request, signedIn: signedIn);
}

bool _unknownField(Map<String, Object?> body) => switch (body['errors']) {
  final List<Object?> errors when body['data'] == null => errors.any(
    (error) => switch (error) {
      {'extensions': {'code': 'undefinedField'}} => true,
      {'message': final String message} => message.contains("doesn't exist on"),
      _ => false,
    },
  ),
  _ => false,
};

/// A merge request as GitLab's GraphQL says it.
ReviewState gitLabReview(Map<String, Object?> request, {bool signedIn = true}) {
  final pipeline = switch (request['headPipeline']) {
    {'status': final String status} => status.toUpperCase(),
    _ => null,
  };
  final (ci, word) = switch (pipeline) {
    // GitLab names the pipeline of the last commit alone: after a push, and
    // where there is no CI at all, there is none.
    null => (ReviewCi.none, null),
    'SUCCESS' => (ReviewCi.passed, null),
    'FAILED' => (ReviewCi.failed, null),
    'CREATED' ||
    'WAITING_FOR_RESOURCE' ||
    'WAITING_FOR_CALLBACK' ||
    'PREPARING' ||
    'PENDING' ||
    'RUNNING' => (ReviewCi.running, null),
    'CANCELED' || 'CANCELING' => (ReviewCi.cancelled, null),
    'SKIPPED' => (ReviewCi.skipped, null),
    'MANUAL' || 'SCHEDULED' => (ReviewCi.manual, null),
    final other => (ReviewCi.other, other.toLowerCase()),
  };
  final by = switch (request['approvedBy']) {
    {'nodes': final List<Object?> nodes} => nodes.length,
    _ => null,
  };
  final needed = switch (request['approvalsRequired']) {
    final int needed when needed > 0 => needed,
    _ => null,
  };
  final left = request['approvalsLeft'];
  return ReviewState(
    title: _title(request['title']),
    stage: switch (request['state']) {
      'merged' => ReviewStage.merged,
      'closed' => ReviewStage.closed,
      _ when request['draft'] == true => ReviewStage.draft,
      _ => ReviewStage.open,
    },
    ci: ci,
    ciWord: word,
    // `approved` is true of a request that needs none and has none.
    approved:
        by != null && by > 0 && (needed == null || left is! int || left <= 0),
    approvedBy: by,
    approvalsNeeded: needed,
    conflict: switch (request['detailedMergeStatus']) {
      'UNCHECKED' || 'CHECKING' || 'PREPARING' => ReviewConflict.checking,
      _ => switch (request['conflicts']) {
        true => ReviewConflict.conflict,
        false => ReviewConflict.none,
        _ => ReviewConflict.unknown,
      },
    },
    threads: switch ((
      request['resolvableDiscussionsCount'],
      request['resolvedDiscussionsCount'],
    )) {
      (final int all, final int done) => all > done ? all - done : 0,
      _ => null,
    },
    signedIn: signedIn,
  );
}

// GitHub ------------------------------------------------------------------

const _gitHubQuery =
    'query(\$owner: String!, \$name: String!, \$number: Int!) { '
    'repository(owner: \$owner, name: \$name) { pullRequest(number: \$number) '
    '{ title state isDraft mergeable reviewDecision '
    'latestOpinionatedReviews(first: 100) { nodes { state } } '
    'reviewThreads(first: 100) { nodes { isResolved } } '
    'commits(last: 1) { nodes { commit { statusCheckRollup { state '
    'contexts(first: 1) { checkRunCountsByState { state count } '
    'statusContextCountsByState { state count } } } } } } '
    '} } }';

Future<ReviewState> _gitHub(HostAsks asks, ReviewLink link) async {
  final [owner, name] = link.project.split('/');
  final (:body, :signedIn) = await _graph(
    asks,
    link,
    Uri.https('api.github.com', '/graphql'),
    _gitHubQuery,
    {'owner': owner, 'name': name, 'number': link.number},
  );
  return switch (body['data']) {
    {'repository': {'pullRequest': final Map<String, Object?> request}} =>
      gitHubReview(request),
    _ => throw const ReviewRefused(ReviewTrouble.noAccess),
  };
}

/// A pull request as GitHub's GraphQL says it.
ReviewState gitHubReview(Map<String, Object?> request) {
  final (ci, word) = switch (request['commits']) {
    {
      'nodes': [
        {'commit': {'statusCheckRollup': final Map<String, Object?> rollup}},
      ],
    } =>
      _rollup(rollup),
    _ => (ReviewCi.none, null),
  };
  final by = switch (request['latestOpinionatedReviews']) {
    {'nodes': final List<Object?> nodes} =>
      nodes.where((node) => node is Map && node['state'] == 'APPROVED').length,
    _ => null,
  };
  final decision = request['reviewDecision'];
  return ReviewState(
    title: _title(request['title']),
    stage: switch (request['state']) {
      'MERGED' => ReviewStage.merged,
      'CLOSED' => ReviewStage.closed,
      _ when request['isDraft'] == true => ReviewStage.draft,
      _ => ReviewStage.open,
    },
    ci: ci,
    ciWord: word,
    // A decision is there only where the branch asks for reviews.
    approved: decision == null ? by != null && by > 0 : decision == 'APPROVED',
    approvedBy: by,
    changesAsked: decision == 'CHANGES_REQUESTED',
    conflict: switch (request['mergeable']) {
      'MERGEABLE' => ReviewConflict.none,
      'CONFLICTING' => ReviewConflict.conflict,
      'UNKNOWN' => ReviewConflict.checking,
      _ => ReviewConflict.unknown,
    },
    threads: switch (request['reviewThreads']) {
      {'nodes': final List<Object?> nodes} =>
        nodes
            .where((node) => node is Map && node['isResolved'] == false)
            .length,
      _ => null,
    },
  );
}

/// The checks of a commit by how many stand in each state: GitHub's word for
/// them all calls a cancelled one a failure.
(ReviewCi, String?) _rollup(Map<String, Object?> rollup) {
  final checks = <ReviewCi>[];
  if (rollup['contexts'] case final Map<String, Object?> contexts) {
    for (final key in const [
      'checkRunCountsByState',
      'statusContextCountsByState',
    ]) {
      if (contexts[key] case final List<Object?> counts) {
        for (final count in counts) {
          if (count case {'state': final String state, 'count': final int count}
              when count > 0) {
            checks.add(_check(state));
          }
        }
      }
    }
  }
  if (checks.isNotEmpty) return (_worst(checks), null);
  return switch (rollup['state']) {
    final String state => switch (_check(state)) {
      ReviewCi.other => (ReviewCi.other, state.toLowerCase()),
      final ci => (ci, null),
    },
    _ => (ReviewCi.none, null),
  };
}

/// A check by GitHub's word, a run's conclusion or a status' state.
ReviewCi _check(String word) => switch (word.toUpperCase()) {
  'SUCCESS' || 'NEUTRAL' || 'SKIPPED' || 'COMPLETED' => ReviewCi.passed,
  'FAILURE' || 'ERROR' || 'TIMED_OUT' || 'STARTUP_FAILURE' => ReviewCi.failed,
  'CANCELLED' || 'STALE' => ReviewCi.cancelled,
  'ACTION_REQUIRED' => ReviewCi.manual,
  'PENDING' ||
  'EXPECTED' ||
  'QUEUED' ||
  'IN_PROGRESS' ||
  'REQUESTED' ||
  'WAITING' => ReviewCi.running,
  _ => ReviewCi.other,
};

/// What [checks] come to together.
ReviewCi _worst(List<ReviewCi> checks) => const [
  ReviewCi.failed,
  ReviewCi.running,
  ReviewCi.manual,
  ReviewCi.cancelled,
  ReviewCi.passed,
].firstWhere(checks.contains, orElse: () => ReviewCi.none);

/// GitHub without a login: its GraphQL answers nobody, its REST sixty asks an
/// hour, of which this takes three.
Future<ReviewState> _gitHubOpen(HostAsks asks, ReviewLink link) async {
  Future<Object?> get(String path, [Map<String, String>? query]) async {
    final (:answer, signedIn: _) = await asks.ask(
      link.host,
      link.server,
      Uri.https('api.github.com', '/repos/${link.project}$path', query),
      headers: const {'X-GitHub-Api-Version': '2022-11-28'},
    );
    _succeeded(answer, signedIn: false);
    return _json(answer.body);
  }

  final request = await get('/pulls/${link.number}');
  final over = request is Map && request['state'] != 'open';
  final commit = switch (request) {
    {'head': {'sha': final String sha}} when !over && _sha.hasMatch(sha) => sha,
    _ => null,
  };
  if (request is! Map<String, Object?>) {
    throw const FormatException('not a pull request');
  }
  if (commit == null) return gitHubOpenReview(request);
  final runs = await get('/commits/$commit/check-runs', {'per_page': '100'});
  final status = await get('/commits/$commit/status');
  return gitHubOpenReview(request, runs: runs, status: status);
}

final _sha = RegExp(r'^[0-9a-f]{7,64}$');

/// A pull request as GitHub's REST says it, with the check [runs] and the
/// [status] of its last commit: a CI of its own writes into either.
ReviewState gitHubOpenReview(
  Map<String, Object?> request, {
  Object? runs,
  Object? status,
}) {
  final checks = <ReviewCi>[];
  var of = 0;
  if (runs case {
    'total_count': final int total,
    'check_runs': final List<Object?> list,
  }) {
    of = total;
    for (final run in list) {
      if (run is! Map) continue;
      checks.add(switch ((run['status'], run['conclusion'])) {
        ('completed', final String word) => _check(word),
        _ => ReviewCi.running,
      });
    }
  }
  final seen = checks.length;
  if (status case {'state': final String state, 'total_count': final int total}
      when total > 0) {
    checks.add(_check(state));
  }
  final worst = _worst(checks);
  final partial = of > seen && worst != ReviewCi.failed;
  final merged = request['merged'] == true || request['merged_at'] != null;
  return ReviewState(
    title: _title(request['title']),
    stage: switch (request['state']) {
      _ when merged => ReviewStage.merged,
      'closed' => ReviewStage.closed,
      _ when request['draft'] == true => ReviewStage.draft,
      _ => ReviewStage.open,
    },
    ci: partial && worst == ReviewCi.passed ? ReviewCi.none : worst,
    checksSeen: partial ? (seen: seen, of: of) : null,
    conflict: switch (request) {
      {'mergeable': true} => ReviewConflict.none,
      // False says it of other rules too; the state names the conflict.
      {'mergeable': false, 'mergeable_state': 'dirty'} =>
        ReviewConflict.conflict,
      {'mergeable': null, 'state': 'open'} => ReviewConflict.checking,
      _ => ReviewConflict.unknown,
    },
    signedIn: false,
  );
}

// Both --------------------------------------------------------------------

Future<({Map<String, Object?> body, bool signedIn})> _graph(
  HostAsks asks,
  ReviewLink link,
  Uri uri,
  String query,
  Map<String, Object?> variables,
) async {
  final (:answer, :signedIn) = await asks.ask(
    link.host,
    link.server,
    uri,
    body: jsonEncode({'query': query, 'variables': variables}),
  );
  _succeeded(answer, signedIn: signedIn);
  final body = _json(answer.body);
  if (body is! Map<String, Object?>) throw const FormatException('no object');
  // GitHub says a spent limit with a 200.
  if (body['errors'] case final List<Object?> errors
      when errors.any((e) => e is Map && e['type'] == 'RATE_LIMITED')) {
    throw ReviewRefused(ReviewTrouble.limited, until: _until(answer.headers));
  }
  return (body: body, signedIn: signedIn);
}

/// Throws what an answer that is no success means.
void _succeeded(HostAnswer answer, {required bool signedIn}) {
  final (:code, :headers, body: _) = answer;
  if (code == HttpStatus.ok) return;
  final spent =
      headers['x-ratelimit-remaining'] == '0' ||
      headers['ratelimit-remaining'] == '0' ||
      headers.containsKey('retry-after');
  throw switch (code) {
    HttpStatus.tooManyRequests => ReviewRefused(
      ReviewTrouble.limited,
      until: _until(headers),
    ),
    HttpStatus.forbidden when spent => ReviewRefused(
      ReviewTrouble.limited,
      until: _until(headers),
    ),
    HttpStatus.unauthorized => ReviewRefused(
      signedIn ? ReviewTrouble.loginRefused : ReviewTrouble.noLogin,
    ),
    HttpStatus.forbidden || HttpStatus.notFound => ReviewRefused(
      signedIn ? ReviewTrouble.noAccess : ReviewTrouble.noLogin,
    ),
    _ => HttpException('$code'),
  };
}

/// When a server that asked to wait may be asked again.
DateTime? _until(Map<String, String> headers) {
  final now = clock.now();
  final retry = headers['retry-after'];
  if (retry != null) {
    if (int.tryParse(retry) case final seconds?) {
      return now.add(Duration(seconds: seconds));
    }
    try {
      return HttpDate.parse(retry);
    } on Exception {
      // No date either: the other headers may say.
    }
  }
  final reset = int.tryParse(
    headers['x-ratelimit-reset'] ?? headers['ratelimit-reset'] ?? '',
  );
  return reset == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(reset * 1000);
}

Object? _json(String body) => jsonDecode(body);

String _title(Object? title) => title is String ? title : '';
