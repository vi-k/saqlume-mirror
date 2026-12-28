import '../core/model/shortcut.dart';
import '../core/model/window_values.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import 'bottom_terminal.dart';

/// The first lines a terminal can start under, put together of what each key
/// gives: the shortcut of the folder is the owner's to change or to have
/// none (task 564). [own] is said of the terminal's own history.
HistoryHints historyHints(
  AppLocalizations words,
  WindowValues values, {
  required ({String empty, String kept}) own,
}) {
  final reveal = values.keys(WindowAction.revealFolder)?.said;
  String line(String own) => [
    own,
    words.hintProjectHistory(keysAreLinux ? 'Ctrl+Shift+↑' : '⌘↑'),
    if (reveal != null)
      keysAreLinux ? words.hintRevealLinux(reveal) : words.hintReveal(reveal),
  ].join(' · ');
  return (
    none: switch (reveal) {
      null => '',
      final keys when keysAreLinux => words.terminalRevealHintLinux(keys),
      final keys => words.terminalRevealHint(keys),
    },
    empty: line(own.empty),
    kept: line(own.kept),
  );
}
