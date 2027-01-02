import 'package:saqlume/project/host_asks.dart';
import 'package:saqlume/project/host_tokens.dart';

/// The owner's `gh` and `glab` with made-up logins: no test runs the real
/// ones.
class ToolsDouble {
  /// What `gh` says.
  String? gitHub;

  /// The logins of `glab`, by the server.
  final logins = <String, String>{};

  /// The token `glab` gives for a server it knows nothing of.
  String? common;

  /// When the logins of `glab` are spent.
  DateTime? until;

  /// Whether `glab` can renew a login now.
  var renews = true;

  final asked = <String>[];
  final inputs = <String>[];

  Future<String?> run(
    String program,
    List<String> arguments, {
    String? input,
  }) async {
    asked.add([program, ...arguments].join(' '));
    if (input != null) inputs.add(input);
    if (program == 'gh') return gitHub;
    String? of(String server) => logins[server] ?? common;
    if (input != null) {
      final token = of(RegExp('host=(.*)').firstMatch(input)![1]!);
      if (token == null || !renews) return null;
      final spent = until;
      return [
        'capability[]=authtype',
        'username=oauth2',
        'password=$token',
        if (spent != null)
          'password_expiry_utc=${spent.millisecondsSinceEpoch ~/ 1000}',
        'oauth_refresh_token=never-kept',
        '',
      ].join('\n');
    }
    return '${of(arguments.last) ?? ''}\n';
  }
}

/// What is asked of the servers and what they answer.
class HostDouble {
  HostDouble(this.answer, {ToolsDouble? tools})
    : tools = tools ?? ToolsDouble();

  final ToolsDouble tools;
  Future<HostAnswer> Function(Uri uri, String? body) answer;
  final asked = <({Uri uri, Map<String, String> headers, String? body})>[];

  late final asks = HostAsks(
    tokens: HostTokens(run: tools.run),
    send: (uri, headers, body) {
      asked.add((uri: uri, headers: headers, body: body));
      return answer(uri, body);
    },
  );
}

/// An answer of a server.
HostAnswer hostSaid(
  String body, {
  int code = 200,
  Map<String, String> headers = const {},
}) => (code: code, headers: headers, body: body);
