import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'host_tokens.dart';
import 'worktree_list.dart';

/// What a server answered: its [code], its [headers] by their names in small
/// letters, and its [body].
typedef HostAnswer = ({int code, Map<String, String> headers, String body});

/// Sends a request to [uri], a POST where there is a [body], a GET without;
/// throws when no answer came. The window's own by default ([sendToHost]), a
/// double in the tests.
typedef SendToHost = Future<HostAnswer> Function(
  Uri uri,
  Map<String, String> headers,
  String? body,
);

/// Asks GitHub and GitLab with the owner's logins (task 645).
class HostAsks {
  HostAsks({SendToHost? send, HostTokens? tokens})
    : _send = send ?? sendToHost,
      tokens = tokens ?? hostTokens;

  final SendToHost _send;
  final HostTokens tokens;

  /// What [uri] of the [server] answered, and whether it was asked with the
  /// owner's login. A login it refused is read anew and tried once more.
  Future<({HostAnswer answer, bool signedIn})> ask(
    RepoHost host,
    String server,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final token = await tokens.of(host, server);
    Future<HostAnswer> send(String? token) => _send(uri, {
      'Accept': 'application/json',
      'User-Agent': 'Saqlume',
      if (body != null) 'Content-Type': 'application/json',
      ...headers,
      if (token != null) 'Authorization': 'Bearer $token',
    }, body);
    final answer = await send(token);
    if (token == null || answer.code != HttpStatus.unauthorized) {
      return (answer: answer, signedIn: token != null);
    }
    tokens.refuse(host, server, token);
    final other = await tokens.of(host, server);
    if (other == null || other == token) {
      if (other != null) tokens.refuse(host, server, other);
      return (answer: answer, signedIn: true);
    }
    final second = await send(other);
    if (second.code == HttpStatus.unauthorized) {
      tokens.refuse(host, server, other);
    }
    return (answer: second, signedIn: true);
  }
}

/// The window's [SendToHost]: HTTPS, ten seconds to connect and as many to
/// answer. Followed only within the server it asked: the header with the
/// owner's login goes nowhere else.
Future<HostAnswer> sendToHost(
  Uri uri,
  Map<String, String> headers,
  String? body,
) async {
  const patience = Duration(seconds: 10);
  final client = HttpClient()..connectionTimeout = patience;
  try {
    var at = uri;
    for (var hop = 0; ; hop++) {
      final request = await client.openUrl(body == null ? 'GET' : 'POST', at);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body != null) {
        final bytes = utf8.encode(body);
        request
          ..contentLength = bytes.length
          ..add(bytes);
      }
      final response = await request.close().timeout(patience);
      final words = await response
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(patience);
      final next = response.headers.value(HttpHeaders.locationHeader);
      if (body == null && response.isRedirect && next != null && hop < 5) {
        final to = at.resolve(next);
        if (to.isScheme(uri.scheme) && to.authority == uri.authority) {
          at = to;
          continue;
        }
      }
      final said = <String, String>{};
      response.headers.forEach(
        (name, values) => said[name.toLowerCase()] = values.join(', '),
      );
      return (code: response.statusCode, headers: said, body: words);
    }
  } finally {
    // Stops the ask a timeout gave up on, not only the waiting for it.
    client.close(force: true);
  }
}
