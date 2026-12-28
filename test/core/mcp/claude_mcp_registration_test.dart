import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/mcp/claude_mcp_registration.dart';

void main() {
  const serverPath =
      '/Users/owner/Library/Application Support/Saqlume/bin/saqlume-mcp';

  late List<({String executable, List<String> arguments, String? folder})>
  calls;
  late ProcessResult answer;
  late Map<String, String> given;

  setUp(() {
    calls = [];
    given = const {'HOME': '/Users/owner', 'PATH': '/usr/bin'};
    answer = ProcessResult(1, 0, 'Added stdio MCP server saqlume', '');
  });

  ClaudeMcpRegistration registration({
    String? claude = '/Users/owner/.local/bin/claude',
    Duration patience = const Duration(seconds: 30),
    Future<ProcessResult>? pending,
  }) => ClaudeMcpRegistration(
    claude: () async => claude,
    serverPath: serverPath,
    environment: const {'HOME': '/Users/owner', 'PATH': '/usr/bin'},
    home: '/Users/owner',
    patience: patience,
    run:
        (
          executable,
          arguments, {
          workingDirectory,
          environment,
          includeParentEnvironment = true,
        }) {
          calls.add((
            executable: executable,
            arguments: arguments,
            folder: workingDirectory,
          ));
          expect(includeParentEnvironment, isFalse);
          expect(environment, given);
          return pending ?? Future.value(answer);
        },
  );

  test('a folder of settings of its own is named to claude', () async {
    given = {...given, 'CLAUDE_CONFIG_DIR': '/Users/owner/.claude-work'};
    await registration().install(folder: '/Users/owner/.claude-work');
    await registration().remove(folder: '/Users/owner/.claude-work');

    expect(calls.map((call) => call.arguments[1]), ['add-json', 'remove']);
  });

  test('install runs add-json with the stable path', () async {
    final outcome = await registration().install();

    expect(outcome, isA<McpDone>());
    final call = calls.single;
    expect(call.executable, '/Users/owner/.local/bin/claude');
    expect(call.folder, '/Users/owner');
    expect(call.arguments.take(5), [
      'mcp',
      'add-json',
      '--scope',
      'user',
      'saqlume',
    ]);
    expect(call.arguments, hasLength(6));
    expect(jsonDecode(call.arguments.last), {
      'type': 'stdio',
      'command': serverPath,
    });
  });

  test('remove runs mcp remove', () async {
    final outcome = await registration().remove();

    expect(outcome, isA<McpDone>());
    expect(calls.single.arguments, [
      'mcp',
      'remove',
      '--scope',
      'user',
      'saqlume',
    ]);
  });

  test('no claude is reported', () async {
    final outcome = await registration(claude: null).install();

    expect(outcome, isA<McpNoClaude>());
    expect(calls, isEmpty);
  });

  test('what claude said when it refused is kept', () async {
    answer = ProcessResult(
      1,
      1,
      '',
      'MCP server saqlume already exists in user config\n',
    );

    final outcome = await registration().install();

    expect(
      outcome,
      isA<McpRefused>().having(
        (refused) => refused.said,
        'said',
        'MCP server saqlume already exists in user config',
      ),
    );
  });

  test('a claude that does not answer is not waited for forever', () async {
    final outcome = await registration(
      patience: const Duration(milliseconds: 10),
      pending: Completer<ProcessResult>().future,
    ).install();

    expect(outcome, isA<McpNoAnswer>());
  });
}
