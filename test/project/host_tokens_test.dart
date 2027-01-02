import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/project/host_asks.dart';
import 'package:saqlume/project/host_tokens.dart';
import 'package:saqlume/project/worktree_list.dart';

import '../support/host_doubles.dart';

void main() {
  const gitLab = RepoHost.gitLab;

  test('gh is asked for the server, and its word is trimmed', () async {
    final tools = ToolsDouble()..gitHub = 'gho_FAKE\n';
    final tokens = HostTokens(run: tools.run);
    expect(await tokens.of(RepoHost.gitHub, 'github.com'), 'gho_FAKE');
    expect(tools.asked, ['gh auth token --hostname github.com']);
  });

  test('glab is asked as git asks it, which renews a login by the browser; '
      'with the port the address has', () async {
    final tools = ToolsDouble()
      ..logins['gitlab.example.com:8443'] = 'glpat-PORT';
    final tokens = HostTokens(run: tools.run);
    expect(await tokens.of(gitLab, 'gitlab.example.com:8443'), 'glpat-PORT');
    expect(await tokens.of(gitLab, 'gitlab.example.com'), isNull);
    expect(tools.asked.first, 'glab auth git-credential get');
    expect(
      tools.inputs.first,
      'protocol=https\nhost=gitlab.example.com:8443\n\n',
    );
  });

  test('the token glab gives for any server is no login of this one, '
      'gitlab.com neither', () async {
    final tools = ToolsDouble()
      ..common = 'glpat-COMMON'
      ..logins['gitlab.example.com'] = 'glpat-OWN';
    final tokens = HostTokens(run: tools.run);
    expect(await tokens.of(gitLab, 'gitlab.com'), isNull);
    expect(await tokens.of(gitLab, 'gitlab.elsewhere.com'), isNull);
    expect(await tokens.of(gitLab, 'gitlab.example.com'), 'glpat-OWN');
  });

  test('a login glab cannot renew now is still a login', () async {
    final tools = ToolsDouble()
      ..logins['gitlab.com'] = 'glpat-KEPT'
      ..renews = false;
    final tokens = HostTokens(run: tools.run);
    expect(await tokens.of(gitLab, 'gitlab.com'), 'glpat-KEPT');
  });

  void timed(void Function(FakeAsync async) body) => fakeAsync(
    (async) => withClock(async.getClock(DateTime(2027)), () => body(async)),
  );

  String? now(FakeAsync async, Future<String?> asked) {
    String? said = 'no answer';
    unawaited(asked.then((value) => said = value));
    async.flushMicrotasks();
    return said;
  }

  test('no login is looked for again in a minute, or at once when the '
      'owner is back; one reading for all who ask', () {
    timed((async) {
      final tools = ToolsDouble();
      final tokens = HostTokens(run: tools.run);
      unawaited(tokens.of(gitLab, 'gitlab.com'));
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), isNull);
      final once = tools.asked.length;
      tools.logins['gitlab.com'] = 'glpat-NEW';
      async.elapse(const Duration(seconds: 59));
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), isNull);
      expect(tools.asked, hasLength(once));
      async.elapse(const Duration(seconds: 1));
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), 'glpat-NEW');

      expect(now(async, tokens.of(gitLab, 'gitlab.example.com')), isNull);
      tools.logins['gitlab.example.com'] = 'glpat-BACK';
      tokens.lookAgain();
      expect(now(async, tokens.of(gitLab, 'gitlab.example.com')), 'glpat-BACK');
    });
  });

  test('a token refused is read anew, no sooner than a minute after', () {
    timed((async) {
      final tools = ToolsDouble()..logins['gitlab.com'] = 'glpat-OLD';
      final tokens = HostTokens(run: tools.run);
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), 'glpat-OLD');
      tokens.refuse(gitLab, 'gitlab.com', 'glpat-OTHER');
      expect(tokens.refused(gitLab, 'gitlab.com'), isFalse);
      tokens.refuse(gitLab, 'gitlab.com', 'glpat-OLD');
      tools.logins['gitlab.com'] = 'glpat-NEW';
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), isNull);
      expect(tokens.refused(gitLab, 'gitlab.com'), isTrue);
      async.elapse(const Duration(minutes: 1));
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), 'glpat-NEW');
      expect(tokens.refused(gitLab, 'gitlab.com'), isFalse);
    });
  });

  test('a login by the browser is asked for anew once it is spent', () {
    timed((async) {
      final tools = ToolsDouble()
        ..logins['gitlab.com'] = 'oauth-1'
        ..until = DateTime(2027, 1, 1, 2);
      final tokens = HostTokens(run: tools.run);
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), 'oauth-1');
      tools
        ..logins['gitlab.com'] = 'oauth-2'
        ..until = DateTime(2027, 1, 1, 4);
      async.elapse(const Duration(hours: 1, minutes: 59));
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), 'oauth-1');
      async.elapse(const Duration(minutes: 1));
      expect(now(async, tokens.of(gitLab, 'gitlab.com')), 'oauth-2');
    });
  });

  test('a tool that fails is no login, and its words stay out of the '
      'journal', () async {
    final lines = <String?>[];
    final print = debugPrint;
    debugPrint = (line, {wrapWidth}) => lines.add(line);
    addTearDown(() => debugPrint = print);
    final tokens = HostTokens(
      run: (_, _, {input}) => throw StateError('glpat-SECRET'),
    );
    expect(await tokens.of(gitLab, 'gitlab.com'), isNull);
    expect(lines.join(), isNot(contains('SECRET')));
    debugPrint = print;
  });

  test('no variable that stands in for a login reaches the tools', () {
    final environment = hostToolEnvironment({
      'HOME': '/Users/me',
      'GH_TOKEN': 'x',
      'GITHUB_TOKEN': 'x',
      'GITLAB_TOKEN': 'x',
      'GITLAB_ACCESS_TOKEN': 'x',
      'OAUTH_TOKEN': 'x',
    });
    expect(environment.values, isNot(contains('x')));
    expect(environment['HOME'], '/Users/me');
    expect(environment['GLAB_SEND_TELEMETRY'], 'false');
  });

  group('a program', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('host-tool'));
    tearDown(() => folder.deleteSync(recursive: true));

    String script(String body) {
      final file = File('${folder.path}/tool')
        ..writeAsStringSync('#!/bin/sh\n$body\n');
      Process.runSync('/bin/chmod', ['755', file.path]);
      return file.path;
    }

    test('is given its input, and no token of the environment', () async {
      final said = await runToolAt(
        script(r'read -r line; echo "$1 $line [$GITLAB_TOKEN] $PWD"'),
        ['get'],
        input: 'protocol=https\n\n',
        environment: {'GITLAB_TOKEN': 'x', 'PATH': '/usr/bin:/bin'},
      );
      expect(said, 'get protocol=https [] /\n');
    });

    test('that failed says nothing', () async {
      expect(await runToolAt(script('echo half; exit 1'), const []), isNull);
    });
  });

  group('the sender', () {
    Future<HttpServer> serve(void Function(HttpRequest request) answer) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen(answer);
      return server;
    }

    Uri at(HttpServer server, String path) =>
        Uri.parse('http://127.0.0.1:${server.port}$path');

    test('carries the login nowhere but the server asked', () async {
      final reached = <String?>[];
      final other = await serve((request) {
        reached.add(request.headers.value('authorization'));
        unawaited(request.response.close());
      });
      final server = await serve((request) {
        request.response
          ..statusCode = HttpStatus.movedPermanently
          ..headers.set('location', '${at(other, '/taken')}');
        unawaited(request.response.close());
      });
      final answer = await sendToHost(at(server, '/a'), {
        'Authorization': 'Bearer x',
      }, null);
      expect(answer.code, HttpStatus.movedPermanently);
      expect(reached, isEmpty);
    });

    test('follows a repository renamed on the same server, and says the '
        'headers', () async {
      final server = await serve((request) {
        if (request.uri.path == '/old') {
          request.response
            ..statusCode = HttpStatus.movedPermanently
            ..headers.set('location', '/new');
        } else {
          request.response
            ..headers.set('X-RateLimit-Remaining', '7')
            ..write(request.headers.value('authorization'));
        }
        unawaited(request.response.close());
      });
      final answer = await sendToHost(at(server, '/old'), {
        'Authorization': 'Bearer x',
      }, null);
      expect(answer.code, 200);
      expect(answer.body, 'Bearer x');
      expect(answer.headers['x-ratelimit-remaining'], '7');
    });
  });
}
