import '../../core/model/settings.dart';

/// What the owner is asked about: a command an agent asks the window to run,
/// a picture of the window, or a change of a setting only the owner allows
/// (`SettingAsk`). They wait on one plaque, one at a time, behind
/// what the plaque only tells: a prompt macOS shows in Saqlume's name, and
/// which command made it ask (`PrivacyPrompt`).
enum ConsentKind { run, capture, privacy, setting }

/// What the owner said about one session's commands, or what his setting
/// says for every session.
enum ConsentAnswer { allow, deny }

/// Whether a command an agent asks to run may run, as the owner has said.
///
/// The setting goes first: `allow` and `deny` are the owner's word for every
/// session, and an answer he gave one session before he changed it does not
/// outvote it. Only under `ask` («ask for each session») is the session's
/// own answer read, and a session he has not answered waits for him.
///
/// The answers «for this session» live here, in the window, beside the plaque
/// that asks for them, and only for as long as the session does: they are not
/// a setting, and a restart forgets them.
final class Consent {
  Consent(this._policy);

  final AgentRunPolicy Function() _policy;
  final Map<String, bool> _answers = {};

  /// Null means: ask the owner.
  ConsentAnswer? answerFor(String sessionId) => switch (_policy()) {
    AgentRunPolicy.allow => ConsentAnswer.allow,
    AgentRunPolicy.deny => ConsentAnswer.deny,
    AgentRunPolicy.ask => switch (_answers[sessionId]) {
      true => ConsentAnswer.allow,
      false => ConsentAnswer.deny,
      null => null,
    },
  };

  void answer(String sessionId, {required bool allow}) =>
      _answers[sessionId] = allow;

  void forget(String sessionId) => _answers.remove(sessionId);

  /// The sessions the owner has answered, so that the ones that ended can be
  /// forgotten.
  Iterable<String> get answered => _answers.keys;
}
