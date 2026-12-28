import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';

/// The words of a button that shows a folder in the Finder, or in Linux's
/// file manager. [keys], they name ⌥⌘R, which opens the folder of what the
/// centre shows: only where that is this folder (task 595).
String revealFolderLabel(AppLocalizations words, {required bool keys}) =>
    switch ((keysAreLinux, keys)) {
      (true, true) => words.rowActionRevealSessionFolderLinux,
      (true, false) => words.rowActionRevealInFinderLinux,
      (false, true) => words.rowActionRevealSessionFolder,
      (false, false) => words.rowActionRevealInFinder,
    };

/// The words of a button that opens a folder in the code editor [editor],
/// null while the owner is asked which. [keys], they name ⌘O, as
/// [revealFolderLabel] names its own.
String openInEditorLabel(
  AppLocalizations words,
  String? editor, {
  required bool keys,
}) => switch ((editor, keys)) {
  (final name?, true) when keysAreLinux => words.rowActionOpenInEditorLinux(
    name,
  ),
  (final name?, true) => words.rowActionOpenInEditor(name),
  (final name?, false) => words.worktreeOpenInEditor(name),
  (null, true) when keysAreLinux => words.rowActionOpenInCodeEditorLinux,
  (null, true) => words.rowActionOpenInCodeEditor,
  (null, false) => words.worktreeOpenInCodeEditor,
};
