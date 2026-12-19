import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../console/console_launch.dart';
import '../core/platform/host_commands.dart';
import 'worktree_list.dart';

/// Where a pull request (a merge request, on GitLab) stands.
///
/// In the order the card lists them ([ordered]).
enum PullState { merged, open, draft, closed }

/// A pull request a commit is in: its number, its title, its page and where
/// it stands.
typedef CommitPull = ({int number, String title, String url, PullState state});

/// Asks for a JSON document at [uri] with [headers]; throws when the answer
/// is not a success. The window's own by default ([getJson]), a double in
/// the tests.
typedef GetJson = Future<Object?> Function(
  Uri uri,
  Map<String, String> headers,
);

/// The token the owner's own tool keeps for [host] at [hostName]: `gh` for
/// GitHub, `glab` for GitLab; null where there is no tool or no login.
typedef TokenFor = Future<String?> Function(RepoHost host, String hostName);

/// The pull requests each commit is in, asked of GitHub or GitLab when
/// the commit's card has been open a moment, and kept: the owner's word of
/// 2026-11-09, «давай пойдём по сложному пути - отдельный запрос при
/// открытии карточки. с задержкой только наверное? и кэшированием?».
///
/// One ask at a time for a commit. Any answer — requests found, none, or a
/// failed ask — is kept for [keepFor] (the owner's word of 2026-11-09, «кэш
/// давай сделаем 5 мин для всех случаев»): a card opened after that shows
/// the last answer at once and asks again, and the new answer replaces it.
/// A failed ask leaves the last answer as it was. The token of the owner's
/// `gh` or `glab` lets a private repository answer; without it the host
/// answers for public ones only.
class CommitPulls {
  CommitPulls({
    GetJson? get,
    TokenFor? token,
    this.keepFor = const Duration(minutes: 5),
  }) : _get = get ?? getJson,
       _token = token ?? ownerToken;

  final GetJson _get;
  final TokenFor _token;
  final Duration keepFor;

  final _answers = <String, ValueNotifier<List<CommitPull>?>>{};
  final _until = <String, DateTime>{};
  final _asking = <String>{};
  final _tokens = <String, Future<String?>>{};

  /// The requests the commit [hash] of the repository at [page] is in, as
  /// last answered ([ordered]): null until the host has answered, empty
  /// when it named none.
  ValueListenable<List<CommitPull>?> of(RepoPage page, String hash) =>
      _answers.putIfAbsent(_key(page, hash), () => ValueNotifier(null));

  /// Whether an answer for [hash] is still fresh: a card opening on it need
  /// not wait to ask.
  bool knows(RepoPage page, String hash) {
    final until = _until[_key(page, hash)];
    return until != null && clock.now().isBefore(until);
  }

  /// Asks the host which requests [hash] is in, unless an answer is
  /// fresh or an ask is already on its way.
  Future<void> ask(RepoPage page, String hash) async {
    final key = _key(page, hash);
    if (knows(page, hash) || !_asking.add(key)) return;
    final answer = _answers.putIfAbsent(key, () => ValueNotifier(null));
    try {
      final found = await _find(page, hash);
      answer.value = found;
      _until[key] = clock.now().add(keepFor);
    } on Object catch (error) {
      // An unanswered host says nothing new: the card keeps what it showed,
      // and the next ask comes when [keepFor] is out.
      debugPrint('commit pulls: $error');
      _until[key] = clock.now().add(keepFor);
    } finally {
      _asking.remove(key);
    }
  }

  Future<List<CommitPull>> _find(RepoPage page, String hash) async {
    final site = Uri.parse(page.url);
    final token = await _tokens.putIfAbsent(
      '${page.host.name} ${site.host}',
      () => _token(page.host, site.host).onError((_, _) => null),
    );
    final headers = {
      'Accept': 'application/json',
      'User-Agent': 'Saqlume',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    return switch (page.host) {
      RepoHost.gitHub => ordered(
        await _get(
          Uri.https('api.github.com', '/repos${site.path}/commits/$hash/pulls'),
          {...headers, 'X-GitHub-Api-Version': '2022-11-28'},
        ),
        gitHubPull,
      ),
      RepoHost.gitLab => ordered(
        await _get(
          site.replace(
            path:
                '/api/v4/projects/'
                '${Uri.encodeComponent(site.path.substring(1))}'
                '/repository/commits/$hash/merge_requests',
          ),
          headers,
        ),
        gitLabMerge,
      ),
    };
  }

  static String _key(RepoPage page, String hash) => '${page.url} $hash';
}

/// The requests of [answer] as the card lists them: the merged ones first —
/// the one a commit came in by — then the open ones, the drafts, and the
/// closed; within each, as the host listed them. An answer that is not a
/// list is not an answer.
List<CommitPull> ordered(Object? answer, CommitPull? Function(Object?) read) {
  if (answer is! List) throw FormatException('not a list', answer);
  final pulls = [for (final item in answer) ?read(item)];
  final at = {for (final (index, pull) in pulls.indexed) pull: index};
  return pulls..sort((a, b) {
    final byState = a.state.index.compareTo(b.state.index);
    // Unstable sort: the host's order is the tie-break.
    return byState != 0 ? byState : at[a]!.compareTo(at[b]!);
  });
}

/// A pull request as GitHub's `commits/<hash>/pulls` lists it.
CommitPull? gitHubPull(Object? item) {
  if (item case {
    'number': final int number,
    'title': final String title,
    'html_url': final String url,
    'state': final String state,
  }) {
    return (
      number: number,
      title: title,
      url: url,
      state: switch (state) {
        _ when item['merged_at'] != null => PullState.merged,
        'open' when item['draft'] == true => PullState.draft,
        'open' => PullState.open,
        _ => PullState.closed,
      },
    );
  }
  return null;
}

/// A merge request as GitLab's `commits/<hash>/merge_requests` lists it.
CommitPull? gitLabMerge(Object? item) {
  if (item case {
    'iid': final int number,
    'title': final String title,
    'web_url': final String url,
    'state': final String state,
  }) {
    return (
      number: number,
      title: title,
      url: url,
      state: switch (state) {
        'merged' => PullState.merged,
        'opened' when item['draft'] == true => PullState.draft,
        'opened' => PullState.open,
        _ => PullState.closed,
      },
    );
  }
  return null;
}

/// The window's [GetJson]: a plain HTTPS GET, given ten seconds to answer.
Future<Object?> getJson(Uri uri, Map<String, String> headers) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(uri);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(const Duration(seconds: 10));
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('${response.statusCode}', uri: uri);
    }
    return jsonDecode(body);
  } finally {
    // Stops the ask a timeout gave up on, not only the waiting for it.
    client.close(force: true);
  }
}

/// The window's [TokenFor]: what `gh auth token` or `glab config get token`
/// says for the host, found as the owner's terminal finds them.
Future<String?> ownerToken(RepoHost host, String hostName) async {
  final environment = Platform.environment;
  final program = switch (host) {
    RepoHost.gitHub => 'gh',
    RepoHost.gitLab => 'glab',
  };
  final path = await AgentLocator(
    home: environment['HOME'] ?? '',
    shell: HostCommands.current.shell(environment),
    program: program,
  ).find();
  if (path == null) return null;
  final result = await Process.run(path, switch (host) {
    RepoHost.gitHub => ['auth', 'token', '--hostname', hostName],
    RepoHost.gitLab => ['config', 'get', 'token', '--host', hostName],
  }).timeout(const Duration(seconds: 10));
  if (result.exitCode != 0) return null;
  final token = '${result.stdout}'.trim();
  return token.isEmpty ? null : token;
}

/// The one the window asks with: the answers outlive a card and the block.
final commitPulls = CommitPulls();
