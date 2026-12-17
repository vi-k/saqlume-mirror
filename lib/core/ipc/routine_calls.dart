import '../model/agent_session.dart';

// What the helper asks the window to do for a periodic task's run (task
// 84): start its session without a dialog, and end it. See «Запуск сессией
// агента» of `docs/records/2026-12-13-periodic-tasks-design.md`.

/// `app_call routine_launch`: run [run] of periodic task [number] of
/// [project] starts its session of [agent] in the project's folder, with
/// [prompt] as its first words.
final class RoutineLaunchOrder {
  const RoutineLaunchOrder({
    required this.project,
    required this.number,
    required this.run,
    required this.agent,
    required this.prompt,
    this.login,
    this.model,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory RoutineLaunchOrder.fromCall(Map<String, Object?> arguments) {
    final agent = switch (arguments['agent']) {
      'claude' => AgentVendor.claude,
      'codex' => AgentVendor.codex,
      _ => throw const FormatException('A periodic launch names no agent.'),
    };
    return RoutineLaunchOrder(
      project: _text(arguments, 'project'),
      number: _number(arguments),
      run: _text(arguments, 'run'),
      agent: agent,
      prompt: _text(arguments, 'prompt'),
      login: _optional(arguments, 'login'),
      model: _optional(arguments, 'model'),
    );
  }

  /// The project's folder, from the root.
  final String project;
  final int number;

  /// `<number>-<count>`.
  final String run;
  final AgentVendor agent;
  final String prompt;

  /// The folder of Claude Code's login, as the owner typed it; null for the
  /// one the folder starts under.
  final String? login;

  /// The model; null for the agent's own.
  final String? model;

  /// The session's name: `<project>#<number>·<count>`, the run's count after
  /// the dash.
  String get name {
    final folder = project
        .split('/')
        .lastWhere((part) => part.isNotEmpty, orElse: () => project);
    final dash = run.lastIndexOf('-');
    return '$folder#$number·${dash < 0 ? run : run.substring(dash + 1)}';
  }
}

/// `app_call routine_end`: the session [holder] of run [run] ends — once
/// its turn is over when [idle] (its run ended «nothing»), at once when not
/// (its run failed).
final class RoutineEndOrder {
  const RoutineEndOrder({
    required this.project,
    required this.number,
    required this.run,
    required this.holder,
    required this.idle,
    this.process,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory RoutineEndOrder.fromCall(Map<String, Object?> arguments) =>
      RoutineEndOrder(
        project: _text(arguments, 'project'),
        number: _number(arguments),
        run: _text(arguments, 'run'),
        holder: _text(arguments, 'holder'),
        idle: arguments['idle'] == true,
        process: switch (arguments['process']) {
          {'pid': final num pid, 'start_time': final num start} => (
            pid: pid.toInt(),
            startTime: start.toInt(),
          ),
          _ => null,
        },
      );

  final String project;
  final int number;
  final String run;

  /// `claude <id>` or `codex <thread>`.
  final String holder;
  final bool idle;

  /// The holder's process, when the helper knows it.
  final ({int pid, int startTime})? process;
}

/// What answers the helper's calls of a periodic run: the window, while it
/// is up.
abstract interface class RoutineCalls {
  /// Starts [order]'s session out of sight; null once it is under way, or
  /// the word of why not: `folder_not_trusted`, `no_agent`, `no_folder`.
  Future<String?> launch(RoutineLaunchOrder order);

  /// Takes [order] on: false when the window cannot end that session, and
  /// the helper ends its process itself.
  bool end(RoutineEndOrder order);
}

String _text(Map<String, Object?> arguments, String key) =>
    switch (arguments[key]) {
      final String text when text.isNotEmpty => text,
      _ => throw FormatException('A periodic call names no $key.'),
    };

String? _optional(Map<String, Object?> arguments, String key) =>
    switch (arguments[key]) {
      final String text when text.trim().isNotEmpty => text.trim(),
      _ => null,
    };

int _number(Map<String, Object?> arguments) => switch (arguments['number']) {
  final num number when number > 0 && number == number.truncate() =>
    number.toInt(),
  _ => throw const FormatException('A periodic call names no task.'),
};
