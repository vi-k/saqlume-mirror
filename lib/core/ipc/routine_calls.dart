import '../model/agent_session.dart';
import '../model/routine_task.dart';

// What the helper asks the window to do for a periodic task's run (task
// 84): start its session without a dialog, type into it, and end it. See «Запуск сессией
// агента» of `docs/records/2026-12-13-periodic-tasks-design.md`.

/// `app_call routine_launch`: run [run] of a routine of [project] starts its
/// session of [agent] in the project's folder, with [prompt] as its first
/// words.
///
/// The helper names the routine by its key (`routine`, task 426), as it
/// named it by its number before; the window needs neither: [run] says
/// whose it is.
final class RoutineLaunchOrder {
  const RoutineLaunchOrder({
    required this.project,
    required this.run,
    required this.agent,
    required this.prompt,
    this.login,
    this.model,
    this._name,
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
      run: _text(arguments, 'run'),
      agent: agent,
      prompt: _text(arguments, 'prompt'),
      login: _optional(arguments, 'login'),
      model: _optional(arguments, 'model'),
      name: _optional(arguments, 'name'),
    );
  }

  /// The project's folder, from the root.
  final String project;

  /// `<key>-<count>`, or `<number>-<count>` for a run begun before the move
  /// apart (task 426).
  final String run;
  final AgentVendor agent;
  final String prompt;

  /// The folder of Claude Code's login, as the owner typed it; null for the
  /// one the folder starts under.
  final String? login;

  /// The model; null for the agent's own.
  final String? model;

  /// The session's name: the one the helper gives, by the project's rule
  /// (task 496), else `<project>@<key>·<count>`, the run's count after its
  /// last dash; `<project>#<number>·<count>` for a run begun before the
  /// move apart. The helper tells the session by the end of it, from the
  /// `@` or the `#` on (`RoutineLaunch.sessionTail`).
  String get name => _name ?? _nameByFolder;
  final String? _name;

  String get _nameByFolder {
    final folder = project
        .split('/')
        .lastWhere((part) => part.isNotEmpty, orElse: () => project);
    final dash = run.lastIndexOf('-');
    final base = dash < 0 ? run : run.substring(0, dash);
    final count = dash < 0 ? run : run.substring(dash + 1);
    return int.tryParse(base) == null
        ? '$folder@$base·$count'
        : '$folder#$base·$count';
  }
}

/// `app_call routine_end`: the session [holder] of run [run] ends — once
/// its turn is over when [idle] (its run ended «nothing»), at once when not
/// (its run failed).
final class RoutineEndOrder {
  const RoutineEndOrder({
    required this.project,
    required this.run,
    required this.holder,
    required this.idle,
    this.process,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory RoutineEndOrder.fromCall(Map<String, Object?> arguments) =>
      RoutineEndOrder(
        project: _text(arguments, 'project'),
        run: _text(arguments, 'run'),
        holder: _text(arguments, 'holder'),
        idle: arguments['idle'] == true,
        process: _process(arguments),
      );

  final String project;
  final String run;

  /// `claude <id>` or `codex <thread>`.
  final String holder;
  final bool idle;

  /// The holder's process, when the helper knows it.
  final ({int pid, int startTime})? process;
}

/// `app_call routine_say`: [text] typed into the session [holder] of run
/// [run], whose turn the Mac's sleep cut or ended without taking the run
/// (task 399).
final class RoutineSayOrder {
  const RoutineSayOrder({
    required this.project,
    required this.run,
    required this.holder,
    required this.text,
    this.process,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory RoutineSayOrder.fromCall(Map<String, Object?> arguments) =>
      RoutineSayOrder(
        project: _text(arguments, 'project'),
        run: _text(arguments, 'run'),
        holder: _text(arguments, 'holder'),
        text: _text(arguments, 'text'),
        process: _process(arguments),
      );

  final String project;
  final String run;

  /// `claude <id>` or `codex <thread>`.
  final String holder;
  final String text;

  /// The holder's process, when the helper knows it.
  final ({int pid, int startTime})? process;
}

/// `app_call session_say`: [text] typed into the session [holder], of any
/// project: about a place it holds in a queue for nothing (task 552), an
/// answer about a setting (task 560), how a review ended (task 632).
final class SessionSayOrder {
  const SessionSayOrder({
    required this.holder,
    required this.text,
    this.process,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory SessionSayOrder.fromCall(Map<String, Object?> arguments) =>
      SessionSayOrder(
        holder: _text(arguments, 'holder'),
        text: _text(arguments, 'text'),
        process: _process(arguments),
      );

  /// `claude <id>` or `codex <thread>`.
  final String holder;
  final String text;

  /// The holder's process, when the helper knows it.
  final ({int pid, int startTime})? process;
}

/// `app_call session_go_on`: [text] typed into the session [holder], whose
/// turn an error ended that is over (task 642), its console brought up unseen
/// if need be.
final class SessionGoOnOrder {
  const SessionGoOnOrder({
    required this.holder,
    required this.episode,
    required this.text,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory SessionGoOnOrder.fromCall(Map<String, Object?> arguments) =>
      SessionGoOnOrder(
        holder: _text(arguments, 'holder'),
        episode: _text(arguments, 'episode'),
        text: _text(arguments, 'text'),
      );

  /// `claude <id>` or `codex <thread>`.
  final String holder;

  /// The error it stopped on ([SessionResuming.episode]).
  final String episode;
  final String text;
}

/// `app_call routine_terminal`: the command of run [run] goes in a terminal
/// of the window (task 522). The window types the line of its keeper there;
/// the helper hears of the start from the keeper.
final class RoutineTerminalOrder {
  const RoutineTerminalOrder({
    required this.project,
    required this.routine,
    required this.title,
    required this.run,
    required this.place,
    required this.by,
    required this.keeper,
    required this.address,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory RoutineTerminalOrder.fromCall(Map<String, Object?> arguments) {
    final place = RoutinePlace.fromWire(arguments['place']);
    if (!place.inTerminal) {
      throw const FormatException('A run in a terminal names no place.');
    }
    final keeper = _text(arguments, 'keeper');
    final address = _text(arguments, 'address');
    // Both go into a line of the shell, and only the keeper's path is
    // quoted there.
    if (!keeper.startsWith('/') ||
        keeper.contains(_control) ||
        !_address.hasMatch(address)) {
      throw const FormatException('A run in a terminal names no keeper.');
    }
    return RoutineTerminalOrder(
      project: _text(arguments, 'project'),
      routine: _text(arguments, 'routine'),
      title: _optional(arguments, 'title') ?? '',
      run: _text(arguments, 'run'),
      place: place,
      by: RoutineTrigger.fromWire(arguments['by']),
      keeper: keeper,
      address: address,
    );
  }

  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static final _address = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/-]*$');

  /// The project's folder, from the root.
  final String project;

  /// The routine's key.
  final String routine;
  final String title;

  /// `<key>-<count>`.
  final String run;

  /// Where the command is to go: `bottom` or `terminal`.
  final RoutinePlace place;

  /// Who asked: the terminal is shown for the owner alone.
  final RoutineTrigger by;

  /// Where the helper's `saqlume-run` is, and what its `--terminal` is
  /// given.
  final String keeper;
  final String address;
}

/// `app_call routine_terminal_end`: run [run], its command to go in a
/// terminal, did not begin and will not.
final class RoutineTerminalEndOrder {
  const RoutineTerminalEndOrder({
    required this.project,
    required this.routine,
    required this.run,
  });

  /// The order [arguments] give; a [FormatException] for anything else.
  factory RoutineTerminalEndOrder.fromCall(Map<String, Object?> arguments) =>
      RoutineTerminalEndOrder(
        project: _text(arguments, 'project'),
        routine: _text(arguments, 'routine'),
        run: _text(arguments, 'run'),
      );

  final String project;
  final String routine;
  final String run;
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

  /// Types [order]'s words into its session and sends them; false when they
  /// did not go: a turn going, the owner asked or their words in the
  /// prompt, no console to type into.
  Future<bool> say(RoutineSayOrder order);

  /// Types [order]'s words into a session whose turn is over, as [say] does;
  /// a job or subagents under it do not stand in the way.
  Future<bool> tell(SessionSayOrder order);

  /// Types [order]'s words into a session an error stopped; false when they
  /// did not go, or it waits for that error no more.
  Future<bool> goOn(SessionGoOnOrder order);

  /// Types the line of [order]'s run into a terminal; null once it is there,
  /// or the word of why not: `no_folder`.
  Future<String?> terminal(RoutineTerminalOrder order);

  /// Takes back the line of a run that did not begin.
  void terminalEnd(RoutineTerminalEndOrder order);
}

({int pid, int startTime})? _process(Map<String, Object?> arguments) =>
    switch (arguments['process']) {
      {'pid': final num pid, 'start_time': final num start} => (
        pid: pid.toInt(),
        startTime: start.toInt(),
      ),
      _ => null,
    };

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
