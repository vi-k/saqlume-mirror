import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../platform/places.dart';

/// Where the helper publishes `saqlume-mcp`: beside the hook bridge, out of
/// the bundle, so a configuration naming it survives the app being moved.
String mcpServerPath({Map<String, String>? environment}) =>
    Places.of(environment: environment).mcpServer;

/// Runs a program to its end. `Process.run` in the window, a double in the
/// tests.
typedef McpCommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  Map<String, String>? environment,
  bool includeParentEnvironment,
});

/// What one `claude mcp …` came to.
sealed class McpOutcome {
  const McpOutcome();
}

/// Claude Code did what it was asked.
final class McpDone extends McpOutcome {
  const McpDone();
}

/// Claude Code answered and did not do it. [said] is its own words.
final class McpRefused extends McpOutcome {
  const McpRefused(this.said);

  final String said;
}

/// No `claude` the window can start.
final class McpNoClaude extends McpOutcome {
  const McpNoClaude();
}

/// It was found and would not start.
final class McpNotStarted extends McpOutcome {
  const McpNotStarted();
}

/// It said nothing within the patience.
final class McpNoAnswer extends McpOutcome {
  const McpNoAnswer();
}

/// Saqlume's MCP server in Claude Code's own list, by Claude Code's own
/// command: `claude mcp add-json --scope user` and `claude mcp remove`.
///
/// The window does it rather than the helper. The helper would have to run a
/// program by a path a request names, and that route would be open to every
/// session that can reach its socket. `~/.claude.json`, where the server is
/// kept, is Claude's whole state, rewritten by every session; the helper only
/// reads it, for the row in the settings.
///
/// Run the way a console runs `claude attach`: by its full path, in the
/// owner's home, with the environment a terminal of their own would give it.
final class ClaudeMcpRegistration {
  ClaudeMcpRegistration({
    required this.claude,
    required this.serverPath,
    required this.environment,
    required this.home,
    this.patience = const Duration(seconds: 30),
    McpCommandRunner? run,
  }) : _run = run ?? Process.run;

  /// `AgentLocator.find`, asked anew for every press.
  final Future<String?> Function() claude;

  /// The window's own idea of the path: for a helper that names none.
  final String serverPath;
  final Map<String, String> environment;
  final String home;
  final Duration patience;
  final McpCommandRunner _run;

  /// Adds the server by [at], the path the helper published it at, or by
  /// [serverPath] when the helper names none (task 455). With [folder], into
  /// the list Claude Code keeps in that folder of settings (task 590).
  Future<McpOutcome> install({String? at, String? folder}) => _ask(folder, [
    'mcp',
    'add-json',
    '--scope',
    'user',
    'saqlume',
    jsonEncode({'type': 'stdio', 'command': at ?? serverPath}),
  ]);

  Future<McpOutcome> remove({String? folder}) =>
      _ask(folder, ['mcp', 'remove', '--scope', 'user', 'saqlume']);

  Future<McpOutcome> _ask(String? folder, List<String> arguments) async {
    final executable = await claude();
    if (executable == null) return const McpNoClaude();
    final ProcessResult result;
    try {
      result = await _run(
        executable,
        arguments,
        workingDirectory: home,
        environment: {...environment, 'CLAUDE_CONFIG_DIR': ?folder},
        includeParentEnvironment: false,
      ).timeout(patience);
    } on ProcessException {
      return const McpNotStarted();
    } on TimeoutException {
      return const McpNoAnswer();
    }
    if (result.exitCode == 0) return const McpDone();
    final said = [
      for (final part in [result.stdout, result.stderr])
        if ('$part'.trimRight() case final kept when kept.isNotEmpty) kept,
    ].join('\n');
    return McpRefused(said);
  }
}
