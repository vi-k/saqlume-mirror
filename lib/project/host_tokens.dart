import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../console/console_launch.dart';
import '../core/platform/host_commands.dart';
import 'worktree_list.dart';

/// Runs the owner's [program], `gh` or `glab`, with [arguments], [input] as
/// what it reads, and answers what it wrote; null where there is no such
/// program or it failed. The window's own by default ([runHostTool]), a
/// double in the tests: none of them runs the real ones, whose answers are
/// the owner's tokens.
typedef RunHostTool = Future<String?> Function(
  String program,
  List<String> arguments, {
  String? input,
});

/// The logins of the owner's `gh` and `glab`, asked of the tools themselves
/// and kept in memory alone: a commit's card and the marks of requests ask
/// with them (task 645). No value of a token goes into the journal, an error
/// or a name.
///
/// A server is named with its port where the address has one: a login of
/// another port is another server's.
class HostTokens {
  HostTokens({RunHostTool? run}) : _run = run ?? runHostTool;

  final RunHostTool _run;
  final _logins = <(RepoHost, String), _Login>{};

  /// How long no login, or one the server refused, stays so before the tool
  /// is asked again: the owner signs in in a terminal, and no answer of a
  /// server tells it.
  static const again = Duration(minutes: 1);

  /// A server nobody has: what `glab` says for it, it says for any. Its
  /// `token` outside `hosts` is such a login, and would go to a server the
  /// owner never signed in to.
  static const nobody = 'saqlume.invalid';

  /// The token for [server], `name` or `name:port`; null without a login.
  /// One reading of a server at a time, whoever asks.
  Future<String?> of(RepoHost host, String server) {
    final login = _logins.putIfAbsent((host, server), _Login.new);
    if (login.reading case final reading?) return reading;
    final now = clock.now();
    if (login.at case final at?) {
      final spent = login.until != null && !now.isBefore(login.until!);
      final good = login.token != null && !login.refused && !spent;
      if (good || (!login.stale && now.isBefore(at.add(again)))) {
        return Future.value(login.refused ? null : login.token);
      }
    }
    return login.reading = _read(host, server, login);
  }

  /// The server refused [token]: it is asked for anew, once [again] has
  /// passed since it was read.
  void refuse(RepoHost host, String server, String token) {
    final login = _logins[(host, server)];
    if (login != null && login.token == token) login.refused = true;
  }

  /// Whether the login kept for [server] was refused and no other was read
  /// since.
  bool refused(RepoHost host, String server) =>
      _logins[(host, server)]?.refused ?? false;

  /// The owner is back in the window, maybe from a login in a terminal: what
  /// had none is asked anew at the next ask.
  void lookAgain() {
    for (final login in _logins.values) {
      if (login.token == null || login.refused) login.stale = true;
    }
  }

  Future<String?> _read(RepoHost host, String server, _Login login) async {
    ({String token, DateTime? until})? said;
    try {
      said = await switch (host) {
        RepoHost.gitHub => _gitHub(server),
        RepoHost.gitLab => _gitLab(server),
      };
    } on Object catch (error) {
      // The kind alone: an error's words may quote what the tool was told.
      debugPrint('host login: ${error.runtimeType}');
    }
    login
      ..token = said?.token
      ..until = said?.until
      ..at = clock.now()
      ..refused = false
      ..stale = false
      ..reading = null;
    return said?.token;
  }

  Future<({String token, DateTime? until})?> _gitHub(String server) async {
    final token = (await _run('gh', [
      'auth',
      'token',
      '--hostname',
      server,
    ]))?.trim();
    return token == null || token.isEmpty ? null : (token: token, until: null);
  }

  Future<({String token, DateTime? until})?> _gitLab(String server) async {
    final (own, common) = await (_glab(server), _glab(nobody)).wait;
    return own == null || own.token == common?.token ? null : own;
  }

  /// What `glab` gives git for [server]. A login by the browser lives two
  /// hours, and only this command renews it first: `config get token` says
  /// the spent one (`glab` 1.113.0). That one is asked where the command
  /// says nothing: offline a login that cannot be renewed is still a login.
  Future<({String token, DateTime? until})?> _glab(String server) async {
    final said = await _run('glab', [
      'auth',
      'git-credential',
      'get',
    ], input: 'protocol=https\nhost=$server\n\n');
    if (said != null) {
      final values = {
        for (final line in const LineSplitter().convert(said))
          if (line.indexOf('=') case final at when at > 0)
            line.substring(0, at): line.substring(at + 1),
      };
      if (values['password'] case final token? when token.isNotEmpty) {
        final until = int.tryParse(values['password_expiry_utc'] ?? '');
        return (
          token: token,
          until: until == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(until * 1000),
        );
      }
    }
    final kept = (await _run('glab', [
      'config',
      'get',
      'token',
      '--host',
      server,
    ]))?.trim();
    return kept == null || kept.isEmpty ? null : (token: kept, until: null);
  }
}

final class _Login {
  String? token;

  /// When [token] is spent, where the tool says it.
  DateTime? until;

  /// When the tool was last asked.
  DateTime? at;
  var refused = false;
  var stale = false;
  Future<String?>? reading;
}

/// [environment] as `gh` and `glab` get it: without the variables that stand
/// in for a login of any server, and with what keeps `glab` from asking
/// gitlab.com on its own.
Map<String, String> hostToolEnvironment(Map<String, String> environment) => {
  for (final MapEntry(:key, :value) in environment.entries)
    if (!_standIns.contains(key)) key: value,
  'GLAB_SEND_TELEMETRY': 'false',
  'GLAB_CHECK_UPDATE': 'false',
  'NO_PROMPT': 'true',
  'GH_PROMPT_DISABLED': '1',
};

const _standIns = {
  'GH_TOKEN',
  'GITHUB_TOKEN',
  'GH_ENTERPRISE_TOKEN',
  'GITHUB_ENTERPRISE_TOKEN',
  'GITLAB_TOKEN',
  'GITLAB_ACCESS_TOKEN',
  'OAUTH_TOKEN',
  'CI_JOB_TOKEN',
  'GLAB_ENABLE_CI_AUTOLOGIN',
};

final _tools = <String, AgentLocator>{};

/// The window's [RunHostTool]: the program as the owner's terminal finds it.
Future<String?> runHostTool(
  String program,
  List<String> arguments, {
  String? input,
}) async {
  final environment = Platform.environment;
  final path = await _tools
      .putIfAbsent(
        program,
        () => AgentLocator(
          home: environment['HOME'] ?? '',
          shell: HostCommands.current.shell(environment),
          program: program,
        ),
      )
      .find();
  return path == null ? null : runToolAt(path, arguments, input: input);
}

/// What the program at [path] wrote, null when it failed or took longer than
/// [patience]. It runs in no repository: `glab` would read that one's own
/// settings.
Future<String?> runToolAt(
  String path,
  List<String> arguments, {
  String? input,
  Map<String, String>? environment,
  Duration patience = const Duration(seconds: 15),
}) async {
  final process = await Process.start(
    path,
    arguments,
    workingDirectory: '/',
    environment: hostToolEnvironment(environment ?? Platform.environment),
    includeParentEnvironment: false,
  );
  final said = process.stdout.transform(utf8.decoder).join();
  unawaited(process.stderr.drain<void>().onError((_, _) {}));
  try {
    if (input != null) process.stdin.write(input);
    // A program gone before it read is told by its exit code.
    unawaited(process.stdin.close().then<void>((_) {}, onError: (_) {}));
    final (code, words) = await (process.exitCode, said).wait.timeout(patience);
    return code == 0 ? words : null;
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    return null;
  }
}

/// The ones the window asks with.
final hostTokens = HostTokens();
