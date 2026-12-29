import '../l10n/app_localizations.dart';
import 'console_session.dart';

/// What a console that shows no viewer says, and the word of its button; null
/// for one that does.
({String says, String again})? consoleOverLine(
  AppLocalizations words,
  ConsoleState state,
) => switch (state) {
  ConsoleClosed() => (says: words.consoleClosed, again: words.consoleReconnect),
  ConsoleFailed(:final why) => (
    says: switch (why) {
      ConsoleFailure.noClaude => words.consoleNoClaude,
      ConsoleFailure.didNotStart => words.consoleDidNotStart,
    },
    again: words.consoleTryAgain,
  ),
  ConsoleAttachFailed(:final code) => (
    says: words.attachFailedCode(code),
    again: words.consoleTryAgain,
  ),
  _ => null,
};
