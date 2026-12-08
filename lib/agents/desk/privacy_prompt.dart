import 'package:flutter/foundation.dart';

import '../../core/model/agent_session.dart';
import '../../l10n/app_localizations.dart';
import 'command_line.dart';

/// A prompt macOS shows in Saqlume's name, as the helper tells of it: the
/// permission, the command that waits for the owner's answer, and the
/// session it runs in, if it runs in one.
///
/// macOS asks in the name of the program a process is responsible to, and
/// what an agent's session runs counts for Saqlume when the agent's daemon
/// was started from one of its consoles. The prompt then names Saqlume and
/// not the session or the command — the owner's words of 2026-11-27: «не
/// знаю, что за сессия просит и куда». The window says it on its plaque for
/// as long as the prompt is up ([PrivacyPromptBook]): a system banner went
/// before it had been read — «уведомление быстро исчезает» (the owner,
/// 2026-11-27).
@immutable
final class PrivacyPrompt {
  const PrivacyPrompt({
    required this.request,
    required this.service,
    required this.command,
    this.program,
    this.sessionId,
    this.sessionName,
    this.sessionCwd,
    this.vendor,
  });

  /// The arguments of the helper's `privacy_prompt` call. Anything else is a
  /// [FormatException]: nothing is said about a prompt the window cannot read.
  factory PrivacyPrompt.fromCall(Map<String, Object?> arguments) {
    final request = arguments['request'];
    final service = arguments['service'];
    final command = arguments['command'];
    final program = arguments['program'];
    if (request is! String || request.isEmpty) {
      throw const FormatException('A privacy prompt names no request.');
    }
    if (service is! String || service.isEmpty) {
      throw const FormatException('A privacy prompt names no permission.');
    }
    if (command is! List || command.any((word) => word is! String)) {
      throw const FormatException('A privacy prompt has no command.');
    }
    if (program != null && program is! String) {
      throw const FormatException('A privacy prompt names its program oddly.');
    }
    // The session as a run's is named (`RunAsk.fromCall`), or none.
    final session = switch (arguments['session']) {
      null => null,
      {'id': final String id} && final Map<String, Object?> map
          when id.isNotEmpty =>
        map,
      _ => throw const FormatException(
        'A privacy prompt names its session oddly.',
      ),
    };
    String? text(Object? value) => value is String ? value : null;
    return PrivacyPrompt(
      request: request,
      service: service,
      command: List.unmodifiable(command.cast<String>()),
      program: program as String?,
      sessionId: text(session?['id']),
      sessionName: text(session?['name']),
      sessionCwd: text(session?['cwd']),
      // A vendor this build has no name for leaves the line without one.
      vendor: switch (session?['vendor']) {
        final String name => AgentVendor.values.asNameMap()[name],
        _ => null,
      },
    );
  }

  /// `tccd`'s id of the request.
  final String request;

  /// macOS's name of the permission, such as `kTCCServiceSystemPolicyAppData`.
  final String service;

  /// The command's words, `argv[0]` first, the owner's home written `~`;
  /// none when the helper could not read them.
  final List<String> command;

  /// The command's binary, when the helper knew it.
  final String? program;

  /// The id of the session's row, when the command runs in one.
  final String? sessionId;

  /// The session's name and folder (`~/…`), as far as the helper knew them.
  final String? sessionName;
  final String? sessionCwd;

  /// The session's agent, with the session.
  final AgentVendor? vendor;

  /// The command as the plaque says it: its words, each with what draws as
  /// nothing made visible, and the program alone when the words could not
  /// be read. Nobody is asked to allow it, so its words are not quoted as a
  /// run's are: `~/Library` reads as the folder it is.
  String get shownCommand {
    final words = command.isEmpty ? [?program] : command;
    return words.map(visibleText).join(' ');
  }

  /// What the prompt asks for, in the owner's words.
  String what(AppLocalizations words) => switch (service) {
    'kTCCServiceSystemPolicyAppData' => words.privacyPromptAppData,
    'kTCCServiceSystemPolicyDocumentsFolder' => words.privacyPromptDocuments,
    'kTCCServiceSystemPolicyDesktopFolder' => words.privacyPromptDesktop,
    'kTCCServiceSystemPolicyDownloadsFolder' => words.privacyPromptDownloads,
    'kTCCServiceSystemPolicyRemovableVolumes' =>
      words.privacyPromptRemovableVolumes,
    'kTCCServiceSystemPolicyNetworkVolumes' =>
      words.privacyPromptNetworkVolumes,
    _ => words.privacyPromptOther(
      service.startsWith('kTCCService')
          ? service.substring('kTCCService'.length)
          : service,
    ),
  };
}

/// The prompts macOS shows in Saqlume's name that the helper told of and
/// whose answer has not come, oldest first: the one up on the screen, as
/// macOS shows one at a time.
///
/// The plaque says the first of them ahead of anything an agent asks
/// (`ConsentRequest.of`): it is on the screen now, and the owner is about to
/// answer it. It goes when macOS's prompt does — the helper hears the answer
/// in the system log — or when the owner closes it.
final class PrivacyPromptBook extends ChangeNotifier {
  final List<PrivacyPrompt> _pending = [];

  /// How many wait at most. A prompt whose answer the helper never heard —
  /// it restarted, or the log lost the line — stays until the owner closes
  /// it, and goes when this many came after it.
  static const kept = 8;

  List<PrivacyPrompt> get pending => List.unmodifiable(_pending);

  /// A prompt now on the screen. The same request told again takes its
  /// place at the end.
  void add(PrivacyPrompt prompt) {
    _pending
      ..removeWhere((held) => held.request == prompt.request)
      ..add(prompt);
    if (_pending.length > kept) _pending.removeRange(0, _pending.length - kept);
    notifyListeners();
  }

  /// The prompt of [request] is answered, or the owner closed its plaque.
  void remove(String request) {
    final before = _pending.length;
    _pending.removeWhere((held) => held.request == request);
    if (_pending.length != before) notifyListeners();
  }
}
