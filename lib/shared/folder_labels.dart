import '../core/model/shortcut.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';

/// The words of a button that shows a folder in the Finder, or in Linux's
/// file manager. [keys] are the shortcut that opens the folder of what the
/// centre shows: given only where that is this folder (task 595).
String revealFolderLabel(AppLocalizations words, {required Shortcut? keys}) =>
    withKeys(
      keysAreLinux
          ? words.rowActionRevealInFinderLinux
          : words.rowActionRevealInFinder,
      keys,
    );

/// The words of a button that opens a folder in the code editor [editor],
/// null while the owner is asked which. [keys] as in [revealFolderLabel].
String openInEditorLabel(
  AppLocalizations words,
  String? editor, {
  required Shortcut? keys,
}) => withKeys(switch (editor) {
  final name? => words.worktreeOpenInEditor(name),
  null => words.worktreeOpenInCodeEditor,
}, keys);
